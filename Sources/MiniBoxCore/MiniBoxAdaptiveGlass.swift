import Foundation

// docs/DESIGN_SYSTEM.md §6.5, "Vidro adapts to the desktop" (Tiago, option C).
// Vidro over a dark desktop is clear glass. Over a light desktop the veil darkens only as far as the faintest text on the
// glass needs to keep 4.5:1 (R18). Fosco and Sólido never get lighter than their fixed look. Pure values only (R02, R08).

/// The three kinds of glass the window backdrops draw.
public enum MiniBoxGlassSurface: String, CaseIterable, Sendable {
    /// A detached window, panel or desk card: the navy pane (`MiniBoxGlassBackdrop(.window)`).
    case window
    /// The main window's Radar: its text sits straight on the glass, so it reads on the navy pane as the light grows.
    case mainReading
    /// The main window's Chat and Replay: the clear tint and sheen. Their text sits on their own cards (`GlassShell.card`,
    /// `column`, `miniBoxGlassLabel`), so the veil defends the text on the most see-through of them, the 85% column.
    case mainClear
}

/// What a backdrop draws for one desktop and one step.
public struct MiniBoxGlassVeil: Equatable, Sendable {
    /// Opacity of the opaque Theater stage laid over the desktop, 0…1.
    public var veil: Double
    /// How far the pane has moved from its lightest look to today's pane, 0…1.
    /// `.window`: 0 is the pane before 2026-12-14 (88/82.5/79%), 1 is today's (96/92/90%).
    /// `.mainReading`: 0 is the clear tint and sheen alone, 1 is today's pane, cross-faded.
    /// `.mainClear`: always 0.
    public var pane: Double

    public init(veil: Double, pane: Double) {
        self.veil = veil
        self.pane = pane
    }

    /// Opacity of each pane stop, top to bottom, for `.window` and `.mainReading`.
    public func paneOpacities(_ surface: MiniBoxGlassSurface) -> [Double] {
        let today = MiniBoxTheme.VetoGlass.paneStops.map(\.opacity)
        switch surface {
        case .window: return zip(MiniBoxAdaptiveGlass.lightPaneOpacities, today).map { $0 + ($1 - $0) * pane }
        case .mainReading: return today.map { $0 * pane }
        case .mainClear: return [0, 0, 0]
        }
    }

    /// Opacity of the clear tint and sheen layer: 1 on `.mainClear`, fading out as `.mainReading` takes the pane.
    public func clearLayerOpacity(_ surface: MiniBoxGlassSurface) -> Double {
        switch surface {
        case .window: 0
        case .mainReading: 1 - pane
        case .mainClear: 1
        }
    }
}

/// The adaptive veil: the desktop luminance and the step in, the veil and pane out.
public enum MiniBoxAdaptiveGlass {
    public typealias SRGB = MiniBoxTheme.SRGB

    /// The window pane before bd36c5c made it opaque: Vidro over a black desktop draws exactly this.
    public static let lightPaneOpacities = [0.88, 0.825, 0.79]

    /// Fosco's level. From here up every surface draws its fixed look, so Fosco and Sólido never change.
    public static let fixedFromLevel = MiniBoxTransparency.frosted.level

    /// R18 asks 4.5:1. The model blends a gray desktop of the measured luminance and leaves the blur out, so it keeps
    /// a margin: 4.5 × 1.06 ≈ 4.77, above the 4.72:1 the opaque pane reached over white.
    public static let targetRatio = 4.5 * 1.06

    /// The text colors set straight on each glass. The faintest of them decides the veil.
    public static func inks(_ surface: MiniBoxGlassSurface) -> [(name: String, color: SRGB)] {
        let veto: [(name: String, color: SRGB)] = [
            ("primary", MiniBoxTheaterGlass.ink), ("secondary", MiniBoxTheme.VetoGlass.secondarySRGB),
            ("tertiary", MiniBoxTheaterGlass.stageMuted), ("filtered", MiniBoxTheme.VetoGlass.filteredSRGB),
            ("amber", MiniBoxTheme.VetoGlass.amberSRGB), ("orange", MiniBoxTheme.VetoGlass.orangeSRGB),
            ("metric", MiniBoxTheme.VetoGlass.metricSRGB),
        ]
        switch surface {
        case .window, .mainReading: return veto
        // Chat and Replay write Obsidian ink, muted and faint, always on their own cards; faint is the floor.
        case .mainClear: return veto + MiniBoxTheme.Obsidian.RGB.inks
        }
    }

    /// The fixed look of a level, before the desktop is known: what Fosco and Sólido always draw.
    public static func base(level: Double, surface: MiniBoxGlassSurface) -> MiniBoxGlassVeil {
        let level = MiniBoxAppearanceMath.clamp(level)
        let pane = surface == .mainClear ? 0 : min(level / fixedFromLevel, 1)
        return MiniBoxGlassVeil(veil: MiniBoxAppearanceMath.veil(level), pane: pane)
    }

