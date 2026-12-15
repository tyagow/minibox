import AppKit
import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// W16J (2026-12-15): "when visuals and images come, I want full screen, I can't zoom, everything is tiny". Every Chat
/// visual has exactly one "Expandir", the Radar's, and it opens the Radar's large viewer with zoom. Esc closes the viewer
/// before anything else in the Chat.
@MainActor @Suite("Chat: one Expandir and one viewer for every visual")
struct ChatVisualViewerTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The code of a file without its comment lines.
    private func code(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.contains("///") }
            .joined(separator: "\n")
    }

    private func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

    static let pie = "```mermaid\npie title Gastos do mês\n  \"Casa\" : 40\n  \"Comida\" : 25\n  \"Bicicleta\" : 20\n```"
    static let flow = "```mermaid\nflowchart LR\n  A[Pedido feito] --> B[Pago]\n  B --> C[Entregue]\n```"
    static let sequence = "```mermaid\nsequenceDiagram\n  Ana->>Bia: Oi\n  Bia-->>Ana: Olá\n```"
    static let html = "```html\n<!doctype html><html><body><h1>Voltas da semana</h1></body></html>\n```"
    static let svg = "```svg\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"10\"><rect width=\"20\" height=\"10\"/></svg>\n```"

    static func picture() -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let image = NSImage(size: NSSize(width: 640, height: 400))
        image.addRepresentation(rep)
        return image
    }

    // MARK: One control

    @Test("Each visual surface draws the one Expandir exactly once, and no other control is called Expandir")
    func oneExpandControlPerSurface() throws {
        // Surface of each kind: chart and diagram (native), Mermaid the app cannot draw, HTML and SVG (page), the
        // conversation's picture (SnapShot, pasted, attached), and the Radar's option.
        let surfaces: [(file: String, kinds: String)] = [
            ("Sources/MiniBoxCore/MiniBoxDiagramView.swift", "gráfico, diagrama"),
            ("Sources/PrismTool/PrismVisualCanvasView.swift", "página HTML, SVG, Mermaid desenhado como página"),
            ("Sources/PrismTool/ChatTurns.swift", "imagem da conversa"),
            ("Sources/MiniBoxCore/MiniBoxVisualMockSandbox.swift", "visual do Radar"),
        ]
        for surface in surfaces {
            let text = try code(surface.file)
            #expect(count("MiniBoxExpandButton", in: text) == 1, "\(surface.file) (\(surface.kinds)) must draw one MiniBoxExpandButton")
            #expect(count("\"Expandir\"", in: text) == 0, "\(surface.file) has a second control named Expandir")
            #expect(!text.contains("isSourceExpanded"), "\(surface.file) still opens the old in-window picture")
        }
        // The Chat's other files open text on the stage under another name.
        for file in ["Sources/PrismTool/SelectableMarkdownView.swift", "Sources/PrismTool/ChatArtifacts.swift",
                     "Sources/PrismTool/ChatView.swift", "Sources/PrismTool/ChatComposer.swift"] {
            let text = try code(file)
            #expect(count("\"Expandir\"", in: text) == 0, "\(file) names a control Expandir")
            #expect(!text.contains("ChatImageStage"), "\(file) keeps the old picture stage")
        }
        let button = try code("Sources/MiniBoxCore/MiniBoxVisualViewerItems.swift")
        #expect(button.contains(".miniBoxIconLabel(name: Self.tooltip, shortcut: \"duplo clique\""))
        #expect(MiniBoxExpandButton.tooltip == "Expandir · tela cheia")
    }

    @Test("Every visual kind of an answer becomes one viewer item, on the right surface")
    func everyKindIsOneItem() {
        let cases: [(markdown: String, kind: MiniBoxViewerItem.Kind, badge: String, pointer: MiniBoxViewerItem.Pointer)] = [
            (Self.pie, .diagram, "Gráfico", .zoomOnly),
            (Self.flow, .diagram, "Diagrama", .zoomOnly),
            (Self.html, .page, "Página", .content),
            (Self.svg, .page, "SVG", .content),
        ]
        for item in cases {
            let session = ChatCoordinator.blank()
            session.turns = [PrismConversationTurn(prompt: "Mostre", markdown: "Veja:\n\n" + item.markdown, isRunning: false, tier: .quickSummary)]
            let items = ChatVisualViewer.items(session: session, sourceTitle: "Captura")
            #expect(items.count == 1, "\(item.badge): \(items.map(\.badge))")
            #expect(items.first?.kind == item.kind && items.first?.badge == item.badge && items.first?.pointer == item.pointer,
                    "\(item.badge): \(String(describing: items.first?.kind)) \(String(describing: items.first?.badge))")
        }
        // Mermaid the app cannot draw natively still opens, as a page.
        let session = ChatCoordinator.blank()
        session.turns = [PrismConversationTurn(prompt: "Mostre", markdown: Self.sequence, isRunning: false, tier: .quickSummary)]
        let items = ChatVisualViewer.items(session: session, sourceTitle: "Captura")
        #expect(items.count == 1 && (items.first?.kind == .diagram || items.first?.kind == .page))
    }

    // MARK: The viewer

    @Test("The viewer opens on the visual that was expanded, with the picture first and ← → through the rest")
    func viewerOpensTheRightVisual() throws {
        let session = ChatCoordinator.blank()
        session.updateIngestedSource(IngestedText(text: "", sourceAppName: "SnapShot", method: "Imagem",
                                                  imagePNGData: Self.picture().tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
                                                      .representation(using: .png, properties: [:]),
                                                  imagePixelSize: CGSize(width: 640, height: 400)))
        let turn = PrismConversationTurn(prompt: "Desenhe", markdown: "Antes:\n\n\(Self.flow)\n\nE a página:\n\n\(Self.html)",
                                         isRunning: false, tier: .quickSummary)
        session.turns = [turn]
        let items = ChatVisualViewer.items(session: session, sourceTitle: "Captura do SnapShot")
        #expect(items.map(\.kind) == [.image, .diagram, .page])
        #expect(items.first?.id == ChatVisualViewer.sourceImageID && items.first?.title == "Captura do SnapShot")

        // The segment index of the page is the one its Expandir passes.
        let pageIndex = try #require(turn.segments.firstIndex { if case .visual(.html) = $0 { true } else { false } })
        let pageID = ChatVisualViewer.itemID(.init(turn: turn.id, index: pageIndex))
        #expect(items.firstIndex { $0.id == pageID } == 2)

        let viewer = MiniBoxVisualViewer()
        viewer.load(items: items, index: 2)
        #expect(viewer.session?.item?.id == pageID)
        #expect(viewer.activeZoom is MiniBoxViewerStepZoom)
        viewer.perform(.previousVariant)
        #expect(viewer.session?.item?.kind == .diagram)
        // The zoom keys drive the item on screen; another item starts at its own fit.
        viewer.perform(.zoomIn)
        #expect((viewer.activeZoom as? MiniBoxViewerStepZoom)?.level == 1.25)
        viewer.perform(.previousVariant)
        #expect(viewer.session?.item?.kind == .image)
        #expect(viewer.activeZoom is MiniBoxVisualZoomModel && viewer.activeZoom.isFit)
        viewer.perform(.previousVariant)
        #expect(viewer.session?.index == 0, "← stops at the first visual")
        // An unknown id opens nothing.
        #expect(!ChatVisualViewer.open("nada", session: session, sourceTitle: "x", scale: MiniBoxScaleMetrics(text: 1, density: .balanced),
                                       from: nil, viewer: viewer))
    }

    @Test("A Chat visual leaves A–D to its content, and ← → to a lone diagram's walk")
    func keysOfChatVisuals() {
        #expect(!MiniBoxVisualViewer.sessionTakes(.variant(0), itemCount: 3))
        #expect(MiniBoxVisualViewer.sessionTakes(.nextVariant, itemCount: 2))
        #expect(!MiniBoxVisualViewer.sessionTakes(.nextVariant, itemCount: 1))
        #expect(MiniBoxVisualViewer.sessionTakes(.close, itemCount: 1) && MiniBoxVisualViewer.sessionTakes(.zoomIn, itemCount: 1))
    }

    @Test("A diagram's zoom steps from the fit, 25% to 800%, and the % button toggles fit and 200%")
    func stepZoom() {
        let zoom = MiniBoxViewerStepZoom()
        #expect(zoom.isFit && zoom.percentLabel == "100%")
        zoom.stepIn()
        #expect(zoom.level == 1.25)
        zoom.fitToScreen()
        zoom.actualSize()
        #expect(zoom.level == 2)
        zoom.actualSize()
        #expect(zoom.isFit)
        for _ in 0..<20 { zoom.stepOut() }
        #expect(zoom.level == 0.25 && !zoom.canZoomOut)
        zoom.pinch(by: 100, at: nil)
        #expect(zoom.level == 8 && !zoom.canZoomIn)
    }

    // MARK: Esc

    @Test("Esc in the Chat closes an open viewer first and nothing else sees it")
    func escapeClosesTheViewerFirst() {
        var open = true
        var closed = 0
        let viewer = ChatEscapeOrder.Viewer(isOpen: { open }, close: { closed += 1; open = false })
        #expect(ChatEscapeOrder.closeViewer(keyCode: 53, viewer: viewer))
        #expect(closed == 1 && !open)
        // Closed: Esc goes on to the Chat's own order (model list, search, commands, drawer, stage).
        #expect(!ChatEscapeOrder.closeViewer(keyCode: 53, viewer: viewer))
        open = true
        #expect(!ChatEscapeOrder.closeViewer(keyCode: 36, viewer: viewer), "Return is not Esc")
        #expect(closed == 1)
        // The Chat's key handler asks the order before anything else.
        let composer = (try? code("Sources/PrismTool/ChatComposer.swift")) ?? ""
        let handler = composer.components(separatedBy: "func handleKey(_ event: NSEvent) -> Bool {").last ?? ""
        let order = handler.range(of: "ChatEscapeOrder.closeViewer").map { handler.distance(from: handler.startIndex, to: $0.lowerBound) } ?? .max
        let models = handler.range(of: "showModelSwitcherPopover").map { handler.distance(from: handler.startIndex, to: $0.lowerBound) } ?? -1
        #expect(order < models, "the viewer's Esc must come before the model list's")
    }

    // MARK: Size in the thread

    @Test("The picture reads at the column's full width, up to its reading height")
    func pictureWidth() {
        // A wide capture fills a 720 pt column; a 16:10 one takes 640 of it; a tall one stops at 400 pt high.
        let height = ChatStyle.Thread.pictureHeight
        #expect(height == 400)
        #expect(ChatView.inlinePictureWidth(pixels: CGSize(width: 2880, height: 1000), column: 720, maxHeight: height) == 720)
        #expect(ChatView.inlinePictureWidth(pixels: CGSize(width: 640, height: 400), column: 720, maxHeight: height) == 640)
        #expect(ChatView.inlinePictureWidth(pixels: CGSize(width: 400, height: 800), column: 488, maxHeight: height) == 200)
        #expect(ChatView.inlinePictureWidth(pixels: .zero, column: 488, maxHeight: height) == 488)
    }
}
