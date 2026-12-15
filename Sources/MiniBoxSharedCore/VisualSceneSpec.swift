import Foundation

public enum GridLayout: String, Codable, Equatable, Sendable {
    case single = "1", heroPlusRail = "h+r", twoUp = "2up", heroOverSplit = "h/2"
}

public enum VisualLensID: String, Codable, Equatable, Sendable {
    case auto, compare, bars, quadrant, matrix, spine, claims, score, choice, steps
}

public struct LensOption: Codable, Equatable, Sendable {
    public let id: VisualLensID
    public let label: String
    public init(id: VisualLensID, label: String) { self.id = id; self.label = label }
}

public struct VisualSceneSpec: Codable, Equatable, Sendable {
    public var headline: String
    public var layout: GridLayout
    public var lensLabel: String
    public var blocks: [VisualBlock]
    public var collapsedAgreementCount: Int
    public var contradictions: [ArithmeticContradiction]
    public var partialWarnings: [PartialListWarning]
    public var suggestedLenses: [LensOption]
    public var whisperCue: String?

    public init(headline: String, layout: GridLayout = .single, lensLabel: String = "", blocks: [VisualBlock],
                collapsedAgreementCount: Int = 0, contradictions: [ArithmeticContradiction] = [],
                partialWarnings: [PartialListWarning] = [], suggestedLenses: [LensOption] = [], whisperCue: String? = nil) {
        self.headline = headline
        self.layout = layout
        self.lensLabel = lensLabel
        self.blocks = blocks
        self.collapsedAgreementCount = collapsedAgreementCount
        self.contradictions = contradictions
        self.partialWarnings = partialWarnings
        self.suggestedLenses = suggestedLenses
        self.whisperCue = whisperCue
    }
}

public struct VisualBlock: Codable, Equatable, Sendable {
    public let kind: VisualBlockKind
    public init(kind: VisualBlockKind) { self.kind = kind }
}

public enum VisualBlockKind: Codable, Equatable, Sendable {
    case deltaStrip(DeltaStripSpec)
    case exceptionMatrix(ExceptionMatrixSpec)
    case magnitudeBars(MagnitudeBarsSpec)
    case quadrant2D(Quadrant2DSpec)
    case stageSpine(StageSpineSpec)
    case flowGraph(FlowGraphSpec)
    case evidenceClaims(EvidenceClaimsSpec)
    case scoreRing(ScoreRingSpec)
    case choiceCards(ChoiceSpec)
    case stepTrack(StepTrackSpec)
}

public struct DeltaStripSpec: Codable, Equatable, Sendable {
    public struct Tile: Codable, Equatable, Sendable {
        public let baseline: ExtractedQuantity
        public let now: ExtractedQuantity
        public let tag: EpistemicTag
        public var delta: Double { now.value - baseline.value }
        public var deltaTag: EpistemicTag { .derived }

        public init(baseline: ExtractedQuantity, now: ExtractedQuantity, tag: EpistemicTag = .observed) {
            self.baseline = baseline
            self.now = now
            self.tag = tag
        }
    }
    public let tiles: [Tile]
    public init(tiles: [Tile]) { self.tiles = tiles }
}

public struct ExceptionMatrixSpec: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let label: String
        public let status: String
        public let isException: Bool
        public let span: SpanRef
        public init(label: String, status: String, isException: Bool, span: SpanRef) {
            self.label = label
            self.status = status
            self.isException = isException
            self.span = span
        }
    }
    public let rows: [Row]
    public let unknownCount: Int
    public var exceptions: [Row] { rows.filter(\.isException) }
    public var collapsedAgreementCount: Int { rows.count - exceptions.count }
    public init(rows: [Row], unknownCount: Int = 0) { self.rows = rows; self.unknownCount = unknownCount }
}

public struct MagnitudeBarsSpec: Codable, Equatable, Sendable {
    public struct Bar: Codable, Equatable, Sendable {
        public let label: String
        public let quantity: ExtractedQuantity?
        public let span: SpanRef
        public var isUnknown: Bool { quantity == nil }
        public init(_ quantity: ExtractedQuantity) {
            self.label = quantity.label
            self.quantity = quantity
            self.span = quantity.span
        }
        public init(unknown label: String, span: SpanRef) {
            self.label = label
            self.quantity = nil
            self.span = span
        }
    }
    public let bars: [Bar]
    public init(bars: [Bar]) { self.bars = bars }
}

