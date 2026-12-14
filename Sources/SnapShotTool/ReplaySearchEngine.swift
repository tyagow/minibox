import Foundation
import NaturalLanguage

// MARK: - Results

/// One moment found: where and when it was, the words that matched and the frame to open.
struct ReplaySearchResult: Identifiable, Sendable, Equatable {
    let momentID: UUID
    /// The line that matched best, or -1 when the moment matched by its app, title or time only.
    let line: Int
    let displayID: String
    let displayName: String
    let bundleID: String
    let appName: String
    let windowTitle: String
    /// The exact frame to open.
    let time: Date
    let start: Date
    let end: Date
    let excerpt: String
    let marks: [Range<Int>]
    let titleMarks: [Range<Int>]
    /// The matched words on the frame, outlined after the jump.
    let box: ReplaySearchBox?
    let thumbnail: Data?
    let score: Double

    var id: String { "\(momentID.uuidString)#\(line)" }
}

struct ReplaySearchOutcome: Sendable, Equatable {
    var results: [ReplaySearchResult] = []
    /// Every moment that matched, also past the ones shown.
    var total = 0
    var query = ReplaySearchQuery()
}

// MARK: - Meaning

/// Turns text into meaning vectors on this Mac. Never a network call.
protocol ReplaySemanticModel: Sendable {
    /// The meaning of a text in the language it is written in, normalized to length 1.
    func vector(for text: String) -> (language: String, vector: [Float])?
    /// The meaning of a query in every language the model knows, so it can meet a moment written in either.
    func queryVectors(for text: String) -> [String: [Float]]
    /// Words close in meaning ("orçamento" → "custos"). Folded.
    func neighbors(of word: String) -> [String]
}

/// Apple's NaturalLanguage sentence and word embeddings, Portuguese and English. Loaded once, used under a lock.
final class ReplayNaturalLanguageModel: ReplaySemanticModel, @unchecked Sendable {
    static let shared = ReplayNaturalLanguageModel()
    private let lock = NSLock()
    private var sentences: [NLLanguage: NLEmbedding] = [:]
    private var words: [NLLanguage: NLEmbedding] = [:]
    private var missing: Set<String> = []
    private let languages: [NLLanguage] = [.portuguese, .english]

    private func sentence(_ language: NLLanguage) -> NLEmbedding? {
        if let known = sentences[language] { return known }
        guard !missing.contains("s" + language.rawValue) else { return nil }
        guard let loaded = NLEmbedding.sentenceEmbedding(for: language) else { missing.insert("s" + language.rawValue); return nil }
        sentences[language] = loaded
        return loaded
    }

    private func word(_ language: NLLanguage) -> NLEmbedding? {
        if let known = words[language] { return known }
        guard !missing.contains("w" + language.rawValue) else { return nil }
        guard let loaded = NLEmbedding.wordEmbedding(for: language) else { missing.insert("w" + language.rawValue); return nil }
        words[language] = loaded
        return loaded
    }

    /// Loads the models before the first query, off the main thread.
    func warm() { _ = queryVectors(for: "erro") }

    func vector(for text: String) -> (language: String, vector: [Float])? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = languages
        recognizer.processString(text)
        let language = recognizer.dominantLanguage ?? .english
        lock.lock(); defer { lock.unlock() }
        guard let model = sentence(language) ?? sentence(language == .english ? .portuguese : .english),
              let raw = model.vector(for: text) else { return nil }
        return (model.language?.rawValue ?? language.rawValue, Self.normalized(raw))
    }

    func queryVectors(for text: String) -> [String: [Float]] {
        lock.lock(); defer { lock.unlock() }
        var result: [String: [Float]] = [:]
        for language in languages {
            if let model = sentence(language), let raw = model.vector(for: text) { result[language.rawValue] = Self.normalized(raw) }
        }
        return result
    }

    func neighbors(of word: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        var result: [String] = []
        for language in languages {
            guard let model = self.word(language) else { continue }
            for (neighbor, distance) in model.neighbors(for: word, maximumCount: 8, distanceType: .cosine) where distance < 0.85 {
                result.append(ReplaySearchText.fold(neighbor))
            }
        }
        return result
    }

    private static func normalized(_ raw: [Double]) -> [Float] {
        let length = sqrt(raw.reduce(0) { $0 + $1 * $1 })
        guard length > 0 else { return raw.map(Float.init) }
        return raw.map { Float($0 / length) }
    }
}

