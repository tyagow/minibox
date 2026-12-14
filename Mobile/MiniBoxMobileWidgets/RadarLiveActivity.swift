import ActivityKit
import SwiftUI
import WidgetKit

// Dynamic Island + Lock Screen presentation of the aggregate Radar state, in the Radar's glass and voice:
// a short human headline first ("2 decisões precisam de você"), then "agentes · idade".
// Coral only when something needs Tiago; mint when nothing does. Always the solid glass step: the Lock Screen
// has its own look and needs no switch.
// The extension cannot fetch: it renders only what the app last wrote.
// `context.isStale` replaces every number with "Atualize o Radar".
// The tap opens the app with a fixed URL that carries no capability or item identifier.

@main
struct MiniBoxMobileWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RadarLiveActivity()
    }
}

struct RadarLiveActivity: Widget {
    static let openURL = URL(string: "minibox-mobile://radar")!

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RadarActivityAttributes.self) { context in
            RadarLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Veto.canvas)
                .activitySystemActionForegroundColor(Veto.ink)
                .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RadarGlyph(state: state, isStale: stale)
                        .font(.title3.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .background(RadarTone(state: state, isStale: stale).color.opacity(0.18), in: Circle())
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !stale && !state.hideCounts && state.pendingDecisions > 0 {
                        Text("\(state.pendingDecisions)")
                            .font(.title.weight(.bold).monospacedDigit())
                            .foregroundStyle(Veto.coral)
                            .padding(.trailing, 6)
                            .accessibilityHidden(true)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    RadarHeadline(state: state, isStale: stale)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(stale ? "Última leitura há \(state.age())" : state.hideCounts ? "Toque para abrir" : state.detailLine())
                            .font(.subheadline)
                            .foregroundStyle(Veto.mist)
                        Spacer(minLength: 0)
                        Text("Abrir Radar")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Veto.darkInk)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Veto.pearl, in: Capsule())
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                RadarGlyph(state: state, isStale: stale)
            } compactTrailing: {
                RadarCompactCount(state: state, isStale: stale)
            } minimal: {
                RadarCompactCount(state: state, isStale: stale)
            }
            .widgetURL(Self.openURL)
            .keylineTint(RadarTone(state: state, isStale: stale).color)
        }
    }
}

/// Coral = something needs Tiago. Amber = the numbers are old. Mint = nothing needs him.
struct RadarTone {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var color: Color {
        if isStale { return Veto.amber }
        if state.hideCounts { return Veto.mist }
        return state.pendingDecisions > 0 ? Veto.coral : Veto.mint
    }
}

private struct RadarGlyph: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Image(systemName: isStale ? "antenna.radiowaves.left.and.right.slash" : "dot.radiowaves.left.and.right")
            .foregroundStyle(RadarTone(state: state, isStale: isStale).color)
            .accessibilityLabel(isStale ? "Radar desatualizado" : "Radar")
    }
}

private struct RadarHeadline: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale {
            Text("Atualize o Radar").foregroundStyle(Veto.amber)
        } else if state.hideCounts {
            Text("Radar ativo").foregroundStyle(Veto.ink)
        } else {
            Text(state.decisionsLine).foregroundStyle(state.pendingDecisions > 0 ? Veto.ink : Veto.pearl)
        }
    }
}

private struct RadarCompactCount: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if isStale {
                Image(systemName: "arrow.clockwise").foregroundStyle(Veto.amber)
                    .accessibilityLabel("Atualize o Radar")
            } else if state.hideCounts {
                Image(systemName: "eye.slash").foregroundStyle(Veto.mist)
                    .accessibilityLabel("Contagem oculta")
            } else if state.pendingDecisions == 0 {
                Image(systemName: "checkmark").foregroundStyle(Veto.mint)
                    .accessibilityLabel(state.decisionsLine)
            } else {
                Text("\(state.pendingDecisions)")
                    .font(.body.monospacedDigit().weight(.bold))
                    .foregroundStyle(Veto.coral)
                    .accessibilityLabel(state.decisionsLine)
            }
        }
    }
}

private struct RadarLockScreenView: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let tone = RadarTone(state: state, isStale: isStale).color
        HStack(alignment: .center, spacing: Veto.Spacing.md) {
            RadarGlyph(state: state, isStale: isStale)
                .font(.title2.weight(.semibold))
                .frame(width: 46, height: 46)
                .background(tone.opacity(0.18), in: Circle())
                .overlay(Circle().strokeBorder(tone.opacity(0.45), lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                RadarHeadline(state: state, isStale: isStale)
                    .font(.headline)
                Text(isStale ? "Última leitura há \(state.age())" : state.hideCounts ? "Toque para abrir" : state.detailLine())
                    .font(.subheadline)
                    .foregroundStyle(Veto.mist)
            }
            Spacer(minLength: 0)
            if !isStale && !state.hideCounts && state.pendingDecisions > 0 && !type.isAccessibilitySize {
                Text("\(state.pendingDecisions)")
                    .font(.largeTitle.weight(.bold).monospacedDigit())
                    .foregroundStyle(Veto.coral)
                    .accessibilityHidden(true)
            } else if !type.isAccessibilitySize {
                Text("Veto")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Veto.mist)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(Veto.Spacing.md)
        .background(Veto.stage)
        .overlay(alignment: .leading) {
            if !isStale && !state.hideCounts && state.pendingDecisions > 0 {
                Rectangle().fill(Veto.coral).frame(width: 4)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