public struct Quadrant2DSpec: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public let x: ExtractedQuantity
        public let y: ExtractedQuantity
        public let isPareto: Bool
        public init(x: ExtractedQuantity, y: ExtractedQuantity, isPareto: Bool = false) {
            self.x = x
            self.y = y
            self.isPareto = isPareto
        }
    }
    public let xAxis: String
    public let yAxis: String
    public let points: [Point]
    public init(xAxis: String, yAxis: String, points: [Point]) {
        self.xAxis = xAxis
        self.yAxis = yAxis
        self.points = points
    }
}

public struct StageSpineSpec: Codable, Equatable, Sendable {
    public struct Stage: Codable, Equatable, Sendable {
        public let name: String
        public let load: ExtractedQuantity?
        public let span: SpanRef
        public init(name: String, load: ExtractedQuantity? = nil, span: SpanRef) {
            self.name = name
            self.load = load
            self.span = span
        }
    }
    public let stages: [Stage]
    public var saturatedStage: Stage? {
        stages.filter { $0.load != nil }.max { ($0.load?.value ?? 0) < ($1.load?.value ?? 0) }
    }
    public init(stages: [Stage]) { self.stages = stages }
}

public struct FlowGraphSpec: Codable, Equatable, Sendable {
    public struct Edge: Codable, Equatable, Sendable {
        public let from: String
        public let verb: String
        public let to: String
        public let span: SpanRef
        public init(from: String, verb: String, to: String, span: SpanRef) {
            self.from = from
            self.verb = verb
            self.to = to
            self.span = span
        }
    }
    public let edges: [Edge]
    public init(edges: [Edge]) { self.edges = edges }

    public var diagram: MiniBoxDiagram? {
        var ids: [String: String] = [:]
        var lines = ["flowchart LR"]
        for edge in edges {
            for name in [edge.from, edge.to] where ids[name] == nil {
                guard !name.isEmpty, !name.contains(where: \.isNewline) else { return nil }
                let id = "n\(ids.count)"
                ids[name] = id
                lines.append("\(id)[\"\(name.replacingOccurrences(of: "\"", with: "&quot;"))\"]")
            }
            guard let from = ids[edge.from], let to = ids[edge.to],
                  edge.verb.wholeMatch(of: /[\p{L}][\p{L} -]*/) != nil else { return nil }
            lines.append("\(from) -->|\(edge.verb)| \(to)")
        }
        guard let diagram = MiniBoxDiagram(mermaid: lines.joined(separator: "\n")),
              diagram.edges.count == edges.count, diagram.nodes.count == ids.count else { return nil }
        return diagram
    }
}

public struct EvidenceClaimsSpec: Codable, Equatable, Sendable {
    public struct Claim: Codable, Equatable, Sendable {
        public let quote: String
        public let span: SpanRef
        public let isUnsupported: Bool
        public init(quote: String, span: SpanRef, isUnsupported: Bool = false) {
            self.quote = quote
            self.span = span
            self.isUnsupported = isUnsupported
        }

        /// What the reader sees. `quote` stays the raw source line so the proof lookup keeps working.
        public var displayText: String { MiniBoxPlainText.line(quote) }
        public var role: MiniBoxPlainText.Role { MiniBoxPlainText.role(quote) }
    }
    public let claims: [Claim]
    public init(claims: [Claim]) { self.claims = claims }

    /// Every readable source line in order. Code blocks, rules and table separators are not sentences a reader can check.
    public static func reading(_ document: IndexedSourceDocument) -> Self {
        var claims: [Claim] = []
        for message in document.messages {
            var fence: Substring?
            for (i, line) in message.lines.enumerated() where !line.evidenceTrimmed.isEmpty {
                let trimmed = line.evidenceTrimmed
                if let open = fence {
                    if trimmed.hasPrefix(open) { fence = nil }
                    continue
                }
                if let marker = MiniBoxPlainText.fenceMarker(trimmed) { fence = marker; continue }
                guard !MiniBoxPlainText.isDecorative(line) else { continue }
                claims.append(.init(quote: line, span: message.span(i), isUnsupported: line.denotesUnknown))
            }
        }
        return .init(claims: claims)
    }
}

