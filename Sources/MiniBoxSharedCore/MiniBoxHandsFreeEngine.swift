import Foundation

public struct FaixaSlotEntry: Equatable, Sendable {
    public enum Priority: Sendable { case update, needsYou }
    public let itemID: String
    public let priority: Priority
    public let createdAt: Date

    public init(itemID: String, priority: Priority = .update, createdAt: Date) {
        self.itemID = itemID
        self.priority = priority
        self.createdAt = createdAt
    }

    fileprivate func precedes(_ other: Self) -> Bool {
        if priority != other.priority { return priority == .needsYou }
        if createdAt != other.createdAt { return createdAt > other.createdAt }
        return itemID < other.itemID
    }
}

public struct FaixaSlotSnapshot: Equatable, Sendable {
    /// Render by index, including nil gaps, to preserve spatial addresses.
    public let slots: [FaixaSlotEntry?]
    public let overflowItemIDs: [String]
    public var overflowCount: Int { overflowItemIDs.count }
}

public struct FaixaSlotLedger: Sendable {
    public let maxSlots: Int
    public let cooldownSeconds: TimeInterval
    private var slots: [FaixaSlotEntry?]
    private var departures: [Int: Date] = [:]

    public init(maxSlots: Int = 5, cooldownSeconds: TimeInterval = 8) {
        self.maxSlots = min(8, max(1, maxSlots))
        self.cooldownSeconds = max(0, cooldownSeconds)
        slots = Array(repeating: nil, count: self.maxSlots)
    }

    /// Supply the complete active set, including items previously in overflow.
    public mutating func update(_ items: [FaixaSlotEntry], now: Date) -> FaixaSlotSnapshot {
        var pending = Dictionary(items.map { ($0.itemID, $0) }, uniquingKeysWith: {
            $0.precedes($1) ? $0 : $1
        })
        for index in slots.indices {
            guard let old = slots[index] else { continue }
            slots[index] = pending.removeValue(forKey: old.itemID)
            if slots[index] == nil { departures[index] = now }
        }
        departures = departures.filter { now.timeIntervalSince($0.value) < cooldownSeconds }

        var overflow: [String] = []
        for item in pending.values.sorted(by: { $0.precedes($1) }) {
            var target = slots.indices.first { slots[$0] == nil && departures[$0] == nil }
            if target == nil && item.priority == .needsYou {
                target = departures.min { ($0.value, $0.key) < ($1.value, $1.key) }?.key
            }
            if let target {
                slots[target] = item
                departures[target] = nil
            } else {
                overflow.append(item.itemID)
            }
        }
        return FaixaSlotSnapshot(slots: slots, overflowItemIDs: overflow)
    }
}

public struct WhisperBriefInput: Sendable {
    public let source: String
    public let needsYou: Bool
    public let headline: String
    public let delta: String?
    public let choices: [String]

    public init(source: String, needsYou: Bool, headline: String, delta: String? = nil, choices: [String] = []) {
        self.source = source
        self.needsYou = needsYou
        self.headline = headline
        self.delta = delta
        self.choices = choices
    }
}

public struct WhisperBriefScript: Equatable, Sendable {
    public let text: String
    public let wordCount: Int
    public let estimatedDurationSeconds: Double

    public init(text: String, wordCount: Int, estimatedDurationSeconds: Double) {
        self.text = text
        self.wordCount = wordCount
        self.estimatedDurationSeconds = estimatedDurationSeconds
    }

    /// Counts the words and estimates the reading time at 3.2 words a second, plus short pauses at punctuation.
    public init(speaking text: String) {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        let pauses = tokens.reduce(0.0) { sum, token in
            sum + (".!?…".contains(token.last!) ? 0.2 : ",:;".contains(token.last!) ? 0.1 : 0)
        }
        self.init(text: tokens.joined(separator: " "), wordCount: tokens.count,
                  estimatedDurationSeconds: Double(tokens.count) / 3.2 + pauses)
    }
}

