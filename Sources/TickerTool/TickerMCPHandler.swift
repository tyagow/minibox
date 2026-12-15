import Foundation
import MiniBoxCore

public struct TickerHTTPRequest: Sendable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data
    public let isLoopback: Bool
    public let remotePeerIP: String?

    // Only the in-process Radar can create this request. No HTTP header or JSON field sets the flag.
    fileprivate private(set) var fromRadar = false
    public static func radarResetKey(sessionID: String) -> Self {
        var request = Self(method: "POST", path: "/api/sessions/\(sessionID)/reset-key")
        request.fromRadar = true
        return request
    }

    // The transport constructs the request on its receive queue. Decode once
    // there for both session lookup and dispatch. JSONSerialization without
    // mutable options returns an immutable graph, never caller-provided Any.
    private struct JSONBody: @unchecked Sendable {
        let object: [String: Any]?
        init(_ data: Data) {
            object = data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
    }
    private let decoded: JSONBody
    fileprivate var json: [String: Any]? { decoded.object }

    public init(
        method: String,
        path: String,
        headers: [String: String] = [:],
        body: Data = Data(),
        isLoopback: Bool = true,
        remotePeerIP: String? = nil
    ) {
        self.method = method.uppercased()
        self.path = path
        var lowerHeaders: [String: String] = [:]
        for (k, v) in headers {
            lowerHeaders[k.lowercased()] = v
        }
        self.headers = lowerHeaders
        self.body = body
        decoded = JSONBody(body)
        self.isLoopback = isLoopback
        self.remotePeerIP = remotePeerIP
    }
}

public struct TickerHTTPResponse: Sendable {
    public typealias SSETeardown = @MainActor @Sendable () -> Void
    public typealias SSEStreamStarter = @MainActor @Sendable (
        _ sendFrame: @escaping @Sendable (String) -> Void,
        _ closeStream: @escaping @Sendable () -> Void
    ) -> SSETeardown

    public let statusCode: Int
    public let statusText: String
    public let contentType: String
    public let body: Data
    public let extraHeaders: [String: String]
    public let sseStream: SSEStreamStarter?
    /// Invoked on MainActor strictly AFTER the HTTP response bytes have been processed by the transport (`sendError == nil`).
    public let onTransportFailed: (@MainActor @Sendable () -> Void)?
    public let onTransportDelivered: (@MainActor @Sendable () -> Void)?
    /// Invoked on MainActor strictly AFTER an individual SSE frame has been processed by the transport (`sendError == nil`).
    public let onSSEFrameDelivered: (@MainActor @Sendable (String) -> Void)?

    public init(
        statusCode: Int,
        statusText: String,
        contentType: String = "application/json; charset=utf-8",
        body: Data = Data(),
        extraHeaders: [String: String] = [:],
        sseStream: SSEStreamStarter? = nil,
        onTransportDelivered: (@MainActor @Sendable () -> Void)? = nil,
        onTransportFailed: (@MainActor @Sendable () -> Void)? = nil,
        onSSEFrameDelivered: (@MainActor @Sendable (String) -> Void)? = nil
    ) {
        self.statusCode = statusCode
        self.statusText = statusText
        self.contentType = contentType
        self.body = body
        self.extraHeaders = extraHeaders
        self.sseStream = sseStream
        self.onTransportDelivered = onTransportDelivered
        self.onTransportFailed = onTransportFailed
        self.onSSEFrameDelivered = onSSEFrameDelivered
    }

    public static func json(
        _ object: Any,
        statusCode: Int = 200,
        statusText: String = "OK",
        extraHeaders: [String: String] = [:],
        onTransportFailed: (@MainActor @Sendable () -> Void)? = nil,
        onTransportDelivered: (@MainActor @Sendable () -> Void)? = nil
    ) -> TickerHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return TickerHTTPResponse(
            statusCode: statusCode,
            statusText: statusText,
            body: data,
            extraHeaders: extraHeaders,
            onTransportDelivered: onTransportDelivered, onTransportFailed: onTransportFailed
        )
    }

    public static func text(
        _ string: String,
        statusCode: Int = 200,
        statusText: String = "OK",
        extraHeaders: [String: String] = [:]
    ) -> TickerHTTPResponse {
        TickerHTTPResponse(
            statusCode: statusCode,
            statusText: statusText,
            contentType: "text/plain; charset=utf-8",
            body: Data(string.utf8),
            extraHeaders: extraHeaders
        )
    }

    public static func sse(
        extraHeaders: [String: String] = [:],
        onFrameDelivered: (@MainActor @Sendable (String) -> Void)? = nil,
        stream: @escaping SSEStreamStarter
    ) -> TickerHTTPResponse {
        TickerHTTPResponse(
            statusCode: 200,
            statusText: "OK",
            contentType: "text/event-stream",
            body: Data(),
            extraHeaders: extraHeaders,
            sseStream: stream,
            onSSEFrameDelivered: onFrameDelivered
        )
    }

    public func withExtraHeaders(_ additional: [String: String]) -> TickerHTTPResponse {
        guard !additional.isEmpty else { return self }
        var merged = extraHeaders
        for (k, v) in additional {
            merged[k] = v
        }
        return TickerHTTPResponse(
            statusCode: statusCode,
            statusText: statusText,
            contentType: contentType,
            body: body,
            extraHeaders: merged,
            sseStream: sseStream,
            onTransportDelivered: onTransportDelivered,
            onTransportFailed: onTransportFailed,
            onSSEFrameDelivered: onSSEFrameDelivered
        )
    }

    public func withTransportDelivered(_ callback: (@MainActor @Sendable () -> Void)?, failed: (@MainActor @Sendable () -> Void)? = nil) -> TickerHTTPResponse {
        guard let callback else { return self }
        return TickerHTTPResponse(
            statusCode: statusCode,
            statusText: statusText,
            contentType: contentType,
            body: body,
            extraHeaders: extraHeaders,
            sseStream: sseStream,
            onTransportDelivered: callback,
            onTransportFailed: failed ?? onTransportFailed,
            onSSEFrameDelivered: onSSEFrameDelivered
        )
    }

    public func serializedHTTP() -> Data {
        var lines = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Methods: GET, POST, PATCH, DELETE, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, Authorization, X-MiniBox-Session, Mcp-Session-Id, MCP-Protocol-Version",
            "MCP-Protocol-Version: 2025-03-26",
            "Connection: close"
        ]
        for k in extraHeaders.keys.sorted() {
            if let v = extraHeaders[k] {
                lines.append("\(k): \(v)")
            }
        }
        let headerBlock = lines.joined(separator: "\r\n") + "\r\n\r\n"
        var out = Data(headerBlock.utf8)
        out.append(body)
        return out
    }

    public func serializedSSEHeaders() -> Data {
        var lines = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: text/event-stream",
            "Cache-Control: no-cache",
            "Connection: keep-alive",
            "X-Accel-Buffering: no",
            "MCP-Protocol-Version: 2025-03-26"
        ]
        for k in extraHeaders.keys.sorted() {
            if let v = extraHeaders[k] {
                lines.append("\(k): \(v)")
            }
        }
        let headerBlock = lines.joined(separator: "\r\n") + "\r\n\r\n"
        return Data(headerBlock.utf8)
    }
}

/// Pure, unit-testable router for the Unified MiniBox MCP Hub (Streamable HTTP JSON-RPC 2.0 at `/mcp`),
/// 2-way interactive cards + response broker, live SSE response streaming, and convenience REST endpoints.
@MainActor
public final class TickerMCPHandler {
    public static let protocolVersion = "2025-03-26"
    public static let serverName = "minibox-mcp-hub"
    public static let serverVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "4.0.1"

    private let sessionStart = Date()
    private let protocolDeltaTracker = MiniBoxProtocolDeltaTracker()
    private var metrics: [String: TickerProtocolMetrics] = [:]
    private var breakingPosts: [String: [Date]] = [:]
    /// Protocol notes for one agent, such as "send decision_sheet". Memory only, never a card, never an answer.
    var contractNotes = TickerContractNoteBook()
    private let store: TickerStore
    private let config: TickerConfigStore
    private let broker: TickerResponseBroker
    var reader = TickerReader.shared
    /// The listener command `next.listen` advertises. Tests replace it; the app resolves a file that exists.
    var listenerCommand: () -> String? = { TickerMCPHandler.resolveListenerCommand() }
    private let templateStore: TickerTemplateStore
    private let principalStore: TickerPrincipalStore
    private var pendingWrites: [String: Int] = [:]
    private let urgencyStore: TickerUrgencyStore
    private let isHUDProtected: @MainActor () -> Bool
    private let onSetHUDVisible: (@MainActor (Bool) -> Void)?
    private let onHUDCommand: (@MainActor (TickerHUDCommand) -> Void)?
    private let hudPresentation: @MainActor () -> TickerHUDPresentation
    private let onIncomingItem: (@MainActor (TickerItem) -> Void)?

    public init(
        store: TickerStore,
        config: TickerConfigStore,
        broker: TickerResponseBroker = .shared,
        templateStore: TickerTemplateStore = .shared,
        principalStore: TickerPrincipalStore = .shared,
        urgencyStore: TickerUrgencyStore = .shared,
        isHUDProtected: @escaping @MainActor () -> Bool = { false },
        onSetHUDVisible: (@MainActor (Bool) -> Void)? = nil,
        onHUDCommand: (@MainActor (TickerHUDCommand) -> Void)? = nil,
        hudPresentation: @escaping @MainActor () -> TickerHUDPresentation = { .bar },
        onIncomingItem: (@MainActor (TickerItem) -> Void)? = nil
    ) {
        self.store = store
        self.config = config
        store.activityLog = config
        self.broker = broker
        self.templateStore = templateStore
        self.principalStore = principalStore
        broker.onSessionKeyReset = { [weak principalStore, weak config] id in
            principalStore?.clearSessionKeyAndOrigins(id)
            config?.recordMCPActivity(toolName: "session_reset", summary: "Radar reset key and origins for \(id)")
        }
        self.urgencyStore = urgencyStore
        self.isHUDProtected = isHUDProtected
        self.onSetHUDVisible = onSetHUDVisible
        self.onHUDCommand = onHUDCommand
        self.hudPresentation = hudPresentation
        self.onIncomingItem = onIncomingItem
        do { try TickerResponseInboxStore(board: store).reconcile() }
        catch { config.recordMCPActivity(toolName: "ticker_inbox", summary: "Inbox reconciliation failed", isError: true) }
        for item in store.items where item.interaction?.response != nil {
            store.wake.autoWake(item, store: store, broker: broker, resuming: true)
        }
        for item in store.items where item.interaction?.toSessionID != nil {
            broker.routeQuestion(item, store: store, resuming: true)
        }
        config.addAuthTokenRotationObserver { [weak broker] in
            broker?.closeSSEStreams(forPrincipalID: "legacy")
        }
    }

    // MARK: - Public Entry Points

    public func handle(_ request: TickerHTTPRequest) -> TickerHTTPResponse {
        let gate = preflightAndAuthCheck(request)
        switch gate {
        case .early(let response):
            return response.withExtraHeaders(protocolHeaders())
        case .authorized(let principal, let corsHeaders):
            let cleanPath = Self.cleanPath(from: request.path)
            let response: TickerHTTPResponse
            if cleanPath == "/mcp" {
                if request.method == "POST" {
                    response = handleMCPJSONRPCSync(request: request, principal: principal)
                } else if request.method == "GET" {
                    response = handleMCPGet(request, principal: principal)
                } else {
                    response = .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
                }
            } else {
                response = routeRESTSync(request, cleanPath: cleanPath, principal: principal)
            }
            return trackWrite(response, for: principal.id)
                .withExtraHeaders(corsHeaders)
                .withExtraHeaders(protocolHeaders())
        }
    }

    /// Async entry point used by `TickerMCPServer` and tests to invoke sync & long-poll native `ticker_*`
    /// tools, async REST long-poll / SSE routes, and cross-app async tools in `MiniBoxMCPRegistry.shared`.
    public func handleAsync(_ request: TickerHTTPRequest) async -> TickerHTTPResponse {
        let gate = preflightAndAuthCheck(request)
        switch gate {
        case .early(let response):
            return response.withExtraHeaders(protocolHeaders()).withExtraHeaders(protocolHeaders())
        case .authorized(let principal, let corsHeaders):
            let cleanPath = Self.cleanPath(from: request.path)
            let response: TickerHTTPResponse
            if cleanPath == "/mcp" {
                if request.method == "POST" {
                    response = await handleMCPJSONRPCAsync(request: request, principal: principal)
                } else if request.method == "GET" {
                    response = handleMCPGet(request, principal: principal)
                } else {
                    response = .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
                }
            } else {
                response = await routeRESTAsync(request, cleanPath: cleanPath, principal: principal)
            }
            return trackWrite(response, for: principal.id)
                .withExtraHeaders(corsHeaders)
                .withExtraHeaders(protocolHeaders())
        }
    }

    private func protocolHeaders() -> [String: String] {
        ["X-MiniBox-Protocol-Generation": "\(MiniBoxCapabilityRegistry.currentGeneration)"]
    }

    private func protocolClientKey(request: TickerHTTPRequest, principal: TickerAuthenticatedPrincipal) -> String {
        let session = request.headers["mcp-session-id"]
            ?? request.headers["x-minibox-client"]
            ?? request.headers["user-agent"]
            ?? "default"
        return "\(principal.id)::\(session)"
    }

    private func clientKnownGeneration(from request: TickerHTTPRequest) -> Int? {
        guard let raw = request.headers["x-minibox-known-generation"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = Int(raw), parsed >= 0 else { return nil }
        return parsed
    }

    private func attachProtocolDeltaIfNeeded(
        to toolResult: [String: Any],
        toolName: String,
        request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> [String: Any] {
        let clientKey = protocolClientKey(request: request, principal: principal)
        if toolName == "minibox_agent_instructions" {
            protocolDeltaTracker.markSeen(clientKey: clientKey)
            return toolResult
        }
        guard (toolResult["isError"] as? Bool) != true,
              let update = protocolDeltaTracker.consumeUpdate(
                for: clientKey,
                clientKnownGeneration: clientKnownGeneration(from: request)
              ),
              var content = toolResult["content"] as? [[String: Any]],
              var first = content.first,
              let text = first["text"] as? String,
              let data = text.data(using: .utf8),
              var payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return toolResult
        }
        payload["minibox_update"] = update.toDictionary()
        guard let updatedData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let updatedText = String(data: updatedData, encoding: .utf8) else {
            return toolResult
        }
        first["text"] = updatedText
        content[0] = first
        var mutated = toolResult
        mutated["content"] = content
        return mutated
    }

    private func handleMCPGet(
        _ request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        let accept = (request.headers["accept"] ?? "").lowercased()
        if accept.contains("text/event-stream") {
            return .json(
                ["error": "Method Not Allowed: MCP SSE stream is not supported on GET /mcp; use POST /mcp or GET /api/responses/stream."],
                statusCode: 405,
                statusText: "Method Not Allowed",
                extraHeaders: ["Allow": "POST"]
            )
        }
        return mcpDiscoveryResponse(for: principal)
    }

    // MARK: - Canonical Ownership Policy, Host/Origin Validation & Fail-Closed Auth Gate

    public nonisolated static func canPrincipal(
        _ principal: TickerAuthenticatedPrincipal,
        accessInteraction state: TickerInteractionState
    ) -> Bool {
        principal.canAccessInteraction(state)
    }

    private enum AuthGateResult {
        case early(TickerHTTPResponse)
        case authorized(principal: TickerAuthenticatedPrincipal, corsHeaders: [String: String])
    }

    public nonisolated static func parseHostHeader(_ rawHost: String) -> String? {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty,
              !trimmed.contains(" "),
              !trimmed.contains("\t"),
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("@"),
              !trimmed.contains("?"),
              !trimmed.contains("#") else {
            return nil
        }

        // Bracketed IPv6 literal: [::1] or [::1]:4789
        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            let inside = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            guard !inside.isEmpty else { return nil }
            let afterBracket = trimmed[trimmed.index(after: closeIdx)...]
            if !afterBracket.isEmpty {
                guard afterBracket.hasPrefix(":") else { return nil }
                let portStr = String(afterBracket.dropFirst())
                guard !portStr.isEmpty,
                      portStr.allSatisfy(\.isASCII),
                      portStr.allSatisfy(\.isNumber),
                      let port = Int(portStr),
                      (1...65_535).contains(port) else {
                    return nil
                }
            }
            return "[\(inside)]"
        }

        // Bare ::1 without brackets
        if trimmed == "::1" {
            return "::1"
        }

        // Host or Host:Port
        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount > 1 {
            return nil
        }
        if colonCount == 1, let colonIdx = trimmed.firstIndex(of: ":") {
            let hostPart = String(trimmed[..<colonIdx])
            let portPart = String(trimmed[trimmed.index(after: colonIdx)...])
            guard !hostPart.isEmpty,
                  !portPart.isEmpty,
                  portPart.allSatisfy(\.isASCII),
                  portPart.allSatisfy(\.isNumber),
                  let port = Int(portPart),
                  (1...65_535).contains(port) else {
                return nil
            }
            return hostPart
        }

        return trimmed
    }

