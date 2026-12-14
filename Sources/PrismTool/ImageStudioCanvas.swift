import AppKit
import ImageIO
import MiniBoxCore
import SwiftUI

// MARK: - Layout

/// Where the parts of the canvas sit: the header on top, the tool rail on the right, the version strip and the
/// composer at the bottom, and the picture in the room that is left. Pure, so it is tested without a window.
struct ImageStudioCanvasLayout: Equatable {
    var header: CGRect
    var heroArea: CGRect
    var hero: CGRect
    var rail: CGRect?
    var strip: CGRect?
    var composer: CGRect

    static let margin: CGFloat = 16
    static let gap: CGFloat = 14
    static let headerHeight: CGFloat = 52
    static let railWidth: CGFloat = 50
    static let composerHeight: CGFloat = 54
    static let stripHeight: CGFloat = 88

    static func make(canvas: CGSize, imageAspect: CGFloat?, showsRail: Bool, showsStrip: Bool) -> ImageStudioCanvasLayout {
        let m = margin
        let width = max(1, canvas.width), height = max(1, canvas.height)
        let railReserve = showsRail ? railWidth + gap : 0
        let composer = CGRect(x: m, y: height - m - composerHeight, width: max(1, width - 2 * m), height: composerHeight)
        let header = CGRect(x: m, y: m, width: max(1, width - 2 * m - railReserve), height: headerHeight)
        let rail = showsRail ? CGRect(x: width - m - railWidth, y: m, width: railWidth, height: max(1, composer.minY - gap - m)) : nil
        let strip = showsStrip
            ? CGRect(x: m, y: composer.minY - gap - stripHeight, width: max(1, width - 2 * m - railReserve), height: stripHeight)
            : nil
        let bottom = (strip?.minY ?? composer.minY) - gap
        let top = header.maxY + 8
        let area = CGRect(x: m, y: top, width: max(1, width - 2 * m - railReserve), height: max(1, bottom - top))
        let aspect = imageAspect.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1.6
        return ImageStudioCanvasLayout(header: header, heroArea: area, hero: fit(aspect, in: area), rail: rail, strip: strip,
                                       composer: composer)
    }

    static func fit(_ aspect: CGFloat, in box: CGRect) -> CGRect {
        var width = box.width, height = width / aspect
        if height > box.height { height = box.height; width = height * aspect }
        return CGRect(x: (box.midX - width / 2).rounded(), y: (box.midY - height / 2).rounded(), width: width.rounded(), height: height.rounded())
    }

    /// The composer drops its separate pills as the canvas narrows.
    enum ComposerMode: Equatable { case wide, medium, compact }

    static func composerMode(_ width: CGFloat) -> ComposerMode {
        width >= 880 ? .wide : width >= 600 ? .medium : .compact
    }
}

// MARK: - Image cache

/// Decoded pictures of the canvas, so a redraw never decodes the same version twice.
enum StudioImageCache {
    nonisolated(unsafe) private static let images = NSCache<NSUUID, NSImage>()

    @MainActor static func image(_ version: ImageStudioVersion) -> NSImage? {
        if let cached = images.object(forKey: version.id as NSUUID) { return cached }
        guard let image = NSImage(data: version.imageData) else { return nil }
        images.setObject(image, forKey: version.id as NSUUID)
        return image
    }

    /// Decodes every pixel now, off the main actor, so the first draw of a big picture costs nothing on screen.
    nonisolated static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    @MainActor static func store(_ image: CGImage, id: UUID) {
        images.setObject(NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)), forKey: id as NSUUID)
    }

    @MainActor static func aspect(_ version: ImageStudioVersion) -> CGFloat? {
        guard let size = ChatImageStudioState.pixelSize(of: version.imageData), size.height > 0 else { return nil }
        return size.width / size.height
    }
}

// MARK: - Hero

