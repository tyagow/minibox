import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// W16W: the Teatro lens inside the Veto window and the mask on the Foco cards, with invented items only (the W16R
/// rig). Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized)
struct RadarW16WGeometryTests {
    private static let cases: [(NSSize, Double)] = [(NSSize(width: 1024, height: 700), 1.44), (NSSize(width: 1024, height: 700), 1.0),
                                                    (NSSize(width: 1440, height: 900), 1.44), (NSSize(width: 1440, height: 900), 1.0)]

    private static func logged(_ log: TickerRadarFrameLog) -> (AnyView) -> AnyView {
        { AnyView($0.environment(\.tickerRadarFrameLog, log)) }
    }

    private static func topLeft(_ view: NSView, in host: NSView) -> CGRect {
        let rect = view.convert(view.bounds, to: host)
        return host.isFlipped ? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
    }

    /// In the Teatro lens the lenses close the stage's top bar: no scroll area of the stage runs under them (the W16R
    /// rule), scrolled or not, and the segment stays inside the window.
    @Test func noStageContentUnderTheLenses() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        rig.main.theaterOwner = rig.floating
        for (size, text) in Self.cases {
            rig.setText(text)
            rig.main.present(.focus)
            let card = try #require(rig.main.focusOrder.item(at: 0))
            rig.main.showTheaterLens(card)
            let label = "teatro \(Int(size.width))×\(Int(size.height)) ×\(text)"
            let log = TickerRadarFrameLog()
            let (window, host) = try await rig.host(size: size, scroll: 150 * text, wrap: Self.logged(log))
            defer { window.contentView = nil; window.close() }
            let lens = try #require(log.frames["lens"], "\(label): no lenses")
            #expect(CGRect(origin: .zero, size: size).contains(lens), "\(label): lenses \(lens) leave the window")
            var areas = 0
            for scroll in Self.scrollViews(in: host) where !scroll.isHidden && scroll.frame.width > 300 {
                let frame = Self.topLeft(scroll, in: host)
                areas += 1
                #expect(!frame.intersects(lens), "\(label): a scroll area \(frame) runs under the lenses \(lens)")
            }
            #expect(areas > 0, "\(label): the stage shows no scroll area")
            rig.main.leaveTheaterLens()
        }
    }

    /// Foco: the front card's mask is laid out inside the window and inside the front card's corner, at every size.
    @Test func theFrontCardShowsItsMask() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        for (size, text) in Self.cases {
            rig.setText(text)
            rig.main.present(.focus)
            let front = try #require(rig.main.focusOrder.item(at: 0))
            let label = "foco \(Int(size.width))×\(Int(size.height)) ×\(text)"
            let log = TickerRadarFrameLog()
            let (window, _) = try await rig.host(size: size, wrap: Self.logged(log))
            defer { window.contentView = nil; window.close() }
            let mask = try #require(log.frames["mask." + front.id.uuidString], "\(label): no mask on the front card")
            #expect(CGRect(origin: .zero, size: size).contains(mask), "\(label): mask \(mask) leaves the window")
            #expect(mask.width >= 28 && mask.height >= 28, "\(label): mask \(mask) under the 28 pt target")
            let deck = try #require(log.frames["deck.scroll"])
            #expect(deck.contains(mask), "\(label): mask \(mask) outside the deck \(deck)")
        }
    }
}

