import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import Testing

/// Tiago (2026-12-14): "While I send, two columns appear: my message on the left and the answer on the right. It must be a
/// normal, standard visual chat." And: "If the answer delivers a chart, a diagram, an image or HTML, I get the option to
/// expand." The conversation is one column at every width; a visual opens large on a stage, never in a split.
@Suite("Chat: one reading column, visuals expand on a stage")
struct ChatThreadLayoutTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    }

    @Test("The reading column has one width at every window width and text size, about 80 characters a line")
    func oneReadingWidth() {
        for text: CGFloat in [1.0, 1.25, 1.44] {
            let width = ChatStyle.Thread.readingWidth(text: text)
            let expected: CGFloat = (720 * text).rounded()
            #expect(width == expected)
            // Body text at 14 pt averages about 7 pt a character: 720 pt is about 100 characters at most, never a full wide window.
            #expect(width / (7 * text) <= 104)
        }
        #expect(ChatStyle.Thread.turnGap == MiniBoxTheme.Space.s6)
        #expect(ChatStyle.Thread.answerGap == MiniBoxTheme.Space.s3)
        #expect(ChatStyle.Thread.pageInset == MiniBoxTheme.Space.s5)
    }

    @Test("No width puts a question beside its answer, and no visual splits the conversation")
    func noSplitAtAnyWidth() throws {
        let view = try source("Sources/PrismTool/ChatView.swift")
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        for (name, text) in [("ChatView.swift", view), ("ChatTurns.swift", turns)] {
            for banned in ["sideBySide", "HStackLayout", "AnyLayout(", "isArtifactWide", "let split ="] {
                #expect(!text.contains(banned), "\(name) still has \(banned): a second column")
            }
        }
        // The turn is a vertical stack: the question first, then the answer.
        #expect(turns.contains("return VStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.answerGap))"))
        // An opened visual is an overlay on the conversation, not a pane beside it.
        #expect(view.contains("return conversation\n            .overlay {"))
        #expect(view.contains("ChatStage {"))
        // One page under the answers: no glass tile around each answer, the ghost card of the earlier pass.
        #expect(!turns.contains("miniBoxGlassTile(accent: prismAccent)\n        }\n        .frame(maxWidth: .infinity"))
        #expect(!turns.contains(".frame(maxWidth: .infinity, alignment: .leading)\n                .miniBoxGlassTile"))
    }

    @Test("Charts and diagrams, HTML pages, SVG and the picture each have one visible Expandir icon")
    func everyVisualExpands() throws {
        let canvas = try source("Sources/PrismTool/PrismVisualCanvasView.swift")
        #expect(canvas.contains("control(\"arrow.up.left.and.arrow.down.right\", \"Expandir\", onStudio)"), "HTML and SVG pages")
        let diagram = try source("Sources/MiniBoxCore/MiniBoxDiagramView.swift")
        #expect(diagram.contains("title: \"Expandir\", action: onOpen"), "Mermaid diagrams and charts")
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        #expect(turns.contains("ChatIconButton(\"arrow.up.left.and.arrow.down.right\", \"Expandir\") { isSourceExpanded = true }"), "the picture")
        let markdown = try source("Sources/PrismTool/SelectableMarkdownView.swift")
        #expect(markdown.contains("miniBoxIconLabel(name: \"Expandir\""), "code and tables")
        for file in ["Sources/PrismTool/PrismVisualCanvasView.swift", "Sources/PrismTool/SelectableMarkdownView.swift",
                     "Sources/PrismTool/ChatTurns.swift", "Sources/MiniBoxCore/MiniBoxDiagramView.swift"] {
            let text = try source(file)
            #expect(!text.contains("Abrir ao lado") && !text.contains("Ler ao lado"), "\(file) still opens beside the chat")
            #expect(!text.contains("Expandir Canvas"), "\(file) has a second, in-place expand")
        }
    }

    @Test("Every visual kind of an answer becomes a stage item the Expandir icon opens")
    func visualsBecomeStageItems() {
        let kinds: [(String, String)] = [
            ("```mermaid\npie title Gastos\n  \"Casa\" : 40\n  \"Comida\" : 25\n```", "Diagrama"),
            ("```mermaid\nflowchart LR\n  A[Pedido] --> B[Pago]\n```", "Diagrama"),
            ("```html\n<!doctype html><html><body><h1>Plano</h1></body></html>\n```", "Página"),
            ("```svg\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"><rect width=\"10\" height=\"10\"/></svg>\n```", "SVG")
        ]
        for (markdown, badge) in kinds {
            let turn = PrismConversationTurn(prompt: "Mostre", markdown: "Veja:\n\n" + markdown, isRunning: false, tier: .quickSummary)
            let items = PrismChatArtifact.extract([turn])
            #expect(items.contains { $0.badge == badge }, "no stage item for \(badge): \(items.map(\.badge))")
        }
    }
}

