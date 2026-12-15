import Foundation
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Ajustes → Agentes: the switch that writes the wake hooks, and the two-click session reset.
/// Every file lives in a temporary home; nothing reads or writes the real ~/.claude, ~/.codex or ~/.minibox.
@MainActor
@Suite("Veto: wake hooks switch and session reset")
struct VetoWakeAndResetSettingsTests {
    private typealias JSON = [String: Any]

    private func json(_ url: URL) throws -> JSON {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
    }

    private func requireTemporary(_ desk: SettingsDesk) throws {
        let realHome = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        try #require(desk.home.path != realHome && !desk.home.path.hasPrefix(realHome + "/"))
    }

    @Test("The switch is off by default and names every file it writes")
    func offByDefaultAndNamesItsFiles() throws {
        let desk = SettingsDesk()
        try requireTemporary(desk)
        try desk.install(".codex")
        desk.context.agents.refresh()
        let entry = try desk.entry("agents-wake")
        #expect(entry.pane == .agents)
        guard case .toggle(let isOn, _) = try #require(entry.controls.first) else { Issue.record("no switch"); return }
        #expect(!isOn)
        for file in ["~/.claude/settings.json", "~/.codex/hooks.json", "~/.minibox/bin/minibox-listen", "~/.minibox/bin/minibox-hook"] {
            #expect(entry.state.text.contains(file), "\(file)")
        }
        #expect(entry.state.text.contains("/hooks"))
        #expect(!FileManager.default.fileExists(atPath: desk.home.appendingPathComponent(".claude/settings.json").path))
    }

    @Test("On merges into the user's settings, off removes only MiniBox's handlers, and both are safe twice")
    func onMergesOffRestores() throws {
        let desk = SettingsDesk()
        try requireTemporary(desk)
        let claude = desk.home.appendingPathComponent(".claude/settings.json")
        let codex = desk.home.appendingPathComponent(".codex/hooks.json")
        try desk.install(".claude")
        try desk.install(".codex")
        let mine: JSON = ["theme": "dark", "hooks": ["Stop": [["hooks": [["type": "command", "command": "echo mine"]]]]]]
        try JSONSerialization.data(withJSONObject: mine).write(to: claude)
        desk.context.agents.refresh()

        try desk.flip("agents-wake")
        let agents = desk.context.agents
        #expect(agents.failure == nil, "\(agents.failure ?? "")")
        #expect(agents.wakeHooksOn)
        let merged = try json(claude)
        #expect(merged["theme"] as? String == "dark")
        let commands = ((merged["hooks"] as? JSON)?["Stop"] as? [JSON] ?? []).flatMap { $0["hooks"] as? [JSON] ?? [] }
            .compactMap { $0["command"] as? String }
        #expect(commands.contains("echo mine"))
        #expect(commands.contains { $0.contains("/.minibox/bin/minibox-hook") })
        #expect(FileManager.default.fileExists(atPath: codex.path))
        let listener = desk.home.appendingPathComponent(".minibox/bin/minibox-listen")
        #expect(FileManager.default.isExecutableFile(atPath: listener.path))
        // A second "on" writes nothing: same file, same bytes.
        let inode = try FileManager.default.attributesOfItem(atPath: claude.path)[.systemFileNumber] as? Int
        let bytes = try Data(contentsOf: claude)
        agents.setWakeHooks(true)
        #expect(try FileManager.default.attributesOfItem(atPath: claude.path)[.systemFileNumber] as? Int == inode)
        #expect(try Data(contentsOf: claude) == bytes)
        #expect(try desk.entry("agents-wake").state.kind == .good)

        try desk.flip("agents-wake")
        #expect(!agents.wakeHooksOn)
        let restored = try json(claude)
        #expect(restored["theme"] as? String == "dark")
        let left = ((restored["hooks"] as? JSON)?["Stop"] as? [JSON] ?? []).flatMap { $0["hooks"] as? [JSON] ?? [] }
            .compactMap { $0["command"] as? String }
        #expect(left == ["echo mine"])
        #expect(!FileManager.default.fileExists(atPath: listener.path))
        agents.setWakeHooks(false)
        #expect(agents.failure == nil)
        #expect(try json(claude)["theme"] as? String == "dark")
    }

