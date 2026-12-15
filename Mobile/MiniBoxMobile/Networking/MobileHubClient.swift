import Foundation
import MiniBoxSharedCore

// Network layer for the Mac Operator Hub and the direct M5 Max inference endpoint (plan §§4–5).
//
// Rules enforced here, for every request including SSE, previews and model calls:
// - Ephemeral URLSession: no cookies, no cache, no credential storage.
// - Redirects are refused (`willPerformHTTPRedirection` returns nil) and any 3xx is an error.
// - The final response URL must have the exact paired origin.
// - Paths are built from literal segments only; identifiers are percent-encoded per segment.
// - The Bearer header is attached by the client, never stored in a URL, log or WebKit.

// MARK: - Errors

public enum MobileHubError: Error, Equatable, Sendable {
    case versionMismatch
    case networkUnavailable
    case invalidEndpoint
    case redirectRefused
    case originMismatch
    case unauthorized              // 401: stop and ask to pair again
    case forbidden                 // 403: disable the denied scope
    case conflict                  // 409/412: reload proof
    case gone                      // 410: the round expired
    case unprocessable(String)     // 422: keep the correctable input
    case rateLimited
    case server(Int)               // 5xx: look up the operation status
    case http(Int)
    case transport(String)
    case decoding(String)
    case challengeMismatch
    case assetRejected(String)
    case firstTokenTimeout
    case inferenceUnavailable(String)

    /// Portuguese message for the UI. Never contains a raw upstream body.
    public var message: String {
        switch self {
        case .versionMismatch: "Atualize o MiniBox no Mac e o Veto no iPhone."
        case .networkUnavailable: "Confira a internet e o Tailscale no iPhone."
        case .invalidEndpoint: "Endereço inválido."
        case .redirectRefused: "O Hub tentou redirecionar. Conexão recusada por segurança."
        case .originMismatch: "Resposta de origem diferente do Mac pareado. Recusada."
        case .unauthorized: "Este iPhone não está mais autorizado. Pareie de novo no Mac."
        case .forbidden: "O Mac não liberou esta ação para este aparelho."
        case .conflict: "O item mudou desde que você abriu. Recarregando a prova."
        case .gone: "Esta rodada expirou."
        case .unprocessable(let detail): detail.isEmpty ? "Confira os campos e tente de novo." : detail
        case .rateLimited: "Muitas tentativas. Aguarde um instante."
        case .server: "O Hub falhou. Conferindo o resultado da operação."
        case .http(let code): "Resposta inesperada do Hub (\(code))."
        case .transport: "Sem conexão com o Mac."
        case .decoding: "Resposta do Hub em formato inesperado."
        case .challengeMismatch: "O desafio do Hub não confere com o que você revisou. Nada foi assinado."
        case .assetRejected(let reason): "Prévia recusada: \(reason)"
        case .firstTokenTimeout: "Sua IA não respondeu em 5 s. Tente de novo."
        case .inferenceUnavailable(let reason): "Sua IA está indisponível: \(reason)"
        }
    }

    static func connectionError(_ error: any Error) -> Self {
        if let hub = error as? Self { return hub }
        if error is DecodingError { return .decoding("response") }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed:
            return .networkUnavailable
        case .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed,
             .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
            return .originMismatch
        default: return .transport("connection")
        }
    }

    var connectionHint: String {
        switch self {
        case .versionMismatch, .http(404), .http(426):
            "Versões diferentes. Atualize o MiniBox e o Veto."
        case .networkUnavailable: message
        case .forbidden: "Confira o acesso ao Radar nos ajustes do Mac."
        case .invalidEndpoint, .redirectRefused, .originMismatch:
            "Confira o endereço seguro do Mac no Tailscale."
        case .decoding: "Não consegui ler o quadro. Confira a versão do MiniBox."
        case .rateLimited: "Aguarde um instante antes de tentar de novo."
        case .server, .http: "O MiniBox não conseguiu atualizar o Radar."
        case .unauthorized: message
        default: "Confira se o Mac está acordado e o MiniBox está aberto."
        }
    }

    static func from(status: Int, body: Data) -> MobileHubError? {
        switch status {
        case 200..<300: return nil
        case 300..<400: return .redirectRefused
        case 401: return .unauthorized
        case 403: return .forbidden
        case 409, 412: return .conflict
        case 410: return .gone
        case 422:
            // Only a typed, bounded `message` field is surfaced; raw bodies never reach the UI.
            let detail = (try? JSONDecoder().decode(TypedError.self, from: body))?.message ?? ""
            return .unprocessable(String(detail.prefix(160)))
        case 429: return .rateLimited
        case 500..<600: return .server(status)
        default: return .http(status)
        }
    }

    private struct TypedError: Decodable { let message: String }
}

