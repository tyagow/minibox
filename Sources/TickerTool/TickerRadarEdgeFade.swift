import MiniBoxCore
import SwiftUI

/// Which edges of a scrolling Radar list fade (W16Q). The bottom fades while more content waits below, so a line is
/// never cut by a hard edge above the composer; the top fades once the list has scrolled, never on the first header.
struct TickerRadarFadeEdges: Equatable, Sendable {
    var top: Bool
    var bottom: Bool

    /// The fade's height at 1.0× text, in points.
    static let length: CGFloat = 24

    /// `offset`: how far the list has scrolled from its top; `visible`: the height on screen; `content`: the full height.
    static func at(offset: CGFloat, visible: CGFloat, content: CGFloat) -> Self {
        Self(top: offset > 1, bottom: content - offset - visible > 1)
    }
}

extension View {
    /// A soft 24 pt fade at the edges of a scrolling Radar list (Lista feed, Foco deck). See `TickerRadarFadeEdges`.
    func tickerRadarEdgeFade() -> some View { modifier(TickerRadarEdgeFade()) }
}

private struct TickerRadarEdgeFade: ViewModifier {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Before the first scroll report (and on macOS 14, which has none) only the bottom fades: the top is unscrolled.
    @State private var edges = TickerRadarFadeEdges(top: false, bottom: true)

    func body(content: Content) -> some View {
        tracked(content)
            .mask { TickerRadarFadeMask(edges: edges, length: TickerRadarFadeEdges.length * metrics.text) }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: edges)
    }

    @ViewBuilder private func tracked(_ content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: TickerRadarFadeEdges.self) { geometry in
                TickerRadarFadeEdges.at(offset: geometry.contentOffset.y + geometry.contentInsets.top,
                                        visible: geometry.containerSize.height,
                                        content: geometry.contentSize.height)
            } action: { _, value in
                edges = value
            }
        } else {
            content
        }
    }
}

private struct TickerRadarFadeMask: View {
    let edges: TickerRadarFadeEdges
    let length: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: edges.top ? length : 0)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: edges.bottom ? length : 0)
        }
    }
}
