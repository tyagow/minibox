import SwiftUI
import Foundation
import MiniBoxCore
import Observation

/// Routing hints only. Neither a URL nor a thread name grants permission to run anything.
public struct TickerReplyOrigin: Codable, Equatable, Sendable {
    let app: String
    let environmentID: String?
    let threadID: String?
    let link: URL

    init?(_ raw: Any?) {
        guard let fields = raw as? [String: Any], let name = fields["app"] as? String,
              name.wholeMatch(of: /[a-zA-Z0-9._-]{1,40}/) != nil else { return nil }
        app = name.lowercased()
        if app == "t3code" {
            guard let env = fields["environment_id"] as? String,
                  env.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}/) != nil,
                  let thread = fields["thread_id"] as? String,
                  thread.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9:._-]{0,255}/) != nil,
                  let url = URL(string: "t3code://threads/\(env)/" + thread.replacingOccurrences(of: ":", with: "%3A")) else { return nil }
            environmentID = env
            threadID = thread
            link = url
        } else {
            guard let address = fields["url"] as? String, address.count <= 2048,
                  let url = URL(string: address), url.scheme == "https", url.host != nil,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
            link = url
            threadID = nil
            environmentID = nil
        }
    }
}

extension TickerItem {
    var wakeKey: String? {
        guard streamID == nil, let origin, origin.app == "t3code", origin.threadID != nil,
              let owner = interaction?.ownerPrincipalID ?? authenticatedPrincipalID,
              owner == "local" || owner.hasPrefix("local:") else { return nil }
        return "minibox.ticker.wakeDisabled." + MiniBoxContextVault.sha256Hex(conversationAgent + "|" + origin.link.absoluteString)
    }
}

@MainActor @Observable
final class TickerReplyWake {
    typealias Command = @Sendable ([String], String?) async throws -> Data
    private(set) var sending = Set<UUID>()
    private let command: Command
    private let defaults: UserDefaults
    private let escalation: Duration
    private let automatic: Bool

    init(defaults: UserDefaults = .standard, escalation: Duration = .seconds(60), command: Command? = nil) {
        self.defaults = defaults
        self.escalation = escalation
        self.command = command ?? Self.run
        automatic = command != nil || !TickerInteractionRuntime.isRunningTests
    }

    private var scheduled = Set<UUID>()

    func autoWake(_ item: TickerItem, store: TickerStore, broker: TickerResponseBroker, resuming: Bool = false) {
        guard let key = item.wakeKey, !defaults.bool(forKey: key),
              let state = item.interaction, !state.hasReceipt, let response = state.response else { return }
        let id = response.id
        if resuming && state.nextRecoveryAt == nil && state.wakeAttempts > 0 { return }
        let first = Double(escalation.components.seconds) + Double(escalation.components.attoseconds) / 1e18
        let deadline = state.nextRecoveryAt ?? response.respondedAt.addingTimeInterval(first)
        if state.nextRecoveryAt == nil {
            store.updateInteraction(interactionID: state.interactionID) { $0.nextRecoveryAt = deadline }
        }
        guard automatic, scheduled.insert(id).inserted else { return }
        let immediate = !resuming && !broker.hasLiveListener(for: state)
        Task { [weak self, weak store] in
            defer { self?.scheduled.remove(id) }
            if immediate, let self, let store {
                await self.forward(item, responseID: id, store: store)
            }
            var due: Date? = deadline
            let last = response.respondedAt.addingTimeInterval(300)
            while let date = due {
                do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
                guard let self, let store, !self.defaults.bool(forKey: key),
                      let current = store.item(interactionID: state.interactionID)?.interaction,
                      current.response?.id == id, !current.hasReceipt else { return }
                await self.forward(item, responseID: id, store: store)
                guard let live = store.item(interactionID: state.interactionID)?.interaction,
                      live.response?.id == id, !live.hasReceipt else { return }
                due = date < last && last > Date() ? last : nil
                store.updateInteraction(interactionID: state.interactionID) { $0.nextRecoveryAt = due }
            }
        }
    }