public enum AudioBriefWhisperComposer {
    /// Prefer the delta. Keep labels whole and decline if even the shortest brief cannot fit.
    public static func compose(_ input: WhisperBriefInput, maxWords: Int = 22) -> WhisperBriefScript? {
        let source = input.source.trimmingCharacters(in: .whitespacesAndNewlines)
        let delta = input.delta?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = delta.isEmpty ? input.headline : delta
        guard !source.isEmpty, maxWords > 0 else { return nil }
        let status = input.needsYou ? "precisa da sua decisão" : "atualização"
        let opening = "\(source), \(status)."
        let labels = input.choices.lazy.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.prefix(input.needsYou ? 2 : 0)
        let words = body.split(maxSplits: min(22, maxWords), whereSeparator: \.isWhitespace)
        guard let first = words.first else { return nil }
        for count in (0...labels.count).reversed() {
            let ending = count == 0 ? "" : " Opções: " + labels.prefix(count).joined(separator: " ou ") + "."
            for last in words.prefix(min(22, maxWords)).reversed() {
                let excerpt = body[first.startIndex..<last.endIndex]
                let stop = ".!?…".contains(excerpt.last!) ? "" : "."
                let text = opening + " " + excerpt + stop + ending
                let tokens = text.split(whereSeparator: \.isWhitespace)
                guard tokens.count <= min(22, maxWords) else { continue }
                let pauses = tokens.reduce(0.0) { sum, token in
                    sum + (".!?…".contains(token.last!) ? 0.2 : ",:;".contains(token.last!) ? 0.1 : 0)
                }
                let duration = Double(tokens.count) / 3.2 + pauses
                if duration <= 6 {
                    return WhisperBriefScript(text: text, wordCount: tokens.count, estimatedDurationSeconds: duration)
                }
            }
        }
        return nil
    }
}

public enum WhisperPlaybackPhase: Equatable, Sendable {
    case idle, preparing(itemID: String), speaking(itemID: String, script: WhisperBriefScript)
    case cancelled(itemID: String), completed(itemID: String)
}

public struct WhisperBriefStateMachine: Sendable {
    public private(set) var phase: WhisperPlaybackPhase = .idle
    public init() {}

    /// Only the explicit shortcut starts preparation. A second press interrupts it.
    public mutating func toggle(itemID: String) {
        switch phase {
        case .preparing, .speaking: cancel()
        default: phase = .preparing(itemID: itemID)
        }
    }

    public mutating func speak(itemID: String, script: WhisperBriefScript) {
        guard phase == .preparing(itemID: itemID) else { return }
        phase = .speaking(itemID: itemID, script: script)
    }

    /// Forward any key or click here, including Escape.
    public mutating func cancel() {
        switch phase {
        case let .preparing(id), let .speaking(id, _): phase = .cancelled(itemID: id)
        default: break
        }
    }

    public mutating func complete(itemID: String) {
        guard case .speaking(itemID, _) = phase else { return }
        phase = .completed(itemID: itemID)
    }
}

public enum VisualLensPerspective: String, Codable, Sendable {
    case bars, table, diff, compare, diagram, timeline, sentences, risks, theater, original
}

public struct VoiceLensCommand: Equatable, Sendable {
    /// A standalone memory request refers to the current perspective.
    public let perspective: VisualLensPerspective?
    public let shouldRemember: Bool
}