// MARK: - Session

/// Refuses every redirect. Stateless, so it is safely Sendable.
final class MobileNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

enum MobileSessionFactory {
    static func eventStream() -> URLSession {
        ephemeral(requestTimeout: 60, resourceTimeout: 24 * 60 * 60)
    }

    static func ephemeral(requestTimeout: TimeInterval = 15, resourceTimeout: TimeInterval = 60) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: MobileNoRedirectDelegate(), delegateQueue: nil)
    }
}

// MARK: - Local wire bodies not covered by MiniBoxSharedCore

/// `POST /api/pair`. Matches `TickerMobilePairingStore.Enrollment` snake_case wire format.
struct MobilePairBody: Encodable, Sendable {
    let pairingSecret: String
    let deviceName: String
    let publicKeyDERBase64: String
    let requestedScopes: [String]

    enum CodingKeys: String, CodingKey {
        case pairingSecret = "pairing_secret"
        case deviceName = "device_name"
        case publicKeyDERBase64 = "public_key_der_base64"
        case requestedScopes = "requested_scopes"
    }
}

struct MobilePairResult: Decodable, Sendable {
    let deviceID: String
    let hubID: String
    let hubName: String
    let bearerToken: String
    let expiresAt: Date?
    let grantedScopes: [String]

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id", hubID = "hub_id", hubName = "hub_name", bearerToken = "bearer_token"
        case expiresAt = "expires_at", grantedScopes = "granted_scopes"
    }
}

public struct MobileHubCapabilities: Decodable, Equatable, Sendable {
    public let generation: Int
    public let mobileVersion: Int
    public let features: [String: Bool]
    public let grantedScopes: [String]

    enum CodingKeys: String, CodingKey {
        case generation = "protocol_generation"
        case mobileVersion = "mobile_version"
        case grantedScopes = "granted_scopes"
        case supportsDecisionSheet = "supports_decision_sheet"
        case supportsVisualMock = "supports_visual_mock"
        case features
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        generation = try c.decodeIfPresent(Int.self, forKey: .generation) ?? 1
        mobileVersion = try c.decodeIfPresent(Int.self, forKey: .mobileVersion) ?? 1
        grantedScopes = try c.decodeIfPresent([String].self, forKey: .grantedScopes) ?? []
        var map = try c.decodeIfPresent([String: Bool].self, forKey: .features) ?? [:]
        if let ds = try c.decodeIfPresent(Bool.self, forKey: .supportsDecisionSheet) {
            map["decision_sheet.respond"] = ds
        }
        if let vm = try c.decodeIfPresent(Bool.self, forKey: .supportsVisualMock) {
            map["visual_review.respond"] = vm
        }
        features = map
    }

    /// Unknown write features stay disabled.
    public func supports(_ feature: String) -> Bool { features[feature] == true }

    public static let supportedMobileVersion = 1
}

public struct MobileOperationStatus: Decodable, Equatable, Sendable {
    public let operationID: UUID
    public let state: String
    public let responseID: String?
    public let receiptPhase: String?

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id", state, responseID = "response_id", receiptPhase = "receipt_phase"
    }

    public var phase: MobileReceiptPhase {
        receiptPhase.flatMap(MobileReceiptPhase.init(rawValue:)) ?? (state == "rejected" ? .failed : .unknown)
    }
}

/// The exact command payload hashed by both phone and Mac (`TickerMobileOperatorServer.respond`).
public struct MobileRespondCommand: Sendable {
    public let interactionID: String
    public let roundID: String?
    public let itemID: UUID
    public let revision: String
    public let actionID: String
    public let inputText: String?
    public let decisionAnswers: [String: MobileDecisionAnswerSnakeWire]?
    public let selectedVariantID: String?
    public let visualPins: [MobileVisualPinSnakeWire]?

    private struct SignablePayload: Encodable {
        let actionID: String
        let inputText: String?
        let selectedVariantID: String?
        let visualPins: [MobileVisualPinSnakeWire]?
        let decisionAnswers: [String: MobileDecisionAnswerSnakeWire]?

        enum CodingKeys: String, CodingKey {
            case actionID = "action_id"
            case inputText = "input_text"
            case selectedVariantID = "selected_variant_id"
            case visualPins = "visual_pins"
            case decisionAnswers = "decision_answers"
        }
    }

