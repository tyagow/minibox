import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore

/// Real scenes from the verified engine, drawn by `MiniBoxVisualCanvasView`.
/// PNGs: `MINIBOX_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter VisualCanvasRenderTests`.
enum VisualCanvasFixtures {
    static let lenses: [LensOption] = [
        .init(id: .matrix, label: "Exceções"), .init(id: .compare, label: "Comparar"),
        .init(id: .spine, label: "Etapas"), .init(id: .quadrant, label: "Gráfico 2D"),
        .init(id: .bars, label: "Barras"), .init(id: .claims, label: "Frases")
    ]

    static let praxis = IndexedSourceDocument(messages: [
        .init(index: 0, sourceLabel: "antes", lines: ["entity:praxis inc_42 owner/repo#20"]),
        .init(index: 4, sourceLabel: "agora", lines: [
            "Swap: 5,187 / 6,144 MB (96%)", "CPU 94%", "VPS concurrent memory: unmeasured",
            "10.20.30.40", "8 of 10 (80%)", "1 / 2 MB, CPU 94%"
        ], isAfterLastSeen: true)
    ])

    static let webACL: IndexedSourceDocument = {
        let origins = (1...25).map { "- origin-\($0)" }.joined(separator: "\n")
        let rows = (1...10).map { "| WebACL:edge-\($0) | \($0 <= 8 ? "blind" : "covered") |" }.joined(separator: "\n")
        return IndexedSourceDocument(text: """
        30 unprotected public origins
        \(origins)
        +5 more
        8 blind WebACLs
        | WebACL | Status |
        |:---|---:|
        \(rows)
        """)
    }()

    static let benchmark = IndexedSourceDocument(text: """
    Model | Quality (%) | Cost ($/M) | Latency (ms)
    ---|---:|---:|---:
    A | 92 | 3.5 | 110
    B | 88 | 1.0 | 184
    C | 96 | 4.0 | 230
    D | 78 | 1.5 | 200
    E | 85 | 2.2 | 138
    F | 90 | 2.8 | 170
    """)

    static let comparison = IndexedSourceDocument(text: """
    Métrica | Antes | Agora
    --- | --- | ---
    Tempo | 184 ms | 122 ms
    Fila | 1,890 | 24
    Carga | 84,4% | 80%
    """)

    static let stages = IndexedSourceDocument(text: """
    Stage | Load
    --- | ---
    Read | 30%
    Parse | 97%
    Save | —
    Read feeds Parse
    Parse feeds Save
    """)

    static let prose = IndexedSourceDocument(text: "Escolha o posicionamento antes de escrever.\nOuça o cliente e teste a proposta.")

    struct Failure: Error, CustomStringConvertible { let description: String }

    static func scene(_ doc: IndexedSourceDocument, _ lens: VisualLensID) throws -> VisualSceneSpec {
        guard case .rendered(var scene) = VisualLensReprojector.reproject(document: doc, evidence: .extract(from: doc), to: lens) else {
            throw Failure(description: "lens \(lens) did not render")
        }
        scene.suggestedLenses = lenses
        return scene
    }

    static func block(_ doc: IndexedSourceDocument, _ lens: VisualLensID) throws -> VisualBlock {
        try #require(scene(doc, lens).blocks.first)
    }

    static func flow() throws -> VisualBlock {
        let span = SpanRef(msg: 0, startLine: 6)
        let edges: [FlowGraphSpec.Edge] = [.init(from: "Read", verb: "feeds", to: "Parse", span: span),
                                          .init(from: "Parse", verb: "feeds", to: "Save", span: span)]
        let scene = try #require(VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: .flowGraph(.init(edges: edges)))]),
                                                            against: stages))
        return try #require(scene.blocks.first)
    }

    /// One verified block per primitive, with the document that grounds it.
    static func primitives() throws -> [(String, VisualBlock, IndexedSourceDocument)] {
        [("deltaStrip", try block(comparison, .compare), comparison),
         ("exceptionMatrix", try block(webACL, .matrix), webACL),
         ("magnitudeBars", try block(praxis, .bars), praxis),
         ("quadrant2D", try block(benchmark, .quadrant), benchmark),
         ("stageSpine", try block(stages, .spine), stages),
         ("flowGraph", try flow(), stages),
         ("evidenceClaims", try block(prose, .claims), prose)]
    }

    static func praxisStage() throws -> VisualSceneSpec {
        var scene = try scene(praxis, .bars)
        scene.headline = "Praxis: swap relatado em 96% não fecha com 5,187 / 6,144 MB"
        scene.whisperCue = "CPU medida em 94%; memória concorrente da VPS sem medida."
        scene.layout = .heroPlusRail
        scene.blocks.append(try block(praxis, .claims))
        return scene
    }

    static let scales: [(String, MiniBoxScaleMetrics)] = [
        ("100", .init(text: 1)), ("125", .init(text: 1.25)), ("144xl", .init(text: 1.44, density: .xl))
    ]
}

