import Foundation
import Testing
@testable import SnapShotTool

@MainActor
@Suite("Replay privacy guard survives system notifications from any thread")
struct ReplayPrivacyGuardThreadTests {
    @Test("A thermal notification posted on a background thread reaches the guard without a crash")
    func backgroundThermalNotification() async {
        let privacy = ReplayPrivacyGuard()
        var seen: [Notification.Name] = []
        privacy.changed = { seen.append($0) }
        // macOS posts thermal and power changes off the main thread. A main-actor selector trapped here.
        await Task.detached {
            privacy.receive(Notification(name: ProcessInfo.thermalStateDidChangeNotification))
        }.value
        for _ in 0..<50 where seen.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(seen == [ProcessInfo.thermalStateDidChangeNotification])
    }

    @Test("The screen lock arriving on the main thread is applied at once")
    func mainThreadLock() {
        let privacy = ReplayPrivacyGuard()
        var seen: [Notification.Name] = []
        privacy.changed = { seen.append($0) }
        privacy.receive(Notification(name: ReplayPrivacyGuard.screenLockedNotification))
        #expect(seen == [ReplayPrivacyGuard.screenLockedNotification])
    }

    @Test("The pause reason reads the injected idle time and front app, not the real Mac")
    func injectedReadingsDecideThePause() {
        let privacy = ReplayPrivacyGuard()
        privacy.frontmostApp = { "com.apple.finder" }
        privacy.systemContext = { ReplayPowerPolicy.Context(userIdleSeconds: 0) }
        #expect(privacy.pauseReason == nil)
        privacy.systemContext = { ReplayPowerPolicy.Context(userIdleSeconds: ReplayPowerPolicy.pauseIdleSeconds + 1) }
        #expect(privacy.pauseReason != nil)
        privacy.systemContext = { ReplayPowerPolicy.Context() }
        privacy.frontmostApp = { "com.1password.1password" }
        #expect(privacy.pauseReason == "Aplicativo privado em uso")
    }
}
