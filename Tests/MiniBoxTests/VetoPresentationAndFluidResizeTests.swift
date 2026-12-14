import CoreGraphics
import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@Suite("Anti-Slop Compiler, Dynamic Auto-Sizing & Free Fluid Resizing")
struct VetoPresentationAndFluidResizeTests {

    // MARK: - VetoPresentationCompiler

    @Test("Compiles grounded metric cards and strips hallucinated values")
    func metricGroundingAndHallucinationFilter() {
        let source = """
        Deploy staging concluído: p99 caiu para 184 ms (-28%), erros 0,02% e custo mensal US$ 410.
        """
        let answer: [String: Any] = [
            "modelo": "metric",
            "dados": [
                "itens": [
                    ["n": "Latência p99", "v": "184ms", "d": "-28%", "t": "ok"],
                    ["n": "Erros", "v": "0.02%", "t": "ok"],
                    ["n": "Inventado", "v": "999ms", "t": "bad"]
                ],
                "nota": "Staging estável"
            ]
        ]

        let presentation = VetoPresentationCompiler.parseAndVerify(
            answer: answer,
            source: source,
            verifiedFacts: []
        )

        #expect(presentation?.kind == .metric)
        #expect(presentation?.metrics.count == 2)
        #expect(presentation?.metrics[0].value == "184ms")
        #expect(presentation?.metrics[0].delta == "-28%")
        #expect(presentation?.metrics[1].value == "0.02%")
        #expect(presentation?.note == "Staging estável")
    }

    @Test("Downgrades metric card to brief when fewer than 2 metrics exist in source")
    func metricDowngradeLadder() {
        let source = "Memória em 62%."
        let answer: [String: Any] = [
            "modelo": "metric",
            "dados": [
                "itens": [
                    ["n": "Memória", "v": "62%", "t": "warn"],
                    ["n": "CPU fantasma", "v": "97%", "t": "bad"]
                ]
            ]
        ]

        let presentation = VetoPresentationCompiler.parseAndVerify(
            answer: answer,
            source: source,
            verifiedFacts: []
        )

        #expect(presentation?.kind == .brief)
        #expect(presentation?.facts.count == 1)
        #expect(presentation?.facts.first?.value == "62%")
    }

    @Test("Compiles compare and timeline presentations with grounding")
    func compareAndTimelineCompilation() {
        let compareSource = "Comparação Redis vs Valkey: latência 1.2ms vs 1.1ms; licença proprietária vs BSD."
        let compareAnswer: [String: Any] = [
            "modelo": "compare",
            "dados": [
                "colunas": ["Redis", "Valkey"],
                "linhas": [
                    ["k": "Latência", "a": "1.2ms", "b": "1.1ms", "vence": "b"],
                    ["k": "Licença", "a": "proprietária", "b": "BSD", "vence": "b"]
                ]
            ]
        ]
        let compare = VetoPresentationCompiler.parseAndVerify(
            answer: compareAnswer,
            source: compareSource,
            verifiedFacts: []
        )
        #expect(compare?.kind == .compare)
        #expect(compare?.columns == ["Redis", "Valkey"])
        #expect(compare?.compareRows.count == 2)
        #expect(compare?.compareRows[0].winner == "b")

        let timelineSource = "08:00 build ok; 08:05 canary 10%; 08:12 erro 502."
        let timelineAnswer: [String: Any] = [
            "modelo": "timeline",
            "dados": [
                "etapas": [
                    ["q": "08:00", "o": "Build passou", "s": "ok"],
                    ["q": "08:12", "o": "Erro 502 no canary", "s": "bad"]
                ]
            ]
        ]
        let timeline = VetoPresentationCompiler.parseAndVerify(
            answer: timelineAnswer,
            source: timelineSource,
            verifiedFacts: []
        )
        #expect(timeline?.kind == .timeline)
        #expect(timeline?.steps.count == 2)
        #expect(timeline?.steps[1].when == "08:12")
        #expect(timeline?.steps[1].status == .bad)
    }

    @Test("Deterministic pre-LLM synthesizer turns GFM tables into compare cards and bullets into concise points")
    func preLLMDeterministicSynthesis() {
        let tableMarkdown = """
        | Critério | Opção A | Opção B |
        |---|---|---|
        | Custo | $40 | $12 |
        | Latência | 180ms | 95ms |
        """
        let compare = VetoPresentationCompiler.synthesizeDeterministic(
            title: "Escolher banco",
            body: tableMarkdown,
            isDecision: true
        )
        #expect(compare.kind == .compare)
        #expect(compare.columns == ["Opção A", "Opção B"])
        #expect(compare.compareRows.count == 2)

        let bulletMarkdown = """
        - **Staging verde** em 42s
        - Zero migrations destrutivas
        - Rollback em 1 clique
        - Quarto ponto ignorado
        """
        let brief = VetoPresentationCompiler.synthesizeDeterministic(
            title: "Deploy pronto",
            body: bulletMarkdown,
            isDecision: false
        )
        #expect(brief.kind == .brief)
        #expect(brief.points.count == 3)
        #expect(brief.points[0] == "Staging verde em 42s")
    }

