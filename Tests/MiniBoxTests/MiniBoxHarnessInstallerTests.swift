import Foundation
import MiniBoxCore
import Testing

/// Every test runs in a fresh temporary home. Nothing here reads or writes the real
/// ~/.claude, ~/.codex or ~/.minibox.
struct MiniBoxHarnessInstallerTests {
    private typealias JSON = [String: Any]
    private typealias Installer = MiniBoxAgentSkillInstaller
    private let fm = FileManager.default
    private static let scripts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts")

    private func withHome(port: Int = 5432, _ run: (URL, Installer) throws -> Void) throws {
        // Foundation shortens /private/var back to /var, a symlink on macOS.
        let temporary = try #require(realpath(fm.temporaryDirectory.path, nil))
        defer { free(temporary) }
        let home = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        let realHome = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        try #require(home.path != realHome && !home.path.hasPrefix(realHome + "/"))
        try run(home, Installer(homeDirectory: home, serverPort: port, resourceDirectory: Self.scripts))
    }

    private func read(_ url: URL) throws -> JSON {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
    }

    private func handlers(_ root: JSON, _ event: String) -> [JSON] {
        ((root["hooks"] as? JSON)?[event] as? [JSON] ?? []).flatMap { $0["hooks"] as? [JSON] ?? [] }
    }

    private func mode(_ url: URL) throws -> Int {
        try #require(fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    private func inode(_ url: URL) throws -> Int {
        try #require(fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int)
    }

    @Test func claudeInstallWritesListenerAndAllHooks() throws {
        try withHome { home, installer in
            #expect(installer.inspectHarness(for: .claude) == .notInstalled)
            try installer.installHarness(for: .claude)

            let bin = home.appendingPathComponent(".minibox/bin")
            #expect(installer.listenerPath == bin.appendingPathComponent("minibox-listen").path)
            #expect(installer.listenerPath.hasPrefix("/"))
            for (installed, source) in [("minibox-listen", "minibox-listen.sh"), ("minibox-hook", "minibox-hook.sh")] {
                let url = bin.appendingPathComponent(installed)
                #expect(try Data(contentsOf: url) == Data(contentsOf: Self.scripts.appendingPathComponent(source)))
                #expect(try mode(url) == 0o755)
            }

            let settings = try read(home.appendingPathComponent(".claude/settings.json"))
            let hook = "'\(installer.hookPath)'"
            let url = " --url http://127.0.0.1:5432"
            for event in ["SessionStart", "UserPromptSubmit"] {
                let list = handlers(settings, event)
                #expect(list.count == 1)
                #expect(list.first?["type"] as? String == "command")
                #expect(list.first?["command"] as? String == "\(hook) context\(url)")
            }
            let stop = handlers(settings, "Stop")
            #expect(stop.count == 2)
            let rewake = try #require(stop.first { ($0["command"] as? String)?.contains(" rewake") == true })
            #expect(rewake["command"] as? String == "\(hook) rewake\(url)")
            #expect(rewake["asyncRewake"] as? Bool == true)
            #expect(rewake["async"] as? Bool == true)
            #expect(rewake["timeout"] as? Int == Installer.rewakeTimeoutSeconds)
            let check = try #require(stop.first { ($0["command"] as? String)?.contains(" stop ") == true })
            #expect(check["command"] as? String == "\(hook) stop --agent claude --wait-listener 3\(url)")
            #expect(check["asyncRewake"] == nil && check["async"] == nil)
            #expect(installer.inspectHarness(for: .claude) == .installedCurrent)
            #expect(installer.inspectHarness(for: .codex) == .needsUpdate)
            #expect(!fm.fileExists(atPath: home.appendingPathComponent(".codex").path))
        }
    }

    @Test func defaultPortOmitsURL() throws {
        try withHome(port: 4789) { home, installer in
            try installer.installHooks(for: .claude)
            let settings = try read(home.appendingPathComponent(".claude/settings.json"))
            #expect(handlers(settings, "SessionStart").first?["command"] as? String == "'\(installer.hookPath)' context")
        }
    }

