import AppKit
import MiniBoxCore
import SwiftUI

struct PrismChatArtifact: Identifiable {
    struct ID: Hashable {
        let turn: UUID
        let index: Int
        var inPrompt = false

        /// The whole answer, as a page.
        static func document(_ turn: UUID) -> ID { ID(turn: turn, index: -1) }
    }
    let id: ID
    let title: String
    let segments: [PrismMarkdownSegment]
    let markdown: String

    var isDocument: Bool { id.index < 0 }

    static func isLong(_ turn: PrismConversationTurn) -> Bool { turn.markdown.count > 1_600 }

    static func extract(_ turns: [PrismConversationTurn]) -> [Self] {
        turns.flatMap { turn -> [Self] in
            let prompt = collect(turn.promptSegments, turn: turn.id, title: "Sua mensagem", inPrompt: true)
            let title = turn.promptSegments.count == 1 && prompt.isEmpty ? (turn.displayPrompt ?? turn.prompt) : nil
            let document = !turn.isRunning && isLong(turn)
                ? [Self(id: .document(turn.id), title: title ?? "Resposta completa", segments: turn.segments, markdown: turn.markdown)] : []
            return prompt + document + collect(turn.segments, turn: turn.id, title: title ?? "Resposta", inPrompt: false)
        }
    }

    private static func collect(_ segments: [PrismMarkdownSegment], turn: UUID, title: String, inPrompt: Bool) -> [Self] {
        var title = title
        return segments.enumerated().compactMap { index, segment in
            switch segment {
            case .prose(let text):
                if let heading = text.split(separator: "\n").last(where: { $0.hasPrefix("#") }) {
                    title = String(heading.drop(while: { $0 == "#" || $0 == " " }))
                }
                return nil
            case .pendingMermaid: return nil
            default: return Self(id: ID(turn: turn, index: index, inPrompt: inPrompt), title: title, segments: [segment], markdown: "")
            }
        }
    }

    var badge: String {
        if isDocument { return "Texto" }
        switch segments[0] {
        case .visual(.mermaid): return "Diagrama"
        case .visual(.svg): return "SVG"
        case .visual(.html): return "Página"
        case .table: return "Tabela"
        default: return "Código"
        }
    }

    var source: String {
        if isDocument { return markdown }
        switch segments[0] {
        case .visual(let artifact): return artifact.rawSource
        case .codeBlock(_, let code): return code
        case .table(let headers, let rows):
            return ([headers, headers.map { _ in "---" }] + rows).map { row in
                "| " + row.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
            }.joined(separator: "\n")
        default: return ""
        }
    }
}

/// A visual opened large: a stage over the Chat, inset from its edges, on the floating glass. The conversation stays
/// one column under it and comes back with Esc or the close button. It is never a split.
struct ChatStage<Content: View>: View {
    @Environment(\.miniboxScale) private var metrics
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { ChatFloatingGlass().clipShape(shape) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
            .padding(metrics.space(ChatStyle.Sidebar.margin))
            .accessibilityAddTraits(.isModal)
    }
}

/// The picture of a conversation, large. Copy and close are visible icons.
struct ChatImageStage: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.displayScale) private var displayScale
    let image: NSImage
    let title: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                Text("Imagem").font(metrics.font(.caption).weight(.semibold)).foregroundStyle(prismAccent)
                    .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2)).frame(height: metrics.controlHeight(26))
                    .background(prismAccent.opacity(0.14), in: Capsule()).fixedSize()
                Text(title).font(metrics.font(.headline)).foregroundStyle(MiniBoxTheme.Obsidian.ink).lineLimit(1)
                Spacer(minLength: 0)
                ChatIconButton("doc.on.doc", "Copiar a imagem") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    ToastHUD.shared.show(title: "Imagem copiada", symbolName: "photo", accent: prismAccent)
                }
                ChatIconButton("xmark", "Fechar", shortcut: "Esc", action: close)
            }
            .miniBoxWindowDragHandle()
            // As large as the stage allows, centered, but never more than 2× its own pixels.
            let largest = Self.largestSize(pixels: Self.pixelSize(of: image), displayScale: displayScale)
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(maxWidth: largest.width, maxHeight: largest.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(title)
        }
        .padding(metrics.space(MiniBoxTheme.Space.s4))
    }

    /// The largest bitmap in the image, in pixels. An image without one (a PDF) reports its size at the screen scale.
    static func pixelSize(of image: NSImage) -> CGSize {
        let bitmaps = image.representations.filter { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }
        guard let best = bitmaps.max(by: { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }) else {
            return CGSize(width: image.size.width * 2, height: image.size.height * 2)
        }
        return CGSize(width: best.pixelsWide, height: best.pixelsHigh)
    }

    /// The most room, in points, a picture may take: 2× its pixels on this screen.
    static func largestSize(pixels: CGSize, displayScale: CGFloat) -> CGSize {
        let scale = max(1, displayScale)
        return CGSize(width: pixels.width * 2 / scale, height: pixels.height * 2 / scale)
    }
}