/// The picture: zoom, the before/after curtain, the mask brush and the crop, in a rounded glass frame.
struct ImageStudioHeroView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    let version: ImageStudioVersion
    let size: CGSize

    var body: some View {
        let image = StudioImageCache.image(version)
        let shown = CGSize(width: size.width * state.zoom, height: size.height * state.zoom)
        let shape = RoundedRectangle(cornerRadius: StudioDusk.cardRadius + 2, style: .continuous)
        ZStack {
            ScrollView([.horizontal, .vertical], showsIndicators: state.zoom > 1) {
                ImageStudioStage(state: state, image: image, size: shown)
                    .frame(minWidth: size.width, minHeight: size.height)
            }
            .scrollDisabled(state.zoom <= 1 || state.isMaskBrushActive || state.cropRect != nil)
            .id(version.id)
            .transition(.opacity)
            if state.cropRect != nil {
                ImageStudioCropOverlay(state: state, size: size,
                                       imagePixels: ChatImageStudioState.pixelSize(of: version.imageData) ?? size)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(StudioDusk.rim, lineWidth: 0.75))
        .background(shape.fill(Color.black.opacity(0.25)).shadow(color: .black.opacity(0.5), radius: 30, y: 16))
        .overlay(alignment: .topLeading) { if state.cropRect == nil { compareTags } }
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : .easeInOut(duration: 0.24), value: version.id)
        .animation(StudioDusk.spring(reduceMotion), value: state.cropRect != nil)
    }

    @ViewBuilder private var compareTags: some View {
        if state.isComparingBeforeAfter, let before = state.compareVersion {
            HStack {
                tag(before.label)
                Spacer(minLength: 8)
                tag(version.label)
            }
            .padding(12)
            .allowsHitTesting(false)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
            .padding(.horizontal, 11).frame(height: 26)
            .background(Capsule(style: .circular).fill(StudioDusk.insetSRGB.color.opacity(0.86)))
            .overlay(Capsule(style: .circular).strokeBorder(StudioDusk.rim, lineWidth: 0.75))
    }
}