@MainActor
struct VisualCanvasRenderTests {
    typealias F = VisualCanvasFixtures
    static let accent = Color(red: 1.0, green: 0.541, blue: 0.392) // Radar #FF8A64

    static func canvas(_ spec: VisualSceneSpec, _ doc: IndexedSourceDocument, lens: VisualLensID = .bars, theater: Bool,
                       ask: ((String) -> Void)? = { _ in }) -> MiniBoxVisualCanvasView {
        MiniBoxVisualCanvasView(spec: spec, document: doc, activeLens: lens, canUndoReframe: true, isTheaterMode: theater,
                                accent: accent, onSelectLens: { _ in }, onUndoReframe: {}, onToggleTheater: {},
                                onAskFollowUp: ask)
    }

    /// Lays the view out in a real hosting view and returns the size it asks for.
    /// Rasterizing 80+ full-screen bitmaps synchronously on @MainActor starves concurrent
    /// async @MainActor tests on 3-core CI VMs, so bitmap capture is opt-in and height-clamped.
    @discardableResult
    static func layout(_ view: some View, width: CGFloat, height: CGFloat? = nil, metrics: MiniBoxScaleMetrics,
                       rasterize: Bool = false) throws -> CGSize {
        _ = NSApplication.shared
        let root = view.frame(width: width, height: height).environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height ?? 1200)
        host.layoutSubtreeIfNeeded()
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        #expect(size.width.isFinite && size.height.isFinite && size.height > 40)
        if rasterize {
            let paintHeight = min(height ?? max(ceil(size.height), 80), 900)
            host.frame = NSRect(x: 0, y: 0, width: width, height: paintHeight)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        return size
    }

    // MARK: Rendering

    @Test(arguments: [false, true])
    func everyPrimitiveRendersAtEveryScale(theater: Bool) async throws {
        for (name, block, doc) in try F.primitives() {
            for (scaleName, metrics) in F.scales {
                let spec = VisualSceneSpec(headline: "Primitiva \(name)", layout: .single, blocks: [block],
                                           contradictions: EvidenceTable.extract(from: doc).contradictions,
                                           partialWarnings: EvidenceTable.extract(from: doc).partialWarnings,
                                           suggestedLenses: F.lenses)
                let size = try Self.layout(Self.canvas(spec, doc, theater: theater), width: theater ? 1440 : 520,
                                           height: theater ? 900 : nil, metrics: metrics,
                                           rasterize: scaleName == "100")
                #expect(size.height > 80, "\(name) at \(scaleName) is \(size.height)pt tall")
            }
            await Task.yield()
        }
    }

    @Test(arguments: [MiniBoxCore.GridLayout.single, .heroPlusRail, .twoUp, .heroOverSplit])
    func everyGridRendersInCardAndTheater(layout: MiniBoxCore.GridLayout) async throws {
        let doc = F.praxis
        let blocks = [try F.block(doc, .bars), try F.block(doc, .claims), try F.block(doc, .bars)]
        var spec = try F.scene(doc, .bars)
        spec.layout = layout
        spec.blocks = blocks
        for (scaleName, metrics) in F.scales {
            try Self.layout(Self.canvas(spec, doc, theater: false), width: 640, metrics: metrics,
                            rasterize: scaleName == "100")
            try Self.layout(Self.canvas(spec, doc, theater: true), width: 1440, height: 900, metrics: metrics,
                            rasterize: scaleName == "144xl")
            try Self.layout(Self.canvas(spec, doc, theater: true), width: 820, height: 760, metrics: metrics)
            await Task.yield()
        }
    }

    @Test func compactCardGrowsWithReadingScale() throws {
        let spec = try F.praxisStage()
        let small = try Self.layout(Self.canvas(spec, F.praxis, theater: false), width: 520, metrics: .init(text: 1))
        let large = try Self.layout(Self.canvas(spec, F.praxis, theater: false), width: 520, metrics: .init(text: 1.44, density: .xl))
        #expect(large.height > small.height * 1.2)
    }

    // MARK: Grids