    public nonisolated static func isLoopbackHostHeader(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    public nonisolated static func isTailscaleHostHeader(_ host: String) -> Bool {
        guard host.hasSuffix(".ts.net"), host.count > ".ts.net".count else {
            return false
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 3 else { return false }
        for label in labels {
            guard !label.isEmpty,
                  !label.hasPrefix("-"),
                  !label.hasSuffix("-"),
                  label.allSatisfy({ ch in
                      ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-")
                  }) else {
                return false
            }
        }
        return true
    }

    public nonisolated static func isAllowedHostHeader(_ rawHost: String) -> Bool {
        guard let host = parseHostHeader(rawHost) else { return false }
        return isLoopbackHostHeader(host)
            || isTailscaleHostHeader(host)
            || TickerTailscaleNetwork.isTailscaleCGNAT(host)
            || TickerTailscaleNetwork.isRFC1918LANIPv4(host)
    }

    private func resolvedBaseURL(for request: TickerHTTPRequest) -> String {
        TickerTailscaleNetwork.reachableBaseURL(
            requestHostHeader: request.headers["x-forwarded-host"] ?? request.headers["host"],
            forwardedProto: request.headers["x-forwarded-proto"],
            isLoopback: request.isLoopback,
            fallbackPort: config.mcpPort
        )
    }

    private func verifiedTailscaleSenderIP(for request: TickerHTTPRequest) -> String? {
        if let peerIP = request.remotePeerIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           TickerTailscaleNetwork.isTailscaleCGNAT(peerIP) {
            return peerIP
        }
        if request.isLoopback {
            let hasTailscaleServeContext = (request.headers["tailscale-user-login"]?
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                || [request.headers["x-forwarded-host"], request.headers["host"]]
                    .compactMap { $0.flatMap(Self.parseHostHeader) }
                    .contains(where: Self.isTailscaleHostHeader)
            if hasTailscaleServeContext,
               let rawXFF = request.headers["x-forwarded-for"] {
                let firstHop = rawXFF
                    .split(separator: ",", maxSplits: 1)
                    .first
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                if TickerTailscaleNetwork.isTailscaleCGNAT(firstHop) {
                    return firstHop
                }
            }
        }
        return nil
    }

    private func makeInstructionSnapshot(
        for request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerInstructionPackSnapshot {
        let baseURL = resolvedBaseURL(for: request)
        let extraTools = principal.scope.allowsBridgedTools ? MiniBoxMCPRegistry.shared.tools : []
        let requiresAuth = config.requireAuthToken || config.allowExternalBind || Self.hasRemoteIngress(request)
        var instructions = config.agentInstructions
        instructions.customNotes += "\n" + TickerProtocolContract.originInstructions
        if let remote = principalStore.tailnetURL {
            instructions.customNotes += "\nAnother Mac must use \(remote)/mcp with its own Keychain bearer. Pair in Ajustes → Agentes → Conectar outro Mac. Never use 127.0.0.1 on another Mac."
        }
        return TickerInstructionPackSnapshot(
            instructions: instructions,
            mcpEndpointURL: "\(baseURL)/mcp",
            restEndpointURL: "\(baseURL)/api/items",
            instructionsEndpointURL: "\(baseURL)/api/v1/instructions",
            requireAuthToken: requiresAuth,
            authToken: requiresAuth ? TickerInstructionPackSnapshot.redactedAuthTokenPlaceholder : "",
            extraTools: extraTools.map(TickerMCPToolSummary.init(from:))
        ).redactedForServerResponse()
    }

    private nonisolated static func rewriteRemoteLocalhostFields(
        url: String?,
        details: String?,
        fullContent: String?,
        senderTailscaleIP: String?
    ) -> (url: String?, details: String?, fullContent: String?, rewrittenCount: Int) {
        guard let senderIP = senderTailscaleIP,
              TickerTailscaleNetwork.isTailscaleCGNAT(senderIP) else {
            return (url, details, fullContent, 0)
        }
        var count = 0
        var finalURL = url
        if let rawURL = url,
           let rewritten = TickerTailscaleNetwork.rewriteRemoteLocalhostURL(rawURL, senderTailscaleIP: senderIP) {
            finalURL = rewritten.absoluteString
            count += 1
        }
        var finalDetails = details
        if let rawDetails = details {
            let result = TickerTailscaleNetwork.rewriteRemoteLocalhostLinksInMarkdown(rawDetails, senderTailscaleIP: senderIP)
            finalDetails = result.rewritten
            count += result.rewrittenCount
        }
        var finalFullContent = fullContent
        if let rawFullContent = fullContent {
            let result = TickerTailscaleNetwork.rewriteRemoteLocalhostLinksInMarkdown(rawFullContent, senderTailscaleIP: senderIP)
            finalFullContent = result.rewritten
            count += result.rewrittenCount
        }
        return (finalURL, finalDetails, finalFullContent, count)
    }

    public nonisolated static func isAllowedOrigin(_ origin: String) -> Bool {
        let trimmed = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let host = components.host?.lowercased() else {
            return false
        }

        return host == "localhost"
            || host == "127.0.0.1"
            || host == "::1"
            || host == "[::1]"
    }

    private nonisolated static func hasRemoteIngress(_ request: TickerHTTPRequest) -> Bool {
        if !request.isLoopback {
            return true
        }
        if let rawHost = request.headers["host"],
           let parsedHost = parseHostHeader(rawHost),
           !isLoopbackHostHeader(parsedHost) {
            return true
        }
        for headerName in ["tailscale-user-login", "x-forwarded-for", "x-forwarded-host", "forwarded"] {
            if let value = request.headers[headerName]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return true
            }
        }
        return false
    }

    private func preflightAndAuthCheck(_ request: TickerHTTPRequest) -> AuthGateResult {
        // 0. Strict Host header validation (DNS rebinding protection: allow localhost, 127.0.0.1, ::1, or *.ts.net)
        if let rawHost = request.headers["host"] {
            guard Self.isAllowedHostHeader(rawHost) else {
                return .early(.json(
                    ["error": "Forbidden: Host header is not allowed. Connect using the configured MiniBox host."],
                    statusCode: 403,
                    statusText: "Forbidden"
                ))
            }
        }

        // 1. Strict Origin validation (reject non-localhost browser origins with 403; never emit wildcard `*`)
        var corsHeaders: [String: String] = [:]
        if let rawOrigin = request.headers["origin"] {
            let trimmedOrigin = rawOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedOrigin.isEmpty {
                guard Self.isAllowedOrigin(trimmedOrigin) else {
                    return .early(.json(
                        ["error": "Forbidden: browser Origin '\(trimmedOrigin)' is not allowed. Use a permitted local browser origin."],
                        statusCode: 403,
                        statusText: "Forbidden"
                    ))
                }
                corsHeaders["Access-Control-Allow-Origin"] = trimmedOrigin
                corsHeaders["Vary"] = "Origin"
            }
        }

        // 2. CORS preflight
        if request.method == "OPTIONS" {
            return .early(TickerHTTPResponse(
                statusCode: 204,
                statusText: "No Content",
                extraHeaders: corsHeaders
            ))
        }

        let cleanPath = Self.cleanPath(from: request.path)

        if request.method == "POST", cleanPath.hasPrefix("/api/sessions/"), cleanPath.hasSuffix("/reset-key") {
            guard request.fromRadar, !Self.hasRemoteIngress(request) else {
                return .early(.json(["error": "Only Radar can reset a session. Ask Tiago to reset the session in Veto (Ajustes → Agentes → Sessões das IAs)."],
                                    statusCode: 403, statusText: "Forbidden"))
            }
            let id = cleanPath.dropFirst("/api/sessions/".count).dropLast("/reset-key".count)
            guard id.wholeMatch(of: /[A-Za-z0-9._-]{1,128}/) != nil else {
                return .early(.json(["error": "Invalid local session ID."], statusCode: 400, statusText: "Bad Request"))
            }
            broker.resetSessionKey(principalID: "local:" + id)
            return .early(.json(["ok": true]))
        }

        // The only unauthenticated write is an in-memory challenge exchange through Tailscale Serve.
        if cleanPath == "/api/v1/pair/mac" {
            let headers = ["Cache-Control": "no-store"]
            guard request.method == "POST", request.path == cleanPath, request.isLoopback,
                  request.headers["origin"] == nil, request.headers["cookie"] == nil,
                  request.headers["x-forwarded-proto"]?.lowercased() == "https",
                  let authority = request.headers["x-forwarded-host"] ?? request.headers["host"],
                  let host = Self.parseHostHeader(authority), Self.isTailscaleHostHeader(host),
                  request.body.count <= 256, let code = request.json?["code"] as? String,
                  let token = principalStore.redeem(code: code, host: host) else {
                return .early(.json(["error": "Pairing unavailable. Start pairing again in MiniBox and use the current code through Tailscale Serve."], statusCode: 403, statusText: "Forbidden", extraHeaders: headers))
            }
            return .early(.json(["token": token], extraHeaders: headers))
        }

        // 3. Public health check (does not expose board contents or secrets)
        if request.method == "GET" && (cleanPath == "/health" || cleanPath == "/") {
            var health: [String: Any] = [
                "ok": true,
                "service": Self.serverName,
                "version": Self.serverVersion,
                "mcp_endpoint": "/mcp",
                "rest_endpoint": "/api/items",
                "capabilities_endpoint": "/api/v1/capabilities",
                "instructions_endpoint": "/api/v1/instructions",
                "interactions_endpoint": "/api/interactions",
                "templates_endpoint": "/api/templates",
                "responses_stream_endpoint": "/api/responses/stream",
                "hud_visible": config.isHUDVisible,
                "active_items": store.activeItems.count,
                "tool_count": allToolDefinitions().count
            ]
            health.merge(MiniBoxCapabilityRegistry.compactHealthSummary()) { _, new in new }
            return .early(.json(health, extraHeaders: corsHeaders))
        }

        // 4. Fail-closed Bearer authentication & principal resolution
        // Remote/forwarded ingress and external-bind mode ALWAYS require Bearer authentication,
        // regardless of `strictRemoteAuth` or `requireAuthToken` toggles.
        let isRemote = Self.hasRemoteIngress(request)
        let requiresAuth = config.requireAuthToken
            || isRemote
            || config.allowExternalBind

        let rawAuthHeader = request.headers["authorization"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let providedBearer = extractBearerToken(from: rawAuthHeader)
        let legacyTrimmed = config.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let legacyCandidate: String? = legacyTrimmed.isEmpty ? nil : legacyTrimmed

        if requiresAuth {
            // Fail closed: ALWAYS require a matching scoped principal or legacy token.
            // Never bypass authentication when tokens are empty.
            guard let principal = principalStore.authenticate(
                bearerToken: providedBearer,
                legacyToken: legacyCandidate
            ) else {
                return .early(.json(
                    ["error": "Unauthorized — provide valid Authorization: Bearer <token>"],
                    statusCode: 401,
                    statusText: "Unauthorized",
                    extraHeaders: corsHeaders
                ))
            }
            return .authorized(principal: principal, corsHeaders: corsHeaders)
        }

        // Local unauthenticated mode (`isLoopback == true && requireAuthToken == false && allowExternalBind == false`):
        // If a Bearer header was explicitly presented (e.g. a scoped local principal), authenticate and honor its scope;
        // otherwise resolve to the default local full-suite principal.
        if let rawAuthHeader, !rawAuthHeader.isEmpty {
            guard let principal = principalStore.authenticate(
                bearerToken: providedBearer,
                legacyToken: legacyCandidate
            ) else {
                return .early(.json(
                    ["error": "Unauthorized — invalid Authorization: Bearer <token>"],
                    statusCode: 401,
                    statusText: "Unauthorized",
                    extraHeaders: corsHeaders
                ))
            }
            return .authorized(principal: principal, corsHeaders: corsHeaders)
        }

        // Session keys only apply on the unauthenticated loopback transport.
        let body = request.json
        let params = body?["params"] as? [String: Any]
        let args = params?["arguments"] as? [String: Any]
        let supplied = request.headers["x-minibox-session"] ?? args?["session_id"] ?? body?["session_id"]
            ?? args?["agent_id"] ?? body?["agent_id"]
        let query = Self.parseQueryParameters(from: request.path)
        var localID = "local"
        if let supplied = supplied ?? query["session_id"] ?? query["agent_id"] {
            guard let token = (supplied as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  token.wholeMatch(of: /[A-Za-z0-9._-]{1,128}/) != nil else {
                return .early(.json(["error": "Invalid local session ID."], statusCode: 400,
                                    statusText: "Bad Request", extraHeaders: corsHeaders))
            }
            localID += ":" + token
        }
        if !sessionAuthorized(localID, request: request) &&
            !(requestsKey(request) && canRecoverKey(localID)) {
            let reason = "This session requires its key. Send X-MiniBox-Session-Key or session_key. If lost, omit the key and call ticker_heartbeat with the same session_id and request_session_key=true when no waiter, claim or unreceipted hand-off remains, or ask Tiago to reset the session in Veto (Ajustes → Agentes → Sessões das IAs)."
            return .early(.json(["error": reason],
                                statusCode: 403, statusText: "Forbidden", extraHeaders: corsHeaders))
        }
        let localPrincipal = TickerAuthenticatedPrincipal(
            id: localID,
            displayName: "Local Agent",
            scope: .fullSuite,
            isLegacyToken: true
        )
        return .authorized(principal: localPrincipal, corsHeaders: corsHeaders)
    }

    private func sessionAuthorized(_ id: String, request: TickerHTTPRequest, issuedKey: String? = nil) -> Bool {
        guard let digest = principalStore.sessionDigest(id) else { return true }
        let params = request.json?["params"] as? [String: Any]
        let args = params?["arguments"] as? [String: Any]
        guard let key = issuedKey ?? request.headers["x-minibox-session-key"]
                ?? (args?["session_key"] as? String) ?? (request.json?["session_key"] as? String) else { return false }
        return TickerPrincipalStore.constantTimeEquals(digest, MiniBoxContextVault.sha256Hex(key))
    }

    private static let keyTools = ["ticker_post", "ticker_post_interactive", "ticker_ask", "ticker_heartbeat"]

    private func requestsKey(_ request: TickerHTTPRequest) -> Bool {
        let path = Self.cleanPath(from: request.path)
        let body = request.json
        let params = body?["params"] as? [String: Any]
        let args = params?["arguments"] as? [String: Any]
        // A wrong key is never a recovery request, and an authenticated caller never rotates by accident.
        guard request.headers["x-minibox-session-key"] == nil, body?["session_key"] == nil,
              args?["session_key"] == nil else { return false }
        switch (request.method, path) {
        case ("GET", "/api/inbox/wait"):
            return Self.parseQueryParameters(from: request.path)["request_session_key"] == "1"
        case ("POST", "/mcp"):
            return body?["method"] as? String == "tools/call" &&
                Self.keyTools.contains(params?["name"] as? String ?? "") && args?["request_session_key"] as? Bool == true
        case ("POST", "/api/items"), ("POST", "/api/interactions"):
            return body?["request_session_key"] as? Bool == true
        default: return false
        }
    }

    private func canRecoverKey(_ id: String) -> Bool {
        guard !broker.hasSessionWaiter(id), pendingWrites[id] == nil,
              let rows = try? TickerResponseInboxStore(board: store).entries(owner: id) else { return false }
        return !rows.contains { $0.pending && ($0.deliveredAt != nil || broker.inboxClaims.contains($0.responseID)) }
    }

    private func issueKey(for principal: TickerAuthenticatedPrincipal, request: TickerHTTPRequest) -> String? {
        guard principal.id.hasPrefix("local:"), requestsKey(request) else { return nil }
        let recovering = principalStore.sessionDigest(principal.id) != nil
        guard let key = principalStore.issueSessionKey(principal.id) else { return nil }
        if recovering {
            config.recordMCPActivity(toolName: "session_recovery", summary: "Session key reissued for \(principal.id)")
        }
        broker.closeSSEStreams(forPrincipalID: principal.id)
        broker.noteHeartbeat(principalID: principal.id)
        return key
    }

    // A poll can be between claiming an answer and the transport confirming or failing the write.
    private func trackWrite(_ response: TickerHTTPResponse, for id: String) -> TickerHTTPResponse {
        guard let delivered = response.onTransportDelivered, id.hasPrefix("local:"),
              principalStore.sessionDigest(id) != nil else { return response }
        pendingWrites[id, default: 0] += 1
        let release: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, let n = pendingWrites[id] else { return }
            pendingWrites[id] = n > 1 ? n - 1 : nil
        }
        return response.withTransportDelivered({ release(); delivered() }, failed: {
            release()
            response.onTransportFailed?()
        })
    }

    private func extractBearerToken(from authHeader: String?) -> String? {
        guard let authHeader else { return nil }
        let prefix = "bearer "
        guard authHeader.count > prefix.count,
              authHeader.prefix(prefix.count).lowercased() == prefix else {
            return nil
        }
        let token = String(authHeader.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    /// Re-verifies that the principal who opened a long-poll wait is STILL authorized after the await resumes.
    /// Prevents a revoked scoped/legacy token (or newly auth-locked server) from receiving a human response.
    private func isPrincipalStillActive(
        _ principal: TickerAuthenticatedPrincipal,
        request: TickerHTTPRequest,
        issuedKey: String? = nil
    ) -> Bool {
        if !principal.isLegacyToken && principal.id != "local" {
            return principalStore.isPrincipalActive(id: principal.id)
        }
        if principal.id == "legacy" {
            let providedBearer = extractBearerToken(
                from: request.headers["authorization"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            let currentLegacy = config.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let providedBearer, !currentLegacy.isEmpty else { return false }
            return TickerPrincipalStore.constantTimeEquals(currentLegacy, providedBearer)
        }
        let isRemote = Self.hasRemoteIngress(request)
        return !(config.requireAuthToken || isRemote || config.allowExternalBind)
            && sessionAuthorized(principal.id, request: request, issuedKey: issuedKey)
    }

    /// Builds a transport-confirmed ACK callback for a responded wait outcome.
    /// Invoked strictly by `TickerMCPServer` after `NWConnection.send` finishes with `sendError == nil`.
    private func makeResponseDeliveryHook(
        for outcome: TickerWaitOutcome,
        via: String
    ) -> (@MainActor @Sendable () -> Void)? {
        guard outcome.status == .responded,
              !outcome.notFound,
              !outcome.forbidden,
              let responseID = outcome.response?.id else {
            return nil
        }
        let activeBroker = self.broker
        let activeStore = self.store
        let interactionID = outcome.interactionID
        return { @MainActor @Sendable in
            activeBroker.markDeliveredToAgent(
                interactionID: interactionID,
                expectedResponseID: responseID,
                via: via,
                store: activeStore
            )
        }
    }

    private func mcpDiscoveryResponse(for principal: TickerAuthenticatedPrincipal) -> TickerHTTPResponse {
        var discovery: [String: Any] = [
            "service": Self.serverName,
            "version": Self.serverVersion,
            "protocolVersion": Self.protocolVersion,
            "transport": "streamable-http",
            "tool_count": allToolDefinitions(for: principal).count,
            "principal_scope": principal.scope.rawValue,
            "capabilities_endpoint": "/api/v1/capabilities",
            "instructions_endpoint": "/api/v1/instructions",
            "interactions_endpoint": "/api/interactions",
            "inbox_endpoint": "/api/inbox",
            "inbox_wait_endpoint": "/api/inbox/wait",
            "skill_endpoint": "/api/v1/skill.md",
            "templates_endpoint": "/api/templates",
            "responses_stream_endpoint": "/api/responses/stream",
            "hint": "Send JSON-RPC 2.0 POST requests (initialize, tools/list, tools/call) to /mcp"
        ]
        discovery.merge(MiniBoxCapabilityRegistry.compactHealthSummary()) { _, new in new }
        return .json(discovery)
    }

    // MARK: - REST Routing (Sync & Async)

    private func routeRESTSync(
        _ request: TickerHTTPRequest,
        cleanPath: String,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        if let interactionResp = routeRESTInteractionsSync(request, cleanPath: cleanPath, principal: principal) {
            return interactionResp
        }
        return routeRESTCommon(request, cleanPath: cleanPath, principal: principal)
    }

    private func routeRESTAsync(
        _ request: TickerHTTPRequest,
        cleanPath: String,
        principal: TickerAuthenticatedPrincipal
    ) async -> TickerHTTPResponse {
        if cleanPath == "/api/inbox/wait", request.method == "GET" {
            return await waitForInbox(Self.parseQueryParameters(from: request.path), principal: principal, request: request)
        }
        if let interactionResp = await routeRESTInteractionsAsync(request, cleanPath: cleanPath, principal: principal) {
            return interactionResp
        }
        return routeRESTCommon(request, cleanPath: cleanPath, principal: principal)
    }

    private func routeRESTInteractionsSync(
        _ request: TickerHTTPRequest,
        cleanPath: String,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse? {
        if cleanPath == "/api/interactions" {
            if request.method == "POST" {
                return handleRESTPostInteraction(request: request, principal: principal)
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        if cleanPath.hasPrefix("/api/interactions/") {
            let remainder = String(cleanPath.dropFirst("/api/interactions/".count))
            if remainder.hasSuffix("/reroute") {
                let id = String(remainder.dropLast("/reroute".count))
                guard request.method == "POST" else {
                    return .json(["error": "POST required"], statusCode: 405, statusText: "Method Not Allowed")
                }
                guard let state = store.item(interactionID: id)?.interaction, principal.canAccessInteraction(state) else {
                    return .json(["error": "Only the owner may reroute. Retry with the posting session_id and its key if enabled."], statusCode: 403, statusText: "Forbidden")
                }
                guard let rawID = request.json?["response_id"] as? String, let responseID = UUID(uuidString: rawID),
                      let target = request.json?["to_session_id"] as? String, state.response?.id == responseID,
                      broker.reroute(responseID: responseID, toPrincipalID: "local:" + target, store: store) else {
                    return .json(["error": "Use the pending response and a live session"], statusCode: 409, statusText: "Conflict")
                }
                return .json(["ok": true, "rerouted_from": rawID, "to_session_id": target])
            }
            if remainder.hasSuffix("/cancel") {
                let interactionID = String(remainder.dropLast("/cancel".count))
                if request.method == "POST" {
                    return handleRESTCancelInteraction(interactionID: interactionID, principal: principal)
                }
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }

            if remainder.hasSuffix("/reply") {
                let interactionID = String(remainder.dropLast("/reply".count))
                if request.method == "POST" {
                    return handleRESTReplyInteraction(interactionID: interactionID, body: request.body, principal: principal)
                }
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }

            if !remainder.isEmpty && !remainder.contains("/") {
                if request.method == "GET" {
                    let queryParams = Self.parseQueryParameters(from: request.path)
                    let waitMs = Self.clampedWaitMs(intValue(queryParams["wait_ms"]) ?? 0)
                    if waitMs > 0 {
                        return .json(
                            ["error": "Long-poll wait_ms > 0 requires async dispatch (use handleAsync or live HTTP server)."],
                            statusCode: 400,
                            statusText: "Bad Request"
                        )
                    }
                    return handleRESTGetInteractionSnapshot(interactionID: remainder, principal: principal)
                }
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }
        }

        return nil
    }

    private func routeRESTInteractionsAsync(
        _ request: TickerHTTPRequest,
        cleanPath: String,
        principal: TickerAuthenticatedPrincipal
    ) async -> TickerHTTPResponse? {
        if cleanPath == "/api/interactions" {
            if request.method == "POST" {
                return handleRESTPostInteraction(request: request, principal: principal)
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        if cleanPath.hasPrefix("/api/interactions/") {
            let remainder = String(cleanPath.dropFirst("/api/interactions/".count))
            if remainder.hasSuffix("/reroute") {
                return routeRESTInteractionsSync(request, cleanPath: cleanPath, principal: principal)
            }
            if remainder.hasSuffix("/cancel") {
                let interactionID = String(remainder.dropLast("/cancel".count))
                if request.method == "POST" {
                    return handleRESTCancelInteraction(interactionID: interactionID, principal: principal)
                }
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }

            if remainder.hasSuffix("/reply") {
                let interactionID = String(remainder.dropLast("/reply".count))
                if request.method == "POST" {
                    return handleRESTReplyInteraction(interactionID: interactionID, body: request.body, principal: principal)
                }
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }

            if !remainder.isEmpty && !remainder.contains("/") {
                if request.method == "GET" {
                    broker.noteHeartbeat(principalID: principal.id)
                    let queryParams = Self.parseQueryParameters(from: request.path)
                    let waitMs = Self.clampedWaitMs(intValue(queryParams["wait_ms"]) ?? 0)
                    let outcome = await broker.waitForResponse(
                        interactionID: remainder,
                        principalID: principal.id,
                        waitMs: waitMs,
                        store: store
                    )
                    guard isPrincipalStillActive(principal, request: request) else {
                        return .json(
                            ["error": "Unauthorized — principal revoked during wait"],
                            statusCode: 401,
                            statusText: "Unauthorized"
                        )
                    }
                    let onDelivered = makeResponseDeliveryHook(
                        for: outcome,
                        via: "rest_poll"
                    )
                    return restResponse(forWaitOutcome: outcome).withTransportDelivered(onDelivered)
                }
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }
        }

        return nil
    }

    private func answer(_ args: [String: Any], principal: TickerAuthenticatedPrincipal, rpcID: Any) -> TickerHTTPResponse {
        func failure(_ message: String, _ code: Int, _ status: String) -> TickerHTTPResponse {
            .json(jsonRPCResult(id: rpcID, result: mcpFailure(message)), statusCode: code, statusText: status)
        }
        guard let id = Self.nonEmptyString(args["interaction_id"]), let action = Self.nonEmptyString(args["action_id"]) else {
            return failure("Supply interaction_id and action_id.", 400, "Bad Request")
        }
        guard let item = store.item(interactionID: id), item.streamID == nil,
              let recipient = item.interaction?.toSessionID, principal.id == "local:" + recipient else {
            return failure("Only the addressed session can answer. Use the recipient session_id and its key if enabled.", 403, "Forbidden")
        }
        guard let revision = args["question_revision"] as? String,
              UUID(uuidString: revision) == item.interaction?.questionRevision else {
            return failure("Use the current question_revision from ticker_inbox.", 409, "Conflict")
        }
        let note = Self.nonEmptyString(args["note"])
        if item.interaction?.action(id: action)?.requiresInput == true && note == nil {
            return failure("Supply a note for this action.", 400, "Bad Request")
        }
        switch broker.commitResponse(interactionID: id, actionID: action, inputText: note,
                                     responder: recipient, answeringSession: recipient, store: store) {
        case .committed(let response), .alreadyResponded(let response):
            let payload: [String: Any] = ["interaction_id": id, "response_id": response.id.uuidString, "status": "responded",
                                          "responder_kind": response.responderKind, "session_key_required": principalStore.sessionDigest(principal.id) != nil]
            return .json(jsonRPCResult(id: rpcID, result: mcpToolJSONResponse(payload)))
        case .persistenceFailed(let reason):
            return failure(reason, 500, "Internal Server Error")
        case .invalidAction:
            return failure("Unknown action_id.", 400, "Bad Request")
        default:
            return failure("Question is closed or already answered.", 409, "Conflict")
        }
    }

    private func questions(for principal: TickerAuthenticatedPrincipal, waiting: Bool = false) -> [[String: Any]] {
        guard principal.id.hasPrefix("local:") else { return [] }
        return store.items.compactMap { item in
            guard item.streamID == nil, let state = item.interaction, state.effectiveStatus.isOpen,
                  let recipient = state.toSessionID, principal.id == "local:" + recipient else { return nil }
            if waiting && (state.questionDeliveredAt != nil || broker.inboxClaims.contains(state.questionRevision)) { return nil }
            var question: [String: Any] = [
                "question_revision": state.questionRevision.uuidString,
                "interaction_id": state.interactionID, "item_id": item.id.uuidString, "text": item.text,
                "owner_principal_id": state.ownerPrincipalID, "to_session_id": recipient,
                "actions": state.actions.map { $0.toDictionary() },
                "thread_messages": state.threadMessages.map { $0.toDictionary() }
            ]
            question["full_content"] = item.fullContent
            question["details"] = item.details
            question["input"] = state.input?.toDictionary()
            question["expires_at"] = state.expiresAt.map(Self.iso8601String)
            return question
        }
    }

    private func expiredQuestions(for principal: TickerAuthenticatedPrincipal) -> [TickerInteractionState] {
        store.items.compactMap { item in
            guard let state = item.interaction, state.ownerPrincipalID == principal.id, state.toSessionID != nil,
                  state.effectiveStatus == .expired, state.expiryDeliveredAt == nil,
                  !broker.inboxClaims.contains(state.questionRevision) else { return nil }
            return state
        }
    }

    private func waitForInbox(_ args: [String: Any], principal: TickerAuthenticatedPrincipal,
                              request: TickerHTTPRequest, rpcID: Any? = nil) async -> TickerHTTPResponse {
        let issuedKey = issueKey(for: principal, request: request)
        let waitMs = min(55_000, max(1, intValue(args["wait_ms"]) ?? 55_000))
        let inbox = TickerResponseInboxStore(board: store)
        let limit = Date().addingTimeInterval(Double(waitMs) / 1000)
        let entries = try? inbox.entries(for: principal)
        let next = entries?.filter { $0.pending && !broker.inboxClaims.contains($0.responseID) }.map(\.readyAt).min()
        let immediate = entries == nil || !questions(for: principal, waiting: true).isEmpty || !expiredQuestions(for: principal).isEmpty
            || !contractNotes.pending(for: principal.id).isEmpty
        let current = await broker.waitForInbox(principalID: principal.id, until: immediate ? .distantPast : min(next ?? limit, limit))
        if !current {
            let payload: [String: Any] = ["superseded": true, "timed_out": false, "responses": [], "questions_for_you": [], "count": 0]
            if let rpcID { return .json(jsonRPCResult(id: rpcID, result: mcpToolJSONResponse(payload))) }
            return .json(payload)
        }
        guard isPrincipalStillActive(principal, request: request, issuedKey: issuedKey) else {
            return .json(["error": "Unauthorized"], statusCode: 401, statusText: "Unauthorized")
        }
        return inboxResponse([:], principal: principal, request: request, rpcID: rpcID, waiting: true, issuedKey: issuedKey)
    }

    private func inboxResponse(_ args: [String: Any], principal: TickerAuthenticatedPrincipal,
                               request: TickerHTTPRequest, rpcID: Any? = nil, waiting: Bool = false, issuedKey: String? = nil) -> TickerHTTPResponse {
        func failure(_ message: String, code: Int) -> TickerHTTPResponse {
            if let rpcID { return .json(jsonRPCResult(id: rpcID, result: mcpFailure(message))) }
            return .json(["error": message, "next": NSNull(), "guidance": message],
                         statusCode: code, statusText: code == 400 ? "Bad Request" : "Internal Server Error")
        }
        let inbox = TickerResponseInboxStore(board: store)
        guard let entries = try? inbox.entries(for: principal) else {
            return failure("Cannot read inbox.", code: 500)
        }
        let limit = min(100, max(1, intValue(args["limit"]) ?? 30))
        let history = TickerInteractionRuntime.parseBool(args["include_acknowledged"]) == true
        var candidates = entries[...]
        if let since = Self.nonEmptyString(args["since"]) {
            if let id = UUID(uuidString: since), let index = entries.firstIndex(where: { $0.responseID == id }) {
                candidates = entries[(index + 1)...]
            } else if let date = ISO8601DateFormatter().date(from: since) {
                candidates = candidates.drop(while: { $0.respondedAt <= date })
            } else {
                return failure("Unknown or expired since cursor. Retry without since.", code: 400)
            }
        }
        let now = Date()
        let matches = candidates.filter {
            (history || $0.pending) && (!waiting || ($0.readyAt <= now && !broker.inboxClaims.contains($0.responseID)))
        }
        let page = Array(matches.prefix(limit))
        let rows = page.map { entry in
            var row = entry.dictionary(canReply: store.item(interactionID: entry.interactionID)?.interaction?.response?.id == entry.responseID)
            if waiting && entry.deliveredAt != nil { row["redelivery_count"] = (entry.redeliveryCount ?? 0) + 1 }
            return row
        }
        var result: [String: Any] = ["responses": rows, "count": page.count, "has_more": matches.count > limit,
                                     "next": NSNull(), "guidance": "No pending replies on this page."]
        result["session_key"] = issuedKey
        if principal.id.hasPrefix("local") { result["session_key_required"] = principalStore.sessionDigest(principal.id) != nil }
        result["next_cursor"] = page.last?.responseID.uuidString
        if let first = rows.first(where: { $0["terminal_phase"] == nil }) {
            result["next"] = first["next"]
            result["guidance"] = first["guidance"]
        }
        if !Self.hasRemoteIngress(request) { result["diagnostics"] = TickerResponseInboxStore.diagnostics(entries) }
        let undelivered = page.filter { waiting || $0.deliveredAt == nil }
        let questions = questions(for: principal, waiting: waiting)
        let expired = expiredQuestions(for: principal)
        result["expired_questions"] = expired.map { ["interaction_id": $0.interactionID, "question_revision": $0.questionRevision.uuidString,
                                                     "status": "expired"] }
        result["questions_for_you"] = questions
        // Notes from MiniBox about the protocol. Not replies: they approve nothing and need no receipt.
        let notes = contractNotes.pending(for: principal.id)
        if !notes.isEmpty { result["contract_notes"] = notes.map { $0.toDictionary() } }
        if waiting { result["timed_out"] = page.isEmpty && questions.isEmpty && expired.isEmpty && notes.isEmpty }
        if page.isEmpty, let question = questions.first {
            result["next"] = ["tool": "ticker_answer", "arguments": ["interaction_id": question["interaction_id"], "question_revision": question["question_revision"]]] as [String: Any]
            result["guidance"] = "Read questions_for_you and choose an action_id for ticker_answer."
        } else if page.isEmpty, !notes.isEmpty {
            result["guidance"] = "Read contract_notes: protocol notes from MiniBox, not replies from Tiago. They approve nothing."
        }
        let via = waiting ? "inbox_wait" : rpcID == nil ? "rest_inbox" : "mcp_inbox"
        let ids = Set(undelivered.map(\.responseID))
        let handed = questions.compactMap { question -> (String, UUID)? in
            guard let id = question["interaction_id"] as? String, let state = store.item(interactionID: id)?.interaction,
                  state.questionDeliveredAt == nil else { return nil }
            return (id, state.questionRevision)
        }
        let notifications = handed + expired.map { ($0.interactionID, $0.questionRevision) }
        let claims = (waiting ? ids : []).union(notifications.map { $0.1 })
        broker.inboxClaims.formUnion(claims)
        let failed: @MainActor @Sendable () -> Void = { [broker] in
            broker.inboxClaims.subtract(claims)
            broker.notifyInbox(principal.id)
        }
        let noteIDs = Set(notes.map(\.id))
        let hook: @MainActor @Sendable () -> Void = { [weak self, broker, store] in
            broker.inboxClaims.subtract(claims)
            if !noteIDs.isEmpty { self?.contractNotes.markDelivered(noteIDs, principalID: principal.id) }
            let now = Date()
            for (id, revision) in notifications {
                guard store.item(interactionID: id)?.interaction?.questionRevision == revision else { continue }
                store.updateInteraction(interactionID: id) {
                    if $0.ownerPrincipalID == principal.id { $0.expiryDeliveredAt = now }
                    else { $0.questionDeliveredAt = now }
                }
            }
            guard !ids.isEmpty else { return }
            do { try inbox.markDelivered(ids, via: via, at: now, retry: waiting) }
            catch { failed(); return }
            for entry in undelivered {
                if entry.deliveredAt != nil {
                    guard let state = store.item(interactionID: entry.interactionID)?.interaction,
                          state.response?.id == entry.responseID, !state.hasReceipt else { continue }
                    store.updateInteraction(interactionID: entry.interactionID) { $0.redeliveryCount = (entry.redeliveryCount ?? 0) + 1 }
                } else {
                    broker.markBoardDelivery(interactionID: entry.interactionID, expectedResponseID: entry.responseID,
                                             via: via, at: now, store: store)
                }
            }
        }
        if let rpcID {
            config.recordMCPActivity(toolName: waiting ? "ticker_wait" : "ticker_inbox", summary: "Read \(page.count) replies", isError: false)
            result = jsonRPCResult(id: rpcID, result: mcpToolJSONResponse(result))
        }
        let delivers = !ids.isEmpty || !notifications.isEmpty || !noteIDs.isEmpty
        return .json(result, onTransportFailed: claims.isEmpty ? nil : failed, onTransportDelivered: delivers ? hook : nil)
    }

    private func canRemove(_ item: TickerItem, principal: TickerAuthenticatedPrincipal, includePinned: Bool) -> Bool {
        let owner = item.interaction?.ownerPrincipalID ?? item.authenticatedPrincipalID
        return (owner ?? "local") == principal.id && (!item.isPinned || (includePinned && owner == principal.id))
    }

    private func routeRESTCommon(
        _ request: TickerHTTPRequest,
        cleanPath: String,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        if cleanPath == "/api/inbox", request.method == "GET" {
            return inboxResponse(Self.parseQueryParameters(from: request.path), principal: principal, request: request)
        }
        if cleanPath == "/api/v1/capabilities", request.method == "GET" {
            protocolDeltaTracker.markSeen(clientKey: protocolClientKey(request: request, principal: principal))
            let baseURL = resolvedBaseURL(for: request)
            var manifest = MiniBoxCapabilityRegistry.manifestDictionary(
                serverVersion: Self.serverVersion,
                serverPort: config.mcpPort
            )
            manifest["endpoints"] = [
                "health": "\(baseURL)/health",
                "mcp": "\(baseURL)/mcp",
                "capabilities": "\(baseURL)/api/v1/capabilities",
                "instructions": "\(baseURL)/api/v1/instructions",
                "rest_items": "\(baseURL)/api/items",
                "interactions": "\(baseURL)/api/interactions"
            ]
            return .json(manifest)
        }
        if cleanPath == "/api/v1/skill.md", request.method == "GET" {
            let baseURL = resolvedBaseURL(for: request)
            return TickerHTTPResponse(statusCode: 200, statusText: "OK", contentType: "text/markdown; charset=utf-8",
                                      body: Data(MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(baseURL: baseURL).utf8))
        }
        if (cleanPath == "/api/v1/protocol-health" && request.method == "GET")
            || (cleanPath == "/api/v1/verify-2way" && request.method == "POST") {
            guard !Self.hasRemoteIngress(request) else {
                return .json(["error": "Local diagnostics only. Connect from this Mac using loopback."], statusCode: 403, statusText: "Forbidden")
            }
            let authenticated = !principal.isLegacyToken || principal.id == "legacy"
            if request.method == "POST" && !authenticated {
                return .json(["error": "Bearer authentication required."], statusCode: 401, statusText: "Unauthorized")
            }
            guard let entries = try? TickerResponseInboxStore(board: store).entries(for: principal) else {
                return .json(["error": "Cannot read inbox."], statusCode: 500, statusText: "Internal Server Error")
            }
            var payload = TickerResponseInboxStore.diagnostics(entries)
            payload.merge(metrics[principal.id, default: .init()].payload(entries: entries, since: sessionStart)) { _, new in new }
            payload["ok"] = true
            payload["authenticated"] = authenticated
            payload["principal_id"] = principal.id
            payload["inbox_ready"] = true
            payload["skill"] = "minibox-2way"
            if request.method == "POST" {
                payload["handshake"] = "authenticated"
                if let body = request.json,
                   let nonce = body["nonce"] as? String {
                    payload["nonce"] = nonce
                }
            }
            return .json(payload)
        }

        // REST API: /api/v1/instructions
        if cleanPath == "/api/v1/instructions" {
            if request.method == "GET" {
                return handleRESTGetInstructions(request, principal: principal)
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        // REST API: /api/responses/stream (live SSE stream)
        if cleanPath == "/api/responses/stream" {
            if request.method == "GET" {
                return handleRESTResponsesSSEStream(principal: principal)
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        // REST API: /api/templates
        if cleanPath == "/api/templates" {
            switch request.method {
            case "GET":
                let templates = templateStore.allTemplates.map { $0.toDictionary() }
                return .json([
                    "count": templates.count,
                    "templates": templates,
                    "supported_block_types": Self.supportedBlockTypeNames
                ])

            case "POST":
                return handleRESTSaveTemplate(body: request.body)

            default:
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }
        }

        // REST API: /api/templates/<id>
        if cleanPath.hasPrefix("/api/templates/") {
            let templateID = String(cleanPath.dropFirst("/api/templates/".count))
            if request.method == "DELETE" {
                if TickerCardTemplate.builtInTemplates.contains(where: { $0.id.lowercased() == templateID.lowercased() }) {
                    return .json(
                        ["error": "Built-in template '\(templateID)' cannot be deleted."],
                        statusCode: 400,
                        statusText: "Bad Request"
                    )
                }
                let removed = templateStore.deleteCustomTemplate(id: templateID)
                if removed {
                    return .json(["ok": true, "deleted_id": templateID, "count": templateStore.allTemplates.count])
                }
                return .json(["error": "Template not found"], statusCode: 404, statusText: "Not Found")
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        // REST API: /api/items
        if cleanPath == "/api/items" {
            switch request.method {
            case "GET":
                let visible = store.activeItems.filter { item in
                    guard let interaction = item.interaction else { return true }
                    return Self.canPrincipal(principal, accessInteraction: interaction)
                }
                let list = visible.map { $0.toDictionary() }
                return .json(["items": list, "count": list.count, "hud_visible": config.isHUDVisible])

            case "POST":
                return handleRESTPostItem(request: request, principal: principal)

            case "DELETE":
                let include = TickerInteractionRuntime.parseBool(request.json?["include_pinned"] ?? Self.parseQueryParameters(from: request.path)["include_pinned"]) == true
                let removed = store.clear(principal: principal.id) { [self] item in
                    !canRemove(item, principal: principal, includePinned: include)
                }
                return .json(["ok": true, "removed": removed])

            default:
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }
        }

        // REST API: /api/items/<id>
        if cleanPath.hasPrefix("/api/items/") {
            let rawID = String(cleanPath.dropFirst("/api/items/".count))
            switch request.method {
            case "PATCH":
                return handleRESTPatchItem(rawID: rawID, body: request.body, principal: principal)

            case "DELETE":
                guard let uuid = UUID(uuidString: rawID) else {
                    return .json(["error": "Invalid item UUID"], statusCode: 400, statusText: "Bad Request")
                }
                let include = TickerInteractionRuntime.parseBool(request.json?["include_pinned"] ?? Self.parseQueryParameters(from: request.path)["include_pinned"]) == true
                if let existing = store.items.first(where: { $0.id == uuid }),
                   !canRemove(existing, principal: principal, includePinned: include) {
                    return .json(
                        ["error": "Forbidden: item is pinned or belongs to another principal. Retry as its owner with include_pinned=true."],
                        statusCode: 403,
                        statusText: "Forbidden"
                    )
                }
                let removed = store.dismiss(id: uuid, principal: principal.id)
                if removed {
                    return .json(["ok": true, "dismissed_id": uuid.uuidString])
                }
                return .json(["error": "Item not found"], statusCode: 404, statusText: "Not Found")

            default:
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }
        }

        // REST API: /api/channels
        if cleanPath == "/api/channels" {
            if request.method == "GET" {
                return .json([
                    "channels": channelsPayload(),
                    "muted_channels": Array(config.mutedChannels).sorted()
                ])
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        // REST API: /api/feeds
        if cleanPath == "/api/feeds" {
            switch request.method {
            case "GET":
                let list = store.feeds.map { $0.toDictionary() }
                return .json(["feeds": list, "count": list.count])

            case "POST":
                return handleRESTAddFeed(body: request.body)

            default:
                return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
            }
        }

        // REST API: /api/feeds/<id>
        if cleanPath.hasPrefix("/api/feeds/") {
            if request.method == "DELETE" {
                let rawID = String(cleanPath.dropFirst("/api/feeds/".count))
                guard let uuid = UUID(uuidString: rawID) else {
                    return .json(["error": "Invalid feed UUID"], statusCode: 400, statusText: "Bad Request")
                }
                let removed = store.removeFeed(id: uuid)
                if removed {
                    return .json(["ok": true, "removed_id": uuid.uuidString, "count": store.feeds.count])
                }
                return .json(["error": "Feed not found"], statusCode: 404, statusText: "Not Found")
            }
            return .json(["error": "Method not allowed"], statusCode: 405, statusText: "Method Not Allowed")
        }

        return .json(["error": "Not found: \(cleanPath)"], statusCode: 404, statusText: "Not Found")
    }

    // MARK: - MCP JSON-RPC 2.0 Dispatch

    private func handleMCPJSONRPCSync(
        request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        switch parseMCPRequest(request: request, principal: principal) {
        case .immediate(let response):
            return response
        case .toolCall(let rpcID, let toolName, let args):
            if let toolResult = executeNativeTool(name: toolName, arguments: args, principal: principal, request: request) {
                let enriched = attachProtocolDeltaIfNeeded(to: toolResult, toolName: toolName, request: request, principal: principal)
                return .json(jsonRPCResult(id: rpcID, result: enriched))
            }
            if Self.asyncOnlyNativeTools.contains(toolName) {
                let msg = "Tool '\(toolName)' requires async dispatch (use handleAsync or live HTTP /mcp)."
                config.recordMCPActivity(toolName: toolName, summary: msg, isError: true)
                return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: msg, isError: true)))
            }
            if MiniBoxMCPRegistry.shared.tool(named: toolName) != nil {
                if !principal.scope.allowsBridgedTools {
                    let msg = "Forbidden: principal token is scoped to Radar tools only"
                    config.recordMCPActivity(toolName: toolName, summary: msg, isError: true)
                    return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: msg, isError: true)))
                }
                let msg = "Tool '\(toolName)' requires async dispatch (use handleAsync or live HTTP /mcp)."
                config.recordMCPActivity(toolName: toolName, summary: msg, isError: true)
                return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: msg, isError: true)))
            }
            config.recordMCPActivity(toolName: toolName, summary: "Unknown tool", isError: true)
            return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: "Unknown tool: \(toolName)", isError: true)))
        }
    }

    private func handleMCPJSONRPCAsync(
        request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) async -> TickerHTTPResponse {
        switch parseMCPRequest(request: request, principal: principal) {
        case .immediate(let response):
            return response
        case .toolCall(let rpcID, let toolName, let args):
            if toolName == "ticker_wait" {
                return await waitForInbox(args, principal: principal, request: request, rpcID: rpcID)
            }
            if let nativeOutcome = await executeNativeToolAsync(
                name: toolName,
                arguments: args,
                principal: principal,
                request: request
            ) {
                if nativeOutcome.unauthorized {
                    return .json(
                        ["error": "Unauthorized — principal revoked during wait"],
                        statusCode: 401,
                        statusText: "Unauthorized"
                    )
                }
                let enriched = attachProtocolDeltaIfNeeded(to: nativeOutcome.result, toolName: toolName, request: request, principal: principal)
                return .json(
                    jsonRPCResult(id: rpcID, result: enriched),
                    onTransportDelivered: nativeOutcome.onTransportDelivered
                )
            }
            if MiniBoxMCPRegistry.shared.tool(named: toolName) != nil {
                if !principal.scope.allowsBridgedTools {
                    let msg = "Forbidden: principal token is scoped to Radar tools only"
                    config.recordMCPActivity(toolName: toolName, summary: msg, isError: true)
                    return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: msg, isError: true)))
                }
                if let bridged = await MiniBoxMCPRegistry.shared.invoke(name: toolName, arguments: args) {
                    let summary = summarizeBridgeResult(toolName: toolName, args: args, resultText: bridged.text, isError: bridged.isError)
                    config.recordMCPActivity(toolName: toolName, summary: summary, isError: bridged.isError)
                    return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: bridged.text, isError: bridged.isError)))
                }
            }
            config.recordMCPActivity(toolName: toolName, summary: "Unknown tool", isError: true)
            return .json(jsonRPCResult(id: rpcID, result: mcpToolResponse(text: "Unknown tool: \(toolName)", isError: true)))
        }
    }

    private enum ParsedMCPDispatch {
        case immediate(TickerHTTPResponse)
        case toolCall(rpcID: Any, toolName: String, arguments: [String: Any])
    }

    private func parseMCPRequest(
        request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> ParsedMCPDispatch {
        guard let json = request.json,
              let method = json["method"] as? String else {
            return .immediate(.json(
                jsonRPCError(id: NSNull(), code: -32700, message: "Parse error: expected JSON-RPC 2.0 object"),
                statusCode: 400,
                statusText: "Bad Request"
            ))
        }

        let id = json["id"]
        let params = json["params"] as? [String: Any] ?? [:]

        // JSON-RPC notifications have no `id`
        if id == nil || method.hasPrefix("notifications/") {
            return .immediate(TickerHTTPResponse(statusCode: 202, statusText: "Accepted"))
        }

        let rpcID = id ?? NSNull()

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String ?? Self.protocolVersion
            let negotiatedVersion = ["2025-03-26", "2024-11-05"].contains(requestedVersion)
                ? requestedVersion
                : Self.protocolVersion
            let result: [String: Any] = [
                "protocolVersion": negotiatedVersion,
                "capabilities": [
                    "tools": ["listChanged": true]
                ],
                "serverInfo": [
                    "name": Self.serverName,
                    "version": Self.serverVersion
                ],
                "instructions": TickerProtocolContract.initializeInstructions
            ]
            return .immediate(.json(jsonRPCResult(id: rpcID, result: result)))

        case "ping":
            return .immediate(.json(jsonRPCResult(id: rpcID, result: [:])))

        case "tools/list":
            return .immediate(.json(jsonRPCResult(id: rpcID, result: ["tools": allToolDefinitions(for: principal)])))

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return .immediate(.json(jsonRPCError(id: rpcID, code: -32602, message: "Missing required param: name")))
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            if toolName == "ticker_answer" {
                return .immediate(answer(args, principal: principal, rpcID: rpcID))
            }
            if toolName == "ticker_inbox" {
                return .immediate(inboxResponse(args, principal: principal, request: request, rpcID: rpcID))
            }
            return .toolCall(rpcID: rpcID, toolName: toolName, arguments: args)

        default:
            return .immediate(.json(jsonRPCError(id: rpcID, code: -32601, message: "Method not found: \(method)")))
        }
    }

    public func allToolDefinitions() -> [[String: Any]] {
        allToolDefinitions(includeBridged: true)
    }

    public func allToolDefinitions(for principal: TickerAuthenticatedPrincipal) -> [[String: Any]] {
        allToolDefinitions(includeBridged: principal.scope.allowsBridgedTools)
    }

    private func allToolDefinitions(includeBridged: Bool) -> [[String: Any]] {
        var defs = Self.toolDefinitions
        guard includeBridged else { return defs }
        var seen = Set(defs.compactMap { $0["name"] as? String })
        for tool in MiniBoxMCPRegistry.shared.tools {
            guard seen.insert(tool.name).inserted else { continue }
            defs.append([
                "name": tool.name,
                "description": tool.description,
                "inputSchema": tool.parsedInputSchema()
            ])
        }
        return defs
    }

    // MARK: - Native MCP Tool Execution (Async & Sync)

    private static let asyncOnlyNativeTools: Set<String> = [
        "ticker_ask",
        "ticker_wait",
        "ticker_get_response"
    ]

    private struct AsyncNativeToolOutcome {
        let result: [String: Any]
        let unauthorized: Bool
        let onTransportDelivered: (@MainActor @Sendable () -> Void)?

        init(
            result: [String: Any],
            unauthorized: Bool = false,
            onTransportDelivered: (@MainActor @Sendable () -> Void)? = nil
        ) {
            self.result = result
            self.unauthorized = unauthorized
            self.onTransportDelivered = onTransportDelivered
        }
    }

    private func executeNativeToolAsync(
        name: String,
        arguments: [String: Any],
        principal: TickerAuthenticatedPrincipal,
        request: TickerHTTPRequest
    ) async -> AsyncNativeToolOutcome? {
        switch name {
        case "ticker_get_response":
            broker.noteHeartbeat(principalID: principal.id)
            guard let interactionID = Self.nonEmptyString(arguments["interaction_id"]) else {
                let err = mcpFailure("Missing interaction_id.")
                config.recordMCPActivity(toolName: name, summary: "Missing interaction_id", isError: true)
                return AsyncNativeToolOutcome(result: err)
            }
            let waitMs = Self.clampedWaitMs(intValue(arguments["wait_ms"]) ?? 0)
            let outcome = await broker.waitForResponse(
                interactionID: interactionID,
                principalID: principal.id,
                waitMs: waitMs,
                store: store
            )
            guard isPrincipalStillActive(principal, request: request) else {
                config.recordMCPActivity(toolName: name, summary: "Revoked during wait: \(interactionID)", isError: true)
                return AsyncNativeToolOutcome(result: [:], unauthorized: true)
            }
            let result = mcpResponse(forWaitOutcome: outcome)
            let isError = (result["isError"] as? Bool) ?? false
            let summary: String
            if outcome.notFound {
                summary = "Interaction \(interactionID) not found"
            } else if outcome.forbidden {
                summary = "Forbidden: \(interactionID)"
            } else if outcome.status == .responded, let act = outcome.response?.actionID {
                summary = "Responded '\(act)' on \(interactionID)"
            } else {
                summary = "Status '\(outcome.status.rawValue)'\(outcome.timedOut ? " (timed_out)" : "") for \(interactionID)"
            }
            config.recordMCPActivity(toolName: name, summary: summary, isError: isError)
            let onDelivered = makeResponseDeliveryHook(
                for: outcome,
                via: "mcp_poll"
            )
            return AsyncNativeToolOutcome(result: result, onTransportDelivered: onDelivered)

        case "ticker_ask":
            broker.noteHeartbeat(principalID: principal.id)
            let creation = createInteractiveCard(
                mcpTool: name,
                arguments: arguments,
                principal: principal,
                defaultSource: principal.displayName,
                defaultPriority: .urgent,
                synthesizeDefaultAskActionsIfEmpty: true,
                remoteTailscalePeerIP: verifiedTailscaleSenderIP(for: request)
            )
            switch creation {
            case .failure(let err):
                let resp = mcpToolJSONResponse(postError(err, arguments, principal), isError: true)
                config.recordMCPActivity(toolName: name, summary: err.summary, isError: true)
                return AsyncNativeToolOutcome(result: resp)

            case .success(let created):
                let issuedKey = issueKey(for: principal, request: request)
                let waitMs = Self.clampedWaitMs(intValue(arguments["wait_ms"]) ?? 15_000)
                let outcome = await broker.waitForResponse(
                    interactionID: created.interactionID,
                    principalID: principal.id,
                    waitMs: waitMs,
                    store: store
                )
                guard isPrincipalStillActive(principal, request: request, issuedKey: issuedKey) else {
                    config.recordMCPActivity(toolName: name, summary: "Revoked during wait: \(created.interactionID)", isError: true)
                    return AsyncNativeToolOutcome(result: [:], unauthorized: true)
                }
                var payload = waitPayload(outcome)
                if outcome.status.isOpen && !outcome.superseded { addListener(to: &payload, principal: principal) }
                let advisories = postAdvisories(arguments, principal: principal, item: store.item(interactionID: created.interactionID),
                                                replay: created.idempotentReplay)
                payload.merge(advisories) { _, new in new }
                payload["session_key"] = issuedKey
                payload["interaction_id"] = created.interactionID
                payload["item_id"] = created.itemID.uuidString
                payload["provenance"] = created.provenance
                payload["idempotent_replay"] = created.idempotentReplay
                if created.rewrittenRemoteLocalhostURLs > 0 {
                    payload["rewritten_remote_localhost_urls"] = created.rewrittenRemoteLocalhostURLs
                }
                if let expiresAt = created.expiresAt {
                    payload["expires_at"] = Self.iso8601String(expiresAt)
                }
                let isErr = outcome.notFound || outcome.forbidden
                let summary: String
                if outcome.status == .responded, let act = outcome.response?.actionID {
                    summary = "Answered '\(act)' for \(truncatedSummary(created.headline))"
                } else {
                    summary = "Asked (\(outcome.status.rawValue)\(outcome.timedOut ? ", wait timed out" : "")): \(truncatedSummary(created.headline))"
                }
                config.recordMCPActivity(toolName: name, summary: summary, isError: isErr)
                let onDelivered = makeResponseDeliveryHook(
                    for: outcome,
                    via: "mcp_ask"
                )
                return AsyncNativeToolOutcome(
                    result: mcpToolJSONResponse(payload, isError: isErr),
                    onTransportDelivered: onDelivered
                )
            }

        default:
            guard let syncResult = executeNativeTool(name: name, arguments: arguments, principal: principal, request: request) else {
                return nil
            }
            return AsyncNativeToolOutcome(result: syncResult)
        }
    }

    private func executeNativeTool(
        name: String,
        arguments: [String: Any],
        principal: TickerAuthenticatedPrincipal,
        request: TickerHTTPRequest
    ) -> [String: Any]? {
        let response: [String: Any]
        let activitySummary: String

        switch name {
        case "minibox_agent_instructions":
            let format = ((arguments["format"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? "json"
            let baseURL = resolvedBaseURL(for: request)
            let snapshot = makeInstructionSnapshot(for: request, principal: principal)
            let templates = templateStore.allTemplates
            if format == "skill" || format == "skill.md" {
                var guide = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(baseURL: baseURL)
                guide += "\n" + TickerProtocolContract.originInstructions
                if let remote = principalStore.tailnetURL {
                    guide += "\nOther Macs use \(remote)/mcp with their own Keychain bearer."
                }
                response = mcpToolResponse(text: guide, isError: false)
                activitySummary = "Served minibox-2way skill"
            } else if format == "markdown" || format == "md" || format == "text" {
                let md = TickerInstructionPackBuilder.enrichedClaudeMarkdownSnippet(
                    snapshot: snapshot,
                    templates: templates
                )
                response = mcpToolResponse(text: md, isError: false)
                activitySummary = "Served standing instructions (markdown)"
            } else {
                let json = TickerInstructionPackBuilder.enrichedInstructionsJSON(
                    snapshot: snapshot,
                    templates: templates
                )
                let count = TickerInstructionPackBuilder.allInteractiveToolSummaries(extraTools: snapshot.extraTools).count
                response = mcpToolResponse(text: json, isError: false)
                activitySummary = "Served standing instructions (json, \(count) tools)"
            }

        case "ticker_post":
            let postResult = executeTickerPost(
                mcpTool: name,
                arguments: arguments,
                principal: principal,
                defaultSource: principal.displayName,
                remoteTailscalePeerIP: verifiedTailscaleSenderIP(for: request)
            )
            switch postResult {
            case .failure(let err):
                config.recordMCPActivity(toolName: name, summary: err.summary, isError: true)
                return mcpToolJSONResponse(postError(err, arguments, principal), isError: true)
            case .success(let posted):
                var payload: [String: Any] = [
                    "posted": true,
                    "updated": posted.wasUpdated,
                    "item": posted.item.toDictionary(),
                    "active_count": store.activeItems.count,
                    "hud_visible": config.isHUDVisible
                ]
                payload["session_key"] = issueKey(for: principal, request: request)
                if posted.rewrittenRemoteLocalhostURLs > 0 {
                    payload["rewritten_remote_localhost_urls"] = posted.rewrittenRemoteLocalhostURLs
                }
                if let interaction = posted.item.interaction {
                    payload["interaction_id"] = interaction.interactionID
                    payload["status"] = interaction.effectiveStatus.rawValue
                    payload["provenance"] = interaction.provenance
                    if let expiresAt = interaction.expiresAt {
                        payload["expires_at"] = Self.iso8601String(expiresAt)
                    }
                    if posted.idempotentReplay {
                        payload["idempotent_replay"] = true
                    }
                }
                payload.merge(postAdvisories(arguments, principal: principal, item: posted.item, replay: posted.idempotentReplay)) { _, new in new }
                response = mcpToolJSONResponse(guided(payload, item: posted.item))
                let verb = posted.wasUpdated ? "Updated" : "Posted"
                activitySummary = "\(verb) [\(posted.item.priority.rawValue)] #\(posted.item.channel): \(truncatedSummary(posted.item.text))"
            }

        case "ticker_post_interactive":
            broker.noteHeartbeat(principalID: principal.id)
            let creation = createInteractiveCard(
                mcpTool: name,
                arguments: arguments,
                principal: principal,
                defaultSource: principal.displayName,
                defaultPriority: .urgent,
                synthesizeDefaultAskActionsIfEmpty: false,
                remoteTailscalePeerIP: verifiedTailscaleSenderIP(for: request)
            )
            switch creation {
            case .failure(let err):
                config.recordMCPActivity(toolName: name, summary: err.summary, isError: true)
                return mcpToolJSONResponse(postError(err, arguments, principal), isError: true)
            case .success(let created):
                response = mcpToolJSONResponse(createdPayload(created, arguments, principal: principal, request: request))
                let verb = created.idempotentReplay ? "Replayed" : "Posted interactive"
                activitySummary = "\(verb) \(created.interactionID): \(truncatedSummary(created.headline))"
            }

        case "ticker_cancel_interaction":
            guard let interactionID = Self.nonEmptyString(arguments["interaction_id"]) else {
                config.recordMCPActivity(toolName: name, summary: "Missing interaction_id", isError: true)
                return mcpToolResponse(text: "Error: 'interaction_id' is required.", isError: true)
            }
            let outcome = broker.cancelInteraction(
                interactionID: interactionID,
                principalID: principal.id,
                store: store
            )
            if outcome.notFound {
                var payload = waitPayload(outcome)
                payload["error"] = "Interaction '\(interactionID)' not found."
                config.recordMCPActivity(toolName: name, summary: "Interaction not found", isError: true)
                return mcpToolJSONResponse(payload, isError: true)
            }
            if outcome.forbidden {
                var payload = waitPayload(outcome)
                payload["error"] = "Forbidden: interaction '\(interactionID)' belongs to another principal. Retry with the posting session_id and its key if enabled."
                config.recordMCPActivity(toolName: name, summary: "Forbidden cancel", isError: true)
                return mcpToolJSONResponse(payload, isError: true)
            }
            var payload = waitPayload(outcome)
            payload["cancelled"] = (outcome.status == .cancelled)
            response = mcpToolJSONResponse(payload)
            activitySummary = "Cancelled \(interactionID) (status: \(outcome.status.rawValue))"

        case "ticker_reply":
            guard let id = Self.nonEmptyString(arguments["interaction_id"]) else {
                return mcpFailure("Missing interaction_id.")
            }
            let result = reply(interactionID: id, json: arguments, principal: principal)
            response = mcpToolJSONResponse(result.payload, isError: result.statusCode >= 400)
            activitySummary = "Reply to \(id)"

        case "ticker_templates":
            let action = ((arguments["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? "list"
            switch action {
            case "", "list":
                let all = templateStore.allTemplates
                response = mcpToolJSONResponse([
                    "action": "list",
                    "count": all.count,
                    "built_in_count": TickerCardTemplate.builtInTemplates.count,
                    "custom_count": templateStore.customTemplates.count,
                    "supported_block_types": Self.supportedBlockTypeNames,
                    "templates": all.map { $0.toDictionary() }
                ])
                activitySummary = "Listed \(all.count) template(s)"

            case "save":
                guard let parsed = TickerCardTemplate.parse(from: arguments) else {
                    config.recordMCPActivity(toolName: name, summary: "Invalid template payload", isError: true)
                    return mcpToolResponse(text: "Error: 'name' (or 'id') is required to save a template.", isError: true)
                }
                let saved = templateStore.saveCustomTemplate(parsed)
                response = mcpToolJSONResponse([
                    "action": "save",
                    "saved": true,
                    "template": saved.toDictionary(),
                    "count": templateStore.allTemplates.count
                ])
                activitySummary = "Saved template '\(saved.id)'"

            case "delete":
                guard let id = Self.nonEmptyString(arguments["id"]) else {
                    config.recordMCPActivity(toolName: name, summary: "Missing template id", isError: true)
                    return mcpToolResponse(text: "Error: 'id' is required to delete a template.", isError: true)
                }
                if TickerCardTemplate.builtInTemplates.contains(where: { $0.id.lowercased() == id.lowercased() }) {
                    config.recordMCPActivity(toolName: name, summary: "Cannot delete built-in template", isError: true)
                    return mcpToolResponse(text: "Error: built-in template '\(id)' cannot be deleted.", isError: true)
                }
                let deleted = templateStore.deleteCustomTemplate(id: id)
                if !deleted {
                    config.recordMCPActivity(toolName: name, summary: "Template '\(id)' not found", isError: true)
                    return mcpToolResponse(text: "Template '\(id)' not found.", isError: true)
                }
                response = mcpToolJSONResponse([
                    "action": "delete",
                    "deleted": true,
                    "id": id,
                    "count": templateStore.allTemplates.count
                ])
                activitySummary = "Deleted template '\(id)'"

            default:
                config.recordMCPActivity(toolName: name, summary: "Unsupported action '\(action)'", isError: true)
                return mcpToolResponse(
                    text: "Error: unsupported action '\(action)'. Expected 'list', 'save', or 'delete'.",
                    isError: true
                )
            }

        case "ticker_heartbeat":
            let sessionID = Self.nonEmptyString(arguments["session_id"])
            broker.noteHeartbeat(principalID: principal.id, sessionID: sessionID)
            let pendingCount = store.pendingActionItems.filter { item in
                guard let interaction = item.interaction else { return false }
                return Self.canPrincipal(principal, accessInteraction: interaction)
            }.count
            var payload: [String: Any] = [
                "ok": true,
                "principal": principal.displayName,
                "principal_id": principal.id,
                "active_pending_interactions": pendingCount,
                "timestamp": Self.iso8601String(Date())
            ]
            if let sessionID {
                payload["session_id"] = sessionID
            }
            payload["session_key"] = issueKey(for: principal, request: request)
            payload.merge(postAdvisories([:], principal: principal)) { _, new in new }
            response = mcpToolJSONResponse(payload)
            activitySummary = "Heartbeat (\(principal.displayName), \(pendingCount) pending)"

        case "ticker_update":
            let uuid: UUID
            if let raw = Self.nonEmptyString(arguments["id"]) {
                guard let parsed = UUID(uuidString: raw) else { return mcpFailure("Invalid item UUID.") }
                uuid = parsed
            } else if let key = Self.nonEmptyString(arguments["dedupe_key"]),
                      let item = store.items.first(where: { $0.dedupeKey == key }) {
                uuid = item.id
            } else {
                return mcpFailure("Provide an existing id or dedupe_key.")
            }
            let result = update(uuid: uuid, json: arguments, principal: principal)
            response = mcpToolJSONResponse(result.payload, isError: result.statusCode >= 400)
            activitySummary = "Update item \(uuid)"

        case "ticker_list":
            let includeExpired = (arguments["include_expired"] as? Bool) ?? false
            let sourceFilter = (arguments["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let rawChannelFilter = (arguments["channel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let limit = max(1, min(intValue(arguments["limit"]) ?? 30, 100))

            var candidates = (includeExpired ? store.items : store.activeItems).filter { item in
                guard let interaction = item.interaction else { return true }
                return Self.canPrincipal(principal, accessInteraction: interaction)
            }
            if let sourceFilter, !sourceFilter.isEmpty {
                candidates = candidates.filter { $0.source.lowercased() == sourceFilter }
            }
            if let rawChannelFilter, !rawChannelFilter.isEmpty {
                let normalizedChannel = TickerItem.normalizeChannel(rawChannelFilter)
                candidates = candidates.filter { $0.channel == normalizedChannel }
            }
            let slice = Array(candidates.prefix(limit))
            response = mcpToolJSONResponse([
                "count": slice.count,
                "hud_visible": config.isHUDVisible,
                "items": slice.map { $0.toDictionary() }
            ])
            activitySummary = "Returned \(slice.count) active item(s)"

        case "ticker_dismiss":
            let include = arguments["include_pinned"] as? Bool == true
            let rawID = (arguments["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawDedupeKey = (arguments["dedupe_key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            if let rawID, !rawID.isEmpty {
                guard let uuid = UUID(uuidString: rawID) else {
                    response = mcpToolResponse(text: "Error: valid UUID 'id' is required.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Invalid UUID", isError: true)
                    return response
                }
                if let existing = store.items.first(where: { $0.id == uuid }),
                   !canRemove(existing, principal: principal, includePinned: include) {
                    response = mcpToolResponse(
                        text: "Forbidden: item is pinned or belongs to another principal. Retry as its owner with include_pinned=true, using the posting session_id and its key if enabled.",
                        isError: true
                    )
                    config.recordMCPActivity(toolName: name, summary: "Forbidden dismiss", isError: true)
                    return response
                }
                let removed = store.dismiss(id: uuid, principal: principal.id)
                if !removed {
                    response = mcpToolResponse(text: "Item \(rawID) not found on board.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Item not found", isError: true)
                    return response
                }
                response = mcpToolJSONResponse([
                    "dismissed": true,
                    "id": uuid.uuidString,
                    "active_count": store.activeItems.count
                ])
                activitySummary = "Dismissed item \(uuid.uuidString.prefix(8))"
            } else if let key = rawDedupeKey, !key.isEmpty {
                let matching = store.items.filter { $0.dedupeKey == key }
                if matching.contains(where: { !canRemove($0, principal: principal, includePinned: include) }) {
                    response = mcpToolResponse(
                        text: "Forbidden: item with dedupe_key '\(key)' belongs to an interaction owned by another principal. Reuse the original session or choose a different dedupe_key.",
                        isError: true
                    )
                    config.recordMCPActivity(toolName: name, summary: "Forbidden dismiss", isError: true)
                    return response
                }
                let removed = store.dismiss(dedupeKey: key, principal: principal.id)
                if !removed {
                    response = mcpToolResponse(text: "Item with dedupe_key '\(key)' not found on board.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Key '\(key)' not found", isError: true)
                    return response
                }
                response = mcpToolJSONResponse([
                    "dismissed": true,
                    "dedupe_key": key,
                    "active_count": store.activeItems.count
                ])
                activitySummary = "Dismissed key '\(key)'"
            } else {
                response = mcpToolResponse(text: "Error: valid UUID 'id' or 'dedupe_key' is required.", isError: true)
                config.recordMCPActivity(toolName: name, summary: "Missing id or dedupe_key", isError: true)
                return response
            }

        case "ticker_clear":
            let keepPinned = (arguments["keep_pinned"] as? Bool) ?? false
            let rawChannel = (arguments["channel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetChannel = (rawChannel?.isEmpty == false) ? rawChannel : nil
            let include = arguments["include_pinned"] as? Bool == true
            let removed = store.clear(keepPinned: keepPinned, channel: targetChannel, principal: principal.id) { [self] item in
                !canRemove(item, principal: principal, includePinned: include)
            }
            var payload: [String: Any] = [
                "cleared": true,
                "removed_count": removed,
                "remaining_count": store.activeItems.count
            ]
            if let targetChannel {
                payload["channel"] = TickerItem.normalizeChannel(targetChannel)
            }
            response = mcpToolJSONResponse(payload)
            activitySummary = "Cleared \(removed) item(s)"

        case "ticker_channels":
            let action = ((arguments["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? "list"
            switch action {
            case "", "list":
                response = mcpToolJSONResponse([
                    "action": "list",
                    "channels": channelsPayload(),
                    "muted_channels": Array(config.mutedChannels).sorted()
                ])
                activitySummary = "Listed channels"

            case "mute", "unmute":
                guard let rawChannel = arguments["channel"] as? String,
                      !rawChannel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    response = mcpToolResponse(text: "Error: 'channel' is required for action '\(action)'.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Missing channel", isError: true)
                    return response
                }
                let normalized = TickerItem.normalizeChannel(rawChannel)
                config.setChannelMuted(normalized, muted: action == "mute")
                response = mcpToolJSONResponse([
                    "action": action,
                    "channel": normalized,
                    "muted": config.isChannelMuted(normalized),
                    "channels": channelsPayload(),
                    "muted_channels": Array(config.mutedChannels).sorted()
                ])
                activitySummary = "\(action.capitalized) #\(normalized)"

            default:
                response = mcpToolResponse(text: "Error: unsupported action '\(action)'. Expected 'list', 'mute', or 'unmute'.", isError: true)
                config.recordMCPActivity(toolName: name, summary: "Unsupported action '\(action)'", isError: true)
                return response
            }

        case "ticker_subscribe_feed":
            let action = ((arguments["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? "list"
            switch action {
            case "", "list":
                response = mcpToolJSONResponse([
                    "action": "list",
                    "count": store.feeds.count,
                    "feeds": store.feeds.map { $0.toDictionary() }
                ])
                activitySummary = "Listed \(store.feeds.count) feed(s)"

            case "add":
                guard let rawName = arguments["name"] as? String,
                      !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    response = mcpToolResponse(text: "Error: 'name' is required to add a feed.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Missing feed name", isError: true)
                    return response
                }
                guard let rawURL = arguments["url"] as? String,
                      let parsedURL = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                      let scheme = parsedURL.scheme?.lowercased(),
                      ["http", "https"].contains(scheme) else {
                    response = mcpToolResponse(text: "Error: valid http/https 'url' is required to add a feed.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Invalid feed url", isError: true)
                    return response
                }
                let channel = (arguments["channel"] as? String) ?? "news"
                let refreshMinutes = intValue(arguments["refresh_minutes"]) ?? 15
                let maxItems = intValue(arguments["max_items"]) ?? 6

                let subscription = TickerFeedSubscription(
                    name: rawName,
                    urlString: parsedURL.absoluteString,
                    channel: channel,
                    refreshMinutes: refreshMinutes,
                    maxItems: maxItems
                )
                let saved = store.addFeed(subscription)
                response = mcpToolJSONResponse([
                    "action": "add",
                    "subscribed": true,
                    "feed": saved.toDictionary(),
                    "feed_count": store.feeds.count
                ])
                activitySummary = "Subscribed feed '\(saved.name)'"

            case "remove":
                guard let rawID = arguments["id"] as? String,
                      let uuid = UUID(uuidString: rawID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    response = mcpToolResponse(text: "Error: valid UUID 'id' is required to remove a feed.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Invalid feed UUID", isError: true)
                    return response
                }
                let removed = store.removeFeed(id: uuid)
                if !removed {
                    response = mcpToolResponse(text: "Feed \(rawID) not found.", isError: true)
                    config.recordMCPActivity(toolName: name, summary: "Feed not found", isError: true)
                    return response
                }
                response = mcpToolJSONResponse([
                    "action": "remove",
                    "removed": true,
                    "id": uuid.uuidString,
                    "feed_count": store.feeds.count
                ])
                activitySummary = "Removed feed \(uuid.uuidString.prefix(8))"

            default:
                response = mcpToolResponse(text: "Error: unsupported action '\(action)'. Expected 'list', 'add', or 'remove'.", isError: true)
                config.recordMCPActivity(toolName: name, summary: "Unsupported action '\(action)'", isError: true)
                return response
            }

        case "ticker_set_visible":
            guard let visible = arguments["visible"] as? Bool else {
                response = mcpToolResponse(text: "Error: boolean 'visible' is required.", isError: true)
                config.recordMCPActivity(toolName: name, summary: "Missing boolean 'visible'", isError: true)
                return response
            }
            if !visible && isHUDProtected() {
                return mcpToolJSONResponse(["hud_visible": true, "suppressed_while_editing": true,
                                            "active_count": store.activeItems.count])
            }
            config.isHUDVisible = visible
            onSetHUDVisible?(visible)
            let actualVisible = config.isHUDVisible
            response = mcpToolJSONResponse(["hud_visible": actualVisible, "active_count": store.activeItems.count])
            activitySummary = actualVisible ? "Showed HUD" : "Hid HUD"

        case "ticker_set_hud_layout":
            guard principal.scope == .fullSuite else {
                let err = mcpToolResponse(
                    text: "Forbidden: ticker_set_hud_layout requires a Full Suite principal (current scope: \(principal.scope.rawValue)).",
                    isError: true
                )
                config.recordMCPActivity(toolName: name, summary: "Forbidden HUD layout write (\(principal.displayName))", isError: true)
                return err
            }

            let (command, ignored) = TickerHUDCommand.parse(arguments: arguments, currentScale: config.readingScale)
            guard command.hasChanges else {
                let reason = ignored.isEmpty ? "" : " No effect: \(ignored.joined(separator: ", "))."
                let err = mcpToolResponse(
                    text: "Error: provide at least one valid layout parameter ('view_mode' \(TickerHUDPresentation.allCases.map(\.rawValue).joined(separator: ", ")), 'focus_filter', 'dnd_enabled', 'density', 'reading_scale', 'mute_channels', 'unmute_channels', 'auto_promote_interactive_to_inbox', or 'instruction').\(reason)",
                    isError: true
                )
                config.recordMCPActivity(toolName: name, summary: "Empty layout patch", isError: true)
                return err
            }
            if let onHUDCommand { onHUDCommand(command) }
            else { command.applyPreferences(config: config, urgency: urgencyStore) }

            var payload: [String: Any] = [
                "ok": true,
                "summary": command.summary,
                "view_mode": hudPresentation().rawValue,
                "focus_filter": config.focusFilter.rawValue,
                "dnd_enabled": urgencyStore.dndEnabled,
                "density": config.displayScale.preference.density.rawValue,
                "reading_scale": config.readingScale,
                "muted_channels": Array(config.mutedChannels).sorted(),
                "auto_promote_interactive_to_inbox": config.autoPromoteInteractiveToInbox
            ]
            if !ignored.isEmpty { payload["ignored"] = ignored }
            response = mcpToolJSONResponse(payload)
            activitySummary = command.summary

        case "ticker_status":
            guard let entries = try? TickerResponseInboxStore(board: store).entries(for: principal) else {
                return mcpFailure("Cannot read inbox.")
            }
            let health = metrics[principal.id, default: .init()].payload(entries: entries, since: sessionStart)
            response = mcpToolJSONResponse(health.merging([
                "service": Self.serverName,
                "version": Self.serverVersion,
                "hud_visible": config.isHUDVisible,
                "view_mode": hudPresentation().rawValue,
                "dnd_enabled": urgencyStore.dndEnabled,
                "density": config.displayScale.preference.density.rawValue,
                "reading_scale": config.readingScale,
                "auto_promote_interactive_to_inbox": config.autoPromoteInteractiveToInbox,
                "focus_filter": config.focusFilter.rawValue,
                "active_items": store.activeItems.count,
                "pending_interactions": store.pendingActionItems.count,
                "sources": store.distinctSources,
                "channels": store.distinctChannels,
                "muted_channels": Array(config.mutedChannels).sorted(),
                "feed_count": store.feeds.count,
                "template_count": templateStore.allTemplates.count,
                "tool_count": allToolDefinitions(for: principal).count,
                "principal_id": principal.id,
                "principal_scope": principal.scope.rawValue,
                "port": config.mcpPort
            ]) { _, new in new })
            activitySummary = "Read hub status"

        default:
            return nil
        }

        let isError = (response["isError"] as? Bool) ?? false
        config.recordMCPActivity(toolName: name, summary: activitySummary, isError: isError)
        return response
    }

    // MARK: - Unified Post & Interactive Card Creation

    private func guided(_ payload: [String: Any], item: TickerItem?) -> [String: Any] {
        var result = payload
        guard let item, let state = item.interaction else {
            if let pending = (payload["pending_human_replies"] as? [[String: Any]])?.first,
               let id = pending["item_id"] as? String, let responseID = pending["response_id"] as? String {
                if pending["action_id"] as? String == TickerCardAction.needMoreContext.id {
                    result["next"] = ["tool": "ticker_inbox", "arguments": [:] as [String: Any]] as [String: Any]
                } else {
                    result["next"] = ["tool": "ticker_update", "arguments": [
                        "id": id, "response_id": responseID, "agent_receipt_phase": "received"
                    ]] as [String: Any]
                }
                result["guidance"] = payload["protocol_warning"]
                return result
            }
            result["next"] = NSNull()
            result["guidance"] = "Check ticker_inbox before ending your turn. He can write back on plain updates."
            return result
        }
        result["interaction_id"] = state.interactionID
        result["item_id"] = item.id.uuidString
        result["question_revision"] = state.questionRevision.uuidString
        result["response_id"] = state.response?.id.uuidString
        if state.ownerPrincipalID.hasPrefix("local") {
            result["session_key_required"] = principalStore.sessionDigest(state.ownerPrincipalID) != nil
        }
        return result.merging(TickerProtocolContract.guidance(
            interactionID: state.interactionID, itemID: item.id, status: state.effectiveStatus,
            responseID: state.response?.id, phase: state.agentReceipt?.declaredByAgent == true ? state.agentReceipt?.phase.rawValue : nil,
            multiTurn: state.multiTurn, needsContext: state.response?.asksForContext == true
        )) { _, new in new }
    }

    private func waitPayload(_ outcome: TickerWaitOutcome) -> [String: Any] {
        var result = outcome.toDictionary()
        if outcome.superseded { return result }
        guard !outcome.forbidden, !outcome.notFound, let itemID = outcome.itemID else {
            result["next"] = NSNull()
            result["guidance"] = "Check the interaction ID and authenticated principal."
            return result
        }
        // A waiter can resume after the next turn has already started. Bind guidance to its own answer.
        let state = store.items.first { $0.id == itemID }?.interaction
        result["question_revision"] = state?.questionRevision.uuidString
        result["response_id"] = outcome.response?.id.uuidString
        if let owner = state?.ownerPrincipalID, owner.hasPrefix("local") {
            result["session_key_required"] = principalStore.sessionDigest(owner) != nil
        }
        let phase = state?.response?.id == outcome.response?.id && state?.agentReceipt?.declaredByAgent == true
            ? state?.agentReceipt?.phase.rawValue : nil
        if outcome.timedOut, let state, let item = store.items.first(where: { $0.id == itemID }) {
            let others = waitingReplies(owner: state.ownerPrincipalID).filter { $0.interactionID != state.interactionID }
            if !others.isEmpty {
                return result.merging(["pending_human_replies": others.map(Self.waitingRow),
                                       "next": ["tool": "ticker_inbox", "arguments": [:] as [String: Any]] as [String: Any],
                                       "guidance": "He wrote to you about another message. Read ticker_inbox and answer, then keep waiting here."]) { _, new in new }
            }
            let missing = state.status.isOpen ? reader.missingToAsk(item) : []
            if !missing.isEmpty {
                return result.merging(["missing_for_human": missing,
                                       "next": ["tool": "ticker_update", "arguments": ["id": itemID.uuidString]] as [String: Any],
                                       "guidance": "His private AI read this first and these facts are missing: \(missing.joined(separator: "; ")). Send full_content again with them included, then keep waiting with ticker_get_response."]) { _, new in new }
            }
        }
        return result.merging(TickerProtocolContract.guidance(
            interactionID: outcome.interactionID, itemID: itemID, status: outcome.status,
            responseID: outcome.response?.id, phase: phase, multiTurn: state?.multiTurn == true,
            needsContext: outcome.response?.asksForContext == true
        )) { _, new in new }
    }

    private func addListener(to payload: inout [String: Any], principal: TickerAuthenticatedPrincipal) {
        guard principal.id.hasPrefix("local:") else { return }
        var next = payload["next"] as? [String: Any] ?? [:]
        let url = config.mcpPort == 4789 ? "" : " --url http://127.0.0.1:\(config.mcpPort)"
        let session = principal.id.dropFirst(6)
        if let command = listenerCommand() {
            next["listen"] = "\(command) --session-id \(session)\(url)"
        } else {
            next["listen_unavailable"] = "No minibox-listen script was found on this Mac. Wait with GET /api/inbox/wait?session_id=\(session) (up to 55000 ms) or ticker_wait, recover with ticker_inbox, or post with a t3code origin."
        }
        payload["next"] = next
    }

    /// The installed `~/.minibox/bin/minibox-listen` when the harness installed it, else the copy
    /// build-app.sh bundles in MiniBox.app's Resources. Nil when neither file exists, so an agent
    /// is never told to run a missing command.
    nonisolated static func resolveListenerCommand(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        resources: URL? = Bundle.main.resourceURL,
        fileManager: FileManager = .default
    ) -> String? {
        let candidates = [home.appendingPathComponent(".minibox/bin/minibox-listen").path,
                          resources?.appendingPathComponent("minibox-listen.sh").path].compactMap { $0 }
        guard let path = candidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) else { return nil }
        guard path.contains(where: \.isWhitespace) else { return path }
        return "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private func createdPayload(_ created: CreatedInteractionResult, _ arguments: [String: Any], principal: TickerAuthenticatedPrincipal, request: TickerHTTPRequest) -> [String: Any] {
        let item = store.item(interactionID: created.interactionID)
        let advisories = postAdvisories(arguments, principal: principal, item: item, replay: created.idempotentReplay)
        let key = issueKey(for: principal, request: request)
        var result = guided(created.toDictionary().merging(advisories) { _, new in new }, item: item)
        result["session_key"] = key
        addListener(to: &result, principal: principal)
        return result
    }

    private func postError(_ error: CardCreationError, _ arguments: [String: Any], _ principal: TickerAuthenticatedPrincipal) -> [String: Any] {
        error.payload.merging(postAdvisories(arguments, principal: principal)) { _, new in new }
    }

    private func waitingReplies(owner: String) -> [TickerInboxResponseEntry] {
        ((try? TickerResponseInboxStore(board: store).entries(owner: owner)) ?? []).filter { $0.acknowledgedAt == nil && $0.supersededBy == nil }
    }

    private static func waitingRow(_ entry: TickerInboxResponseEntry) -> [String: Any] {
        ["interaction_id": entry.interactionID, "item_id": entry.itemID.uuidString, "response_id": entry.responseID.uuidString,
         "action_id": entry.actionID, "action_label": entry.actionLabel, "input_text": entry.note as Any? ?? NSNull(),
         "responder": entry.responder as Any? ?? NSNull(), "responder_kind": entry.responderKind ?? "human",
         "responded_at": iso8601String(entry.respondedAt)]
    }

    private func postAdvisories(_ arguments: [String: Any], principal: TickerAuthenticatedPrincipal,
                                item: TickerItem? = nil, replay: Bool = false) -> [String: Any] {
        var result: [String: Any] = [:]
        if let entries = try? TickerResponseInboxStore(board: store).entries(for: principal) {
            let pending = entries.filter { $0.acknowledgedAt == nil && $0.supersededBy == nil }
            if !pending.isEmpty {
                result["pending_human_replies"] = pending.map(Self.waitingRow)
                result["protocol_warning"] = "You have \(pending.count) unacknowledged replies. Read ticker_inbox. Confirm receipt with ticker_update(id, response_id, agent_receipt_phase: 'received'). For need_more_context, answer with ticker_reply. Nothing was approved by that message."
            }
        } else {
            result["protocol_warning"] = "Cannot read pending human replies. Check ticker_inbox before continuing."
        }
        if TickerProtocolContract.headlineOverflow(arguments) != nil {
            result["protocol_advisory"] = [
                "code": "HEADLINE_TOO_LONG", "field": "text", "auto_split": item != nil,
                "guidance": "Use one short, actionable line in text (Layer 1). Put the full context in full_content (Layer 2, up to 64 KiB)."
            ] as [String: Any]
            metrics[principal.id, default: .init()].advisoriesEmitted += 1
        }
        guard let item else { return result }
        if item.text.range(of: #"(?i)\b(?:inc|evt)_\w+|\[needs decision\]"#, options: .regularExpression) != nil {
            result["warnings"] = [["code": "TECHNICAL_HEADLINE", "field": "text",
                                   "guidance": "Use a short human headline. Move internal IDs and status tags into full_content."]]
        }
        let actionDescriptors = (item.interaction?.actions ?? []).map { ($0.id, $0.label, $0.style.rawValue) }
        if let passiveWarning = TickerDecisionSheetIngestion.detectPassiveDecisionCardWarning(
            templateID: item.interaction?.templateID ?? (arguments["template"] as? String),
            text: item.text,
            details: item.details,
            fullContent: item.fullContent,
            actions: actionDescriptors,
            hasDecisionSheet: item.interaction?.decisionSheet != nil
        ) {
            result["contract_warning"] = [
                "code": passiveWarning.code,
                "message": passiveWarning.message,
                "capability_id": passiveWarning.capabilityID,
                "example_payload": passiveWarning.examplePayload
            ] as [String: Any]
            metrics[principal.id, default: .init()].advisoriesEmitted += 1
            // Teach once: a note in this agent's own inbox, so the next session reads it even if this reply was skipped.
            if !replay, contractNotes.queue(passiveWarning, principalID: principal.id, itemID: item.id) != nil {
                broker.notifyInbox(principal.id)
            }
        }
        if item.priority == .breaking && !replay {
            let now = Date()
            var recent = breakingPosts[principal.id, default: []].filter { now.timeIntervalSince($0) < 60 }
            if recent.count >= 3 {
                result["rate_limit_advisory"] = "Over three breaking posts in 60 seconds. Group updates and reserve breaking for blockers."
            }
            recent.append(now)
            breakingPosts[principal.id] = Array(recent.suffix(3))
        }
        return result
    }

    private struct ProtocolResult {
        let payload: [String: Any]
        let statusCode: Int
        let statusText: String

        static func json(_ body: [String: Any], statusCode: Int = 200, statusText: String = "OK") -> Self {
            var payload = body
            if let error = body["error"] as? String {
                payload["next"] = NSNull()
                payload["guidance"] = body["guidance"] ?? error
            }
            return Self(payload: payload, statusCode: statusCode, statusText: statusText)
        }

        var http: TickerHTTPResponse { .json(payload, statusCode: statusCode, statusText: statusText) }
    }

    private func mcpFailure(_ message: String) -> [String: Any] {
        mcpToolJSONResponse(["error": message, "next": NSNull(), "guidance": message], isError: true)
    }

    private func contextError(tool: String?, arguments: [String: Any], headline: String, content: String?,
                              principal: TickerAuthenticatedPrincipal) -> CardCreationError? {
        guard let tool else { return nil } // REST keeps its existing evidence contract.
        if (content?.utf8.count ?? 0) > TickerItem.maxFullContentLength { return .overflow }
        guard !TickerProtocolContract.acceptsContext(tool: tool, arguments: arguments, headline: headline) else { return nil }
        metrics[principal.id, default: .init()].rejectedMissingEvidence += 1
        return CardCreationError(message: "Post rejected. Resend with full context. " + MiniBoxCapabilityRegistry.contextRule,
                                 summary: "FULL_CONTENT_REQUIRED", httpStatusCode: 422, httpStatusText: "Unprocessable Entity")
    }

    private func evidenceError(_ template: String?, principal: TickerAuthenticatedPrincipal) -> CardCreationError {
        metrics[principal.id, default: .init()].rejectedMissingEvidence += 1
        let code = TickerProtocolContract.isDecision(template) ? "DECISION_REQUIRES_EVIDENCE" : "APPROVAL_REQUIRES_EVIDENCE"
        return CardCreationError(message: TickerProtocolContract.evidenceGuidance, summary: code,
                                 httpStatusCode: 422, httpStatusText: "Unprocessable Entity")
    }

    private struct CardCreationError: Error {
        static let overflow = Self(message: "Split the update into sections of at most 64 KiB each to preserve the entire text.",
                                   summary: "Headline exceeds full_content capacity", httpStatusCode: 413, httpStatusText: "Payload Too Large")
        var payload: [String: Any] {
            var result: [String: Any] = ["error": message, "accepted": false, "guidance": message, "next": NSNull()]
            if httpStatusCode == 422 {
                result["code"] = summary
                result["field"] = "full_content"
                result["retryable"] = true
            }
            return result
        }

        let message: String
        let summary: String
        let httpStatusCode: Int
        let httpStatusText: String
    }

    private struct CreatedInteractionResult {
        let interactionID: String
        let itemID: UUID
        let status: TickerInteractionStatus
        let expiresAt: Date?
        let provenance: String
        let idempotentReplay: Bool
        let headline: String
        let rewrittenRemoteLocalhostURLs: Int

        func toDictionary() -> [String: Any] {
            var dict: [String: Any] = [
                "interaction_id": interactionID,
                "item_id": itemID.uuidString,
                "status": status.rawValue,
                "provenance": provenance,
                "idempotent_replay": idempotentReplay
            ]
            if rewrittenRemoteLocalhostURLs > 0 {
                dict["rewritten_remote_localhost_urls"] = rewrittenRemoteLocalhostURLs
            }
            if let expiresAt {
                dict["expires_at"] = TickerMCPHandler.iso8601String(expiresAt)
            }
            return dict
        }
    }

    private struct PostedItemResult {
        let item: TickerItem
        let wasUpdated: Bool
        let idempotentReplay: Bool
        let rewrittenRemoteLocalhostURLs: Int
    }

    private func originConflict(_ origin: TickerReplyOrigin?, principalID: String) -> CardCreationError? {
        guard let origin, origin.app == "t3code", let owner = principalStore.originOwner(origin),
              owner != principalID else { return nil }
        // A rename may take over a finished local thread. Never transfer pending work to a new identity.
        if owner.hasPrefix("local:"), principalID.hasPrefix("local:"),
           !broker.hasSessionWaiter(owner), pendingWrites[owner] == nil,
           !store.items.contains(where: { item in
               guard let state = item.interaction, state.effectiveStatus.isOpen else { return false }
               return state.ownerPrincipalID == owner || state.toSessionID.map { "local:" + $0 } == owner
           }), let rows = try? TickerResponseInboxStore(board: store).entries(owner: owner),
           !rows.contains(where: { $0.pending }) { return nil }
        return CardCreationError(message: "This T3 thread is bound to another session. Reuse its session_id, finish pending work and stop its listener before renaming, or ask Tiago to reset the session in Veto (Ajustes → Agentes → Sessões das IAs).",
                                 summary: "Origin conflict", httpStatusCode: 403, httpStatusText: "Forbidden")
    }

    private func executeTickerPost(
        mcpTool: String? = nil,
        arguments: [String: Any],
        principal: TickerAuthenticatedPrincipal,
        defaultSource: String,
        remoteTailscalePeerIP: String? = nil
    ) -> Result<PostedItemResult, CardCreationError> {
        let origin = TickerReplyOrigin(arguments["origin"])
        if let error = originConflict(origin, principalID: principal.id) { return .failure(error) }
        if arguments["origin"] != nil && origin == nil {
            return .failure(CardCreationError(message: "Invalid origin. Provide T3 environment_id and thread_id, or a plain HTTPS link.",
                                              summary: "Invalid origin", httpStatusCode: 400, httpStatusText: "Bad Request"))
        }
        guard let rawText = Self.nonEmptyString(arguments["text"]) else {
            return .failure(CardCreationError(
                message: "Error: 'text' is required and cannot be empty.",
                summary: "Missing required 'text'",
                httpStatusCode: 400,
                httpStatusText: "Bad Request"
            ))
        }

        let rawDetails = Self.nonEmptyString(arguments["details"])
        let rawFullContent = Self.nonEmptyString(arguments["full_content"]) ?? Self.nonEmptyString(arguments["raw_dump"])
        let rawURL = Self.nonEmptyString(arguments["url"])
        let rewrittenFields = Self.rewriteRemoteLocalhostFields(
            url: rawURL,
            details: rawDetails,
            fullContent: rawFullContent,
            senderTailscaleIP: remoteTailscalePeerIP
        )
        let details = rewrittenFields.details
        let fullContent = rewrittenFields.fullContent
        if let error = contextError(tool: mcpTool, arguments: arguments, headline: rawText, content: fullContent, principal: principal) {
            return .failure(error)
        }
        let url = rewrittenFields.url
        let rewrittenCount = rewrittenFields.rewrittenCount
        let multiTurn = (arguments["multi_turn"] as? Bool) ?? false
        let source = Self.nonEmptyString(arguments["source"]) ?? defaultSource
        let channel = Self.nonEmptyString(arguments["channel"]) ?? "general"
        let category = Self.nonEmptyString(arguments["category"])
        let messageType = Self.nonEmptyString(arguments["message_type"])
            ?? Self.nonEmptyString(arguments["type"])
        let incidentStatus = TickerIncidentStatus.normalized(
            from: (arguments["incident_status"] as? String) ?? (arguments["status"] as? String)
        )
        var visual = Self.parseVisualPayload(from: arguments["visual"])
        if let rawVisualMock = arguments["visual_mock"] ?? (arguments["visual"] as? [String: Any])?["visual_mock"] {
            guard let mockDict = rawVisualMock as? [String: Any] else {
                return .failure(CardCreationError(
                    message: "Error: 'visual_mock' must be a JSON object with 'variants'.",
                    summary: "Rejected invalid visual_mock",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
            let mockSeed = Self.nonEmptyString(arguments["idempotency_key"])
                ?? Self.nonEmptyString(arguments["dedupe_key"])
                ?? UUID().uuidString
            do {
                let parsedMock = try TickerVisualMockIngestion().ingest(raw: mockDict, mockID: mockSeed)
                if var existing = visual {
                    existing.visualMock = parsedMock
                    visual = existing
                } else {
                    visual = TickerVisualPayload(visualMock: parsedMock)
                }
            } catch {
                return .failure(CardCreationError(
                    message: "Error: \(error.localizedDescription)",
                    summary: "Rejected invalid visual_mock",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
        }
        let dedupeKey = Self.nonEmptyString(arguments["dedupe_key"])
        let symbol = Self.nonEmptyString(arguments["symbol"])
        let ttlMinutes = intValue(arguments["ttl_minutes"])
        let pinned = (arguments["pinned"] as? Bool) ?? false

        var templateID = Self.nonEmptyString(arguments["template"])
        let parsedDecisionSheet: TickerParsedDecisionSheet?
        if let rawSheet = arguments["decision_sheet"] ?? arguments["decisionSheet"] {
            do {
                parsedDecisionSheet = try TickerDecisionSheetIngestion.parse(raw: rawSheet)
                if templateID == nil { templateID = "decision_sheet" }
            } catch {
                return .failure(CardCreationError(
                    message: "Error: \(error.localizedDescription)",
                    summary: "Rejected invalid decision_sheet",
                    httpStatusCode: 422,
                    httpStatusText: "Unprocessable Entity"
                ))
            }
        } else if templateID?.lowercased() == "decision_sheet" {
            return .failure(CardCreationError(
                message: "Error: template 'decision_sheet' requires a 'decision_sheet' object with 1–12 items (each with title and recommendation).",
                summary: "Missing decision_sheet payload",
                httpStatusCode: 422,
                httpStatusText: "Unprocessable Entity"
            ))
        } else {
            parsedDecisionSheet = nil
        }
        let explicitBlocks = TickerWidgetBlock.parseArray(from: arguments["blocks"])
        let explicitActions = TickerCardAction.parseArray(from: arguments["actions"])
        let explicitInput = (arguments["input"] as? [String: Any]).flatMap(TickerCardInputSpec.parse(from:))
        let rawCallbackURL = Self.nonEmptyString(arguments["callback_url"])
        let validatedCallbackURL: String?
        if let rawCallbackURL {
            guard let safeURL = TickerInteractionState.validatedSafeCallbackURL(rawCallbackURL) else {
                return .failure(CardCreationError(
                    message: "Error: unsafe or invalid 'callback_url'. Only http/https loopback (localhost, 127.0.0.1, ::1) or https Tailscale (*.ts.net) URLs without credentials are allowed.",
                    summary: "Rejected unsafe callback_url",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
            validatedCallbackURL = safeURL.absoluteString
        } else {
            validatedCallbackURL = nil
        }

        let hasInteractivePayload = templateID != nil
            || parsedDecisionSheet != nil
            || !explicitActions.isEmpty
            || !explicitBlocks.isEmpty
            || explicitInput != nil

        var builtInteraction: TickerInteractionState?
        var resolvedDefaultPriority: TickerPriority?
        var priority: TickerPriority

        if hasInteractivePayload {
            let compiled = TickerTemplateCompiler.resolve(
                templateID: templateID,
                explicitBlocks: explicitBlocks,
                explicitActions: explicitActions,
                explicitInput: explicitInput,
                store: templateStore
            )
            if TickerProtocolContract.missingEvidence(arguments, content: fullContent, actions: compiled.actions) {
                return .failure(evidenceError(templateID, principal: principal))
            }
            resolvedDefaultPriority = compiled.defaultPriority

            if let rawPriority = Self.nonEmptyString(arguments["priority"]) {
                priority = TickerPriority.normalized(from: rawPriority)
            } else if let templateDefault = resolvedDefaultPriority {
                priority = templateDefault
            } else {
                priority = .normal
            }

            var finalActions = compiled.actions
            if finalActions.isEmpty, let inputSpec = compiled.input {
                finalActions = [
                    TickerCardAction(
                        id: "submit",
                        label: inputSpec.submitLabel ?? "Submit",
                        symbol: "paperplane.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    )
                ]
            }

            let expiresSeconds = Self.clampedExpiresInSeconds(intValue(arguments["expires_in_seconds"]) ?? 900)
            let payloadHash = TickerInteractionState.computePayloadHash(
                text: rawText,
                details: details,
                fullContent: fullContent,
                source: source,
                channel: TickerItem.normalizeChannel(channel),
                category: category,
                priority: priority,
                incidentStatus: incidentStatus,
                messageType: messageType,
                symbolName: symbol,
                expiresInSeconds: expiresSeconds,
                dedupeKey: dedupeKey,
                urlString: url,
                pinned: pinned,
                ttlMinutes: ttlMinutes,
                visual: visual,
                templateID: compiled.templateID,
                blocks: compiled.blocks,
                actions: finalActions,
                input: compiled.input,
                callbackURL: validatedCallbackURL,
                multiTurn: multiTurn,
                decisionSheet: parsedDecisionSheet
            )
            let idempotencyKey = Self.nonEmptyString(arguments["idempotency_key"])
            if let idempotencyKey,
               let existingItem = store.findIdempotentInteraction(principalID: principal.id, idempotencyKey: idempotencyKey),
               let existingInteraction = existingItem.interaction {
                if existingInteraction.payloadHash == payloadHash {
                    return .success(PostedItemResult(
                        item: existingItem,
                        wasUpdated: false,
                        idempotentReplay: true,
                        rewrittenRemoteLocalhostURLs: rewrittenCount
                    ))
                } else {
                    return .failure(CardCreationError(
                        message: "Conflict: idempotency_key '\(idempotencyKey)' was already used with a different payload.",
                        summary: "Idempotency key conflict",
                        httpStatusCode: 409,
                        httpStatusText: "Conflict"
                    ))
                }
            }

            if let dedupeKey,
               let existingItem = store.items.first(where: { $0.dedupeKey == dedupeKey }),
               let existingInteraction = existingItem.interaction {
                if !Self.canPrincipal(principal, accessInteraction: existingInteraction) {
                    return .failure(CardCreationError(
                        message: "Forbidden: dedupe_key '\(dedupeKey)' belongs to an interaction owned by another principal. Reuse the original session or choose a different dedupe_key.",
                        summary: "Forbidden dedupe_key upsert",
                        httpStatusCode: 403,
                        httpStatusText: "Forbidden"
                    ))
                }
                let status = existingInteraction.effectiveStatus
                if status.isOpen || status == .responded {
                    return .failure(CardCreationError(
                        message: "Conflict: dedupe_key '\(dedupeKey)' already has an active or responded interaction ('\(existingInteraction.interactionID)').",
                        summary: "Dedupe interaction conflict",
                        httpStatusCode: 409,
                        httpStatusText: "Conflict"
                    ))
                }
            }

            let expiresAt = Date().addingTimeInterval(TimeInterval(expiresSeconds))
            builtInteraction = TickerInteractionState(
                status: .pending,
                templateID: compiled.templateID,
                provenance: principal.displayName,
                ownerPrincipalID: principal.id,
                idempotencyKey: idempotencyKey,
                payloadHash: payloadHash,
                expiresAt: expiresAt,
                actions: finalActions,
                blocks: compiled.blocks,
                input: compiled.input,
                callbackURL: validatedCallbackURL,
                multiTurn: multiTurn,
                requiresEvidence: TickerProtocolContract.requiresEvidence(arguments, actions: finalActions),
                decisionSheet: parsedDecisionSheet
            )
        } else {
            if let rawPriority = Self.nonEmptyString(arguments["priority"]) {
                priority = TickerPriority.normalized(from: rawPriority)
            } else {
                priority = .normal
            }

            if let dedupeKey,
               let existingItem = store.items.first(where: { $0.dedupeKey == dedupeKey }),
               let existingInteraction = existingItem.interaction {
                guard Self.canPrincipal(principal, accessInteraction: existingInteraction) else {
                    return .failure(CardCreationError(
                        message: "Forbidden: dedupe_key '\(dedupeKey)' belongs to an interaction owned by another principal. Reuse the original session or choose a different dedupe_key.",
                        summary: "Forbidden dedupe_key upsert",
                        httpStatusCode: 403,
                        httpStatusText: "Forbidden"
                    ))
                }
                if existingInteraction.effectiveStatus.isOpen, TickerProtocolContract.requiresEvidence(for: existingItem),
                   fullContent != nil || TickerProtocolContract.headlineOverflow(arguments) != nil,
                   TickerProtocolContract.isInsufficientEvidence(fullContent) {
                    return .failure(evidenceError(existingInteraction.templateID, principal: principal))
                }
            }
        }

        // Validate explicit evidence and hash the original request before moving any headline overflow.
        let overflow = TickerProtocolContract.headlineOverflow(arguments)
        if let overflow, overflow.utf8.count > TickerItem.maxFullContentLength { return .failure(.overflow) }
        guard let outcome = store.postWithOutcome(
            text: overflow.map { truncatedSummary(String($0.prefix { !$0.isNewline })) } ?? rawText,
            details: details,
            fullContent: fullContent ?? overflow,
            source: source,
            channel: channel,
            category: category,
            messageType: messageType,
            priority: priority,
            incidentStatus: incidentStatus,
            visual: visual,
            urlString: url,
            dedupeKey: dedupeKey,
            symbolName: symbol,
            ttlMinutes: ttlMinutes,
            pinned: pinned,
            interaction: builtInteraction,
            principal: principal, origin: origin
        ) else {
            return .failure(CardCreationError(
                message: "Error: could not create ticker item.",
                summary: "Failed to post item",
                httpStatusCode: 400,
                httpStatusText: "Bad Request"
            ))
        }

        if let origin, origin.app == "t3code" { _ = principalStore.originOwner(origin, bindTo: principal.id) }
        onIncomingItem?(outcome.item)
        return .success(PostedItemResult(
            item: outcome.item,
            wasUpdated: outcome.wasUpdated,
            idempotentReplay: false,
            rewrittenRemoteLocalhostURLs: rewrittenCount
        ))
    }

    private func createInteractiveCard(
        mcpTool: String? = nil,
        arguments: [String: Any],
        principal: TickerAuthenticatedPrincipal,
        defaultSource: String,
        defaultPriority: TickerPriority,
        synthesizeDefaultAskActionsIfEmpty: Bool,
        remoteTailscalePeerIP: String? = nil
    ) -> Result<CreatedInteractionResult, CardCreationError> {
        let recipient = Self.nonEmptyString(arguments["to_session_id"])
        let target = TickerReplyOrigin(arguments["to_origin"])
        if arguments["to_origin"] != nil {
            guard let recipient, let target, target.app == "t3code" else {
                return .failure(CardCreationError(message: "Supply the recipient's T3 origin with to_session_id.",
                                                  summary: "Invalid to_origin", httpStatusCode: 400, httpStatusText: "Bad Request"))
            }
            if let error = originConflict(target, principalID: "local:" + recipient) { return .failure(error) }
        }
        if arguments["to_session_id"] != nil {
            guard let recipient, recipient.wholeMatch(of: /[A-Za-z0-9._-]{1,128}/) != nil,
                  principal.id.hasPrefix("local:"), principal.id != "local:" + recipient else {
                return .failure(CardCreationError(message: "Use distinct local session_id and to_session_id.",
                                                  summary: "Invalid recipient", httpStatusCode: 400, httpStatusText: "Bad Request"))
            }
        }
        let origin = TickerReplyOrigin(arguments["origin"])
        if let error = originConflict(origin, principalID: principal.id) { return .failure(error) }
        if arguments["origin"] != nil && origin == nil {
            return .failure(CardCreationError(message: "Invalid origin. Provide T3 environment_id and thread_id, or a plain HTTPS link.",
                                              summary: "Invalid origin", httpStatusCode: 400, httpStatusText: "Bad Request"))
        }
        guard let rawText = Self.nonEmptyString(arguments["text"]) else {
            return .failure(CardCreationError(
                message: "Error: 'text' is required and cannot be empty.",
                summary: "Missing required 'text'",
                httpStatusCode: 400,
                httpStatusText: "Bad Request"
            ))
        }

        let rawDetails = Self.nonEmptyString(arguments["details"])
        let rawFullContent = Self.nonEmptyString(arguments["full_content"]) ?? Self.nonEmptyString(arguments["raw_dump"])
        let rawURL = Self.nonEmptyString(arguments["url"])
        let rewrittenFields = Self.rewriteRemoteLocalhostFields(
            url: rawURL,
            details: rawDetails,
            fullContent: rawFullContent,
            senderTailscaleIP: remoteTailscalePeerIP
        )
        let details = rewrittenFields.details
        let fullContent = rewrittenFields.fullContent
        if let error = contextError(tool: mcpTool, arguments: arguments, headline: rawText, content: fullContent, principal: principal) {
            return .failure(error)
        }
        let url = rewrittenFields.url
        let rewrittenCount = rewrittenFields.rewrittenCount
        let multiTurn = (arguments["multi_turn"] as? Bool) ?? false
        let source = Self.nonEmptyString(arguments["source"]) ?? defaultSource
        let channel = Self.nonEmptyString(arguments["channel"]) ?? "general"
        let category = Self.nonEmptyString(arguments["category"])
        let messageType = Self.nonEmptyString(arguments["message_type"])
            ?? Self.nonEmptyString(arguments["type"])
        let incidentStatus = TickerIncidentStatus.normalized(
            from: (arguments["incident_status"] as? String) ?? (arguments["status"] as? String)
        )
        var visual = Self.parseVisualPayload(from: arguments["visual"])
        if let rawVisualMock = arguments["visual_mock"] ?? (arguments["visual"] as? [String: Any])?["visual_mock"] {
            guard let mockDict = rawVisualMock as? [String: Any] else {
                return .failure(CardCreationError(
                    message: "Error: 'visual_mock' must be a JSON object with 'variants'.",
                    summary: "Rejected invalid visual_mock",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
            let mockSeed = Self.nonEmptyString(arguments["idempotency_key"])
                ?? Self.nonEmptyString(arguments["dedupe_key"])
                ?? UUID().uuidString
            do {
                let parsedMock = try TickerVisualMockIngestion().ingest(raw: mockDict, mockID: mockSeed)
                if var existing = visual {
                    existing.visualMock = parsedMock
                    visual = existing
                } else {
                    visual = TickerVisualPayload(visualMock: parsedMock)
                }
            } catch {
                return .failure(CardCreationError(
                    message: "Error: \(error.localizedDescription)",
                    summary: "Rejected invalid visual_mock",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
        }
        let dedupeKey = Self.nonEmptyString(arguments["dedupe_key"])
        let symbol = Self.nonEmptyString(arguments["symbol"])
        let ttlMinutes = intValue(arguments["ttl_minutes"])
        let pinned = (arguments["pinned"] as? Bool) ?? false

        var templateID = Self.nonEmptyString(arguments["template"])
        let parsedDecisionSheet: TickerParsedDecisionSheet?
        if let rawSheet = arguments["decision_sheet"] ?? arguments["decisionSheet"] {
            do {
                parsedDecisionSheet = try TickerDecisionSheetIngestion.parse(raw: rawSheet)
                if templateID == nil { templateID = "decision_sheet" }
            } catch {
                return .failure(CardCreationError(
                    message: "Error: \(error.localizedDescription)",
                    summary: "Rejected invalid decision_sheet",
                    httpStatusCode: 422,
                    httpStatusText: "Unprocessable Entity"
                ))
            }
        } else if templateID?.lowercased() == "decision_sheet" {
            return .failure(CardCreationError(
                message: "Error: template 'decision_sheet' requires a 'decision_sheet' object with 1–12 items (each with title and recommendation).",
                summary: "Missing decision_sheet payload",
                httpStatusCode: 422,
                httpStatusText: "Unprocessable Entity"
            ))
        } else {
            parsedDecisionSheet = nil
        }
        let explicitBlocks = TickerWidgetBlock.parseArray(from: arguments["blocks"])
        let explicitActions = TickerCardAction.parseArray(from: arguments["actions"])
        let explicitInput = (arguments["input"] as? [String: Any]).flatMap(TickerCardInputSpec.parse(from:))
        let rawCallbackURL = Self.nonEmptyString(arguments["callback_url"])
        let validatedCallbackURL: String?
        if let rawCallbackURL {
            guard let safeURL = TickerInteractionState.validatedSafeCallbackURL(rawCallbackURL) else {
                return .failure(CardCreationError(
                    message: "Error: unsafe or invalid 'callback_url'. Only http/https loopback (localhost, 127.0.0.1, ::1) or https Tailscale (*.ts.net) URLs without credentials are allowed.",
                    summary: "Rejected unsafe callback_url",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
            validatedCallbackURL = safeURL.absoluteString
        } else {
            validatedCallbackURL = nil
        }

        let compiled = TickerTemplateCompiler.resolve(
            templateID: templateID,
            explicitBlocks: explicitBlocks,
            explicitActions: explicitActions,
            explicitInput: explicitInput,
            store: templateStore
        )
        if TickerProtocolContract.missingEvidence(arguments, content: fullContent, actions: compiled.actions) {
            return .failure(evidenceError(templateID, principal: principal))
        }

        var finalActions = compiled.actions
        var finalInput = compiled.input
        if finalActions.isEmpty {
            if let inputSpec = finalInput {
                finalActions = [
                    TickerCardAction(
                        id: "submit",
                        label: inputSpec.submitLabel ?? "Submit",
                        symbol: "paperplane.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    )
                ]
            } else if !compiled.blocks.isEmpty {
                finalActions = [
                    TickerCardAction(
                        id: "confirm",
                        label: "Confirm",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    )
                ]
            } else if synthesizeDefaultAskActionsIfEmpty {
                finalActions = [
                    TickerCardAction(
                        id: "approve",
                        label: "Approve",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "reject",
                        label: "Reject",
                        symbol: "xmark.circle.fill",
                        style: .destructive,
                        hotkey: "2",
                        requiresInput: false,
                        closesCard: true
                    )
                ]
                finalInput = TickerCardInputSpec(
                    placeholder: "Optional note or instruction…",
                    multiline: false,
                    submitLabel: nil
                )
            } else {
                return .failure(CardCreationError(
                    message: "Error: interactive cards require 'actions', a valid 'template', 'blocks', or 'input'.",
                    summary: "Missing actions/template",
                    httpStatusCode: 400,
                    httpStatusText: "Bad Request"
                ))
            }
        }

        let effectivePriority: TickerPriority
        if let rawPriority = Self.nonEmptyString(arguments["priority"]) {
            effectivePriority = TickerPriority.normalized(from: rawPriority)
        } else if let templatePriority = compiled.defaultPriority {
            effectivePriority = templatePriority
        } else {
            effectivePriority = defaultPriority
        }

        let expiresSeconds = Self.clampedExpiresInSeconds(intValue(arguments["expires_in_seconds"]) ?? 900)
        let payloadHash = TickerInteractionState.computePayloadHash(
            text: rawText,
            details: details,
            fullContent: fullContent,
            source: source,
            channel: TickerItem.normalizeChannel(channel),
            category: category,
            priority: effectivePriority,
            incidentStatus: incidentStatus,
            messageType: messageType,
            symbolName: symbol,
            expiresInSeconds: expiresSeconds,
            dedupeKey: dedupeKey,
            urlString: url,
            pinned: pinned,
            ttlMinutes: ttlMinutes,
            visual: visual,
            templateID: compiled.templateID,
            blocks: compiled.blocks,
            actions: finalActions,
            input: finalInput,
            callbackURL: validatedCallbackURL,
            multiTurn: multiTurn,
            decisionSheet: parsedDecisionSheet,
            toSessionID: recipient
        )

        let idempotencyKey = Self.nonEmptyString(arguments["idempotency_key"])
        if let idempotencyKey,
           let existingItem = store.findIdempotentInteraction(principalID: principal.id, idempotencyKey: idempotencyKey),
           let existingInteraction = existingItem.interaction {
            if existingInteraction.payloadHash == payloadHash {
                return .success(CreatedInteractionResult(
                    interactionID: existingInteraction.interactionID,
                    itemID: existingItem.id,
                    status: existingInteraction.effectiveStatus,
                    expiresAt: existingInteraction.expiresAt,
                    provenance: existingInteraction.provenance,
                    idempotentReplay: true,
                    headline: existingItem.text,
                    rewrittenRemoteLocalhostURLs: rewrittenCount
                ))
            } else {
                return .failure(CardCreationError(
                    message: "Conflict: idempotency_key '\(idempotencyKey)' was already used with a different payload.",
                    summary: "Idempotency conflict for '\(idempotencyKey)'",
                    httpStatusCode: 409,
                    httpStatusText: "Conflict"
                ))
            }
        }

        if let dedupeKey,
           let existingItem = store.items.first(where: { $0.dedupeKey == dedupeKey }),
           let existingInteraction = existingItem.interaction {
            if !Self.canPrincipal(principal, accessInteraction: existingInteraction) {
                return .failure(CardCreationError(
                    message: "Forbidden: dedupe_key '\(dedupeKey)' belongs to an interaction owned by another principal. Reuse the original session or choose a different dedupe_key.",
                    summary: "Forbidden dedupe_key upsert",
                    httpStatusCode: 403,
                    httpStatusText: "Forbidden"
                ))
            }
            let status = existingInteraction.effectiveStatus
            if status.isOpen || status == .responded {
                return .failure(CardCreationError(
                    message: "Conflict: dedupe_key '\(dedupeKey)' already has an active or responded interaction ('\(existingInteraction.interactionID)').",
                    summary: "Dedupe conflict for '\(dedupeKey)'",
                    httpStatusCode: 409,
                    httpStatusText: "Conflict"
                ))
            }
        }

        let expiresAt = Date().addingTimeInterval(TimeInterval(expiresSeconds))
        var interaction = TickerInteractionState(
            status: .pending,
            templateID: compiled.templateID,
            provenance: principal.displayName,
            ownerPrincipalID: principal.id,
            idempotencyKey: idempotencyKey,
            payloadHash: payloadHash,
            expiresAt: expiresAt,
            actions: finalActions,
            blocks: compiled.blocks,
            input: finalInput,
            callbackURL: validatedCallbackURL,
            multiTurn: multiTurn,
            requiresEvidence: TickerProtocolContract.requiresEvidence(arguments, actions: finalActions),
            decisionSheet: parsedDecisionSheet
        )

        interaction.toSessionID = recipient
        interaction.toOrigin = target
        interaction.beginQuestion(at: Date())

        // Validate explicit evidence and hash the original request before moving any headline overflow.
        let overflow = TickerProtocolContract.headlineOverflow(arguments)
        if let overflow, overflow.utf8.count > TickerItem.maxFullContentLength { return .failure(.overflow) }
        guard let outcome = store.postWithOutcome(
            text: overflow.map { truncatedSummary(String($0.prefix { !$0.isNewline })) } ?? rawText,
            details: details,
            fullContent: fullContent ?? overflow,
            source: source,
            channel: channel,
            category: category,
            messageType: messageType,
            priority: effectivePriority,
            incidentStatus: incidentStatus,
            visual: visual,
            urlString: url,
            dedupeKey: dedupeKey,
            symbolName: symbol,
            ttlMinutes: ttlMinutes,
            pinned: pinned,
            interaction: interaction,
            principal: principal, origin: origin
        ) else {
            return .failure(CardCreationError(
                message: "Error: could not persist interactive ticker item.",
                summary: "Failed to persist interactive item",
                httpStatusCode: 400,
                httpStatusText: "Bad Request"
            ))
        }

        if recipient != nil { broker.routeQuestion(outcome.item, store: store) }
        if let origin, origin.app == "t3code" { _ = principalStore.originOwner(origin, bindTo: principal.id) }
        onIncomingItem?(outcome.item)

        let storedInteraction = outcome.item.interaction ?? interaction
        return .success(CreatedInteractionResult(
            interactionID: storedInteraction.interactionID,
            itemID: outcome.item.id,
            status: storedInteraction.effectiveStatus,
            expiresAt: storedInteraction.expiresAt,
            provenance: storedInteraction.provenance,
            idempotentReplay: false,
            headline: outcome.item.text,
            rewrittenRemoteLocalhostURLs: rewrittenCount
        ))
    }

    // MARK: - REST Helpers

    private func handleRESTGetInstructions(
        _ request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        protocolDeltaTracker.markSeen(clientKey: protocolClientKey(request: request, principal: principal))
        let snapshot = makeInstructionSnapshot(for: request, principal: principal)
        let templates = templateStore.allTemplates
        let queryParams = Self.parseQueryParameters(from: request.path)
        let formatParam = (queryParams["format"] ?? "").lowercased()
        let accept = (request.headers["accept"] ?? "").lowercased()
        let wantsPlainText = formatParam == "text"
            || formatParam == "markdown"
            || formatParam == "md"
            || (accept.contains("text/plain") && !accept.contains("application/json"))

        config.recordMCPActivity(
            toolName: "GET /api/v1/instructions",
            summary: wantsPlainText ? "Fetched standing instructions (text)" : "Fetched standing instructions (json)",
            isError: false
        )

        if wantsPlainText {
            return .text(TickerInstructionPackBuilder.enrichedClaudeMarkdownSnippet(
                snapshot: snapshot,
                templates: templates
            ))
        }
        return .json(TickerInstructionPackBuilder.enrichedInstructionsPayload(
            snapshot: snapshot,
            templates: templates
        ))
    }

    private func handleRESTPostItem(
        request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        guard let json = request.json else {
            return .json(
                ["error": "JSON body with non-empty 'text' field is required."],
                statusCode: 400,
                statusText: "Bad Request"
            )
        }

        switch executeTickerPost(
            arguments: json,
            principal: principal,
            defaultSource: "Webhook",
            remoteTailscalePeerIP: verifiedTailscaleSenderIP(for: request)
        ) {
        case .failure(let err):
            config.recordMCPActivity(toolName: "POST /api/items", summary: err.summary, isError: true)
            return .json(postError(err, json, principal), statusCode: err.httpStatusCode, statusText: err.httpStatusText)

        case .success(let posted):
            config.recordMCPActivity(
                toolName: "POST /api/items",
                summary: "[\(posted.item.priority.rawValue)] #\(posted.item.channel): \(truncatedSummary(posted.item.text))",
                isError: false
            )
            let isExisting = posted.wasUpdated || posted.idempotentReplay
            let statusCode = isExisting ? 200 : 201
            let statusText = isExisting ? "OK" : "Created"
            var payload: [String: Any] = [
                "ok": true,
                "updated": posted.wasUpdated,
                "item": posted.item.toDictionary(),
                "active_count": store.activeItems.count
            ]
            payload["session_key"] = issueKey(for: principal, request: request)
            if posted.rewrittenRemoteLocalhostURLs > 0 {
                payload["rewritten_remote_localhost_urls"] = posted.rewrittenRemoteLocalhostURLs
            }
            if let interaction = posted.item.interaction {
                payload["interaction_id"] = interaction.interactionID
                payload["status"] = interaction.effectiveStatus.rawValue
                payload["provenance"] = interaction.provenance
                if let expiresAt = interaction.expiresAt {
                    payload["expires_at"] = Self.iso8601String(expiresAt)
                }
                if posted.idempotentReplay {
                    payload["idempotent_replay"] = true
                }
            }
            payload.merge(postAdvisories(json, principal: principal, item: posted.item, replay: posted.idempotentReplay)) { _, new in new }
            return .json(guided(payload, item: posted.item), statusCode: statusCode, statusText: statusText)
        }
    }

    private func handleRESTPostInteraction(
        request: TickerHTTPRequest,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        broker.noteHeartbeat(principalID: principal.id)
        guard let json = request.json else {
            return ProtocolResult.json(
                ["error": "JSON object body is required."],
                statusCode: 400,
                statusText: "Bad Request"
            ).http
        }

        switch createInteractiveCard(
            arguments: json,
            principal: principal,
            defaultSource: principal.displayName,
            defaultPriority: .urgent,
            synthesizeDefaultAskActionsIfEmpty: false,
            remoteTailscalePeerIP: verifiedTailscaleSenderIP(for: request)
        ) {
        case .failure(let err):
            config.recordMCPActivity(toolName: "POST /api/interactions", summary: err.summary, isError: true)
            return .json(postError(err, json, principal), statusCode: err.httpStatusCode, statusText: err.httpStatusText)

        case .success(let created):
            config.recordMCPActivity(
                toolName: "POST /api/interactions",
                summary: "\(created.interactionID): \(truncatedSummary(created.headline))",
                isError: false
            )
            let statusCode = created.idempotentReplay ? 200 : 201
            let statusText = created.idempotentReplay ? "OK" : "Created"
            return .json(createdPayload(created, json, principal: principal, request: request), statusCode: statusCode, statusText: statusText)
        }
    }

    private func handleRESTGetInteractionSnapshot(
        interactionID: String,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        broker.noteHeartbeat(principalID: principal.id)
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction else {
            return ProtocolResult.json(
                [
                    "error": "Interaction '\(interactionID)' not found.",
                    "interaction_id": interactionID,
                    "not_found": true
                ],
                statusCode: 404,
                statusText: "Not Found"
            ).http
        }

        if !Self.canPrincipal(principal, accessInteraction: interaction) {
            return ProtocolResult.json(
                [
                    "error": "Forbidden: interaction '\(interactionID)' belongs to another principal. Retry with the posting session_id and its key if enabled.",
                    "interaction_id": interactionID,
                    "forbidden": true
                ],
                statusCode: 403,
                statusText: "Forbidden"
            ).http
        }

        let outcome = TickerWaitOutcome(
            status: interaction.effectiveStatus,
            interactionID: interactionID,
            itemID: item.id,
            response: interaction.response,
            timedOut: false,
            notFound: false,
            forbidden: false
        )
        let onDelivered = makeResponseDeliveryHook(
            for: outcome,
            via: "rest_poll"
        )
        return restResponse(forWaitOutcome: outcome).withTransportDelivered(onDelivered)
    }

    private func handleRESTCancelInteraction(
        interactionID: String,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        let outcome = broker.cancelInteraction(
            interactionID: interactionID,
            principalID: principal.id,
            store: store
        )
        config.recordMCPActivity(
            toolName: "POST /api/interactions/cancel",
            summary: outcome.notFound
                ? "Not found: \(interactionID)"
                : (outcome.forbidden ? "Forbidden: \(interactionID)" : "Cancelled \(interactionID)"),
            isError: outcome.notFound || outcome.forbidden
        )
        return restResponse(forWaitOutcome: outcome)
    }

    private func handleRESTReplyInteraction(
        interactionID: String,
        body: Data,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
        let result = reply(interactionID: interactionID, json: json, principal: principal)
        config.recordMCPActivity(toolName: "POST /api/interactions/reply", summary: "Reply to \(interactionID)",
                                 isError: result.statusCode >= 400)
        return result.http
    }

    private func reply(interactionID: String, json: [String: Any], principal: TickerAuthenticatedPrincipal) -> ProtocolResult {
        guard let message = Self.nonEmptyString(json["message"]) else {
            return .json(
                ["error": "JSON body with non-empty 'message' is required."],
                statusCode: 400,
                statusText: "Bad Request"
            )
        }
        broker.noteHeartbeat(principalID: principal.id)
        let blocks: [TickerWidgetBlock]? = json["blocks"] != nil ? TickerWidgetBlock.parseArray(from: json["blocks"]) : nil
        let actions: [TickerCardAction]? = json["actions"] != nil ? TickerCardAction.parseArray(from: json["actions"]) : nil
        let input = (json["input"] as? [String: Any]).flatMap(TickerCardInputSpec.parse(from:))
        let expiresIn = intValue(json["expires_in_seconds"])
        let mode = Self.nonEmptyString(json["mode"]).flatMap(TickerResponseBroker.ReplyMode.init(rawValue:))
        guard json["mode"] == nil || mode != nil else {
            return .json(["error": "Use mode ask, inform or resolve."], statusCode: 400, statusText: "Bad Request")
        }
        let resolve = mode.map { $0 == .resolve } ?? (json["resolve"] as? Bool ?? false)
        let author = Self.nonEmptyString(json["author"]) ?? Self.nonEmptyString(json["source"])
        let updatedFullContent = Self.nonEmptyString(json["full_content"]) ?? Self.nonEmptyString(json["raw_dump"])
        let idempotencyKey = Self.nonEmptyString(json["idempotency_key"])

        if mode == .inform, json["actions"] != nil || json["input"] != nil || expiresIn != nil {
            return .json(["error": "Remove question fields or use mode=ask."], statusCode: 400, statusText: "Bad Request")
        }
        if !resolve, let item = store.item(interactionID: interactionID),
           item.interaction?.ownerPrincipalID == principal.id,
           TickerProtocolContract.requiresEvidence(for: item),
           TickerProtocolContract.isInsufficientEvidence(updatedFullContent ?? item.fullContent) {
            return .json(evidenceError(item.interaction?.templateID, principal: principal).payload,
                         statusCode: 422, statusText: "Unprocessable Entity")
        }
        if !resolve, TickerProtocolContract.missingEvidence(json, content: updatedFullContent, actions: actions ?? []) {
            return .json(evidenceError(Self.nonEmptyString(json["template"]), principal: principal).payload,
                         statusCode: 422, statusText: "Unprocessable Entity")
        }
        let outcome = broker.appendAgentReply(
            interactionID: interactionID,
            principalID: principal.id,
            expectedResponseID: json["response_id"].map { Self.nonEmptyString($0) ?? "" },
            author: author,
            message: message,
            fullContent: updatedFullContent,
            blocks: blocks,
            actions: actions,
            input: input,
            expiresInSeconds: expiresIn,
            idempotencyKey: idempotencyKey,
            resolve: resolve,
            mode: mode,
            store: store
        )
        if outcome.notFound {
            return .json(["error": outcome.errorMessage ?? "Not found", "not_found": true], statusCode: 404, statusText: "Not Found")
        }
        if outcome.forbidden {
            return .json(["error": (outcome.errorMessage ?? "Forbidden") + " Reply as the original posting session.", "forbidden": true], statusCode: 403, statusText: "Forbidden")
        }
        if outcome.conflict {
            return .json(["error": outcome.errorMessage ?? "Conflict", "conflict": true, "status": outcome.status.rawValue], statusCode: 409, statusText: "Conflict")
        }
        if let err = outcome.errorMessage {
            return .json(["error": err], statusCode: 400, statusText: "Bad Request")
        }
        if !outcome.idempotentReplay,
           let itemID = outcome.itemID,
           let refreshedItem = store.items.first(where: { $0.id == itemID }) {
            // A follow-up updates the existing interaction without going through store.post.
            store.onItemPosted?(refreshedItem, true)
            onIncomingItem?(refreshedItem)
        }
        var result = guided([
            "replied": true,
            "interaction_id": interactionID,
            "item_id": outcome.itemID?.uuidString ?? "",
            "status": outcome.status.rawValue,
            "turn_count": outcome.turnCount,
            "idempotent_replay": outcome.idempotentReplay,
            "resolved": outcome.resolved
        ], item: store.item(interactionID: interactionID))
        addListener(to: &result, principal: principal)
        return .json(result)
    }

    private func handleRESTSaveTemplate(body: Data) -> TickerHTTPResponse {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let parsed = TickerCardTemplate.parse(from: json) else {
            return .json(
                ["error": "JSON body with 'name' (or 'id') is required."],
                statusCode: 400,
                statusText: "Bad Request"
            )
        }
        let saved = templateStore.saveCustomTemplate(parsed)
        config.recordMCPActivity(
            toolName: "POST /api/templates",
            summary: "Saved template '\(saved.id)'",
            isError: false
        )
        return .json(
            ["ok": true, "template": saved.toDictionary(), "count": templateStore.allTemplates.count],
            statusCode: 201,
            statusText: "Created"
        )
    }

    private func handleRESTResponsesSSEStream(
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        let activeBroker = self.broker
        let activeStore = self.store
        let activePrincipalStore = self.principalStore
        let activeConfig = self.config
        let principalID = principal.id
        let isScopedPrincipal = !principal.isLegacyToken && principal.id != "local"
        let sessionDigest = activePrincipalStore.sessionDigest(principalID)
        let expectedLegacyToken: String? = (principal.isLegacyToken && principal.id == "legacy")
            ? activeConfig.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        config.recordMCPActivity(
            toolName: "GET /api/responses/stream",
            summary: "Opened SSE response stream (\(principal.displayName))",
            isError: false
        )

        let onFrameDelivered: @MainActor @Sendable (String) -> Void = { frame in
            let prefix = "event: interaction_response\ndata: "
            guard frame.hasPrefix(prefix) else { return }
            if isScopedPrincipal && !activePrincipalStore.isPrincipalActive(id: principalID) {
                return
            }
            if let expectedLegacyToken {
                let currentLegacy = activeConfig.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
                if currentLegacy.isEmpty
                    || !TickerPrincipalStore.constantTimeEquals(currentLegacy, expectedLegacyToken) {
                    return
                }
            }
            let payloadStr = frame
                .dropFirst(prefix.count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = payloadStr.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (dict["status"] as? String) == TickerInteractionStatus.responded.rawValue,
                  let interactionID = dict["interaction_id"] as? String,
                  let respDict = dict["response"] as? [String: Any],
                  let respIDStr = respDict["id"] as? String,
                  let expectedResponseID = UUID(uuidString: respIDStr) else {
                return
            }
            activeBroker.markDeliveredToAgent(
                interactionID: interactionID,
                expectedResponseID: expectedResponseID,
                via: "sse",
                store: activeStore
            )
        }

        return .sse(onFrameDelivered: onFrameDelivered) { sendFrame, closeStream in
            guard activePrincipalStore.sessionDigest(principalID) == sessionDigest else {
                closeStream()
                return {}
            }
            // Re-verify principal validity synchronously on MainActor right before subscribing
            // so a revocation racing with the SSE header send cannot register an orphaned stream.
            if isScopedPrincipal && !activePrincipalStore.isPrincipalActive(id: principalID) {
                closeStream()
                return {}
            }
            if let expectedLegacyToken {
                let currentLegacy = activeConfig.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
                if currentLegacy.isEmpty
                    || !TickerPrincipalStore.constantTimeEquals(currentLegacy, expectedLegacyToken) {
                    closeStream()
                    return {}
                }
            }

            let subscriptionID = activeBroker.subscribeSSE(
                principalID: principalID,
                onForceClose: { @MainActor @Sendable in
                    closeStream()
                },
                handler: { event in
                    if let expectedLegacyToken {
                        let currentLegacy = MainActor.assumeIsolated {
                            activeConfig.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        if currentLegacy.isEmpty
                            || !TickerPrincipalStore.constantTimeEquals(currentLegacy, expectedLegacyToken) {
                            closeStream()
                            return
                        }
                    }
                    let json = String(data: event.jsonData(), encoding: .utf8) ?? "{}"
                    sendFrame("event: interaction_response\ndata: \(json)\n\n")
                }
            )
            sendFrame(": connected\n\n")

            return { @MainActor @Sendable in
                activeBroker.unsubscribeSSE(subscriptionID)
            }
        }
    }

    private func handleRESTPatchItem(
        rawID: String,
        body: Data,
        principal: TickerAuthenticatedPrincipal
    ) -> TickerHTTPResponse {
        guard let uuid = UUID(uuidString: rawID) else {
            return ProtocolResult.json(["error": "Invalid item UUID"], statusCode: 400, statusText: "Bad Request").http
        }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return ProtocolResult.json(["error": "JSON object body is required."], statusCode: 400, statusText: "Bad Request").http
        }

        return update(uuid: uuid, json: json, principal: principal).http
    }

    private func update(uuid: UUID, json: [String: Any], principal: TickerAuthenticatedPrincipal) -> ProtocolResult {
        let receiptID = Self.nonEmptyString(json["response_id"]).flatMap(UUID.init(uuidString:))
        let routed = receiptID != nil && json["agent_receipt_phase"] != nil &&
            (try? TickerResponseInboxStore(board: store).entries(for: principal).contains {
                $0.itemID == uuid && $0.responseID == receiptID && $0.reroutedFrom != nil
            }) == true
        let existing = routed ? nil : store.items.first(where: { $0.id == uuid })
        if let existing,
           let interaction = existing.interaction,
           !Self.canPrincipal(principal, accessInteraction: interaction) {
            return .json(
                ["error": "Forbidden: item belongs to another principal. Retry with the posting session_id and its key if enabled."],
                statusCode: 403,
                statusText: "Forbidden"
            )
        }

        let rawReceiptPhase = Self.nonEmptyString(json["agent_receipt_phase"])
        let parsedReceiptPhase: TickerAgentReceiptPhase?
        if let rawReceiptPhase {
            guard let validPhase = TickerAgentReceiptPhase.normalized(from: rawReceiptPhase) else {
                return .json(
                    ["error": "Invalid 'agent_receipt_phase' '\(rawReceiptPhase)'. Expected 'received', 'completed', or 'failed'."],
                    statusCode: 400,
                    statusText: "Bad Request"
                )
            }
            parsedReceiptPhase = validPhase
        } else {
            parsedReceiptPhase = nil
        }
        let receiptDetail = Self.nonEmptyString(json["agent_receipt_detail"])
        let expectedResponseID = Self.nonEmptyString(json["response_id"])

        if let owner = existing?.authenticatedPrincipalID, owner != principal.id {
            return .json(["error": "Item belongs to another principal. Retry with the posting session_id and its key if enabled."], statusCode: 403, statusText: "Forbidden")
        }
        if let phase = parsedReceiptPhase, let responseID = expectedResponseID.flatMap(UUID.init(uuidString:)),
           existing == nil || (existing?.interaction?.response?.id != responseID
               && TickerResponseInboxStore(board: store).contains(responseID.uuidString, itemID: uuid)) {
            // The item left the board, or the conversation moved on before this receipt came. Both still count.
            let inbox = TickerResponseInboxStore(board: store)
            do {
                guard var entry = try inbox.entries(for: principal).first(where: {
                    $0.itemID == uuid && $0.responseID == responseID
                }) else { return .json(["error": "Response not found"], statusCode: 404, statusText: "Not Found") }
                let closed = entry.terminalPhase.flatMap(TickerAgentReceiptPhase.normalized)
                if let closed, closed != phase {
                    return .json(["error": "Receipt is already terminal.", "conflict": true], statusCode: 409, statusText: "Conflict")
                }
                if entry.terminalPhase == nil { entry.acknowledge(phase: phase.rawValue, detail: receiptDetail, at: Date()) }
                try inbox.record(entry)
                broker.noteHeartbeat(principalID: principal.id)
                var payload = existing == nil ? entry.dictionary(canReply: false) : guided([:], item: existing)
                payload["ok"] = true
                payload["updated"] = true
                return .json(payload)
            } catch {
                return .json(["error": "Cannot persist inbox receipt."], statusCode: 500, statusText: "Internal Server Error")
            }
        }
        if let phase = parsedReceiptPhase, let existing {
            if existing.interaction?.agentReceipt?.allows(phase) == false {
                return .json(["error": "Receipt is already terminal.", "conflict": true],
                             statusCode: 409, statusText: "Conflict")
            }
            guard let interaction = existing.interaction else {
                return .json(
                    ["error": "Item does not have an interactive state to attach 'agent_receipt_phase'."],
                    statusCode: 400,
                    statusText: "Bad Request"
                )
            }
            guard interaction.status == .responded, let currentResponse = interaction.response else {
                return .json(
                    [
                        "error": "Conflict: cannot attach 'agent_receipt_phase' because interaction '\(interaction.interactionID)' has no active human response.",
                        "conflict": true,
                        "status": interaction.effectiveStatus.rawValue
                    ],
                    statusCode: 409,
                    statusText: "Conflict"
                )
            }
            if expectedResponseID.flatMap(UUID.init(uuidString:)) != currentResponse.id {
                return .json(
                    [
                        "error": "Conflict: 'response_id' does not match the current response on interaction '\(interaction.interactionID)'.",
                        "conflict": true
                    ],
                    statusCode: 409,
                    statusText: "Conflict"
                )
            }
        }

        let text = json["text"] as? String
        let details = json["details"] as? String
        let hasFullContentField = json["full_content"] != nil || json["raw_dump"] != nil
        let fullContent = (json["full_content"] as? String) ?? (json["raw_dump"] as? String)
        if hasFullContentField,
           let existing,
           existing.interaction?.effectiveStatus.isOpen == true,
           TickerProtocolContract.requiresEvidence(for: existing),
           TickerProtocolContract.isInsufficientEvidence(fullContent) {
            return .json(evidenceError(existing.interaction?.templateID, principal: principal).payload, statusCode: 422, statusText: "Unprocessable Entity")
        }
        let priority: TickerPriority? = (json["priority"] as? String).map {
            TickerPriority.normalized(from: $0)
        }
        let channel = json["channel"] as? String
        let url = json["url"] as? String
        let pinned = json["pinned"] as? Bool
        let isRead = text != nil || details != nil || hasFullContentField ? false : json["read"] as? Bool

        guard var updated = store.updateItem(
            id: uuid,
            text: text,
            details: details,
            fullContent: fullContent,
            priority: priority,
            channel: channel,
            urlString: url,
            pinned: pinned,
            isRead: isRead,
            receipt: parsedReceiptPhase.map { .init(phase: $0, declaredByAgent: true, detail: receiptDetail) },
            indexHistory: parsedReceiptPhase == nil, principal: principal
        ) else {
            if existing != nil {
                return .json(["error": "Persistence error"], statusCode: 500, statusText: "Internal Server Error")
            }
            return .json(["error": "Item not found"], statusCode: 404, statusText: "Not Found")
        }

        if let phase = parsedReceiptPhase, let existing, let state = existing.interaction {
            do {
                try TickerResponseInboxStore(board: store).acknowledge(
                    item: updated, phase: phase.rawValue, detail: receiptDetail, date: Date()
                )
            } catch {
                store.updateItemAndInteraction(interactionID: state.interactionID) { $0 = existing; $1 = state }
                return .json(["error": "Cannot persist inbox receipt."], statusCode: 500, statusText: "Internal Server Error")
            }
            if state.nextRecoveryAt != nil {
                store.updateInteraction(interactionID: state.interactionID) { $0.nextRecoveryAt = nil }
            }
            broker.noteHeartbeat(principalID: principal.id)
        }
        let changed = existing?.fullContent != updated.fullContent || existing?.text != updated.text || existing?.details != updated.details
        if changed, let state = updated.interaction, state.toSessionID != nil, state.effectiveStatus.isOpen {
            guard let revised = store.updateInteraction(interactionID: state.interactionID, { $0.beginQuestion(at: Date()) }) else {
                return .json(["error": "Cannot persist question revision."], statusCode: 500, statusText: "Internal Server Error")
            }
            updated = revised
            broker.routeQuestion(updated, store: store)
        }
        if changed { reader.read(updated) }

        return .json(guided([
            "ok": true, "updated": true,
            "item": updated.toDictionary(),
            "active_count": store.activeItems.count
        ], item: updated))
    }

    private func handleRESTAddFeed(body: Data) -> TickerHTTPResponse {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let name = json["name"] as? String,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .json(["error": "JSON body with non-empty 'name' and valid 'url' is required."], statusCode: 400, statusText: "Bad Request")
        }
        guard let rawURL = json["url"] as? String,
              let parsedURL = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parsedURL.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else {
            return .json(["error": "Valid http/https 'url' is required."], statusCode: 400, statusText: "Bad Request")
        }

        let channel = (json["channel"] as? String) ?? "news"
        let refreshMinutes = intValue(json["refresh_minutes"]) ?? 15
        let maxItems = intValue(json["max_items"]) ?? 6

        let sub = TickerFeedSubscription(
            name: name,
            urlString: parsedURL.absoluteString,
            channel: channel,
            refreshMinutes: refreshMinutes,
            maxItems: maxItems
        )
        let saved = store.addFeed(sub)
        return .json(
            ["ok": true, "feed": saved.toDictionary(), "count": store.feeds.count],
            statusCode: 201,
            statusText: "Created"
        )
    }

    private func restResponse(forWaitOutcome outcome: TickerWaitOutcome) -> TickerHTTPResponse {
        if outcome.notFound {
            var payload = waitPayload(outcome)
            payload["error"] = "Interaction '\(outcome.interactionID)' not found."
            return .json(payload, statusCode: 404, statusText: "Not Found")
        }
        if outcome.forbidden {
            var payload = waitPayload(outcome)
            payload["error"] = "Forbidden: interaction '\(outcome.interactionID)' belongs to another principal. Retry with the posting session_id and its key if enabled."
            return .json(payload, statusCode: 403, statusText: "Forbidden")
        }
        return .json(waitPayload(outcome), statusCode: 200, statusText: "OK")
    }

    private func mcpResponse(forWaitOutcome outcome: TickerWaitOutcome) -> [String: Any] {
        var payload = waitPayload(outcome)
        if outcome.notFound {
            payload["error"] = "Interaction '\(outcome.interactionID)' not found."
            return mcpToolJSONResponse(payload, isError: true)
        }
        if outcome.forbidden {
            payload["error"] = "Forbidden: interaction '\(outcome.interactionID)' belongs to another principal. Retry with the posting session_id and its key if enabled."
            return mcpToolJSONResponse(payload, isError: true)
        }
        return mcpToolJSONResponse(payload, isError: false)
    }

    private func channelsPayload() -> [[String: Any]] {
        var ordered: [String] = []
        var seen = Set<String>()
        for channel in store.distinctChannels {
            if seen.insert(channel).inserted {
                ordered.append(channel)
            }
        }
        for muted in config.mutedChannels.sorted() {
            if seen.insert(muted).inserted {
                ordered.append(muted)
            }
        }
        return ordered.map { ch in
            [
                "name": ch,
                "item_count": store.itemCount(inChannel: ch),
                "muted": config.isChannelMuted(ch)
            ]
        }
    }

    // MARK: - Visual Payload Parsing

    public nonisolated static func parseVisualPayload(from raw: Any?) -> TickerVisualPayload? {
        guard let dict = raw as? [String: Any] else { return nil }

        // Metrics
        var metrics: [TickerMetricCard] = []
        if let rawMetrics = dict["metrics"] as? [Any] {
            for element in rawMetrics {
                guard let m = element as? [String: Any],
                      let label = nonEmptyString(m["label"]) else { continue }
                let valueStr: String?
                if let s = nonEmptyString(m["value"]) {
                    valueStr = s
                } else if let n = m["value"] as? NSNumber {
                    valueStr = n.stringValue
                } else {
                    valueStr = nil
                }
                guard let valueStr else { continue }
                let id = nonEmptyString(m["id"])
                let delta = nonEmptyString(m["delta"])
                let tone = normalizeMetricTone(m["tone"] as? String)
                metrics.append(TickerMetricCard(id: id, label: label, value: valueStr, delta: delta, tone: tone))
            }
        }

        // Chart series
        var series: TickerChartSeries?
        if let s = dict["series"] as? [String: Any],
           let title = nonEmptyString(s["title"]) {
            let unit = nonEmptyString(s["unit"])
            let rawType = (nonEmptyString(s["chart_type"]) ?? nonEmptyString(s["chartType"]) ?? "sparkline").lowercased()
            let chartType: TickerChartType = (rawType == "bars" || rawType == "bar") ? .bars : .sparkline
            let threshold = parseDouble(s["threshold"])
            var points: [TickerChartPoint] = []
            if let rawPoints = s["points"] as? [Any] {
                for (idx, element) in rawPoints.enumerated() {
                    if let p = element as? [String: Any],
                       let value = parseDouble(p["value"]) {
                        let label = nonEmptyString(p["label"]) ?? "\(idx + 1)"
                        let id = nonEmptyString(p["id"])
                        points.append(TickerChartPoint(id: id, label: label, value: value))
                    } else if let pair = element as? [Any], pair.count >= 2,
                              let value = parseDouble(pair[1]) {
                        let label = String(describing: pair[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                        points.append(TickerChartPoint(label: label.isEmpty ? "\(idx + 1)" : label, value: value))
                    }
                }
            }
            series = TickerChartSeries(
                title: title,
                unit: unit,
                chartType: chartType,
                points: points,
                threshold: threshold
            )
        }

        // Timeline entries
        var timeline: [TickerTimelineEntry] = []
        if let rawTimeline = dict["timeline"] as? [Any] {
            for element in rawTimeline {
                guard let t = element as? [String: Any],
                      let summary = nonEmptyString(t["summary"]) else { continue }
                let id = nonEmptyString(t["id"])
                let timestamp = nonEmptyString(t["timestamp"]) ?? ""
                let actor = nonEmptyString(t["actor"]) ?? "System"
                let status = TickerIncidentStatus.normalized(from: t["status"] as? String)
                timeline.append(TickerTimelineEntry(
                    id: id,
                    timestamp: timestamp,
                    actor: actor,
                    summary: summary,
                    status: status
                ))
            }
        }

        // Tags
        var tags: [String] = []
        if let rawTags = dict["tags"] as? [Any] {
            for element in rawTags {
                if let tag = nonEmptyString(element) {
                    tags.append(tag)
                }
            }
        }

        let diagramMermaid = nonEmptyString(dict["diagram_mermaid"]) ?? nonEmptyString(dict["diagramMermaid"])
        let imageURL = nonEmptyString(dict["image_url"]) ?? nonEmptyString(dict["imageURL"])

        let payload = TickerVisualPayload(
            metrics: metrics,
            series: series,
            timeline: timeline,
            tags: tags,
            diagramMermaid: diagramMermaid,
            imageURL: imageURL
        )
        return payload.isEmpty ? nil : payload
    }

    private nonisolated static func normalizeMetricTone(_ raw: String?) -> TickerMetricTone {
        guard let raw else { return .normal }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "good", "ok", "success", "green", "positive":
            return .good
        case "warning", "warn", "amber", "yellow", "caution":
            return .warning
        case "critical", "error", "danger", "red", "alert":
            return .critical
        default:
            return .normal
        }
    }

    // MARK: - Formatting & Parsing Helpers

    private nonisolated static let supportedBlockTypeNames: [String] = [
        "callout", "key_value", "code_diff", "progress", "checklist", "choice_group", "text_input"
    ]

    private nonisolated static func cleanPath(from rawPath: String) -> String {
        rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
    }

    private nonisolated static func parseQueryParameters(from rawPath: String) -> [String: String] {
        guard let querySlice = rawPath.split(separator: "?", maxSplits: 1).dropFirst().first else {
            return [:]
        }
        var out: [String: String] = [:]
        for pair in querySlice.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard let rawKey = parts.first else { continue }
            let key = String(rawKey).removingPercentEncoding ?? String(rawKey)
            let rawValue = parts.count > 1 ? String(parts[1]) : ""
            let value = rawValue.removingPercentEncoding ?? rawValue
            out[key] = value
        }
        return out
    }

    private nonisolated static func clampedWaitMs(_ raw: Int) -> Int {
        min(max(raw, 0), 25_000)
    }

    private nonisolated static func clampedExpiresInSeconds(_ raw: Int) -> Int {
        min(max(raw, 30), 86_400)
    }

    private nonisolated static func nonEmptyString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private nonisolated static func parseDouble(_ value: Any?) -> Double? {
        let candidate: Double?
        if let d = value as? Double {
            candidate = d
        } else if let i = value as? Int {
            candidate = Double(i)
        } else if let n = value as? NSNumber {
            candidate = n.doubleValue
        } else if let s = value as? String {
            candidate = Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            candidate = nil
        }
        guard let result = candidate, result.isFinite else { return nil }
        return result
    }

    private nonisolated static func iso8601String(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private func summarizeBridgeResult(toolName: String, args: [String: Any], resultText: String, isError: Bool) -> String {
        if isError {
            return truncatedSummary(resultText)
        }
        if let firstStringArg = args.values.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) {
            return truncatedSummary(firstStringArg)
        }
        return truncatedSummary(resultText.isEmpty ? "Completed \(toolName)" : resultText)
    }

    private func truncatedSummary(_ text: String, maxLength: Int = 88) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard singleLine.count > maxLength else { return singleLine }
        return String(singleLine.prefix(maxLength - 1)) + "…"
    }

    // MARK: - Tool Schemas & JSON-RPC Helpers

    private static let widgetBlockSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "id": ["type": "string", "description": "Optional stable block identifier."],
            "type": [
                "type": "string",
                "enum": ["callout", "key_value", "code_diff", "progress", "checklist", "choice_group", "text_input"],
                "description": "Declarative native widget block type."
            ],
            "tone": [
                "type": "string",
                "enum": ["info", "success", "warning", "critical"],
                "description": "For 'callout' blocks."
            ],
            "title": ["type": "string"],
            "body": ["type": "string", "description": "For 'callout' blocks."],
            "rows": [
                "type": "array",
                "description": "For 'key_value' blocks: array of {label, value, badge?} objects.",
                "items": [
                    "type": "object",
                    "properties": [
                        "label": ["type": "string"],
                        "value": ["type": "string"],
                        "badge": ["type": "string"]
                    ]
                ]
            ],
            "language": ["type": "string", "description": "For 'code_diff' blocks."],
            "snippet": ["type": "string", "description": "For 'code_diff' blocks."],
            "label": ["type": "string", "description": "For 'progress' or 'text_input' blocks."],
            "value": ["type": "number", "description": "For 'progress' blocks (0.0 to 1.0)."],
            "detail": ["type": "string", "description": "For 'progress' blocks."],
            "items": [
                "type": "array",
                "description": "For 'checklist' blocks: array of {id?, label, checked?} or strings.",
                "items": ["type": "object"]
            ],
            "options": [
                "type": "array",
                "description": "For 'choice_group' blocks: array of {id?, label, detail?} or strings.",
                "items": ["type": "object"]
            ],
            "multi_select": ["type": "boolean", "description": "For 'choice_group' blocks."],
            "placeholder": ["type": "string", "description": "For 'text_input' blocks."],
            "multiline": ["type": "boolean", "description": "For 'text_input' blocks."],
            "default_value": ["type": "string", "description": "For 'text_input' blocks."]
        ],
        "required": ["type"]
    ]

    private static let cardActionSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "id": ["type": "string", "description": "Stable action identifier returned in response.action_id."],
            "label": ["type": "string", "description": "Button label displayed to the user."],
            "symbol": ["type": "string", "description": "Optional SF Symbol name."],
            "style": [
                "type": "string",
                "enum": ["primary", "secondary", "destructive"],
                "description": "Visual button emphasis."
            ],
            "hotkey": ["type": "string", "description": "Optional single-character shortcut (e.g. '1', '2')."],
            "requires_evidence": ["type": "boolean", "description": "Require evidence before offering this action."],
            "requires_input": ["type": "boolean", "description": "Require non-empty text input before submitting this action."],
            "closes_card": ["type": "boolean", "description": "Auto-dismiss the inspect popover after submitting (default true)."]
        ],
        "required": ["label"]
    ]

    private static let cardInputSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "placeholder": ["type": "string"],
            "multiline": ["type": "boolean"],
            "submit_label": ["type": "string"]
        ]
    ]

    private static let visualPayloadSchema: [String: Any] = [
        "type": "object",
        "description": "Structured native SwiftUI telemetry visual (metrics, chart series, incident timeline, tags, Mermaid diagram, image URL).",
        "properties": [
            "metrics": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "label": ["type": "string"],
                        "value": ["type": "string"],
                        "delta": ["type": "string"],
                        "tone": ["type": "string", "enum": ["normal", "good", "warning", "critical"]]
                    ],
                    "required": ["label", "value"]
                ]
            ],
            "series": [
                "type": "object",
                "properties": [
                    "title": ["type": "string"],
                    "unit": ["type": "string"],
                    "chart_type": ["type": "string", "enum": ["sparkline", "bars"]],
                    "threshold": ["type": "number"],
                    "points": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "label": ["type": "string"],
                                "value": ["type": "number"]
                            ],
                            "required": ["label", "value"]
                        ]
                    ]
                ],
                "required": ["title", "points"]
            ],
            "timeline": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "timestamp": ["type": "string"],
                        "actor": ["type": "string"],
                        "summary": ["type": "string"],
                        "status": ["type": "string"]
                    ],
                    "required": ["summary"]
                ]
            ],
            "tags": ["type": "array", "items": ["type": "string"]],
            "diagram_mermaid": ["type": "string"],
            "image_url": ["type": "string"]
        ]
    ]

    public static let toolDefinitions: [[String: Any]] = nativeDefinitions.map { definition in
        guard (definition["name"] as? String)?.hasPrefix("ticker_") == true,
              var schema = definition["inputSchema"] as? [String: Any] else { return definition }
        var properties = schema["properties"] as? [String: Any] ?? [:]
        let session = ["type": "string", "pattern": "^[A-Za-z0-9._-]{1,128}$",
                       "description": "Optional local session. Reuse on every call, including polls and receipts."]
        properties["session_id"] = session
        properties["agent_id"] = session
        properties["session_key"] = ["type": "string", "description": "Supply only for a local session that opted into keys."]
        if let name = definition["name"] as? String, keyTools.contains(name) {
            properties["request_session_key"] = ["type": "boolean", "default": false,
                "description": "Opt into a one-time key or recover a lost key while idle. Omit if you cannot persist keys."] as [String: Any]
        }
        if let name = definition["name"] as? String, ["ticker_post_interactive", "ticker_ask"].contains(name) {
            properties["to_session_id"] = ["type": "string", "pattern": "^[A-Za-z0-9._-]{1,128}$",
                "description": "Address another local agent session instead of asking the human."]
        }
        if let name = definition["name"] as? String, ["ticker_post", "ticker_post_interactive", "ticker_ask"].contains(name) {
            properties["origin"] = ["type": "object", "description": TickerProtocolContract.originInstructions,
                "required": ["app"], "properties": ["app": ["type": "string"], "environment_id": ["type": "string"],
                    "thread_id": ["type": "string"], "url": ["type": "string"]]] as [String: Any]
        }
        if properties["to_session_id"] != nil { properties["to_origin"] = properties["origin"] }
        if let name = definition["name"] as? String, ["ticker_clear", "ticker_dismiss"].contains(name) {
            properties["include_pinned"] = ["type": "boolean", "default": false] as [String: Any]
        }
        schema["properties"] = properties
        var result = definition
        result["inputSchema"] = schema
        return result
    }

    private static let nativeDefinitions: [[String: Any]] = [
        [
            "name": "minibox_agent_instructions",
            "description": TickerProtocolContract.Tool.instructions,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "format": [
                        "type": "string",
                        "enum": ["json", "markdown", "skill"],
                        "description": "Choose json for the full catalog, markdown for standing rules, or skill for the canonical SKILL.md."
                    ]
                ]
            ]
        ],
        [
            "name": "ticker_post",
            "description": TickerProtocolContract.Tool.post,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "multi_turn": ["type": "boolean", "description": "Enable follow-up questions via ticker_reply on interactive cards."],
                    "requires_evidence": ["type": "boolean", "description": "Require substantive full_content before requesting approval."],
                    "text": [
                        "type": "string",
                        "description": "Concise Layer 1 human headline to display across the HUD (avoid raw cryptographic IDs here; put full raw evidence/plans in full_content)."
                    ],
                    "details": [
                        "type": "string",
                        "description": "Optional 1–2 sentence Layer 1 executive summary."
                    ],
                    "full_content": [
                        "type": "string",
                        "description": MiniBoxCapabilityRegistry.postingRule
                    ],
                    "source": [
                        "type": "string",
                        "description": "Short sender badge (display-only; provenance for interactive cards is always derived from the authenticated principal)."
                    ],
                    "channel": [
                        "type": "string",
                        "description": "Logical stream channel (default 'general', e.g. 'deploys', 'market', 'tech-news')."
                    ],
                    "category": [
                        "type": "string",
                        "description": "Optional short topic tag (e.g. 'deploy', 'market', 'alert')."
                    ],
                    "message_type": [
                        "type": "string",
                        "description": "Semantic type. For explicit user requests only, use 'report' for reports or 'requested' for other deliverables."
                    ],
                    "type": [
                        "type": "string",
                        "description": "Alias for message_type."
                    ],
                    "priority": [
                        "type": "string",
                        "enum": ["normal", "urgent", "breaking"],
                        "description": "Visual urgency level. 'breaking' and 'urgent' highlight prominently on the HUD."
                    ],
                    "incident_status": [
                        "type": "string",
                        "enum": ["detected", "investigating", "mitigating", "blocked", "resolved", "advisory"],
                        "description": "Optional incident lifecycle status."
                    ],
                    "visual": visualPayloadSchema,
                    "template": [
                        "type": "string",
                        "description": "Optional interactive card template ID (e.g. 'approval', 'decision', 'read_ack', 'diff_review', 'progress', or custom)."
                    ],
                    "blocks": [
                        "type": "array",
                        "description": "Optional declarative widget blocks for interactive cards.",
                        "items": widgetBlockSchema
                    ],
                    "actions": [
                        "type": "array",
                        "description": "Optional interactive action buttons (creates a 2-way interactive card and returns interaction_id).",
                        "items": cardActionSchema
                    ],
                    "input": cardInputSchema,
                    "expires_in_seconds": [
                        "type": "integer",
                        "description": "Optional interaction TTL in seconds (30–86400, default 900 when interactive)."
                    ],
                    "idempotency_key": [
                        "type": "string",
                        "description": "Optional idempotency key for safe interactive card retries."
                    ],
                    "callback_url": [
                        "type": "string",
                        "description": "Optional SSRF-safe webhook URL (http/https loopback or https *.ts.net) receiving an automatic JSON POST when the user responds."
                    ],
                    "url": [
                        "type": "string",
                        "description": "Optional http/https link opened when the user clicks the headline on the HUD."
                    ],
                    "dedupe_key": [
                        "type": "string",
                        "description": "Optional stable key to update an existing headline in place instead of creating duplicates."
                    ],
                    "symbol": [
                        "type": "string",
                        "description": "Optional SF Symbol name to display alongside the headline."
                    ],
                    "ttl_minutes": [
                        "type": "integer",
                        "description": "Optional auto-expiration duration in minutes (omitted = stays until dismissed)."
                    ],
                    "pinned": [
                        "type": "boolean",
                        "description": "If true, pins the headline to the front of the ticker and prevents expiration."
                    ]
                ],
                "required": ["text"]
            ]
        ],
        [
            "name": "ticker_post_interactive",
            "description": TickerProtocolContract.Tool.interactive,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "requires_evidence": ["type": "boolean", "description": "Require substantive full_content before requesting approval."],
                    "text": ["type": "string", "description": "Action-first 1-line human headline shown on Layer 1 (avoid cryptic IDs/slugs here; put raw IDs & full payload in full_content)."],
                    "details": ["type": "string", "description": "Optional 1–2 sentence Layer 1 executive context."],
                    "full_content": ["type": "string", "description": MiniBoxCapabilityRegistry.contextRule],
                    "multi_turn": ["type": "boolean", "description": "When true, marks this card as a live multi-turn conversation thread that can be continued via ticker_reply."],
                    "source": ["type": "string", "description": "Display badge name (display-only; provenance is derived from auth principal)."],
                    "channel": ["type": "string", "description": "Logical channel (default 'general')."],
                    "message_type": ["type": "string", "description": "Optional semantic message type."],
                    "priority": [
                        "type": "string",
                        "enum": ["normal", "urgent", "breaking"],
                        "description": "Urgency level (defaults to template default or 'urgent')."
                    ],
                    "template": [
                        "type": "string",
                        "description": "Built-in ('decision_sheet', 'approval', 'visual_review', 'decision', 'read_ack', 'diff_review', 'progress') or custom template ID."
                    ],
                    "decision_sheet": TickerDecisionSheetIngestion.decisionSheetMCPSchema(),
                    "blocks": [
                        "type": "array",
                        "description": "Declarative widget blocks (callout, key_value, code_diff, progress, checklist, choice_group, text_input).",
                        "items": widgetBlockSchema
                    ],
                    "actions": [
                        "type": "array",
                        "description": "Action buttons (overrides template actions when supplied).",
                        "items": cardActionSchema
                    ],
                    "input": cardInputSchema,
                    "visual": visualPayloadSchema,
                    "visual_mock": TickerVisualMockIngestion.visualMockMCPSchema(),
                    "expires_in_seconds": [
                        "type": "integer",
                        "description": "Interaction expiration in seconds (clamped 30–86400, default 900)."
                    ],
                    "idempotency_key": [
                        "type": "string",
                        "description": "Optional idempotency key per principal; identical replays return the existing interaction_id."
                    ],
                    "callback_url": [
                        "type": "string",
                        "description": "Optional SSRF-safe webhook URL (http/https loopback or https *.ts.net) receiving an automatic JSON POST when the user responds."
                    ],
                    "dedupe_key": ["type": "string", "description": "Optional stable board dedupe key."],
                    "pinned": ["type": "boolean", "description": "Pin the card on the HUD."],
                    "ttl_minutes": ["type": "integer", "description": "Optional board TTL in minutes."],
                    "url": ["type": "string", "description": "Optional http/https reference link."]
                ],
                "required": ["text", "full_content"]
            ]
        ],
        [
            "name": "ticker_answer",
            "description": TickerProtocolContract.Tool.answer,
            "inputSchema": ["type": "object", "required": ["interaction_id", "question_revision", "action_id"], "properties": [
                "question_revision": ["type": "string"],
                "interaction_id": ["type": "string"], "action_id": ["type": "string"], "note": ["type": "string"]
            ]]
        ],
        [
            "name": "ticker_wait",
            "description": TickerProtocolContract.Tool.wait,
            "inputSchema": ["type": "object", "properties": [
                "wait_ms": ["type": "integer", "minimum": 1, "maximum": 55000, "default": 55000]
            ]]
        ],
        [
            "name": "ticker_inbox",
            "description": TickerProtocolContract.Tool.inbox,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "include_acknowledged": ["type": "boolean", "default": false],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 30],
                    "since": ["type": "string", "description": "Exclusive next_cursor (response UUID) or ISO 8601 timestamp."]
                ]
            ]
        ],
        [
            "name": "ticker_get_response",
            "description": TickerProtocolContract.Tool.poll,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "interaction_id": [
                        "type": "string",
                        "description": "The interaction_id returned by ticker_post_interactive, ticker_ask, or ticker_post."
                    ],
                    "wait_ms": [
                        "type": "integer",
                        "description": "Optional long-poll wait in milliseconds (0–25000, default 0 for immediate status check)."
                    ]
                ],
                "required": ["interaction_id"]
            ]
        ],
        [
            "name": "ticker_cancel_interaction",
            "description": TickerProtocolContract.Tool.cancel,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "interaction_id": [
                        "type": "string",
                        "description": "The interaction_id to cancel."
                    ]
                ],
                "required": ["interaction_id"]
            ]
        ],
        [
            "name": "ticker_reply",
            "description": TickerProtocolContract.Tool.reply,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "requires_evidence": ["type": "boolean", "description": "Require substantive full_content before requesting approval."],
                    "interaction_id": ["type": "string", "description": "The interaction_id of the card to continue."],
                    "response_id": ["type": "string", "description": "Current human response UUID. A stale reply is rejected."],
                    "message": ["type": "string", "description": "Your concise reply shown in the live thread."],
                    "author": ["type": "string", "description": "Optional speaker label."],
                    "full_content": ["type": "string", "description": "Optional updated Layer 2 full Markdown/evidence content."],
                    "blocks": ["type": "array", "items": widgetBlockSchema],
                    "actions": ["type": "array", "items": cardActionSchema],
                    "input": cardInputSchema,
                    "expires_in_seconds": ["type": "integer", "description": "Optional new expiry in seconds (30–86400, default 1800)."],
                    "idempotency_key": ["type": "string", "description": "Optional retry-safe idempotency key so retrying the same reply does not append a duplicate turn."],
                    "mode": ["type": "string", "enum": ["ask", "inform", "resolve"]],
                    "resolve": ["type": "boolean", "description": "Set true to close the thread with a completed receipt instead of reopening for another human turn."]
                ],
                "required": ["interaction_id", "message"]
            ]
        ],
        [
            "name": "ticker_ask",
            "description": TickerProtocolContract.Tool.ask,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "requires_evidence": ["type": "boolean", "description": "Require substantive full_content before requesting approval."],
                    "text": ["type": "string", "description": "Concise human question or decision headline (Layer 1 — avoid raw cryptic IDs)."],
                    "details": ["type": "string", "description": "Optional 1–2 sentence summary."],
                    "full_content": ["type": "string", "description": MiniBoxCapabilityRegistry.contextRule],
                    "multi_turn": ["type": "boolean", "description": "Enable multi-turn thread continuity via ticker_reply."],
                    "source": ["type": "string", "description": "Display badge name."],
                    "channel": ["type": "string", "description": "Logical channel (default 'general')."],
                    "message_type": ["type": "string", "description": "Optional semantic message type."],
                    "priority": [
                        "type": "string",
                        "enum": ["normal", "urgent", "breaking"],
                        "description": "Urgency level (default 'urgent' or template default)."
                    ],
                    "template": ["type": "string", "description": "Optional built-in ('decision_sheet', 'approval', 'visual_review', 'decision', 'read_ack', 'diff_review', 'progress') or custom template ID."],
                    "decision_sheet": TickerDecisionSheetIngestion.decisionSheetMCPSchema(),
                    "blocks": ["type": "array", "items": widgetBlockSchema],
                    "actions": ["type": "array", "items": cardActionSchema],
                    "input": cardInputSchema,
                    "visual": visualPayloadSchema,
                    "visual_mock": TickerVisualMockIngestion.visualMockMCPSchema(),
                    "expires_in_seconds": ["type": "integer", "description": "Interaction expiration in seconds (30–86400, default 900)."],
                    "idempotency_key": ["type": "string", "description": "Optional idempotency key for safe retries."],
                    "callback_url": [
                        "type": "string",
                        "description": "Optional SSRF-safe webhook URL (http/https loopback or https *.ts.net) receiving an automatic JSON POST when the user responds."
                    ],
                    "dedupe_key": ["type": "string"],
                    "pinned": ["type": "boolean"],
                    "ttl_minutes": ["type": "integer"],
                    "url": ["type": "string"],
                    "wait_ms": [
                        "type": "integer",
                        "description": "How long to wait for the user's answer in milliseconds (0–25000, default 15000)."
                    ]
                ],
                "required": ["text", "full_content"]
            ]
        ],
        [
            "name": "ticker_templates",
            "description": TickerProtocolContract.Tool.templates,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["list", "save", "delete"],
                        "description": "Operation to perform (default 'list')."
                    ],
                    "id": ["type": "string", "description": "Template slug ID (optional for save, required for delete)."],
                    "name": ["type": "string", "description": "Human-readable template name (for save)."],
                    "description": ["type": "string", "description": "Template description (for save)."],
                    "category": ["type": "string", "description": "Template category tag (for save)."],
                    "default_priority": [
                        "type": "string",
                        "enum": ["normal", "urgent", "breaking"],
                        "description": "Default card priority (for save)."
                    ],
                    "blocks": ["type": "array", "items": widgetBlockSchema],
                    "actions": ["type": "array", "items": cardActionSchema],
                    "input": cardInputSchema
                ]
            ]
        ],
        [
            "name": "ticker_heartbeat",
            "description": TickerProtocolContract.Tool.heartbeat,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": [
                        "type": "string",
                        "description": "Optional agent session identifier."
                    ]
                ]
            ]
        ],
        [
            "name": "ticker_update",
            "description": TickerProtocolContract.Tool.update,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "UUID of the ticker item to update."],
                    "dedupe_key": ["type": "string", "description": "Dedupe key of the ticker item to update."],
                    "text": ["type": "string", "description": "Updated headline text."],
                    "details": ["type": "string", "description": "Updated detail summary."],
                    "full_content": ["type": "string", "description": "Updated Layer 2 full Markdown/evidence content (up to 64 KB UTF-8)."],
                    "priority": [
                        "type": "string",
                        "enum": ["normal", "urgent", "breaking"],
                        "description": "Updated urgency level."
                    ],
                    "channel": ["type": "string", "description": "Updated channel name."],
                    "url": ["type": "string", "description": "Updated link URL."],
                    "pinned": ["type": "boolean", "description": "Pin or unpin the item."],
                    "read": ["type": "boolean", "description": "Mark the item as read or unread."],
                    "agent_receipt_phase": [
                        "type": "string",
                        "enum": ["received", "completed", "failed"],
                        "description": "Optional closed-loop execution receipt phase for an interactive card owned by this principal."
                    ],
                    "agent_receipt_detail": [
                        "type": "string",
                        "description": "Optional human-readable outcome detail (e.g. '18 tests passed') paired with agent_receipt_phase."
                    ],
                    "response_id": [
                        "type": "string",
                        "description": "Required with agent_receipt_phase. UUID of the specific human response this receipt applies to (prevents cross-turn receipt races)."
                    ]
                ]
            ]
        ],
        [
            "name": "ticker_list",
            "description": TickerProtocolContract.Tool.list,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "include_expired": ["type": "boolean", "description": "Include expired items."],
                    "source": ["type": "string", "description": "Optional filter by source name."],
                    "channel": ["type": "string", "description": "Optional filter by channel name."],
                    "limit": ["type": "integer", "description": "Maximum items to return (default 30)."]
                ]
            ]
        ],
        [
            "name": "ticker_dismiss",
            "description": TickerProtocolContract.Tool.dismiss,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "UUID of the ticker item to remove."],
                    "dedupe_key": ["type": "string", "description": "Dedupe key of the ticker item to remove."]
                ]
            ]
        ],
        [
            "name": "ticker_clear",
            "description": TickerProtocolContract.Tool.clear,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "keep_pinned": ["type": "boolean", "description": "When true, preserves pinned headlines."],
                    "channel": ["type": "string", "description": "Optional channel name to clear exclusively."]
                ]
            ]
        ],
        [
            "name": "ticker_channels",
            "description": TickerProtocolContract.Tool.channels,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["list", "mute", "unmute"],
                        "description": "Operation to perform (default 'list')."
                    ],
                    "channel": [
                        "type": "string",
                        "description": "Channel name required when action is 'mute' or 'unmute'."
                    ]
                ]
            ]
        ],
        [
            "name": "ticker_subscribe_feed",
            "description": TickerProtocolContract.Tool.subscribe,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["list", "add", "remove"],
                        "description": "Operation to perform (default 'list')."
                    ],
                    "id": [
                        "type": "string",
                        "description": "Feed UUID (required for 'remove')."
                    ],
                    "name": [
                        "type": "string",
                        "description": "Display name for the feed source (required for 'add')."
                    ],
                    "url": [
                        "type": "string",
                        "description": "RSS 2.0 or Atom feed http/https URL (required for 'add')."
                    ],
                    "channel": [
                        "type": "string",
                        "description": "Channel name for ingested headlines (default 'news')."
                    ],
                    "refresh_minutes": [
                        "type": "integer",
                        "description": "Polling interval in minutes (5–240, default 15)."
                    ],
                    "max_items": [
                        "type": "integer",
                        "description": "Maximum entries ingested per poll (1–20, default 6)."
                    ]
                ]
            ]
        ],
        [
            "name": "ticker_set_visible",
            "description": TickerProtocolContract.Tool.visible,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "visible": ["type": "boolean", "description": "true to show the HUD, false to hide it."]
                ],
                "required": ["visible"]
            ]
        ],
        [
            "name": "ticker_set_hud_layout",
            "description": TickerProtocolContract.Tool.layout,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "view_mode": [
                        "type": "string",
                        "enum": TickerHUDPresentation.allCases.map(\.rawValue),
                        "description": "How the user reads the messages: bar (one line), list, columns (one per AI), focus (one decision at a time), recap (last minutes), paths (what each option changes), filter (what was cut)."
                    ],
                    "focus_filter": [
                        "type": "string",
                        "enum": ["all", "unread", "breaking", "urgent", "pinned"],
                        "description": "HUD focus filter."
                    ],
                    "dnd_enabled": [
                        "type": "boolean",
                        "description": "Enable or disable Do Not Disturb (silences sounds & HUD wake)."
                    ],
                    "density": [
                        "type": "string",
                        "enum": MiniBoxVisualDensity.allCases.map(\.rawValue),
                        "description": "Spacing for every MiniBox window."
                    ],
                    "mute_channels": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Channel slugs to mute."
                    ],
                    "unmute_channels": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Channel slugs to unmute."
                    ],
                    "auto_promote_interactive_to_inbox": [
                        "type": "boolean",
                        "description": "Open the Inbox when a 2-way card arrives."
                    ],
                    "reading_scale": [
                        "type": "number",
                        "description": "Text size for every MiniBox window (0.75 to 2.00, default 1.0)."
                    ],
                    "instruction": [
                        "type": "string",
                        "description": "One exact command in PT-BR or English, for example 'abre o inbox' or 'mute #builds'."
                    ]
                ]
            ]
        ],
        [
            "name": "ticker_status",
            "description": TickerProtocolContract.Tool.status,
            "inputSchema": [
                "type": "object",
                "properties": [:]
            ]
        ]
    ]

    private func jsonRPCResult(id: Any, result: [String: Any]) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
    }

    private func jsonRPCError(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
    }

    private func mcpToolResponse(text: String, isError: Bool) -> [String: Any] {
        [
            "content": [
                ["type": "text", "text": text]
            ],
            "isError": isError
        ]
    }

    private func mcpToolJSONResponse(_ payload: [String: Any], isError: Bool = false) -> [String: Any] {
        let jsonStr: String
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            jsonStr = str
        } else {
            jsonStr = "{}"
        }
        return mcpToolResponse(text: jsonStr, isError: isError)
    }

    private func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double {
            guard d.isFinite, d >= Double(Int.min), d < Double(Int.max) else {
                return nil
            }
            return Int(exactly: d.rounded(.towardZero))
        }
        if let s = value as? String {
            return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}

