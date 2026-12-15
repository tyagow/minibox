import AppKit
import ImageIO
import Observation
import SwiftUI

// How light the desktop is under a window, read from the wallpaper file only (docs/DESIGN_SYSTEM.md §6.5).
// MiniBox never captures the screen for this: no ScreenCaptureKit, no CGWindowList, no other app's content.

/// A wallpaper reduced to a small grid of relative luminances (0 black … 1 white).
public struct MiniBoxLuminanceImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Row by row from the top, linear relative luminance.
    public let values: [Double]
    /// The wallpaper's own pixel size, for the "center" placement.
    public let originalSize: CGSize

    public init(width: Int, height: Int, values: [Double], originalSize: CGSize? = nil) {
        self.width = width
        self.height = height
        self.values = values
        self.originalSize = originalSize ?? CGSize(width: width, height: height)
    }

    /// The luminance at a share of the image (0…1 on each axis, top-left origin).
    public func value(atShare x: Double, _ y: Double) -> Double {
        let column = min(max(Int(x * Double(width)), 0), width - 1)
        let row = min(max(Int(y * Double(height)), 0), height - 1)
        return values[row * width + column]
    }
}

/// How the Mac lays the wallpaper on the screen (System Settings → Wallpaper).
public enum MiniBoxWallpaperPlacement: Equatable, Sendable {
    /// "Fill screen": scaled to cover, cropped at the sides.
    case fill
    /// "Fit to screen": scaled to fit, the rest painted in the fill color.
    case fit(fillLuminance: Double)
    /// "Stretch to fill screen".
    case stretch
    /// "Center": original size, the rest painted in the fill color.
    case center(fillLuminance: Double, pointsPerPixel: Double)

    /// The placement NSWorkspace reports for a screen.
    public static func from(options: [NSWorkspace.DesktopImageOptionKey: Any], backingScale: Double) -> Self {
        let scaling = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) } ?? .scaleProportionallyUpOrDown
        let clips = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        let fill = (options[.fillColor] as? NSColor).flatMap { MiniBoxTheme.SRGB($0) }?.relativeLuminance ?? 0
        switch scaling {
        case .scaleAxesIndependently: return .stretch
        case .scaleNone: return .center(fillLuminance: fill, pointsPerPixel: 1 / max(backingScale, 1))
        default: return clips ? .fill : .fit(fillLuminance: fill)
        }
    }
}

/// Pure sampling: which part of the wallpaper sits under the window, and how bright it is there.
public enum MiniBoxWallpaperTone {
    /// The grid laid over the window. The glass blurs the desktop, so a cell mean stands for what the eye sees.
    public static let columns = 12
    public static let rows = 8
    /// The share of cells allowed to be brighter than the returned value: the veil defends the bright part.
    public static let brightPercentile = 0.9

