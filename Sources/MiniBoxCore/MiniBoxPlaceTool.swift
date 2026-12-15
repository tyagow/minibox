import SwiftUI

/// The one name and the one picture of Teatro, in the Radar and in the Chat's canvas.
/// Never `arrow.up.left.and.arrow.down.right`: that picture means "fill the window" (Teatro's own green button,
/// the detached Radar's Maximizar).
public enum MiniBoxTheaterEntry {
    public static let title = "Teatro"
    public static let symbol = "theatermasks"
    public static let keycap = "⌘⇧T"
}

/// A tool that a place shows in the main window's glass bar while it is on screen, such as the Radar's Teatro.
/// The place owns the action; the main window only draws the icon in its bar, so the bar needs no knowledge of the place.
public struct MiniBoxPlaceTool: Equatable, Sendable, Identifiable {
    public let id: String
    public let symbol: String
    public let name: String
    public let shortcut: String
    public let isEnabled: Bool
    public let action: @MainActor @Sendable () -> Void

    public init(id: String, symbol: String, name: String, shortcut: String = "", isEnabled: Bool = true,
                action: @escaping @MainActor @Sendable () -> Void) {
        self.id = id
        self.symbol = symbol
        self.name = name
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.action = action
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.symbol == b.symbol && a.name == b.name && a.shortcut == b.shortcut && a.isEnabled == b.isEnabled
    }
}

public struct MiniBoxPlaceToolsKey: PreferenceKey {
    public static let defaultValue: [MiniBoxPlaceTool] = []
    public static func reduce(value: inout [MiniBoxPlaceTool], nextValue: () -> [MiniBoxPlaceTool]) {
        value.append(contentsOf: nextValue())
    }
}

public extension View {
    /// Puts the tool in the main window's glass bar while this view is on screen. Outside the main window it does nothing.
    func miniBoxPlaceTool(_ tool: MiniBoxPlaceTool?) -> some View {
        preference(key: MiniBoxPlaceToolsKey.self, value: tool.map { [$0] } ?? [])
    }
}