/// Tiago: "After I click on folder, make something clean like you did in the other menus."
@Suite("Chat: the folder popover is clean")
struct ChatFolderPopoverTests {
    @Test("Recentes: pinned first, then the newest, no repeats, never the current folder, at most five")
    func recentRows() {
        let rows = PrismWorkspacePopover.recentRows(current: "/x/atual", pinned: ["/x/fixa", "/x/atual"],
                                                    recent: ["/x/atual", "/x/a", "/x/fixa", "/x/b", "/x/c", "/x/d", "/x/e"],
                                                    exists: { _ in true })
        #expect(rows == ["/x/fixa", "/x/a", "/x/b", "/x/c", "/x/d"])
        #expect(PrismWorkspacePopover.recentRows(current: nil, pinned: [], recent: []).isEmpty)
        // A folder that was deleted or moved is not offered.
        let gone = PrismWorkspacePopover.recentRows(current: nil, pinned: [], recent: ["/x/apagada", "/x/viva"],
                                                    exists: { $0 == "/x/viva" })
        #expect(gone == ["/x/viva"])
        let real = FileManager.default.temporaryDirectory.path
        #expect(PrismWorkspacePopover.recentRows(current: nil, pinned: [], recent: ["/nao/existe-\(UUID().uuidString)", real]).count == 1)
    }

    @Test("The header says the state in words")
    func summaryInWords() {
        #expect(PrismWorkspacePopover.summary(folder: nil, canEdit: false, isDefault: false).hasPrefix("Nenhuma pasta"))
        #expect(PrismWorkspacePopover.summary(folder: "/x", canEdit: true, isDefault: false) == "Pode ler e editar os arquivos desta pasta.")
        #expect(PrismWorkspacePopover.summary(folder: "/x", canEdit: false, isDefault: true) == "Só lê os arquivos desta pasta. É a pasta padrão.")
    }

    @Test("One header, one primary Escolher pasta…, a clear remove, the default-folder star, no nested boxes")
    func cleanStructure() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Sources/PrismTool/ChatFolderPanel.swift"), encoding: .utf8)
        func count(_ needle: String) -> Int { text.components(separatedBy: needle).count - 1 }
        #expect(count("MiniBoxPopoverHeader(") == 1)
        #expect(count(".buttonStyle(ChatPrimaryButton())") == 1)
        #expect(text.contains("\"Escolher pasta…\""))
        #expect(text.contains("\"Usar como pasta padrão\""))
        #expect(text.contains("\"Tirar a pasta desta conversa\""))
        #expect(text.contains("MiniBoxFilePicker.open(panel)") && !text.contains("runModal"))
        for nested in ["MiniBoxPopoverCard", "Toggle(", ".strokeBorder(MiniBoxTheme.signal", "LazyVStack", "Rectangle().fill(MiniBoxTheme.Obsidian.line)"] {
            #expect(!text.contains(nested), "the popover still has \(nested)")
        }
    }
}
