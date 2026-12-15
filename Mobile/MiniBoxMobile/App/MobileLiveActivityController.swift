import ActivityKit
import Foundation
import Observation

/// One opt-in, time-bounded Radar Live Activity (plan §1, Z0).
/// Only the app updates it, only after a successful snapshot. No ActivityKit push updates.
@MainActor
@Observable
public final class MobileLiveActivityController {
    public static let enabledKey = "minibox.mobile.live-activity.enabled"
    public static let hideCountsKey = "minibox.mobile.live-activity.hide-counts"

    public private(set) var isRunning = false
    public private(set) var unavailableReason: String?

    private var activity: Activity<RadarActivityAttributes>?

    public init() {}

    public var isEnabledByUser: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    public var hideCounts: Bool {
        get { UserDefaults.standard.bool(forKey: Self.hideCountsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.hideCountsKey) }
    }

    public var systemAllowsActivities: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Enumerate on launch so a relaunch never creates a duplicate.
    public func adoptExisting() async {
        let keepID = Activity<RadarActivityAttributes>.activities.first?.id
        // Only ids cross to the ActivityKit calls. Activity values are not Sendable in the iOS 27 SDK.
        await Self.endAll(except: keepID)
        activity = Activity<RadarActivityAttributes>.activities.first { $0.id == keepID }
        isRunning = activity != nil
    }

    /// Starts in the foreground only, after checking the system setting.
    public func start(pending: Int, activeAgents: Int?, nextExpiry: Date?) async {
        guard systemAllowsActivities else {
            unavailableReason = "Atividades ao Vivo estão desligadas nos Ajustes do iPhone. O resumo continua no topo do Radar."
            return
        }
        await adoptExisting()
        guard activity == nil else {
            await update(pending: pending, activeAgents: activeAgents, nextExpiry: nextExpiry)
            return
        }
        let now = Date.now
        let content = ActivityContent(state: state(pending: pending, activeAgents: activeAgents, now: now, nextExpiry: nextExpiry),
                                      staleDate: staleDate(now: now, nextExpiry: nextExpiry))
        do {
            activity = try Activity.request(attributes: RadarActivityAttributes(sessionStartedAt: now),
                                            content: content, pushType: nil)
            isRunning = true
            unavailableReason = nil
            isEnabledByUser = true
        } catch {
            unavailableReason = "Não foi possível iniciar a Atividade ao Vivo."
        }
    }

    public func update(pending: Int, activeAgents: Int?, nextExpiry: Date?) async {
        guard let id = activity?.id else { return }
        let now = Date.now
        let content = ActivityContent(state: state(pending: pending, activeAgents: activeAgents, now: now, nextExpiry: nextExpiry),
                                      staleDate: staleDate(now: now, nextExpiry: nextExpiry))
        await Self.update(id: id, content)
    }

    nonisolated private static func endAll(except keepID: String?) async {
        for running in Activity<RadarActivityAttributes>.activities where running.id != keepID {
            await running.end(nil, dismissalPolicy: .immediate)
        }
    }

    nonisolated private static func update(id: String, _ content: ActivityContent<RadarActivityAttributes.ContentState>) async {
        guard let running = Activity<RadarActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await running.update(content)
    }

    /// Session stop, revocation, unpair or session limit.
    public func end() async {
        for running in Activity<RadarActivityAttributes>.activities {
            await running.end(nil, dismissalPolicy: .immediate)
        }
        activity = nil
        isRunning = false
    }

    public func stopByUser() async {
        isEnabledByUser = false
        await end()
    }

    private func state(pending: Int, activeAgents: Int?, now: Date,
                       nextExpiry: Date?) -> RadarActivityAttributes.ContentState {
        RadarActivityAttributes.ContentState(pendingDecisions: pending, activeAgents: activeAgents, updatedAt: now,
                                             staleAt: staleDate(now: now, nextExpiry: nextExpiry), hideCounts: hideCounts)
    }

    /// The earlier of the next known expiry and two minutes since validation.
    private func staleDate(now: Date, nextExpiry: Date?) -> Date {
        let window = now.addingTimeInterval(RadarActivityAttributes.ContentState.freshnessWindow)
        guard let nextExpiry, nextExpiry > now else { return window }
        return min(window, nextExpiry)
    }
}
