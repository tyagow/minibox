import ActivityKit
import SwiftUI
import WidgetKit

// Dynamic Island + Lock Screen presentation of the aggregate Radar state.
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
                .activityBackgroundTint(MobileObsidian.canvas)
                .activitySystemActionForegroundColor(MobileObsidian.ink)
                .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text("Radar").font(.caption.weight(.semibold)).foregroundStyle(MobileObsidian.muted)
                    } icon: {
                        RadarGlyph(state: state, isStale: stale)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(RadarFormat.age(state.updatedAt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MobileObsidian.muted)
                }
                DynamicIslandExpandedRegion(.center) {
                    if stale {
                        Text("Atualize o Radar")
                            .font(.headline)
                            .foregroundStyle(MobileObsidian.amber)
                    } else if state.hideCounts {
                        Text("Radar ativo").font(.headline).foregroundStyle(MobileObsidian.ink)
                    } else {
                        Text(state.decisionsLine)
                            .font(.headline)
                            .foregroundStyle(state.pendingDecisions > 0 ? MobileObsidian.amber : MobileObsidian.ink)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !stale && !state.hideCounts {
                        Text(state.agentsLine)
                            .font(.subheadline)
                            .foregroundStyle(MobileObsidian.muted)
                    }
                }
            } compactLeading: {
                RadarGlyph(state: state, isStale: stale)
            } compactTrailing: {
                RadarCompactCount(state: state, isStale: stale)
            } minimal: {
                RadarCompactCount(state: state, isStale: stale)
            }
            .widgetURL(Self.openURL)
            .keylineTint(MobileObsidian.emerald)
        }
    }
}

private enum RadarFormat {
    static func age(_ date: Date) -> String {
        let seconds = max(0, Date.now.timeIntervalSince(date))
        if seconds < 45 { return "agora" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min" }
        return "\(Int(seconds / 3_600)) h"
    }
}

private struct RadarGlyph: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Image(systemName: isStale ? "antenna.radiowaves.left.and.right.slash" : "antenna.radiowaves.left.and.right")
            .foregroundStyle(isStale ? MobileObsidian.amber : (state.pendingDecisions > 0 ? MobileObsidian.amber : MobileObsidian.emerald))
            .accessibilityLabel(isStale ? "Radar desatualizado" : "Radar")
    }
}

private struct RadarCompactCount: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if isStale {
                Image(systemName: "arrow.clockwise").foregroundStyle(MobileObsidian.amber)
                    .accessibilityLabel("Atualize o Radar")
            } else if state.hideCounts {
                Image(systemName: "eye.slash").foregroundStyle(MobileObsidian.muted)
                    .accessibilityLabel("Contagem oculta")
            } else {
                Text("\(state.pendingDecisions)")
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(state.pendingDecisions > 0 ? MobileObsidian.amber : MobileObsidian.ink)
                    .accessibilityLabel(state.decisionsLine)
            }
        }
    }
}

private struct RadarLockScreenView: View {
    let state: RadarActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: MobileObsidian.Spacing.md) {
            RadarGlyph(state: state, isStale: isStale)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(MobileObsidian.inset, in: Circle())
            VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                if isStale {
                    Text("Atualize o Radar")
                        .font(.headline)
                        .foregroundStyle(MobileObsidian.amber)
                    Text("Última leitura há \(RadarFormat.age(state.updatedAt))")
                        .font(.subheadline)
                        .foregroundStyle(MobileObsidian.muted)
                } else if state.hideCounts {
                    Text("Radar ativo").font(.headline).foregroundStyle(MobileObsidian.ink)
                    Text("Toque para abrir").font(.subheadline).foregroundStyle(MobileObsidian.muted)
                } else {
                    Text(state.decisionsLine)
                        .font(.headline)
                        .foregroundStyle(state.pendingDecisions > 0 ? MobileObsidian.amber : MobileObsidian.ink)
                    Text("\(state.agentsLine) · \(RadarFormat.age(state.updatedAt))")
                        .font(.subheadline)
                        .foregroundStyle(MobileObsidian.muted)
                }
            }
            Spacer(minLength: 0)
            Text("MiniBox")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(MobileObsidian.muted)
        }
        .padding(MobileObsidian.Spacing.md)
        .accessibilityElement(children: .combine)
    }
}