public enum VisualReprojectionResult: Codable, Equatable, Sendable {
    case rendered(VisualSceneSpec)
    case unsupported(reason: String)
}

/// An external proposal is checked against freshly extracted facts. Tier 0 can
/// use the already compiled table for both projection and verification.
public enum VisualSceneVerifier {
    public static func verify(_ scene: VisualSceneSpec, against document: IndexedSourceDocument) -> VisualSceneSpec? {
        SceneEvidence(document: document, evidence: .extract(from: document)).verify(scene)
    }
}

private struct SceneEvidence {
    let document: IndexedSourceDocument
    let evidence: EvidenceTable
    let byRow: [SpanRef: [ExtractedQuantity]]

    init(document: IndexedSourceDocument, evidence: EvidenceTable) {
        self.document = document
        self.evidence = evidence
        byRow = Dictionary(grouping: evidence.quantities, by: \.span)
    }

    func verify(_ scene: VisualSceneSpec) -> VisualSceneSpec? {
        var result = scene
        result.blocks = []
        for block in scene.blocks {
            if let verified = verify(block.kind) { result.blocks.append(.init(kind: verified)) }
            if result.blocks.count == 3 { break }
        }
        guard !result.blocks.isEmpty else { return nil }
        switch result.blocks.count {
        case 1: result.layout = .single
        case 2: result.layout = scene.layout == .twoUp ? .twoUp : .heroPlusRail
        default: result.layout = .heroOverSplit
        }
        result.collapsedAgreementCount = result.blocks.reduce(0) { count, block in
            if case .exceptionMatrix(let spec) = block.kind { return count + spec.collapsedAgreementCount }
            return count
        }
        result.contradictions = evidence.contradictions
        result.partialWarnings = evidence.partialWarnings
        return result
    }

    private func ground(_ q: ExtractedQuantity) -> ExtractedQuantity? {
        guard !q.label.isEmpty else { return nil }
        func matches(_ fact: ExtractedQuantity) -> Bool {
            fact.value == q.value && fact.column == q.column && fact.unit == q.unit
                && (fact.label == q.label || fact.label.evidenceKey == q.label.evidenceKey)
                && (fact.token == q.token || fact.token.evidenceKey == q.token.evidenceKey)
        }
        let candidate = byRow[q.span]?.first(where: matches)
            ?? closestEvidence(evidence.quantities.filter(matches), to: q.span, span: \.span)
        guard let candidate, let raw = document.slice(for: candidate.span), raw.contains(candidate.token) else { return nil }
        return candidate
    }

