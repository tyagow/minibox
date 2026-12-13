import Foundation
import Network
import Observation

public enum TickerServerStatus: Equatable, Sendable {
    case stopped
    case starting
    case running(port: Int, external: Bool)
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var summaryText: String {
        switch self {
        case .stopped:
            return "MCP server stopped"
        case .starting:
            return "Starting MCP server…"
        case .running(let port, let external):
            return external
                ? "Listening on 0.0.0.0:\(port) (External + Local)"
                : "Listening on 127.0.0.1:\(port) (Localhost)"
        case .failed(let reason):
            return "Server error: \(reason)"
        }
    }
}

/// Embedded lightweight HTTP/1.1 + Streamable HTTP MCP + SSE server powered by Apple's `Network.framework`.
/// Runs inside MiniBox with zero external runtime dependencies so Claude Code, Codex, T3 Code,
/// Cursor, webhooks, or Tailscale-proxied remote agents can push live news and 2-way interactive cards
/// directly onto the Ticker HUD.
@MainActor
@Observable
public final class TickerMCPServer {
    public nonisolated static let maxBodyBytes: Int = 2_097_152
    public nonisolated static let maxHeaderBytes: Int = 65_536
    public nonisolated static let maxInFlightSSESends: Int = 32

    public private(set) var status: TickerServerStatus = .stopped
    public private(set) var requestCount: Int = 0
    public private(set) var lastRequestAt: Date?

    private let handler: TickerMCPHandler
    private let queue = DispatchQueue(label: "com.tiago.minibox.ticker.mcp-server", qos: .userInitiated)
    private let taskRegistry = ConnectionTaskRegistry()
    private var listener: NWListener?

    public init(handler: TickerMCPHandler) {
        self.handler = handler
    }

    public func start(port: Int, allowExternalBind: Bool) {
        stop()

        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            status = .failed("Invalid port \(port)")
            return
        }

