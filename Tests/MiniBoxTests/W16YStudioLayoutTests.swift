import AppKit
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// W16Y (2026-12-15): the owner saw the chat over the picture and a zoom that only grew the picture inside its fitted box.
/// The Estúdio window is now three columns (library, canvas, chat) that never overlap, the inspector never floats, and
/// the picture's viewport is all the free room of the canvas: a zoom grows the picture into it, then pans.
@Suite("W16Y · Estúdio layout and zoom")
struct W16YStudioLayoutTests {
    static let widths: [CGFloat] = [700, 960, 1280, 1600]

    /// The frame and the canvas layout for a window, as the view computes them, in window points.
    struct Window {
        let frame: ImageStudioCanvasLayout.Frame
        let layout: ImageStudioCanvasLayout

        func window(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: frame.canvas.minX, dy: frame.canvas.minY) }
        var viewport: CGRect { window(layout.heroArea) }
        func picture(zoom: CGFloat, pan: CGSize) -> CGRect { window(layout.visiblePicture(zoom: zoom, pan: pan)) }
        /// Every panel the picture must stay clear of, by name.
        var panels: [(String, CGRect)] {
            var list: [(String, CGRect)] = [("header", window(layout.header)), ("composer", window(layout.composer))]
            if let chat = frame.chat { list.append(("chat", chat)) }
            if let library = frame.library { list.append(("library", library)) }
            if let tools = layout.tools { list.append(("tools", window(tools))) }
            if let inspector = layout.inspector { list.append(("inspector", window(inspector))) }
            if let strip = layout.strip { list.append(("strip", window(strip))) }
            if let rail = layout.rail { list.append(("rail", window(rail))) }
            return list
        }
    }

    static func make(width: CGFloat, height: CGFloat = 800, chat: Bool = true, choice: ImageStudioChatDockChoice = .auto,
                     inspector: Bool = true, aspect: CGFloat = 1.6) -> Window {
        let frame = ImageStudioCanvasLayout.frame(size: CGSize(width: width, height: height), hasLibrary: true, libraryCollapsed: false,
                                                  libraryWidth: ImageStudioSidebarMetrics.defaultWidth, hasChat: true, chatOpen: chat,
                                                  chatChoice: choice, chatWidth: ImageStudioCanvasLayout.chatDefaultWidth,
                                                  hasPicture: true, inspectorOpen: inspector,
                                                  inspectorWidth: ImageStudioCanvasLayout.inspectorWidth)
        let layout = ImageStudioCanvasLayout.make(canvas: frame.canvas.size, imageAspect: aspect, showsRail: true, showsStrip: true,
                                                  showsTools: true, inspector: frame.inspector)
        return Window(frame: frame, layout: layout)
    }

    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool { a.insetBy(dx: 0.5, dy: 0.5).intersects(b) }

    @Test("At 700, 960, 1280 and 1600 pt the chat never touches the viewport, and the picture never touches any panel")
    func chatAndPanelsNeverCoverThePicture() {
        for width in Self.widths {
            for choice in [ImageStudioChatDockChoice.auto, .expanded, .collapsed] {
                for inspector in [true, false] {
                    let w = Self.make(width: width, choice: choice, inspector: inspector)
                    let tag = "\(Int(width)) \(choice) inspector:\(inspector)"
                    let chat = try! #require(w.frame.chat, "the chat shows at \(tag)")
                    #expect(!Self.overlaps(chat, w.viewport), "chat over the viewport at \(tag): \(chat) × \(w.viewport)")
                    #expect(chat.maxX <= width + 0.5, "the chat runs past the window at \(tag)")
                    #expect(w.viewport.width >= ImageStudioCanvasLayout.minViewport - 0.5, "viewport \(w.viewport.width) at \(tag)")
                    for (zoom, pan) in [(CGFloat(1), CGSize.zero), (2.5, CGSize(width: -400, height: 200)), (0.5, .zero)] {
                        let picture = w.picture(zoom: zoom, pan: pan)
                        #expect(w.viewport.contains(picture.insetBy(dx: 0.5, dy: 0.5)), "picture leaves the viewport at \(tag) zoom \(zoom)")
                        for (name, rect) in w.panels {
                            #expect(!Self.overlaps(picture, rect), "picture under the \(name) at \(tag) zoom \(zoom): \(picture) × \(rect)")
                        }
                    }
                    // The columns sit side by side and fill the window.
                    let columns = [w.frame.library, w.frame.canvas, w.frame.chat].compactMap { $0 }
                    #expect(abs(columns.map(\.width).reduce(0, +) - width) < 0.5, "columns fill \(tag)")
                    for (a, b) in zip(columns, columns.dropFirst()) { #expect(a.maxX <= b.minX + 0.5, "columns overlap at \(tag)") }
                }
            }
        }
    }

    @Test("An automatic chat is a column in a wide window and the slim bar in a narrow one; the library steps aside for the column")
    func chatDockFollowsTheWidth() {
        #expect(Self.make(width: 700, inspector: false).frame.dock == .slim)
        let wide = Self.make(width: 1280, inspector: false)
        #expect(wide.frame.dock == .column(ImageStudioCanvasLayout.chatDefaultWidth))
        #expect(wide.frame.library == nil, "the library hides while the chat takes a column")
        #expect(Self.make(width: 1600, choice: .collapsed).frame.dock == .slim)
        if case .column(let width) = Self.make(width: 700, choice: .expanded, inspector: false).frame.dock {
            #expect(width >= ImageStudioCanvasLayout.chatFloor && 700 - width >= ImageStudioCanvasLayout.expandedCanvasMin - 0.5)
        } else {
            Issue.record("an expanded chat is a column at 700 pt")
        }
        #expect(Self.make(width: 1280, chat: false).frame.chat == nil)
    }

    @Test("The inspector never floats: at 960 pt with the chat open it takes a column and the chat folds to its bar")
    func inspectorTakesAColumn() {
        let w = Self.make(width: 960)
        #expect(w.frame.dock == .slim, "the automatic chat steps aside for the inspector the user opened")
        #expect(w.frame.inspector == ImageStudioCanvasLayout.inspectorWidth)
        #expect(!w.frame.inspectorBlocked)
        let tiny = Self.make(width: 700, choice: .expanded)
        #expect(tiny.frame.inspector == 0 && tiny.frame.inspectorBlocked, "no room: the inspector waits, it never covers the picture")
        #expect(tiny.viewport.width >= ImageStudioCanvasLayout.minViewport - 0.5)
    }

    @Test("Fit is centered and whole; at 200% on a 1280 window the picture covers the whole viewport width")
    func zoomUsesTheWholeViewport() {
        // A 6:5 picture: at fit its height fills the viewport and its width leaves room on both sides.
        let w = Self.make(width: 1280, chat: false, inspector: false, aspect: 1.2)
        let fit = w.layout.picture(zoom: 1, pan: .zero)
        #expect(w.layout.heroArea.contains(fit.insetBy(dx: 0.5, dy: 0.5)), "fit shows the whole picture")
        #expect(abs(fit.midX - w.layout.heroArea.midX) <= 1 && abs(fit.midY - w.layout.heroArea.midY) <= 1, "fit is centered")
        #expect(abs(fit.width - w.layout.heroArea.width) <= 1 || abs(fit.height - w.layout.heroArea.height) <= 1, "fit is the largest size")
        let zoomed = w.layout.picture(zoom: 2, pan: .zero)
        #expect(zoomed.minX <= w.layout.heroArea.minX + 0.5 && zoomed.maxX >= w.layout.heroArea.maxX - 0.5)
        let visible = w.layout.visiblePicture(zoom: 2, pan: .zero)
        #expect(abs(visible.width - w.layout.heroArea.width) < 0.5, "200% fills the viewport width, not the fitted box")
        #expect(visible.width > fit.width + 10, "the shown part grew past the fitted box")
    }

    @Test("Pan is clamped to the viewport: no edge comes inside while the picture is larger, and a smaller one stays centered")
    func panIsClamped() {
        let fit = CGSize(width: 800, height: 500), viewport = CGSize(width: 1000, height: 560)
        let pan = ImageStudioViewport.clampPan(CGSize(width: 9_000, height: -9_000), fit: fit, viewport: viewport, zoom: 3)
        let rect = ImageStudioViewport.pictureRect(fit: fit, viewport: viewport, zoom: 3, pan: pan)
        #expect(abs(rect.minX) < 0.01 && abs(rect.maxY - viewport.height) < 0.01, "pinned at the corner: \(rect)")
        #expect(ImageStudioViewport.clampPan(CGSize(width: 80, height: 80), fit: fit, viewport: viewport, zoom: 1) == .zero)
        // 1.1×: 880 × 550 is still smaller than the 1000 × 560 viewport, so it stays centered.
        #expect(ImageStudioViewport.clampPan(CGSize(width: 80, height: 80), fit: fit, viewport: viewport, zoom: 1.1) == .zero)
        #expect(!ImageStudioViewport.canPan(fit: fit, viewport: viewport, zoom: 1))
        #expect(ImageStudioViewport.canPan(fit: fit, viewport: viewport, zoom: 1.3))
    }

    @Test("A pinch keeps the picture point under the cursor within 1 pt")
    func pinchAnchor() {
        let fit = CGSize(width: 900, height: 562.5), viewport = CGSize(width: 1000, height: 600)
        for (from, to, startPan, anchor) in [(CGFloat(1), CGFloat(2), CGSize.zero, CGPoint(x: 620, y: 330)),
                                             (2, 3.5, CGSize(width: -120, height: 60), CGPoint(x: 400, y: 200)),
                                             (1.5, 2.25, CGSize(width: 80, height: -40), CGPoint(x: 700, y: 420))] {
            let before = ImageStudioViewport.pictureRect(fit: fit, viewport: viewport, zoom: from, pan: startPan)
            let unit = CGPoint(x: (anchor.x - before.minX) / before.width, y: (anchor.y - before.minY) / before.height)
            let next = ImageStudioViewport.zoom(to: to, from: from, pan: startPan, anchor: anchor, fit: fit, viewport: viewport)
            let after = ImageStudioViewport.pictureRect(fit: fit, viewport: viewport, zoom: next.zoom, pan: next.pan)
            let point = CGPoint(x: after.minX + unit.x * after.width, y: after.minY + unit.y * after.height)
            #expect(next.zoom == to)
            #expect(hypot(point.x - anchor.x, point.y - anchor.y) <= 1, "\(from)→\(to): \(point) vs \(anchor)")
        }
    }

    @Test("Double click goes fit ↔ real size; ⌘0 fits and centers")
    func doubleClickAndFit() {
        #expect(ImageStudioViewport.toggled(1, actual: 1.78) == 1.78)
        #expect(ImageStudioViewport.toggled(1, actual: 0.6) == 2)
        #expect(ImageStudioViewport.toggled(2.5, actual: 1.78) == 1)
        #expect(abs(ImageStudioViewport.actualSize(pixels: CGSize(width: 1600, height: 1000), fit: CGSize(width: 800, height: 500)) - 2) < 0.001)
    }
}