    func forward(_ item: TickerItem, responseID: UUID, store: TickerStore) async {
        guard item.wakeKey != nil, let thread = item.origin?.threadID, let environment = item.origin?.environmentID,
              let state = item.interaction,
              sending.insert(responseID).inserted else { return }
        defer { sending.remove(responseID) }
        func stillPending() -> Bool {
            guard let current = store.item(interactionID: state.interactionID), current.id == item.id,
                  current.wakeKey == item.wakeKey, let live = current.interaction else { return false }
            return live.response?.id == responseID && !live.hasReceipt
        }
        guard stillPending() else { return }
        let owner = state.ownerPrincipalID
        let session = owner.hasPrefix("local:") ? " with session_id=\(owner.dropFirst(6))" : " without session_id"
        let notice = "Veto Radar has a reply. Read ticker_inbox\(session). Find response_id=\(responseID.uuidString) for item_id=\(item.id.uuidString). Check that exact reply before acting. Confirm receipt with ticker_update. This notice approves nothing."
        store.updateInteraction(interactionID: state.interactionID) {
            $0.wakeAttempts += 1
            $0.wakeRequestedAt = Date()
            $0.wakeResult = nil
        }
        let wakeResult = await send(notice, thread: thread, environment: environment, pending: stillPending)
        guard stillPending() else { return }
        store.updateInteraction(interactionID: state.interactionID) { $0.wakeResult = wakeResult }
        let result: String
        switch wakeResult {
        case "started": result = "T3 avisado. Aguardando confirmação de leitura."
        case "queued": result = "Aviso na fila do T3. Aguardando confirmação de leitura."
        default: result = "Não consegui chamar o T3. Abra a conversa e cole a resposta."
        }
        store.history.append(card: item.id.uuidString, agent: item.conversationAgent,
                             turn: .init(role: .agent, text: result, modelLabel: "Radar"), kind: .wake)
    }

    func question(_ origin: TickerReplyOrigin, recipient: String, id: String, revision: UUID, store: TickerStore) {
        guard automatic, let thread = origin.threadID, let environment = origin.environmentID else { return }
        let notice = "Veto Radar has a question. Read ticker_inbox with session_id=\(recipient). Check interaction_id=\(id) and question_revision=\(revision.uuidString). This notice approves nothing."
        Task { [weak self, weak store] in
            _ = await self?.send(notice, thread: thread, environment: environment) {
                guard let state = store?.item(interactionID: id)?.interaction else { return false }
                return state.questionRevision == revision && state.effectiveStatus.isOpen
            }
        }
    }

    private func send(_ notice: String, thread: String, environment: String, pending: () -> Bool) async -> String {
        do {
            let info = try await command(["thread", "show", thread, "--messages", "0", "--json"], nil)
            let payload = try JSONSerialization.jsonObject(with: info) as? [String: Any]
            guard let meta = payload?["thread"] as? [String: Any], meta["threadId"] as? String == thread,
                  let count = meta["pendingRequestCount"] as? Int, meta["archived"] as? Bool != true,
                  let link = (meta["link"] as? String)?.removingPercentEncoding else { throw CocoaError(.userCancelled) }
            let target = "t3-thread://v2/\(environment)/\(thread)"
            guard link.hasSuffix("](\(target))") || link == "<\(target)>" ||
                    (link.hasPrefix("https://") && link.hasSuffix("/threads/\(environment)/\(thread)")) else {
                throw CocoaError(.userCancelled)
            }
            guard count == 0 else { return "refused_pending_request" }
            guard pending() else { return "failed" }
            let data = try await command(["thread", "send", thread, "-", "--json"], notice)
            let sent = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard sent?["threadId"] as? String == thread, let message = sent?["messageId"] as? String, !message.isEmpty,
                  let delivery = sent?["delivery"] as? String, ["started", "queued"].contains(delivery) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return delivery
        } catch { return "failed" }
    }

    private nonisolated static func run(_ arguments: [String], _ input: String?) async throws -> Data {
        guard !TickerInteractionRuntime.isRunningTests, let path = MiniBoxCLI.resolve("t3") else {
            throw CocoaError(.executableNotLoadable)
        }
        return try await Task.detached(priority: .utility) {
            let process = Process(), output = Pipe(), stdin = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = output
            process.standardInput = stdin
            process.standardError = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            let directories = [path, MiniBoxCLI.resolve("node")].compactMap { $0 }.map {
                URL(fileURLWithPath: $0).deletingLastPathComponent().path
            }
            environment["PATH"] = (directories + ["/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]).joined(separator: ":")
            process.environment = environment
            guard fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try process.run()
            let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: stop)
            defer { stop.cancel() }
            if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
            try stdin.fileHandleForWriting.close()
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
            return data
        }.value
    }
}

struct TickerWakePreference: View {
    @AppStorage private var disabled: Bool
    @Environment(\.miniboxScale) private var metrics
    let origin: TickerReplyOrigin

    init(key: String, origin: TickerReplyOrigin) {
        _disabled = AppStorage(wrappedValue: false, key)
        self.origin = origin
    }

    var body: some View {
        Toggle("Chamar esta conversa do T3 ao responder", isOn: Binding(get: { !disabled }, set: { disabled = !$0 }))
            .toggleStyle(.miniBoxLabeledSwitch).font(metrics.font(.caption))
            .help("Avisa pelo T3 deste Mac quando a IA não estiver ouvindo. Envia só o identificador da resposta. " + origin.link.absoluteString)
    }
}
