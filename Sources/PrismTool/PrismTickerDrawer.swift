import MiniBoxCore
import SwiftUI

struct PrismTickerControls: View {
    private let bus = MiniBoxUnifiedSurfaceBus.shared

    var body: some View {
        HStack(spacing: 4) {
            MiniBoxContextButton()
            if let bridge = bus.bridge {
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    let count = bridge.feedSnapshot.pending
                    Button { bus.toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sidebar.right")
                            Text("Ticker")
                            if count > 0 {
                                Text("\(count)").monospacedDigit().foregroundStyle(.black)
                                    .padding(.horizontal, 5).background(.orange, in: Capsule())
                            }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 25)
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
            let width = min(size.size.width, max(350, min(430, size.size.width * 0.38)))
            // Only enter split mode when the remaining canvas strictly honors `minimumChatWidth`!
            let split = (size.size.width - width) >= minimumChatWidth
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
                        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.1)).frame(width: 1) }
                        .environment(\.colorScheme, .dark)
                }
            }
        }
    }
}
