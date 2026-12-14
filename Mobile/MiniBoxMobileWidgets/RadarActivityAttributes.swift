import ActivityKit
import Foundation

// Compiled into BOTH the app and the widget extension (see project.yml).
//
// Privacy contract: the Live Activity carries aggregate counts and times only.
// No title, source, agent name, URL, item or interaction identifier ever enters this state,
// because it is rendered on the Lock Screen and in the Dynamic Island.

public struct RadarActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        /// Distinct eligible open rounds on the Mac board.
        public var pendingDecisions: Int
        /// Agents with recent authorized heartbeats. `nil` means "sem sinal", never zero.
        public var activeAgents: Int?
        /// Last successful snapshot applied by the app.
        public var updatedAt: Date
        /// Earlier of the next known expiry and two minutes after validation.
        public var staleAt: Date
        /// Tiago can hide the numbers on the Lock Screen.
        public var hideCounts: Bool

        public init(pendingDecisions: Int, activeAgents: Int?, updatedAt: Date, staleAt: Date, hideCounts: Bool = false) {
            self.pendingDecisions = pendingDecisions
            self.activeAgents = activeAgents
            self.updatedAt = updatedAt
            self.staleAt = staleAt
            self.hideCounts = hideCounts
        }
    }

    /// When this opt-in Radar session started (Apple ends a Live Activity after 8 hours).
    public var sessionStartedAt: Date

    public init(sessionStartedAt: Date) {
        self.sessionStartedAt = sessionStartedAt
    }
}

public extension RadarActivityAttributes.ContentState {
    static let freshnessWindow: TimeInterval = 120

    func age(now: Date = .now) -> String {
        let seconds = now.timeIntervalSince(updatedAt)
        if seconds < 60 { return "agora" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min" }
        return "\(Int(seconds / 3_600)) h"
    }

    /// "1 decisão aguarda" / "2 decisões aguardam" / "Nenhuma decisão".
    var decisionsLine: String {
        switch pendingDecisions {
        case 0: "Nenhuma decisão"
        case 1: "1 decisão aguarda"
        default: "\(pendingDecisions) decisões aguardam"
        }
    }

    /// "6 ativos" / "1 ativo" / "sem sinal".
    var agentsLine: String {
        guard let activeAgents else { return "sem sinal" }
        return activeAgents == 1 ? "1 ativo" : "\(activeAgents) ativos"
    }
}
