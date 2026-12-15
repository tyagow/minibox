import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// The Chat states at 760, 1058 and 1440 pt, at 1.0× and 1.44× text, in the Sólido and the Vidro look: the page, the
/// source card and the composer share one edge, the space between them is one rhythm, the composer tools wrap instead
/// of hiding, and every Chat control shows the keyboard focus ring.
@MainActor
@Suite("Chat states: one edge, one rhythm, focus on every control")
struct ChatStatesPolishTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    // MARK: One edge

    @Test("The page margin and the page gap are design-system steps")
    func tokens() {
        #expect(ChatStyle.Thread.pageMargin == MiniBoxTheme.Space.s4)
        #expect(ChatStyle.Thread.pageGap == MiniBoxTheme.Space.s3)
    }

    @Test("The page, its content, the source card and the composer keep the same side margin")
    func sharedMargin() throws {
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        let composer = try source("Sources/PrismTool/ChatComposer.swift")
        let view = try source("Sources/PrismTool/ChatView.swift")
        // threadPage, the scroll content and the source card: at 760 pt the page used to touch the list and the window edge.
        #expect(count(".padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))", in: turns) >= 3)
        #expect(composer.contains(".padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))"))
        // The composer may be as wide as the page plus its two margins, so their outer edges meet.
        #expect(view.contains(".frame(maxWidth: pageWidth + 2 * metrics.space(ChatStyle.Thread.pageMargin))"))
    }

    @Test("Scrolled text never shows above the page's top edge")
    func scrollStartsAtThePage() throws {
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        let background = try #require(turns.range(of: ".background { threadPage }"))
        let after = turns[background.upperBound...].prefix(400)
        #expect(after.contains(".padding(.top, metrics.space(ChatStyle.Thread.pageGap))"),
                "the top gap belongs outside the scroll view, or text scrolls up onto the window glass")
        let page = try #require(turns.range(of: "private var threadPage: some View"))
        let pageBody = turns[page.upperBound...].prefix(700)
        #expect(!pageBody.contains(".padding(.top"), "the page must start where the scroll view starts")
    }

    // MARK: One rhythm

    @Test("The empty context row takes no height above the composer")
    func emptyContextRowCollapses() {
        #expect(!MiniBoxContextBar.showsRow(showsPicker: false, hasEntries: false, hasText: false))
        #expect(MiniBoxContextBar.showsRow(showsPicker: true, hasEntries: false, hasText: false))
        #expect(MiniBoxContextBar.showsRow(showsPicker: false, hasEntries: true, hasText: false))
        #expect(MiniBoxContextBar.showsRow(showsPicker: false, hasEntries: false, hasText: true))
    }

    @Test("The composer's top gap is the page gap, and its rows add no hidden spacing")
    func composerRhythm() throws {
        let composer = try source("Sources/PrismTool/ChatComposer.swift")
        #expect(composer.contains(".padding(.top, metrics.space(ChatStyle.Thread.pageGap))"))
        #expect(composer.contains("MiniBoxContextBar.showsRow("))
        #expect(!composer.contains(".padding(.top, metrics.space(8))"), "the old 8 pt top gap is back")
    }

    // MARK: Tools wrap, rows read from the left

    @Test("A wrapped row starts at the left edge in the Chat and centered in the Estúdio")
    func rowStart() {
        #expect(FlowWrapRow.rowStart(rowWidth: 100, minX: 10, width: 300, alignment: .leading) == 10)
        #expect(FlowWrapRow.rowStart(rowWidth: 100, minX: 10, width: 300, alignment: .center) == 110)
        // A row wider than the space never starts left of the edge.
        #expect(FlowWrapRow.rowStart(rowWidth: 400, minX: 10, width: 300, alignment: .center) == 10)
    }

    @Test("The composer tools wrap into rows instead of hiding in a sideways scroll")
    func composerToolsWrap() throws {
        let composer = try source("Sources/PrismTool/ChatComposer.swift")
        #expect(!composer.contains("ScrollView(.horizontal"), "at 760 pt and 1.44× three of the four modes were cut off")
        #expect(composer.contains("FlowWrapRow(spacing: metrics.space(8), alignment: .leading)"))
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        #expect(turns.contains("FlowWrapRow(spacing: metrics.space(8), alignment: .leading) {"), "the source row reads from the left")
        #expect(turns.contains("FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {"), "the answer actions read from the left")
    }

    // MARK: Corners, fades

    @Test("Code and table cards round like every other card at every text size")
    func markdownCardCorners() throws {
        let markdown = try source("Sources/PrismTool/SelectableMarkdownView.swift")
        #expect(!markdown.contains("cornerRadius: MiniBoxTheme.Radius.card)"), "a raw card radius does not grow with the text")
        #expect(count("metrics.corner(MiniBoxTheme.Radius.card)", in: markdown) >= 2)
    }

    @Test("The source card, the slash menu and the jump pill fade instead of cutting")
    func fades() throws {
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        let view = try source("Sources/PrismTool/ChatView.swift")
        let scroll = try source("Sources/PrismTool/ChatScroll.swift")
        #expect(turns.contains(".transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))"))
        #expect(view.contains("withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle)"))
        #expect(view.contains("slashMenu.transition(.opacity)"))
        #expect(view.contains(".animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: slashMatches.isEmpty)"))
        #expect(scroll.contains(".animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: away || !autoScrollOnFinish)"))
    }

    // MARK: Focus

    static let names = ["botão principal", "botão de ação", "ícone", "modelo"]

    @ViewBuilder static func control(_ index: Int) -> some View {
        switch index {
        case 0: Button("Tentar de novo") {}.buttonStyle(ChatPrimaryButton())
        case 1: Button("Trocar modelo") {}.buttonStyle(ChatActionButton())
        case 2: ChatIconButton("doc.on.doc", "Copiar") {}
        default: ComposerModelPillButton(badge: "Rápida · 35B", isChanging: false, isReady: true) {}
        }
    }

    @Test("Every Chat control draws the focus ring when focused, and only then", arguments: 0..<4)
    func chatControlsShowFocus(_ index: Int) throws {
        for text in [1.0, 1.44] {
            let metrics = MiniBoxScaleMetrics(text: text)
            let idle = try FocusRingTests.ringPixels(Self.control(index).environment(\.miniboxScale, metrics))
            let focused = try FocusRingTests.ringPixels(Self.control(index).environment(\.miniboxScale, metrics)
                .environment(\.miniBoxForcesFocusRing, true))
            #expect(idle == 0, "\(Self.names[index]) at \(text)× draws a ring without focus (\(idle) px)")
            #expect(focused > 40, "\(Self.names[index]) at \(text)× draws no focus ring (\(focused) px)")
        }
    }

    @Test("The composer's tool icons and round buttons read focus too")
    func composerFocus() throws {
        let style = try source("Sources/PrismTool/ChatStyle.swift")
        let composer = try source("Sources/PrismTool/ChatComposer.swift")
        #expect(count(".miniBoxFocusRing(", in: style) >= 5)
        #expect(composer.contains(".miniBoxFocusRing(cornerRadius: metrics.controlHeight(28) / 2)"))
    }
}