    public init(interactionID: String, roundID: String?, itemID: UUID, revision: String, actionID: String,
                inputText: String?, decisionAnswers: [String: MobileDecisionAnswerSnakeWire]?,
                selectedVariantID: String?, visualPins: [MobileVisualPinSnakeWire]?) {
        self.interactionID = interactionID
        self.roundID = roundID
        self.itemID = itemID
        self.revision = revision
        self.actionID = actionID
        self.inputText = inputText
        self.decisionAnswers = decisionAnswers
        self.selectedVariantID = selectedVariantID
        self.visualPins = visualPins
    }

    /// Produces the exact sorted JSON bytes hashed by `TickerMobileOperatorServer.respond`.
    public func canonicalBytes() throws -> Data {
        let payload = SignablePayload(
            actionID: actionID,
            inputText: inputText,
            selectedVariantID: selectedVariantID,
            visualPins: visualPins,
            decisionAnswers: decisionAnswers
        )
        return try MobileWireCoding.encoder.encode(payload)
    }
}

// MARK: - Hub client

public actor MobileHubClient {
    public nonisolated let origin: URL
    private let bearer: String?
    private let session: URLSession
    private let streamSession: URLSession

    public static let mobileVersionHeader = "X-MiniBox-Mobile-Version"
    public static let previewByteLimit = 10 * 1024 * 1024
    public static let markupByteLimit = 256 * 1024

    public init(origin: URL, bearer: String?) {
        self.origin = origin
        self.bearer = bearer
        self.session = MobileSessionFactory.ephemeral()
        self.streamSession = MobileSessionFactory.eventStream()
    }

    #if DEBUG
    init(testSession: URLSession) {
        origin = URL(string: "https://fixture.invalid")!
        bearer = nil
        session = testSession
        streamSession = testSession
    }
    #endif

    // MARK: Transport

    private func makeRequest(_ method: String, _ segments: [String], body: Data? = nil,
                         headers: [String: String] = [:], timeout: TimeInterval? = nil) throws -> URLRequest {
        guard let url = MobileOriginPolicy.endpoint(origin, segments: segments) else { throw MobileHubError.invalidEndpoint }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("\(MobileHubCapabilities.supportedMobileVersion)", forHTTPHeaderField: Self.mobileVersionHeader)
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw MobileHubError.connectionError(error)
        }
        guard let http = response as? HTTPURLResponse else { throw MobileHubError.transport("no HTTP response") }
        guard MobileOriginPolicy.sameOrigin(http.url, as: origin) else { throw MobileHubError.originMismatch }
        if let error = MobileHubError.from(status: http.statusCode, body: data) { throw error }
        return (data, http)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try MobileWireCoding.decoder.decode(type, from: data) } catch {
            throw MobileHubError.decoding(String(describing: type))
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        do { return try MobileWireCoding.encoder.encode(value) } catch {
            throw MobileHubError.decoding("encode \(T.self)")
        }
    }

    // MARK: Endpoints

    /// `POST /api/pair` with the device DER public key. Waits up to 95 s for Tiago's approval on the Mac.
    func pair(offer: MobilePairingOffer, deviceName: String, publicKey: Data) async throws -> MobilePairResult {
        let body = MobilePairBody(pairingSecret: offer.pairingSecret.base64URLEncodedString,
                                  deviceName: deviceName, publicKeyDERBase64: publicKey.base64EncodedString(),
                                  requestedScopes: MobileScope.allCases.map(\.rawValue))
        let request = try makeRequest("POST", ["api", "pair"], body: try encode(body), timeout: 95)
        let (data, _) = try await perform(request)
        let result = try decode(MobilePairResult.self, data)
        // A QR names its Hub: the answer must come from that same Hub.
        if !offer.hubID.isEmpty && result.hubID.lowercased() != offer.hubID.lowercased() { throw MobileHubError.originMismatch }
        return result
    }

    /// `GET /api/v1/capabilities`. Absolute links in the manifest are ignored by design.
    public func capabilities() async throws -> MobileHubCapabilities {
        let (data, _) = try await perform(try makeRequest("GET", ["api", "v1", "capabilities"]))
        let caps = try decode(MobileHubCapabilities.self, data)
        guard caps.mobileVersion == MobileHubCapabilities.supportedMobileVersion else {
            throw MobileHubError.versionMismatch
        }
        return caps
    }

    /// `GET /api/items`: one atomic scoped snapshot with its cursor.
    public func snapshot() async throws -> MobileBoard {
        let (data, _) = try await perform(try makeRequest("GET", ["api", "items"]))
        return MobileWireBridge.board(from: try decode(MobileBoardSnapshotSnakeWire.self, data))
    }

    func saveTurn(_ line: MobileConversationLine, card: UUID) async throws {
        let data = try encode(["id": line.id, "role": line.role, "text": line.text, "timestamp": line.timestamp.ISO8601Format()])
        _ = try await perform(makeRequest("POST", ["api", "items", card.uuidString, "chat"], body: data))
    }

    /// `GET /api/items/{uuid}/evidence` at one revision. The digest is checked before use.
    public func evidence(itemID: UUID, revision: String, expectedDigest: String?) async throws -> MobileEvidence {
        let request = try makeRequest("GET", ["api", "items", itemID.uuidString, "evidence"],
                                  headers: ["If-Match": "\"\(revision)\""])
        let (data, _) = try await perform(request)
        let evidence = MobileWireBridge.evidence(from: try decode(MobileItemEvidenceSnakeWire.self, data))
        guard evidence.itemID == itemID, evidence.revision == revision else { throw MobileHubError.conflict }
        if let expectedDigest, evidence.digest.lowercased() != expectedDigest.lowercased() { throw MobileHubError.conflict }
        guard MobileDigest.matches(Data(evidence.body.utf8), expectedHex: evidence.digest) else {
            throw MobileHubError.decoding("evidence digest")
        }
        return evidence
    }

    /// `PUT /api/items/{uuid}/archive` with an explicit desired state; never a toggle.
    public func setArchived(_ archived: Bool, itemID: UUID, revision: String, operationID: UUID,
                            confirmedOpenQuestion: Bool? = nil) async throws -> MobileBoard? {
        let body = try encode(MobileWireBridge.archiveRequest(archived: archived, operationID: operationID, revision: revision,
                                                              confirmedOpenQuestion: confirmedOpenQuestion))
        let request = try makeRequest("PUT", ["api", "items", itemID.uuidString, "archive"], body: body,
                                  headers: ["If-Match": "\"\(revision)\"", "Idempotency-Key": operationID.uuidString])
        let (data, _) = try await perform(request)
        return (try? MobileWireCoding.decoder.decode(MobileBoardSnapshotSnakeWire.self, from: data)).map(MobileWireBridge.board(from:))
    }

    /// `POST /api/interactions/{id}/challenge`: a fresh, single-use, ≤ 30 s challenge.
    public func challenge(interactionID: String, request body: MobileChallengeSnakeRequest) async throws -> MobileChallengeSnakeResponse {
        let request = try makeRequest("POST", ["api", "interactions", interactionID, "challenge"], body: try encode(body))
        let (data, _) = try await perform(request)
        return try decode(MobileChallengeSnakeResponse.self, data)
    }

    /// `POST /api/interactions/{id}/respond` with the unchanged command fields and the Enclave signature.
    public func respond(interactionID: String, request body: MobileSignedRespondSnakeRequest,
                        operationID: UUID) async throws -> MobileSignedRespondSnakeResponse {
        let request = try makeRequest("POST", ["api", "interactions", interactionID, "respond"], body: try encode(body),
                                  headers: ["Idempotency-Key": operationID.uuidString])
        let (data, _) = try await perform(request)
        return try decode(MobileSignedRespondSnakeResponse.self, data)
    }

    /// `GET /api/operations/{uuid}`: read back after an uncertain completion. Never re-signs.
    public func operation(_ operationID: UUID) async throws -> MobileOperationStatus {
        let (data, _) = try await perform(try makeRequest("GET", ["api", "operations", operationID.uuidString]))
        return try decode(MobileOperationStatus.self, data)
    }

    /// `GET /api/previews/{itemUUID}/assets/{variantID}`. Byte limit and SHA-256 are checked before display.
    public func previewAsset(itemID: UUID, variant: MobileVisualVariant) async throws -> Data {
        let limit = variant.kind.isMarkup ? Self.markupByteLimit : Self.previewByteLimit
        guard variant.byteCount <= limit else { throw MobileHubError.assetRejected("acima do limite de bytes") }
        let (data, http) = try await perform(try makeRequest("GET", ["api", "previews", itemID.uuidString, "assets", variant.id]))
        guard data.count == variant.byteCount, data.count <= limit else {
            throw MobileHubError.assetRejected("tamanho diferente do manifesto")
        }
        guard MobileDigest.matches(data, expectedHex: variant.sha256) else {
            throw MobileHubError.assetRejected("digest não confere")
        }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let expected: [MobileVisualMockKind: String] = [.html: "text/html", .svg: "image/svg+xml", .png: "image/png",
                                                        .jpeg: "image/jpeg", .webp: "image/webp"]
        guard let prefix = expected[variant.kind], type.hasPrefix(prefix) else {
            throw MobileHubError.assetRejected("tipo de conteúdo inesperado")
        }
        return data
    }

    /// The streaming request for `GET /api/events/stream`.
    func eventStreamRequest(lastEventID: String?) throws -> URLRequest {
        var headers = ["Accept": "text/event-stream", "Cache-Control": "no-store"]
        if let lastEventID, !lastEventID.isEmpty { headers["Last-Event-ID"] = lastEventID }
        var request = try makeRequest("GET", ["api", "events", "stream"], headers: headers)
        request.timeoutInterval = 60
        return request
    }

    func bytes(for request: URLRequest) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        let (bytes, response) = try await streamSession.bytes(for: request)
        do {
            guard let http = response as? HTTPURLResponse else { throw MobileHubError.transport("no HTTP response") }
            guard MobileOriginPolicy.sameOrigin(http.url, as: origin) else { throw MobileHubError.originMismatch }
            if let error = MobileHubError.from(status: http.statusCode, body: Data()) { throw error }
            guard http.mimeType == "text/event-stream" else { throw MobileHubError.decoding("events") }
            return (bytes, http)
        } catch {
            bytes.task.cancel()
            throw error
        }
    }

    public func invalidate() {
        session.invalidateAndCancel()
        streamSession.invalidateAndCancel()
    }
}

