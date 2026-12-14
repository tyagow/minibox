import Foundation
import MiniBoxCore
import Observation

// MARK: - Documents

/// One conversation as the search reads it: its title and each line of its questions and answers.
struct ChatSearchDocument: Sendable, Equatable {
    enum Part: String, Sendable, Equatable { case title, question, answer }

    struct Line: Sendable, Equatable {
        let turn: UUID?
        let part: Part
        let text: String
        let folded: String
    }

    let id: UUID
    let title: String
    let updatedAt: Date
    let isPinned: Bool
    /// The title first, then every line of every turn in reading order.
    let lines: [Line]

    init(id: UUID, title: String, updatedAt: Date, isPinned: Bool, turns: [(id: UUID, question: String, answer: String)]) {
        self.id = id
        self.title = PrismCardSession.displayTitle(title)
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        var lines = [Line(turn: nil, part: .title, text: self.title, folded: ChatSearchEngine.fold(self.title))]
        for turn in turns {
            for (part, text) in [(Part.question, turn.question), (.answer, turn.answer)] {
                for raw in text.split(whereSeparator: \.isNewline) {
                    let clean = ChatSearchEngine.plain(String(raw))
                    if !clean.isEmpty { lines.append(Line(turn: turn.id, part: part, text: clean, folded: ChatSearchEngine.fold(clean))) }
                }
            }
        }
        self.lines = lines
    }

    init(record: PrismSessionRecord) {
        self.init(id: record.id, title: record.title, updatedAt: record.updatedAt, isPinned: record.isPinned,
                  turns: record.turns.map { ($0.id, $0.displayPrompt ?? $0.prompt ?? "", $0.markdown) })
    }
}

/// One line that matches, cut around the words, with where the words are.
struct ChatSearchHit: Identifiable, Sendable, Equatable {
    let conversation: UUID
    let turn: UUID?
    let part: ChatSearchDocument.Part
    let excerpt: String
    /// Character offsets of the matched words inside `excerpt`.
    let marks: [Range<Int>]
    let order: Int
    var id: String { "\(conversation.uuidString)#\(order)" }
}

/// One conversation in the results: its title and its best lines in reading order.
struct ChatSearchGroup: Identifiable, Sendable, Equatable {
    let id: UUID
    let title: String
    let titleMarks: [Range<Int>]
    let updatedAt: Date
    let isPinned: Bool
    let hits: [ChatSearchHit]
    /// Every matching line, also the ones not shown.
    let hitCount: Int
    let score: Int
}

/// What one search found: the conversations shown, and the totals for the words under the field.
struct ChatSearchResult: Sendable, Equatable {
    let groups: [ChatSearchGroup]
    let total: Int
    let lines: Int
}

// MARK: - Engine

