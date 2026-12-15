import SwiftUI

/// Where the Radar's chrome landed in its window, for the layout tests (W16R): the lens segment, the content under
/// it and the rail. The app never sets one, so nothing is measured or kept there.
@MainActor final class TickerRadarFrameLog {
    /// Frames in the window's coordinates (top left), by the name passed to `tickerRadarFrame`.
    var frames: [String: CGRect] = [:]
}

private struct TickerRadarFrameLogKey: EnvironmentKey {
    static let defaultValue: TickerRadarFrameLog? = nil
}

extension EnvironmentValues {
    var tickerRadarFrameLog: TickerRadarFrameLog? {
        get { self[TickerRadarFrameLogKey.self] }
        set { self[TickerRadarFrameLogKey.self] = newValue }
    }
}

extension View {
    /// Records this view's frame under `name` when a test placed a `TickerRadarFrameLog` in the environment.
    func tickerRadarFrame(_ name: String) -> some View { modifier(TickerRadarFrameProbe(name: name)) }
}

private struct TickerRadarFrameProbe: ViewModifier {
    @Environment(\.tickerRadarFrameLog) private var log
    let name: String

    @ViewBuilder func body(content: Content) -> some View {
        if let log {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { log.frames[name] = $0 }
        } else {
            content
        }
    }
}
