import Foundation
import MiniBoxCore

@MainActor
final class TickerReadDiffEngine {
    static let shared = TickerReadDiffEngine()
    static let key = "minibox.ticker.readCheckpoints"

    nonisolated static func logicalKey(for item: TickerItem) -> String {
        guard let key = item.dedupeKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty
        else { return "id:\(item.id.uuidString)" }
        if let stream = item.streamID {
            // RemoteStreamClient already namespaces incoming dedupe keys.
            let prefix = "stream:\(stream.uuidString):"
            return key.hasPrefix(prefix) ? key : prefix + key
        }
        return "dedupe:\(key)"
    }

    enum Field: Hashable {
        case status, priority, text, details, fullContent, metrics
    }

    // Value equality is the fingerprint. No timestamps, transport UUIDs or truncated excerpts.
    struct Payload: Codable, Equatable {
        let incident: TickerIncidentStatus?
        let interaction: String?
        let priority: TickerPriority
        let text: String
        let details: String?
        let fullContent: String?
        let metrics: [TickerMetricCard]

        init(_ item: TickerItem) {
            incident = item.incidentStatus
            // Opening a pending decision is local read metadata, not a new incident.
            interaction = item.interaction.map { $0.effectiveStatus.isOpen ? "Pendente" : $0.effectiveStatus.displayName }
            priority = item.priority
            text = item.text
            details = item.details
            fullContent = item.fullContent
            metrics = item.visual?.metrics ?? []
        }

        var status: String {
            [incident?.label, interaction].compactMap { $0 }.joined(separator: " · ")
        }

        var severity: Int {
            let incidentRank = switch incident {
            case .detected: 3
            case .investigating: 2
            case .mitigating: 1
            default: 0
            }
            return (2 - priority.sortRank) * 4 + incidentRank
        }

        func changes(from old: Payload) -> Set<Field> {
            var fields: Set<Field> = []
            if incident != old.incident || interaction != old.interaction { fields.insert(.status) }
            if priority != old.priority { fields.insert(.priority) }
            if text != old.text { fields.insert(.text) }
            if details != old.details { fields.insert(.details) }
            if fullContent != old.fullContent { fields.insert(.fullContent) }
            if metrics != old.metrics { fields.insert(.metrics) }
            return fields
        }
    }

    struct Snapshot: Codable {
        let payloadFingerprint: Payload
        let sealedAt: Date
        var severity: Int { payloadFingerprint.severity }
    }

    struct Seal: Codable {
        enum Difference: Equatable { case initial, unchanged, changed(Set<Field>) }
        static let window: TimeInterval = 8 * 3600
        let previousSnapshot: Snapshot?
        let currentSnapshot: Snapshot
        private let peaks: [Snapshot]

        init(_ item: TickerItem, after prior: Seal?, now: Date = .now) {
            previousSnapshot = prior?.currentSnapshot
            let current = Snapshot(payloadFingerprint: Payload(item), sealedAt: now)
            currentSnapshot = current
            // Keep only peaks that can win as older peaks expire, at most one per severity.
            var candidates = prior?.peaks.filter { now.timeIntervalSince($0.sealedAt) <= Self.window } ?? []
            if let previousSnapshot, prior?.previousSnapshot != nil,
               now.timeIntervalSince(previousSnapshot.sealedAt) <= Self.window {
                candidates.removeAll { $0.severity <= previousSnapshot.severity }
                candidates.append(previousSnapshot)
            }
            peaks = candidates.filter { $0.severity > current.severity }
        }

        func worstIntermediateSnapshot(at now: Date = .now) -> Snapshot? {
            peaks.first { now.timeIntervalSince($0.sealedAt) <= Self.window }
        }

        var difference: Difference {
            guard let old = previousSnapshot?.payloadFingerprint else { return .initial }
            let current = currentSnapshot.payloadFingerprint
            return old == current ? .unchanged : .changed(current.changes(from: old))
        }
    }

    struct Change: Equatable {
        let label: String
        let before: String
        let after: String
    }