    private func verify(_ kind: VisualBlockKind) -> VisualBlockKind? {
        switch kind {
        case .deltaStrip(let spec):
            let tiles = spec.tiles.compactMap { tile -> DeltaStripSpec.Tile? in
                guard let a = ground(tile.baseline), let b = ground(tile.now), a != b,
                      a.unit == b.unit, (b.value - a.value).isFinite,
                      (a.column == b.column || (a.span == b.span && a.label == b.label)) else { return nil }
                return .init(baseline: a, now: b, tag: tile.tag)
            }
            return tiles.isEmpty ? nil : .deltaStrip(.init(tiles: tiles))
        case .magnitudeBars(let spec):
            let column = spec.bars.compactMap(\.quantity).first?.column
            let bars = spec.bars.compactMap { bar -> MagnitudeBarsSpec.Bar? in
                if let q = bar.quantity {
                    guard q.label == bar.label else { return nil }
                    return ground(q).map(MagnitudeBarsSpec.Bar.init)
                }
                if let column {
                    let candidates = evidence.tables.flatMap { table -> [TableRow] in
                        guard let i = table.headers.firstIndex(of: column) else { return [] }
                        return table.rows.filter { row in
                            row.cells.first == bar.label && row.cells.indices.contains(i)
                                && (row.cells[i].isEmpty || row.cells[i].denotesUnknown)
                        }
                    }
                    guard let row = closestEvidence(candidates, to: bar.span, span: \.span) else { return nil }
                    return .init(unknown: bar.label, span: row.span)
                }
                guard let span = document.findVerifiedSpan(matching: bar.label, preferred: bar.span),
                      let line = document.slice(for: span), line.denotesUnknown, !line.contains("|") else { return nil }
                return .init(unknown: bar.label, span: span)
            }
            let measured = bars.compactMap(\.quantity)
            guard let first = measured.first, measured.allSatisfy({ $0.unit == first.unit && $0.column == first.column }) else { return nil }
            return .magnitudeBars(.init(bars: bars))
        case .quadrant2D(let spec):
            guard !spec.xAxis.isEmpty, !spec.yAxis.isEmpty, spec.xAxis != spec.yAxis else { return nil }
            var seen = Set<SpanRef>()
            let points = spec.points.compactMap { point -> Quadrant2DSpec.Point? in
                guard let x = ground(point.x), let y = ground(point.y),
                      x.column == spec.xAxis, y.column == spec.yAxis, x.span == y.span, x.label == y.label,
                      seen.insert(x.span).inserted else { return nil }
                return .init(x: x, y: y)
            }
            guard points.count >= 2, Set(points.map(\.x.unit)).count == 1, Set(points.map(\.y.unit)).count == 1,
                  evidence.tables.contains(where: { seen.isSubset(of: $0.rows.map(\.span)) }) else { return nil }
            let xSign = direction(spec.xAxis), ySign = direction(spec.yAxis)
            let ranked = points.map { point in
                let dominated = points.contains { other in
                    let dx = (other.x.value - point.x.value) * xSign
                    let dy = (other.y.value - point.y.value) * ySign
                    return dx >= 0 && dy >= 0 && (dx > 0 || dy > 0)
                }
                return Quadrant2DSpec.Point(x: point.x, y: point.y, isPareto: xSign != 0 && ySign != 0 && !dominated)
            }
            return .quadrant2D(.init(xAxis: spec.xAxis, yAxis: spec.yAxis, points: ranked))
        case .exceptionMatrix(let spec):
            let candidates = matrixRows()
            var seen = Set<SpanRef>()
            let rows = spec.rows.compactMap { row -> ExceptionMatrixSpec.Row? in
                let matches = candidates.filter { $0.label == row.label && $0.status == row.status }
                guard let fact = closestEvidence(matches, to: row.span, span: \.span), seen.insert(fact.span).inserted else { return nil }
                return fact
            }
            let messages = Set(rows.map(\.span.msg))
            let unknown = evidence.partialWarnings.filter { messages.contains($0.span.msg) }.map(\.unknownCount).max() ?? 0
            return rows.isEmpty ? nil : .exceptionMatrix(.init(rows: rows, unknownCount: unknown))
        case .stageSpine(let spec):
            var names = Set<String>()
            let stages = spec.stages.compactMap { stage -> StageSpineSpec.Stage? in
                let load = stage.load.flatMap(ground)
                if stage.load != nil && load?.label != stage.name { return nil }
                guard let span = document.findVerifiedSpan(matching: stage.name, preferred: load?.span ?? stage.span),
                      load == nil || load?.span == span, names.insert(stage.name.evidenceKey).inserted else { return nil }
                return .init(name: stage.name, load: load, span: span)
            }
            let loads = stages.compactMap(\.load)
            guard stages.count >= 3, !loads.isEmpty, Set(loads.map(\.unit)).count == 1 else { return nil }
            return .stageSpine(.init(stages: stages))
        case .flowGraph(let spec):
            var seen = Set<String>()
            let edges = spec.edges.compactMap { edge -> FlowGraphSpec.Edge? in
                let phrase = "\(edge.from) \(edge.verb) \(edge.to)"
                guard !edge.from.isEmpty, !edge.to.isEmpty, edge.from != edge.to,
                      let span = document.findVerifiedSpan(matching: phrase, preferred: edge.span),
                      seen.insert(phrase.evidenceKey).inserted else { return nil }
                return .init(from: edge.from, verb: edge.verb, to: edge.to, span: span)
            }
            let graph = FlowGraphSpec(edges: edges)
            return edges.count >= 2 && graph.diagram != nil ? .flowGraph(graph) : nil
        case .evidenceClaims(let spec):
            let claims = spec.claims.compactMap { claim -> EvidenceClaimsSpec.Claim? in
                guard let span = document.findVerifiedSpan(matching: claim.quote, preferred: claim.span),
                      document.slice(for: span)?.contains(claim.quote) == true else { return nil }
                return .init(quote: claim.quote, span: span, isUnsupported: claim.isUnsupported)
            }
            return claims.isEmpty ? nil : .evidenceClaims(.init(claims: claims))
        case .scoreRing(let spec):
            return ProseStory.verify(spec, in: document).map(VisualBlockKind.scoreRing)
        case .choiceCards(let spec):
            return ProseStory.verify(spec, in: document).map(VisualBlockKind.choiceCards)
        case .stepTrack(let spec):
            return ProseStory.verify(spec, in: document).map(VisualBlockKind.stepTrack)
        }
    }