/// Pure search over conversations: every word must appear in the conversation; the title weighs most.
enum ChatSearchEngine {
    static let hitsPerConversation = 3
    static let excerptLength = 110

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
    }

    /// The words to find, folded, without repeats. Empty for a blank query.
    nonisolated static func terms(_ query: String) -> [String] {
        var seen = Set<String>()
        return fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { seen.insert($0).inserted }
    }

    /// A line of Markdown as plain words: no heading marks, bullets, quotes, bold or code marks, and no table bars.
    nonisolated static func plain(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("```") || text.allSatisfy({ "|-: ".contains($0) }) { return "" }
        while let first = text.first, "#>*-+".contains(first) { text.removeFirst(); text = text.trimmingCharacters(in: .whitespaces) }
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: " | ", with: " · ").trimmingCharacters(in: CharacterSet(charactersIn: "| "))
        return text
    }

    /// The best `limit` conversations, and how many matched in all.
    nonisolated static func search(_ query: String, in documents: [ChatSearchDocument], limit: Int = 80) -> ChatSearchResult {
        let terms = terms(query)
        guard !terms.isEmpty else { return ChatSearchResult(groups: [], total: 0, lines: 0) }
        var groups: [ChatSearchGroup] = []
        for document in documents {
            if Task.isCancelled { return ChatSearchResult(groups: [], total: 0, lines: 0) }
            if let group = match(document, terms: terms) { groups.append(group) }
        }
        groups.sort { $0.score != $1.score ? $0.score > $1.score : $0.updatedAt > $1.updatedAt }
        return ChatSearchResult(groups: Array(groups.prefix(limit)), total: groups.count, lines: groups.reduce(0) { $0 + $1.hitCount })
    }

    nonisolated static func match(_ document: ChatSearchDocument, terms: [String]) -> ChatSearchGroup? {
        // Every word must be somewhere in the conversation.
        for term in terms where !document.lines.contains(where: { $0.folded.contains(term) }) { return nil }
        let title = document.lines[0]
        let inTitle = terms.filter { title.folded.contains($0) }.count
        var scored: [(line: Int, found: Int)] = []
        for (index, line) in document.lines.enumerated().dropFirst() {
            let found = terms.reduce(0) { $0 + (line.folded.contains($1) ? 1 : 0) }
            if found > 0 { scored.append((index, found)) }
        }
        let best = scored.sorted { $0.found != $1.found ? $0.found > $1.found : $0.line < $1.line }
            .prefix(hitsPerConversation).sorted { $0.line < $1.line }
        let hits = best.map { item -> ChatSearchHit in
            let line = document.lines[item.line]
            let cut = excerpt(line.text, terms: terms)
            return ChatSearchHit(conversation: document.id, turn: line.turn, part: line.part, excerpt: cut.text, marks: cut.marks, order: item.line)
        }
        var score = inTitle * 30 + (inTitle == terms.count ? 60 : 0) + (title.folded.hasPrefix(terms[0]) ? 20 : 0)
        score += min(scored.count, 10) * 2 + (scored.contains { document.lines[$0.line].part == .question } ? 4 : 0)
        score += document.isPinned ? 3 : 0
        return ChatSearchGroup(id: document.id, title: document.title, titleMarks: marks(in: document.title, terms: terms),
                               updatedAt: document.updatedAt, isPinned: document.isPinned, hits: hits, hitCount: scored.count, score: score)
    }

    /// Where the words are in `text`, as character offsets, merged when they touch.
    nonisolated static func marks(in text: String, terms: [String]) -> [Range<Int>] {
        // Fold one character at a time so each folded offset points back to its character.
        var folded: [Character] = []
        var owner: [Int] = []
        for (offset, character) in text.enumerated() {
            for piece in fold(String(character)) { folded.append(piece); owner.append(offset) }
        }
        let haystack = String(folded)
        var found: [Range<Int>] = []
        for term in terms where !term.isEmpty {
            var start = haystack.startIndex
            while let range = haystack.range(of: term, range: start..<haystack.endIndex) {
                let lower = haystack.distance(from: haystack.startIndex, to: range.lowerBound)
                let upper = haystack.distance(from: haystack.startIndex, to: range.upperBound) - 1
                found.append(owner[lower]..<(owner[upper] + 1))
                start = range.upperBound
            }
        }
        var merged: [Range<Int>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        return merged
    }

    /// The line around its first match, at most `excerptLength` characters, with "…" where it was cut.
    nonisolated static func excerpt(_ text: String, terms: [String]) -> (text: String, marks: [Range<Int>]) {
        let all = marks(in: text, terms: terms)
        let count = text.count
        guard count > excerptLength else { return (text, all) }
        let first = all.first?.lowerBound ?? 0
        let characters = Array(text)
        var start = max(0, min(first - 28, count - excerptLength))
        // Start at a word, not in the middle of one.
        while start > 0, start < first, !characters[start - 1].isWhitespace { start += 1 }
        var end = min(count, start + excerptLength)
        while start < end, characters[start].isWhitespace { start += 1 }
        while end > start, characters[end - 1].isWhitespace { end -= 1 }
        let lead = start > 0 ? "…" : ""
        let cut = lead + String(characters[start..<end]) + (end < count ? "…" : "")
        let shift = lead.count - start
        let shown = all.compactMap { range -> Range<Int>? in
            guard range.lowerBound >= start, range.upperBound <= end else { return nil }
            return (range.lowerBound + shift)..<(range.upperBound + shift)
        }
        return (cut, shown)
    }
}

// MARK: - Library (off the main actor)

/// Reads the saved conversations from disk on its own executor and keeps them until they change.
actor ChatSearchLibrary {
    struct Entry: Sendable, Equatable {
        let id: UUID
        let title: String
        let updatedAt: Date
        let isPinned: Bool
    }

    private let folder: URL
    private var cache: [UUID: ChatSearchDocument] = [:]
    /// How many files the library read from disk, for the tests.
    private(set) var reads = 0

    init(folder: URL) { self.folder = folder }

    func documents(for entries: [Entry]) -> [ChatSearchDocument] {
        var kept: [UUID: ChatSearchDocument] = [:]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let documents = entries.map { entry -> ChatSearchDocument in
            if let known = cache[entry.id], known.updatedAt == entry.updatedAt, known.isPinned == entry.isPinned,
               known.title == PrismCardSession.displayTitle(entry.title) {
                kept[entry.id] = known
                return known
            }
            reads += 1
            let url = folder.appendingPathComponent("\(entry.id.uuidString).json", isDirectory: false)
            let document: ChatSearchDocument
            if let data = try? Data(contentsOf: url), let record = try? decoder.decode(PrismSessionRecord.self, from: data) {
                document = ChatSearchDocument(id: entry.id, title: entry.title, updatedAt: entry.updatedAt, isPinned: entry.isPinned,
                                              turns: record.turns.map { ($0.id, $0.displayPrompt ?? $0.prompt ?? "", $0.markdown) })
            } else {
                document = ChatSearchDocument(id: entry.id, title: entry.title, updatedAt: entry.updatedAt, isPinned: entry.isPinned, turns: [])
            }
            kept[entry.id] = document
            return document
        }
        cache = kept
        return documents
    }

    func search(_ query: String, entries: [Entry], limit: Int = 80) -> ChatSearchResult {
        ChatSearchEngine.search(query, in: documents(for: entries), limit: limit)
    }

    func readCount() -> Int { reads }

    /// True when the library runs on the main thread. It never should; the tests check it.
    func runsOnMainThread() -> Bool { Thread.isMainThread }
}