// MARK: - Enriched 2-Way Interactive & Tailscale Instruction Pack Extension

public extension TickerInstructionPackBuilder {
    static let interactiveToolSummaries: [TickerMCPToolSummary] = [
        TickerMCPToolSummary(name: "ticker_answer", ownerAppID: "ticker", description: TickerProtocolContract.Tool.answer),
        TickerMCPToolSummary(name: "ticker_wait", ownerAppID: "ticker", description: TickerProtocolContract.Tool.wait),
        TickerMCPToolSummary(name: "ticker_inbox", ownerAppID: "ticker", description: TickerProtocolContract.Tool.inbox),
        TickerMCPToolSummary(name: "ticker_post_interactive", ownerAppID: "ticker", description: TickerProtocolContract.Tool.interactive),
        TickerMCPToolSummary(name: "ticker_get_response", ownerAppID: "ticker", description: TickerProtocolContract.Tool.poll),
        TickerMCPToolSummary(name: "ticker_cancel_interaction", ownerAppID: "ticker", description: TickerProtocolContract.Tool.cancel),
        TickerMCPToolSummary(name: "ticker_reply", ownerAppID: "ticker", description: TickerProtocolContract.Tool.reply),
        TickerMCPToolSummary(name: "ticker_ask", ownerAppID: "ticker", description: TickerProtocolContract.Tool.ask),
        TickerMCPToolSummary(name: "ticker_templates", ownerAppID: "ticker", description: TickerProtocolContract.Tool.templates),
        TickerMCPToolSummary(name: "ticker_heartbeat", ownerAppID: "ticker", description: TickerProtocolContract.Tool.heartbeat),
    ]