    // MARK: - Free 8-Edge Fluid Resizing

    @Test("Resize geometry preserves the opposite edge across all 8 edges and clamps inside visible screen")
    func resizeGeometryOppositeEdgeAndClamping() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let start = CGRect(x: 400, y: 220, width: 480, height: 360)
        let minSize = CGSize(width: 360, height: 200)
        let maxSize = CGSize(width: 1120, height: 860)

        let grownTrailing = FluidResizeGeometry.resizedFrame(
            from: start, edge: .trailing, delta: CGSize(width: 120, height: 0),
            minSize: minSize, maxSize: maxSize, in: screen
        )
        #expect(grownTrailing.minX == start.minX)
        #expect(grownTrailing.width == 600)

        let grownLeading = FluidResizeGeometry.resizedFrame(
            from: start, edge: .leading, delta: CGSize(width: -80, height: 0),
            minSize: minSize, maxSize: maxSize, in: screen
        )
        #expect(grownLeading.maxX == start.maxX)
        #expect(grownLeading.width == 560)

        let shrunkBottomRight = FluidResizeGeometry.resizedFrame(
            from: start, edge: .bottomTrailing, delta: CGSize(width: -400, height: 300),
            minSize: minSize, maxSize: maxSize, in: screen
        )
        #expect(shrunkBottomRight.width == minSize.width)
        #expect(shrunkBottomRight.height == minSize.height)
        #expect(shrunkBottomRight.minX == start.minX)
        #expect(shrunkBottomRight.maxY == start.maxY)