// MARK: - Engine

/// Ranks the moments for a sentence. Pure: the same index, query and clock give the same answer.
enum ReplaySearchEngine {
    struct Resolved {
        let concept: ReplaySearchQuery.Concept
        var weights: [Int32: Float]
        var importance: Float
    }

    static func search(_ text: String, corpus: ReplaySearchCorpus, markers: [ReplaySearchMarker], now: Date,
                       live: Set<UUID>?, semantic: ReplaySemanticModel?, limit: Int = 40) -> ReplaySearchOutcome {
        let query = ReplaySearchQuery.parse(text)
        guard !query.isEmpty, !corpus.entries.isEmpty else { return ReplaySearchOutcome(query: query) }
        let concepts = resolve(query.concepts, in: corpus, semantic: semantic)
        let queryVectors = concepts.isEmpty ? [:] : (semantic?.queryVectors(for: text) ?? [:])
        let anchors = query.anchor.map { anchorTimes($0, corpus: corpus, markers: markers, live: live, semantic: semantic) } ?? []
        let anchorMoments = Set(anchors.compactMap(\.moment))

        // A named place filters only when something was recorded there.
        var explicitApps: [ReplaySearchQuery.AppRequirement] = []
        for app in query.apps where app.isExplicit {
            if corpus.entries.contains(where: { matches(app.family, $0) }) { explicitApps.append(app) }
        }

        struct Candidate {
            let entry: Int
            let relevance: Double
            let line: Int?
            let target: Date?
        }
        var candidates: [Candidate] = []
        var scratch = Scratch(concepts: concepts, vocabulary: corpus.vocabulary.count)
        for (position, entry) in corpus.entries.enumerated() {
            let moment = entry.moment
            if let live, !moment.segments.contains(where: live.contains) { continue }
            if anchorMoments.contains(moment.id) { continue }
            guard explicitApps.allSatisfy({ matches($0.family, entry) }) else { continue }

            let match = scratch.score(entry, live: live, firstAppearance: query.wantsFirstAppearance)
            var relevance: Double
            if concepts.isEmpty {
                relevance = 0.5
            } else {
                var semanticBoost = 0.0
                if let vector = moment.vector, let language = moment.vectorLanguage, let wanted = queryVectors[language],
                   wanted.count == vector.count {
                    var dot: Float = 0
                    for index in vector.indices { dot += vector[index] * wanted[index] }
                    semanticBoost = max(0, Double(dot) - 0.35) * 0.45
                }
                guard match.covered > 0.001 || semanticBoost > 0.12 else { continue }
                relevance = (0.5 * match.covered + 0.5 * match.lineScore) * (0.3 + 0.7 * match.covered) + semanticBoost
            }

            for app in query.apps where !explicitApps.contains(app) {
                relevance *= matches(app.family, entry) ? 1.6 : 0.6
            }
            if !explicitApps.isEmpty { relevance *= 1.2 }

            var target: Date?
            switch query.time {
            case .around(let seconds, let tolerance)?:
                let instant = now.addingTimeInterval(-seconds)
                target = instant
                let distance = instant < moment.start ? moment.start.timeIntervalSince(instant)
                    : instant > moment.end ? instant.timeIntervalSince(moment.end) : 0
                relevance *= 0.15 + 0.85 * exp(-distance / tolerance)
            case .within(let seconds)?:
                relevance *= moment.end >= now.addingTimeInterval(-seconds) ? 1 : 0.1
            case nil:
                // Among equals, the newer moment first.
                relevance *= 1 + 0.04 * max(0, 1 - now.timeIntervalSince(moment.end) / 3600)
            }
            if let anchor = query.anchor, !anchors.isEmpty {
                relevance *= anchorFactor(moment, isBefore: anchor.isBefore, anchors: anchors.map(\.time))
            }
            guard relevance > 0.02 else { continue }
            candidates.append(Candidate(entry: position, relevance: relevance, line: match.line, target: target))
        }
        candidates.sort { $0.relevance != $1.relevance ? $0.relevance > $1.relevance
            : corpus.entries[$0.entry].moment.end > corpus.entries[$1.entry].moment.end }

        // Only the rows shown get their excerpt, marks and picture.
        let results = candidates.prefix(limit).map { candidate -> ReplaySearchResult in
            let moment = corpus.entries[candidate.entry].moment
            let line = candidate.line.map { moment.lines[$0] }
            var time = line?.first ?? moment.start.addingTimeInterval(min(1, moment.end.timeIntervalSince(moment.start) / 2))
            if line == nil, let target = candidate.target { time = clamp(target, moment.start, moment.end) }
            let excerptSource = line?.text ?? moment.lines.first?.text ?? ""
            let excerpt = cut(excerptSource, marks: line == nil ? [] : scratch.marks(in: excerptSource, corpus: corpus))
            let titleMarks = scratch.marks(in: moment.windowTitle, corpus: corpus)
            let segment = line?.firstSegment
            let usable = moment.thumbnails.filter { live?.contains($0.segment) ?? true }
            let thumbnail = usable.first { $0.segment == segment }
                ?? usable.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
            return ReplaySearchResult(
                momentID: moment.id, line: candidate.line ?? -1, displayID: moment.displayID, displayName: moment.displayName,
                bundleID: moment.bundleID, appName: moment.appName, windowTitle: moment.windowTitle, time: time,
                start: moment.start, end: moment.end, excerpt: excerpt.text, marks: excerpt.marks, titleMarks: titleMarks,
                box: line?.box, thumbnail: thumbnail?.jpeg, score: candidate.relevance)
        }
        return ReplaySearchOutcome(results: results, total: candidates.count, query: query)
    }

