import AppKit
import MiniBoxCore
import SwiftUI

/// The Chat's visuals in the one large viewer, the same as the Radar's (W16J, 2026-12-15). Every picture, chart,
/// diagram, page and SVG of a conversation has one "Expandir" (`MiniBoxExpandButton`) and opens here at the whole
/// screen with zoom. Code, tables and a long answer are text: they keep the stage over the Chat (`ChatStage`).
@MainActor
enum ChatVisualViewer {
    /// The picture the conversation reads (a SnapShot capture, a pasted or attached image).
    static let sourceImageID = "chat.source-image"

    static func itemID(_ id: PrismChatArtifact.ID) -> String {
        "chat.\(id.turn.uuidString).\(id.inPrompt ? "prompt" : "answer").\(id.index)"
    }

    /// Every visual of the conversation in reading order: its picture first, then each drawing or page of each turn.
    /// `ask` reaches every item the same way (W16N): the bar's "Perguntar sobre isto" sends the item's `question`, and a
    /// diagram's "Explicar este ponto" reads it from the environment, as it does in the thread.
    static func items(session: PrismCardSession, sourceTitle: String,
                      ask: (@MainActor (String) -> Void)? = nil) -> [MiniBoxViewerItem] {
        var items: [MiniBoxViewerItem] = []
        if let data = session.ingested.imagePNGData, let image = NSImage(data: data) {
            items.append(.image(image, id: sourceImageID, title: sourceTitle, accent: prismAccent,
                                question: question(badge: "Imagem", title: sourceTitle)))
        }
        for artifact in PrismChatArtifact.extract(session.turns) where !artifact.isDocument {
            guard case .visual(let visual)? = artifact.segments.first else { continue }
            items.append(item(visual, id: itemID(artifact.id), title: artifact.title, badge: badge(visual, fallback: artifact.badge),
                              ask: ask))
        }
        return items
    }

    /// A native diagram zooms by laying itself out larger and scrolls when it passes the screen; a page or SVG keeps
    /// its own pinch and scroll, and the viewer's − % + set its zoom. A diagram's Mermaid opens with "Ver código" beside
    /// its copy; a page has its own Preview / Código inside.
    static func item(_ visual: PrismVisualArtifact, id: String, title: String, badge: String,
                     ask: (@MainActor (String) -> Void)? = nil) -> MiniBoxViewerItem {
        let isNative = isNativeDiagram(visual)
        let copy = MiniBoxViewerAction(id: "copy-source", symbol: "doc.on.doc", title: "Copiar o código") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(visual.rawSource, forType: .string)
            ToastHUD.shared.show(title: PrismVisualCanvasView.copySourceToastTitle(for: visual), symbolName: "doc.on.clipboard",
                                 accent: prismAccent)
        }
        return MiniBoxViewerItem(
            id: id, kind: isNative ? .diagram : .page, title: title, badge: badge, pointer: isNative ? .zoomOnly : .content,
            actions: [copy], question: question(badge: badge, title: title), code: isNative ? visual.rawSource : nil,
            makeZoom: { MiniBoxViewerStepZoom() },
            content: { zoom in
                AnyView(PrismInlineVisual(artifact: visual, isRunning: false, isHealing: false, onMermaidError: nil,
                                          inStudio: true, viewerZoom: zoom as? MiniBoxViewerStepZoom)
                    .padding(MiniBoxTheme.Space.s3)
                    .environment(\.prismAsk, ask))
            })
    }

    /// The question "Perguntar sobre isto" sends about a visual, named the way the bar names it.
    static func question(badge: String, title: String) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let about: String
        switch badge {
        case "Imagem": about = "a imagem"
        case "Página": about = "a página"
        case "Gráfico": about = "o gráfico"
        case "Diagrama": about = "o diagrama"
        default: about = "o visual"
        }
        let subject = name.isEmpty ? about : "\(about) “\(name)”"
        return "Explique \(subject): o que mostra e o que merece atenção, em poucas frases."
    }

    static func isNativeDiagram(_ visual: PrismVisualArtifact) -> Bool {
        if case .mermaid(let source) = visual { return MiniBoxDiagram(mermaid: source) != nil }
        return false
    }

    /// A Mermaid pie is a chart for the reader, not a diagram.
    static func badge(_ visual: PrismVisualArtifact, fallback: String) -> String {
        if case .mermaid(let source) = visual,
           source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("pie") { return "Gráfico" }
        return fallback
    }

    /// Opens the viewer on `id`, with the conversation's other visuals one ← → away. False when `id` is not a visual.
    @discardableResult
    /// `ask` is the conversation's: a question about the visual goes there, the viewer closes, and the field focuses.
    static func open(_ id: String, session: PrismCardSession, sourceTitle: String, scale: MiniBoxScaleMetrics,
                     from window: NSWindow?, viewer: MiniBoxVisualViewer = .shared,
                     ask: (@MainActor (String) -> Void)? = nil) -> Bool {
        var viewerAsk: (@MainActor (String) -> Void)?
        if ask != nil {
            viewerAsk = { [weak viewer] question in
                guard let viewer else { return }
                viewer.ask(question)
            }
        }
        let items = items(session: session, sourceTitle: sourceTitle, ask: viewerAsk)
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        viewer.present(items: items, index: index, accent: prismAccent, scale: scale, from: window, ask: ask)
        return true
    }
}