    @Test func codexGetsOnlyTheStopHook() throws {
        try withHome { home, installer in
            try installer.installHarness(for: .codex)
            let file = home.appendingPathComponent(".codex/hooks.json")
            let root = try read(file)
            #expect(Set((root["hooks"] as? JSON)?.keys.map { $0 } ?? []) == ["Stop"])
            let stop = handlers(root, "Stop")
            #expect(stop.count == 1)
            #expect(stop.first?["command"] as? String == "'\(installer.hookPath)' stop --agent codex --url http://127.0.0.1:5432")
            #expect(try String(contentsOf: file, encoding: .utf8).contains("asyncRewake") == false)
            #expect(!fm.fileExists(atPath: home.appendingPathComponent(".claude/settings.json").path))
            #expect(installer.inspectHarness(for: .codex) == .installedCurrent)
        }
    }

    @Test func mergeKeepsOtherSettingsIsIdempotentAndUninstallsOnlyItsOwn() throws {
        try withHome { home, installer in
            let directory = home.appendingPathComponent(".claude")
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("settings.json")
            let original: JSON = [
                "model": "opus",
                "permissions": ["allow": ["Bash(git status)"], "deny": []],
                "enabledPlugins": ["example@market": true],
                "hooks": [
                    "Stop": [["hooks": [["type": "command", "command": "/usr/local/bin/notify-done", "timeout": 5]]]],
                    "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "~/guard.sh"]]]],
                    "SessionStart": [["matcher": "startup", "hooks": [["type": "command", "command": "direnv export bash"]]]]
                ]
            ]
            try JSONSerialization.data(withJSONObject: original, options: [.prettyPrinted]).write(to: file)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)

            try installer.installHarness(for: .claude)
            let installed = try read(file)
            #expect(installed["model"] as? String == "opus")
            #expect(NSDictionary(dictionary: installed["permissions"] as? JSON ?? [:])
                .isEqual(to: original["permissions"] as? JSON ?? [:]))
            #expect(handlers(installed, "PreToolUse").map { $0["command"] as? String } == ["~/guard.sh"])
            #expect(handlers(installed, "Stop").compactMap { $0["command"] as? String }.first == "/usr/local/bin/notify-done")
            #expect(handlers(installed, "Stop").count == 3)
            #expect(handlers(installed, "SessionStart").count == 2)
            #expect(try mode(file) == 0o644)

            // A second run finds every handler current and does not touch the file.
            let bytes = try Data(contentsOf: file)
            let node = try inode(file)
            try installer.installHarness(for: .claude)
            #expect(try Data(contentsOf: file) == bytes)
            #expect(try inode(file) == node)
            for event in ["SessionStart", "UserPromptSubmit", "Stop"] {
                let ours = handlers(try read(file), event).filter { ($0["command"] as? String)?.contains("/.minibox/bin/minibox-hook") == true }
                #expect(ours.count == (event == "Stop" ? 2 : 1))
            }

            // An older MiniBox handler is replaced in place, not duplicated.
            var stale = try read(file)
            var hooks = try #require(stale["hooks"] as? JSON)
            var groups = try #require(hooks["UserPromptSubmit"] as? [JSON])
            groups[0]["hooks"] = [["type": "command", "command": "'\(installer.hookPath)' context --old"]]
            hooks["UserPromptSubmit"] = groups
            stale["hooks"] = hooks
            try JSONSerialization.data(withJSONObject: stale).write(to: file)
            #expect(installer.inspectHarness(for: .claude) == .needsUpdate)
            try installer.installHooks(for: .claude)
            let refreshed = handlers(try read(file), "UserPromptSubmit")
            #expect(refreshed.map { $0["command"] as? String } == ["'\(installer.hookPath)' context --url http://127.0.0.1:5432"])

