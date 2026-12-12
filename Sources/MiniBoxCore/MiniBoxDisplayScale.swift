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

public enum MiniBoxScaleScope: String, Codable, CaseIterable, Sendable {
    case global, ticker, prism, hub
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

    public func font(_ style: Style) -> Font {
        font(style.rawValue, weight: style == .title || style == .headline ? .semibold : .regular,
             design: style == .mono ? .monospaced : .default)
    }

    public func font(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size * text, weight: weight, design: design)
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

@MainActor @Observable
public final class MiniBoxDisplayScale {
    public static let shared = MiniBoxDisplayScale()
    public nonisolated static let range = 0.75...2.0
    public nonisolated static let legacyKey = "minibox.ticker.readingScale"
    private static let key = "minibox.core.displayScale"
    private let defaults: UserDefaults

    public struct Preference: Codable, Equatable, Sendable {
        public var readingScale: Double?
        public var density: MiniBoxVisualDensity?
        public var autoScaleWithWindow: Bool?

        public init(readingScale: Double? = nil, density: MiniBoxVisualDensity? = nil,
                    autoScaleWithWindow: Bool? = nil) {
            self.readingScale = readingScale.map(MiniBoxDisplayScale.clamp)
            self.density = density
            self.autoScaleWithWindow = autoScaleWithWindow
        }
    }

    private var settings: [MiniBoxScaleScope: Preference]
    // Active app rules overlay preferences in memory. A profile must never leak into the next launch.
    private var profile = Preference()

    public nonisolated static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : 1
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([MiniBoxScaleScope: Preference].self, from: data) {
            settings = saved
        } else if let old = defaults.object(forKey: Self.legacyKey) as? Double, old != 1 {
            settings = [.ticker: Preference(readingScale: old)]
        } else {
            settings = [:]
        }
    }

    public func local(_ scope: MiniBoxScaleScope) -> Preference {
        var value = settings[scope] ?? Preference()
        if scope == .ticker {
            value.readingScale = profile.readingScale ?? value.readingScale
            value.density = profile.density ?? value.density
        }
        return value
    }

    public func metrics(_ scope: MiniBoxScaleScope, boost: Double = 1) -> MiniBoxScaleMetrics {
        let preference = local(scope)
        let global = local(.global)
        let base = preference.readingScale ?? global.readingScale ?? 1
        return .init(text: base * (autoScale(scope) ? boost : 1),
                     density: preference.density ?? global.density ?? .balanced)
    }

    public func autoScale(_ scope: MiniBoxScaleScope) -> Bool {
        local(scope).autoScaleWithWindow ?? local(.global).autoScaleWithWindow ?? false
    }

    public func set(_ scope: MiniBoxScaleScope, readingScale: Double? = nil,
                    density: MiniBoxVisualDensity? = nil, autoScaleWithWindow: Bool? = nil,
                    persist: Bool = true) {
        var value = local(scope)
        if let readingScale { value.readingScale = Self.clamp(readingScale) }
        if let density { value.density = density }
        if let autoScaleWithWindow { value.autoScaleWithWindow = autoScaleWithWindow }
        replace(scope, with: value, persist: persist)
    }

    public func replace(_ scope: MiniBoxScaleScope, with preference: Preference, persist: Bool = true) {
        var value = preference
        value.readingScale = value.readingScale.map(Self.clamp)
        if scope == .ticker {
            if profile.readingScale != nil {
                profile.readingScale = value.readingScale ?? metrics(.global).text
                value.readingScale = settings[scope]?.readingScale
            }
            if profile.density != nil {
                profile.density = value.density ?? metrics(.global).density
                value.density = settings[scope]?.density
            }
        }
        settings[scope] = value
        if persist { save() }
    }

    public func applyEverywhere(from scope: MiniBoxScaleScope) {
        let current = metrics(scope)
        settings = [.global: .init(readingScale: current.text, density: current.density,
                                   autoScaleWithWindow: autoScale(scope))]
        save()
    }

    public func applyProfile(_ rule: MiniBoxSurfaceRule?, restoringExample offer: MiniBoxAppContextStore.SurfaceSuggestion?) {
        // Only roll back fields changed by this example when first entering profile ownership.
        if let offer, offer.savedID != nil {
            var base = settings[.ticker] ?? Preference()
            if profile.readingScale == nil, rule?.readingScale != nil,
               offer.before.readingScale != offer.after.readingScale, base.readingScale == offer.after.readingScale {
                base.readingScale = offer.before.readingScale
            }
            if profile.density == nil, rule?.density != nil,
               offer.before.density != offer.after.density, base.density == offer.after.density {
                base.density = offer.before.density
            }
            settings[.ticker] = base
            save()
        }
        profile = .init(readingScale: rule?.readingScale, density: rule?.density)
    }

    public func save() {
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.key)
        defaults.set(settings[.ticker]?.readingScale ?? settings[.global]?.readingScale ?? 1, forKey: Self.legacyKey)
    }
}
