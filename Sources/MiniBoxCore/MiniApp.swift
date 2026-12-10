import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI

public enum MiniAppCategory: String, CaseIterable, Sendable, Identifiable {
    case capture = "Capture & Media"
    case developer = "Developer"
    case productivity = "Productivity"
    case text = "Text & Clipboard"
    case system = "System"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .capture: return "camera.viewfinder"
        case .developer: return "chevron.left.forwardslash.chevron.right"
        case .productivity: return "bolt.fill"
        case .text: return "doc.on.clipboard"
        case .system: return "gearshape.2"
        }
    }
}

public struct HotkeyDescriptor: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public init(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        self.carbonModifiers = Self.carbonModifiers(from: modifierFlags)
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    public var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    public var displayString: String {
        var parts = ""
        if carbonModifiers & UInt32(controlKey) != 0 { parts += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { parts += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode)
        return parts
    }

    public var keyEquivalent: String {
        switch Int(keyCode) {
        case kVK_Space: return " "
        case kVK_Return: return "\r"
        case kVK_Escape: return "\u{1b}"
        case kVK_Tab: return "\t"
        case kVK_Delete: return "\u{08}"
        case kVK_ForwardDelete: return "\u{7f}"
        case kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
             kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
             kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12:
            return ""
        default:
            let label = Self.keyLabel(for: keyCode)
            return label.count == 1 ? label.lowercased() : ""
        }
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_Grave: return "`"
        case kVK_ISO_Section: return "§"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Escape: return "⎋"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }

    /// ⌘⇧X — default SnapShot capture shortcut (ergonomic and conflict-free with macOS ⌘⇧3/4/5).
    public static let cmdShiftX = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_X),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    /// ⌃⇧V — default shortcut to paste the last captured screenshot.
    public static let ctrlShiftV = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(controlKey | shiftKey)
    )

    /// ⌃⇧G — default shortcut to open the SnapShot screenshots gallery.
    public static let ctrlShiftG = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_G),
        carbonModifiers: UInt32(controlKey | shiftKey)
    )

    /// ⌘⇧2 — secondary convenient capture shortcut option.
    public static let cmdShift2 = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_2),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    /// ⌘⇧K — default shortcut for MiniBox Unified Command Palette.
    public static let cmdShiftK = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_K),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    /// ⌘⇧D — default shortcut for Digest silent drop.
    public static let cmdShiftD = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_D),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )
}

@MainActor
public struct MiniAppMenuAction: Identifiable {
    public let id: String
    public let title: String
    public let symbolName: String
    public let shortcutHint: String?
    public let perform: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        symbolName: String,
        shortcutHint: String? = nil,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.shortcutHint = shortcutHint
        self.perform = perform
    }
}

@MainActor
public struct MiniAppShortcutAction: Identifiable {
    public let id: String
    public let title: String
    public let symbolName: String
    public let defaultHotkey: HotkeyDescriptor?
    public let perform: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        symbolName: String,
        defaultHotkey: HotkeyDescriptor? = nil,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.defaultHotkey = defaultHotkey
        self.perform = perform
    }
}

/// Every mini-app hosted inside MiniBox implements this single protocol.
///
/// Mini-apps can be:
/// 1. Overlay / action-based (e.g., SnapShot screen capture) — implement `triggerPrimaryAction()`.
/// 2. Windowed / inline SwiftUI tools (e.g., JSON Formatter, Color Picker) — return a view from `makeMainView()`.
/// 3. Both!
@MainActor
public protocol MiniApp: AnyObject {
    var id: String { get }
    var name: String { get }
    var tagline: String { get }
    var symbolName: String { get }
    var accentColor: Color { get }
    var category: MiniAppCategory { get }
    var defaultHotkey: HotkeyDescriptor? { get }
    var additionalShortcuts: [MiniAppShortcutAction] { get }
    var menuActions: [MiniAppMenuAction] { get }
    var supportsStandaloneWindow: Bool { get }

    func triggerPrimaryAction()
    func makeMainView() -> AnyView?
    func makeSettingsView() -> AnyView?
}

public extension MiniApp {
    var additionalShortcuts: [MiniAppShortcutAction] { [] }
    var supportsStandaloneWindow: Bool { makeMainView() != nil }
    func makeMainView() -> AnyView? { nil }
    func makeSettingsView() -> AnyView? { nil }
}