    @Test("Uninstalling one host keeps the scripts while another host still runs them")
    func harnessUninstallKeepsSharedScripts() throws {
        let desk = SettingsDesk()
        try requireTemporary(desk)
        let installer = MiniBoxAgentSkillInstaller(homeDirectory: desk.home, serverPort: 4789, resourceDirectory: SettingsDesk.scripts)
        try installer.installHarness(for: .claude)
        try installer.installHarness(for: .codex)
        let hook = desk.home.appendingPathComponent(".minibox/bin/minibox-hook").path
        try installer.uninstallHarness(for: .codex)
        #expect(!installer.hasHooks(for: .codex) && installer.hasHooks(for: .claude))
        #expect(FileManager.default.fileExists(atPath: hook))
        try installer.uninstallHarness(for: .claude)
        #expect(!installer.hasHooks(for: .claude))
        #expect(!FileManager.default.fileExists(atPath: hook))
        try installer.uninstallHarness(for: .claude)
    }

    @Test("A session with a key or a bound thread gets a reset icon that asks before it resets")
    func resetAsksFirst() throws {
        let desk = SettingsDesk()
        desk.defaults.set("digest", forKey: "minibox.ticker.session.local:agente-demo")
        desk.defaults.set("local:outro-agente", forKey: "minibox.ticker.origin.abc")
        desk.defaults.set("mac_remote", forKey: "minibox.ticker.origin.def")
        var resets: [String] = []
        desk.context.resetSessionOverride = { resets.append($0); return true }
        #expect(desk.context.computers.resettableSessionIDs() == ["agente-demo", "outro-agente"])

        let idle = try desk.entry("session-agente-demo")
        #expect(idle.group == "Sessões das IAs")
        guard case .button(let icon) = try #require(idle.controls.first) else { Issue.record("no icon"); return }
        #expect(icon.title.isEmpty && icon.symbol == "arrow.counterclockwise")
        #expect(icon.help == "Resetar a sessão agente-demo")
        _ = icon.perform()
        #expect(resets.isEmpty, "the first click only asks")

        let asking = try desk.entry("session-agente-demo")
        #expect(asking.state.text.contains("Resetar?"))
        try desk.press("Cancelar", in: "session-agente-demo")
        #expect(resets.isEmpty)
        #expect(try desk.entry("session-agente-demo").state.text.contains("403"))

        _ = icon.perform()
        try desk.press("Confirmar", in: "session-agente-demo")
        #expect(resets == ["agente-demo"])
        #expect(try desk.entry("session-agente-demo").state.text.contains("Resetada"))
    }

    @Test("The Radar's reset clears the key and the thread binding, so the row goes away")
    func radarResetClearsTheSession() throws {
        let suite = "minibox.test.reset.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let broker = TickerResponseBroker()
        let principals = TickerPrincipalStore(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker)
        let handler = TickerMCPHandler(store: TickerStore(storageURL: dir.appendingPathComponent("board.json")),
                                       config: TickerConfigStore(defaults: defaults), broker: broker,
                                       templateStore: .init(storageURL: dir.appendingPathComponent("templates.json")),
                                       principalStore: principals)
        _ = try #require(principals.issueSessionKey("local:agente-demo"))
        defaults.set("local:agente-demo", forKey: "minibox.ticker.origin.abc")
        #expect(principals.resettableSessionIDs() == ["agente-demo"])
        #expect(handler.handle(.init(method: "POST", path: "/api/sessions/agente-demo/reset-key")).statusCode == 403)
        #expect(principals.resettableSessionIDs() == ["agente-demo"])
        #expect(handler.handle(.radarResetKey(sessionID: "agente-demo")).statusCode == 200)
        #expect(principals.resettableSessionIDs().isEmpty)
    }
}
