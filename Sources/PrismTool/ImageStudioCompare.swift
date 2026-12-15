import MiniBoxCore
import SwiftUI

// MARK: - Compare modes

/// The two ways to compare the open version with the one it was made from. Each has its own drawn glyph, so the two
/// buttons differ at a glance and not only in their tooltips.
enum ImageStudioCompareMode: String, CaseIterable, Identifiable, Sendable {
    /// One picture with a divider to drag: the earlier version on one side, the open one on the other.
    case beforeAfter
    /// The two versions in two separate frames.
    case sideBySide

    var id: String { rawValue }

    /// The name of the drawn glyph. Two modes never share one.
    var glyphName: String {
        switch self {
        case .beforeAfter: "wipe.divider.handle"
        case .sideBySide: "two.separate.panes"
        }
    }

    /// The tooltip, which is also the button's accessibility label.
    var tooltip: String {
        switch self {
        case .beforeAfter: "Antes e depois: comparar com a versão anterior"
        case .sideBySide: "Ver A e B lado a lado"
        }
    }
}

extension ChatImageStudioState {
    /// Whether `mode` is the comparison on screen. Side by side wins when both flags are set.
    func isCompareModeOn(_ mode: ImageStudioCompareMode) -> Bool {
        switch mode {
        case .beforeAfter: isComparingBeforeAfter && !pro.isSideBySide
        case .sideBySide: pro.isSideBySide
        }
    }

    /// Turns `mode` on, or off when it is on. The two modes never show together: turning one on turns the other off.
    func toggleCompareMode(_ mode: ImageStudioCompareMode) {
        let turnOn = !isCompareModeOn(mode)
        switch mode {
        case .beforeAfter:
            isComparingBeforeAfter = turnOn
            if turnOn { pro.isSideBySide = false }
        case .sideBySide:
            pro.isSideBySide = turnOn
            if turnOn { isComparingBeforeAfter = false }
        }
    }
}

// MARK: - Glyphs

/// The compare glyphs, drawn with shapes because SF Symbols has no wipe with a handle: Antes e depois is one frame,
/// its earlier half filled, crossed by a divider that stands out above and below with a round handle in the middle.
/// Lado a lado is two empty frames with a clear gap between them.
struct ImageStudioCompareGlyph: View {
    let mode: ImageStudioCompareMode
    let color: Color
    /// The glyph's width in points; the height is three quarters of it.
    let width: CGFloat

    var body: some View {
        switch mode {
        case .beforeAfter: wipe
        case .sideBySide: panes
        }
    }

    private var height: CGFloat { width * 0.75 }
    private var line: CGFloat { max(1.25, width * 0.09) }

    private var wipe: some View {
        let frame = RoundedRectangle(cornerRadius: height * 0.2, style: .continuous)
        return ZStack {
            frame.fill(color.opacity(0.45)).mask(alignment: .leading) { Rectangle().frame(width: width / 2) }
                .frame(width: width, height: height)
            frame.strokeBorder(color, lineWidth: line).frame(width: width, height: height)
            Capsule(style: .continuous).fill(color).frame(width: line * 1.1, height: height + width * 0.36)
            Circle().fill(color).frame(width: width * 0.38, height: width * 0.38)
        }
        .frame(width: width, height: height)
    }

    /// Two framed pictures, each with a small mountain, so they read as two pictures and never as two zeros.
    private var panes: some View {
        let gap = width * 0.16
        return HStack(spacing: gap) {
            pane(width: (width - gap) / 2)
            pane(width: (width - gap) / 2)
        }
        .frame(width: width, height: height)
    }

    private func pane(width paneWidth: CGFloat) -> some View {
        let frame = RoundedRectangle(cornerRadius: height * 0.14, style: .continuous)
        return ZStack {
            CompareGlyphMountain().fill(color).padding(line * 1.4)
            frame.strokeBorder(color, lineWidth: line)
        }
        .frame(width: paneWidth, height: height)
    }
}

/// A peak low in its rectangle: the usual mark of a picture.
private struct CompareGlyphMountain: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.48, y: rect.minY + rect.height * 0.42))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Button

/// A compare mode as an icon tool on the push button face, its name on hover. On, the face takes an accent tint and an
/// accent rim and the glyph turns accent, so the chosen mode reads as chosen without hovering.
struct StudioCompareButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mode: ImageStudioCompareMode
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.miniBoxSecondary)
            .controlSize(.large)
            .overlay { selection }
            .animation(StudioDusk.motion(reduceMotion), value: isOn)
            .miniBoxIconLabel(name: mode.tooltip, side: .top)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var label: some View {
        ImageStudioCompareGlyph(mode: mode, color: isOn ? StudioDusk.accent : StudioDusk.ink, width: 16 * metrics.text)
            // The large push button pads 14 pt on each side: a 2 pt frame makes it exactly as wide as tall.
            .frame(width: 2 * metrics.text, height: 12 * metrics.text)
    }

    @ViewBuilder private var selection: some View {
        if isOn {
            let radius = min(MiniBoxTheme.Radius.control * metrics.text, 15 * metrics.text)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(StudioDusk.accent.opacity(0.16))
                .overlay(shape.strokeBorder(StudioDusk.accent.opacity(0.9), lineWidth: 1.5))
                .shadow(color: StudioDusk.accent.opacity(0.35), radius: 6)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}