    @Test func gridPlansAdaptToWidth() {
        typealias Plan = MiniBoxVisualCanvasGridPlan
        let narrow = Plan.make(.heroPlusRail, count: 2, width: 420, minColumn: 240, gap: 14)
        #expect(!narrow.isSplit && narrow.rows.map(\.columns) == [[[0]], [[1]]])
        let rail = Plan.make(.heroPlusRail, count: 3, width: 900, minColumn: 240, gap: 14)
        #expect(rail.rows == [.init(columns: [[0], [1, 2]], fractions: [0.62, 0.38])])
        let twoUp = Plan.make(.twoUp, count: 3, width: 700, minColumn: 240, gap: 14)
        #expect(twoUp.rows.map(\.columns) == [[[0], [1]], [[2]]])
        let split = Plan.make(.heroOverSplit, count: 3, width: 700, minColumn: 240, gap: 14)
        #expect(split.rows.map(\.columns) == [[[0]], [[1], [2]]])
        #expect(Plan.make(.heroOverSplit, count: 3, width: 700, minColumn: 374, gap: 14).isSplit == false)
        #expect(Plan.make(.single, count: 3, width: 2000, minColumn: 240, gap: 14).rows.count == 3)
        #expect(Plan.make(.twoUp, count: 2, width: 0, minColumn: 240, gap: 14).isSplit == false)
        #expect(Plan.make(.twoUp, count: 0, width: 900, minColumn: 240, gap: 14).rows.isEmpty)
    }

    @Test func theaterSplitsWideAndStacksNarrow() throws {
        let wide = try #require(MiniBoxVisualCanvasView.theaterSplit(width: 1440, padding: 22, gap: 22, text: 1.25))
        #expect(abs(wide.rail / (wide.canvas + wide.rail) - 0.35) < 0.01)
        #expect(wide.canvas + wide.rail == CGFloat(1440 - 44 - 22))
        #expect(MiniBoxVisualCanvasView.theaterSplit(width: 1440, padding: 30, gap: 30, text: 1.44) != nil)
        #expect(MiniBoxVisualCanvasView.theaterSplit(width: 760, padding: 22, gap: 22, text: 1.44) == nil)
        #expect(MiniBoxVisualCanvasView.theaterSplit(width: 0, padding: 22, gap: 22, text: 1) == nil)
    }

    // MARK: Grounded text

    @Test func deltasAndValuesStayLiteral() throws {
        guard case .deltaStrip(let strip) = try F.block(F.comparison, .compare).kind else { throw F.Failure(description: "no strip") }
        #expect(strip.tiles.map(MiniBoxVisualCanvasFormat.delta) == ["\u{2212}62 ms", "\u{2212}1,866", "\u{2212}4,4 p.p."])
        #expect(strip.tiles.map { MiniBoxVisualCanvasFormat.display($0.baseline) } == ["184 ms", "1,890", "84,4%"])
        guard case .quadrant2D(let chart) = try F.block(F.benchmark, .quadrant).kind else { throw F.Failure(description: "no chart") }
        #expect(MiniBoxVisualCanvasFormat.display(chart.points[0].x) == "3.5 $/M")
        #expect(MiniBoxVisualCanvasFormat.display(chart.points[0].y) == "110 ms")
        #expect(MiniBoxVisualCanvasFormat.number(-1866) == "-1,866" && MiniBoxVisualCanvasFormat.number(.nan) == "—")
        #expect(MiniBoxVisualCanvasFormat.niceTicks(95.6, 244.4) == [100, 150, 200])
        #expect(MiniBoxVisualCanvasFormat.niceTicks(0.64, 4.36) == [1, 2, 3, 4])
        #expect(MiniBoxVisualCanvasFormat.niceTicks(1, 1).isEmpty && MiniBoxVisualCanvasFormat.niceTicks(0, .infinity).isEmpty)
    }

    @Test func unknownBarIsNeverAMeasuredBar() throws {
        guard case .magnitudeBars(let bars) = try F.block(F.praxis, .bars).kind else { throw F.Failure(description: "no bars") }
        let vps = try #require(bars.bars.first { $0.label.contains("VPS") })
        #expect(vps.isUnknown && vps.quantity == nil)
        #expect(MiniBoxVisualCanvasView.title(for: .magnitudeBars(bars)).caption == "1 medida · 1 desconhecida")
    }

    @Test func referencesAndFollowUpQuoteTheSource() throws {
        let swap = SpanRef(msg: 4, startLine: 1)
        #expect(MiniBoxVisualCanvasFormat.reference(swap, in: F.praxis) == "agora · linha 1")
        #expect(MiniBoxVisualCanvasFormat.reference(.init(msg: 0, startLine: 3, endLine: 4), in: F.prose) == "linhas 3–4")
        #expect(MiniBoxVisualCanvasFormat.followUpPrompt(for: swap, in: F.praxis) == "Sobre agora · linha 1: “Swap: 5,187 / 6,144 MB (96%)”")
        #expect(MiniBoxVisualCanvasFormat.followUpPrompt(for: .init(msg: 9, startLine: 1), in: F.praxis) == nil)
    }