    /// The veil and pane for a desktop of relative luminance `desktopLuminance` (0 black … 1 white) at `level`.
    /// It returns the fixed look when that already keeps every ink at `targetRatio`; otherwise it first moves the pane
    /// to today's pane, then lays the stage veil, and stops at the least darkening that passes.
    public static func veil(desktopLuminance: Double, level: Double, surface: MiniBoxGlassSurface) -> MiniBoxGlassVeil {
        let start = base(level: level, surface: surface)
        let desktop = gray(luminance: desktopLuminance)
        if worstRatio(start, surface: surface, desktop: desktop) >= targetRatio { return start }
        // One path from the fixed look to the opaque stage: pane first (0…1), then veil (1…2).
        let paneRoom = surface == .mainClear ? 0 : 1 - start.pane, veilRoom = 1 - start.veil
        func point(_ t: Double) -> MiniBoxGlassVeil {
            let paneMove = paneRoom > 0 ? min(t, 1) : 0
            let veilMove = paneRoom > 0 ? max(t - 1, 0) : t
            return MiniBoxGlassVeil(veil: start.veil + veilRoom * min(veilMove, 1), pane: start.pane + paneRoom * paneMove)
        }
        let end: Double = paneRoom > 0 ? 2 : 1
        if worstRatio(point(end), surface: surface, desktop: desktop) < targetRatio { return point(end) }
        var low = 0.0, high = end
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if worstRatio(point(mid), surface: surface, desktop: desktop) >= targetRatio { high = mid } else { low = mid }
        }
        return point(high)
    }

    /// The lowest contrast of any ink over any point of the glass.
    public static func worstRatio(_ veil: MiniBoxGlassVeil, surface: MiniBoxGlassSurface, desktop: SRGB) -> Double {
        let grounds = backgrounds(veil, surface: surface, desktop: desktop)
        return inks(surface).flatMap { ink in grounds.map { MiniBoxTheme.wcagContrastRatio(ink.color, $0) } }.min() ?? 21
    }

    /// The ground of the text at the top, middle and bottom: desktop, stage veil, clear layer, pane (and on `.mainClear`
    /// the 85% column the text sits on), blended as the window server does (in sRGB values), then read as the
    /// rendered-pixel checks read it (`asRead`).
    public static func backgrounds(_ veil: MiniBoxGlassVeil, surface: MiniBoxGlassSurface, desktop: SRGB) -> [SRGB] {
        let stage = [MiniBoxTheaterGlass.stageTop, MiniBoxTheaterGlass.stageMiddle, MiniBoxTheaterGlass.stageBottom]
        let panes = MiniBoxTheme.VetoGlass.paneStops.map(\.color)
        let paneOpacity = veil.paneOpacities(surface)
        let clear = veil.clearLayerOpacity(surface)
        let shell = MiniBoxTheme.GlassShell.self
        // The sheen fades from its top opacity to 1.2% at the bottom.
        let sheen = [shell.sheenTopOpacity, (shell.sheenTopOpacity + 0.012) / 2, 0.012]
        return (0..<3).map { index in
            var color = blend(stage[index], over: desktop, opacity: veil.veil)
            if clear > 0 {
                color = blend(shell.tintSRGB, over: color, opacity: shell.tintOpacity * clear)
                color = blend(MiniBoxTheaterGlass.ink, over: color, opacity: sheen[index] * clear)
            }
            if paneOpacity[index] > 0 { color = blend(panes[index], over: color, opacity: paneOpacity[index]) }
            if surface == .mainClear { color = blend(shell.cardSRGB, over: color, opacity: shell.columnOpacity) }
            return asRead(color)
        }
    }

    /// The gray of a relative luminance, as an sRGB color.
    public static func gray(luminance: Double) -> SRGB {
        .gray(encode(min(max(luminance, 0), 1)))
    }

    /// Source-over in sRGB values, as the window server composites translucent layers.
    public static func blend(_ top: SRGB, over base: SRGB, opacity: Double) -> SRGB {
        MiniBoxAppearanceMath.blend(top, over: base, opacity: opacity)
    }

    /// A composited color as the rendered-pixel checks read it back: through a gamma-1.8 profile, a little brighter
    /// than sRGB (a 0.537 gray reads 0.607). Judging the glass this way keeps the veil on the safe side of both the
    /// screen and those checks (RadarGlassTextContrastTests, AdaptiveGlassVeilTests).
    public static func asRead(_ color: SRGB) -> SRGB {
        color.mapped { encode(pow(min(max($0, 0), 1), 1.8)) }
    }

    static func decode(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func encode(_ c: Double) -> Double { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
}

/// Keeps a small luminance change from moving the veil. A brighter desktop is taken at once past `rise`, because the
/// text may need the veil now; a darker one only past `fall`, so a value that wavers never makes the glass flicker.
public struct MiniBoxGlassHysteresis: Equatable, Sendable {
    public static let rise = 0.03
    public static let fall = 0.10

    /// The luminance the veil follows, nil until the first sample.
    public private(set) var applied: Double?

    public init(applied: Double? = nil) { self.applied = applied }

    /// Takes a sample; returns the luminance to draw, which changes only past the thresholds.
    @discardableResult
    public mutating func accept(_ sample: Double) -> Double {
        let sample = min(max(sample, 0), 1)
        guard let current = applied else { applied = sample; return sample }
        if sample - current >= Self.rise || current - sample >= Self.fall { applied = sample }
        return applied ?? sample
    }
}
