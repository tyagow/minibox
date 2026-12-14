import Foundation

/// 1-click capture modes available in SnapShot (`Área` · `Janela` · `Monitor`).
/// Designed for direct switching with zero awkward modifier holds.
public enum SnapShotCaptureMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case area
    case window
    case monitor

    public var id: String { rawValue }

    /// Concise PT-BR label displayed in the floating mode pill.
    public var title: String {
        switch self {
        case .area:
            return "Área"
        case .window:
            return "Janela"
        case .monitor:
            return "Monitor"
        }
    }

    /// Valid macOS 14+ SF Symbol for each capture mode.
    public var symbolName: String {
        switch self {
        case .area:
            return "crop"
        case .window:
            return "macwindow"
        case .monitor:
            return "display"
        }
    }

    /// Single-key quick-switch hint shown inside hover tooltips.
    public var keycapHint: String {
        switch self {
        case .area:
            return "1"
        case .window:
            return "2"
        case .monitor:
            return "3"
        }
    }

    /// Crisp PT-BR tooltip explaining the 1-click behavior.
    public var tooltip: String {
        switch self {
        case .area:
            return "Arraste para recortar qualquer região da tela"
        case .window:
            return "Clique na janela para capturar sem o que estiver por cima"
        case .monitor:
            return "Clique no monitor para capturar a tela inteira"
        }
    }

    /// Scoped `UserDefaults` key following Rule R06 (`minibox.snapshot.*`).
    public static let defaultsKey = "minibox.snapshot.captureMode"

    /// Loads the persisted mode, defaulting to `.area`.
    public static func loadSaved(defaults: UserDefaults = .standard) -> SnapShotCaptureMode {
        guard let raw = defaults.string(forKey: defaultsKey),
              let mode = SnapShotCaptureMode(rawValue: raw) else {
            return .area
        }
        return mode
    }

    /// Persists the selected capture mode in scoped `UserDefaults`.
    public func save(defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}