            // Uninstall restores exactly the user's own structure.
            try installer.uninstallHooks(for: .claude)
            let restored = try read(file)
            #expect(NSDictionary(dictionary: restored).isEqual(to: original))
            try installer.uninstallHooks(for: .claude)
            #expect(NSDictionary(dictionary: try read(file)).isEqual(to: original))
            #expect(try mode(file) == 0o644)
        }
    }

    @Test func uninstallKeepsUserHandlersSharingAGroup() throws {
        // Only a string: this test never touches the file system.
        let hookPath = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(".minibox/bin/minibox-hook").path
        let shared: JSON = ["hooks": ["Stop": [["hooks": [
            ["type": "command", "command": "say done"],
            ["type": "command", "command": "'\(hookPath)' stop --agent claude"]
        ]]]]]
        let data = try JSONSerialization.data(withJSONObject: shared)
        let removed = try #require(try Installer.mergingHooks(into: data, host: .claude, hookPath: hookPath,
                                                              serverPort: 4789, install: false))
        let root = try #require(JSONSerialization.jsonObject(with: removed) as? JSON)
        #expect(handlers(root, "Stop").map { $0["command"] as? String } == ["say done"])
        // Nothing of ours: nothing to write.
        #expect(try Installer.mergingHooks(into: removed, host: .claude, hookPath: hookPath, serverPort: 4789, install: false) == nil)
        #expect(try Installer.mergingHooks(into: nil, host: .claude, hookPath: hookPath, serverPort: 4789, install: false) == nil)
        // Install into an empty file, then uninstall: no hooks key is left behind.
        let fresh = try #require(try Installer.mergingHooks(into: Data(), host: .codex, hookPath: hookPath, serverPort: 4789, install: true))
        let cleared = try #require(try Installer.mergingHooks(into: fresh, host: .codex, hookPath: hookPath, serverPort: 4789, install: false))
        #expect((try JSONSerialization.jsonObject(with: cleared) as? JSON)?.isEmpty == true)
    }

    @Test func invalidOrLinkedSettingsAreNeverRewritten() throws {
        try withHome { home, installer in
            let directory = home.appendingPathComponent(".claude")
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("settings.json")
            for broken in ["{\"hooks\": ", "[1, 2]", "{\"hooks\": [1]}", "{\"hooks\": {\"Stop\": {\"a\": 1}}}"] {
                try Data(broken.utf8).write(to: file)
                #expect(throws: Installer.InstallationError.self) { try installer.installHooks(for: .claude) }
                #expect(try String(contentsOf: file, encoding: .utf8) == broken)
            }
            // Not UTF-8 (a UTF-16 file with a byte-order mark): refused, bytes kept.
            let utf16 = try #require("{\"model\": \"opus\"}".data(using: .utf16))
            try utf16.write(to: file)
            #expect(throws: Installer.InstallationError.self) { try installer.installHooks(for: .claude) }
            #expect(try Data(contentsOf: file) == utf16)
            try Data("{\"hooks\": {\"Stop\": {\"a\": 1}}}".utf8).write(to: file)
            #expect(installer.inspectHarness(for: .claude) == .inaccessible)

            let target = home.appendingPathComponent("dotfiles-settings.json")
            try Data("{\"model\": \"opus\"}".utf8).write(to: target)
            try fm.removeItem(at: file)
            try fm.createSymbolicLink(at: file, withDestinationURL: target)
            #expect(throws: Installer.InstallationError.self) { try installer.installHooks(for: .claude) }
            #expect(installer.inspectHarness(for: .claude) == .symlinkRefused)
            #expect(try String(contentsOf: target, encoding: .utf8) == "{\"model\": \"opus\"}")
        }
    }

    @Test func listenerToolsRefreshAndUninstall() throws {
        try withHome { home, installer in
            try installer.installHarness(for: .claude)
            let listener = home.appendingPathComponent(".minibox/bin/minibox-listen")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: listener)
            #expect(installer.inspectHarness(for: .claude) == .needsUpdate)
            try installer.installListenerTools()
            #expect(try Data(contentsOf: listener) == Data(contentsOf: Self.scripts.appendingPathComponent("minibox-listen.sh")))
            #expect(installer.inspectHarness(for: .claude) == .installedCurrent)

            let other = home.appendingPathComponent(".minibox/bin/user-tool")
            try Data("keep".utf8).write(to: other)
            try installer.uninstallHooks(for: .claude)
            try installer.uninstallListenerTools()
            #expect(!fm.fileExists(atPath: listener.path))
            #expect(fm.fileExists(atPath: other.path))
            #expect(installer.inspectHarness(for: .claude) == .notInstalled)

            let missing = Installer(homeDirectory: home, serverPort: 5432,
                                    resourceDirectory: home.appendingPathComponent("nowhere"))
            #expect(throws: Installer.InstallationError.self) { try missing.installListenerTools() }
        }
    }
}