// MARK: - Foreground SSE stream

/// One live invalidation stream per foreground Hub. Content-free: frames only say "something changed".
/// Reconnects with jittered exponential backoff (1–60 s), resets after 30 s healthy, stops on 401/403,
/// and treats 45 s without bytes as a dead connection (the Hub sends a comment every 15 s).
public actor MobileEventStream {
    public enum Signal: Sendable, Equatable {
        case connected
        case invalidated(cursor: String?)
        case reset
        case reconnecting(attempt: Int, error: MobileHubError)
        case stopped(MobileHubError)
    }

    public static let heartbeatTimeout: Double = 45

    private let client: MobileHubClient
    private var backoff = MobileReconnectBackoff()
    private var runTask: Task<Void, Never>?
    private var lastEventID: String?
    private var lastByteAt = ContinuousClock.now

    public init(client: MobileHubClient) { self.client = client }

    /// Starts (or restarts) the stream. `onSignal` runs on the main actor; it coalesces snapshot fetches.
    public func start(lastEventID: String?, onSignal: @escaping @MainActor @Sendable (Signal) -> Void) {
        runTask?.cancel()
        self.lastEventID = lastEventID
        backoff.reset()
        runTask = Task { [weak self] in
            await self?.loop(onSignal: onSignal)
        }
    }

    public func stop() {
        runTask?.cancel()
        runTask = nil
    }

    /// Persist the cursor only after the snapshot that answered it was applied.
    public func acknowledge(cursor: String) { lastEventID = cursor }

    private func loop(onSignal: @escaping @MainActor @Sendable (Signal) -> Void) async {
        while !Task.isCancelled {
            let connectedAt = ContinuousClock.now
            var failure = MobileHubError.transport("stream")
            do {
                try await runOnce(onSignal: onSignal)
            } catch let error as MobileHubError where error == .unauthorized || error == .forbidden {
                await onSignal(.stopped(error))
                return
            } catch {
                failure = MobileHubError.connectionError(error)
            }
            if Task.isCancelled { return }
            let healthy = connectedAt.duration(to: .now)
            backoff.streamWasHealthy(for: Double(healthy.components.seconds))
            let delay = backoff.nextDelay(unit: Double.random(in: 0..<1))
            await onSignal(.reconnecting(attempt: backoff.attempt, error: failure))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func runOnce(onSignal: @escaping @MainActor @Sendable (Signal) -> Void) async throws {
        let request = try await client.eventStreamRequest(lastEventID: lastEventID)
        let (bytes, _) = try await client.bytes(for: request)
        defer { bytes.task.cancel() }
        lastByteAt = .now
        await onSignal(.connected)
        // A connect always reconciles: the Hub sends `reset` on a cursor gap, but a fresh snapshot is cheap.
        await onSignal(.invalidated(cursor: lastEventID))

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(5))
                    guard let self else { return }
                    if await self.secondsSinceLastByte() > Self.heartbeatTimeout {
                        throw MobileHubError.transport("heartbeat timeout")
                    }
                }
            }
            group.addTask { [weak self] in
                var decoder = MobileSSEFrameDecoder()
                for try await byte in bytes {
                    guard let self else { return }
                    await self.touch()
                    switch decoder.feed(byte) {
                    case .boardChanged(let id)?:
                        await self.remember(id)
                        await onSignal(.invalidated(cursor: id))
                    case .reset(let id)?:
                        await self.remember(id)
                        await onSignal(.reset)
                    case .overflow?:
                        decoder = MobileSSEFrameDecoder()
                        await onSignal(.reset)
                    case .other?, nil:
                        break
                    }
                }
                throw MobileHubError.transport("stream closed")
            }
            try await group.next()
            group.cancelAll()
        }
    }

    private func touch() { lastByteAt = .now }
    private func remember(_ id: String?) { if let id, !id.isEmpty { lastEventID = id } }
    private func secondsSinceLastByte() -> Double {
        let elapsed = lastByteAt.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }
}

