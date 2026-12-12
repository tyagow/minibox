import AppKit
import MiniBoxCore
@testable import PrismTool
import SwiftUI
import Testing
import WebKit

@MainActor
struct PrismStageAndScrollTests {
    @Test func modelSwitcherRanksTiersHarnessesAndModels() {
        typealias Search = PrismModelSwitcherSearch
        let rows: [Search.Row] = [
            .init(backend: .openRouter, model: .init(id: "deepseek/deepseek-r1")),
            .init(backend: .openRouter, model: .init(id: "anthropic/claude-haiku-4.5")),
            .init(tier: .fast), .init(tier: .deep),
            .init(backend: .codexCLI, model: .init(id: "gpt-6-luna")),
            .init(backend: .piCLI, model: .init(id: "default")),
            .init(backend: .claudeCLI, model: .init(id: "claude-opus-5-5")),
            .init(backend: .anthropic, model: .init(id: "claude-opus-4-6"))
        ]
        #expect(Search.filter(rows, query: "  ").map(\.id) == rows.map(\.id))
        #expect(Search.filter(rows, query: " Deep ").first?.tier == .deep)
        #expect(Search.filter(rows, query: "qwen").compactMap(\.tier) == [.fast, .deep])
        #expect(Search.filter(rows, query: "codex").map(\.backend) == [.codexCLI])
        #expect(Search.filter(rows, query: "pi").map(\.backend) == [.piCLI])
        #expect(Search.filter(rows, query: "opus").map(\.backend) == [.claudeCLI, .anthropic])
        #expect(Search.filter(rows, query: "opus", category: .cloud).map(\.backend) == [.anthropic])
        #expect(Search.filter(rows, query: "deep", category: .local).map(\.tier) == [.deep])
        #expect(Search.filter(rows, query: "qwen", category: .cli).isEmpty)
    }

    @Test func stickyFollowSeparatesReaderIntentFromDocumentGrowth() {
        var follow = PrismScrollFollow()
        follow.observe(distance: 180)
        #expect(follow.shouldFollow(enabled: true))
        follow.observe(distance: 12, movementTowardEnd: -12)
        follow.observe(distance: 220)
        #expect(!follow.shouldFollow(enabled: true))
        follow.observe(distance: 47, movementTowardEnd: 173)
        #expect(follow.shouldFollow(enabled: true))
        follow.observe(distance: 120, movementTowardEnd: -73)
        follow.resume()
        #expect(follow.shouldFollow(enabled: true))
        #expect(!follow.shouldFollow(enabled: false))
    }

    @Test func orbitRendersVisualAtBothSizes() async throws {
        _ = NSApplication.shared
        let turn = PrismConversationTurn(stored: PrismStoredTurn(
            prompt: "Show", markdown: "<svg viewBox='0 0 80 40'><circle r='20'/></svg>", tier: .quickSummary
        ))
        let session = PrismCardSession(ingested: IngestedText(text: "Sample", sourceAppName: "Tests", method: "Selection"))
        session.turns = [turn]
        let model = PrismStageModel(session: session, speechEngine: SpeechEngine(), layoutMode: .orbit,
                                    soundEnabled: false, showConnectors: false, autoNarrate: false,
                                    isLocked: false, reduceMotion: true)
        model.assistantTurnIDs = [turn.id]
        model.assistantCursor = 0
        model.assistantView = .preferred(for: turn)
        #expect(model.assistantView == .visual)
        #expect(PrismStageModel.AssistantView.preferred(for: .init(prompt: "Diagram", tier: .visualCanvas)) == .visual)
        let host = NSHostingView(rootView: PrismStageAssistantDrawer(model: model))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 480, height: 232)
        host.layoutSubtreeIfNeeded()
        let canvas = try #require(find(WKWebView.self, in: host))
        #expect(canvas.frame.height > 100 && canvas.frame.height < 180)
        host.frame.size = CGSize(width: 708, height: 572)
        host.layoutSubtreeIfNeeded()
        #expect(canvas.frame.height > 460)
        let display = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        let dock = CGRect(x: -1000, y: 20, width: 580, height: 340)
        let theater = PrismStageMetrics.visualDockFrame(dock, in: display, theater: true, manualSize: nil, moved: true)
        #expect(theater.origin == dock.origin && display.contains(theater) && theater.width >= 680)
        let html = PrismVisualCanvasView.wrappedHTML(for: .mermaid("graph LR; A-->B"))
        #expect(html.contains("#161a24") && html.contains("#7c8cff"))
        for _ in 0..<150 where canvas.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let zoom = try await canvas.evaluateJavaScript("[window.prismZoom(1.25), window.prismZoom(0)]", contentWorld: .defaultClient)
        #expect(zoom as? [Double] == [1.25, 1])
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let child = view as? T { return child }
        for subview in view.subviews {
            if let child = find(type, in: subview) { return child }
        }
        return nil
    }
}