    static func allInteractiveToolSummaries(extraTools: [TickerMCPToolSummary]) -> [TickerMCPToolSummary] {
        var result = nativeToolSummaries.map { tool in
            let description: String
            switch tool.name {
            case "minibox_agent_instructions": description = TickerProtocolContract.Tool.instructions
            case "ticker_post": description = TickerProtocolContract.Tool.post
            case "ticker_update": description = TickerProtocolContract.Tool.update
            case "ticker_list": description = TickerProtocolContract.Tool.list
            case "ticker_dismiss": description = TickerProtocolContract.Tool.dismiss
            case "ticker_clear": description = TickerProtocolContract.Tool.clear
            case "ticker_channels": description = TickerProtocolContract.Tool.channels
            case "ticker_subscribe_feed": description = TickerProtocolContract.Tool.subscribe
            case "ticker_set_visible": description = TickerProtocolContract.Tool.visible
            case "ticker_status": description = TickerProtocolContract.Tool.status
            default: description = tool.description
            }
            return TickerMCPToolSummary(name: tool.name, ownerAppID: tool.ownerAppID, description: description)
        }
        result.append(.init(name: "ticker_set_hud_layout", ownerAppID: "ticker", description: TickerProtocolContract.Tool.layout))
        result += interactiveToolSummaries
        var seen = Set(result.map(\.name))
        for tool in extraTools where seen.insert(tool.name).inserted {
            result.append(tool)
        }
        return result
    }