    private func direction(_ axis: String) -> Double {
        let key = axis.evidenceKey
        if key.contains(/\b(cost|custo|latency|latencia|price|preco|duration|error)\b/) { return -1 }
        if key.contains(/\b(quality|qualidade|throughput|score|accuracy)\b/) { return 1 }
        return 0
    }

    func matrixRows() -> [ExceptionMatrixSpec.Row] {
        var rows: [ExceptionMatrixSpec.Row] = []
        // Only explicit two-column status reports can be represented without losing cells.
        // "Sem time Apple", "NO" in code and "não" in prose are not failure signals.
        for table in evidence.tables where table.headers.count == 2 {
            guard ["status", "estado", "situacao", "cobertura", "coverage"].contains(table.headers[1].evidenceKey) else { continue }
            var statuses: [ExceptionMatrixSpec.Row] = []
            for row in table.rows where row.cells.count == 2 && !row.cells[0].isEmpty {
                let key = row.cells[1].evidenceKey
                let exception = ["blind", "unprotected", "uncovered", "failed", "fail", "cego", "cega", "desprotegido", "falhou", "critico"].contains(key)
                guard exception || ["ok", "protected", "covered", "pass", "protegido", "conforme"].contains(key) else { break }
                statuses.append(.init(label: row.cells[0], status: row.cells[1], isException: exception, span: row.span))
            }
            if statuses.count == table.rows.count { rows += statuses }
        }
        return rows
    }

    private func measurement(_ row: TableRow, _ header: String) -> ExtractedQuantity? {
        let values = byRow[row.span]?.filter { $0.column == header }
        guard values?.count == 1, let value = values?.first,
              row.cells.contains(where: { $0 == value.token || $0 == "**\(value.token)**" }) else { return nil }
        return value
    }