    @Test func mermaidLoweringMatchesTheVerifiedGraph() throws {
        guard case .flowGraph(let flow) = try F.flow().kind else { throw F.Failure(description: "no flow") }
        let source = MiniBoxVisualCanvasFormat.mermaid(flow)
        let parsed = try #require(MiniBoxDiagram(mermaid: source))
        #expect(parsed == flow.diagram)
        #expect(source.contains("n0 -->|feeds| n1") && source.contains("n1 -->|feeds| n2"))
    }

    @Test func blockCaptionsCountWhatIsDrawn() throws {
        guard case .exceptionMatrix(let matrix) = try F.block(F.webACL, .matrix).kind else { throw F.Failure(description: "no matrix") }
        #expect(MiniBoxVisualCanvasView.title(for: .exceptionMatrix(matrix)).caption == "8 de 10")
        #expect(MiniBoxVisualCanvasFormat.plural(1, "etapa", "etapas") == "1 etapa")
        #expect(EvidenceClaimsBlock.visibleRange(count: 40, index: 39) == 28..<40)
        #expect(EvidenceClaimsBlock.visibleRange(count: 40, index: 0) == 0..<12)
        #expect(EvidenceClaimsBlock.visibleRange(count: 5, index: 3) == 0..<5)
    }

    // MARK: R18 contrast and symbols

    @Test func everyInkPassesOnEverySurface() {
        typealias P = MiniBoxVisualCanvasPalette
        for ink in P.inks {
            for surface in P.surfaces {
                let ratio = MiniBoxTheme.wcagContrastRatio(ink, surface)
                #expect(ratio >= 4.5, "\(ink.hex) on \(surface.hex) is \(ratio)")
            }
        }
        for tag in [EpistemicTag.observed, .derived, .inferred] {
            let badge = P.badge(for: tag)
            #expect(MiniBoxTheme.wcagContrastRatio(badge.foreground, badge.background) >= 4.5, "\(badge.label)")
        }
        for role in [MiniBoxTheme.ActionRole.primary, .secondary] {
            #expect(MiniBoxTheme.actionToken(for: role).contrastRatio >= 5.3, "\(role)")
        }
        for role in [MiniBoxTheme.ActionRole.warning, .positive, .destructive] {
            #expect(MiniBoxTheme.actionToken(for: role).contrastRatio >= 4.5, "\(role)")
        }
    }

    @Test func everySymbolExists() throws {
        let lenses: [VisualLensID] = [.auto, .compare, .bars, .quadrant, .matrix, .spine, .claims]
        var names = lenses.map(MiniBoxVisualCanvasView.symbol(for:))
        names += try F.primitives().map { MiniBoxVisualCanvasView.title(for: $0.1.kind).symbol }
        for name in Set(names) {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    // MARK: Pictures

    static func write(_ view: some View, _ size: NSSize, _ metrics: MiniBoxScaleMetrics, _ name: String, fitHeight: Bool = false) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let root = view.environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
        var size = size
        if fitHeight {
            let probe = NSHostingView(rootView: root.frame(width: size.width).fixedSize(horizontal: false, vertical: true))
            probe.layoutSubtreeIfNeeded()
            size.height = ceil(probe.fittingSize.height)
        }
        let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
    }

    static func card(_ view: some View) -> some View {
        view.padding(18).frame(maxHeight: .infinity, alignment: .top)
            .background(MiniBoxVisualCanvasPalette.canvas.color)
    }

    /// Writes the 4 review pictures. Runs only with `MINIBOX_PREVIEW_DIR` set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func pictures() async throws {
        let praxis = try F.praxisStage()
        var praxisCard = try F.scene(F.praxis, .bars)
        praxisCard.headline = "Praxis: swap relatado em 96% não fecha com 5,187 / 6,144 MB"
        try await Self.write(Self.card(Self.canvas(praxisCard, F.praxis, theater: false)),
                             NSSize(width: 520, height: 600), .init(text: 1), "q03-praxis-card-100", fitHeight: true)
        try await Self.write(Self.canvas(praxis, F.praxis, theater: true),
                             NSSize(width: 1440, height: 900), .init(text: 1.25), "q03-praxis-theater-125")
        var bench = try F.scene(F.benchmark, .quadrant)
        bench.headline = "6 modelos: custo × latência, fronteira de Pareto em A, B e E"
        try await Self.write(Self.card(Self.canvas(bench, F.benchmark, lens: .quadrant, theater: false)),
                             NSSize(width: 640, height: 700), .init(text: 1), "q03-benchmark-quadrant-100", fitHeight: true)
        var acl = try F.scene(F.webACL, .matrix)
        acl.headline = "8 de 10 WebACLs cegas; 5 origens públicas não listadas"
        try await Self.write(Self.card(Self.canvas(acl, F.webACL, lens: .matrix, theater: false)),
                             NSSize(width: 600, height: 900), .init(text: 1.44, density: .xl), "q03-webacl-matrix-144xl", fitHeight: true)
    }
}
