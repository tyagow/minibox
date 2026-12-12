import AppKit
import Foundation
import MiniBoxCore
import Testing
import TickerTool

@Suite("MiniBox Universal Hover Widget & Per-App Context OS")
struct MiniBoxAppContextTests {

    @Test("MiniBoxAppContextStore persists profiles under minibox.appContext.*, deduplicates bundle IDs, and resets starter presets")
    @MainActor
    func profileCRUDPersistenceAndStarterPresets() throws {
        let suiteName = "com.tiago.minibox.appcontext.crud.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(MiniBoxAppContextDefaultsKey.profiles == "minibox.appContext.profiles")

        let store = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        #expect(!store.profiles.isEmpty)
        #expect(store.profiles.contains(where: { $0.bundleIdentifier == "us.zoom.xos" && $0.enableDND }))

        let custom = MiniBoxAppHoverProfile(
            bundleIdentifier: "  COM.FIGMA.Desktop  ",
            appName: "Figma",
            tickerBehavior: .autoHide,
            enableDND: false,
            focusChannels: ["#design", "UI", "design"],
            defaultWorkspacePath: "/tmp",
            quickPromptHint: "Compare layout spacing",
            showUniversalWidget: true
        )
        let saved = store.upsertProfile(custom)
        #expect(saved.bundleIdentifier == "com.figma.desktop")
        #expect(saved.focusChannels == ["design", "ui"])

        // Upserting same normalized bundle ID updates existing profile instead of duplicating
        let beforeCount = store.profiles.count
        let updated = store.upsertProfile(
            MiniBoxAppHoverProfile(
                bundleIdentifier: "com.figma.desktop",
                appName: "Figma Studio",
                tickerBehavior: .calmPill,
                enableDND: true
            )
        )
        #expect(store.profiles.count == beforeCount)
        #expect(updated.id == saved.id)
        #expect(updated.appName == "Figma Studio")
        #expect(updated.enableDND == true)

        // Persists across reload
        let reloaded = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        let fetched = try #require(reloaded.profiles.first(where: { $0.bundleIdentifier == "com.figma.desktop" }))
        #expect(fetched.appName == "Figma Studio")
        #expect(fetched.tickerBehavior == .calmPill)
        #expect(fetched.enableDND == true)

        reloaded.deleteProfile(id: fetched.id)
        #expect(!reloaded.profiles.contains(where: { $0.bundleIdentifier == "com.figma.desktop" }))

        reloaded.resetStarterProfiles()
        #expect(reloaded.profiles.count == MiniBoxAppHoverProfile.starterProfiles.count)
    }

    @Test("MiniBoxAppContextStore ignores MiniBox self-activation, matches by bundleID or appName, and honors enablement toggles")
    @MainActor
    func appActivationMatchingAndSelfIgnore() throws {
        let suiteName = "com.tiago.minibox.appcontext.match.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        var snapshots: [MiniBoxAppContextSnapshot] = []
        store.addObserver(id: "test-observer", deliverInitial: false) { snapshot in
            snapshots.append(snapshot)
        }

        // Activate Cursor -> matches starter preset
        store.handleAppActivation(
            bundleIdentifier: "com.todesktop.230313mzl4w4u92",
            appName: "Cursor",
            appPath: "/Applications/Cursor.app"
        )
        #expect(store.lastExternalBundleID == "com.todesktop.230313mzl4w4u92")
        #expect(store.activeProfile?.appName == "Cursor")
        #expect(snapshots.count == 1)

        // Activating MiniBox itself or macOS system daemons (loginwindow, Spotlight) must NOT overwrite lastExternal*
        store.handleAppActivation(
            bundleIdentifier: "com.tiago.minibox",
            appName: "MiniBox",
            appPath: "/Applications/MiniBox.app"
        )
        store.handleAppActivation(
            bundleIdentifier: "com.apple.loginwindow",
            appName: "loginwindow",
            appPath: "/System/Library/CoreServices/loginwindow.app"
        )
        store.handleAppActivation(
            bundleIdentifier: "com.apple.Spotlight",
            appName: "Spotlight",
            appPath: nil
        )
        #expect(store.frontmostBundleID == "com.apple.spotlight")
        #expect(store.lastExternalBundleID == "com.todesktop.230313mzl4w4u92")
        #expect(store.activeProfile?.appName == "Cursor")
        #expect(snapshots.count == 1)

        // Fallback matching by appName when bundle ID differs (e.g. nightly/forked build)
        store.handleAppActivation(
            bundleIdentifier: "com.example.cursor.nightly",
            appName: "Cursor",
            appPath: nil
        )
        #expect(store.activeProfile?.appName == "Cursor")

        // Disabling the context engine clears activeProfile and notifies observers
        store.isContextEngineEnabled = false
        #expect(store.activeProfile == nil)
        #expect(snapshots.last?.isContextEngineEnabled == false)
        #expect(snapshots.last?.profile == nil)

        // Re-enabling restores activeProfile
        store.isContextEngineEnabled = true
        #expect(store.activeProfile?.appName == "Cursor")

        // ensureProfileForCurrentApp creates profile for unknown external app once and reuses it
        store.handleAppActivation(
            bundleIdentifier: "com.linear.app",
            appName: "Linear",
            appPath: "/Applications/Linear.app"
        )
        #expect(store.activeProfile == nil)
        let created = try #require(store.ensureProfileForCurrentApp())
        #expect(created.bundleIdentifier == "com.linear.app")
        #expect(store.activeProfile?.id == created.id)
        let reused = try #require(store.ensureProfileForCurrentApp())
        #expect(reused.id == created.id)
    }