/// A diagram, a table, code or a long answer, large on the stage.
struct ChatArtifactPane: View {
    @Environment(\.miniboxScale) private var metrics
    let session: PrismCardSession
    let artifacts: [PrismChatArtifact]
    let index: Int
    /// Nil when the pane fills the window.
    let isWide: Binding<Bool>?
    let select: (PrismChatArtifact.ID?) -> Void
    @State private var sourceMode = false

    private var item: PrismChatArtifact { artifacts[index] }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            tools
            Text(item.title).font(metrics.font(17, weight: .semibold)).lineLimit(2).textSelection(.enabled)
            page
                .id(item.id)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(metrics.space(MiniBoxTheme.Space.s4))
        .onChange(of: item.id) { sourceMode = false }
    }

    private var tools: some View {
        HStack(spacing: metrics.space(4)) {
            Text(item.badge).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(prismAccent)
                .padding(.horizontal, metrics.space(9)).frame(height: metrics.controlHeight(26))
                .background(prismAccent.opacity(0.14), in: Capsule()).fixedSize()
            if artifacts.count > 1 {
                ChatIconButton("chevron.left", "Anterior") { select(artifacts[index - 1].id) }.disabled(index == 0)
                Text("\(index + 1) de \(artifacts.count)").font(metrics.font(.caption)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).fixedSize()
                ChatIconButton("chevron.right", "Próximo") { select(artifacts[index + 1].id) }.disabled(index + 1 == artifacts.count)
            }
            Spacer(minLength: 0)
            if !item.isDocument {
                ChatIconButton("chevron.left.forwardslash.chevron.right", sourceMode ? "Ver o desenho" : "Ver o código", isOn: sourceMode) { sourceMode.toggle() }
            }
            ChatIconButton("doc.on.doc", "Copiar") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.source, forType: .string)
                ToastHUD.shared.show(title: "Copiado", symbolName: "doc.on.clipboard", accent: prismAccent)
            }
            if let isWide {
                ChatIconButton(isWide.wrappedValue ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                               isWide.wrappedValue ? "Painel menor" : "Painel maior") { isWide.wrappedValue.toggle() }
            }
            ChatIconButton("xmark", "Fechar", shortcut: "Esc") { select(nil) }
        }
        .miniBoxWindowDragHandle()
    }

    @ViewBuilder private var page: some View {
        if sourceMode {
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: item.source).font(metrics.font(.mono)).textSelection(.enabled)
                    .lineSpacing(4).fixedSize().padding(metrics.space(12))
            }
            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: metrics.corner(10)))
        } else if !item.isDocument, case .visual(let artifact)? = item.segments.first {
            PrismInlineVisual(artifact: artifact,
                              isRunning: !item.id.inPrompt && session.turns.first(where: { $0.id == item.id.turn })?.isRunning == true,
                              isHealing: session.healingTurnIDs.contains(item.id.turn),
                              onMermaidError: { source, message in
                guard !item.id.inPrompt else { return }
                session.healMermaidIfNeeded(turnID: item.id.turn, brokenSource: source, errorMessage: message)
            }, inStudio: true)
        } else {
            ScrollView { PrismRichMarkdownView(segments: item.segments, isRunning: false).padding(.trailing, metrics.space(8)) }
        }
    }
}