    static func matches(_ family: ReplayAppFamily, _ entry: ReplaySearchCorpus.Entry) -> Bool {
        family.matches(bundleID: entry.moment.bundleID, appName: entry.moment.appName, titleWords: entry.titleSet)
    }

    private static func clamp(_ date: Date, _ low: Date, _ high: Date) -> Date { min(max(date, low), max(low, high)) }

    // MARK: Words to vocabulary

    /// Finds, for each idea of the query, the words of the index that say it: the same word, a typo away,
    /// a longer form of it, another language, or a word close in meaning.
    static func resolve(_ concepts: [ReplaySearchQuery.Concept], in corpus: ReplaySearchCorpus,
                        semantic: ReplaySemanticModel?) -> [Resolved] {
        let lines = Float(max(1, corpus.lineCount))
        return concepts.map { concept in
            var weights: [Int32: Float] = [:]
            func put(_ id: Int32, _ weight: Float) { weights[id] = max(weights[id] ?? 0, weight) }
            let word = concept.word
            let query = Array(word.utf8)
            if let id = corpus.ids[word] { put(id, 1) }
            for synonym in concept.synonyms { if let id = corpus.ids[synonym] { put(id, 0.85) } }
            let isNumber = word.allSatisfy(\.isNumber)
            if !isNumber, query.count >= 3 {
                let limit = query.count >= 8 ? 2 : 1
                for (index, candidate) in corpus.bytes.enumerated() {
                    let id = Int32(index)
                    if candidate.count > query.count, candidate.starts(with: query) {
                        put(id, concept.isPartial ? 0.92 : 0.74)
                    } else if candidate.count >= 4, query.count > candidate.count, query.starts(with: candidate),
                              pluralEndings.contains(Array(query[candidate.count...])) {
                        // "erros" finds "erro", "budgets" finds "budget": only a plural ending, never "teatro" → "teat".
                        put(id, 0.86)
                    } else if query.count >= 4, abs(candidate.count - query.count) <= limit {
                        let distance = ReplaySearchText.distance(query, candidate, limit: limit)
                        if distance == 1 { put(id, 0.72) } else if distance == 2, limit >= 2 { put(id, 0.56) }
                    }
                }
            }
            if weights.isEmpty, concept.signal == nil, let semantic, !isNumber {
                for neighbor in semantic.neighbors(of: word) { if let id = corpus.ids[neighbor] { put(id, 0.55) } }
            }
            // Rare words say more than common ones.
            var spread: Float = 0
            for (id, weight) in weights { spread += Float(corpus.frequency[Int(id)]) * weight }
            let rarity = 1 + log(1 + lines / (1 + spread))
            return Resolved(concept: concept, weights: weights, importance: concept.signal == nil ? rarity : max(rarity, 2.2))
        }
    }

    private static let pluralEndings: Set<[UInt8]> = [Array("s".utf8), Array("es".utf8)]