    static func widgetBlockDocumentation() -> [[String: Any]] {
        [
            [
                "type": "callout",
                "description": "Highlighted status banner with tone ('info' | 'success' | 'warning' | 'critical'), optional title, and body."
            ],
            [
                "type": "key_value",
                "description": "Structured key/value table with optional title and rows: [{label, value, badge?}]."
            ],
            [
                "type": "code_diff",
                "description": "Monospaced code or unified diff block with optional title, language, and snippet."
            ],
            [
                "type": "progress",
                "description": "Live progress bar with label, value (0.0–1.0), and optional detail."
            ],
            [
                "type": "checklist",
                "description": "Interactive checkable task list with optional title and items: [{id?, label, checked?}]; user check state is returned in response.checked_ids."
            ],
            [
                "type": "choice_group",
                "description": "Single- or multi-select option picker with optional title, multi_select, and options: [{id?, label, detail?}]; selections are returned in response.selected_choices."
            ],
            [
                "type": "text_input",
                "description": "Inline text field block with optional label, placeholder, multiline, and default_value; user text is returned in response.form_values."
            ]
        ]
    }

    static func interactiveMarkdownSection(
        snapshot: TickerInstructionPackSnapshot,
        templates: [TickerCardTemplate]
    ) -> String {
        let baseURL = snapshot.mcpEndpointURL.hasSuffix("/mcp")
            ? String(snapshot.mcpEndpointURL.dropLast(4))
            : "http://127.0.0.1:4789"
        let builtInLines = templates.filter(\.isBuiltIn).map { tpl in
            "- `\(tpl.id)` (**\(tpl.name)**): \(tpl.description)"
        }
        let customTemplates = templates.filter { !$0.isBuiltIn }
        let customSection: String
        if customTemplates.isEmpty {
            customSection = "- _(No user-saved custom templates yet — save new ones via `ticker_templates` with `action: \"save\"`.)_"
        } else {
            customSection = customTemplates.map { tpl in
                "- `\(tpl.id)` (**\(tpl.name)**, custom): \(tpl.description)"
            }.joined(separator: "\n")
        }

        return """

        ### Requested deliveries
        When the user explicitly asks for delivery in Radar, use `ticker_post` with `message_type: "report"` for a requested report or `message_type: "requested"` for other requests. Include the complete deliverable and mention the request in `full_content`. Both appear in “Pedidos por você” and bypass AI filtering. For unsolicited reports use `category: "report"` instead.

        ### 2-Way Interactive Cards
        \(MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(baseURL: baseURL))

        - **REST & Live SSE Mirrors:** `POST \(baseURL)/api/interactions`, `GET \(baseURL)/api/interactions/<id>?wait_ms=15000`, `POST \(baseURL)/api/interactions/<id>/reply`, `POST \(baseURL)/api/interactions/<id>/cancel`, `GET/POST \(baseURL)/api/templates`, and live SSE stream `GET \(baseURL)/api/responses/stream` (`event: interaction_response`).

        ### 7 Declarative Native Widget Blocks (`blocks`)
        - `callout`: `{type:"callout", tone:"info|success|warning|critical", title?, body}`
        - `key_value`: `{type:"key_value", title?, rows:[{label, value, badge?}]}`
        - `code_diff`: `{type:"code_diff", title?, language?, snippet}`
        - `progress`: `{type:"progress", label, value:0.0..1.0, detail?}`
        - `checklist`: `{type:"checklist", title?, items:[{id?, label, checked?}]}`
        - `choice_group`: `{type:"choice_group", title?, multi_select?:false, options:[{id?, label, detail?}]}`
        - `text_input`: `{type:"text_input", label?, placeholder, multiline?:false, default_value?}`

        ### Built-In Card Templates (`template`)
        \(builtInLines.joined(separator: "\n"))

        ### User Custom Templates
        \(customSection)

        ### Remote Access via Tailscale Serve (HTTPS)
        - Keep MiniBox bound to localhost (`127.0.0.1`) and expose it privately over your Tailnet with automatic TLS: `tailscale serve --bg \(baseURL)`.
        - Issue a scoped principal Bearer token (`mbtp_...`, scope `ticker_only` or `full_suite`) in MiniBox, Radar settings and send `Authorization: Bearer <token>` on every remote request.
        - Remote requests and non-localhost browser `Origin` headers are strictly enforced (fail-closed Bearer auth + strict localhost-only CORS).
        """
    }

