import Foundation
import MiniBoxCore
import Testing

struct MiniBoxAgentSkillInstallerTests {
    private let fm = FileManager.default

    private func withHome(_ run: (URL, MiniBoxAgentSkillInstaller) throws -> Void) throws {
        // Foundation shortens /private/var back to /var, a symlink on macOS.
        let temporary = try #require(realpath(fm.temporaryDirectory.path, nil))
        defer { free(temporary) }
        let home = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        try run(home, MiniBoxAgentSkillInstaller(homeDirectory: home, serverPort: 5432))
    }

    @Test func detectionAndLifecycle() throws {
        try withHome { home, installer in
            #expect(installer.detectedTargets().isEmpty)
            for folder in [".claude", ".gemini/antigravity", ".pi", ".local/bin"] {
                try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            let binary = home.appendingPathComponent(".local/bin/codex")
            try Data().write(to: binary)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
            #expect(installer.detectedTargets() == [.claude, .codex, .antigravity, .pi])
            let count = try installer.installAllDetected(excluding: [.pi])
            #expect(count == 3)
            #expect(installer.inspectStatus(for: .pi) == .notInstalled)
            #expect(installer.inspectStatus(for: .codex) == .installedCurrent)
            let directory = home.appendingPathComponent(".codex/skills/minibox-2way")
            let skill = directory.appendingPathComponent("SKILL.md")
            let canonical = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(serverPort: 5432)
            #expect(try String(contentsOf: skill, encoding: .utf8) == canonical)
            #expect(canonical.hasPrefix("---\nname: minibox-2way\ndescription: "))
            #expect(canonical.contains("\n---\n\n#"))
            for term in ["ticker_ask", "ticker_inbox", "full_content", "response_id", "127.0.0.1:5432/mcp"] {
                #expect(canonical.contains(term))
            }
            #expect(!canonical.contains("Bearer"))
            #expect(!canonical.contains("MINIBOX_TOKEN"))
            #expect(!canonical.contains(home.path))
            // Unrelated user SKILL.md must be flagged as unmanagedConflict and NEVER overwritten or deleted!
            try Data("unrelated custom skill".utf8).write(to: skill)
            #expect(installer.inspectStatus(for: .codex) == .unmanagedConflict)
            #expect(throws: MiniBoxAgentSkillInstaller.InstallationError.self) { try installer.install(target: .codex) }
            #expect(throws: MiniBoxAgentSkillInstaller.InstallationError.self) { try installer.uninstall(target: .codex) }
            #expect(try String(contentsOf: skill, encoding: .utf8) == "unrelated custom skill")

            // Outdated MiniBox-managed SKILL.md reports .needsUpdate and updates/uninstalls cleanly.
            try Data("---\nname: minibox-2way\ndescription: old\n---\n\n# Talk to Tiago through MiniBox\nold body\n".utf8).write(to: skill)
            #expect(installer.inspectStatus(for: .codex) == .needsUpdate)
            try installer.install(target: .codex)
            #expect(installer.inspectStatus(for: .codex) == .installedCurrent)
            try installer.uninstall(target: .codex)
            #expect(installer.inspectStatus(for: .codex) == .notInstalled)
            #expect(!fm.fileExists(atPath: directory.path))

            let repo = home.appendingPathComponent("repo")
            try fm.createDirectory(at: repo, withIntermediateDirectories: false)
            try installer.install(target: .workspace(repo))
            let other = repo.appendingPathComponent(".claude/skills/minibox-2way/notes.md")
            try Data("keep".utf8).write(to: other)
            try installer.uninstall(target: .workspace(repo))
            #expect(try String(contentsOf: other, encoding: .utf8) == "keep")
            #expect(installer.inspectStatus(for: .workspace(repo)) == .notInstalled)
        }
    }

    @Test func refusesDirectoryAndFileSymlinks() throws {
        try withHome { home, installer in
            func verifyRefusal() {
                #expect(installer.inspectStatus(for: .claude) == .symlinkRefused)
                #expect(throws: MiniBoxAgentSkillInstaller.InstallationError.self) { try installer.install(target: .claude) }
                #expect(throws: MiniBoxAgentSkillInstaller.InstallationError.self) { try installer.uninstall(target: .claude) }
            }
            let agent = home.appendingPathComponent(".claude")
            let outside = home.appendingPathComponent("other")
            try fm.createDirectory(at: outside, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: agent, withDestinationURL: outside)
            verifyRefusal()
            #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
            try fm.removeItem(at: agent)

            let directory = agent.appendingPathComponent("skills/minibox-2way")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let original = outside.appendingPathComponent("original")
            try Data("safe".utf8).write(to: original)
            let link = directory.appendingPathComponent("SKILL.md")
            try fm.createSymbolicLink(at: link, withDestinationURL: original)
            verifyRefusal()
            #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == original.path)
            #expect(try String(contentsOf: original, encoding: .utf8) == "safe")
        }
    }

    @Test("The copied instruction works with the skill, MCP or plain HTTP, and the skill knows the spoken phrase")
    func copiedInstruction() {
        let prompt = MiniBoxAgentSkillInstaller.quickTalkToMePrompt(serverPort: 5432)
        #expect(prompt.hasPrefix("A partir de agora, me responda pelo Veto Radar"))
        #expect(prompt.contains("em toda esta conversa, até eu pedir para parar"))
        for route in ["minibox-2way", "http://127.0.0.1:5432/mcp", "http://127.0.0.1:5432/api/v1/skill.md"] {
            #expect(prompt.contains(route))
        }
        #expect(MiniBoxAgentSkillInstaller.canonicalSkillMarkdown().contains("me responde pelo ticker"))
    }
}
