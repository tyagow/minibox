import MiniBoxCore
import SwiftUI

struct PrismTickerControls: View {
    @Environment(\.miniboxScale) private var metrics
    private let bus = MiniBoxUnifiedSurfaceBus.shared

    var body: some View {
        HStack(spacing: metrics.space(4)) {
            MiniBoxContextButton()
            if let bridge = bus.bridge {
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    let count = bridge.feedSnapshot.pending
                    Button { bus.toggle() } label: {
                        HStack(spacing: metrics.space(5)) {
                            Image(systemName: "sidebar.right")
                            Text("Ticker")
                            if count > 0 {
                                Text("\(count)").monospacedDigit().foregroundStyle(.black)
                                    .padding(.horizontal, metrics.space(5)).background(.orange, in: Capsule())
                            }
                        }
                        .font(metrics.font(11, weight: .semibold))
                        .padding(.horizontal, metrics.space(9)).frame(minHeight: metrics.controlHeight(25))
                        .background(.primary.opacity(bus.expanded ? 0.14 : 0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("t", modifiers: .command)
                    .help(bus.detached ? "Consolidar no Prism (⌘T)" : "Mostrar ou ocultar Ticker (⌘T)")
                }
            }
        }
    }
}

struct PrismTickerDrawer: ViewModifier {
    private let bus = MiniBoxUnifiedSurfaceBus.shared
    var minimumChatWidth: CGFloat

    func body(content: Content) -> some View {
        GeometryReader { size in
            let available = size.size.width
            let split = available >= minimumChatWidth + 360
            let width = split
                ? bus.state.paneWidth(.rail, available: available, minimum: 360, otherMinimum: minimumChatWidth)
                : min(available, max(360, available * bus.state.ratio(.rail)))
            let open = bus.expanded && bus.bridge != nil
            ZStack(alignment: .trailing) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.trailing, open && split ? width : 0)
                if open, let bridge = bus.bridge {
                    if !split {
                        Color.black.opacity(0.48).onTapGesture { bus.toggle() }
                    }
                    bridge.makeRail()
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                        .background(Color(red: 0.085, green: 0.09, blue: 0.115))
                        .overlay(alignment: .leading) {
                            if split {
                                MiniBoxSplitDivider(state: bus.state, split: .rail, available: available,
                                                    minimum: 360, otherMinimum: minimumChatWidth)
                            }
                        }
                        .environment(\.colorScheme, .dark)
                }
            }
        }
    }
}