        status = .starting

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            if !allowExternalBind {
                params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
            }
            let newListener = allowExternalBind
                ? try NWListener(using: params, on: nwPort)
                : try NWListener(using: params)

            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.status = .running(port: port, external: allowExternalBind)
                    case .failed(let error):
                        self.status = .failed(error.localizedDescription)
                    case .cancelled:
                        if case .failed = self.status { return }
                        self.status = .stopped
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }

            self.listener = newListener
            newListener.start(queue: queue)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        taskRegistry.cancelAll()
        status = .stopped
    }

    // MARK: - Loopback Endpoint Detection

    public nonisolated static func isLoopbackEndpoint(_ endpoint: NWEndpoint) -> Bool {
        switch endpoint {
        case .hostPort(let host, _):
            return isLoopbackHost(host)
        case .unix:
            return true
        default:
            return false
        }
    }

    public nonisolated static func remotePeerIPAddress(from endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address):
            let bytes = Array(address.rawValue)
            guard bytes.count == 4 else { return nil }
            return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
        case .ipv6(let address):
            let bytes = Array(address.rawValue)
            if bytes.count == 16,
               bytes[0..<10].allSatisfy({ $0 == 0 }),
               bytes[10] == 0xFF,
               bytes[11] == 0xFF {
                return "\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])"
            }
            let stripped = address.debugDescription
                .split(separator: "%", maxSplits: 1)
                .first
                .map(String.init) ?? address.debugDescription
            let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .name(let rawName, _):
            let stripped = rawName
                .split(separator: "%", maxSplits: 1)
                .first
                .map(String.init) ?? rawName
            let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        @unknown default:
            return nil
        }
    }

    public nonisolated static func isLoopbackHost(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case .ipv4(let address):
            if address == .loopback { return true }
            let raw = address.rawValue
            return raw.count == 4 && raw[raw.startIndex] == 127
        case .ipv6(let address):
            if address == .loopback { return true }
            let bytes = Array(address.rawValue)
            // IPv4-mapped IPv6 loopback: ::ffff:127.x.x.x
            if bytes.count == 16 {
                let zeroPrefix = bytes[0..<10].allSatisfy { $0 == 0 }
                let ffffMarker = bytes[10] == 0xFF && bytes[11] == 0xFF
                if zeroPrefix && ffffMarker && bytes[12] == 127 {
                    return true
                }
            }
            return false
        case .name(let rawName, _):
            let stripped = rawName
                .split(separator: "%", maxSplits: 1)
                .first
                .map(String.init) ?? rawName
            let normalized = stripped
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return normalized == "localhost"
                || normalized == "127.0.0.1"
                || normalized == "::1"
                || normalized == "[::1]"
        @unknown default:
            return false
        }
    }

    // MARK: - Connection Lifecycle (Runs on `queue`)

    private nonisolated func accept(_ connection: NWConnection) {
        let connectionID = UUID()
        let isLoopback = Self.isLoopbackEndpoint(connection.endpoint)
        let remotePeerIP = Self.remotePeerIPAddress(from: connection.endpoint)
        let bufferBox = ConnectionBuffer()

        taskRegistry.register(id: connectionID, connection: connection)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.taskRegistry.cleanup(id: connectionID, cancelConnection: false)
            default:
                break
            }
        }

        connection.start(queue: queue)
        receiveChunk(
            on: connection,
            bufferBox: bufferBox,
            connectionID: connectionID,
            isLoopback: isLoopback,
            remotePeerIP: remotePeerIP
        )
    }

    private nonisolated func receiveChunk(
        on connection: NWConnection,
        bufferBox: ConnectionBuffer,
        connectionID: UUID,
        isLoopback: Bool,
        remotePeerIP: String?
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if self.taskRegistry.isClosed(id: connectionID) {
                return
            }

            if let data, !data.isEmpty {
                bufferBox.append(data)
            }

            switch Self.parseHTTPRequest(from: bufferBox.data, isLoopback: isLoopback, remotePeerIP: remotePeerIP) {
            case .parsed(let parsed):
                // Keep monitoring socket EOF/errors while long-poll or SSE is active so mid-flight client
                // disconnects cancel in-flight Tasks immediately and release continuations cleanly.
                self.watchForDisconnect(on: connection, connectionID: connectionID)

                let handlerTask = Task { @MainActor [weak self] in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    guard !Task.isCancelled, !self.taskRegistry.isClosed(id: connectionID) else {
                        return
                    }

                    self.requestCount += 1
                    self.lastRequestAt = Date()
                    let response = await self.handler.handleAsync(parsed)

                    guard !Task.isCancelled, !self.taskRegistry.isClosed(id: connectionID) else {
                        return
                    }

                    if let sseStream = response.sseStream {
                        self.startSSEResponse(
                            response: response,
                            sseStream: sseStream,
                            on: connection,
                            connectionID: connectionID
                        )
                    } else {
                        let raw = response.serializedHTTP()
                        let onDelivered = response.onTransportDelivered
                        connection.send(content: raw, completion: .contentProcessed { [weak self] sendError in
                            if sendError == nil, let onDelivered {
                                Task { @MainActor in
                                    onDelivered()
                                }
                            }
                            self?.taskRegistry.cleanup(id: connectionID, cancelConnection: true)
                        })
                    }
                }
                self.taskRegistry.setHandlerTask(handlerTask, for: connectionID)
                return

            case .malformed(let reason):
                let badReq = TickerHTTPResponse.json(
                    ["error": reason],
                    statusCode: 400,
                    statusText: "Bad Request"
                ).serializedHTTP()
                connection.send(content: badReq, completion: .contentProcessed { [weak self] _ in
                    self?.taskRegistry.cleanup(id: connectionID, cancelConnection: true)
                })
                return

            case .incomplete:
                break
            }

            // Guard against unbounded bodies (> maxBodyBytes + header headroom) or premature close/error
            if bufferBox.data.count > (Self.maxBodyBytes + Self.maxHeaderBytes) || error != nil || isComplete {
                if bufferBox.data.isEmpty && (error != nil || isComplete) {
                    self.taskRegistry.cleanup(id: connectionID, cancelConnection: true)
                    return
                }
                let badReq = TickerHTTPResponse.json(
                    ["error": "Malformed or oversized HTTP request"],
                    statusCode: 400,
                    statusText: "Bad Request"
                ).serializedHTTP()
                connection.send(content: badReq, completion: .contentProcessed { [weak self] _ in
                    self?.taskRegistry.cleanup(id: connectionID, cancelConnection: true)
                })
                return
            }

            self.receiveChunk(
                on: connection,
                bufferBox: bufferBox,
                connectionID: connectionID,
                isLoopback: isLoopback,
                remotePeerIP: remotePeerIP
            )
        }
    }

    private nonisolated func watchForDisconnect(on connection: NWConnection, connectionID: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if self.taskRegistry.isClosed(id: connectionID) {
                return
            }
            if isComplete || error != nil {
                self.taskRegistry.cleanup(id: connectionID, cancelConnection: true)
                return
            }
            self.watchForDisconnect(on: connection, connectionID: connectionID)
        }
    }

    private func startSSEResponse(
        response: TickerHTTPResponse,
        sseStream: @escaping TickerHTTPResponse.SSEStreamStarter,
        on connection: NWConnection,
        connectionID: UUID
    ) {
        let headerData = response.serializedSSEHeaders()
        let registry = self.taskRegistry

        connection.send(content: headerData, completion: .contentProcessed { error in
            if error != nil {
                registry.cleanup(id: connectionID, cancelConnection: true)
                return
            }

            Task { @MainActor in
                guard !registry.isClosed(id: connectionID) else { return }

                let closeStream: @Sendable () -> Void = {
                    registry.cleanup(id: connectionID, cancelConnection: true)
                }

                let onFrameDelivered = response.onSSEFrameDelivered
                let sendFrame: @Sendable (String) -> Void = { frame in
                    guard !registry.isClosed(id: connectionID) else { return }
                    let frameData = Data(frame.utf8)
                    guard !frameData.isEmpty else { return }
                    guard registry.tryBeginSSESend(id: connectionID, maxInFlight: Self.maxInFlightSSESends) else {
                        // Bounded backpressure: disconnect slow SSE reader instead of unbounded queueing
                        registry.cleanup(id: connectionID, cancelConnection: true)
                        return
                    }
                    connection.send(content: frameData, completion: .contentProcessed { sendError in
                        registry.endSSESend(id: connectionID)
                        if sendError != nil {
                            registry.cleanup(id: connectionID, cancelConnection: true)
                        } else if let onFrameDelivered {
                            Task { @MainActor in
                                onFrameDelivered(frame)
                            }
                        }
                    })
                }

                let teardown = sseStream(sendFrame, closeStream)
                guard !registry.isClosed(id: connectionID) else {
                    teardown()
                    return
                }

                let heartbeatTask = Task {
                    while !Task.isCancelled && !registry.isClosed(id: connectionID) {
                        do {
                            try await Task.sleep(for: .seconds(20))
                        } catch {
                            return
                        }
                        if Task.isCancelled || registry.isClosed(id: connectionID) {
                            return
                        }
                        sendFrame(": ping\n\n")
                    }
                }

                registry.setSSE(heartbeatTask: heartbeatTask, teardown: teardown, for: connectionID)
            }
        })
    }

    // MARK: - Pure HTTP/1.1 Parser

    private enum HTTPParseResult {
        case incomplete
        case parsed(TickerHTTPRequest)
        case malformed(String)
    }

    private nonisolated static func parseHTTPRequest(
        from data: Data,
        isLoopback: Bool,
        remotePeerIP: String? = nil
    ) -> HTTPParseResult {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let headerEndRange = data.range(of: delimiter) else {
            if data.count > maxHeaderBytes {
                return .malformed("HTTP headers exceed maximum allowed size")
            }
            return .incomplete
        }

        let headerData = data[data.startIndex..<headerEndRange.lowerBound]
        if headerData.count > maxHeaderBytes {
            return .malformed("HTTP headers exceed maximum allowed size")
        }
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .malformed("HTTP headers are not valid UTF-8")
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .malformed("Missing HTTP request line")
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return .malformed("Malformed HTTP request line")
        }

        let method = String(parts[0])
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if key == "content-length" && headers["content-length"] != nil {
                return .malformed("Duplicate Content-Length header")
            }
            if key == "transfer-encoding" {
                return .malformed("Transfer-Encoding is not supported")
            }
            headers[key] = value
        }

        let expectedLength: Int
        if let rawContentLength = headers["content-length"] {
            let trimmed = rawContentLength.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.allSatisfy(\.isASCII),
                  trimmed.allSatisfy(\.isNumber),
                  let parsedLength = Int(trimmed),
                  parsedLength >= 0,
                  parsedLength <= maxBodyBytes else {
                return .malformed("Invalid or oversized Content-Length header")
            }
            expectedLength = parsedLength
        } else {
            expectedLength = 0
        }

        let bodyStart = headerEndRange.upperBound
        let availableBody = data[bodyStart...]
        guard availableBody.count >= expectedLength else {
            return .incomplete
        }

        let bodySlice = availableBody.prefix(expectedLength)
        return .parsed(TickerHTTPRequest(
            method: method,
            path: path,
            headers: headers,
            body: Data(bodySlice),
            isLoopback: isLoopback,
            remotePeerIP: remotePeerIP
        ))
    }

    public nonisolated static func tryParseHTTPRequest(
        from data: Data,
        isLoopback: Bool = true,
        remotePeerIP: String? = nil
    ) -> TickerHTTPRequest? {
        switch parseHTTPRequest(from: data, isLoopback: isLoopback, remotePeerIP: remotePeerIP) {
        case .parsed(let request):
            return request
        case .incomplete, .malformed:
            return nil
        }
    }
}