    private struct Checkpoint: Codable {
        let id: UUID
        let logicalKey: String?
        let contentHash: String
        let title: String
        let status: String
        let priority: String
        let details: String
        let fullContentLines: [String]
        let fullContentHash: String?
        let threadCount: Int
        let lastMessage: UUID?
        let incidentStatus: String
        let updatedAt: Date
        let readAt: Date

        init(_ item: TickerItem) {
            id = item.id
            logicalKey = TickerReadDiffEngine.logicalKey(for: item)
            contentHash = TickerAILayerEngine.contentHash(for: item)
            title = String(item.text.prefix(180))
            status = item.interaction?.effectiveStatus.displayName ?? "—"
            priority = item.priority.displayName
            details = String((item.details ?? "").prefix(400))
            fullContentHash = MiniBoxContextVault.sha256Hex(item.fullContent ?? "")
            fullContentLines = (item.fullContent ?? "").prefix(1200).components(separatedBy: "\n")
            threadCount = item.interaction?.threadMessages.count ?? 0
            lastMessage = item.interaction?.threadMessages.last?.id
            incidentStatus = item.incidentStatus?.label ?? "—"
            updatedAt = item.updatedAt
            readAt = .now
        }
    }

    private let defaults: UserDefaults
    private var recent: [Checkpoint]
    var count: Int { recent.count }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recent = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([Checkpoint].self, from: $0)
        } ?? []
    }

    func retainItems(_ ids: Set<UUID>) {
        let count = recent.count
        recent.removeAll { !ids.contains($0.id) }
        if count != recent.count { defaults.set(try? JSONEncoder().encode(recent), forKey: Self.key) }
    }

    func open(_ item: TickerItem) -> [Change] {
        let now = Checkpoint(item)
        let matches: (Checkpoint) -> Bool = { $0.logicalKey.map { $0 == now.logicalKey } ?? ($0.id == item.id) }
        let previous = recent.first(where: matches)
        recent.removeAll(where: matches)
        recent.insert(now, at: 0)
        if recent.count > 300 { recent.removeLast(recent.count - 300) }
        defaults.set(try? JSONEncoder().encode(recent), forKey: Self.key)
        guard let old = previous else { return [] }

        var changes: [Change] = []
        func compare(_ label: String, _ before: String, _ after: String) {
            if before != after {
                changes.append(.init(label: label, before: before.isEmpty ? "—" : before, after: after.isEmpty ? "—" : after))
            }
        }
        compare("Título", old.title, now.title)
        compare("Estado", old.status, now.status)
        compare("Prioridade", old.priority, now.priority)
        compare("Incidente", old.incidentStatus, now.incidentStatus)
        compare("Detalhes", old.details, now.details)
        compare("Mensagens", "\(old.threadCount)", "\(now.threadCount)")
        if old.lastMessage != now.lastMessage && old.threadCount == now.threadCount {
            compare("Conversa", "Rodada anterior", "Nova mensagem")
        }
        let before = old.fullContentLines, after = now.fullContentLines
        if before != after {
            let prefix = zip(before, after).prefix(while: ==).count
            let suffix = zip(before.dropFirst(prefix).reversed(), after.dropFirst(prefix).reversed()).prefix(while: ==).count
            func excerpt(_ lines: [String]) -> String {
                String(lines.dropFirst(prefix).dropLast(suffix).joined(separator: "\n").prefix(300))
            }
            compare("Conteúdo", excerpt(before), excerpt(after))
        }
        if let oldHash = old.fullContentHash, oldHash != now.fullContentHash,
           !changes.contains(where: { $0.label == "Conteúdo" }) {
            compare("Conteúdo", "Versão anterior", "Conteúdo atualizado")
        }
        if changes.isEmpty {
            if old.contentHash != now.contentHash { compare("Conteúdo", "Versão anterior", "Conteúdo atualizado") }
            else if now.id == old.id && now.updatedAt > old.updatedAt {
                compare("Atualização", "Já lido", "Evento repetido")
            }
        }
        return changes
    }
}
