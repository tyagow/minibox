import AppKit

@MainActor
final class ReplayPrivacyGuard: NSObject {
    static var suppressed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["MINIBOX_QUIET_TESTS"] == "1"
    }

    var blockedBundleIDs = ReplaySettings().blockedBundleIDs
    private var sleeping = false
    private var screensSleeping = false
    private var active = true
    var changed: (Notification.Name) -> Void = { _ in }

    private var frontmost: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    var isSensitiveAppActive: Bool { frontmost.map { blockedBundleIDs.blocks($0) } ?? true }
    var pauseReason: String? {
        Self.evaluatePauseReason(frontmostBundleID: frontmost, isAsleep: sleeping || screensSleeping,
                                 isSessionActive: active, blockedBundleIDs: blockedBundleIDs)
    }

    nonisolated static func evaluatePauseReason(frontmostBundleID: String?, isAsleep: Bool, isSessionActive: Bool,
                                                blockedBundleIDs: Set<String>) -> String? {
        if isAsleep { return "Mac em repouso" }
        if !isSessionActive { return "Sessão inativa" }
        guard let id = frontmostBundleID, !id.isEmpty else { return "Aplicativo desconhecido" }
        return blockedBundleIDs.blocks(id) ? "Aplicativo privado em uso" : nil
    }

    func observe() {
        guard !Self.suppressed else { return }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
        for name in [NSApplication.didChangeScreenParametersNotification, NSApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
    }

    @objc private func receive(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.screensDidSleepNotification: screensSleeping = true
        case NSWorkspace.screensDidWakeNotification: screensSleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: active = false
        case NSWorkspace.sessionDidBecomeActiveNotification: active = true
        case NSWorkspace.didLaunchApplicationNotification:
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier, blockedBundleIDs.blocks(id) else { return }
        default: break
        }
        changed(notification.name)
    }
}


// Bundle identifiers are case-insensitive. Keep the original spelling for Settings.
extension Set where Element == String {
    func blocks(_ bundleID: String) -> Bool {
        contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}