// MARK: - Thread-Safe Connection & Cancellation Registry

private final class ConnectionTaskRegistry: @unchecked Sendable {
    private struct Entry {
        let connection: NWConnection
        var handlerTask: Task<Void, Never>?
        var heartbeatTask: Task<Void, Never>?
        var sseTeardown: (@MainActor @Sendable () -> Void)?
        var inFlightSSESends: Int = 0
    }

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]

    func register(id: UUID, connection: NWConnection) {
        lock.lock()
        entries[id] = Entry(connection: connection)
        lock.unlock()
    }

    func isClosed(id: UUID) -> Bool {
        lock.lock()
        let closed = entries[id] == nil
        lock.unlock()
        return closed
    }

    func tryBeginSSESend(id: UUID, maxInFlight: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id], entry.inFlightSSESends < maxInFlight else {
            return false
        }
        entry.inFlightSSESends += 1
        entries[id] = entry
        return true
    }

    func endSSESend(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id] else { return }
        entry.inFlightSSESends = max(0, entry.inFlightSSESends - 1)
        entries[id] = entry
    }

    func setHandlerTask(_ task: Task<Void, Never>, for id: UUID) {
        lock.lock()
        let shouldCancel: Bool
        if var entry = entries[id] {
            entry.handlerTask = task
            entries[id] = entry
            shouldCancel = false
        } else {
            shouldCancel = true
        }
        lock.unlock()

        if shouldCancel {
            task.cancel()
        }
    }

    func setSSE(
        heartbeatTask: Task<Void, Never>,
        teardown: @escaping @MainActor @Sendable () -> Void,
        for id: UUID
    ) {
        lock.lock()
        let shouldTeardown: Bool
        if var entry = entries[id] {
            entry.heartbeatTask = heartbeatTask
            entry.sseTeardown = teardown
            entries[id] = entry
            shouldTeardown = false
        } else {
            shouldTeardown = true
        }
        lock.unlock()

        if shouldTeardown {
            heartbeatTask.cancel()
            Task { @MainActor in
                teardown()
            }
        }
    }

    func cleanup(id: UUID, cancelConnection: Bool) {
        lock.lock()
        let removed = entries.removeValue(forKey: id)
        lock.unlock()

        guard let removed else { return }
        removed.handlerTask?.cancel()
        removed.heartbeatTask?.cancel()
        if let teardown = removed.sseTeardown {
            Task { @MainActor in
                teardown()
            }
        }
        if cancelConnection {
            removed.connection.cancel()
        }
    }

    func cancelAll() {
        lock.lock()
        let all = Array(entries.values)
        entries.removeAll()
        lock.unlock()

        for entry in all {
            entry.handlerTask?.cancel()
            entry.heartbeatTask?.cancel()
            if let teardown = entry.sseTeardown {
                Task { @MainActor in
                    teardown()
                }
            }
            entry.connection.cancel()
        }
    }
}

private final class ConnectionBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    var data: Data {
        lock.lock()
        let copy = storage
        lock.unlock()
        return copy
    }

    func append(_ chunk: Data) {
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }
}