/// The picture at its shown size, with the curtain and the mask. Points go to the state in 0...1 image space.
struct ImageStudioStage: View {
    @Bindable var state: ChatImageStudioState
    let image: NSImage?
    let size: CGSize
    @State private var isDraggingStroke = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).antialiased(true)
                    .frame(width: size.width, height: size.height)
                if state.isComparingBeforeAfter, state.cropRect == nil, let before = state.compareVersion.flatMap(StudioImageCache.image) {
                    curtain(before: before)
                }
                maskOverlay
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 28, weight: .light)).foregroundStyle(StudioDusk.faint)
                    Text("Sem imagem").font(.system(size: 12)).foregroundStyle(StudioDusk.muted)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func curtain(before: NSImage) -> some View {
        let x = size.width * state.splitPosition
        return ZStack(alignment: .topLeading) {
            Image(nsImage: before).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .mask(alignment: .leading) { Rectangle().frame(width: x) }
            Rectangle().fill(Color.white.opacity(0.95)).frame(width: 1.5, height: size.height)
                .shadow(color: .white.opacity(0.8), radius: 4).shadow(color: StudioDusk.accent.opacity(0.6), radius: 10)
                .offset(x: x - 0.75)
            Circle().fill(StudioDusk.panelTopSRGB.color.opacity(0.92))
                .overlay(Circle().strokeBorder(StudioDusk.rim, lineWidth: 1))
                .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).foregroundStyle(StudioDusk.ink))
                .frame(width: 34, height: 34)
                .shadow(color: .black.opacity(0.45), radius: 8)
                .offset(x: x - 17, y: size.height / 2 - 17)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(!state.isMaskBrushActive)
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            state.splitPosition = ChatImageStudioState.clampSplit(value.location.x / max(1, size.width))
        })
        .accessibilityElement()
        .accessibilityLabel("Antes e depois")
        .accessibilityValue("\(Int(state.splitPosition * 100))%")
        .accessibilityAdjustableAction { direction in
            state.splitPosition += direction == .increment ? 0.05 : -0.05
        }
    }

    private var maskOverlay: some View {
        let strokes = state.maskStrokes
        let radii = state.maskStrokeWidths
        return Canvas { context, canvasSize in
            // A soft coral glow under a brighter core, so the mask reads as light on the photo.
            var glow = context
            glow.addFilter(.blur(radius: 9))
            for pass in 0..<2 {
                let ctx = pass == 0 ? glow : context
                let color = pass == 0 ? StudioDusk.coral.opacity(0.75) : StudioDusk.coral.opacity(0.5)
                for (index, stroke) in strokes.enumerated() where !stroke.isEmpty {
                    let radius = max(1, (index < radii.count ? radii[index] : 0.02) * canvasSize.width)
                    let points = stroke.map { CGPoint(x: $0.x * canvasSize.width, y: $0.y * canvasSize.height) }
                    var path = Path()
                    if points.count == 1 {
                        path.addEllipse(in: CGRect(x: points[0].x - radius, y: points[0].y - radius, width: radius * 2, height: radius * 2))
                        ctx.fill(path, with: .color(color))
                    } else {
                        path.addLines(points)
                        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .blendMode(.screen)
        .allowsHitTesting(state.isMaskBrushActive)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let point = CGPoint(x: value.location.x / max(1, size.width), y: value.location.y / max(1, size.height))
            if !isDraggingStroke {
                isDraggingStroke = true
                state.beginMaskStroke(at: point, imageWidth: size.width)
            } else {
                state.continueMaskStroke(to: point)
            }
        }.onEnded { _ in isDraggingStroke = false }, including: state.isMaskBrushActive ? .all : .none)
        .onContinuousHover { phase in
            guard state.isMaskBrushActive else { return }
            switch phase {
            case .active: NSCursor.crosshair.set()
            case .ended: NSCursor.arrow.set()
            }
        }
    }

    static func pixelSize(_ image: NSImage) -> CGSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    static func fit(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

// MARK: - Crop

/// The crop frame over the picture: the outside dims, thirds guide the eye, large round corners resize it,
/// and the inside moves it. An aspect preset alone already gives a good crop, so no drag is needed.
struct ImageStudioCropOverlay: View {
    @Bindable var state: ChatImageStudioState
    let size: CGSize
    let imagePixels: CGSize
    @State private var dragStart: CGRect?

    var body: some View {
        let unit = state.cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let rect = CGRect(x: unit.minX * size.width, y: unit.minY * size.height, width: unit.width * size.width, height: unit.height * size.height)
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.56), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            Path { path in
                for step in 1...2 {
                    let x = rect.minX + rect.width * CGFloat(step) / 3, y = rect.minY + rect.height * CGFloat(step) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY)); path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: y)); path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.42), lineWidth: 0.75)
            .allowsHitTesting(false)
            Rectangle().strokeBorder(Color.white.opacity(0.95), lineWidth: 1.5)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("studioCrop")).onChanged { value in
                    let start = dragStart ?? unit
                    dragStart = start
                    var moved = start
                    moved.origin.x += value.translation.width / max(1, size.width)
                    moved.origin.y += value.translation.height / max(1, size.height)
                    state.cropRect = ImageStudioImageOps.clampCrop(moved)
                }.onEnded { _ in dragStart = nil })
                .onContinuousHover { phase in
                    switch phase {
                    case .active: NSCursor.openHand.set()
                    case .ended: NSCursor.arrow.set()
                    }
                }
                .offset(x: rect.minX, y: rect.minY)
                .accessibilityLabel("Área do recorte")
            ForEach(0..<4, id: \.self) { corner in
                let point = Self.corner(corner, of: rect)
                Circle().fill(Color.white)
                    .overlay(Circle().strokeBorder(StudioDusk.accent.opacity(0.7), lineWidth: 1))
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.45), radius: 4)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("studioCrop")).onChanged { value in
                        let start = dragStart ?? unit
                        dragStart = start
                        let location = CGPoint(x: value.location.x / max(1, size.width), y: value.location.y / max(1, size.height))
                        state.cropRect = ImageStudioImageOps.dragCorner(corner, of: start, to: location, ratio: state.cropAspect.ratio,
                                                                       imageSize: imagePixels)
                    }.onEnded { _ in dragStart = nil })
                    // Inside the corner, so the rounded picture never cuts a handle in half.
                    .offset(x: point.x - 16 + (corner == 0 || corner == 3 ? 12 : -12), y: point.y - 16 + (corner < 2 ? 12 : -12))
                    .accessibilityLabel("Canto do recorte")
            }
            Text(cropLabel(unit)).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(StudioDusk.ink)
                .padding(.horizontal, 9).frame(height: 22)
                .background(Capsule(style: .circular).fill(StudioDusk.insetSRGB.color.opacity(0.88)))
                // Right of the bottom-left handle, so the handle never covers the size.
                .offset(x: rect.minX + 34, y: max(6, rect.maxY - 33))
                .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: "studioCrop")
    }

    private func cropLabel(_ unit: CGRect) -> String {
        let pixels = ImageStudioImageOps.pixelRect(normalized: unit, width: Int(imagePixels.width), height: Int(imagePixels.height))
        return "\(Int(pixels.width))×\(Int(pixels.height))"
    }

    static func corner(_ index: Int, of rect: CGRect) -> CGPoint {
        switch index {
        case 0: CGPoint(x: rect.minX, y: rect.minY)
        case 1: CGPoint(x: rect.maxX, y: rect.minY)
        case 2: CGPoint(x: rect.maxX, y: rect.maxY)
        default: CGPoint(x: rect.minX, y: rect.maxY)
        }
    }
}