// MARK: - Model

/// The open search of one window: what was typed, the results, and the row the arrows chose.
@MainActor @Observable
final class ChatSearchModel {
    /// A place the arrows can stop on: a conversation, or one of its lines.
    struct Target: Equatable, Sendable {
        let id: String
        let conversation: UUID
        let turn: UUID?
    }

    static let debounce: Duration = .milliseconds(120)

    var query = "" { didSet { if query != oldValue { schedule() } } }
    var filter = PrismSessionFilter.all { didSet { if filter != oldValue { schedule(now: true) } } }
    private(set) var groups: [ChatSearchGroup] = []
    /// Every conversation and line that matched, also past the ones shown.
    private(set) var total = 0
    private(set) var totalLines = 0
    /// Shown before any word is typed: the newest conversations.
    private(set) var recent: [ChatSearchLibrary.Entry] = []
    private(set) var isSearching = false
    /// The query the results belong to.
    private(set) var answered = ""
    var selectedID: String?
    var focusTrigger = 0

    @ObservationIgnored private let library: ChatSearchLibrary
    @ObservationIgnored private let entries: @MainActor () -> [PrismSessionSummary]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(library: ChatSearchLibrary, entries: @escaping @MainActor () -> [PrismSessionSummary]) {
        self.library = library
        self.entries = entries
        refreshRecent()
    }

    convenience init(store: PrismSessionStore = .shared) {
        self.init(library: ChatSearchLibrary(folder: store.rootDirectory.appendingPathComponent("sessions", isDirectory: true)),
                  entries: { store.sortedIndex })
    }

    var isEmptyQuery: Bool { ChatSearchEngine.terms(query).isEmpty }

    var targets: [Target] {
        if isEmptyQuery { return recent.map { Target(id: $0.id.uuidString, conversation: $0.id, turn: nil) } }
        return groups.flatMap { group in
            [Target(id: group.id.uuidString, conversation: group.id, turn: nil)]
                + group.hits.map { Target(id: $0.id, conversation: group.id, turn: $0.turn) }
        }
    }

    var selected: Target? { targets.first { $0.id == selectedID } ?? targets.first }

    /// The state in words, under the field.
    var summary: String {
        if isEmptyQuery { return recent.isEmpty ? "Nenhuma conversa ainda" : "Recentes" }
        if isSearching && answered != query { return "Buscando…" }
        let lines = totalLines
        switch total {
        case 0: return "Nada encontrado"
        case 1: return "1 conversa · \(lines) \(lines == 1 ? "trecho" : "trechos")"
        default: return "\(total) conversas · \(lines) trechos"
        }
    }

    func reset() {
        task?.cancel()
        query = ""
        filter = .all
        groups = []
        total = 0
        totalLines = 0
        answered = ""
        isSearching = false
        refreshRecent()
        selectedID = recent.first?.id.uuidString
        focusTrigger += 1
    }

    func move(_ step: Int) {
        let ids = targets.map(\.id)
        guard !ids.isEmpty else { return }
        let now = selectedID.flatMap(ids.firstIndex) ?? (step > 0 ? -1 : 0)
        selectedID = ids[min(max(now + step, 0), ids.count - 1)]
    }

    private func snapshot() -> [ChatSearchLibrary.Entry] {
        entries().filter { filter == .all || $0.matches(filter) }
            .map { ChatSearchLibrary.Entry(id: $0.id, title: $0.title, updatedAt: $0.updatedAt, isPinned: $0.isPinned) }
    }

    private func refreshRecent() {
        recent = Array(snapshot().sorted { $0.updatedAt > $1.updatedAt }.prefix(8))
    }

    /// Waits for a short pause in typing, then searches on the library's executor. A newer query drops an older answer.
    func schedule(now: Bool = false) {
        task?.cancel()
        generation += 1
        let mark = generation
        let wanted = query
        refreshRecent()
        guard !ChatSearchEngine.terms(wanted).isEmpty else {
            groups = []
            total = 0
            totalLines = 0
            answered = wanted
            isSearching = false
            selectedID = recent.first?.id.uuidString
            return
        }
        isSearching = true
        let entries = snapshot()
        let library = library
        task = Task { [weak self] in
            if !now { try? await Task.sleep(for: Self.debounce) }
            guard !Task.isCancelled else { return }
            let found = await library.search(wanted, entries: entries)
            guard !Task.isCancelled, let self, self.generation == mark else { return }
            self.apply(found, for: wanted)
        }
    }

    /// Waits for the search in flight. Tests use it.
    func settle() async { await task?.value }

    private func apply(_ result: ChatSearchResult, for wanted: String) {
        let found = result.groups
        let keep = selectedID
        groups = found
        total = result.total
        totalLines = result.lines
        answered = wanted
        isSearching = false
        let ids = targets.map(\.id)
        // The first line that matches, so Return opens the conversation where the words are.
        selectedID = keep.flatMap { ids.contains($0) ? $0 : nil } ?? found.first.map { $0.hits.first?.id ?? $0.id.uuidString }
    }
}
