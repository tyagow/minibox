import MiniBoxCore
import SwiftUI

struct PrismTickerControls: View {
    private let bus = MiniBoxUnifiedSurfaceBus.shared

    var body: some View {
        if let bridge = bus.bridge {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                HStack(spacing: 2) {
                    segment(.prismOnly, "Prism", "diamond.fill", "Só Prism · ⌘T alterna o Ticker")
                    segment(.split, "Juntos", "rectangle.split.2x1", "Prism e Ticker lado a lado")
                    segment(.tickerOnly, "Ticker", "bolt.fill", "Só Ticker · ⌘\\ alterna o Prism",
                            count: bridge.feedSnapshot.pending)
                }
                .padding(3)
                .background(.primary.opacity(0.07), in: Capsule())
            }
            .fixedSize()
            .background {
                Group {
                    Button("") { bus.toggle() }.keyboardShortcut("t", modifiers: .command)
                    Button("") { bus.togglePrismVisibility() }.keyboardShortcut("\\", modifiers: .command)
                }
                .frame(width: 0, height: 0)
                .opacity(0).accessibilityHidden(true)
            }
        }
    }

    private func segment(_ mode: MiniBoxWorkspacePaneMode, _ title: String, _ symbol: String,
                         _ hint: String, count: Int = 0) -> some View {
        let selected = bus.paneMode == mode
        return Button { bus.setPaneMode(mode) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title)
                if count > 0 {
                    Text("\(count)").monospacedDigit().foregroundStyle(.black)
                        .padding(.horizontal, 5).background(.orange, in: Capsule())
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary.opacity(selected ? 1 : 0.7))
            .padding(.horizontal, 10).frame(height: 25)
            .background(.primary.opacity(selected ? 0.17 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(hint)
    }
}

struct PrismTickerDrawer: ViewModifier {
    private let bus = MiniBoxUnifiedSurfaceBus.shared
    let historyWidth: CGFloat

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let available = proxy.size.width
            let bridge = bus.expanded && !bus.detached ? bus.bridge : nil
            let split = bridge != nil && bus.paneMode == .split && available >= 640
            let chatMinimum = min(320 + historyWidth, max(320, available - 320))
            let width = split
                ? bus.state.paneWidth(.rail, available: available, minimum: 320, otherMinimum: chatMinimum)
                : available
            HStack(spacing: 0) {
                if bridge == nil || split {
                    content
                        .frame(width: split ? available - width : available)
                        .frame(maxHeight: .infinity)
                        .clipped()
                }
                if let bridge {
                    bridge.makeRail()
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                        .background(Color(red: 0.085, green: 0.09, blue: 0.115))
                        .overlay(alignment: .leading) {
                            if split {
                                MiniBoxSplitDivider(state: bus.state, split: .rail, available: available,
                                                    minimum: 320, otherMinimum: chatMinimum)
                            }
                        }
                        .environment(\.colorScheme, .dark)
                }
            }
        }
    }
}
