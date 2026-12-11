import SwiftUI

public struct MiniBoxTickerFeedSnapshot: Equatable, Sendable {
    public let total: Int
    public let pending: Int
    public init(total: Int, pending: Int) {
        self.total = total
        self.pending = pending
    }
}

@MainActor public protocol MiniBoxTickerSurfaceBridge: AnyObject {
    var feedSnapshot: MiniBoxTickerFeedSnapshot { get }
    func setDetached(_ detached: Bool)
    func makeRail() -> AnyView
}

@MainActor @Observable
public final class MiniBoxUnifiedSurfaceBus {
    public static let shared = MiniBoxUnifiedSurfaceBus()
    public nonisolated static let stopObserverVoiceNotification = Notification.Name("minibox.core.stopObserverVoice")
    private static let key = "minibox.core.tickerDetached"
    private let defaults: UserDefaults
    public private(set) var detached: Bool
    public private(set) var expanded: Bool
    public private(set) weak var rawBridge: (any MiniBoxTickerSurfaceBridge)?
    private var isBridgeEnabledCheck: () -> Bool = { true }
    private var isPrismEnabledCheck: () -> Bool = { true }
    private var revealPrism: (() -> Void)?

    public var bridge: (any MiniBoxTickerSurfaceBridge)? {
        guard isBridgeEnabledCheck() else { return nil }
        return rawBridge
    }

    public var isPrismAvailable: Bool {
        isPrismEnabledCheck()
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.bool(forKey: Self.key)
        detached = saved
        expanded = !saved
    }

    public func connect(
        _ bridge: any MiniBoxTickerSurfaceBridge,
        isBridgeEnabled: @escaping () -> Bool = { true },
        isPrismEnabled: @escaping () -> Bool = { true },
        reveal: @escaping () -> Void
    ) {
        self.rawBridge = bridge
        self.isBridgeEnabledCheck = isBridgeEnabled
        self.isPrismEnabledCheck = isPrismEnabled
        self.revealPrism = reveal
        if !detached && isBridgeEnabled() && isPrismEnabled() {
            bridge.setDetached(false)
        }
    }

    public func detach() {
        guard !detached else { return }
        detached = true
        expanded = false
        defaults.set(true, forKey: Self.key)
        bridge?.setDetached(true)
    }

    public func dock(reveal: Bool = true) {
        guard isPrismEnabledCheck() else { return }
        detached = false
        expanded = true
        defaults.set(false, forKey: Self.key)
        bridge?.setDetached(false)
        if reveal { revealPrism?() }
    }

    public func toggle() {
        guard bridge != nil else { return }
        if detached { dock(reveal: false) }
        else { expanded.toggle() }
    }

    /// Notifies any embedded Local Observer voice controllers hosted inside `window` to immediately stop capture
    /// when that panel hides (`orderOut`) without disturbing standalone windows.
    public func notifySurfaceHidden(window: NSWindow? = nil) {
        NotificationCenter.default.post(name: Self.stopObserverVoiceNotification, object: window)
    }
}
