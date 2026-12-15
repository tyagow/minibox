import AppKit
import Foundation
import JavaScriptCore
import SwiftUI
import Testing
import WebKit
@testable import MiniBoxCore
@testable import PrismTool

/// W16T (2026-12-15): an HTML page in the large viewer zooms like a picture. A pinch and a ⌘-scroll over the page reach
/// the viewer's one zoom (`MiniBoxViewerStepZoom`, W16N) with the point under the pointer; the page applies it with
/// WebKit's page zoom (sharp text) and scrolls so that point stays still. Same steps, clamp, fit and percent as pictures.
@MainActor @Suite("Chat viewer: an HTML page zooms like a picture", .serialized)
struct ChatViewerHTMLZoomTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func code(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    static let html = "```html\n<!doctype html><html><body><h1>Trilhas da serra</h1><p>Largada às 7h.</p></body></html>\n```"

    private func pageItems() -> [MiniBoxViewerItem] {
        let session = ChatCoordinator.blank()
        session.turns = [PrismConversationTurn(prompt: "Monte a página", markdown: Self.html, isRunning: false, tier: .quickSummary)]
        return ChatVisualViewer.items(session: session, sourceTitle: "Captura")
    }

    // MARK: Routing: the same steps, clamp and fit

    @Test("⌘+ and ⌘− walk the same stops on an HTML page as on a picture at 100%")
    func sameSteps() {
        let picture = MiniBoxVisualZoomModel()
        picture.layout(container: CGSize(width: 1000, height: 700), content: CGSize(width: 1000, height: 700))
        picture.set(1)
        let page = MiniBoxViewerStepZoom()
        var pictureIn: [CGFloat] = [], pageIn: [CGFloat] = []
        for _ in 0..<14 {
            picture.stepIn(); page.stepIn()
            pictureIn.append(picture.effectiveScale); pageIn.append(page.level)
        }
        #expect(pageIn == pictureIn)
        let lastIn: CGFloat = pageIn.last ?? 0
        #expect(lastIn == MiniBoxVisualZoomMath.maxScale)
        var pictureOut: [CGFloat] = [], pageOut: [CGFloat] = []
        for _ in 0..<16 {
            picture.stepOut(); page.stepOut()
            pictureOut.append(picture.effectiveScale); pageOut.append(page.level)
        }
        #expect(pageOut == pictureOut)
        let lastOut: CGFloat = pageOut.last ?? 0
        #expect(lastOut == MiniBoxVisualZoomMath.minScale)
    }

    @Test("A pinch grows a page by the same factor as a picture and stops at 25% and 800%")
    func samePinchAndClamp() {
        let picture = MiniBoxVisualZoomModel()
        picture.layout(container: CGSize(width: 1000, height: 700), content: CGSize(width: 1000, height: 700))
        picture.set(1)
        let page = MiniBoxViewerStepZoom()
        for magnification in [0.1, 0.07, -0.05, 0.2] as [CGFloat] {
            picture.pinch(by: magnification, at: nil)
            page.pinch(by: magnification, at: CGPoint(x: 10, y: 10))
            let gap: CGFloat = abs(picture.effectiveScale - page.level)
            #expect(gap < 1e-9)
        }
        page.pinch(by: 40, at: .zero)
        #expect(page.level == 8 && page.percentLabel == "800%" && !page.canZoomIn)
        page.pinch(by: -0.999, at: .zero)
        #expect(page.level == 0.25 && page.percentLabel == "25%" && !page.canZoomOut)
        // ⌘-scroll is one pinch step for every visual.
        #expect(MiniBoxVisualZoomMath.scrollMagnification(deltaY: 5, precise: true) == 0.05)
        #expect(MiniBoxVisualZoomMath.scrollMagnification(deltaY: 5, precise: false) == 0.5)
    }

    @Test("In the viewer ⌘+ ⌘+ then ⌘0 puts an HTML page back at fit, around the middle")
    func commandZeroFits() throws {
        let viewer = MiniBoxVisualViewer()
        viewer.load(items: pageItems(), index: 0)
        let session = try #require(viewer.session)
        #expect(session.item?.kind == .page && session.item?.pointer == .content, "the page keeps its own events")
        let zoom = try #require(session.zoom as? MiniBoxViewerStepZoom)
        viewer.perform(.zoomIn)
        viewer.perform(.zoomIn)
        #expect(zoom.level == 1.5 && zoom.percentLabel == "150%" && !zoom.isFit)
        zoom.pinch(by: 0.1, at: CGPoint(x: 300, y: 200))
        viewer.perform(.fit)
        #expect(zoom.level == 1 && zoom.isFit && zoom.percentLabel == "100%")
        #expect(zoom.pendingAnchor == nil, "⌘0 keeps the middle still, not the last pinch point")
    }

    @Test("A pinch keeps its point until the page applied it; keys and buttons keep the middle")
    func pinchAnchor() {
        let zoom = MiniBoxViewerStepZoom()
        let spot = CGPoint(x: 412, y: 233)
        zoom.pinch(by: 0.2, at: spot)
        #expect(zoom.pendingAnchor == spot && zoom.pendingLevel == 1.2)
        zoom.contentApplied(1.2)
        #expect(zoom.pendingAnchor == nil && zoom.pendingLevel == nil)
        zoom.pinch(by: 0.1, at: spot)
        zoom.stepIn()
        #expect(zoom.pendingAnchor == nil)
        zoom.pinch(by: 0.1, at: spot)
        zoom.actualSize()
        #expect(zoom.pendingAnchor == nil)
    }

    @Test("The page's web view hands its pinch to the viewer only in the viewer, with top-left points")
    func webViewRoute() {
        let web = PrismCanvasWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: WKWebViewConfiguration())
        #expect(!web.viewerPinch(by: 0.1, at: .zero), "inline, the page keeps its pinch")
        var got: [(CGFloat, CGPoint)] = []
        web.onViewerPinch = { got.append(($0, $1)) }
        #expect(web.viewerPinch(by: 0.07, at: CGPoint(x: 120, y: 80)))
        #expect(got.count == 1 && got.first?.0 == 0.07 && got.first?.1 == CGPoint(x: 120, y: 80))
        let fromBottom = PrismCanvasWebView.topLeft(CGPoint(x: 120, y: 220), height: 300, flipped: false)
        #expect(fromBottom == CGPoint(x: 120, y: 80))
        let flipped = PrismCanvasWebView.topLeft(CGPoint(x: 120, y: 80), height: 300, flipped: true)
        #expect(flipped == CGPoint(x: 120, y: 80))
    }

    @Test("The canvas gives the pinch route only to an HTML page in the viewer, and Reduce Motion makes zoom instant")
    func canvasWiring() throws {
        let canvas = try code("Sources/PrismTool/PrismVisualCanvasView.swift")
        #expect(canvas.contains("onViewerPinch: pagePinch"))
        #expect(canvas.contains("guard viewerZoom != nil, artifact.kind == .html else { return nil }"))
        #expect(canvas.contains("animated: anchor == nil && !reduceMotion"))
        #expect(canvas.contains("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"))
        #expect(!canvas.contains("allowsMagnification = true"), "one zoom: WebKit's own magnification stays off")
    }

    @Test("A key zoom eases in about 0.15 s; Reduce Motion and a pinch set it in one step")
    func zoomFrames() {
        #expect(PrismVisualCanvasView.zoomFrames(from: 1, to: 2, animated: false) == [2])
        #expect(PrismVisualCanvasView.zoomFrames(from: 1.5, to: 1.5, animated: true) == [1.5])
        let frames = PrismVisualCanvasView.zoomFrames(from: 1, to: 2, animated: true)
        #expect(frames.count == 9)
        #expect(frames.last == 2)
        let first: CGFloat = frames.first ?? 0
        #expect(first > 1 && first < 2)
        let rising = zip(frames, frames.dropFirst()).allSatisfy { $0 < $1 }
        #expect(rising)
        let down = PrismVisualCanvasView.zoomFrames(from: 2, to: 1, animated: true)
        let falling = zip(down, down.dropFirst()).allSatisfy { $0 > $1 }
        #expect(falling && down.last == 1)
    }

    // MARK: The anchor scripts in JavaScriptCore

    /// The anchor scripts with a small DOM: boxes at fixed page positions in CSS pixels, a scroll position, and a text
    /// node whose letter sits at a page position. `reflow` moves a box as a narrower page would.
    final class Page {
        let context = JSContext()!

        init() throws {
            context.evaluateScript("""
            var window = this; window.scrollX = 0; window.scrollY = 0;
            var __timers = []; var setTimeout = function (f, ms) { __timers.push(f); };
            function __tick(n) { for (var i = 0; i < n; i++) { var due = __timers; __timers = [];
              due.forEach(function (f) { f(); }); } }
            function rect(b) { return { left: b.x - scrollX, top: b.y - scrollY, width: b.w, height: b.h,
              right: b.x - scrollX + b.w, bottom: b.y - scrollY + b.h }; }
            var __boxes = [];
            function __box(x, y, w, h) { var b = { x: x, y: y, w: w, h: h, isConnected: true,
              getBoundingClientRect: function () { return rect(b); } }; __boxes.push(b); return b; }
            var __body = {}, __html = { scrollWidth: 1000, scrollHeight: 3000, style: { props: {},
              setProperty: function (k, v, p) { this.props[k] = v + (p ? ' !' + p : ''); } } };
            var __letter = { x: 0, y: 0, w: 9, h: 18 };
            var __text = { nodeType: 3, length: 12, isConnected: true };
            var __useText = false;
            var document = {
              body: __body, documentElement: __html, scrollingElement: __html,
              elementFromPoint: function (x, y) {
                for (var i = __boxes.length - 1; i >= 0; i--) { var r = rect(__boxes[i]);
                  if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) return __boxes[i]; }
                return __body;
              },
              caretRangeFromPoint: function (x, y) {
                if (!__useText) return null;
                return { startContainer: __text, startOffset: 3, setEnd: function () {},
                  getBoundingClientRect: function () { return rect(__letter); } };
              }
            };
            window.scrollBy = function (dx, dy) { window.scrollX += dx; window.scrollY += dy; };
            var __listeners = {};
            window.addEventListener = function (name, f) { __listeners[name] = f; };
            """)
            if let error = context.exception { throw PageError.script(error.toString()) }
        }

        enum PageError: Error { case script(String) }

        @discardableResult
        func run(_ script: String) -> String { context.evaluateScript(script)?.toString() ?? "" }

        func number(_ script: String) -> CGFloat { CGFloat(context.evaluateScript(script)?.toDouble() ?? .nan) }

        /// What WebKit does between mark and restore: the zoom changes the CSS pixels a view point covers.
        func zoom(around point: CGPoint, from start: CGFloat, to end: CGFloat) -> String {
            let kind = run(PrismVisualCanvasView.anchorMarkScript(x: point.x / start, y: point.y / start))
            run("if (window.__reflow) window.__reflow();")
            run(PrismVisualCanvasView.anchorRestoreScript(x: point.x / end, y: point.y / end, zoom: end))
            return kind
        }

        /// Where page position (`x`, `y`, CSS pixels) shows in the view at `zoom`, in points.
        func viewPoint(x: CGFloat, y: CGFloat, zoom: CGFloat) -> CGPoint {
            let sx = number("scrollX"), sy = number("scrollY")
            return CGPoint(x: (x - sx) * zoom, y: (y - sy) * zoom)
        }
    }

    @Test("A pinch over a box keeps the same spot of the box under the pointer at 200%, even when the page reflows")
    func anchorOnBox() throws {
        let page = try Page()
        page.run("var mirante = __box(600, 400, 240, 120);")
        // The pointer over 30% across and 40% down the box, at 100%.
        let pointer = CGPoint(x: 672, y: 448)
        #expect(page.zoom(around: pointer, from: 1, to: 2) == "box")
        let spot = page.viewPoint(x: 672, y: 448, zoom: 2)
        #expect(abs(spot.x - pointer.x) < 0.001 && abs(spot.y - pointer.y) < 0.001, "the spot stays: \(spot)")
        // The page keeps its fit width at 200%: it grows like a picture instead of wrapping again.
        #expect(page.run("__html.style.props['min-width']") == "calc(100vw * 2) !important")

        // A narrower page moves the box down and left; the same fraction of it comes back under the pointer.
        page.run("window.__reflow = function () { mirante.x = 300; mirante.y = 900; };")
        #expect(page.zoom(around: pointer, from: 2, to: 3) == "box")
        let spotX: CGFloat = 372, spotY: CGFloat = 948
        let reflowed = page.viewPoint(x: spotX, y: spotY, zoom: 3)
        #expect(abs(reflowed.x - pointer.x) < 0.001 && abs(reflowed.y - pointer.y) < 0.001, "after reflow: \(reflowed)")
    }

    @Test("The steps of one pinch keep the content noted at its start; a scroll by the reader lets it go")
    func keepAndLetGo() throws {
        let page = try Page()
        page.run("var mirante = __box(600, 400, 240, 120);")
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 672, y: 448)) == "box")
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 672, y: 448, keep: true)) == "kept")
        // A late WebKit scroll moved it 24 CSS px: the next step keeps it and puts it back, never notes the moved one.
        page.run("window.scrollBy(-23, -5)")
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 672, y: 448, keep: true)) == "kept")
        page.run(PrismVisualCanvasView.anchorRestoreScript(x: 672, y: 448, zoom: 1))
        #expect(page.number("scrollX") == 0 && page.number("scrollY") == 0)
        // Moved far (a resized window, 100 px), it notes what is under the pointer now.
        page.run("window.scrollBy(100, 0)")
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 672, y: 448, keep: true)) == "box")
        page.run("window.scrollBy(-100, 0)")
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 672, y: 448)) == "box")
        // The reader scrolls: nothing is put back, and the next step notes what is under the pointer now.
        page.run("__listeners.wheel({})")
        page.run("window.scrollBy(50, 80)")
        #expect(page.run(PrismVisualCanvasView.anchorRestoreScript(x: 336, y: 224, zoom: 2)) == "0")
        #expect(page.number("scrollX") == 50 && page.number("scrollY") == 80)
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 600, y: 400, keep: true)) == "box")
        // A step at the same point continues the pinch, however late it runs (W16U); another point starts a new one.
        let last = CGPoint(x: 400, y: 300)
        #expect(PrismPageZoomQueue.continues(CGPoint(x: 400.4, y: 300), after: last))
        #expect(!PrismPageZoomQueue.continues(CGPoint(x: 420, y: 300), after: last))
        #expect(!PrismPageZoomQueue.continues(CGPoint(x: 400, y: 300), after: nil))
    }

    @Test("Over text the letter under the pointer stays there")
    func anchorOnText() throws {
        let page = try Page()
        page.run("__useText = true; __letter.x = 200; __letter.y = 500;")
        let pointer = CGPoint(x: 204, y: 509)
        #expect(page.zoom(around: pointer, from: 1, to: 2) == "text")
        let letter = page.viewPoint(x: 204, y: 509, zoom: 2)
        #expect(abs(letter.x - pointer.x) < 0.001 && abs(letter.y - pointer.y) < 0.001, "the letter stays: \(letter)")
    }

    @Test("Over empty page the same place of the page stays under the pointer")
    func anchorOnPage() throws {
        let page = try Page()
        let pointer = CGPoint(x: 500, y: 350)
        #expect(page.zoom(around: pointer, from: 1, to: 2) == "page")
        let spot = page.viewPoint(x: 500, y: 350, zoom: 2)
        #expect(abs(spot.x - pointer.x) < 0.001 && abs(spot.y - pointer.y) < 0.001, "the page place stays: \(spot)")
    }

    @Test("WebKit's late scroll is undone on its own scroll event however late it comes; the reader and a still page end the hold")
    func holdFollowsLateScroll() throws {
        let page = try Page()
        page.run("var mirante = __box(600, 400, 240, 120);")
        let pointer = CGPoint(x: 672, y: 448)
        #expect(page.zoom(around: pointer, from: 1, to: 2) == "box")
        func gap() -> CGFloat {
            let spot = page.viewPoint(x: 672, y: 448, zoom: 2)
            return hypot(spot.x - pointer.x, spot.y - pointer.y)
        }
        #expect(gap() < 0.001)
        // 16 ticks after the zoom (4 s on an idle Mac), WebKit puts an older scroll back: its scroll event undoes it.
        page.run("__tick(16); window.scrollX -= 23; window.scrollY -= 5; __listeners.scroll({});")
        #expect(gap() < 0.001, "late scroll undone: \(gap())")
        // A resize 4 ticks later too: the hold lasts 6 ticks after the last scroll it undid.
        page.run("__tick(4); window.scrollX -= 11; __listeners.resize({});")
        #expect(gap() < 0.001, "resize undone: \(gap())")
        // Less than 0.75 CSS px off is left alone: the page never fights WebKit over rounding.
        page.run("window.scrollX -= 0.3; __listeners.scroll({});")
        let rounding: CGFloat = gap()
        #expect(rounding > 0.5 && rounding < 0.7)
        // A scroll whose event has not come yet (late on a busy Mac or in a hidden window) is undone on the next tick.
        page.run("window.scrollX -= 23; window.scrollY -= 5; __tick(1);")
        #expect(gap() < 0.001, "undone before its event: \(gap())")
        page.run("__listeners.scroll({});")
        #expect(gap() < 0.001)
        // A still page for 6 ticks ends the hold: a scroll after that stays.
        page.run("__tick(6);")
        #expect(page.run("window.__prismHold ? 'held' : 'free'") == "held")
        page.run("__tick(1);")
        #expect(page.run("String(window.__prismHold)") == "null")
        page.run("window.scrollX -= 30; __listeners.scroll({});")
        let free: CGFloat = gap()
        #expect(free > 59, "after a still page the scroll stays: \(free)")

        // A zoom WebKit never moved afterwards: the hold ends 40 ticks (10 s) after it. (The new zoom holds what is
        // under the pointer now, so the scroll is measured from where it held.)
        #expect(page.zoom(around: pointer, from: 2, to: 2) == "box")
        page.run("__tick(40);")
        #expect(page.run("window.__prismHold ? 'held' : 'free'") == "held")
        page.run("__tick(1);")
        let heldY: CGFloat = page.number("scrollY")
        page.run("window.scrollY -= 40; __listeners.scroll({});")
        let expired: CGFloat = heldY - page.number("scrollY")
        #expect(expired == 40, "40 ticks on, the scroll stays: \(expired)")

        // The reader turns the wheel right after a zoom: the page stays where the reader put it.
        #expect(page.zoom(around: pointer, from: 2, to: 2) == "box")
        let readerFrom: CGFloat = page.number("scrollY")
        page.run("__listeners.wheel({}); window.scrollBy(0, 300); __listeners.scroll({});")
        let read: CGFloat = page.number("scrollY") - readerFrom
        #expect(read == 300, "the reader's scroll stays: \(read)")
        // A newer zoom ends the hold of the one before, even before its own restore.
        _ = page.zoom(around: pointer, from: 2, to: 2)
        page.run(PrismVisualCanvasView.anchorMarkScript(x: 336, y: 224, keep: true))
        #expect(page.run("String(window.__prismHold)") == "null")
    }

    // MARK: A real page in WebKit, off screen

    @Test("A real HTML page in the viewer: ten pinch steps reach 200% with sharp page zoom, the spot stays, ⌘0 fits")
    func realPagePinch() async throws {
        let real = try await RealPage.open()
        defer { real.close() }
        let page = real.page, zoom = real.zoom, start = real.start
        #expect(page is PrismCanvasWebView)
        await real.pinchTo200()
        #expect(abs(zoom.level - 2) < 0.001 && zoom.percentLabel == "200%")
        // The page settles a moment after the last step (longer on a busy Mac): wait for it, up to 30 s.
        let moved = await real.waitUntilSpotStays()
        #expect(page.pageZoom == zoom.level, "one number: WebKit's page zoom is the viewer's level")
        #expect(moved < 2, "the spot under the pointer moved \(moved) pt from \(start)")

        let host = real.host
        zoom.fitToScreen()
        let fitDeadline = Date().addingTimeInterval(30)
        while Date() < fitDeadline, page.pageZoom != 1 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(page.pageZoom == 1 && zoom.isFit)
    }

    /// A real page in the viewer, in a window that is never shown: the page, the viewer's zoom and the spot (30% across,
    /// 40% down the "Mirante" box) where the pinch is, in the web view's points.
    @MainActor
    struct RealPage {
        let window: NSWindow
        let host: NSView
        let page: WKWebView
        let zoom: MiniBoxViewerStepZoom
        let start: CGPoint

        static func open() async throws -> RealPage {
            _ = NSApplication.shared
            let items = ChatVisualViewer.items(session: ChatW16TRenderTests.session(), sourceTitle: "Captura")
            let session = MiniBoxViewerSession(items: items, index: 0)
            let zoom = try #require(session.zoom as? MiniBoxViewerStepZoom)
            let view = MiniBoxViewerPage(session: session, accent: prismAccent) {}
                .frame(width: 1024, height: 700).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1024, height: 700), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            var web: WKWebView?
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                host.layoutSubtreeIfNeeded()
                web = ChatW16NRenderTests.webView(in: host)
                if let web, await ChatW16TRenderTests.hasMirante(web) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let page = web else { window.contentView = nil; window.close(); throw RealPageError.noPage }
            try await Task.sleep(for: .milliseconds(300))
            guard let start = await ChatW16TRenderTests.spotPoint(page) else {
                window.contentView = nil; window.close(); throw RealPageError.noPage
            }
            return RealPage(window: window, host: host, page: page, zoom: zoom, start: start)
        }

        enum RealPageError: Error { case noPage }

        func close() { window.contentView = nil; window.close() }

        /// Ten pinch steps over the spot, 40 ms apart: 100% → 200%.
        func pinchTo200() async {
            for _ in 0..<10 {
                ChatW16TRenderTests.pinch(page, by: 0.071_773_462_5, at: start)
                try? await Task.sleep(for: .milliseconds(40))
            }
        }

        /// How far the spot is from where the pinch began, in points.
        func moved() async -> CGFloat {
            host.layoutSubtreeIfNeeded()
            let end = await ChatW16TRenderTests.spotPoint(page) ?? .zero
            return hypot(end.x - start.x, end.y - start.y)
        }

        /// Waits (up to `seconds`) until the page shows the viewer's level and the spot is back within 2 pt; the gap.
        func waitUntilSpotStays(seconds: TimeInterval = 30) async -> CGFloat {
            var gap: CGFloat = .infinity
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                try? await Task.sleep(for: .milliseconds(50))
                gap = await moved()
                if gap < 2 && page.pageZoom == zoom.level { break }
            }
            return gap
        }

        /// Runs `script` in the page's own world, as WebKit or the page would: not the viewer's world, not the reader.
        func runAsPage(_ script: String) async -> String? {
            await withCheckedContinuation { done in
                page.evaluateJavaScript(script, in: nil, in: .page) { result in
                    done.resume(returning: (try? result.get()).map { "\($0)" })
                }
            }
        }

        func scrollPosition() async -> CGPoint {
            let text = await runAsPage("[scrollX, scrollY].join(',')") ?? ""
            let parts = text.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : CGPoint(x: -1, y: -1)
        }
    }

    /// What the page saw, for a failure message: each scroll and resize, when, where, the hold and which noted content.
    nonisolated static let eventLogScript = """
    window.__log = []; window.__t0 = performance.now(); window.__ids = 0;
    const L = (k) => { const h = window.__prismHold, a = window.__prismAnchor;
      if (a && !a.__id) a.__id = ++window.__ids;
      window.__log.push(k + ' ' + Math.round(performance.now() - __t0) + ' ' + scrollX + ',' + scrollY + ' hold=' +
        (h ? h.ticks + (h.seen ? 's' : '') : 'none') +
        ' anchor=' + (a ? a.__id + (a.range ? 'text' : a.el ? 'box' : 'page') : 'none') + ' w=' + innerWidth); };
    window.addEventListener('scroll', () => L('S'), { capture: true });
    window.addEventListener('resize', () => L('R'), { capture: true });
    'ok'
    """

    /// A busy Mac in miniature: the app's main thread does nothing for `seconds`, so WebKit's late scroll comes late.
    static func blockMainThread(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    @Test("Load: with the app stalled 3 s after a pinch, WebKit's late scroll comes late and the spot still comes back")
    func realPageStalledApp() async throws {
        let real = try await RealPage.open()
        defer { real.close() }
        _ = await ChatW16NRenderTests.js(real.page, Self.eventLogScript)
        await real.pinchTo200()
        // WebKit's own scroll after the zoom runs on this thread: stalled, it arrives about 3 s after the zoom.
        Self.blockMainThread(3)
        let moved = await real.waitUntilSpotStays(seconds: 10)
        var log = ""
        if moved >= 2 { log = await ChatW16NRenderTests.js(real.page, "__log.join('\\n')") ?? "" }
        #expect(moved < 2, "the spot under the pointer moved \(moved) pt after a 3 s stall\n\(log)")
        // And it stays: nothing pulls it away a moment later.
        try await Task.sleep(for: .milliseconds(1500))
        let later = await real.moved()
        #expect(later < 2, "a moment later the spot is \(later) pt away")
    }

    @Test("Load: WebKit-style late scrolls keep coming for over 3 s after the zoom and each is undone within 2 pt")
    func realPageLateScrolls() async throws {
        let real = try await RealPage.open()
        defer { real.close() }
        // An older scroll put back (23, 5 CSS px back, as seen in a real run), again and again for over 3 s after the
        // last step of the pinch: past the 2.25 s the old fixed restores covered. Each comes as soon as the page undid
        // the one before, so a slow test process or a hidden page that delivers its events late cannot space them out.
        let level: CGFloat = 2
        let pointerX: Double = Double(real.start.x / level), pointerY: Double = Double(real.start.y / level)
        _ = await ChatW16NRenderTests.js(real.page, Self.lateScrollsScript(x: pointerX, y: pointerY))
        await real.pinchTo200()
        var report = ""
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            try await Task.sleep(for: .milliseconds(200))
            report = await ChatW16NRenderTests.js(real.page, "window.__late.join(' ')") ?? ""
            if report.hasSuffix("done") { break }
        }
        var state = ""
        if !report.hasSuffix("done") { state = await ChatW16NRenderTests.js(real.page, "window.__lateState()") ?? "" }
        #expect(report.hasSuffix("done"), "every late scroll was undone, for over 3 s: \(report) \(state)")
        let undone = report.split(separator: " ").filter { $0.hasPrefix("undone") }
        #expect(undone.count >= 4, "\(undone.count) late scrolls undone: \(report)")
    }

    /// Waits until the last step of the pinch holds the page (its point is the pointer at 200%), then scrolls the page
    /// back; each time the hold puts the spot back within 1 CSS px of the pointer (2 pt at 200%) it notes when, and
    /// scrolls back again at once, until 4 were undone and 3 s passed. A scroll never undone leaves the list unfinished.
    /// It looks every 20 ms with timers set all at once: WebKit slows chained timers in a hidden page to 1 s steps.
    static func lateScrollsScript(x: Double, y: Double) -> String {
        """
        (() => {
          window.__late = [];
          let t0 = 0, n = 0, armed = false, waiting = false, done = false;
          const gap = () => { const r = document.getElementById('mirante').getBoundingClientRect();
            return Math.hypot(r.left + 0.3 * r.width - \(x), r.top + 0.4 * r.height - \(y)); };
          window.__lateState = () => { const h = window.__prismHold;
            return 'gap ' + gap().toFixed(3) + ' hold ' + (h ? h.ticks + (h.seen ? 's' : '') : 'none') +
              ' anchor ' + (window.__prismAnchor ? 'yes' : 'none') + ' scroll ' + scrollX + ',' + scrollY; };
          const late = () => { n += 1; waiting = true; window.__late.push('late' + Math.round(performance.now() - t0));
            window.scrollBy(-23, -5); };
          const look = () => {
            if (done) return;
            if (!armed) {
              const h = window.__prismHold;
              if (h && Math.abs(h.x - \(x)) < 0.01 && Math.abs(h.y - \(y)) < 0.01) { armed = true; t0 = performance.now(); late(); }
              return;
            }
            if (!waiting || gap() >= 1) return;
            waiting = false;
            const t = Math.round(performance.now() - t0);
            window.__late.push('undone' + t);
            if ((n >= 4 && t >= 3000) || n >= 40) { done = true; window.__late.push('done'); return; }
            late();
          };
          for (let k = 0; k < 4000; k++) setTimeout(look, k * 20);
          return 'ok';
        })()
        """
    }

    @Test("A reader scroll or click right after a zoom is never pulled back")
    func realPageReaderWins() async throws {
        let real = try await RealPage.open()
        defer { real.close() }
        await real.pinchTo200()
        let settled = await real.waitUntilSpotStays()
        #expect(settled < 2)
        // The reader turns the wheel and the page scrolls 200 CSS px left and 50 up, inside the hold.
        let before = await real.scrollPosition()
        _ = await real.runAsPage("window.dispatchEvent(new WheelEvent('wheel', { deltaX: -200, deltaY: -50 })); window.scrollBy(-200, -50); 0")
        try await Task.sleep(for: .milliseconds(1200))
        _ = await real.runAsPage("window.dispatchEvent(new Event('resize')); 0")
        try await Task.sleep(for: .milliseconds(300))
        let after = await real.scrollPosition()
        // Pulled back, the page would be at `before` again; a late WebKit scroll may still move it a few pixels.
        let away: CGFloat = hypot(before.x - after.x, before.y - after.y)
        #expect(away > 165, "the page stays where the reader scrolled it (206 px away): \(before) → \(after)")

        // A new zoom holds again; a click (the scroll bar too) lets it go before the page sees the event.
        ChatW16TRenderTests.pinch(real.page, by: 0.05, at: real.start)
        let armDeadline = Date().addingTimeInterval(10)
        while Date() < armDeadline {
            try await Task.sleep(for: .milliseconds(50))
            let armed = await ChatW16NRenderTests.js(real.page, "window.__prismHold ? 'held' : 'free'")
            if armed == "held" && real.page.pageZoom == real.zoom.level { break }
        }
        let point = NSPoint(x: real.start.x, y: real.window.frame.height - real.start.y)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                                    windowNumber: real.window.windowNumber, context: nil, eventNumber: 0,
                                                    clickCount: 1, pressure: 1))
        real.page.mouseDown(with: click)
        if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0,
                                       windowNumber: real.window.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 0) {
            real.page.mouseUp(with: up)
        }
        let held = await ChatW16NRenderTests.js(real.page, "window.__prismHold === null && window.__prismAnchor === null ? 'free' : 'held'")
        #expect(held == "free")
        let clicked = await real.scrollPosition()
        _ = await real.runAsPage("window.scrollBy(-100, -20); 0")
        try await Task.sleep(for: .milliseconds(600))
        let dragged = await real.scrollPosition()
        let dragAway: CGFloat = hypot(clicked.x - dragged.x, clicked.y - dragged.y)
        #expect(dragAway > 82, "after a click the page is not pulled back (102 px away): \(clicked) → \(dragged)")
    }
}
