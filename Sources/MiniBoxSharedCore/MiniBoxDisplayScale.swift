import Foundation
import Observation
import SwiftUI

public enum MiniBoxVisualDensity: String, CaseIterable, Codable, Sendable {
    case compact, balanced, spacious, xl

    public var factor: CGFloat {
        switch self {
        case .compact: 0.88
        case .balanced: 1
        case .spacious: 1.18
        case .xl: 1.35
        }
    }

    public var label: String {
        switch self {
        case .compact: "Compacto"
        case .balanced: "Equilibrado"
        case .spacious: "Amplo"
        case .xl: "XL"
        }
    }
}

public struct MiniBoxScaleMetrics: Equatable, Sendable {
    public enum Style: CGFloat, Sendable {
        case title = 18, headline = 14, body = 13, callout = 12, caption = 11, micro = 10, mono = 11.5
    }

    public let text: CGFloat
    public let density: MiniBoxVisualDensity

    public init(text: Double = 1, density: MiniBoxVisualDensity = .balanced) {
        self.text = MiniBoxDisplayScale.clamp(text)
        self.density = density
    }

    private init(unclampedText: CGFloat, density: MiniBoxVisualDensity) {
        text = unclampedText
        self.density = density
    }

    /// The same metrics with text (and everything sized by text) `factor` times larger. Not clamped to the reading
    /// range: a drawing that fills a stage may draw its text past 2×. Spacing keeps the density.
    public func scaledText(by factor: CGFloat) -> MiniBoxScaleMetrics {
        guard factor.isFinite, factor > 0, factor != 1 else { return self }
        return MiniBoxScaleMetrics(unclampedText: text * factor, density: density)
    }

    public func font(_ style: Style) -> Font {
        font(style.rawValue, weight: style == .title || style == .headline ? .semibold : .regular,
             design: style == .mono ? .monospaced : .default)
    }

    /// Text at `size` points at 1.0×, grown by the reading scale Tiago picks in Ajustes ("Vale para todo o Veto").
    /// `design` keeps a monospaced, rounded or serif face through the scale. Use this for every visible label
    /// instead of `Font.system(size:)`, which stays the same size whatever he picks.
    public func font(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        // The one place a point size becomes a font: every other call passes through here.
        .system(size: size * text, weight: weight, design: design)
    }

    /// An SF Symbol glyph at `size` points at the Equilibrado density, grown with the density like the control box
    /// around it (`icon(_:)`), not with the reading scale. Use it for a glyph that fills a button or badge; a glyph
    /// that sits inside a line of text takes `font(_:weight:design:)` so it grows with its words.
    public func iconFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: icon(size), weight: weight, design: design)
    }

    public func space(_ size: CGFloat) -> CGFloat { size * density.factor }
    public func icon(_ size: CGFloat) -> CGFloat { space(size) }
    public func corner(_ size: CGFloat) -> CGFloat { space(size) }
    public func controlHeight(_ size: CGFloat) -> CGFloat {
        max(space(size), size * 0.58 * text + space(4))
    }

    public static func opticalBoost(_ size: CGSize) -> Double {
        guard size.width.isFinite, size.height.isFinite else { return 1 }
        return 1 + min(0.15, max(0, size.width - 720) / 8000 + max(0, size.height - 540) / 6000)
    }
}

private struct ScaleKey: EnvironmentKey {
    static let defaultValue = MiniBoxScaleMetrics()
}

public extension EnvironmentValues {
    var miniboxScale: MiniBoxScaleMetrics {
        get { self[ScaleKey.self] }
        set { self[ScaleKey.self] = newValue }
    }
}

/// The one text size and spacing preference used by the Hub, Prism and Ticker.
@MainActor @Observable
public final class MiniBoxDisplayScale {
    public static let shared = MiniBoxDisplayScale()
    public nonisolated static let range = 0.75...2.0
    private static let key = "minibox.core.globalScale"
    private let defaults: UserDefaults

    public struct Preference: Codable, Equatable, Sendable {
        public var readingScale: Double
        public var density: MiniBoxVisualDensity
        public var autoScaleWithWindow: Bool

        public init(readingScale: Double = 1, density: MiniBoxVisualDensity = .balanced,
                    autoScaleWithWindow: Bool = false) {
            self.readingScale = MiniBoxDisplayScale.clamp(readingScale)
            self.density = density
            self.autoScaleWithWindow = autoScaleWithWindow
        }
    }

    public private(set) var preference: Preference

    public nonisolated static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : 1
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preference = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Preference.self, from: $0) }
            ?? Self.retiredPreference(in: defaults)
        preference.readingScale = Self.clamp(preference.readingScale)
    }

    /// Versions before 5.1 kept one preference per window. Carry over the global one, then the window used most.
    private static func retiredPreference(in defaults: UserDefaults) -> Preference {
        enum Scope: String, Codable, CaseIterable { case global, prism, ticker, hub }
        struct Saved: Codable {
            var readingScale: Double?
            var density: MiniBoxVisualDensity?
            var autoScaleWithWindow: Bool?
        }
        let saved = defaults.data(forKey: "minibox.core.displayScale")
            .flatMap { try? JSONDecoder().decode([Scope: Saved].self, from: $0) } ?? [:]
        let ordered = Scope.allCases.compactMap { saved[$0] }
        return .init(readingScale: ordered.lazy.compactMap(\.readingScale).first
                        ?? defaults.object(forKey: "minibox.ticker.readingScale") as? Double ?? 1,
                     density: ordered.lazy.compactMap(\.density).first ?? .balanced,
                     autoScaleWithWindow: ordered.lazy.compactMap(\.autoScaleWithWindow).first ?? false)
    }

    public var metrics: MiniBoxScaleMetrics { metrics(boost: 1) }

    public func metrics(boost: Double) -> MiniBoxScaleMetrics {
        .init(text: preference.readingScale * (preference.autoScaleWithWindow ? boost : 1), density: preference.density)
    }

    public func set(readingScale: Double? = nil, density: MiniBoxVisualDensity? = nil,
                    autoScaleWithWindow: Bool? = nil, persist: Bool = true) {
        replace(with: .init(readingScale: readingScale ?? preference.readingScale,
                            density: density ?? preference.density,
                            autoScaleWithWindow: autoScaleWithWindow ?? preference.autoScaleWithWindow), persist: persist)
    }

    public func replace(with value: Preference, persist: Bool = true) {
        preference = .init(readingScale: value.readingScale, density: value.density,
                           autoScaleWithWindow: value.autoScaleWithWindow)
        if persist { save() }
    }

    public func save() {
        defaults.set(try? JSONEncoder().encode(preference), forKey: Self.key)
    }
}