    static func enrichedClaudeMarkdownSnippet(
        snapshot: TickerInstructionPackSnapshot,
        templates: [TickerCardTemplate]
    ) -> String {
        let safeSnapshot = snapshot.redactedForServerResponse()
        let baseURL = safeSnapshot.mcpEndpointURL.hasSuffix("/mcp")
            ? String(safeSnapshot.mcpEndpointURL.dropLast(4))
            : "http://127.0.0.1:4789"
        let port = URL(string: baseURL)?.port ?? 4789
        let capabilitiesSection = MiniBoxCapabilityRegistry.agentInstructionsMarkdown(serverPort: port)
            .replacingOccurrences(of: "http://127.0.0.1:\(port)", with: baseURL)
        return claudeMarkdownSnippet(snapshot: safeSnapshot)
            + "\n"
            + capabilitiesSection
            + "\n"
            + interactiveMarkdownSection(snapshot: safeSnapshot, templates: templates)
    }

    static func enrichedUniversalSystemPrompt(
        snapshot: TickerInstructionPackSnapshot,
        templates: [TickerCardTemplate]
    ) -> String {
        let safeSnapshot = snapshot.redactedForServerResponse()
        let baseURL = safeSnapshot.mcpEndpointURL.hasSuffix("/mcp")
            ? String(safeSnapshot.mcpEndpointURL.dropLast(4))
            : "http://127.0.0.1:4789"
        let port = URL(string: baseURL)?.port ?? 4789
        let base = universalSystemPrompt(snapshot: safeSnapshot)
            .replacingOccurrences(of: "http://127.0.0.1:\(port)", with: baseURL)
        let templateIDs = templates.map(\.id).joined(separator: ", ")
        return """
        \(base)

        2-Way Interactive Cards:
        \(TickerProtocolContract.initializeInstructions)
        - Use `ticker_ask` (1-call post + wait) or `ticker_post_interactive` + `ticker_get_response` / `ticker_cancel_interaction` when you need a human approval, decision, or review.
        - Available templates: \(templateIDs). Call `ticker_templates` for full block/action definitions.
        - Declarative widget block types: callout, key_value, code_diff, progress, checklist, choice_group, text_input.
        - For remote agents over Tailscale (`\(baseURL)`), authenticate with a scoped Bearer token (`Authorization: Bearer <MINIBOX_BEARER_TOKEN>`) and optionally subscribe to live SSE responses at `\(baseURL)/api/responses/stream`.
        """
    }

