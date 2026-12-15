import BackgroundTasks
import os
import SwiftUI
import UIKit
import UserNotifications

/// One store for every scene (iPhone has one; iPad may open several windows on the same Hub).
@MainActor
enum MobileAppServices {
    static let store = MobileRadarStore()
}

@main
struct MiniBoxMobileApp: App {
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var appDelegate
    @State private var store = MobileAppServices.store

    var body: some Scene {
        WindowGroup {
            MobileSceneRoot()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Veto.mint)
        }
    }
}

/// Scene root: pairing or Radar, plus the privacy curtain and foreground-only stream lifecycle.
struct MobileSceneRoot: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var sceneID = UUID()

    var body: some View {
        ZStack {
            VetoStage()
            if store.isPaired {
                MobileRadarRootView()
            } else {
                MobilePairingView()
            }
            if scenePhase != .active {
                MobilePrivacyCurtain()
                    .transition(.opacity)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                store.sceneBecameActive(sceneID)
            case .background:
                store.sceneLeftForeground(sceneID)
                MobileBackgroundRefresh.schedule()
            default:
                break
            }
        }
        .onOpenURL { url in
            guard url.scheme == "minibox-mobile" else { return }
            // The Mac's pairing QR, opened by the iPhone camera. Only used while unpaired.
            if url.host == "pair" {
                if !store.isPaired { store.pendingPairingLink = url.absoluteString }
                return
            }
            // The fixed Live Activity link carries no identifiers.
            guard url.host == "radar" else { return }
            store.requestRefresh()
        }
    }
}

/// Obscures board content in the app switcher and while inactive.
struct MobilePrivacyCurtain: View {
    var body: some View {
        ZStack {
            VetoStage()
            VStack(spacing: Veto.Spacing.sm) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(Veto.coral)
                Text("Veto")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Veto.ink)
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - App delegate

final class MobileAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Must register before launch finishes.
        MobileBackgroundRefresh.register()
        UNUserNotificationCenter.current().delegate = MobileNotificationRouter.shared
        Task { @MainActor in
            if MobileAppServices.store.notifications.isEnabledByUser { MobileAppServices.store.notifications.registerCategories() }
        }
        return true
    }

    /// Silent wake (`content-available: 1`): carries no authority and no content. Fetch once, bounded.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        let ok = await MobileBackgroundRefresh.boundedRefresh()
        return ok ? .newData : .failed
    }
}

// MARK: - Background refresh

enum MobileBackgroundRefresh {
    static let identifier = "com.tiago.minibox.mobile.refresh"
    /// iOS gives about 30 s; finish well inside it and always complete the task.
    static let budget: Duration = .seconds(25)

    /// `BGTask.setTaskCompleted` is documented as callable from any thread. The lock makes
    /// completion happen exactly once, whether the work finishes or the system expires it first.
    private struct TaskBox: @unchecked Sendable {
        let task: BGAppRefreshTask
        let completed = OSAllocatedUnfairLock(initialState: false)

        func complete(success: Bool) {
            let first = completed.withLock { done in
                defer { done = true }
                return !done
            }
            if first { task.setTaskCompleted(success: success) }
        }
    }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(TaskBox(task: refresh))
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ box: TaskBox) {
        schedule()
        let work = Task { @MainActor in
            let ok = await boundedRefresh()
            box.complete(success: ok)
        }
        box.task.expirationHandler = {
            work.cancel()
            box.complete(success: false)
        }
    }

    /// One encrypted snapshot fetch, never a stream, bounded to 25 s.
    @MainActor
    static func boundedRefresh() async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await MobileAppServices.store.backgroundRefresh() }
            group.addTask {
                try? await Task.sleep(for: budget)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}