    // MARK: Anchors

    /// When the thing named after "antes do" / "depois do" happened: moments whose words, title or app say it,
    /// and windows of MiniBox itself with that name.
    private static func anchorTimes(_ anchor: ReplaySearchQuery.Anchor, corpus: ReplaySearchCorpus, markers: [ReplaySearchMarker],
                                    live: Set<UUID>?, semantic: ReplaySemanticModel?) -> [(time: Date, moment: UUID?)] {
        let concepts = resolve(anchor.concepts, in: corpus, semantic: semantic)
        var scratch = Scratch(concepts: concepts, vocabulary: corpus.vocabulary.count)
        var found: [(time: Date, moment: UUID?)] = []
        for entry in corpus.entries {
            if let live, !entry.moment.segments.contains(where: live.contains) { continue }
            let appOK = anchor.apps.isEmpty || anchor.apps.contains { matches($0.family, entry) }
            guard appOK else { continue }
            if concepts.isEmpty {
                found.append((entry.moment.start, entry.moment.id))
                continue
            }
            let match = scratch.score(entry, live: live, firstAppearance: true)
            guard match.covered >= 0.7 else { continue }
            let time = match.viaTitle ? entry.moment.start : (match.line.map { entry.moment.lines[$0].first } ?? entry.moment.start)
            found.append((time, entry.moment.id))
        }
        let wanted = anchor.concepts.map(\.word)
        for marker in markers where !wanted.isEmpty {
            let label = Set(ReplaySearchText.tokens(marker.label))
            let hits = wanted.filter { word in label.contains { $0 == word || ($0.hasPrefix(word) && word.count >= 3) } }
            if hits.count == wanted.count { found.append((marker.time, nil)) }
        }
        return found.sorted { $0.time < $1.time }
    }

    private static func anchorFactor(_ moment: ReplaySearchMoment, isBefore: Bool, anchors: [Date]) -> Double {
        if isBefore {
            // The nearest anchor after this moment began.
            guard let anchor = anchors.first(where: { $0 > moment.start.addingTimeInterval(1) }) else { return 0.06 }
            let gap = max(0, anchor.timeIntervalSince(moment.end))
            return 0.35 + 0.65 * exp(-gap / 300)
        }
        guard let anchor = anchors.last(where: { $0 < moment.end.addingTimeInterval(-1) }) else { return 0.06 }
        let gap = max(0, moment.start.timeIntervalSince(anchor))
        return 0.35 + 0.65 * exp(-gap / 300)
    }

    // MARK: Excerpt

    static let excerptLength = 120

    /// The line cut around its first marked word, so the found words are always in view.
    static func cut(_ text: String, marks: [Range<Int>]) -> (text: String, marks: [Range<Int>]) {
        let count = text.count
        guard count > excerptLength else { return (text, marks) }
        let first = marks.first?.lowerBound ?? 0
        let start = max(0, min(first - 30, count - excerptLength))
        let end = min(count, start + excerptLength)
        let characters = Array(text)
        let prefix = start > 0 ? "…" : ""
        let suffix = end < count ? "…" : ""
        let shift = start - prefix.count
        let shifted = marks.compactMap { mark -> Range<Int>? in
            let lower = mark.lowerBound - shift, upper = mark.upperBound - shift
            guard mark.lowerBound >= start, mark.upperBound <= end else { return nil }
            return lower..<upper
        }
        return (prefix + String(characters[start..<end]) + suffix, shifted)
    }
}

// MARK: - Scoring one moment

/// The per-query tables, built once and reused for every moment: no allocation in the line loop.
private struct Scratch {
    struct Match {
        var covered: Double = 0
        var lineScore: Double = 0
        var line: Int?
        var viaTitle = false
    }

    let concepts: [ReplaySearchEngine.Resolved]
    let shares: [Float]
    let tints: [ReplaySearchTint?]
    let prices: [Bool]
    let titleWanted: [[String]]
    let hasSignals: Bool
    /// Word number → first slot in `hits`, or -1.
    var slot: [Int32]
    var hits: [(concept: Int, weight: Float)] = []
    var lineBest: [Float]
    var anyBest: [Float]
    var matchedWords: Set<Int32> = []