    static func enrichedInstructionsPayload(
        snapshot: TickerInstructionPackSnapshot,
        templates: [TickerCardTemplate]
    ) -> [String: Any] {
        let safeSnapshot = snapshot.redactedForServerResponse()
        let allTools = allInteractiveToolSummaries(extraTools: safeSnapshot.extraTools).map { tool -> [String: Any] in
            [
                "name": tool.name,
                "owner_app": tool.ownerAppID,
                "description": tool.description
            ]
        }
        let baseURL = safeSnapshot.mcpEndpointURL.hasSuffix("/mcp")
            ? String(safeSnapshot.mcpEndpointURL.dropLast(4))
            : "http://127.0.0.1:4789"

        return [
            "service": "minibox-mcp-hub",
            "protocol_generation": MiniBoxCapabilityRegistry.currentGeneration,
            "discovery_rule": MiniBoxCapabilityRegistry.discoveryRuleLine,
            "capabilities": MiniBoxCapabilityRegistry.all.map { $0.toDictionary() },
            "skill_markdown": MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(baseURL: baseURL),
            "protocol": TickerProtocolContract.initializeInstructions,
            "endpoints": [
                "inbox": "\(baseURL)/api/inbox",
                "inbox_wait": "\(baseURL)/api/inbox/wait",
                "capabilities": "\(baseURL)/api/v1/capabilities",
                "skill": "\(baseURL)/api/v1/skill.md",
                "protocol_health": "\(baseURL)/api/v1/protocol-health",
                "verify_2way": "\(baseURL)/api/v1/verify-2way",
                "mcp": safeSnapshot.mcpEndpointURL,
                "rest_items": safeSnapshot.restEndpointURL,
                "instructions": safeSnapshot.instructionsEndpointURL,
                "interactions": "\(baseURL)/api/interactions",
                "templates": "\(baseURL)/api/templates",
                "responses_stream": "\(baseURL)/api/responses/stream"
            ],
            "auth_required": safeSnapshot.requireAuthToken,
            "standing_instructions": safeSnapshot.instructions.toDictionary(),
            "available_tools": allTools,
            "tool_count": allTools.count,
            "widget_blocks": widgetBlockDocumentation(),
            "templates": templates.map { $0.toDictionary() },
            "tailscale_remote_access": [
                "recommended_command": "tailscale serve --bg \(baseURL)",
                "auth_header": "Authorization: Bearer \(TickerInstructionPackSnapshot.redactedAuthTokenPlaceholder)",
                "scopes": ["ticker_only", "full_suite"],
                "sse_stream_endpoint": "\(baseURL)/api/responses/stream"
            ],
            "markdown_guide": enrichedClaudeMarkdownSnippet(snapshot: safeSnapshot, templates: templates),
            "universal_prompt": enrichedUniversalSystemPrompt(snapshot: safeSnapshot, templates: templates),
            "curl_urgent_example": curlUrgentExample(snapshot: safeSnapshot)
        ]
    }

    static func enrichedInstructionsJSON(
        snapshot: TickerInstructionPackSnapshot,
        templates: [TickerCardTemplate]
    ) -> String {
        let payload = enrichedInstructionsPayload(snapshot: snapshot, templates: templates)
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        return "{}"
    }
}