    func project(_ lens: VisualLensID) -> VisualBlockKind? {
        switch lens {
        case .auto: return nil
        case .matrix:
            let rows = matrixRows()
            return rows.isEmpty ? nil : .exceptionMatrix(.init(rows: rows))
        case .claims:
            return .evidenceClaims(.reading(document))
        case .score:
            return ProseStory.score(document).map(VisualBlockKind.scoreRing)
        case .choice:
            return ProseStory.choice(document).map(VisualBlockKind.choiceCards)
        case .steps:
            return ProseStory.steps(document).map(VisualBlockKind.stepTrack)
        case .bars:
            for table in evidence.tables {
                let headers = table.headers.dropFirst()
                let quality = headers.filter { $0.evidenceKey.contains(/\b(quality|qualidade|score)\b/) }
                for column in quality + headers.filter({ !quality.contains($0) }) {
                    guard let i = table.headers.firstIndex(of: column) else { continue }
                    var bars: [MagnitudeBarsSpec.Bar] = []
                    var missing: [MagnitudeBarsSpec.Bar] = []
                    for row in table.rows {
                        if let q = measurement(row, column) { bars.append(.init(q)) }
                        else if row.cells[i].isEmpty || row.cells[i].denotesUnknown { missing.append(.init(unknown: row.cells[0], span: row.span)) }
                    }
                    if !bars.isEmpty {
                        bars.sort { ($0.quantity?.value ?? 0) > ($1.quantity?.value ?? 0) }
                        return .magnitudeBars(.init(bars: bars + missing))
                    }
                }
            }
            let metrics = evidence.quantities.filter {
                $0.column == nil && !$0.unit.isEmpty && !$0.label.isEmpty
                    && byRow[$0.span]?.count == 1
            }
            guard let first = metrics.first else { return nil }
            var bars = metrics.filter { $0.unit == first.unit && $0.span.msg == first.span.msg }.sorted { $0.value > $1.value }.map(MagnitudeBarsSpec.Bar.init)
            for message in document.messages where message.index == first.span.msg {
                for (i, line) in message.lines.enumerated() where line.denotesUnknown && !line.contains("|") {
                    let label = String(line.prefix(while: { $0 != ":" })).evidenceTrimmed
                    if !label.isEmpty { bars.append(.init(unknown: label, span: message.span(i))) }
                }
            }
            return .magnitudeBars(.init(bars: bars))
        case .quadrant:
            for table in evidence.tables {
                let axes = table.headers.dropFirst().filter { header in
                    table.rows.compactMap { measurement($0, header) }.count >= 2
                }
                let cost = axes.first { $0.evidenceKey.contains(/\b(cost|custo)\b/) }
                let latency = axes.first { $0.evidenceKey.contains(/\b(latency|latencia)\b/) }
                let ordered = [cost, latency].compactMap { $0 } + axes.filter { $0 != cost && $0 != latency }
                for (i, x) in ordered.enumerated() {
                    for y in ordered.dropFirst(i + 1) where x != y {
                        let points = table.rows.compactMap { row -> Quadrant2DSpec.Point? in
                            guard let a = measurement(row, x), let b = measurement(row, y) else { return nil }
                            return .init(x: a, y: b)
                        }
                        if points.count >= 2 { return .quadrant2D(.init(xAxis: x, yAxis: y, points: points)) }
                    }
                }
            }
            return nil
        case .compare:
            for table in evidence.tables {
                let columns = table.headers.dropFirst()
                guard let a = columns.first(where: { $0.evidenceKey.contains(/\b(baseline|before|antes|old)\b/) }),
                      let b = columns.first(where: { $0.evidenceKey.contains(/\b(now|after|agora|depois|new)\b/) }) else { continue }
                let tiles = table.rows.compactMap { row -> DeltaStripSpec.Tile? in
                    guard let baseline = measurement(row, a), let now = measurement(row, b) else { return nil }
                    return .init(baseline: baseline, now: now)
                }
                if !tiles.isEmpty { return .deltaStrip(.init(tiles: tiles)) }
            }
            return nil
        case .spine:
            for table in evidence.tables where table.headers[0].evidenceKey.contains(/\b(stage|etapa|fase|step)\b/) {
                guard let load = table.headers.first(where: { $0.evidenceKey.contains(/\b(load|carga|usage|utilization|uso)\b/) }) else { continue }
                let stages = table.rows.map { StageSpineSpec.Stage(name: $0.cells[0], load: measurement($0, load), span: $0.span) }
                if stages.count >= 3 { return .stageSpine(.init(stages: stages)) }
            }
            return nil
        }
    }
}

public enum VisualLensReprojector {
    public static func reproject(document: IndexedSourceDocument, evidence: EvidenceTable,
                                 to lens: VisualLensID) -> VisualReprojectionResult {
        let source = SceneEvidence(document: document, evidence: evidence)
        let options: [LensOption] = [
            .init(id: .matrix, label: "Exceções"), .init(id: .compare, label: "Comparar"),
            .init(id: .score, label: "Placar"), .init(id: .choice, label: "Decisão"), .init(id: .steps, label: "Passos"),
            .init(id: .spine, label: "Etapas"), .init(id: .quadrant, label: "Gráfico 2D"),
            .init(id: .bars, label: "Barras"), .init(id: .claims, label: "Frases")
        ]
        for option in options where lens == .auto || lens == option.id {
            guard let kind = source.project(option.id) else { continue }
            let proposal = VisualSceneSpec(headline: option.label, lensLabel: option.label, blocks: [.init(kind: kind)])
            if let scene = source.verify(proposal) { return .rendered(scene) }
        }
        let reason = switch lens {
        case .quadrant: "Faltam 2 eixos numéricos medidos no texto para o gráfico 2D."
        case .bars: "Faltam medidas verificáveis para as barras."
        case .compare: "Faltam valores comparáveis de antes e depois."
        case .matrix: "Faltam registros de cobertura ou exceção."
        case .spine: "Faltam 3 etapas identificadas e uma carga medida."
        case .score: "Falta um placar escrito como \"38 de 40\"."
        case .choice: "Faltam 2 opções com o que o texto diz de cada uma."
        case .steps: "Faltam 3 passos em ordem."
        case .claims, .auto: "Não há trechos para exibir."
        }
        return .unsupported(reason: reason)
    }
}