    init(concepts: [ReplaySearchEngine.Resolved], vocabulary: Int) {
        self.concepts = concepts
        let total = concepts.reduce(Float(0)) { $0 + $1.importance }
        shares = concepts.map { total > 0 ? $0.importance / total : 0 }
        tints = concepts.map { if case .tint(let tint)? = $0.concept.signal { tint } else { nil } }
        prices = concepts.map { $0.concept.signal == .price }
        titleWanted = concepts.map(\.concept.titleWords)
        hasSignals = concepts.contains { $0.concept.signal != nil }
        slot = [Int32](repeating: -1, count: vocabulary)
        lineBest = [Float](repeating: 0, count: concepts.count)
        anyBest = [Float](repeating: 0, count: concepts.count)
        var byWord: [Int32: [(Int, Float)]] = [:]
        for (index, concept) in concepts.enumerated() {
            for (word, weight) in concept.weights { byWord[word, default: []].append((index, weight)) }
        }
        // Each word's hits sit together in `hits`; a sentinel ends the run.
        for (word, list) in byWord {
            slot[Int(word)] = Int32(hits.count)
            hits.append(contentsOf: list.map { (concept: $0.0, weight: $0.1) })
            hits.append((concept: -1, weight: 0))
            matchedWords.insert(word)
        }
    }

    private func visit(_ words: [Int32], into best: inout [Float], factor: Float) {
        for word in words {
            var index = Int(slot[Int(word)])
            guard index >= 0 else { continue }
            while hits[index].concept >= 0 {
                let hit = hits[index]
                let weight = hit.weight * factor
                if weight > best[hit.concept] { best[hit.concept] = weight }
                index += 1
            }
        }
    }

    mutating func score(_ entry: ReplaySearchCorpus.Entry, live: Set<UUID>?, firstAppearance: Bool) -> Match {
        var match = Match()
        guard !concepts.isEmpty else { return match }
        for index in anyBest.indices { anyBest[index] = 0 }
        let moment = entry.moment
        var bestScore: Float = 0
        var bestLine: Int?
        var bestTime = Date.distantFuture
        for (index, words) in entry.lineWords.enumerated() {
            let line = entry.lineInfo[index]
            if let live, !moment.lines[index].segments.contains(where: live.contains) { continue }
            for concept in lineBest.indices { lineBest[concept] = 0 }
            visit(words, into: &lineBest, factor: 1)
            if hasSignals {
                for concept in lineBest.indices {
                    if let tint = tints[concept], line.tint == tint { lineBest[concept] = 1 }
                    if prices[concept], line.hasPrice { lineBest[concept] = 1 }
                }
            }
            var score: Float = 0
            for concept in lineBest.indices {
                score += shares[concept] * lineBest[concept]
                if lineBest[concept] > anyBest[concept] { anyBest[concept] = lineBest[concept] }
            }
            // "quando abri": of the lines that match as well, the one that appeared first.
            let better = firstAppearance
                ? score > bestScore * 1.08 || (score >= bestScore * 0.92 && score > 0 && line.first < bestTime)
                : score > bestScore
            if better {
                bestScore = score
                bestLine = index
                bestTime = line.first
            }
        }
        var titleBest = [Float](repeating: 0, count: concepts.count)
        visit(entry.titleWords, into: &titleBest, factor: 0.9)
        visit(entry.appWords, into: &titleBest, factor: 0.9)
        for index in concepts.indices where !titleWanted[index].isEmpty {
            let wanted = titleWanted[index]
            let hits = wanted.filter(entry.titleSet.contains).count
            if hits >= 2 || (hits == 1 && wanted.count == 1) { titleBest[index] = 1 }
        }
        var covered: Float = 0
        var fromTitle = false
        for index in concepts.indices {
            if titleBest[index] > anyBest[index] { fromTitle = true }
            covered += shares[index] * max(anyBest[index], titleBest[index])
        }
        match.covered = Double(covered)
        match.lineScore = Double(bestScore)
        match.line = bestScore > 0 ? bestLine : nil
        match.viaTitle = fromTitle && match.line == nil
        return match
    }

    /// Where the matched words are in a text, in characters.
    func marks(in text: String, corpus: ReplaySearchCorpus) -> [Range<Int>] {
        guard !matchedWords.isEmpty else { return [] }
        return ReplaySearchText.words(text).compactMap { word in
            guard let id = corpus.ids[word.word], matchedWords.contains(id) else { return nil }
            return word.range
        }
    }
}
