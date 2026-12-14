import AppKit
import CoreGraphics
import IOKit.ps

/// Pure, deterministic power, thermal, and idle policy for Veto Replay.
/// Keeps full 2 fps on AC + nominal thermals + active use, halves capture/encode to 1 fps
/// on battery/Low Power Mode/serious thermal load/2-min idle, and pauses on critical thermals,
/// critically low battery, or extended HID inactivity.
struct ReplayPowerPolicy: Equatable, Sendable {
    struct Context: Equatable, Sendable {
        var thermalState: ProcessInfo.ThermalState
        var isLowPowerMode: Bool
        var isOnBattery: Bool
        var batteryPercent: Int?
        var userIdleSeconds: TimeInterval

        init(
            thermalState: ProcessInfo.ThermalState = .nominal,
            isLowPowerMode: Bool = false,
            isOnBattery: Bool = false,
            batteryPercent: Int? = nil,
            userIdleSeconds: TimeInterval = 0
        ) {
            self.thermalState = thermalState
            self.isLowPowerMode = isLowPowerMode
            self.isOnBattery = isOnBattery
            self.batteryPercent = batteryPercent
            self.userIdleSeconds = userIdleSeconds
        }
    }

    enum Decision: Equatable, Sendable {
        case record(fps: Int)
        case pause(reason: String)

        var pauseReason: String? {
            if case .pause(let reason) = self { return reason }
            return nil
        }

        var targetFPS: Int {
            if case .record(let fps) = self { return fps }
            return 2
        }
    }

    static let throttleIdleSeconds: TimeInterval = 120
    static let pauseIdleSeconds: TimeInterval = 300
    static let criticalBatteryPercent = 15

    static func evaluate(_ context: Context) -> Decision {
        if context.thermalState == .critical {
            return .pause(reason: "Temperatura elevada")
        }
        if context.isOnBattery, let pct = context.batteryPercent, pct <= criticalBatteryPercent {
            return .pause(reason: "Bateria baixa")
        }
        if context.userIdleSeconds >= pauseIdleSeconds {
            return .pause(reason: "Mac inativo")
        }
        if context.thermalState == .serious
            || context.isLowPowerMode
            || context.isOnBattery
            || context.userIdleSeconds >= throttleIdleSeconds {
            return .record(fps: 1)
        }
        return .record(fps: 2)
    }

    static func sampleSystemContext() -> Context {
        let info = ProcessInfo.processInfo
        let power = readPowerSource()
        let idle = readHIDIdleSeconds()
        return Context(
            thermalState: info.thermalState,
            isLowPowerMode: info.isLowPowerModeEnabled,
            isOnBattery: power.isOnBattery,
            batteryPercent: power.batteryPercent,
            userIdleSeconds: idle
        )
    }

    private static func readPowerSource() -> (isOnBattery: Bool, batteryPercent: Int?) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return (false, nil)
        }
        let sourceType = IOPSGetProvidingPowerSourceType(blob)?.takeRetainedValue() as String?
        let isOnBattery = sourceType == (kIOPSBatteryPowerValue as String)
        guard isOnBattery,
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return (isOnBattery, nil)
        }
        for item in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any],
                  let current = desc[kIOPSCurrentCapacityKey as String] as? Int,
                  let maximum = desc[kIOPSMaxCapacityKey as String] as? Int,
                  maximum > 0 else { continue }
            let pct = max(0, min(100, Int((Double(current) * 100.0 / Double(maximum)).rounded())))
            return (true, pct)
        }
        return (true, nil)
    }

    private static func readHIDIdleSeconds() -> TimeInterval {
        guard let anyEvent = CGEventType(rawValue: UInt32.max) else { return 0 }
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
        return seconds.isFinite ? max(0, seconds) : 0
    }
}

@MainActor
final class ReplayPrivacyGuard: NSObject {
    static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")
    static let screenSaverDidStartNotification = Notification.Name("com.apple.screensaver.didstart")
    static let screenSaverDidStopNotification = Notification.Name("com.apple.screensaver.didstop")
    static let powerSourceDidChangeNotification = Notification.Name("minibox.snapshot.replay.powerSourceDidChange")

