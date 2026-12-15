import AppKit
import Foundation
import JavaScriptCore
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// W16N (2026-12-15), the two gaps W16J left in the Chat's large viewer:
/// 1. "Perguntar sobre isto" did not work on a diagram there (the panel never got the Chat's ask), and a diagram's
///    Mermaid could be copied but not read. Every kind now gets the ask through the same items, and a diagram has
///    "Ver código" beside its copy.
/// 2. A pinch inside a page updated the percent through the page's rounded report: percent and page drifted by about 1%.
///    The viewer's level is now the one zoom; the page applies it exactly and reports exactly what it applied.
@MainActor @Suite("Chat viewer: ask about a visual, see its code, one page zoom")
struct ChatViewerAskAndZoomTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func code(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.contains("///") }
            .joined(separator: "\n")
    }

    static let flowSource = "flowchart LR\n  A[Calibrar os pneus] --> B[Subir a serra]\n  B --> C[Café na padaria]"
    static let flow = "```mermaid\n\(flowSource)\n```"
    static let pie = "```mermaid\npie title Voltas por dia\n  \"Sábado\" : 3\n  \"Domingo\" : 5\n```"
    static let html = "```html\n<!doctype html><html><body><h1>Trilhas da serra</h1></body></html>\n```"
    static let svg = "```svg\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"10\"><rect width=\"20\" height=\"10\"/></svg>\n```"

    private func conversation(_ markdown: String, picture: Bool = false) -> PrismCardSession {
        let session = ChatCoordinator.blank()
        if picture {
            session.updateIngestedSource(IngestedText(text: "", sourceAppName: "SnapShot", method: "Imagem",
                                                      imagePNGData: ChatW16JRenderTests.cyclistPNG(),
                                                      imagePixelSize: CGSize(width: 640, height: 400)))
        }
        session.turns = [PrismConversationTurn(prompt: "Desenhe a volta", markdown: markdown, isRunning: false, tier: .quickSummary)]
        return session
    }

    // MARK: Gap 1: ask

    @Test("Every kind the Chat opens in the viewer carries a question about itself, the diagram included")
    func everyKindHasAQuestion() {
        let session = conversation("Veja:\n\n\(Self.flow)\n\n\(Self.pie)\n\n\(Self.html)\n\n\(Self.svg)", picture: true)
        let items = ChatVisualViewer.items(session: session, sourceTitle: "Captura da serra", ask: { _ in })
        #expect(items.map(\.kind) == [.image, .diagram, .diagram, .page, .page])
        for item in items {
            let question = item.question ?? ""
            #expect(question.hasPrefix("Explique ") && question.count > 30, "\(item.badge): \(question)")
        }
        #expect(items[0].question?.contains("a imagem “Captura da serra”") == true)
        #expect(items[1].question?.contains("o diagrama") == true)
        #expect(items[2].question?.contains("o gráfico") == true)
        #expect(items[3].question?.contains("a página") == true)
    }

    @Test("Perguntar sobre isto sends the item's question to the same conversation once, and closes the viewer")
    func askSendsAndCloses() throws {
        var sent: [String] = []
        let session = conversation(Self.flow)
        let viewer = MiniBoxVisualViewer()
        let items = ChatVisualViewer.items(session: session, sourceTitle: "Captura", ask: { viewer.ask($0) })
        viewer.load(items: items, index: 0, ask: { sent.append($0) })
        let question = try #require(viewer.session?.question)
        #expect(viewer.session?.item?.kind == .diagram)
        viewer.ask(question)
        #expect(sent == [question], "one question, the diagram's, in the conversation")
        #expect(viewer.session == nil && !viewer.isOpen, "the viewer closes so the answer is in sight")
        // Closed: nothing more is sent.
        viewer.ask("de novo")
        #expect(sent.count == 1)
    }

    @Test("Without the conversation's ask the bar has no Perguntar sobre isto")
    func noAskNoButton() {
        let items = ChatVisualViewer.items(session: conversation(Self.flow), sourceTitle: "Captura")
        let session = MiniBoxViewerSession(items: items, index: 0)
        #expect(session.question == nil)
        #expect(MiniBoxViewerSession(items: items, index: 0, ask: { _ in }).question != nil)
    }

    @Test("The Chat opens the viewer with its ask, and a question from the viewer focuses the composer")
    func chatPassesItsAsk() throws {
        let artifacts = try code("Sources/PrismTool/ChatArtifacts.swift") + (try code("Sources/PrismTool/ChatVisualViewer.swift"))
        let open = artifacts.components(separatedBy: "func openVisual(_ id: String) {").last ?? ""
        #expect(open.prefix(400).contains("ask: { question in askAboutVisual(question) }"))
        let askAbout = artifacts.components(separatedBy: "func askAboutVisual(_ question: String) {").last ?? ""
        #expect(askAbout.prefix(200).contains("askChat(question)") && askAbout.prefix(200).contains("scheduleCommandFocus()"))
        // A diagram's own "Explicar este ponto" reads the same ask from the item's environment.
        #expect(artifacts.contains(".environment(\\.prismAsk, ask)"))
        // The thread and the viewer send through the one askChat.
        let chat = try code("Sources/PrismTool/ChatView.swift")
        #expect(chat.contains(".environment(\\.prismAsk) { question in askChat(question) }"))
        #expect(chat.components(separatedBy: "session.run(tier: .quickSummary, instruction: question").count == 2)
    }

    // MARK: Gap 1: Ver código

    @Test("A diagram has Ver código beside its copy; a page keeps its own Preview / Código")
    func diagramCode() {
        let items = ChatVisualViewer.items(session: conversation("\(Self.flow)\n\n\(Self.html)"), sourceTitle: "Captura")
        let diagram = items[0], page = items[1]
        #expect(diagram.code?.contains("A[Calibrar os pneus] --> B[Subir a serra]") == true)
        #expect(diagram.actions.map(\.id) == ["copy-source"], "the copy sits right after Ver código in the bar")
        #expect(page.code == nil && page.actions.map(\.id) == ["copy-source"])

        let session = MiniBoxViewerSession(items: items, index: 0, ask: { _ in })
        #expect(!session.showsCode)
        session.showsCode = true
        _ = session.step(1)
        #expect(!session.showsCode, "another visual opens on its drawing")
        _ = session.step(-1)
        #expect(!session.showsCode)
    }

    @Test("The viewer's new icons have names on hover, and the diagram has one copy on screen")
    func toolsHaveTooltips() throws {
        let page = try code("Sources/MiniBoxCore/MiniBoxVisualViewerItems.swift")
        #expect(MiniBoxViewerPage.showCodeTitle == "Ver código" && MiniBoxViewerPage.askTitle == "Perguntar sobre isto")
        // Both go through `tool`, which always names its icon with .miniBoxIconLabel.
        #expect(page.contains("tool(shows ? Self.hideCodeTitle : Self.showCodeTitle, Self.codeSymbol, active: shows)"))
        #expect(page.contains("tool(Self.askTitle, Self.askSymbol)"))
        let tool = page.components(separatedBy: "private func tool(").last ?? ""
        #expect(tool.contains(".miniBoxIconLabel(name: title"))
        // The source reads as text: monospaced and selectable.
        let codeView = page.components(separatedBy: "struct MiniBoxViewerCode").last ?? ""
        #expect(codeView.contains("design: .monospaced") && codeView.contains(".textSelection(.enabled)"))
        // In the viewer the diagram's dock drops its own "Copiar Mermaid": the bar has the copy.
        let diagram = try code("Sources/MiniBoxCore/MiniBoxDiagramView.swift")
        #expect(diagram.contains("if zoom == nil {\n            actions.append(.init(id: \"source\""))
        #expect(!diagram.contains("Label(\"Explicar este ponto\""), "no round pill with an icon and words")
    }

    // MARK: Gap 2: one page zoom

    /// The page's real zoom script in JavaScriptCore, with the few DOM pieces it touches. Animation frames run at once.
    final class Page {
        let context = JSContext()!
        var reports: [Double] = []

        init() throws {
            let post: @convention(block) (Double) -> Void = { [weak self] in self?.reports.append($0) }
            context.setObject(post, forKeyedSubscript: "__post" as NSString)
            context.evaluateScript("""
            var window = this; var innerWidth = 1000, innerHeight = 700; var __listeners = {};
            var __scene = { style: {}, clientWidth: 800, clientHeight: 600, querySelector: function () { return null; } };
            var __surface = { addEventListener: function (name, f) { __listeners[name] = f; }, setPointerCapture: function () {} };
            var document = { getElementById: function (id) { return id === 'surface' ? __surface : __scene; } };
            function requestAnimationFrame(f) { f(0); return 0; }
            window.webkit = { messageHandlers: { prismScale: { postMessage: function (v) { __post(v); } } } };
            """)
            context.evaluateScript(PrismVisualCanvasView.zoomScript)
            if let error = context.exception { throw PageError.script(error.toString()) }
        }

        enum PageError: Error { case script(String) }

        /// A trackpad pinch inside the page, as WebKit sends it.
        func pinch(_ scale: Double) {
            context.evaluateScript("""
            __listeners.gesturestart({ preventDefault: function () {} });
            __listeners.gesturechange({ scale: \(scale), clientX: 620, clientY: 300, preventDefault: function () {} });
            """)
        }

        func run(_ script: String) { context.evaluateScript(script) }

        /// The scale the page draws, read from the transform it applied.
        var applied: Double {
            let transform = context.evaluateScript("__scene.style.transform")?.toString() ?? ""
            guard let range = transform.range(of: "scale(") else { return 1 }
            return Double(transform[range.upperBound...].prefix { $0 != ")" }) ?? -1
        }
    }

    /// What `PrismVisualCanvasView` does between the page and the viewer: each report becomes the level, and a level
    /// the page does not show yet goes to the page as is.
    private func sync(_ page: Page, _ zoom: MiniBoxViewerStepZoom) {
        for _ in 0..<4 {
            while !page.reports.isEmpty { zoom.contentApplied(CGFloat(page.reports.removeFirst())) }
            guard let level = zoom.pendingLevel else { return }
            page.run(PrismVisualCanvasView.zoomScript(to: level))
        }
    }

    @Test("Pinch 1.07, ⌘+, pinch 0.93, ⌘−, button +: the percent is the page's zoom after every step")
    func mixedSequenceKeepsOneZoom() throws {
        let page = try Page()
        let zoom = MiniBoxViewerStepZoom()
        let viewer = MiniBoxVisualViewer()
        viewer.load(items: ChatVisualViewer.items(session: conversation(Self.svg), sourceTitle: "Captura"), index: 0)
        let session = try #require(viewer.session)
        #expect(session.item?.kind == .page && session.item?.pointer == .content, "a page keeps its own pinch")

        let steps: [(String, () -> Void, Double)] = [
            ("pinça 1,07", { page.pinch(1.07) }, 1.07),
            ("⌘+", { zoom.stepIn() }, 1.25),
            ("pinça 0,93", { page.pinch(0.93) }, 1.25 * 0.93),
            ("⌘−", { zoom.stepOut() }, 1),
            ("botão +", { zoom.stepIn() }, 1.25),
            ("pinça 1,096", { page.pinch(1.096) }, 1.25 * 1.096),
            ("⌘0", { zoom.fitToScreen() }, 1),
            ("pinça 1,495", { page.pinch(1.495) }, 1.495),
            ("⌘+ depois de 149,5%: a próxima parada é 150%", { zoom.stepIn() }, 1.5),
        ]
        for (name, step, expected) in steps {
            step()
            sync(page, zoom)
            let applied = page.applied
            #expect(abs(applied - expected) < 1e-9, "\(name): the page applies \(applied), expected \(expected)")
            #expect(zoom.percentLabel == "\(Int((applied * 100).rounded()))%", "\(name): shows \(zoom.percentLabel), applies \(applied)")
            #expect(Double(zoom.level) == applied, "\(name): one number, the level is the page's scale")
            #expect(zoom.pendingLevel == nil, "\(name): nothing left to apply")
        }
        // After the first five steps of the brief the page is at 137% with a final pinch 1.096.
        #expect(Int((1.25 * 1.096 * 100).rounded()) == 137)
    }

    @Test("The page reports exact scales and is set by the level, never by a step relative to a rounded percent")
    func pageReportsExactly() throws {
        let page = try Page()
        page.pinch(1.0123)
        #expect(page.reports.last == 1.0123, "no rounding on the way back")
        page.run(PrismVisualCanvasView.zoomScript(to: 1.37))
        #expect(page.applied == 1.37 && page.reports.last == 1.37)
        page.run(PrismVisualCanvasView.zoomScript(to: 20))
        #expect(page.applied == 8, "the page clamps like the viewer: 25% to 800%")
        let script = try code("Sources/PrismTool/PrismVisualCanvasView.swift")
        #expect(!script.contains("Math.round(scale * 100)"))
        #expect(!script.contains("abs(viewerZoom.level * 100"))
    }

    @Test("The step zoom follows what its content applied, clamped, and knows what is still to apply")
    func stepZoomAppliedLevel() {
        let zoom = MiniBoxViewerStepZoom()
        #expect(zoom.pendingLevel == nil && zoom.appliedLevel == 1)
        zoom.stepIn()
        #expect(zoom.pendingLevel == 1.25)
        zoom.contentApplied(1.25)
        #expect(zoom.pendingLevel == nil)
        zoom.contentApplied(1.3333)
        #expect(zoom.level == 1.3333 && zoom.percentLabel == "133%" && zoom.pendingLevel == nil)
        zoom.contentApplied(40)
        #expect(zoom.level == 8 && zoom.appliedLevel == 8)
    }
}
