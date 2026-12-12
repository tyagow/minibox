import AppKit
import Foundation
import MiniBoxCore
import PrismTool
import SnapShotTool
import TickerTool

enum AppPreferences {
    static let showInDockKey = "minibox.showInDock"
    static let openHubOnLaunchKey = "minibox.openHubOnLaunch"
    static let showMenuBarTitleKey = "minibox.showMenuBarTitle"

    /// Opened by a person, MiniBox shows its window. Opened by the Mac at login, it shows only the icon.
    @MainActor static func registerDefaults() {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        UserDefaults.standard.register(defaults: [
            showInDockKey: false,
            openHubOnLaunchKey: !atLogin,
            showMenuBarTitleKey: false
        ])
        SettingsMigration.run(.standard)
    }
}

/// Removes the saved values of settings that no longer exist, one time, before any store reads them.
enum SettingsMigration {
    static let doneKey = "minibox.settings.migration"
    static let version = 1

    static let retired = [
        "minibox.ticker.fontStyle", "minibox.ticker.focusFilter", "minibox.ticker.accentSwatch",
        "minibox.ticker.strictRemoteAuth", "minibox.ticker.autoPromoteInteractiveToInbox",
        AppPreferences.openHubOnLaunchKey, AppPreferences.showMenuBarTitleKey,
        "minibox.audiobrief.endpointURL", "minibox.audiobrief.voiceIdentifier",
        "minibox.audiobrief.openAIModel", "minibox.audiobrief.openAIAPIKey",
        "minibox.prism.autoScrollOnFinish", "minibox.prism.tickerStreamTTLMinutes",
        "minibox.snapshot.autoSaveEnabled", "minibox.snapshot.alsoCopyOnSave"
    ]

    static func run(_ defaults: UserDefaults) {
        guard defaults.integer(forKey: doneKey) < version else { return }
        // The key of the voice moves to the one place of keys, unless that place already has one.
        let voiceKey = defaults.string(forKey: "minibox.audiobrief.openAIAPIKey")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let vaultKey = MiniBoxAIKeyProvider.openAI.storageKey
        if !voiceKey.isEmpty, (defaults.string(forKey: vaultKey) ?? "").isEmpty { defaults.set(voiceKey, forKey: vaultKey) }
        // The sound of approvals becomes the one sound of "needs you".
        if defaults.object(forKey: TickerUrgencyStore.needsYouSoundKey) == nil,
           let data = defaults.data(forKey: TickerUrgencyStore.rulesKey),
           let rules = try? JSONDecoder().decode([TickerUrgencyRule].self, from: data),
           let approval = rules.first(where: { $0.matchKind == .template && $0.matchValue == "approval" }) {
            defaults.set(approval.sound.rawValue, forKey: TickerUrgencyStore.needsYouSoundKey)
        }
        retired.forEach(defaults.removeObject(forKey:))
        defaults.set(version, forKey: doneKey)
    }
}
