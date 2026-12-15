import CoreGraphics
import MiniBoxCore
import SwiftUI

/// A thumbnail that loads off the main thread. It is never an empty box: until the picture is there it shows a soft lit
/// tile with a sheen that sweeps across (still under Reduce Motion), then fades to the picture. A picture that cannot be
/// read keeps the tile with a faint photo mark. The library grid, the slim strip, the floating library and the version
/// strip all use it.
struct StudioThumbnail: View {
    enum Source {
        case library(ImageStudioLibrary, ImageStudioLibraryItem)
        case data(UUID, Data)

        var id: UUID {
            switch self {
            case .library(_, let item): item.id
            case .data(let id, _): id
            }
        }
    }

    /// What the thumbnail shows.
    enum Phase: Equatable, Sendable {
        /// The placeholder with its sheen: the picture is on its way.
        case loading
        /// The picture.
        case loaded
        /// The placeholder with a photo mark: the picture could not be read.
        case failed
    }

    let source: Source
    let cache: ImageStudioThumbnailCache
    /// The picture this view loaded, with the id it belongs to, so a reused view never shows another item's picture.
    @State private var loaded: LoadedThumbnail?
    @State private var failedID: UUID?

    var body: some View {
        let image = shownImage
        let phase = Self.phase(hasImage: image != nil, failed: failedID == source.id)
        ZStack { content(image, failed: phase == .failed) }
            .animation(.easeOut(duration: 0.22), value: phase)
            .task(id: source.id) { await load() }
    }

    nonisolated static func phase(hasImage: Bool, failed: Bool) -> Phase {
        hasImage ? .loaded : failed ? .failed : .loading
    }

    /// The picture for the current item: the one this view loaded, else the shared cache (filled by the library too).
    private var shownImage: CGImage? {
        if let loaded, loaded.id == source.id { return loaded.image }
        return cache.cached(source.id)
    }

    @ViewBuilder
    private func content(_ image: CGImage?, failed: Bool) -> some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().interpolation(.medium).scaledToFill()
                .transition(.opacity)
        } else {
            StudioThumbnailPlaceholder(isFailed: failed)
                .transition(.opacity)
        }
    }

    private func load() async {
        let id = source.id
        guard shownImage == nil else { return }
        let image = await Self.loadImage(source, cache: cache)
        guard !Task.isCancelled, id == source.id else { return }
        if let image {
            loaded = LoadedThumbnail(id: id, image: image)
        } else {
            failedID = id
        }
    }

    /// The thumbnail of `source`: from memory, the thumbnail file, or a decode of the picture. Nil when none can be read.
    static func loadImage(_ source: Source, cache: ImageStudioThumbnailCache) async -> CGImage? {
        switch source {
        case .library(let library, let item):
            await cache.load(id: item.id, imageURL: library.imageURL(item), thumbnailURL: library.thumbnailURL(item.id))
        case .data(let id, let data):
            await cache.load(id: id, data: data)
        }
    }
}

private struct LoadedThumbnail {
    let id: UUID
    let image: CGImage
}

/// The tile a thumbnail shows until its picture is there: a little lighter than the glass around it, so it reads as a
/// picture to come and not as a hole, with a soft diagonal sheen. The sheen sweeps across every 1.8 s; under Reduce
/// Motion it stays still in the middle.
struct StudioThumbnailPlaceholder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isFailed = false

    nonisolated static let period: Double = 1.8

    var body: some View {
        ZStack {
            base
            if isFailed { failedMark } else { sheen }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    /// Where the middle of the sheen sits, as a share of the width, `seconds` into the loop: it enters at the left edge
    /// and leaves past the right one. Under Reduce Motion it stays in the middle.
    nonisolated static func sheenCenter(at seconds: Double, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0.5 }
        let phase = (seconds / period).truncatingRemainder(dividingBy: 1)
        return -0.5 + 2 * phase
    }

    private var base: some View {
        LinearGradient(colors: [StudioDusk.panelTopSRGB.color, StudioDusk.panelSRGB.color], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.06)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var sheen: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { (context: TimelineViewDefaultContext) in
            GeometryReader { (proxy: GeometryProxy) in
                sheenBand(size: proxy.size,
                          center: Self.sheenCenter(at: context.date.timeIntervalSinceReferenceDate, reduceMotion: reduceMotion))
            }
        }
    }

    private func sheenBand(size: CGSize, center: Double) -> some View {
        let band = max(size.width, size.height) * 0.6
        return LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(0.16), Color.white.opacity(0)],
                              startPoint: .leading, endPoint: .trailing)
            .frame(width: band, height: size.height * 2)
            .rotationEffect(.degrees(18))
            .position(x: size.width * center, y: size.height / 2)
    }

    private var failedMark: some View {
        GeometryReader { (proxy: GeometryProxy) in
            Image(systemName: "photo").resizable().scaledToFit()
                .foregroundStyle(StudioDusk.faint.opacity(0.75))
                .frame(width: min(proxy.size.width, proxy.size.height) * 0.34)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }
}