    /// True in any test process. `swift test` runs Swift Testing in `swiftpm-testing-helper`
    /// without `XCTestConfigurationFilePath`; missing it let every test run bootstrap the shared
    /// coordinator on the real `~/Library/Caches/Veto/Replay` and unlink the installed app's
    /// in-progress `.partial.mov` files, which then failed to publish ("o arquivo não existe").
    static var suppressed: Bool {
        let info = ProcessInfo.processInfo
        let env = info.environment
        let name = info.processName.lowercased()
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || env["SWIFT_TESTING_ENABLED"] != nil
            || env["MINIBOX_QUIET_TESTS"] == "1"
            || name.contains("xctest")
            || name.contains("testing-helper")
            || name.hasSuffix("packagetests")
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
    private var screenLocked = false
    private var screenSaverActive = false
    private var active = true
    private var powerSourceRunLoopSource: CFRunLoopSource?
    var changed: (Notification.Name) -> Void = { _ in }

    /// The app in front and the power/idle state of the Mac. Real readings by default; an isolated
    /// coordinator replaces both, so a test never depends on how long the person left the Mac alone.
    var frontmostApp: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    var systemContext: () -> ReplayPowerPolicy.Context = ReplayPowerPolicy.sampleSystemContext

    private var frontmost: String? { frontmostApp() }

    var powerDecision: ReplayPowerPolicy.Decision {
        ReplayPowerPolicy.evaluate(systemContext())
    }

    var targetFPS: Int {
        powerDecision.targetFPS
    }

    var pauseReason: String? {
        Self.evaluatePauseReason(
            frontmostBundleID: frontmost,
            isAsleep: sleeping || screensSleeping,
            isSessionActive: active,
            blockedBundleIDs: blockedBundleIDs,
            isLocked: screenLocked,
            isScreenSaverActive: screenSaverActive,
            powerDecision: powerDecision
        )
    }

    nonisolated static func evaluatePauseReason(
        frontmostBundleID: String?,
        isAsleep: Bool,
        isSessionActive: Bool,
        blockedBundleIDs: Set<String>,
        isLocked: Bool = false,
        isScreenSaverActive: Bool = false,
        powerDecision: ReplayPowerPolicy.Decision = .record(fps: 2)
    ) -> String? {
        if isAsleep { return "Mac em repouso" }
        if isLocked { return "Tela bloqueada" }
        if isScreenSaverActive { return "Proteção de tela ativa" }
        if !isSessionActive { return "Sessão inativa" }
        guard let id = frontmostBundleID, !id.isEmpty else { return "Aplicativo desconhecido" }
        if isPrivate(id, blocked: blockedBundleIDs) { return "Aplicativo privado em uso" }
        return powerDecision.pauseReason
    }

    func observe() {
        guard !Self.suppressed else { return }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
        for name in [NSApplication.didChangeScreenParametersNotification, NSApplication.willTerminateNotification,
                     ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
        for name in [Self.screenLockedNotification, Self.screenUnlockedNotification,
                     Self.screenSaverDidStartNotification, Self.screenSaverDidStopNotification] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
        if powerSourceRunLoopSource == nil {
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            if let source = IOPSNotificationCreateRunLoopSource({ rawCtx in
                guard let rawCtx else { return }
                let guardObj = Unmanaged<ReplayPrivacyGuard>.fromOpaque(rawCtx).takeUnretainedValue()
                Task { @MainActor in
                    guardObj.changed(ReplayPrivacyGuard.powerSourceDidChangeNotification)
                }
            }, ctx)?.takeRetainedValue() {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                powerSourceRunLoopSource = source
            }
        }
    }

    /// Thermal, power and distributed notifications arrive on background threads. A main-actor selector trapped
    /// there and took the whole app down, so this reads the name here and changes state on the main actor.
    @objc nonisolated func receive(_ notification: Notification) {
        let name = notification.name
        if name == NSWorkspace.didLaunchApplicationNotification,
           let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.activationPolicy == .prohibited {
            // Background helper/daemon processes have no GUI windows and never need a filter refresh.
            return
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated { apply(name) }
        } else {
            Task { @MainActor in self.apply(name) }
        }
    }

    func apply(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.screensDidSleepNotification: screensSleeping = true
        case NSWorkspace.screensDidWakeNotification: screensSleeping = false
        case Self.screenLockedNotification: screenLocked = true
        case Self.screenUnlockedNotification: screenLocked = false
        case Self.screenSaverDidStartNotification: screenSaverActive = true
        case Self.screenSaverDidStopNotification: screenSaverActive = false
        case NSWorkspace.sessionDidResignActiveNotification: active = false
        case NSWorkspace.sessionDidBecomeActiveNotification: active = true
        default: break
        }
        changed(name)
    }
}

// Bundle identifiers are case-insensitive. Keep the original spelling for Settings.
extension Set where Element == String {
    func blocks(_ bundleID: String) -> Bool {
        contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}
