import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// W16R: the mode toolbar (the lens segment) never has a card under it, and the tool rail fits the window, with
/// invented items only. Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized)
struct RadarW16RGeometryTests {
    private static let cases: [(NSSize, Double)] = [(NSSize(width: 1024, height: 700), 1.44), (NSSize(width: 1024, height: 700), 1.0),
                                                    (NSSize(width: 1440, height: 900), 1.44), (NSSize(width: 1440, height: 900), 1.0)]

    private static func logged(_ log: TickerRadarFrameLog) -> (AnyView) -> AnyView {
        { AnyView($0.environment(\.tickerRadarFrameLog, log)) }
    }

    /// A frame in the host's top-left coordinates, as SwiftUI's global frames are.
    private static func topLeft(_ view: NSView, in host: NSView) -> CGRect {
        let rect = view.convert(view.bounds, to: host)
        return host.isFlipped ? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
    }

    /// The largest difference of one color channel between two pictures inside `rect` (points, top left).
    private static func difference(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, in rect: CGRect) -> Int {
        let scale = CGFloat(a.pixelsWide) / a.size.width
        var worst = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let one = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let two = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let channels = [(one.redComponent, two.redComponent), (one.greenComponent, two.greenComponent),
                                (one.blueComponent, two.blueComponent)]
                worst = max(worst, channels.map { Int((abs($0.0 - $0.1) * 255).rounded()) }.max() ?? 0)
            }
        }
        return worst
    }

    @Test func railGapsNarrowInProportion() {
        for text in [1.0, 1.44] {
            for floating in [false, true] {
                let metrics = MiniBoxScaleMetrics(text: text)
                let gaps = TickerRadarChrome.railGaps(metrics, floating: floating)
                #expect(gaps.regular > gaps.closer && gaps.closer > gaps.tightest && gaps.tightest > 0)
            }
        }
    }

    /// Scrolled Lista and Foco: the scroll area starts under the toolbar's band, and the band's pixels do not change
    /// when the content scrolls, so no card, metric, meta line or undo bar ever paints under the toolbar. In Foco the
    /// band also holds the heading and the pager (W16S); they stay still too.
    @Test func toolbarNeverCoversScrolledCards() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        for (size, text) in Self.cases {
            rig.setText(text)
            for mode in [TickerHUDPresentation.list, .focus] {
                rig.main.present(mode)
                let label = "\(mode.rawValue) \(Int(size.width))×\(Int(size.height)) ×\(text)"
                let log = TickerRadarFrameLog()
                let (still, stillHost) = try await rig.host(size: size, wrap: Self.logged(log))
                let before = try RadarW16RRig.bitmap(stillHost, size: size)
                still.contentView = nil
                still.close()
                let lens = try #require(log.frames["lens"], "\(label): no toolbar")
                let content = try #require(log.frames["content"], "\(label): no content")
                // Foco's band holds its heading too (W16S): its cards scroll in the deck's own area under that band.
                let scrolled = try #require(log.frames[mode == .focus ? "deck.scroll" : "content"], "\(label): no scroll area")
                #expect(scrolled.minY >= lens.maxY - 0.5, "\(label): scroll area \(scrolled) starts above the toolbar's foot \(lens.maxY)")

                let (window, host) = try await rig.host(size: size, scroll: 150 * text, wrap: Self.logged(log))
                defer { window.contentView = nil; window.close() }
                for scroll in Self.scrollViews(in: host) where !scroll.isHidden && scroll.frame.width > 300 {
                    let frame = Self.topLeft(scroll, in: host)
                    #expect(!frame.intersects(lens), "\(label): a scroll area \(frame) runs under the toolbar \(lens)")
                }
                let after = try RadarW16RRig.bitmap(host, size: size)
                // Whole points only: at ×1.44 the scroll area starts mid-pixel, and that pixel row belongs to the scroll.
                let band = CGRect(x: content.minX, y: lens.minY, width: content.width,
                                  height: scrolled.minY.rounded(.down) - lens.minY)
                let change = Self.difference(before, after, in: band.integral)
                #expect(change <= 2, "\(label): the toolbar band changed by \(change)/255 when the content scrolled")
            }
        }
    }

    /// With every optional rail icon shown, in Lista and in Foco (whose composer spans the window and leaves the rail
    /// the least height), every tool lies inside the rail's visible frame and the rail inside the window.
    @Test func railFitsTheWindow() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        rig.showOptionalRailIcons(true)
        defer { rig.showOptionalRailIcons(false) }
        for (size, text) in Self.cases {
            rig.setText(text)
            for mode in [TickerHUDPresentation.list, .focus] {
                rig.main.present(mode)
                let label = "\(mode.rawValue) \(Int(size.width))×\(Int(size.height)) ×\(text)"
                let log = TickerRadarFrameLog()
                let (window, _) = try await rig.host(size: size, wrap: Self.logged(log))
                defer { window.contentView = nil; window.close() }
                let bounds = CGRect(origin: .zero, size: size)
                let rail = try #require(log.frames["rail"], "\(label): no rail")
                let tools = try #require(log.frames["rail.tools"], "\(label): no rail tools")
                let toggle = try #require(log.frames["rail.toggle"], "\(label): no rail toggle")
                #expect(bounds.contains(rail), "\(label): rail \(rail) leaves the window")
                #expect(rail.insetBy(dx: -0.5, dy: -0.5).contains(tools), "\(label): tools \(tools) are cut by the rail \(rail)")
                #expect(rail.contains(toggle), "\(label): toggle \(toggle) outside the rail \(rail)")
            }
        }
    }
}
