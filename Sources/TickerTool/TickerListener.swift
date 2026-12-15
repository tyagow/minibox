import Foundation
import Network
import Observation
import OSLog

struct TickerListenerBackoff {
    private var milliseconds = 500

    mutating func nextDelay() -> Duration {
        defer { milliseconds = min(milliseconds * 2, 8_000) }
        return .milliseconds(milliseconds)
    }

    mutating func reset() { self = Self() }
}

/// A failed NWListener is terminal. Keep the requested binding through retries,
/// and discard late callbacks from any previous binding, including after stop().
@MainActor @Observable
final class TickerListener {
    private static let log = Logger(subsystem: "com.tiago.minibox", category: "listener")
    private(set) var status: TickerServerStatus = .stopped
    private var listener: NWListener?
    private var backoff = TickerListenerBackoff()
    private var retry: Task<Void, Never>?

    struct Binding {
        let port: NWEndpoint.Port
        let external: Bool
        let queue: DispatchQueue
        let name: String
        let ready: @MainActor () -> Void
        let disconnected: @MainActor () -> Void
        let accept: @MainActor (NWConnection) -> Void
    }

    func start(port: Int?, external: Bool, queue: DispatchQueue, name: String,
               ready: @escaping @MainActor () -> Void = {},
               disconnected: @escaping @MainActor () -> Void,
               accept: @escaping @MainActor (NWConnection) -> Void) {
        guard let port, let raw = UInt16(exactly: port), raw >= 1024, let endpoint = NWEndpoint.Port(rawValue: raw),
              !TickerInteractionRuntime.isRunningTests || raw >= 49152 else {
            status = .failed("Porta inválida")
            return
        }
        status = .starting
        bind(.init(port: endpoint, external: external, queue: queue, name: name,
                   ready: ready, disconnected: disconnected, accept: accept))
    }

    private func bind(_ binding: Binding) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        if !binding.external { parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: binding.port) }
        do {
            let next = binding.external ? try NWListener(using: parameters, on: binding.port) : try NWListener(using: parameters)
            listener = next
            next.stateUpdateHandler = { [weak self, weak next] state in
                Task { @MainActor in
                    guard let self, let next, self.listener === next else { return }
                    switch state {
                    case .ready:
                        self.backoff.reset()
                        self.status = .running(port: Int(binding.port.rawValue), external: binding.external)
                        binding.ready()
                    case .failed(let error), .waiting(let error):
                        self.failed(error, binding)
                    default: break
                    }
                }
            }
            next.newConnectionHandler = { [weak self, weak next] connection in
                Task { @MainActor in
                    guard let self, let next, self.listener === next else { connection.cancel(); return }
                    binding.accept(connection)
                }
            }
            next.start(queue: binding.queue)
        } catch { failed(error, binding) }
    }

    private func failed(_ error: Error, _ binding: Binding) {
        listener?.cancel()
        listener = nil
        binding.disconnected()
        let delay = backoff.nextDelay()
        Self.log.error("Port \(binding.port.rawValue): \(String(describing: error), privacy: .public). Retry in \(String(describing: delay), privacy: .public)")
        status = .failed("Servidor \(binding.name) fora do ar: tentando de novo")
        retry = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.bind(binding)
        }
    }

    func stop() {
        retry?.cancel()
        retry = nil
        listener?.cancel()
        listener = nil
        backoff.reset()
        status = .stopped
    }
}
