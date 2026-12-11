import Foundation
import MiniBoxCore
@testable import PrismTool
import Testing

@Suite("Prism Workspace Context, Navigation & Pi CLI Full Power")
struct PrismWorkspaceAndPiTests {
    @Test("PrismWorkspaceStore persists savedProjects, recentFolders (cap 12), and autoActivatePiOnFolderAttach under minibox.prism.* keys")
    @MainActor
    func workspaceStorePersistenceAndKeys() throws {
        #expect(PrismWorkspaceStore.savedProjectsKey.hasPrefix("minibox.prism."))
        #expect(PrismWorkspaceStore.recentFoldersKey.hasPrefix("minibox.prism."))
        #expect(PrismWorkspaceStore.autoPiFullPowerKey.hasPrefix("minibox.prism."))

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-ws-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "prism-ws-store-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var folders: [URL] = []
        for idx in 1...14 {
            let dir = tempRoot.appendingPathComponent("project-\(idx)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            folders.append(dir)
        }

        let store = PrismWorkspaceStore(defaults: defaults)
        #expect(store.autoActivatePiOnFolderAttach == true)
        #expect(store.savedProjects.isEmpty)
        #expect(store.recentFolders.isEmpty)

        // Pin & toggle auto-activate
        store.pinProject(path: folders[0].path, name: "Alpha Studio")
        store.pinProject(path: folders[1].path)
        #expect(store.isPinned(path: folders[0].path) == true)
        #expect(store.isPinned(path: folders[1].path) == true)
        #expect(store.isPinned(path: folders[2].path) == false)
        #expect(store.savedProjects.first?.name == "project-2")
        #expect(store.savedProjects.last?.name == "Alpha Studio")

        // Record 14 recent folders -> capped at 12, newest first
        for folder in folders {
            store.recordRecentFolder(folder.path)
        }
        #expect(store.recentFolders.count == 12)
        #expect(store.recentFolders.first == folders[13].standardizedFileURL.path)
        #expect(!store.recentFolders.contains(folders[0].standardizedFileURL.path))

        store.autoActivatePiOnFolderAttach = false

        // Reload fresh instance from same UserDefaults suite
        let reloaded = PrismWorkspaceStore(defaults: defaults)
        #expect(reloaded.autoActivatePiOnFolderAttach == false)
        #expect(reloaded.savedProjects.count == 2)
        #expect(reloaded.isPinned(path: folders[0].path) == true)
        #expect(reloaded.recentFolders.count == 12)
        #expect(reloaded.recentFolders.first == folders[13].standardizedFileURL.path)

        // Unpin removes cleanly and persists
        reloaded.unpinProject(path: folders[0].path)
        #expect(reloaded.isPinned(path: folders[0].path) == false)
        let reloadedAgain = PrismWorkspaceStore(defaults: defaults)
        #expect(reloadedAgain.savedProjects.count == 1)
    }

    @Test("listDirectoryEntries filters build/VCS noise, sorts folders before files, and parentDirectory stops at root")
    func directoryListingAndParentNavigation() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-ws-list-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let fm = FileManager.default
        for ignored in [".git", ".build", "node_modules", "DerivedData", ".swiftpm"] {
            try fm.createDirectory(at: tempRoot.appendingPathComponent(ignored, isDirectory: true), withIntermediateDirectories: true)
        }
        try Data().write(to: tempRoot.appendingPathComponent(".DS_Store"))

        try fm.createDirectory(at: tempRoot.appendingPathComponent("zebra", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: tempRoot.appendingPathComponent("Alpha", isDirectory: true), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: tempRoot.appendingPathComponent("README.md"))
        try Data("swift".utf8).write(to: tempRoot.appendingPathComponent("Package.swift"))
        try Data("a".utf8).write(to: tempRoot.appendingPathComponent("alpha.txt"))

        let entries = PrismWorkspaceStore.listDirectoryEntries(at: tempRoot.path)
        let names = entries.map(\.name)
        #expect(names == ["Alpha", "zebra", "alpha.txt", "Package.swift", "README.md"])
        #expect(entries[0].isDirectory == true)
        #expect(entries[1].isDirectory == true)
        #expect(entries[2].isDirectory == false)
        #expect(entries[2].fileSize == 1)

        // Parent navigation
        let childPath = tempRoot.appendingPathComponent("Alpha", isDirectory: true).path
        #expect(PrismWorkspaceStore.parentDirectory(of: childPath) == tempRoot.standardizedFileURL.path)
        #expect(PrismWorkspaceStore.parentDirectory(of: "/") == nil)
    }

    @Test("resolveSafeReferencedFile blocks ../ traversal, absolute paths, symlink escapes, and binary files while reading valid files")
    func safeReferencedFileSecurityAndReading() throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-ws-sec-\(UUID().uuidString)", isDirectory: true)
        let workspace = sandbox.appendingPathComponent("workspace", isDirectory: true)
        let nested = workspace.appendingPathComponent("Sources", isDirectory: true)
        let outsideFile = sandbox.appendingPathComponent("secret.txt")

        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        try Data("TOP_SECRET_OUTSIDE".utf8).write(to: outsideFile)
        try Data("struct App { let ok = true }\n".utf8).write(to: nested.appendingPathComponent("App.swift"))
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: workspace.appendingPathComponent("image.png"))

