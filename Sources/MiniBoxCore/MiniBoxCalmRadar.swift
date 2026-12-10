import Foundation
import Observation
import SwiftUI

/// Urgency tier for Calm Radar signals shown in the MiniBox Hub top strip.
public enum MiniBoxRadarUrgency: Int, Comparable, Sendable {
    case calm = 0
    case attention = 1
    case urgent = 2

    public static func < (lhs: MiniBoxRadarUrgency, rhs: MiniBoxRadarUrgency) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// One concise, actionable "what needs me right now?" pill published by any mini-app
/// without creating cross-module imports (pure `MiniBoxCore` contract, Rules R01 & R02).
public struct MiniBoxRadarSignal: Identifiable, Sendable {
    public let id: String
    public let appID: String
    public let label: String
    public let detail: String?
    public let symbolName: String
    public let accent: Color
    public let urgency: MiniBoxRadarUrgency
    public let onTap: @MainActor @Sendable () -> Void

    public init(
        id: String,
        appID: String,
        label: String,
        detail: String? = nil,
        symbolName: String,
        accent: Color,
        urgency: MiniBoxRadarUrgency = .calm,
        onTap: @escaping @MainActor @Sendable () -> Void
    ) {
        self.id = id
        self.appID = appID
        self.label = label
        self.detail = detail
        self.symbolName = symbolName
        self.accent = accent
        self.urgency = urgency
        self.onTap = onTap
    }
}

/// Decoupled registry powering the Hub's "Calm Radar" top bar.
/// Each mini-app registers a lightweight provider returning its current live signals (0..N);
/// when no signal has urgency >= `.attention`, the Hub presents a calm "all clear" state.
@MainActor
@Observable
public final class MiniBoxCalmRadar {
    public static let shared = MiniBoxCalmRadar()

    /// Incremented whenever a provider registers or asks the Hub to refresh live pills.
    public private(set) var revision: UInt64 = 0

    @ObservationIgnored
    private var providers: [String: @MainActor () -> [MiniBoxRadarSignal]] = [:]

    private init() {}

    public func registerProvider(
        id: String,
        provider: @escaping @MainActor () -> [MiniBoxRadarSignal]
    ) {
        providers[id] = provider
        revision &+= 1
    }

    public func unregisterProvider(id: String) {
        providers.removeValue(forKey: id)
        revision &+= 1
    }

    /// Signals observers (such as `LauncherHubView`) that live counts changed.
    public func notifyChanged() {
        revision &+= 1
    }

    /// Collects all current signals sorted by urgency (highest first), then stable ID.
    public func collectSignals(allowedAppIDs: Set<String>? = nil) -> [MiniBoxRadarSignal] {
        _ = revision
        var all: [MiniBoxRadarSignal] = []
        for provider in providers.values {
            let items = provider()
            if let allowedAppIDs {
                all.append(contentsOf: items.filter { allowedAppIDs.contains($0.appID) })
            } else {
                all.append(contentsOf: items)
            }
        }
        return all.sorted { lhs, rhs in
            if lhs.urgency != rhs.urgency {
                return lhs.urgency > rhs.urgency
            }
            return lhs.id < rhs.id
        }
    }
}
