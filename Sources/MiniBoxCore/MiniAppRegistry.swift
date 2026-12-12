import Carbon.HIToolbox
import Foundation
import Observation

@MainActor
@Observable
public final class MiniAppRegistry {
    public static let openHubActionID = "minibox.open-hub"
    public static let selectToolNotification = Notification.Name("minibox.registry.selectTool")
    public static let defaultOpenHubHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_M),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    public private(set) var apps: [any MiniApp] = []
    public private(set) var systemShortcuts: [MiniAppShortcutAction] = []
    public private(set) var disabledIDs: Set<String> = []
    public private(set) var customHotkeys: [String: HotkeyDescriptor] = [:]
    public private(set) var clearedHotkeyIDs: Set<String> = []
    public private(set) var hotkeyActiveByID: [String: Bool] = [:]
    public private(set) var recentAppIDs: [String] = []

    /// Callback invoked when a windowed mini-app should open in a standalone window.
    public var onOpenStandaloneWindow: (@MainActor (any MiniApp) -> Void)?

    private let defaults: UserDefaults
    private let hotkeyManager: HotkeyManager?
    private var urlHandlers: [String: @MainActor (URL) -> Bool] = [:]

    private static let disabledKey = "minibox.disabledAppIDs"
    private static let hotkeysKey = "minibox.customHotkeys"
    private static let clearedHotkeysKey = "minibox.clearedHotkeys"
    private static let recentKey = "minibox.recentAppIDs"

    public init(defaults: UserDefaults = .standard, registerSystemHotkeys: Bool = true) {
        self.defaults = defaults
        self.hotkeyManager = registerSystemHotkeys ? HotkeyManager.shared : nil
        loadPersistedState()
    }

    public func register(_ app: any MiniApp) {
        guard !apps.contains(where: { $0.id == app.id }) else { return }
        apps.append(app)
        syncAllHotkeys(for: app)
    }

    /// Registers a host-level global shortcut (such as opening/toggling the MiniBox Hub window).
    public func registerSystemShortcut(_ action: MiniAppShortcutAction) {
        if let idx = systemShortcuts.firstIndex(where: { $0.id == action.id }) {
            systemShortcuts[idx] = action
        } else {
            systemShortcuts.append(action)
        }
        syncSystemShortcut(action)
    }

    public func app(withID id: String) -> (any MiniApp)? {
        apps.first(where: { $0.id == id })
    }

    public var enabledApps: [any MiniApp] {
        apps.filter { isEnabled($0.id) }
    }

    public func isEnabled(_ appID: String) -> Bool {
        !disabledIDs.contains(appID)
    }

    public func setEnabled(_ enabled: Bool, for appID: String) {
        if enabled {
            disabledIDs.remove(appID)
        } else {
            disabledIDs.insert(appID)
        }
        persistState()
        if let app = app(withID: appID) {
            syncAllHotkeys(for: app)
        }
    }

    // MARK: - Primary & Secondary Hotkeys

    public func hotkey(for app: any MiniApp) -> HotkeyDescriptor? {
        hotkey(forActionID: app.id, defaultHotkey: app.defaultHotkey)
    }

    public func hotkey(for action: MiniAppShortcutAction) -> HotkeyDescriptor? {
        hotkey(forActionID: action.id, defaultHotkey: action.defaultHotkey)
    }

    public func hotkey(forActionID actionID: String, defaultHotkey: HotkeyDescriptor?) -> HotkeyDescriptor? {
        if clearedHotkeyIDs.contains(actionID) {
            return nil
        }
        return customHotkeys[actionID] ?? defaultHotkey
    }

    public func setHotkey(_ hotkey: HotkeyDescriptor?, for actionID: String) {
        if let hotkey {
            // Never allow global hotkeys to hijack reserved window-local shortcuts (e.g. ⌘T in Prism).
            if Self.isReservedLocalShortcut(hotkey) {
                return
            }
            customHotkeys[actionID] = hotkey
            clearedHotkeyIDs.remove(actionID)
        } else {
            customHotkeys.removeValue(forKey: actionID)
            clearedHotkeyIDs.insert(actionID)
        }
        persistState()
        resyncHotkey(forActionID: actionID)
    }

    public func resetHotkey(for actionID: String) {
        customHotkeys.removeValue(forKey: actionID)
        clearedHotkeyIDs.remove(actionID)
        persistState()
        resyncHotkey(forActionID: actionID)
    }

    public static func persistedHotkeyDisplayString(
        forActionID actionID: String,
        defaultHotkey: HotkeyDescriptor?,
        defaults: UserDefaults = .standard
    ) -> String? {
        if let cleared = defaults.array(forKey: Self.clearedHotkeysKey) as? [String],
           cleared.contains(actionID) {
            return nil
        }
        if let data = defaults.data(forKey: Self.hotkeysKey),
           let decoded = try? JSONDecoder().decode([String: HotkeyDescriptor].self, from: data),
           let custom = decoded[actionID] {
            return custom.displayString
        }
        return defaultHotkey?.displayString
    }

    public func isHotkeyRegistered(for actionID: String) -> Bool {
        hotkeyActiveByID[actionID] ?? false
    }

    /// Window-local shortcuts reserved by MiniBox surfaces (never registered globally via Carbon,
    /// but checked by `conflictingActionTitle` so global hotkeys do not collide with them).
    private static let reservedLocalShortcuts: [(title: String, descriptor: HotkeyDescriptor)] = [
        ("Alternar Ticker no Prism", HotkeyDescriptor(keyCode: 17, carbonModifiers: UInt32(cmdKey))), // ⌘T
        ("Alternar Prism no Ticker", HotkeyDescriptor(keyCode: 42, carbonModifiers: UInt32(cmdKey))) // ⌘\
    ]

    public static func isReservedLocalShortcut(_ hotkey: HotkeyDescriptor) -> Bool {
        reservedLocalShortcuts.contains(where: { $0.descriptor == hotkey })
    }

    /// Returns the human-readable title of another enabled MiniBox action currently using `hotkey`, if any.
    public func conflictingActionTitle(for hotkey: HotkeyDescriptor, excluding actionID: String) -> String? {
        for reserved in Self.reservedLocalShortcuts {
            if reserved.descriptor == hotkey {
                return reserved.title
            }
        }
        for sys in systemShortcuts where sys.id != actionID {
            if self.hotkey(for: sys) == hotkey {
                return sys.title
            }
        }
        for app in apps where isEnabled(app.id) {
            if app.id != actionID, self.hotkey(for: app) == hotkey {
                return app.name
            }
            for extra in app.additionalShortcuts where extra.id != actionID {
                if self.hotkey(for: extra) == hotkey {
                    return extra.title
                }
            }
        }
        return nil
    }

    // MARK: - Launching & URL Dispatch

    public func launch(_ appID: String) {
        guard let app = app(withID: appID), isEnabled(appID) else { return }
        recordRecent(appID)
        if app.supportsStandaloneWindow {
            onOpenStandaloneWindow?(app)
        }
        app.triggerPrimaryAction()
    }

    @discardableResult
    public func runShortcutAction(_ actionID: String) -> Bool {
        if let sysAction = systemShortcuts.first(where: { $0.id == actionID }) {
            sysAction.perform()
            return true
        }
        for app in apps where isEnabled(app.id) {
            if let action = app.additionalShortcuts.first(where: { $0.id == actionID }) {
                recordRecent(app.id)
                action.perform()
                return true
            }
        }
        return false
    }

    /// Registers a host-level URL handler (e.g. `minibox://stream/add?...`).
    public func registerURLHandler(host: String, handler: @escaping @MainActor (URL) -> Bool) {
        urlHandlers[host.lowercased()] = handler
    }

    /// Supports URL triggers such as `minibox://run/snapshot`, `minibox://run/snapshot.gallery`,
    /// `minibox://run/snapshot.paste-last`, and registered host handlers like `minibox://stream/add`.
    @discardableResult
    public func handleURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "minibox" else { return false }
        let host = url.host?.lowercased()
        if let host, let handler = urlHandlers[host], handler(url) {
            return true
        }
        let pathComponent = url.pathComponents.dropFirst().first
        if host == "run", let targetID = pathComponent {
            if app(withID: targetID) != nil {
                launch(targetID)
                return true
            }
            if runShortcutAction(targetID) {
                return true
            }
        }
        if let host {
            if app(withID: host) != nil {
                launch(host)
                return true
            }
            if runShortcutAction(host) {
                return true
            }
        }
        return false
    }

    // MARK: - Internals

    private func recordRecent(_ appID: String) {
        recentAppIDs.removeAll(where: { $0 == appID })
        recentAppIDs.insert(appID, at: 0)
        if recentAppIDs.count > 10 {
            recentAppIDs = Array(recentAppIDs.prefix(10))
        }
        defaults.set(recentAppIDs, forKey: Self.recentKey)
    }

    private func resyncHotkey(forActionID actionID: String) {
        if let sysAction = systemShortcuts.first(where: { $0.id == actionID }) {
            syncSystemShortcut(sysAction)
            return
        }
        if let app = app(withID: actionID) {
            syncPrimaryHotkey(for: app)
            return
        }
        for app in apps {
            if let action = app.additionalShortcuts.first(where: { $0.id == actionID }) {
                syncSecondaryHotkey(action, ownerApp: app)
                return
            }
        }
    }

    private func syncSystemShortcut(_ action: MiniAppShortcutAction) {
        guard let hotkeyManager else { return }
        guard let descriptor = hotkey(for: action), !Self.isReservedLocalShortcut(descriptor) else {
            hotkeyManager.unregister(id: action.id)
            hotkeyActiveByID[action.id] = false
            return
        }
        let actionID = action.id
        let ok = hotkeyManager.register(id: actionID, hotkey: descriptor) { [weak self] in
            _ = self?.runShortcutAction(actionID)
        }
        hotkeyActiveByID[actionID] = ok
    }

    private func syncAllHotkeys(for app: any MiniApp) {
        syncPrimaryHotkey(for: app)
        for action in app.additionalShortcuts {
            syncSecondaryHotkey(action, ownerApp: app)
        }
    }

    private func syncPrimaryHotkey(for app: any MiniApp) {
        guard let hotkeyManager else { return }
        guard isEnabled(app.id), let descriptor = hotkey(for: app), !Self.isReservedLocalShortcut(descriptor) else {
            hotkeyManager.unregister(id: app.id)
            hotkeyActiveByID[app.id] = false
            return
        }
        let appID = app.id
        let ok = hotkeyManager.register(id: appID, hotkey: descriptor) { [weak self] in
            self?.launch(appID)
        }
        hotkeyActiveByID[appID] = ok
    }

    private func syncSecondaryHotkey(_ action: MiniAppShortcutAction, ownerApp: any MiniApp) {
        guard let hotkeyManager else { return }
        guard isEnabled(ownerApp.id), let descriptor = hotkey(for: action), !Self.isReservedLocalShortcut(descriptor) else {
            hotkeyManager.unregister(id: action.id)
            hotkeyActiveByID[action.id] = false
            return
        }
        let actionID = action.id
        let ok = hotkeyManager.register(id: actionID, hotkey: descriptor) { [weak self] in
            _ = self?.runShortcutAction(actionID)
        }
        hotkeyActiveByID[actionID] = ok
    }

    private func loadPersistedState() {
        if let disabled = defaults.array(forKey: Self.disabledKey) as? [String] {
            disabledIDs = Set(disabled)
        }
        if let cleared = defaults.array(forKey: Self.clearedHotkeysKey) as? [String] {
            clearedHotkeyIDs = Set(cleared)
        }
        if let recent = defaults.array(forKey: Self.recentKey) as? [String] {
            recentAppIDs = recent
        }
        if let data = defaults.data(forKey: Self.hotkeysKey),
           let decoded = try? JSONDecoder().decode([String: HotkeyDescriptor].self, from: data) {
            customHotkeys = decoded
        }
    }

    private func persistState() {
        defaults.set(Array(disabledIDs), forKey: Self.disabledKey)
        defaults.set(Array(clearedHotkeyIDs), forKey: Self.clearedHotkeysKey)
        if let encoded = try? JSONEncoder().encode(customHotkeys) {
            defaults.set(encoded, forKey: Self.hotkeysKey)
        }
    }
}