        let clampedTopLeft = FluidResizeGeometry.resizedFrame(
            from: start, edge: .topLeading, delta: CGSize(width: -900, height: 900),
            minSize: minSize, maxSize: maxSize, in: screen
        )
        #expect(clampedTopLeft.minX >= screen.minX + 10)
        #expect(clampedTopLeft.maxY <= screen.maxY - 10)
        #expect(clampedTopLeft.maxX == start.maxX)
        #expect(clampedTopLeft.minY == start.minY)
    }

    // MARK: - Dynamic Content-Aware Auto-Sizing

    @Test("Content-aware preferredReadingSize adapts from compact brief to wide table and visual mock")
    func contentAwareDynamicSizing() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 940)
        let scale = MiniBoxScaleMetrics(text: 1.0, density: .balanced)

        let compact = FluidSpatialLayout.preferredReadingSize(
            profile: FluidContentProfile(shape: .compactBrief, estimatedBodyHeight: 110, hasActionBar: true),
            scale: scale,
            in: screen
        )
        let wide = FluidSpatialLayout.preferredReadingSize(
            profile: FluidContentProfile(shape: .wideData, estimatedBodyHeight: 320, hasActionBar: true),
            scale: scale,
            in: screen
        )
        let mock = FluidSpatialLayout.preferredReadingSize(
            profile: FluidContentProfile(shape: .visualMock, estimatedBodyHeight: 520, hasActionBar: true, preferredViewport: CGSize(width: 780, height: 520)),
            scale: scale,
            in: screen
        )

        #expect(compact.width < wide.width)
        #expect(wide.width < mock.width)
        #expect(compact.height < mock.height)

        let withDrawer = FluidSpatialLayout.preferredReadingSize(
            profile: FluidContentProfile(shape: .compactBrief, estimatedBodyHeight: 110, hasActionBar: true, isChatDrawerOpen: true),
            scale: scale,
            in: screen
        )
        #expect(withDrawer.height > compact.height)

        let current = CGRect(x: 500, y: 500, width: compact.width, height: compact.height)
        let anchored = FluidSpatialLayout.resizeAnchoredTop(current: current, newSize: withDrawer, in: screen)
        #expect(anchored.maxY == current.maxY)
    }

    // MARK: - Pin / Keep-Open Post-Response Control

    @MainActor
    @Test("toggleKeepOpen preserves answered card open and archiveItem always clears & closes")
    func keepOpenAndArchiveControl() throws {
        let suiteName = "com.minibox.test.keepopen.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let storageURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suiteName).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let store = TickerStore(storageURL: storageURL)
        let config = TickerConfigStore(defaults: defaults)
        let controller = TickerHUDController(store: store, config: config, defaults: defaults)
        let item = try #require(store.post(text: "Aprovar PR #13?", source: "codex"))
        controller.open(item)

        #expect(!controller.isKeptOpen(item.id))
        controller.toggleKeepOpen(item.id)
        #expect(controller.isKeptOpen(item.id))

        controller.archiveItem(item)
        #expect(!controller.isKeptOpen(item.id))
        #expect(controller.state.selectedItemID == nil)
        #expect(store.activeItems.isEmpty)
    }

    @MainActor
    @Test("Protocol evolution: /api/v1/capabilities, X-MiniBox-Protocol-Generation header, one-shot minibox_update, and visual_review round-trip")
    func protocolEvolutionAndVisualReviewRoundTrip() throws {
        let suiteName = "com.minibox.test.protocol.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let storageURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suiteName).json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        let store = TickerStore(storageURL: storageURL)
        let config = TickerConfigStore(defaults: defaults)
        let handler = TickerMCPHandler(store: store, config: config)

        // 1. /api/v1/capabilities returns generation 2 + visual_mock_review + protocol header.
        let capResponse = handler.handle(TickerHTTPRequest(method: "GET", path: "/api/v1/capabilities"))
        #expect(capResponse.statusCode == 200)
        #expect(capResponse.extraHeaders["X-MiniBox-Protocol-Generation"] == "\(MiniBoxCapabilityRegistry.currentGeneration)")
        let capJSON = try #require(try JSONSerialization.jsonObject(with: capResponse.body) as? [String: Any])
        #expect(capJSON["protocol_generation"] as? Int == MiniBoxCapabilityRegistry.currentGeneration)

        // 2. First MCP tool call from an unseen session receives one-shot minibox_update delta.
        let postReqBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "ticker_post_interactive",
                "arguments": [
                    "text": "Validar novo layout do card (A vs B)",
                    "template": "visual_review",
                    "full_content": "Compare a variante A e B do card Obsidian e marque pins onde ajustar.\n" + radarPostContext,
                    "visual_mock": [
                        "viewport": ["width": 840, "height": 520],
                        "variants": [
                            ["id": "a", "label": "Variante A", "html": "<!doctype html><main><h2>A</h2></main>"],
                            ["id": "b", "label": "Variante B", "svg": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 200 100'><rect width='200' height='100'/></svg>"]
                        ]
                    ]
                ]
            ]
        ])
        let headers = ["mcp-session-id": "session-e2e-test"]
        let rpc1 = handler.handle(TickerHTTPRequest(method: "POST", path: "/mcp", headers: headers, body: postReqBody))
        #expect(rpc1.statusCode == 200)
        let rpc1Obj = try #require(try JSONSerialization.jsonObject(with: rpc1.body) as? [String: Any])
        let result1 = try #require(rpc1Obj["result"] as? [String: Any])
        let content1 = try #require((result1["content"] as? [[String: Any]])?.first?["text"] as? String)
        let payload1 = try #require(try JSONSerialization.jsonObject(with: Data(content1.utf8)) as? [String: Any])
        #expect(payload1["minibox_update"] != nil)
        let interactionID = try #require(payload1["interaction_id"] as? String)

        // 3. Second call from same session emits NO minibox_update (zero token spam).
        let listReqBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": ["name": "ticker_list", "arguments": [:]]
        ])
        let rpc2 = handler.handle(TickerHTTPRequest(method: "POST", path: "/mcp", headers: headers, body: listReqBody))
        let rpc2Obj = try #require(try JSONSerialization.jsonObject(with: rpc2.body) as? [String: Any])
        let result2 = try #require(rpc2Obj["result"] as? [String: Any])
        let content2 = try #require((result2["content"] as? [[String: Any]])?.first?["text"] as? String)
        let payload2 = try #require(try JSONSerialization.jsonObject(with: Data(content2.utf8)) as? [String: Any])
        #expect(payload2["minibox_update"] == nil)

        // 4. Visual mock stored on item + human pin response round-trips cleanly.
        let storedItem = try #require(store.item(interactionID: interactionID))
        #expect(storedItem.visual?.visualMock?.variants.count == 2)
        let pin = TickerParsedVisualPin(number: 1, variantID: "b", xPct: 0.42, yPct: 0.31, comment: "Aumentar contraste do CTA")
        let commit = TickerResponseBroker.shared.commitResponse(
            interactionID: interactionID,
            actionID: "request_changes",
            inputText: "Prefiro a B com esse ajuste",
            selectedVariantID: "b",
            visualPins: [pin],
            store: store
        )
        guard case .committed(let response) = commit else {
            Issue.record("Expected committed response")
            return
        }
        let dict = response.toDictionary()
        #expect(dict["selected_variant_id"] as? String == "b")
        let returnedPins = try #require(dict["visual_pins"] as? [[String: Any]])
        #expect(returnedPins.count == 1)
        #expect(returnedPins[0]["comment"] as? String == "Aumentar contraste do CTA")
    }
}