// MARK: - Version strip

/// Every version of the open picture, oldest first, joined by a thin line. One click switches the canvas.
struct ImageStudioVersionStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    let cache: ImageStudioThumbnailCache
    /// A narrow canvas shows the compare button as an icon.
    var compact = false

    static let thumb = CGSize(width: 76, height: 50)

    var body: some View {
        HStack(spacing: 12) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(state.versions.enumerated()), id: \.element.id) { index, version in
                            if index > 0 {
                                Rectangle().fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.42), .white.opacity(0.18)],
                                                                startPoint: .leading, endPoint: .trailing))
                                    .frame(width: 18, height: 1)
                                    .frame(height: Self.thumb.height)
                            }
                            VersionChip(version: version, library: state.library, cache: cache, isSelected: version.id == state.selectedVersion?.id,
                                        isBefore: state.isComparingBeforeAfter && version.id == state.compareVersion?.id) {
                                withAnimation(StudioDusk.spring(reduceMotion)) { state.select(version.id) }
                            }
                            .id(version.id)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                }
                // Soft edges: a version that scrolls away fades instead of being cut.
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                    }
                }
                .onChange(of: state.selectedVersionID, initial: true) { _, id in
                    guard let id else { return }
                    withAnimation(StudioDusk.spring(reduceMotion)) { reader.scrollTo(id, anchor: .center) }
                }
            }
            if state.canCompare {
                Button {
                    withAnimation(StudioDusk.spring(reduceMotion)) { state.isComparingBeforeAfter.toggle() }
                } label: {
                    if compact {
                        Image(systemName: "rectangle.split.2x1").accessibilityLabel("Antes / Depois")
                    } else {
                        Label("Antes / Depois", systemImage: "rectangle.split.2x1")
                    }
                }
                .buttonStyle(StudioCapsuleButtonStyle(primary: state.isComparingBeforeAfter, height: 32))
                .miniBoxTooltip("Comparar com a versão anterior")
            }
        }
        .padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 3)
        .studioPanel(radius: 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Versões")
    }
}

private struct VersionChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let version: ImageStudioVersion
    let library: ImageStudioLibrary?
    let cache: ImageStudioThumbnailCache
    let isSelected: Bool
    let isBefore: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: StudioDusk.thumbRadius, style: .continuous)
        Button(action: action) {
            VStack(spacing: 5) {
                // The library's small thumbnail file when there is one, so a long family never decodes every full picture.
                StudioThumbnail(source: library.flatMap { lib in lib.item(version.id).map { .library(lib, $0) } }
                                    ?? .data(version.id, version.imageData), cache: cache)
                    .frame(width: ImageStudioVersionStrip.thumb.width, height: ImageStudioVersionStrip.thumb.height)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(isSelected ? StudioDusk.accent : isBefore ? Color.white.opacity(0.6) : Color.white.opacity(0.14),
                                                lineWidth: isSelected ? 2 : 0.75))
                    // A small glow that stays inside the strip, so its scroll edge never cuts it square.
                    .shadow(color: isSelected ? StudioDusk.accent.opacity(0.5) : .black.opacity(isHovering ? 0.4 : 0.2),
                            radius: isSelected ? 5 : 4, y: isHovering ? 3 : 1)
                    .offset(y: isHovering && !reduceMotion ? -2 : 0)
                Text(version.label).font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StudioDusk.ink : StudioDusk.muted).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(StudioDusk.spring(reduceMotion, response: 0.26), value: isHovering)
        .animation(StudioDusk.spring(reduceMotion), value: isSelected)
        .miniBoxTooltip(version.prompt ?? version.modelDisplayName)
        .accessibilityLabel(version.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
