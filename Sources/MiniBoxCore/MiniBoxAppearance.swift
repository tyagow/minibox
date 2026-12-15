import AppKit
import Observation
import SwiftUI

/// How much of the desktop shows through every MiniBox window. One choice for the whole app (docs/DESIGN_SYSTEM.md §6.5).
public enum MiniBoxTransparency: String, CaseIterable, Identifiable, Sendable {
    /// Today's glass: the desktop shows through, blurred.
    case glass
    /// A dark veil under the glass: the desktop is only a hint.
    case frosted
    /// No desktop at all: the Radar stage, opaque.
    case solid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .glass: "Vidro"
        case .frosted: "Fosco"
        case .solid: "Sólido"
        }
    }

    public var detail: String {
        switch self {
        case .glass: "O fundo da mesa aparece através das janelas, desfocado."
        case .frosted: "Um véu escuro por baixo do vidro. O fundo quase some."
        case .solid: "Sem transparência. Mais contraste e menos trabalho para o Mac."
        }
    }

    public var symbol: String {
        switch self {
        case .glass: "circle.dotted"
        case .frosted: "circle.lefthalf.filled"
        case .solid: "circle.fill"
        }
    }

    /// Where the step sits on the fine slider: 0 is all glass, 1 is all solid.
    public var level: Double {
        switch self {
        case .glass: 0
        case .frosted: 0.6
        case .solid: 1
        }
    }

    /// The step after this one, for the quick switch: Vidro → Fosco → Sólido → Vidro.
    public var next: Self {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// The step closest to a slider value.
    public static func nearest(to level: Double) -> Self {
        allCases.min { abs($0.level - level) < abs($1.level - level) }!
    }
}

/// The numbers every surface uses for a level. Pure values, so the contrast tests can check each step.
public enum MiniBoxAppearanceMath {
    public typealias SRGB = MiniBoxTheme.SRGB

    public static func clamp(_ level: Double) -> Double { min(max(level, 0), 1) }

    /// Opacity of the opaque Radar stage laid under the glass: 0 keeps today's glass, 1 hides the desktop.
    public static func veil(_ level: Double) -> Double { clamp(level) }

    /// The desktop blur is drawn only while some of the desktop can show.
    public static func usesBlur(_ level: Double) -> Bool { clamp(level) < 0.999 }

    /// Popovers, toasts and HUD cards are nearly opaque already; Sólido makes them fully opaque.
    public static func popoverOpacity(_ level: Double) -> Double { 0.98 + 0.02 * clamp(level) }

    /// How much of the desktop still reaches the eye through a fill of `opacity` at this level.
    public static func desktopShare(fillOpacity opacity: Double, level: Double) -> Double {
        (1 - veil(level)) * (1 - opacity)
    }

    /// A fill as the eye sees it over a desktop color: first the stage veil, then the fill itself.
    public static func seen(_ fill: SRGB, opacity: Double, level: Double, over desktop: SRGB,
                            stage: SRGB = MiniBoxTheaterGlass.stageTop) -> SRGB {
        blend(fill, over: blend(stage, over: desktop, opacity: veil(level)), opacity: opacity)
    }

    public static func blend(_ top: SRGB, over base: SRGB, opacity: Double) -> SRGB {
        SRGB(r: top.r * opacity + base.r * (1 - opacity),
             g: top.g * opacity + base.g * (1 - opacity),
             b: top.b * opacity + base.b * (1 - opacity))
    }
}

public extension MiniBoxTheme.SRGB {
    /// The same value on all three channels.
    static func gray(_ value: Double) -> Self { Self(r: value, g: value, b: value) }
    /// One pixel of an 8-bit sRGB picture.
    static func bytes(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Self {
        Self(r: Double(red) / 255, g: Double(green) / 255, b: Double(blue) / 255)
    }
    /// An AppKit color in sRGB; nil when it has no RGB form.
    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        self.init(r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent)
    }
    /// Each channel through `transform`.
    func mapped(_ transform: (Double) -> Double) -> Self { Self(r: transform(r), g: transform(g), b: transform(b)) }
}

/// The app-wide transparency. Every window, panel, desk card, popover and HUD reads it through `MiniBoxGlassBackdrop`
/// or `MiniBoxWindowShell`, so a change in Ajustes or the quick switch reaches every open window at once.
@MainActor @Observable
public final class MiniBoxAppearance {
    public static let shared = MiniBoxAppearance()

    /// The one stored value: the slider position from 0 (Vidro) to 1 (Sólido).
    public static let levelKey = "minibox.appearance.transparency"
    /// Older per-window switches this setting replaces. The Chat's "Fundo transparente" off becomes Sólido once.
    public static let replacedKeys = ["minibox.ticker.appearanceTheme", "minibox.ticker.opacity", "minibox.prism.glassMode"]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// The user's choice, 0…1.
    public var level: Double {
        didSet {
            let clamped = MiniBoxAppearanceMath.clamp(level)
            if clamped != level { level = clamped }
            defaults.set(clamped, forKey: Self.levelKey)
        }
    }

    /// "Reduzir transparência" in the Mac's Accessibility settings. It wins over the choice: everything is Sólido.
    public private(set) var systemReducesTransparency: Bool

    /// What the surfaces draw.
    public var effectiveLevel: Double { systemReducesTransparency ? 1 : level }

    /// The named step closest to the choice.
    public var preset: MiniBoxTransparency {
        get { .nearest(to: level) }
        set { level = newValue.level }
    }

    /// True when the slider sits between two named steps.
    public var isFineTuned: Bool { abs(preset.level - level) > 0.001 }