// MARK: - Direct M5 Max inference (Tier 1 + Quick Chat)

/// Read-only, streaming chat completions straight to the paired M5 Max over Tailscale.
/// No tools, no URL fetching, no cloud fallback, no Hub Bearer. First token must arrive in 5 s.
public actor MobileInferenceClient {
    public static let firstTokenTimeout: Double = 5
    public static let maxResponseBytes = 32 * 1024

    private let pairing: MobileInferencePairing
    private let bearer: String
    private let session: URLSession

    public init(pairing: MobileInferencePairing, bearer: String) {
        self.pairing = pairing
        self.bearer = bearer
        self.session = MobileSessionFactory.ephemeral(requestTimeout: 30, resourceTimeout: 120)
    }

    private struct ChatBody: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let stream: Bool
        let temperature: Double
        let maxTokens: Int

        enum CodingKeys: String, CodingKey {
            case model, messages, stream, temperature, maxTokens = "max_tokens"
        }
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
            let delta: Delta?
        }
        let choices: [Choice]
    }

    /// Streams text deltas. The stream ends with an error on timeout, cancellation or a non-2xx answer.
    public func stream(system: String, user: String, maxTokens: Int = 400) -> AsyncThrowingStream<String, any Error> {
        let pairing = self.pairing
        let bearer = self.bearer
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = MobileOriginPolicy.endpoint(pairing.origin, segments: ["v1", "chat", "completions"]) else {
                        throw MobileHubError.invalidEndpoint
                    }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.httpShouldHandleCookies = false
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
                    request.httpBody = try JSONEncoder().encode(ChatBody(
                        model: pairing.modelID,
                        messages: [.init(role: "system", content: system), .init(role: "user", content: user)],
                        stream: true, temperature: 0.2, maxTokens: maxTokens))

                    let firstToken = FirstTokenFlag()
                    let watchdog = Task {
                        try await Task.sleep(for: .seconds(Self.firstTokenTimeout))
                        if await !firstToken.isSet { continuation.finish(throwing: MobileHubError.firstTokenTimeout) }
                    }
                    defer { watchdog.cancel() }

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw MobileHubError.transport("no HTTP response") }
                    guard MobileOriginPolicy.sameOrigin(http.url, as: pairing.origin) else { throw MobileHubError.originMismatch }
                    guard (200..<300).contains(http.statusCode) else {
                        throw MobileHubError.inferenceUnavailable("HTTP \(http.statusCode)")
                    }
                    var received = 0
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(payload.utf8)),
                              let delta = chunk.choices.first?.delta?.content, !delta.isEmpty else { continue }
                        await firstToken.set()
                        received += delta.utf8.count
                        guard received <= Self.maxResponseBytes else { break }
                        continuation.yield(delta)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Checks `/v1/models` before labeling the endpoint online.
    public func isReady() async -> Bool {
        guard let url = MobileOriginPolicy.endpoint(pairing.origin, segments: ["v1", "models"]) else { return false }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 5
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              MobileOriginPolicy.sameOrigin(http.url, as: pairing.origin) else { return false }
        return String(decoding: data, as: UTF8.self).contains(pairing.modelID)
    }
}

private actor FirstTokenFlag {
    private(set) var isSet = false
    func set() { isSet = true }
}
