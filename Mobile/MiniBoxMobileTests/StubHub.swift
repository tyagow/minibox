import Foundation
import ObjectiveC
@testable import MiniBoxMobile

/// A hermetic Mac Operator Hub for tests. It answers inside the app process through URLProtocol,
/// so no socket, port, Tailscale host or real Mac is touched.
///
/// `MobileSessionFactory` builds its sessions from `URLSessionConfiguration.ephemeral`. The stub swaps that
/// class getter once (the OHHTTPStubs technique) to put `StubHubProtocol` first in `protocolClasses`.
final class StubHub: @unchecked Sendable {
    enum Reply {
        case json(Int, Any)
        case raw(Int, String, Data)
        case transportError(URLError.Code)
        /// Sends headers and the given frames, then keeps the response open until the client cancels.
        case eventStream(status: Int, frames: [String])
    }

    static let shared = StubHub()
    static let origin = URL(string: "https://stub-hub.veto.test")!

    private let lock = NSLock()
    private var routes: [String: [Reply]] = [:]
    private(set) var hits: [String] = []
    private var bodies: [String: [Data]] = [:]

    func reset() {
        lock.lock(); defer { lock.unlock() }
        routes = [:]
        hits = []
        bodies = [:]
    }

    /// JSON bodies the app sent to a path, oldest first.
    func sentBodies(_ path: String) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return (bodies[path] ?? []).compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    fileprivate func record(_ body: Data, for path: String) {
        lock.lock(); defer { lock.unlock() }
        bodies[path, default: []].append(body)
    }

    /// Queues replies for a path. The last reply repeats once the queue has one item left.
    func on(_ path: String, _ replies: Reply...) {
        lock.lock(); defer { lock.unlock() }
        routes[path] = replies
    }

    func hitCount(_ path: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return hits.filter { $0 == path }.count
    }

    fileprivate func next(for path: String) -> Reply {
        lock.lock(); defer { lock.unlock() }
        hits.append(path)
        guard var queue = routes[path], !queue.isEmpty else { return .json(404, ["error": "missing"]) }
        let reply = queue.count > 1 ? queue.removeFirst() : queue[0]
        routes[path] = queue
        return reply
    }

    // MARK: Install

    private static let installOnce: Void = {
        guard let original = class_getClassMethod(URLSessionConfiguration.self,
                                                  #selector(getter: URLSessionConfiguration.ephemeral)),
              let replacement = class_getClassMethod(URLSessionConfiguration.self,
                                                     #selector(URLSessionConfiguration.stubHub_ephemeral)) else {
            fatalError("Could not swizzle URLSessionConfiguration.ephemeral")
        }
        method_exchangeImplementations(original, replacement)
    }()

    static func install() { _ = installOnce }

    // MARK: Fixtures shaped exactly like TickerMobileOperatorServer

    static let capabilities: [String: Any] = [
        "protocol_generation": 4, "mobile_version": 1, "hub_name": "Mac de teste",
        "granted_scopes": MobileScope.allCases.map(\.rawValue), "max_body_bytes": 262_144,
        "supports_decision_sheet": true, "supports_visual_mock": true
    ]

    /// A decision that can no longer be answered, shaped like the Mac sends it.
    /// `status`: the round's status; `expired` puts the deadline in the past; `actions` false sends no choice.
    static func question(id: UUID, text: String, status: String = "pending", expired: Bool = false,
                         actions: Bool = true, sheetItems: Int? = nil, revision: String = "rev-1") -> [String: Any] {
        var item = self.item(id: id, text: text, details: nil, pending: actions && status == "pending")
        item["interaction_id"] = "int-\(id.uuidString)"
        item["round_hash"] = "round-1"
        item["interaction_status"] = status
        item["revision"] = revision
        if expired { item["expires_at"] = Date().addingTimeInterval(-120).ISO8601Format() }
        if !actions { item["actions"] = [] as [Any] }
        if let sheetItems {
            item["decision_sheet"] = ["title": "Decisões", "preselect_normal_recommendations": true,
                                      "items": (0..<sheetItems).map { ["id": "D\($0)", "title": "Item \($0)",
                                                                        "recommendation": "Aceitar", "stakes": "normal",
                                                                        "evidence": [] as [String]] }] as [String: Any]
        }
        return item
    }

    static func item(id: UUID = UUID(), text: String, details: String?, pending: Bool) -> [String: Any] {
        var item: [String: Any] = [
            "id": id.uuidString, "revision": "rev-1", "source": "Claude Code", "channel": "agents",
            "text": text, "details": details ?? NSNull(), "priority": "normal",
            "updated_at": Date().ISO8601Format(), "is_read": false, "is_pinned": false, "archived_at": NSNull(),
            "has_pending_interaction": pending, "interaction_id": pending ? "int-\(id.uuidString)" : NSNull(),
            "round_hash": pending ? "round-1" : NSNull(), "expires_at": NSNull(),
            "actions": pending ? [
                ["id": "publish", "label": "Publicar", "style": "primary", "requires_input": false, "closes_card": true,
                 "requires_confirmation": false, "is_high_stakes": false],
                ["id": "wait", "label": "Esperar", "style": "secondary", "requires_input": false, "closes_card": true,
                 "requires_confirmation": false, "is_high_stakes": false]
            ] : [],
            "receipt_phase": NSNull(), "receipt_detail": NSNull(),
            "body_digest": "00", "is_remote_stream": false, "visual_mock": NSNull(), "decision_sheet": NSNull()
        ]
        item["details"] = details ?? NSNull()
        return item
    }

    static func board(_ items: [[String: Any]], cursor: String = "c1") -> [String: Any] {
        ["epoch": UUID().uuidString, "cursor": cursor, "revision": "r1",
         "server_time": Date().ISO8601Format(), "active": items, "archived": []]
    }

    /// The happy Hub: capabilities, one decision and one update, and an open event stream.
    func serveHealthyBoard() {
        on("/api/v1/capabilities", .json(200, Self.capabilities))
        on("/api/items", .json(200, Self.board([
            Self.item(text: "Publicar a versão 2.4 agora?", details: "Os testes passaram.", pending: true),
            Self.item(text: "A galeria abre em menos de um segundo.", details: nil, pending: false)
        ])))
        on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
    }
}

extension URLSessionConfiguration {
    /// After the swap this selector holds the original `ephemeral` getter.
    @objc class func stubHub_ephemeral() -> URLSessionConfiguration {
        let configuration = stubHub_ephemeral()
        configuration.protocolClasses = [StubHubProtocol.self] + (configuration.protocolClasses ?? [])
        return configuration
    }
}

final class StubHubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == StubHub.origin.host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if let body = Self.body(of: request) { StubHub.shared.record(body, for: url.path) }
        switch StubHub.shared.next(for: url.path) {
        case .json(let status, let object):
            let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            respond(status, "application/json", body, finish: true)
        case .raw(let status, let type, let body):
            respond(status, type, body, finish: true)
        case .transportError(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .eventStream(let status, let frames):
            respond(status, "text/event-stream", Data(frames.joined().utf8), finish: status != 200)
            guard status == 200 else { return }
            // Like TickerMobileOperatorServer.didBind: a comment frame keeps the stream alive.
            heartbeat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.client?.urlProtocol(self, didLoad: Data(": heartbeat\n\n".utf8))
            }
        }
    }

    private var heartbeat: Timer?

    /// URLSession moves the body into a stream before a URLProtocol sees it.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private func respond(_ status: Int, _ type: String, _ body: Data, finish: Bool) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {
        heartbeat?.invalidate()
        heartbeat = nil
    }
}