    public init(defaults: UserDefaults = .standard, reducesTransparency: Bool? = nil, followsSystem: Bool = true) {
        self.defaults = defaults
        level = MiniBoxAppearanceMath.clamp(Self.migrate(defaults))
        systemReducesTransparency = reducesTransparency ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        guard followsSystem, reducesTransparency == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemReducesTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
        }
    }

    /// Vidro → Fosco → Sólido → Vidro.
    public func cycle() { preset = preset.next }

    /// Reads the stored level. The first time, it carries the Chat's old switch over and removes the replaced keys.
    /// Running it again changes nothing.
    static func migrate(_ defaults: UserDefaults) -> Double {
        if defaults.object(forKey: levelKey) == nil {
            let chatWasOpaque = (defaults.object(forKey: "minibox.prism.glassMode") as? Bool) == false
            defaults.set(chatWasOpaque ? MiniBoxTransparency.solid.level : MiniBoxTransparency.glass.level, forKey: levelKey)
        }
        for key in replacedKeys { defaults.removeObject(forKey: key) }
        return defaults.double(forKey: levelKey)
    }
}

private struct MiniBoxAppearanceLevelKey: EnvironmentKey { static let defaultValue: Double? = nil }
private struct MiniBoxAppearanceStoreKey: EnvironmentKey { static let defaultValue: MiniBoxAppearance? = nil }

public extension EnvironmentValues {
    /// Draws one level whatever the setting says: the previews in Ajustes show every step side by side.
    var miniboxAppearanceLevel: Double? {
        get { self[MiniBoxAppearanceLevelKey.self] }
        set { self[MiniBoxAppearanceLevelKey.self] = newValue }
    }

    /// Another store than `MiniBoxAppearance.shared`, for tests that change the setting without touching the app's own.
    var miniboxAppearanceStore: MiniBoxAppearance? {
        get { self[MiniBoxAppearanceStoreKey.self] }
        set { self[MiniBoxAppearanceStoreKey.self] = newValue }
    }
}

/// The one backdrop of every surface outside the main window. It reads `MiniBoxAppearance`, so no surface
/// chooses its own material or opacity.
public struct MiniBoxGlassBackdrop: View {
    public enum Role: Sendable {
        /// A window, panel or desk card: the Radar navy pane.
        case window
        /// A popover, sheet, toast or HUD card: the nearly opaque popover glass.
        case popover
        /// A panel that floats over its own window's page (the Chat and Replay search panels). The window already took
        /// the desktop blur, so a second blur is never drawn (§6.5); the opaque stage lies under the popover glass
        /// instead, so nothing of the page shows through. It looks like the Sólido popover at every step.
        case panel
    }

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.miniboxShellNativeBlur) private var nativeBlur
    @Environment(\.miniboxAppearanceLevel) private var forcedLevel
    @Environment(\.miniboxAppearanceStore) private var store
    let role: Role
    let blurs: Bool

    /// `blurs: false` for a surface that sits inside a window (a bar, a menu over the composer): the window already
    /// took the desktop blur, so only the veil and the fill follow the setting.
    public init(_ role: Role = .window, blurs: Bool = true) {
        self.role = role
        self.blurs = blurs
    }

    public var body: some View {
        let level = reduceTransparency ? 1 : forcedLevel ?? (store ?? .shared).effectiveLevel
        let blur = blurs && nativeBlur && MiniBoxAppearanceMath.usesBlur(level)
        switch role {
        case .window:
            // Vidro follows the desktop under the window: clear over a dark one, darker only as far as text needs.
            MiniBoxAdaptiveVeilLayer(level: level, surface: .window, sampling: nativeBlur) { glass in
                ZStack {
                    if blur { VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow) }
                    MiniBoxTheaterGlass.stage.opacity(glass.veil)
                    MiniBoxTheme.VetoGlass.pane(opacities: glass.paneOpacities(.window))
                }
            }
        case .popover:
            let veil = MiniBoxAppearanceMath.veil(level)
            ZStack {
                if blur { VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow) }
                if veil > 0 { MiniBoxTheaterGlass.stage.opacity(veil) }
                MiniBoxTheme.VetoGlass.popover.opacity(MiniBoxAppearanceMath.popoverOpacity(level))
            }
        case .panel:
            ZStack {
                MiniBoxTheaterGlass.stage
                MiniBoxTheme.VetoGlass.popover.opacity(MiniBoxAppearanceMath.popoverOpacity(level))
            }
        }
    }
}

/// The quick switch: Vidro, Fosco and Sólido as three visible icons. Used in Ajustes, the Chat and anywhere a surface
/// offers the choice beside its use.
public struct MiniBoxTransparencyPicker: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var appearance: MiniBoxAppearance

    public init(appearance: MiniBoxAppearance = .shared) { self.appearance = appearance }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(MiniBoxTransparency.allCases) { step in
                let isOn = appearance.preset == step && !appearance.isFineTuned
                Button {
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.pop) { appearance.preset = step }
                } label: {
                    Image(systemName: step.symbol)
                        .font(metrics.iconFont(13, weight: .semibold))
                        .foregroundStyle(isOn ? MiniBoxTheme.VetoGlass.primary : MiniBoxTheme.VetoGlass.tertiary)
                        .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(26))
                        .background(isOn ? MiniBoxTheme.VetoGlass.smokeHighlight : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: "\(step.title): \(step.detail)")
                .accessibilityLabel("Estilo \(step.title)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(MiniBoxTheme.Obsidian.hover, in: Capsule())
        .disabled(appearance.systemReducesTransparency)
        .help(appearance.systemReducesTransparency ? "O Mac está com Reduzir transparência ligado: tudo fica Sólido." : "")
    }
}
