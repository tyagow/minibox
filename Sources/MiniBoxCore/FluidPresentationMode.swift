import Foundation
import Observation

/// Orthogonal presentation mode for floating MiniBox surfaces: classic container vs independent fluid silhouettes.
public enum MiniBoxPresentationMode: String, CaseIterable, Codable, Sendable {
    case classic
    case fluid

    public var title: String {
        switch self {
        case .classic: "Clássico"
        case .fluid: "Livre"
        }
    }

    public var toggleLabel: String {
        switch self {
        case .classic: "Usar modo Livre"
        case .fluid: "Usar modo Clássico"
        }
    }

    public var symbolName: String {
        switch self {
        case .classic: "rectangle.on.rectangle.angled"
        case .fluid: "macwindow"
        }
    }
}

/// Shared observable preference for `minibox.core.presentationMode`, isolated per `UserDefaults` for deterministic tests.
@MainActor @Observable
public final class MiniBoxPresentationModeStore {
    public static let storageKey = "minibox.core.presentationMode"
    public static let shared = MiniBoxPresentationModeStore(defaults: .standard)

    private let defaults: UserDefaults

    public var mode: MiniBoxPresentationMode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: Self.storageKey)
        }
    }

    public init(defaults: UserDefaults = .standard, defaultMode: MiniBoxPresentationMode = .classic) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.storageKey),
           let stored = MiniBoxPresentationMode(rawValue: raw) {
            self.mode = stored
        } else {
            self.mode = defaultMode
        }
    }

    public var isFluid: Bool { mode == .fluid }

    public func toggle() {
        mode = (mode == .fluid) ? .classic : .fluid
    }
}