/// The state side of the zoom and of the chat column.
@MainActor @Suite("W16Y · Estúdio state: zoom and chat", .serialized)
struct W16YStudioStateTests {
    private func state(_ defaults: UserDefaults) -> ChatImageStudioState {
        let state = ChatImageStudioState(store: MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                                                           environmentProvider: { [:] }),
                                         defaults: defaults, library: nil)
        state.load(imageData: ImageStudioPreviewTests.scene(width: 1600, height: 1000, seed: 4), sourceLabel: "Inventada")
        return state
    }

    @Test("Pinch, ⌘=, ⌘0 and double click move zoom and pan together")
    func zoomState() throws {
        let suite = "minibox.test.w16y.state.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = state(defaults)
        let fit = CGSize(width: 800, height: 500), viewport = CGSize(width: 1000, height: 560)
        state.zoom(by: 2, at: CGPoint(x: 300, y: 200), fit: fit, viewport: viewport)
        #expect(state.zoom == 2 && state.pro.pan != .zero, "the pinch moved toward the pointer")
        state.zoomIn()
        #expect(state.zoom == 2.5)
        state.zoomToFit()
        #expect(state.zoom == 1 && state.pro.pan == .zero)
        state.toggleZoom(at: CGPoint(x: 500, y: 280), fit: fit, viewport: viewport, pixels: CGSize(width: 1600, height: 1000))
        #expect(state.zoom == 2, "double click: real size, 1600 px in an 800 pt fit")
        state.toggleZoom(at: .zero, fit: fit, viewport: viewport, pixels: CGSize(width: 1600, height: 1000))
        #expect(state.zoom == 1 && state.pro.pan == .zero)
        state.panBy(CGSize(width: 500, height: 500), fit: fit, viewport: viewport)
        #expect(state.pro.pan == .zero, "nothing to move at fit")
    }

    @Test("The chat column keeps its width between launches, and a question opens it as a column")
    func chatWidthAndReveal() throws {
        let suite = "minibox.test.w16y.state.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = state(defaults)
        #expect(state.chatDockWidth == ImageStudioCanvasLayout.chatDefaultWidth)
        state.chatDockWidth = 9_999
        #expect(state.chatDockWidth == ImageStudioCanvasLayout.chatMaxWidth)
        state.chatDockWidth = 420
        #expect(defaults.double(forKey: ChatImageStudioState.chatDockWidthKey) == 420)
        #expect(self.state(defaults).chatDockWidth == 420)
        state.chatDock = .collapsed
        state.revealChat()
        #expect(state.isChatDrawerOpen && state.chatDock == .expanded)
    }
}