    /// The bright luminance under `window`, in points with a top-left origin inside a screen of `screen` size.
    public static func luminance(of image: MiniBoxLuminanceImage, placement: MiniBoxWallpaperPlacement,
                                 screen: CGSize, window: CGRect) -> Double {
        guard image.width > 0, image.height > 0, screen.width > 0, screen.height > 0 else { return 1 }
        let drawn = drawnRect(image: image, placement: placement, screen: screen)
        let fill: Double = switch placement {
        case .fit(let value), .center(let value, _): value
        case .fill, .stretch: 0
        }
        let region = window.intersection(CGRect(origin: .zero, size: screen))
        guard !region.isNull, region.width > 0, region.height > 0 else { return 1 }
        var cells: [Double] = []
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = 0.0
                for sy in 0..<3 {
                    for sx in 0..<3 {
                        let x = region.minX + region.width * (Double(column) + (Double(sx) + 0.5) / 3) / Double(columns)
                        let y = region.minY + region.height * (Double(row) + (Double(sy) + 0.5) / 3) / Double(rows)
                        if drawn.contains(CGPoint(x: x, y: y)) {
                            sum += image.value(atShare: (x - drawn.minX) / drawn.width, (y - drawn.minY) / drawn.height)
                        } else {
                            sum += fill
                        }
                    }
                }
                cells.append(sum / 9)
            }
        }
        cells.sort()
        return cells[Int((Double(cells.count - 1) * brightPercentile).rounded())]
    }

    /// Where the wallpaper lands on the screen, in points with a top-left origin.
    public static func drawnRect(image: MiniBoxLuminanceImage, placement: MiniBoxWallpaperPlacement, screen: CGSize) -> CGRect {
        let size = image.originalSize.width > 0 && image.originalSize.height > 0
            ? image.originalSize : CGSize(width: image.width, height: image.height)
        let drawn: CGSize
        switch placement {
        case .fill:
            let scale = max(screen.width / size.width, screen.height / size.height)
            drawn = CGSize(width: size.width * scale, height: size.height * scale)
        case .fit:
            let scale = min(screen.width / size.width, screen.height / size.height)
            drawn = CGSize(width: size.width * scale, height: size.height * scale)
        case .stretch:
            drawn = screen
        case .center(_, let pointsPerPixel):
            drawn = CGSize(width: size.width * pointsPerPixel, height: size.height * pointsPerPixel)
        }
        return CGRect(x: (screen.width - drawn.width) / 2, y: (screen.height - drawn.height) / 2,
                      width: drawn.width, height: drawn.height)
    }

    /// The window frame inside its screen, top-left origin, from AppKit's bottom-left global frames.
    public static func windowRect(_ window: CGRect, in screen: CGRect) -> CGRect {
        CGRect(x: window.minX - screen.minX, y: screen.maxY - window.maxY, width: window.width, height: window.height)
    }

    /// The frames of a wallpaper file to read: one picture, the light or dark half of an appearance wallpaper,
    /// or every frame of a time-of-day wallpaper (the brightest wins, so text never loses).
    public static func frameIndexes(count: Int, dark: Bool) -> [Int] {
        switch count {
        case ..<1: []
        case 1: [0]
        case 2: [dark ? 1 : 0]
        default: Array(0..<count)
        }
    }

    /// Reads small copies of the wallpaper frames. Off the main thread; nil when the file cannot be read.
    public static func load(_ url: URL, dark: Bool, maxPixel: Int = 128) -> [MiniBoxLuminanceImage]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let images = frameIndexes(count: CGImageSourceGetCount(source), dark: dark).compactMap { index -> MiniBoxLuminanceImage? in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let original = CGSize(width: (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0,
                                  height: (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0)
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: maxPixel]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
            return luminanceImage(thumbnail, originalSize: original)
        }
        return images.isEmpty ? nil : images
    }

    /// Redraws a picture in sRGB and keeps the relative luminance of each pixel.
    public static func luminanceImage(_ image: CGImage, originalSize: CGSize? = nil) -> MiniBoxLuminanceImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        var values = [Double](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            values[index] = MiniBoxTheme.SRGB.bytes(bytes[index * 4], bytes[index * 4 + 1], bytes[index * 4 + 2]).relativeLuminance
        }
        let size = originalSize.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        return MiniBoxLuminanceImage(width: width, height: height, values: values, originalSize: size)
    }

    /// When the wallpaper cannot be read: a dark Mac is assumed half bright, a light Mac fully bright.
    public static func fallback(dark: Bool) -> Double { dark ? 0.5 : 1 }
}

/// The desktop under one window, kept current as the window moves, changes screen or the wallpaper changes.
/// Each backdrop owns one; the decoded wallpapers are shared, so a second window costs no file read.
@MainActor @Observable
public final class MiniBoxDesktopTone {
    /// The luminance the veil follows (after hysteresis), nil until the first reading.
    public private(set) var luminance: Double?

    @ObservationIgnored private var hysteresis = MiniBoxGlassHysteresis()
    @ObservationIgnored private var lastKey: Key?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    struct Key: Hashable {
        let url: URL?
        let modified: Date?
        let screen: CGRect
        let bucket: CGRect
        let dark: Bool
        let placement: String
    }

    /// The frame bucket: a move under 48 pt reads the same cells.
    static let bucket: CGFloat = 48

    public init() {}