/// Esc in the Chat (W16J), in the order of the Radar's (W16I): an open viewer closes first and nothing else sees the key.
/// Then the Chat's own order: the model list, the search, the commands, the drawer, the stage.
@MainActor
enum ChatEscapeOrder {
    /// The large viewer, as the order sees it. Tests give their own.
    struct Viewer {
        var isOpen: @MainActor () -> Bool
        var close: @MainActor () -> Void

        static var shared: Viewer {
            Viewer(isOpen: { MiniBoxVisualViewer.shared.isOpen }, close: { MiniBoxVisualViewer.shared.close() })
        }
    }

    static let escapeKeyCode: UInt16 = 53

    /// True when the viewer used the key.
    static func closeViewer(keyCode: UInt16, viewer: Viewer = .shared) -> Bool {
        guard keyCode == escapeKeyCode, viewer.isOpen() else { return false }
        viewer.close()
        return true
    }
}

extension ChatView {
    /// The widest a picture reads in the thread: the whole column, unless its height would pass `maxHeight`.
    nonisolated static func inlinePictureWidth(pixels: CGSize, column: CGFloat, maxHeight: CGFloat) -> CGFloat {
        guard pixels.width > 0, pixels.height > 0, column > 0 else { return column }
        return min(column, maxHeight * pixels.width / pixels.height)
    }

    /// The one "Expandir" of a visual: the viewer at the whole screen. Its "Perguntar sobre isto" asks this conversation.
    func openVisual(_ id: String) {
        ChatVisualViewer.open(id, session: session, sourceTitle: sourceLabel, scale: metrics, from: window.host,
                              ask: { question in askAboutVisual(question) })
    }

    /// A question from the viewer: the same send as a diagram's "Explicar este ponto" in the thread, then the field
    /// takes the keyboard so a follow-up can be typed at once.
    func askAboutVisual(_ question: String) {
        askChat(question)
        scheduleCommandFocus()
    }

    /// A segment's open button: a visual goes to the viewer, code and tables to the stage over the Chat.
    func openSegment(_ turn: PrismConversationTurn, index: Int, inPrompt: Bool = false) {
        let segments = inPrompt ? turn.promptSegments : turn.segments
        let id = PrismChatArtifact.ID(turn: turn.id, index: index, inPrompt: inPrompt)
        if segments.indices.contains(index), case .visual = segments[index] {
            openVisual(ChatVisualViewer.itemID(id))
        } else {
            session.studioID = id
        }
    }
}
