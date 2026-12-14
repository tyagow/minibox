import MiniBoxCore
import SwiftUI

/// Direction A (Crystal Glass) 1-click floating capsule pill for switching between
/// `Área` · `Janela` · `Monitor`. Safe to float inside `SnapShotPage` and directly
/// at the top center of the `.screenSaver` capture overlay (zero AppKit menus/popovers).
public struct CaptureModePicker: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var activePillNamespace

    @Binding public var selection: SnapShotCaptureMode
    public var compact: Bool
    public var showsFloatingTooltip: Bool
    public var onSelect: (@MainActor (SnapShotCaptureMode) -> Void)?

    @State private var hoveredMode: SnapShotCaptureMode?

    public init(
        selection: Binding<SnapShotCaptureMode>,
        compact: Bool = false,
        showsFloatingTooltip: Bool = true,
        onSelect: (@MainActor (SnapShotCaptureMode) -> Void)? = nil
    ) {
        self._selection = selection
        self.compact = compact
        self.showsFloatingTooltip = showsFloatingTooltip
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(spacing: metrics.space(8)) {
            capsuleBar

            if showsFloatingTooltip, let hoveredMode {
                floatingTooltip(for: hoveredMode)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.84), value: selection)
        .animation(.easeOut(duration: 0.13), value: hoveredMode)
    }

    private var capsuleBar: some View {
        HStack(spacing: metrics.space(3)) {
            ForEach(SnapShotCaptureMode.allCases) { mode in
                modeSegment(mode)
            }
        }
        .padding(metrics.space(4))
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(Palette.glassBacking)

                // Crystal top specular sheen
                Capsule(style: .continuous)
                    .fill(Palette.topSheen)
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Palette.outerRim, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(0.46), radius: 18, x: 0, y: 8)
        .shadow(color: Color.black.opacity(0.28), radius: 2, x: 0, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modo de captura")
    }

    private func modeSegment(_ mode: SnapShotCaptureMode) -> some View {
        let isSelected = selection == mode
        let isHovered = hoveredMode == mode

        return Button {
            select(mode)
        } label: {
            HStack(spacing: metrics.space(compact ? 5 : 6)) {
                Image(systemName: mode.symbolName)
                    .font(metrics.font(compact ? 11.5 : 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Palette.accentBlue : (isHovered ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted))

                Text(mode.title)
                    .font(metrics.font(compact ? 12 : 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? MiniBoxTheme.Obsidian.ink : (isHovered ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted))
                    .lineLimit(1)
            }
            .padding(.horizontal, metrics.space(compact ? 11 : 14))
            .frame(minHeight: metrics.space(compact ? 30 : 32))
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Palette.activeFill)
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Palette.activeRim, lineWidth: 1)
                        }
                        .shadow(color: Palette.accentBlue.opacity(0.18), radius: 8, x: 0, y: 2)
                        .matchedGeometryEffect(id: "active-capture-mode", in: activePillNamespace)
                } else if isHovered {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.065))
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredMode = mode
            } else if hoveredMode == mode {
                hoveredMode = nil
            }
        }
        .help("\(mode.title) (\(mode.keycapHint)) — \(mode.tooltip)")
        .accessibilityLabel(mode.title)
        .accessibilityHint(mode.tooltip)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func floatingTooltip(for mode: SnapShotCaptureMode) -> some View {
        HStack(spacing: metrics.space(6)) {
            Text(mode.title)
                .font(metrics.font(11.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)

            Text(mode.keycapHint)
                .font(metrics.font(10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.accentBlue)
                .padding(.horizontal, metrics.space(5))
                .padding(.vertical, metrics.space(1.5))
                .background(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )

            Text("·")
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(MiniBoxTheme.Obsidian.faint)

            Text(mode.tooltip)
                .font(metrics.font(11.5, weight: .regular))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .lineLimit(1)
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(6))
        .background(
            Capsule(style: .continuous)
                .fill(Palette.tooltipFill)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Palette.outerRim, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.36), radius: 10, x: 0, y: 4)
        .allowsHitTesting(false)
    }

    private func select(_ mode: SnapShotCaptureMode) {
        selection = mode
        onSelect?(mode)
    }

    private enum Palette {
        // SnapShot signature crystal blue (#74CBE8, WCAG > 9:1 on dark glass)
        static let accentBlue = Color(red: 0.455, green: 0.796, blue: 0.910)
        static let glassBacking = Color(red: 0.055, green: 0.062, blue: 0.082).opacity(0.92)
        static let tooltipFill = Color(red: 0.068, green: 0.076, blue: 0.098).opacity(0.95)

        static let topSheen = LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.085), location: 0.0),
                .init(color: Color.white.opacity(0.015), location: 0.42),
                .init(color: Color.clear, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        static let outerRim = LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.24), location: 0.0),
                .init(color: Color.white.opacity(0.09), location: 0.45),
                .init(color: Color.white.opacity(0.06), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        static let activeFill = LinearGradient(
            stops: [
                .init(color: Color(red: 0.125, green: 0.165, blue: 0.215), location: 0.0),
                .init(color: Color(red: 0.092, green: 0.120, blue: 0.162), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        static let activeRim = LinearGradient(
            stops: [
                .init(color: accentBlue.opacity(0.55), location: 0.0),
                .init(color: Color.white.opacity(0.14), location: 0.55),
                .init(color: accentBlue.opacity(0.18), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
