import AppKit

@MainActor
final class ReplayPrivacyGuard: NSObject {
    static var suppressed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["MINIBOX_QUIET_TESTS"] == "1"
    }

    // Settings can extend protection, but a deleted default must never expose a password manager.
    nonisolated private static let protectedIDs = ReplaySettings().blockedBundleIDs.union([
        "com.agilebits.onepassword", "com.agilebits.onepassword-osx", "com.agilebits.onepassword4",
        "com.agilebits.onepassword6", "com.1password", "com.bitwarden"
    ])

    nonisolated static func isPrivate(_ id: String, blocked: Set<String>) -> Bool {
        let normalized = id.lowercased()
        return normalized.isEmpty || blocked.blocks(id) || protectedIDs.contains {
            let root = $0.lowercased()
            return normalized == root || normalized.hasPrefix(root + ".") || normalized.hasPrefix(root + "-")
        }
    }

    nonisolated static func canRecord(_ id: String, pid: pid_t, blocked: Set<String>) -> Bool {
        guard pid != ProcessInfo.processInfo.processIdentifier, !isPrivate(id, blocked: blocked) else { return false }
        let ownID = Bundle.main.bundleIdentifier ?? "com.tiago.minibox"
        let normalized = id.lowercased()
        return ![ownID.lowercased(), "com.tiago.minibox", "com.tiago.veto"].contains {
            normalized == $0 || normalized.hasPrefix($0 + ".")
        }
    }

    var blockedBundleIDs = ReplaySettings().blockedBundleIDs
    private var sleeping = false
    private var screensSleeping = false
    private var active = true
    var changed: (Notification.Name) -> Void = { _ in }

    private var frontmost: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    var pauseReason: String? {
        Self.evaluatePauseReason(frontmostBundleID: frontmost, isAsleep: sleeping || screensSleeping,
                                 isSessionActive: active, blockedBundleIDs: blockedBundleIDs)
    }

    nonisolated static func evaluatePauseReason(frontmostBundleID: String?, isAsleep: Bool, isSessionActive: Bool,
                                                blockedBundleIDs: Set<String>) -> String? {
        if isAsleep { return "Mac em repouso" }
        if !isSessionActive { return "Sessão inativa" }
        guard let id = frontmostBundleID, !id.isEmpty else { return "Aplicativo desconhecido" }
        return isPrivate(id, blocked: blockedBundleIDs) ? "Aplicativo privado em uso" : nil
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
        if notification.name == NSWorkspace.didLaunchApplicationNotification,
           let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.activationPolicy == .prohibited {
            // Background helper/daemon processes have no GUI windows and never need a filter refresh.
            return
        }
        switch notification.name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.screensDidSleepNotification: screensSleeping = true
        case NSWorkspace.screensDidWakeNotification: screensSleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: active = false
        case NSWorkspace.sessionDidBecomeActiveNotification: active = true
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