        // Symlink inside workspace pointing outside workspace MUST be blocked
        let escapeSymlink = workspace.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(at: escapeSymlink, withDestinationURL: outsideFile)

        // Symlink inside workspace pointing to a valid in-workspace file IS allowed
        let internalSymlink = workspace.appendingPathComponent("AppLink.swift")
        try FileManager.default.createSymbolicLink(at: internalSymlink, withDestinationURL: nested.appendingPathComponent("App.swift"))

        // Blocked cases
        #expect(PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "../secret.txt", inside: workspace.path) == nil)
        #expect(PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "Sources/../../secret.txt", inside: workspace.path) == nil)
        #expect(PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: outsideFile.path, inside: workspace.path) == nil)
        #expect(PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "escape.txt", inside: workspace.path) == nil)
        #expect(PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "image.png", inside: workspace.path) == nil)
        #expect(PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "Sources", inside: workspace.path) == nil)

        // Allowed in-workspace files (with and without leading @)
        let valid = PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "Sources/App.swift", inside: workspace.path)
        #expect(valid == "struct App { let ok = true }\n")
        let withAt = PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "@AppLink.swift", inside: workspace.path)
        #expect(withAt == "struct App { let ok = true }\n")

        // Character cap truncation
        let longText = String(repeating: "A", count: 500)
        try Data(longText.utf8).write(to: workspace.appendingPathComponent("long.txt"))
        let capped = try #require(
            PrismWorkspaceStore.resolveSafeReferencedFile(relativePath: "long.txt", inside: workspace.path, maxCharacters: 120)
        )
        #expect(capped.hasSuffix("[truncated]"))
        #expect(capped.count < 160)
    }

    @Test("buildReadOnlyContextSnapshot includes directory tree, AGENTS/README snippets, and safely resolved @file references")
    func readOnlyContextSnapshotContent() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-ws-snap-\(UUID().uuidString)", isDirectory: true)
        let srcDir = workspace.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        try Data("# Agent Rules\nAlways keep zero external dependencies.\n".utf8)
            .write(to: workspace.appendingPathComponent("AGENTS.md"))
        try Data("# Demo Repo\nFast macOS menu bar suite.\n".utf8)
            .write(to: workspace.appendingPathComponent("README.md"))
        try Data("public func greet() -> String { \"hello\" }\n".utf8)
            .write(to: srcDir.appendingPathComponent("Greet.swift"))

        let snapshot = try #require(
            PrismWorkspaceStore.buildReadOnlyContextSnapshot(
                for: workspace.path,
                prompt: "Review @Sources/Greet.swift and ignore @../etc/passwd and user@example.com"
            )
        )

        #expect(snapshot.contains("Sources/"))
        #expect(snapshot.contains("AGENTS.md"))
        #expect(snapshot.contains("Always keep zero external dependencies."))
        #expect(snapshot.contains("README.md"))
        #expect(snapshot.contains("Fast macOS menu bar suite."))
        #expect(snapshot.contains("### Referenced File: @Sources/Greet.swift"))
        #expect(snapshot.contains("public func greet() -> String"))
        #expect(!snapshot.contains("../etc/passwd"))
        #expect(!snapshot.contains("example.com"))
    }

    @Test("PrismSessionRecord persists & reloads workspacePath and decodes legacy JSON with workspacePath == nil")
    @MainActor
    func sessionRecordWorkspacePathPersistenceAndLegacyDecode() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-ws-session-\(UUID().uuidString)", isDirectory: true)
        let workspaceDir = tempDir.appendingPathComponent("my-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let defaults = UserDefaults(suiteName: "prism-ws-session-\(UUID().uuidString)") ?? .standard
        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let record = PrismSessionRecord(
            title: "Repo Audit",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [PrismStoredTurn(prompt: "Inspect repo", markdown: "Looks clean.", tier: .quickSummary)],
            selectedTier: .quickSummary,
            workspacePath: workspaceDir.path
        )
        store.saveSession(record)

        let reloaded = try #require(store.loadSession(id: record.id)?.record)
        #expect(reloaded.workspacePath == workspaceDir.path)

        let summary = try #require(store.index.first(where: { $0.id == record.id }))
        #expect(summary.workspacePath == workspaceDir.path)
        #expect(store.filteredIndex(query: "my-repo").map(\.id) == [record.id])

        // Legacy JSON missing workspacePath must decode cleanly with nil
        let legacyJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Old Chat",
          "sourceAppName": "Quick Chat",
          "captureMethod": "Quick Chat",
          "sourceText": "",
          "turns": [],
          "memory": {
            "summary": "",
            "notes": [],
            "updatedAt": "2026-06-01T12:00:00Z"
          },
          "selectedTier": "summary",
          "createdAt": "2026-06-01T12:00:00Z",
          "updatedAt": "2026-06-01T12:00:00Z",
          "isPinned": false
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedLegacy = try decoder.decode(PrismSessionRecord.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.workspacePath == nil)

        let legacySummaryJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Old Summary",
          "sourceAppName": "Quick Chat",
          "preview": "Hi",
          "createdAt": "2026-06-01T12:00:00Z",
          "updatedAt": "2026-06-01T12:00:00Z",
          "turnCount": 1,
          "hasImage": false,
          "hasVisual": false
        }
        """
        let decodedLegacySummary = try decoder.decode(PrismSessionSummary.self, from: Data(legacySummaryJSON.utf8))
        #expect(decodedLegacySummary.workspacePath == nil)
    }

    @Test("PrismCardSession.setWorkspacePath preserves turns & memory and insertFileMention appends @file cleanly")
    @MainActor
    func cardSessionWorkspaceAndFileMentions() throws {
        let workspaceDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-card-ws-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspaceDir) }

        let turn = PrismStoredTurn(prompt: "Initial Q", markdown: "Initial A", tier: .quickSummary)
        let memory = PrismItemMemory(summary: "Keep architecture modular", notes: ["Zero external deps"])
        let record = PrismSessionRecord(
            title: "Architecture Chat",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [turn],
            memory: memory,
            selectedTier: .quickSummary,
            profileOverride: PrismProfile(backend: .splashLocal, model: "auto", effort: .low)
        )

        let session = PrismCardSession(record: record, imagePNGData: nil)
        let originalID = session.sessionID
        let originalTurns = session.turns
        let originalMemory = session.memory

        // Attach workspace without auto-switching backend -> keeps turns & memory intact
        session.setWorkspacePath(workspaceDir.path, autoEnableFullPower: false)
        #expect(session.sessionID == originalID)
        #expect(session.turns == originalTurns)
        #expect(session.memory == originalMemory)
        #expect(session.workspacePath == workspaceDir.standardizedFileURL.path)
        #expect(session.isFullPowerWorkspaceActive == false)

        // 1-click Pi Full Power preserves turns & memory and flips to Full Power
        session.activatePiFullPower()
        #expect(session.sessionID == originalID)
        #expect(session.turns == originalTurns)
        #expect(session.memory == originalMemory)
        #expect(session.profileOverride?.backend == .piCLI)
        #expect(session.profileOverride?.model == "default")
        #expect(session.profileOverride?.effort == .low)
        #expect(session.isFullPowerWorkspaceActive == true)

        // File mention insertion spacing cases
        session.commandText = ""
        session.insertFileMention("Package.swift")
        #expect(session.commandText == "@Package.swift ")

        session.insertFileMention("Sources/App.swift")
        #expect(session.commandText == "@Package.swift @Sources/App.swift ")

        session.commandText = "Explain"
        session.insertFileMention("@README.md")
        #expect(session.commandText == "Explain @README.md ")

        // Detach workspace cleanly
        session.setWorkspacePath(nil)
        #expect(session.workspacePath == nil)
        #expect(session.turns == originalTurns)
        #expect(session.memory == originalMemory)
    }

    @Test("PrismHarnessRunner.buildPiCLIArguments configures Full Power workspace, safe read-only mode, xhigh thinking, -- separator, and @image")
    func piCLIArgumentBuilder() throws {
        let workspaceDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-pi-args-\(UUID().uuidString)", isDirectory: true)
        let imagePath = workspaceDir.appendingPathComponent("shot.png").path

        // 1. Workspace attached + default model + xhigh effort + dash-leading prompt + image
        let fullPowerArgs = PrismHarnessRunner.buildPiCLIArguments(
            tier: .quickSummary,
            profile: PrismProfile(backend: .piCLI, model: "default", effort: .xhigh),
            system: "Be concise.",
            user: "- list all Swift targets",
            workspaceURL: workspaceDir,
            imageFilePath: imagePath
        )

        #expect(fullPowerArgs.contains("-p"))
        #expect(fullPowerArgs.contains("--no-session"))
        #expect(!fullPowerArgs.contains("--no-tools"))
        #expect(!fullPowerArgs.contains("--model"))
        #expect(fullPowerArgs.contains("--append-system-prompt"))
        #expect(!fullPowerArgs.contains("--system-prompt"))

        let thinkingIdx = try #require(fullPowerArgs.firstIndex(of: "--thinking"))
        #expect(fullPowerArgs[thinkingIdx + 1] == "xhigh")

        let separatorIdx = try #require(fullPowerArgs.firstIndex(of: "--"))
        #expect(fullPowerArgs[separatorIdx + 1] == "@\(imagePath)")
        #expect(fullPowerArgs[separatorIdx + 2] == "- list all Swift targets")

        // 2. Custom explicit model is forwarded
        let customModelArgs = PrismHarnessRunner.buildPiCLIArguments(
            tier: .quickSummary,
            profile: PrismProfile(backend: .piCLI, model: "custom/qwen-model", effort: .medium),
            system: "Be concise.",
            user: "hello",
            workspaceURL: workspaceDir
        )
        let modelIdx = try #require(customModelArgs.firstIndex(of: "--model"))
        #expect(customModelArgs[modelIdx + 1] == "custom/qwen-model")

        // 3. No workspace + quickSummary -> prompt-injection safety (--system-prompt + --no-tools)
        let readOnlyArgs = PrismHarnessRunner.buildPiCLIArguments(
            tier: .quickSummary,
            profile: PrismProfile(backend: .piCLI, model: "auto", effort: .low),
            system: "Summarize.",
            user: "- bullet input",
            workspaceURL: nil
        )
        #expect(readOnlyArgs.contains("--no-tools"))
        #expect(readOnlyArgs.contains("--system-prompt"))
        #expect(!readOnlyArgs.contains("--append-system-prompt"))
        #expect(!readOnlyArgs.contains("--model"))
        let roSepIdx = try #require(readOnlyArgs.firstIndex(of: "--"))
        #expect(readOnlyArgs[roSepIdx + 1] == "- bullet input")

        // 4. No workspace + agentAction -> tools enabled with --append-system-prompt
        let agentArgs = PrismHarnessRunner.buildPiCLIArguments(
            tier: .agentAction,
            profile: PrismProfile(backend: .piCLI, model: "default", effort: .high),
            system: "Investigate.",
            user: "Check git status",
            workspaceURL: nil
        )
        #expect(!agentArgs.contains("--no-tools"))
        #expect(agentArgs.contains("--append-system-prompt"))
        #expect(!agentArgs.contains("--system-prompt"))
    }

    @Test("PrismCardHostState stashes and restores unsent Quick Chat drafts across app switches and back/forward navigation")
    @MainActor
    func hostStatePreservesUnsentDraftAcrossSessionSwitches() throws {
        let dirA = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-draft-a-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-draft-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let sessionA = PrismCardSession(
            ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat")
        )
        sessionA.setWorkspacePath(dirA.path, autoEnableFullPower: false)
        sessionA.commandText = "Explain why migration 042 locks the table"

        let sessionB = PrismCardSession(
            ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat")
        )
        sessionB.setWorkspacePath(dirB.path, autoEnableFullPower: false)
        sessionB.commandText = "Summarize this Chrome tab"

        let host = PrismCardHostState(initialSession: sessionA)
        host.pushSession(sessionB)
        #expect(host.activeSession.sessionID == sessionB.sessionID)
        #expect(host.canGoBack == true)

        // Back navigation pops App A's stashed live session with unsent draft & workspace intact
        let restoredA = try #require(host.popStashedDraftSession(id: sessionA.sessionID))
        host.setActiveWithoutPushing(restoredA, cursor: 0)
        #expect(host.activeSession.commandText == "Explain why migration 042 locks the table")
        #expect(host.activeSession.workspacePath == dirA.standardizedFileURL.path)

        // And App B's unsent prompt was stashed cleanly for Forward navigation!
        let restoredB = try #require(host.popStashedDraftSession(id: sessionB.sessionID))
        #expect(restoredB.commandText == "Summarize this Chrome tab")
        #expect(restoredB.workspacePath == dirB.standardizedFileURL.path)
    }
}