private func normalizedLensText(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

public enum VoiceLensParser {
    private static let punctuation = CharacterSet(charactersIn: " ,.!?:;")
    private static let rememberPhrases = ["sempre assim", "sempre usar", "lembra disso", "always use"]
    private static let directPrefixes = ["mostra como ", "mostre como ", "mostra em ", "mostra ", "foca nos ",
                                         "show me as ", "show as ", "show me ", "focus on "]
    /// Verbs that only a lens command uses. A reply that starts with one of them and names a lens is a command.
    private static let explicitPrefixes = directPrefixes + [
        "mostre em ", "mostre ", "abre no ", "abra no ", "abrir no ", "abre em ", "abra em ", "abrir em ",
        "abre como ", "abra como ", "abrir como ", "ver como ", "ver em ", "ver no ", "ver ",
        "muda para ", "mude para ", "mudar para ", "muda pra ", "mude pra ", "troca para ", "troque para ",
        "trocar para ", "troca pra ", "modo ", "lente ", "open in ", "open as ", "switch to ", "view as ", "view "
    ]
    /// Phrases that cannot be a normal reply on their own.
    private static let explicitWholePhrases: Set<String> = ["so o que mudou", "tela cheia", "texto bruto", "linha do tempo"]

    /// Lenient parse: the whole utterance names a lens, with or without a verb ("tabela", "mostra como tabela").
    public static func parse(_ utterance: String) -> VoiceLensCommand? {
        parse(utterance, requireExplicitIntent: false)
    }

    /// Conversational parse for the reply field and dictation: a bare word such as "original", "completo",
    /// "riscos" or "o que mudou?" stays a reply. Only an explicit lens verb ("mostra como tabela", "ver diagrama",
    /// "abre no teatro", "modo frases", "muda para tabela"), "só o que mudou", or a "sempre assim" memory request counts.
    public static func parseConversational(_ utterance: String) -> VoiceLensCommand? {
        parse(utterance, requireExplicitIntent: true)
    }

    public static func parse(_ utterance: String, requireExplicitIntent: Bool) -> VoiceLensCommand? {
        var text = normalizedLensText(utterance).trimmingCharacters(in: punctuation)
        var remember = false
        for phrase in rememberPhrases {
            if text == phrase { return VoiceLensCommand(perspective: nil, shouldRemember: true) }
            if text.hasPrefix(phrase + " ") || text.hasPrefix(phrase + ",") || text.hasPrefix(phrase + ":") {
                text.removeFirst(phrase.count)
            } else if text.hasSuffix(" " + phrase) {
                text.removeLast(phrase.count)
            } else { continue }
            remember = true
            text = text.trimmingCharacters(in: punctuation)
            break
        }
        var explicit = remember || explicitWholePhrases.contains(text)
        for prefix in (requireExplicitIntent ? explicitPrefixes : directPrefixes) where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            text = text.trimmingCharacters(in: punctuation)
            explicit = true
            break
        }
        if requireExplicitIntent && !explicit { return nil }
        // Match the entire remaining utterance so a reply mentioning a lens stays a reply.
        if let lens = lens(named: text) { return VoiceLensCommand(perspective: lens, shouldRemember: remember) }
        // After a lens verb, one article may come first: "ver o original", "mostra a tabela".
        guard explicit else { return nil }
        for article in ["o ", "a ", "os ", "as ", "um ", "uma ", "the "] where text.hasPrefix(article) {
            if let lens = lens(named: String(text.dropFirst(article.count))) {
                return VoiceLensCommand(perspective: lens, shouldRemember: remember)
            }
        }
        return nil
    }

    private static func lens(named text: String) -> VisualLensPerspective? {
        switch text {
        case "tabela", "table", "a table": .table
        case "so o que mudou", "o que mudou", "diff", "diferenca", "what changed", "changes": .diff
        case "compara", "comparacao", "a e b", "compare", "comparison": .compare
        case "diagrama", "arquitetura", "fluxo", "diagram", "architecture", "flow": .diagram
        case "frases", "playhead", "resumo curto", "sentences", "short summary": .sentences
        case "riscos", "excecoes", "risks", "exceptions": .risks
        case "teatro", "tela cheia", "abrir grande", "theater", "full screen": .theater
        case "original", "texto bruto", "completo", "raw text", "full text": .original
        case "linha do tempo", "timeline", "etapas", "steps": .timeline
        case "grafico", "barras", "metricas", "chart", "bars", "metrics": .bars
        default: nil
        }
    }
}

public struct PerspectivePreferenceKey: Hashable, Codable, Sendable {
    public let source: String
    public let reportKind: String

    public init(source: String, reportKind: String = "*") {
        self.source = normalizedLensText(source)
        self.reportKind = normalizedLensText(reportKind)
    }
}

public struct PerspectiveMemoryStore: Codable, Equatable, Sendable {
    private var preferences: [String: [String: VisualLensPerspective]] = [:]
    public init() {}

    public mutating func remember(_ lens: VisualLensPerspective, for key: PerspectivePreferenceKey) {
        preferences[key.source, default: [:]][key.reportKind] = lens
    }

    public func preferred(for key: PerspectivePreferenceKey) -> VisualLensPerspective? {
        let byKind = preferences[key.source]
        return byKind?[key.reportKind] ?? byKind?["*"]
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    public func save(to defaults: UserDefaults, key: String) throws {
        defaults.set(try jsonData(), forKey: key)
    }

    public static func load(from defaults: UserDefaults, key: String) throws -> Self {
        guard let data = defaults.data(forKey: key) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}