    @Test("Widget origin persistence rejects non-finite coordinates and activeDefaultWorkspacePath validates directories")
    @MainActor
    func widgetOriginSafetyAndWorkspaceValidation() throws {
        let suiteName = "com.tiago.minibox.appcontext.safety.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        #expect(store.savedWidgetOrigin() == nil)

        store.saveWidgetOrigin(NSPoint(x: CGFloat.nan, y: 120))
        #expect(store.savedWidgetOrigin() == nil)

        store.saveWidgetOrigin(NSPoint(x: 420, y: 780))
        #expect(store.savedWidgetOrigin() == NSPoint(x: 420, y: 780))

        store.clearSavedWidgetOrigin()
        #expect(store.savedWidgetOrigin() == nil)

        // profileFromAppURL rejects non-.app paths
        #expect(MiniBoxAppContextStore.profileFromAppURL(URL(fileURLWithPath: "/tmp/not-an-app.txt")) == nil)

        // activeDefaultWorkspacePath returns only existing directories
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-appcontext-dir-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        _ = store.upsertProfile(
            MiniBoxAppHoverProfile(
                bundleIdentifier: "com.test.ide",
                appName: "TestIDE",
                defaultWorkspacePath: tempDir.path
            )
        )
        store.handleAppActivation(bundleIdentifier: "com.test.ide", appName: "TestIDE", appPath: nil)
        #expect(store.activeDefaultWorkspacePath == tempDir.path)

        // Nonexistent path returns nil cleanly
        _ = store.upsertProfile(
            MiniBoxAppHoverProfile(
                bundleIdentifier: "com.test.ide",
                appName: "TestIDE",
                defaultWorkspacePath: tempDir.appendingPathComponent("missing-subdir").path
            )
        )
        #expect(store.activeDefaultWorkspacePath == nil)
    }

