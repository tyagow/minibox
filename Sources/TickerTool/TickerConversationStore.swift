import Foundation
import MiniBoxCore
import Observation
import SQLite3

extension TickerItem {
    /// A shared bearer can represent several senders. A display name never crosses a principal boundary.
    var conversationAgent: String {
        let owner = authenticatedPrincipalID ?? interaction?.ownerPrincipalID ?? streamID?.uuidString ?? "feed"
        return owner + "/" + sourceKey
    }
}

struct TickerConversationEvent: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case post, agent, human, question, answer, delivered, received, completed, failed, wake, removed
        var isPrivate: Bool { self == .question || self == .answer }
        var isReceipt: Bool { ![.post, .agent, .human, .question, .answer].contains(self) }
    }
    let id: String
    let card: String
    let agent: String
    let kind: Kind
    let author: String
    let text: String
    let date: Date
    let choice: String
    var line: String {
        let label = choice.isEmpty || choice == text || choice == TickerCardAction.needMoreContext.label ? "" : choice + " · "
        return "\(date.formatted(date: .abbreviated, time: .shortened)) · \(author) · \(label)\(text)"
    }
}

/// Single owner of the C handle, only used by the board on MainActor.
private final class ConversationDB {
    let handle: OpaquePointer
    init(_ url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw CocoaError(.fileWriteUnknown)
        }
        handle = db
        sqlite3_busy_timeout(db, 500)
    }
    deinit { sqlite3_close(handle) }

    @discardableResult
    func sql(_ sql: String, _ args: [String] = []) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { sqlite3_finalize(statement) }
        for (i, arg) in args.enumerated() {
            guard sqlite3_bind_text(statement, Int32(i + 1), arg, Int32(arg.utf8.count),
                                    unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        var result: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return result
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(statement)).map { i in
                    String(decoding: UnsafeBufferPointer(start: sqlite3_column_text(statement, i),
                        count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
                })
            default: throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    func transaction(_ write: () throws -> Void) throws {
        try sql("BEGIN IMMEDIATE")
        do {
            try write()
            try sql("COMMIT")
        } catch {
            try? _ = sql("ROLLBACK")
            throw error
        }
    }
}

@MainActor @Observable
final class TickerConversationStore {
    typealias Event = TickerConversationEvent
    static let daysKey = "minibox.ticker.historyDays"
    static let sizeKey = "minibox.ticker.historyMB"
    private(set) var revision = 0
    private(set) var problem: String?
    @ObservationIgnored private var db: ConversationDB?
    @ObservationIgnored private var indexed: [UUID: TickerItem] = [:]
    @ObservationIgnored private var cached: [String: [Event]] = [:]
    private let url: URL
    private let boardURL: URL
    private var inboxURL: URL?

    init(boardURL: URL) {
        self.boardURL = boardURL
        url = boardURL.appendingPathExtension("history.sqlite")
    }

    private static let schema = """
        PRAGMA auto_vacuum=FULL;
        CREATE TABLE events(seq INTEGER PRIMARY KEY, uid TEXT UNIQUE, card TEXT, agent TEXT,
          kind TEXT, author TEXT, body TEXT, stamp REAL, choice TEXT);
        CREATE INDEX by_card ON events(card,stamp,seq);
        CREATE INDEX by_arrival ON events(card,seq);
        CREATE INDEX by_agent ON events(agent,stamp,seq);
        CREATE INDEX by_time ON events(stamp);
        CREATE INDEX by_sender ON events(agent,seq,author) WHERE kind='post';
        CREATE VIRTUAL TABLE words USING fts5(author,body,choice,content='events',content_rowid='seq',
            tokenize='unicode61 remove_diacritics 2');
        CREATE TRIGGER inserted AFTER INSERT ON events BEGIN
          INSERT INTO words(rowid,author,body,choice) VALUES(new.seq,new.author,new.body,new.choice);
        END;
        CREATE TRIGGER deleted AFTER DELETE ON events BEGIN
          INSERT INTO words(words,rowid,author,body,choice) VALUES('delete',old.seq,old.author,old.body,old.choice);
        END;
        """

    /// The import is invisible until all legacy rows, FTS entries and backups are complete.
    func open(items: [TickerItem], inboxURL: URL) {
        let fm = FileManager.default
        self.inboxURL = inboxURL
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            indexed.removeAll()
            let fresh = !fm.fileExists(atPath: url.path)
            let path = fresh ? url.appendingPathExtension(UUID().uuidString) : url
            defer { if fresh { try? fm.removeItem(at: path) } }
            if fresh {
                for file in [boardURL, inboxURL] where fm.fileExists(atPath: file.path) {
                    let backup = file.appendingPathExtension("before-history")
                    if !fm.fileExists(atPath: backup.path) {
                        try Data(contentsOf: file).write(to: backup, options: .atomic)
                        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
                    }
                }
            }
            let inbox = fm.fileExists(atPath: inboxURL.path)
                ? try JSONDecoder().decode([TickerInboxResponseEntry].self, from: Data(contentsOf: inboxURL)) : []
            do {
                let connection = try ConversationDB(path)
                if fresh {
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
                    guard sqlite3_exec(connection.handle, Self.schema, nil, nil, nil) == SQLITE_OK else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
                try connection.transaction {
                    for item in items { try index(item, in: connection) }
                    for entry in inbox {
                        try index(entry, in: connection, importMissing: fresh)
                    }
                }
            }
            if fresh { try fm.moveItem(at: path, to: url) }
            db = try ConversationDB(url)
            indexed = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            problem = nil
            changed()
            prune()
        } catch { failed() }
    }

    private func changed() {
        cached.removeAll(keepingCapacity: true)
        revision += 1
    }

    private func failed() { problem = "Não foi possível salvar o histórico. Confira o espaço em disco." }

    private func put(_ db: ConversationDB, _ key: String, _ card: String, _ agent: String,
                     _ kind: Event.Kind, _ author: String, _ body: String, _ date: Date, _ choice: String = "") throws {
        try db.sql("INSERT OR IGNORE INTO events(uid,card,agent,kind,author,body,stamp,choice) VALUES(?,?,?,?,?,?,?,?)",
                   [key, card, agent, kind.rawValue, author, body, String(date.timeIntervalSince1970), choice])
    }

    private func index(_ item: TickerItem, in db: ConversationDB) throws {
        let card = item.id.uuidString, agent = item.conversationAgent
        let prior = indexed[item.id]
        if prior?.text != item.text || prior?.details != item.details || prior?.fullContent != item.fullContent {
            let body = [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n")
            let previous = try db.sql("SELECT body=? FROM events WHERE card=? AND kind='post' ORDER BY seq DESC LIMIT 1", [body, card]).first?.first
            if previous != "1" {
                try put(db, "post:" + UUID().uuidString, card, agent, .post, item.source, body,
                        previous == nil ? item.createdAt : item.updatedAt)
            }
        }
        guard let state = item.interaction else { return }
        let last = prior?.interaction?.threadMessages.last?.id
        for turn in state.threadMessages.reversed().prefix(while: { $0.id != last }).reversed() {
            try put(db, turn.id.uuidString, card, agent, turn.role == .human ? .human : .agent,
                    turn.role == .human ? "Você → " + item.source : item.source, turn.text, turn.timestamp, turn.actionLabel ?? "")
        }
        if let response = state.response {
            var entry = TickerInboxResponseEntry(itemID: item.id, interaction: state, response: response)
            if let receipt = state.agentReceipt, receipt.declaredByAgent {
                entry.acknowledge(phase: receipt.phase.rawValue, detail: receipt.detail, at: receipt.updatedAt)
            }
            try index(entry, in: db, importMissing: true)
        }
    }

    private func index(_ entry: TickerInboxResponseEntry, in db: ConversationDB, importMissing: Bool) throws {
        let card = entry.itemID.uuidString, key = entry.responseID.uuidString
        let owner = try db.sql("SELECT agent FROM events WHERE card=? LIMIT 1", [card]).first?.first
        guard owner != nil || importMissing else { return }
        let agent = owner ?? entry.ownerPrincipalID + "/inbox"
        if importMissing, try db.sql("""
            SELECT 1 FROM events WHERE card=? AND kind='human' AND (uid=? OR abs(stamp-?)<1) LIMIT 1
            """, [card, key, String(entry.respondedAt.timeIntervalSince1970)]).isEmpty {
            try put(db, key, card, agent, .human, "Você", entry.note ?? entry.actionLabel, entry.respondedAt, entry.actionLabel)
        }
        if let date = entry.deliveredAt {
            try put(db, key + ":delivered", card, agent, .delivered, "Radar", "Entregue ao agente", date)
        }
        if let date = entry.acknowledgedAt {
            if entry.terminalPhase == nil || entry.terminalPhase == "continued" || (entry.terminalAt != nil && entry.terminalAt != date) {
                try put(db, key + ":received", card, agent, .received, "Radar", "Leitura confirmada pelo agente", date)
            }
            if let phase = entry.terminalPhase, phase == "completed" || phase == "failed" {
                let label = phase == "completed" ? "Concluído" : "Falhou"
                try put(db, key + ":" + phase, card, agent, phase == "completed" ? .completed : .failed,
                        "Radar", [label, entry.terminalDetail].compactMap { $0 }.joined(separator: " · "), entry.terminalAt ?? date)
            }
        }
    }

    /// Only changed items need parsing. Board and inbox JSON remain independently recoverable.
    func sync(_ items: [TickerItem]) {
        guard let db else { return }
        let delta = items.filter { indexed[$0.id] != $0 }
        let left = items.count != indexed.count
        guard !delta.isEmpty || left else { return }
        do {
            try db.transaction { for item in delta { try index(item, in: db) } }
            indexed = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            changed()
            if revision.isMultiple(of: 64) { prune() }
        } catch { failed() }
    }

    func record(_ entries: [TickerInboxResponseEntry]) {
        guard let db, !entries.isEmpty else { return }
        do {
            try db.transaction { for entry in entries { try index(entry, in: db, importMissing: false) } }
            changed()
        } catch { failed() }
    }

    /// Who took cards off the board, and why, kept with each card's history. The in-memory activity
    /// list is gone after a relaunch; this row stays, so a card that left the board can be explained.
    func recordRemoval(_ items: [TickerItem], reason: String, principal: String, at date: Date = Date()) {
        guard let db, !items.isEmpty else { return }
        let text = Self.removalText(reason: reason, principal: principal)
        do {
            try db.transaction {
                for item in items {
                    try put(db, "removed:" + UUID().uuidString, item.id.uuidString, item.conversationAgent, .removed,
                            "Radar", text, date, reason + " · " + principal)
                }
            }
            changed()
        } catch { failed() }
    }

    static func removalText(reason: String, principal: String) -> String {
        let who = principal == "human" ? "você" : principal == "system" ? "o Veto" : principal
        switch reason {
        case "archive": return "Arquivado por \(who)"
        case "archive_all": return "Arquivado por \(who) em \"Arquivar tudo que não espera resposta\""
        case "archive_group": return "Arquivado por \(who) junto com o grupo"
        case "capacity_archive": return "Arquivado pelo Veto: o quadro passou de \(TickerStore.maxStoredItems) cards"
        case "expired": return "Removido pelo Veto: o prazo do card acabou"
        case "clear_read": return "Removido por \(who) em \"Limpar lidas\""
        case "dismiss": return "Removido por \(who)"
        default: return "Removido por \(who) (\(reason))"
        }
    }

    @discardableResult
    func append(card: String, agent: String, turn: TickerCoPilotTurn, kind: Event.Kind? = nil) -> Bool {
        guard let db else { failed(); return false }
        do {
            try put(db, turn.id.uuidString, card, agent, kind ?? (turn.role == .human ? .question : .answer),
                    turn.modelLabel ?? (turn.role == .human ? "Você · privado" : "Sua IA"), turn.text, turn.timestamp)
            changed()
            if revision.isMultiple(of: 64) { prune() }
            return true
        } catch { failed(); return false }
    }

    func discardPrivateQuestion(_ id: UUID) {
        do {
            try db?.sql("DELETE FROM events WHERE uid=? AND kind='question'", [id.uuidString])
            changed()
        } catch { failed() }
    }

    private func rows(_ query: String, _ args: [String], excerpt: String = "events.body") -> [Event] {
        _ = revision
        do {
            let columns = "SELECT uid,card,agent,kind,events.author,\(excerpt),stamp,events.choice FROM events "
            return try (db?.sql(columns + query, args) ?? []).compactMap { r in
                guard let kind = Event.Kind(rawValue: r[3]), let stamp = Double(r[6]) else { return nil }
                return Event(id: r[0], card: r[1], agent: r[2], kind: kind, author: r[4],
                             text: r[5], date: Date(timeIntervalSince1970: stamp), choice: r[7])
            }
        } catch { return [] }
    }

    func latestEventID(_ card: String) -> String {
        let row = try? db?.sql("SELECT uid FROM events WHERE card=? ORDER BY seq DESC LIMIT 1", [card])
        return row?.first?.first ?? ""
    }

    func timeline(_ card: String) -> [Event] {
        _ = revision
        if let value = cached[card] { return value }
        let value = rows("WHERE card=? ORDER BY stamp,seq", [card])
        if cached.count >= 12 { cached.removeAll() }
        cached[card] = value
        return value
    }

    func search(_ query: String, agent: String? = nil, limit: Int = 40) -> [Event] {
        let terms = query.split { !$0.isLetter && !$0.isNumber }.prefix(12).map { "\"\($0)\"*" }
        let count = min(100, max(1, limit))
        let scope = agent == nil ? "" : "agent=? AND "
        let params = agent.map { [$0] } ?? []
        if terms.isEmpty {
            return rows("WHERE \(scope)1 ORDER BY stamp DESC,seq DESC LIMIT \(count)", params,
                        excerpt: "substr(events.body,1,900)")
        }
        return rows("JOIN words ON words.rowid=events.seq WHERE \(scope)words MATCH ? ORDER BY rank,stamp DESC LIMIT \(count)",
                    params + [terms.joined(separator: " OR ")], excerpt: "snippet(words,1,'','',' … ',48)")
    }

    struct Agent: Identifiable {
        let id: String
        let name: String
    }

    var agents: [Agent] {
        _ = revision
        guard let values = try? db?.sql("SELECT agent,author,max(seq) FROM events WHERE kind='post' GROUP BY agent ORDER BY max(seq) DESC") else { return [] }
        return values.map { Agent(id: $0[0], name: String($0[1].split(separator: "·").first ?? "").trimmingCharacters(in: .whitespaces)) }
    }

    func title(_ card: String) -> String? {
        let title = try? db?.sql("SELECT substr(body,1,180) FROM events WHERE card=? AND kind='post' ORDER BY seq DESC LIMIT 1", [card])
        return title?.first?.first?.components(separatedBy: "\n").first
    }

    func context(for agent: String, question: String) -> String {
        let terms = question.split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 || $0.contains(where: \.isNumber) }
        let matches = search(terms.map { String($0) }.joined(separator: " "), agent: agent, limit: 10)
        let decisions = rows("WHERE agent=? AND kind='human' ORDER BY stamp DESC,seq DESC LIMIT 8", [agent],
                             excerpt: "substr(events.body,1,700)")
        let recent = search("", agent: agent, limit: 14)
        var seen = Set<String>()
        let lines = (matches + decisions + recent).filter { seen.insert($0.id).inserted }
            .map { "[\($0.card.prefix(8))] " + String($0.line.prefix(700)) }
        return MiniBoxContextVault.truncateUTF8(lines.joined(separator: "\n"), maxBytes: 14_000).value
    }

    /// Soft payload budget. Never evict a card still on the board or a reply awaiting its owner.
    func prune(defaults: UserDefaults = .standard, now: Date = Date()) {
        guard let db else { return }
        let days = defaults.integer(forKey: Self.daysKey), mb = defaults.integer(forKey: Self.sizeKey)
        let cutoff = now.addingTimeInterval(-Double(days > 0 ? days : 365) * 86400)
        let limit = (mb > 0 ? mb : 256) * 1_048_576
        do {
            let groups = try db.sql("""
                SELECT card,max(stamp),sum(length(cast(body AS blob))) FROM events
                GROUP BY card ORDER BY max(stamp) DESC
                """)
            // An acknowledgment for a later turn must never release a different, unread reply.
            var waiting = Set<String>()
            if let inboxURL, FileManager.default.fileExists(atPath: inboxURL.path) {
                let entries = try JSONDecoder().decode([TickerInboxResponseEntry].self, from: Data(contentsOf: inboxURL))
                for entry in entries where entry.acknowledgedAt == nil { waiting.insert(entry.itemID.uuidString) }
            }
            var used = 0
            var expired = [String]()
            for group in groups {
                used += Int(group[2]) ?? 0
                guard used > limit || (Double(group[1]) ?? 0) < cutoff.timeIntervalSince1970 else { continue }
                if let id = UUID(uuidString: group[0]), indexed[id] != nil { continue }
                guard !waiting.contains(group[0]) else { continue }
                expired.append(group[0])
            }
            guard !expired.isEmpty else { return }
            try db.transaction { for card in expired { try db.sql("DELETE FROM events WHERE card=?", [card]) } }
            changed()
        } catch { failed() }
    }
}