    /// Follows a window. A window that is not on screen (an offscreen render) is never read.
    public func track(_ window: NSWindow?) {
        guard window !== self.window else { return }
        stop()
        self.window = window
        guard let window else { return }
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            observers.append((center, center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            }))
        }
        for name in [NSApplication.didChangeScreenParametersNotification, NSApplication.didBecomeActiveNotification] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            }))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil,
                                                           queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule() }
        }))
        // The Dock posts this when the wallpaper changes. Not documented, so the space and activation events stay too.
        let distributed = DistributedNotificationCenter.default()
        observers.append((distributed, distributed.addObserver(forName: Notification.Name("com.apple.desktop"), object: nil,
                                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(force: true) }
        }))
        refresh()
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        pending?.cancel()
        pending = nil
    }

    /// Coalesces a burst of moves into one reading.
    private func schedule(force: Bool = false) {
        if force { lastKey = nil }
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func refresh() {
        guard let window, window.isVisible, let screen = window.screen ?? NSScreen.main else { return }
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let url = NSWorkspace.shared.desktopImageURL(for: screen)
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let placement = MiniBoxWallpaperPlacement.from(options: options, backingScale: screen.backingScaleFactor)
        let modified = url.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let local = MiniBoxWallpaperTone.windowRect(window.frame, in: screen.frame)
        let step = Self.bucket
        let bucket = CGRect(x: (local.minX / step).rounded() * step, y: (local.minY / step).rounded() * step,
                            width: (local.width / step).rounded() * step, height: (local.height / step).rounded() * step)
        let key = Key(url: url, modified: modified, screen: screen.frame, bucket: bucket, dark: dark, placement: "\(placement)")
        guard key != lastKey else { return }
        lastKey = key
        let screenSize = screen.frame.size
        guard let url else { apply(MiniBoxWallpaperTone.fallback(dark: dark)); return }
        let cacheKey = MiniBoxWallpaperCache.Key(url: url, modified: modified, dark: dark)
        if let images = MiniBoxWallpaperCache.shared.images(cacheKey) {
            apply(Self.measure(images, placement: placement, screen: screenSize, window: local, dark: dark))
            return
        }
        Task { @MainActor [weak self] in
            let images = await Task.detached(priority: .utility) { MiniBoxWallpaperTone.load(url, dark: dark) }.value
            MiniBoxWallpaperCache.shared.store(images, for: cacheKey)
            self?.apply(Self.measure(images, placement: placement, screen: screenSize, window: local, dark: dark))
        }
    }

    nonisolated static func measure(_ images: [MiniBoxLuminanceImage]?, placement: MiniBoxWallpaperPlacement,
                                    screen: CGSize, window: CGRect, dark: Bool) -> Double {
        guard let images, !images.isEmpty else { return MiniBoxWallpaperTone.fallback(dark: dark) }
        return images.map { MiniBoxWallpaperTone.luminance(of: $0, placement: placement, screen: screen, window: window) }.max() ?? 1
    }

    private func apply(_ sample: Double) {
        let next = hysteresis.accept(sample)
        if luminance != next { luminance = next }
    }
}

/// The decoded wallpapers, by file, date and appearance. Small grids only (128 px on the long side).
@MainActor
final class MiniBoxWallpaperCache {
    static let shared = MiniBoxWallpaperCache()
    struct Key: Hashable {
        let url: URL
        let modified: Date?
        let dark: Bool
    }
    private var entries: [Key: [MiniBoxLuminanceImage]?] = [:]

    func images(_ key: Key) -> [MiniBoxLuminanceImage]?? { entries[key] }

    func store(_ images: [MiniBoxLuminanceImage]?, for key: Key) {
        if entries.count > 8 { entries.removeAll() }
        entries[key] = .some(images)
    }
}

/// A zero-size view that tells a `MiniBoxDesktopTone` which window it is in.
struct MiniBoxDesktopToneProbe: NSViewRepresentable {
    let tone: MiniBoxDesktopTone

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.tone = tone
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.tone = tone
    }

    static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
        view.tone?.track(nil)
    }

    final class ProbeView: NSView {
        weak var tone: MiniBoxDesktopTone?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tone?.track(window)
        }
    }
}

private struct MiniBoxDesktopLuminanceKey: EnvironmentKey { static let defaultValue: Double? = nil }

public extension EnvironmentValues {
    /// Draws the glass for this desktop luminance whatever the wallpaper is: offscreen renders and tests.
    var miniboxDesktopLuminance: Double? {
        get { self[MiniBoxDesktopLuminanceKey.self] }
        set { self[MiniBoxDesktopLuminanceKey.self] = newValue }
    }
}

/// The glass a backdrop draws: the adaptive veil, animated, with the probe that reads the wallpaper.
/// `sampling` is false in offscreen previews: they never read the real wallpaper and draw the white-desktop look
/// unless `miniboxDesktopLuminance` says otherwise. Until the first reading the glass is the white-desktop look too.
public struct MiniBoxAdaptiveVeilLayer<Content: View>: View {
    @Environment(\.miniboxDesktopLuminance) private var forced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tone = MiniBoxDesktopTone()
    let level: Double
    let surface: MiniBoxGlassSurface
    let sampling: Bool
    let content: (MiniBoxGlassVeil) -> Content

    public init(level: Double, surface: MiniBoxGlassSurface, sampling: Bool,
                @ViewBuilder content: @escaping (MiniBoxGlassVeil) -> Content) {
        self.level = level
        self.surface = surface
        self.sampling = sampling
        self.content = content
    }

    public var body: some View {
        let luminance = forced ?? (sampling ? tone.luminance : nil) ?? 1
        let veil = MiniBoxAdaptiveGlass.veil(desktopLuminance: luminance, level: level, surface: surface)
        content(veil)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: veil)
            .background { if sampling && forced == nil { MiniBoxDesktopToneProbe(tone: tone) } }
    }
}
