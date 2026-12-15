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
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 10, y: 10, keep: true)) == "kept")
        // The reader scrolls: nothing is put back, and the next step notes what is under the pointer now.
        page.run("__listeners.wheel({})")
        page.run("window.scrollBy(50, 80)")
        #expect(page.run(PrismVisualCanvasView.anchorRestoreScript(x: 336, y: 224, zoom: 2)) == "0")
        #expect(page.number("scrollX") == 50 && page.number("scrollY") == 80)
        #expect(page.run(PrismVisualCanvasView.anchorMarkScript(x: 600, y: 400, keep: true)) == "box")
        // A step at the same point a moment later continues the pinch; another point or a pause starts a new one.
        let now = Date()
        let last = (point: CGPoint(x: 400, y: 300), end: now)
        #expect(PrismPageZoomQueue.continues(CGPoint(x: 400.4, y: 300), after: last, now: now.addingTimeInterval(0.05)))
        #expect(!PrismPageZoomQueue.continues(CGPoint(x: 420, y: 300), after: last, now: now.addingTimeInterval(0.05)))
        #expect(!PrismPageZoomQueue.continues(CGPoint(x: 400, y: 300), after: last, now: now.addingTimeInterval(1)))
        #expect(!PrismPageZoomQueue.continues(CGPoint(x: 400, y: 300), after: nil, now: now))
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

    // MARK: A real page in WebKit, off screen

    @Test("A real HTML page in the viewer: ten pinch steps reach 200% with sharp page zoom, the spot stays, ⌘0 fits")
    func realPagePinch() async throws {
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
        defer { window.contentView = nil; window.close() }

        var web: WKWebView?
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            host.layoutSubtreeIfNeeded()
            web = ChatW16NRenderTests.webView(in: host)
            if let web, await ChatW16TRenderTests.hasMirante(web) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let page = try #require(web)
        #expect(page is PrismCanvasWebView)
        try await Task.sleep(for: .milliseconds(300))
        let start = try #require(await ChatW16TRenderTests.spotPoint(page))
        for _ in 0..<10 {
            ChatW16TRenderTests.pinch(page, by: 0.071_773_462_5, at: start)
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(abs(zoom.level - 2) < 0.001 && zoom.percentLabel == "200%")
        // The page settles a moment after the last step (longer on a busy Mac): wait for it, up to 30 s.
        var end = CGPoint.zero
        var moved: CGFloat = .infinity
        let settleDeadline = Date().addingTimeInterval(30)
        while Date() < settleDeadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            end = await ChatW16TRenderTests.spotPoint(page) ?? .zero
            moved = hypot(end.x - start.x, end.y - start.y)
            if moved < 2 && page.pageZoom == zoom.level { break }
        }
        #expect(page.pageZoom == zoom.level, "one number: WebKit's page zoom is the viewer's level")
        #expect(moved < 2, "the spot under the pointer moved \(moved) pt: \(start) → \(end)")

        zoom.fitToScreen()
        let fitDeadline = Date().addingTimeInterval(30)
        while Date() < fitDeadline, page.pageZoom != 1 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(page.pageZoom == 1 && zoom.isFit)
    }
}