    @Test("TickerMiniApp.applyAppContextSnapshot applies auto-DND & HUD behavior and restores exact baseline on exit")
    @MainActor
    func tickerAppContextBaselineSaveAndRestore() throws {
        let suiteName = "com.tiago.minibox.appcontext.ticker.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempStoreURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-appcontext-ticker-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempStoreURL) }

        let tickerStore = TickerStore(storageURL: tempStoreURL)
        let config = TickerConfigStore(defaults: defaults)
        let urgencyStore = TickerUrgencyStore(defaults: defaults)
        let modeStore = TickerHUDModeStore(defaults: defaults)

        config.isHUDVisible = true
        config.autoHideOnIdle = false
        urgencyStore.dndEnabled = false
        modeStore.viewMode = .strip

        let tickerApp = TickerMiniApp(
            store: tickerStore,
            config: config,
            startServerAutomatically: false
        )

        // 1. Enter Zoom (DND = true, Calm Pill)
        let zoomProfile = MiniBoxAppHoverProfile(
            bundleIdentifier: "us.zoom.xos",
            appName: "zoom.us",
            tickerBehavior: .calmPill,
            enableDND: true
        )
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "us.zoom.xos",
                appName: "zoom.us",
                appPath: nil,
                profile: zoomProfile,
                isContextEngineEnabled: true
            ),
            urgencyStore: urgencyStore,
            modeStore: modeStore
        )
        #expect(urgencyStore.dndEnabled == true)
        #expect(modeStore.viewMode == .calmPill)
        #expect(config.isHUDVisible == true)

        // 2. Switch directly to Xcode (DND = false -> restores DND baseline false; autoHide -> inboxStack + autoHideOnIdle)
        let xcodeProfile = MiniBoxAppHoverProfile(
            bundleIdentifier: "com.apple.dt.xcode",
            appName: "Xcode",
            tickerBehavior: .autoHide,
            enableDND: false
        )
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "com.apple.dt.xcode",
                appName: "Xcode",
                appPath: nil,
                profile: xcodeProfile,
                isContextEngineEnabled: true
            ),
            urgencyStore: urgencyStore,
            modeStore: modeStore
        )
        #expect(urgencyStore.dndEnabled == false)
        #expect(modeStore.viewMode == .inboxStack)
        #expect(config.autoHideOnIdle == true)

        // 3. Switch to an app with .hidden HUD
        let keynoteProfile = MiniBoxAppHoverProfile(
            bundleIdentifier: "com.apple.iWork.Keynote",
            appName: "Keynote",
            tickerBehavior: .hidden,
            enableDND: true
        )
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "com.apple.iWork.Keynote",
                appName: "Keynote",
                appPath: nil,
                profile: keynoteProfile,
                isContextEngineEnabled: true
            ),
            urgencyStore: urgencyStore,
            modeStore: modeStore
        )
        #expect(urgencyStore.dndEnabled == true)
        #expect(config.isHUDVisible == false)

        // 4. Return to an unprofiled app (Finder) -> restores original pre-override baseline (.strip, autoHide false, HUD visible, DND false)
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "com.apple.finder",
                appName: "Finder",
                appPath: nil,
                profile: nil,
                isContextEngineEnabled: true
            ),
            urgencyStore: urgencyStore,
            modeStore: modeStore
        )
        #expect(urgencyStore.dndEnabled == false)
        #expect(modeStore.viewMode == .strip)
        #expect(config.autoHideOnIdle == false)
        #expect(config.isHUDVisible == true)
    }

    @Test("Pass-1 regressions: findOrCreateProfile preserves rules, persisted baseline recovers after restart, manual edits survive exit, .hidden suppresses incoming wake, and focusChannels filter HUD")
    @MainActor
    func pass1RegressionsPreservationPersistenceSuppressionAndFocusChannels() throws {
        let suiteName = "com.tiago.minibox.appcontext.regressions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempStoreURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-appcontext-reg-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempStoreURL) }

        // 1. P1-4: findOrCreateProfile preserves existing Zoom rules (including customized tickerBehavior) instead of resetting them
        let contextStore = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        #expect(contextStore.autoSwitchTickerLayout == false)
        var originalZoom = try #require(contextStore.profiles.first(where: { $0.bundleIdentifier == "us.zoom.xos" }))
        #expect(originalZoom.enableDND == true)
        #expect(originalZoom.tickerBehavior == .keep)
        originalZoom.tickerBehavior = .calmPill
        _ = contextStore.upsertProfile(originalZoom)

        let pickedAgain = contextStore.findOrCreateProfile(
            bundleIdentifier: "us.zoom.xos",
            appName: "zoom.us",
            appPath: "/Applications/zoom.us.app"
        )
        #expect(pickedAgain.id == originalZoom.id)
        #expect(pickedAgain.enableDND == true)
        #expect(pickedAgain.tickerBehavior == .calmPill)
        #expect(pickedAgain.appPath == "/Applications/zoom.us.app")

        // 2. P1-2: Persisted baseline recovers cleanly after simulated quit & relaunch in an unprofiled app
        let tickerStore = TickerStore(storageURL: tempStoreURL)
        let config1 = TickerConfigStore(defaults: defaults)
        let urgency1 = TickerUrgencyStore(defaults: defaults)
        let mode1 = TickerHUDModeStore(defaults: defaults)

        config1.isHUDVisible = true
        config1.autoHideOnIdle = false
        urgency1.dndEnabled = false
        mode1.viewMode = .strip

        let appBeforeQuit = TickerMiniApp(store: tickerStore, config: config1, startServerAutomatically: false)
        let zoomSnapshot = MiniBoxAppContextSnapshot(
            bundleIdentifier: "us.zoom.xos",
            appName: "zoom.us",
            appPath: nil,
            profile: pickedAgain,
            isContextEngineEnabled: true
        )
        appBeforeQuit.applyAppContextSnapshot(zoomSnapshot, urgencyStore: urgency1, modeStore: mode1)
        #expect(urgency1.dndEnabled == true)
        #expect(mode1.viewMode == .calmPill)
        #expect(config1.loadAppContextBaselineData() != nil)

        // Simulate relaunch with fresh stores reading the same persisted UserDefaults
        let config2 = TickerConfigStore(defaults: defaults)
        let urgency2 = TickerUrgencyStore(defaults: defaults)
        let mode2 = TickerHUDModeStore(defaults: defaults)
        #expect(urgency2.dndEnabled == true)
        #expect(mode2.viewMode == .calmPill)

        let appAfterRelaunch = TickerMiniApp(store: tickerStore, config: config2, startServerAutomatically: false)
        appAfterRelaunch.recoverPersistedAppContextBaseline(urgencyStore: urgency2, modeStore: mode2)
        #expect(urgency2.dndEnabled == false)
        #expect(mode2.viewMode == .strip)
        #expect(config2.isHUDVisible == true)
        #expect(config2.loadAppContextBaselineData() == nil)

        // 3. P1-2b: Manual user change while inside a profile is NOT overwritten on exit
        appAfterRelaunch.applyAppContextSnapshot(zoomSnapshot, urgencyStore: urgency2, modeStore: mode2)
        #expect(urgency2.dndEnabled == true)
        // User manually toggles DND OFF while still in Zoom
        urgency2.dndEnabled = false
        appAfterRelaunch.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "com.apple.finder",
                appName: "Finder",
                appPath: nil,
                profile: nil,
                isContextEngineEnabled: true
            ),
            urgencyStore: urgency2,
            modeStore: mode2
        )
        #expect(urgency2.dndEnabled == false)
        #expect(mode2.viewMode == .strip)

        // 4. P1-3 + P2-2: .hidden marks isHUDSuppressedByAppProfile and focusChannels filter non-critical channels
        let focusProfile = MiniBoxAppHoverProfile(
            bundleIdentifier: "com.test.focus",
            appName: "FocusApp",
            tickerBehavior: .hidden,
            enableDND: false,
            focusChannels: ["deploys", "ci"]
        )
        appAfterRelaunch.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "com.test.focus",
                appName: "FocusApp",
                appPath: nil,
                profile: focusProfile,
                isContextEngineEnabled: true
            ),
            urgencyStore: urgency2,
            modeStore: mode2
        )
        #expect(appAfterRelaunch.isHUDSuppressedByAppProfile == true)
        #expect(config2.isHUDVisible == false)
        #expect(config2.appContextFocusChannels == Set(["deploys", "ci"]))

        tickerStore.post(text: "Deploy ready", source: "CI", channel: "deploys", priority: .normal)
        tickerStore.post(text: "Random news", source: "RSS", channel: "news", priority: .normal)
        tickerStore.post(text: "Outage!", source: "Ops", channel: "ops", priority: .breaking)

        let filtered = tickerStore.visibleItems(
            mutedChannels: [],
            focusFilter: .all,
            appContextFocusChannels: config2.appContextFocusChannels
        )
        #expect(filtered.contains(where: { $0.channel == "deploys" }))
        #expect(filtered.contains(where: { $0.channel == "ops" && $0.priority == .breaking }))
        #expect(!filtered.contains(where: { $0.channel == "news" }))
    }

    @Test("Pass-2 regressions: MCP breaking post respects .hidden suppression, chained .hidden preserves manual HUD mode, and exact bundleID beats same-name profile")
    @MainActor
    func pass2RegressionsMCPSuppressionChainedManualModeAndBundlePrecedence() throws {
        let suiteName = "com.tiago.minibox.appcontext.pass2.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempStoreURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-appcontext-p2-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempStoreURL) }

        // 1. P1-1: MCP breaking post & interactive post must NOT reopen HUD when .hidden profile suppresses it
        let tickerStore = TickerStore(storageURL: tempStoreURL)
        let config = TickerConfigStore(defaults: defaults)
        let urgency = TickerUrgencyStore(defaults: defaults)
        let modeStore = TickerHUDModeStore(defaults: defaults)
        config.autoShowOnIncoming = true
        config.isHUDVisible = false
        config.isHUDSuppressedByAppProfile = true
        urgency.dndEnabled = false

        var hudShowCalls = 0
        let handler = TickerMCPHandler(
            store: tickerStore,
            config: config,
            urgencyStore: urgency,
            onSetHUDVisible: { visible in
                if visible { hudShowCalls += 1 }
            }
        )

        let postBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "ticker_post",
                "arguments": [
                    "text": "Breaking alert while hidden",
                    "priority": "breaking"
                ]
            ]
        ])
        let postReq = TickerHTTPRequest(
            method: "POST",
            path: "/mcp",
            headers: ["host": "127.0.0.1", "content-type": "application/json"],
            body: postBody,
            isLoopback: true
        )
        let postResp = handler.handle(postReq)
        #expect(postResp.statusCode == 200)
        #expect(hudShowCalls == 0)

        let ixBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": [
                "name": "ticker_post_interactive",
                "arguments": [
                    "text": "Urgent approval while hidden",
                    "priority": "breaking",
                    "template": "approval",
                    "full_content": "Deploy summary: 12 tests passed, zero schema changes, reversible via single rollback tag."
                ]
            ]
        ])
        let ixReq = TickerHTTPRequest(
            method: "POST",
            path: "/mcp",
            headers: ["host": "127.0.0.1", "content-type": "application/json"],
            body: ixBody,
            isLoopback: true
        )
        let ixResp = handler.handle(ixReq)
        #expect(ixResp.statusCode == 200)
        #expect(hudShowCalls == 0)

        // 2. P1-2: Start in Strip -> Calm Pill profile -> manual switch to Inbox -> .hidden profile -> Finder keeps Inbox!
        config.isHUDSuppressedByAppProfile = false
        config.isHUDVisible = true
        modeStore.viewMode = .strip

        let tickerApp = TickerMiniApp(store: tickerStore, config: config, startServerAutomatically: false)
        let calmProfile = MiniBoxAppHoverProfile(bundleIdentifier: "com.test.calm", appName: "Calm", tickerBehavior: .calmPill)
        let hiddenProfile = MiniBoxAppHoverProfile(bundleIdentifier: "com.test.hidden", appName: "Hidden", tickerBehavior: .hidden)

        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(bundleIdentifier: "com.test.calm", appName: "Calm", appPath: nil, profile: calmProfile, isContextEngineEnabled: true),
            urgencyStore: urgency,
            modeStore: modeStore
        )
        #expect(modeStore.viewMode == .calmPill)

        // User manually selects Inbox while inside Calm profile
        modeStore.viewMode = .inboxStack

        // Switch through .hidden profile
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(bundleIdentifier: "com.test.hidden", appName: "Hidden", appPath: nil, profile: hiddenProfile, isContextEngineEnabled: true),
            urgencyStore: urgency,
            modeStore: modeStore
        )
        #expect(config.isHUDVisible == false)
        #expect(modeStore.viewMode == .inboxStack)

        // Leave to Finder -> visibility restores to true, manual Inbox mode is preserved (NOT reset to Strip!)
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(bundleIdentifier: "com.apple.finder", appName: "Finder", appPath: nil, profile: nil, isContextEngineEnabled: true),
            urgencyStore: urgency,
            modeStore: modeStore
        )
        #expect(config.isHUDVisible == true)
        #expect(modeStore.viewMode == .inboxStack)

        // 3. P2-3: Two apps with identical display name -> exact bundleID wins regardless of order, and disabled bundleID is honored
        let contextStore = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        let appB = contextStore.upsertProfile(
            MiniBoxAppHoverProfile(
                bundleIdentifier: "com.example.editor.b",
                appName: "Editor",
                tickerBehavior: .autoHide
            )
        )
        let appA = contextStore.upsertProfile(
            MiniBoxAppHoverProfile(
                bundleIdentifier: "com.example.editor.a",
                appName: "Editor",
                tickerBehavior: .calmPill
            )
        )
        // appA was inserted at index 0 (before appB), yet activating appB must match appB!
        contextStore.handleAppActivation(bundleIdentifier: "com.example.editor.b", appName: "Editor", appPath: nil)
        #expect(contextStore.activeProfile?.id == appB.id)
        #expect(contextStore.activeProfile?.tickerBehavior == .autoHide)

        // ensureProfileForCurrentApp for appB must also focus appB (NOT appA!)
        let configuredB = try #require(contextStore.ensureProfileForCurrentApp())
        #expect(configuredB.id == appB.id)
        #expect(contextStore.requestedFocusProfileID == appB.id)

        // Disabling appB must return nil rather than falling back to appA by display name
        contextStore.toggleProfile(id: appB.id)
        #expect(contextStore.activeProfile == nil)
        _ = appA

        // 4. Calm default: when autoSwitchTickerLayout == false, switching apps never shifts Ticker HUD layout
        modeStore.viewMode = .inboxStack
        tickerApp.applyAppContextSnapshot(
            MiniBoxAppContextSnapshot(
                bundleIdentifier: "com.test.calm",
                appName: "Calm",
                appPath: nil,
                profile: calmProfile,
                isContextEngineEnabled: true,
                autoSwitchTickerLayout: false
            ),
            urgencyStore: urgency,
            modeStore: modeStore
        )
        #expect(modeStore.viewMode == .inboxStack)
    }
}