/// The W16W pictures: `W16W_DIR=/private/tmp/w16w W16W_STAGE=depois ./scripts/test.sh --filter RadarW16WRender`.
/// With pictures of the base build in `antes`, each pair is also drawn side by side in `compare`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16W_DIR"] != nil))
struct RadarW16WRenderTests {
    static var root: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16W_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }
    static var folder: URL { root.appendingPathComponent(ProcessInfo.processInfo.environment["W16W_STAGE"] ?? "depois", isDirectory: true) }
    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)]

    @Test func pictures() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        rig.main.theaterOwner = rig.floating
        var names: [String] = []
        for text in [1.0, 1.44] {
            for size in Self.sizes {
                rig.setText(text)
                rig.main.present(.focus)
                let suffix = RadarW16RRig.suffix(size, text)
                try await rig.shoot(size: size, to: Self.folder, name: "foco-com-mascara-" + suffix)
                let card = try #require(rig.main.focusOrder.item(at: 0))
                rig.main.showTheaterLens(card)
                try await rig.shoot(size: size, to: Self.folder, name: "teatro-na-janela-" + suffix)
                rig.main.leaveTheaterLens()
                names += ["foco-com-mascara-" + suffix, "teatro-na-janela-" + suffix]
            }
        }
        try await flow(rig)
        try Self.compare(names)
    }

    /// Foco → the mask of the side card on the right → Teatro in the same window → Esc → Foco on the same front card.
    private func flow(_ rig: RadarW16RRig) async throws {
        let size = NSSize(width: 1440, height: 900)
        rig.setText(1.0)
        rig.main.present(.focus)
        let side = try #require(rig.main.focusOrder.item(at: -1))
        var shots: [CGImage] = []
        shots.append(try await Self.image(rig, size: size))
        rig.main.showTheaterLens(side)
        shots.append(try await Self.image(rig, size: size))
        rig.main.leaveTheaterLens()
        shots.append(try await Self.image(rig, size: size))
        let labels = ["1 · Foco: a máscara no card", "2 · Teatro na mesma janela", "3 · Esc: de volta ao Foco, mesmo card"]
        let sheet = try #require(Self.sideBySide(shots, labels: labels, width: 960))
        try Self.write(sheet, to: Self.folder.appendingPathComponent("fluxo-foco-teatro-foco.png"))
        try Self.write(sheet, to: Self.root.appendingPathComponent("compare/fluxo-foco-teatro-foco.png"))
    }

    private static func image(_ rig: RadarW16RRig, size: NSSize) async throws -> CGImage {
        let (window, host) = try await rig.host(size: size)
        defer { window.contentView = nil; window.close() }
        return try #require(RadarW16RRig.bitmap(host, size: size).cgImage)
    }

    private static func compare(_ names: [String]) throws {
        let antes = root.appendingPathComponent("antes", isDirectory: true)
        for name in names {
            guard let before = load(antes.appendingPathComponent(name + ".png")),
                  let after = load(folder.appendingPathComponent(name + ".png")) else { continue }
            let label = name.hasPrefix("teatro") ? "antes · Teatro em outra janela" : "antes"
            guard let sheet = sideBySide([before, after], labels: [label, "depois"], width: 1200) else { continue }
            try write(sheet, to: root.appendingPathComponent("compare/" + name + "-antes-depois.png"))
        }
    }

    private static func load(_ url: URL) -> CGImage? {
        NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: image)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    /// The pictures in one row, each `width` px wide, with a label above each.
    static func sideBySide(_ images: [CGImage], labels: [String], width: CGFloat) -> CGImage? {
        let gap: CGFloat = 24, band: CGFloat = 56
        let heights = images.map { CGFloat($0.height) * width / CGFloat($0.width) }
        let height = (heights.max() ?? 0) + band + gap
        let count = CGFloat(images.count)
        let total = NSSize(width: count * width + (count + 1) * gap, height: height)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total.width), pixelsHigh: Int(total.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1).setFill()
        NSRect(origin: .zero, size: total).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .semibold),
                                                         .foregroundColor: NSColor(srgbRed: 0.93, green: 0.95, blue: 0.97, alpha: 1)]
        for (index, image) in images.enumerated() {
            let x = gap + CGFloat(index) * (width + gap)
            let h = heights[index]
            context.cgContext.draw(image, in: CGRect(x: x, y: height - band - h, width: width, height: h))
            let label = index < labels.count ? labels[index] : ""
            NSAttributedString(string: label, attributes: attributes).draw(at: NSPoint(x: x, y: height - band + 12))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
