import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

@Suite("Prism and Ticker 3.1") @MainActor
struct UnifiedPrismTickerTests {
    @Test("Discovery reads only bounded regular UTF-8 documents and never follows aliases")
    func discovery() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let skill = root.appendingPathComponent("review")
        try fm.createDirectory(at: skill, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try "revisar".write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let secret = root.appendingPathComponent(".env")
        try "omit".write(to: secret, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("CLAUDE.md"), withDestinationURL: secret)
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: skill)
        try Data([0xff]).write(to: skill.appendingPathComponent("CLAUDE.md"))
        try Data(repeating: 65, count: MiniBoxContextVault.byteLimit + 1).write(to: root.appendingPathComponent("SKILL.md"))
        try Data(repeating: 66, count: MiniBoxContextVault.byteLimit).write(to: root.appendingPathComponent("AGENTS.md"))
        let library = MiniBoxContextVault.discover(roots: [root, alias], workspaces: [root])
        #expect(library.count == 2)
        #expect(library.allSatisfy { !$0.enabled })
        #expect(library.first(where: { $0.kind == .skill })?.body == "revisar")
        #expect(library.first(where: { $0.kind == .context })?.body.utf8.count == MiniBoxContextVault.byteLimit)
        #expect(MiniBoxContextVault.discover(roots: [], workspaces: [alias]).isEmpty)
    }

    @Test("Custom blocks round trip, injection preserves existing instructions and counts actual characters")
    func library() throws {
        let suite = "minibox.test.vault.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = MiniBoxContextVault(defaults: defaults)
        var entry = MiniBoxContextVault.Entry(title: "Perfil", body: "temporário", kind: .persona)
        vault.upsert(entry)
        #expect(vault.injection.text.isEmpty)
        entry.body = String(repeating: "ç", count: 12_001)
        vault.upsert(entry)
        vault.toggle(entry, pin: true)
        vault.toggle(entry)
        let restored = MiniBoxContextVault(defaults: defaults)
        #expect(restored.entries.first?.pinned == true)
        let injected = restored.injection
        #expect(injected.truncated)
        #expect(injected.utf8ByteCount <= MiniBoxContextVault.injectionByteLimit)
        #expect(injected.utf8ByteCount >= MiniBoxContextVault.injectionByteLimit - 4)
        #expect(injected.entries.map(\.title) == ["Perfil"])
        let system = PrismPromptBuilder.systemPrompt(for: .quickSummary, hasUserInstruction: true,
            hasSourceText: false, customSystemContext: injected.merging("Base"))
        #expect(system.contains("Base\n\n[Persona · Perfil]"))
        let args = PrismHarnessRunner.buildPiCLIArguments(tier: .quickSummary,
            profile: .init(backend: .piCLI), system: system, user: "Teste")
        #expect(args.contains(system))
        restored.remove(entry.id)
        #expect(MiniBoxContextVault(defaults: defaults).entries.isEmpty)
    }

    private final class Bridge: MiniBoxTickerSurfaceBridge {
        var events: [Bool] = []
        var feedSnapshot = MiniBoxTickerFeedSnapshot(total: 3, pending: 1)
        func setDetached(_ detached: Bool) { events.append(detached) }
        func makeRail() -> AnyView { AnyView(EmptyView()) }
    }

    @Test("The Core bridge has a single owner, restores placement and never detaches on collapse")
    func placement() throws {
        let suite = "minibox.test.dock.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bus = MiniBoxUnifiedSurfaceBus(defaults: defaults)
        let bridge = Bridge()
        var reveals = 0
        bus.connect(bridge) { reveals += 1 }
        #expect(bus.expanded && !bus.detached)
        bus.toggle()
        #expect(!bus.expanded && !bus.detached)
        bridge.feedSnapshot = .init(total: 4, pending: 2)
        #expect(bus.bridge?.feedSnapshot.pending == 2)
        bus.detach()
        bus.detach()
        #expect(MiniBoxUnifiedSurfaceBus(defaults: defaults).detached)
        bus.dock()
        #expect(bus.expanded && !bus.detached && reveals == 1)
        #expect(bridge.events == [false, true, false])
    }

    @Test("Workspace modes restore both the visible panes and the last Ticker layout")
    func workspaceModes() throws {
        let suite = "minibox.test.panes.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = Bridge()
        let bus = MiniBoxUnifiedSurfaceBus(defaults: defaults)
        bus.connect(bridge) {}
        #expect(bus.paneMode == .split)
        bus.togglePrismVisibility()
        #expect(bus.paneMode == .tickerOnly && bus.expanded)
        #expect(MiniBoxUnifiedSurfaceBus(defaults: defaults).paneMode == .tickerOnly)
        bus.toggle()
        let restored = MiniBoxUnifiedSurfaceBus(defaults: defaults)
        restored.connect(bridge) {}
        #expect(restored.paneMode == .prismOnly && !restored.expanded)
        restored.toggle()
        #expect(restored.paneMode == .tickerOnly)
        restored.togglePrismVisibility()
        #expect(restored.paneMode == .split)
        restored.toggle()
        restored.togglePrismVisibility()
        #expect(restored.paneMode == .split && restored.expanded)
        restored.detach()
        restored.setPaneMode(.tickerOnly)
        #expect(restored.expanded && !restored.detached && bridge.events.suffix(2) == [true, false])
    }

    @Test("Local Qwen, immediate fallback, one refinement per version, and staging without a response")
    func observer() async throws {
        let request = try #require(TickerLocalObserverEngine.localRequest(model: "Qwen4"))
        #expect(request.profile.backend == .splashLocal)
        #expect(request.profile.resolvedEndpointURL == "http://127.0.0.1:8000/v1")
        #expect(!request.allowFallback)
        #expect(TickerLocalObserverEngine.localRequest(model: "remote") == nil)
        let card = TickerInteractionState(actions: [.init(id: "go", label: "Publicar")], callbackURL: "https://private.invalid")
        var item = TickerItem(text: "Deploy em produção", fullContent: "Plano completo", interaction: card)
        let engine = TickerLocalObserverEngine { _, prompt in
            #expect(prompt.contains("Política") && prompt.contains("Plano completo") && prompt.contains("Publicar"))
            #expect(!prompt.contains("private.invalid"))
            return #"{"intent":"Revisar versão","risk":"Impacto no site","draft":"Qual o plano de reversão?"}"#
        }
        let base = engine.brief(for: item, context: "Política")
        #expect(!base.refined && base.risk != nil)
        #expect(TickerLocalObserverEngine.parse("{}", baseline: base) == base)
        engine.observe(item, context: "Política", refine: true)
        engine.observe(item, context: "Política", refine: true)
        #expect(engine.pending.count == 1)
        await engine.refinement?.value
        let result = engine.brief(for: item, context: "Política")
        #expect(result.refined && result.draft == "Qual o plano de reversão?")
        engine.observe(item, context: "Política", refine: true)
        #expect(engine.pending.isEmpty)
        #expect(!engine.brief(for: item, context: "").refined)
        let staged = try #require(TickerStagedReply(item: item, text: result.draft))
        #expect(staged.note(for: item) == result.draft)
        #expect(item.hasPendingInteraction && item.interaction?.response == nil)
        item.interaction?.actions[0].label = "Outra rodada"
        #expect(staged.note(for: item) == nil)
        #expect(!engine.brief(for: item, context: "Política").refined)
        item.interaction = nil
        #expect(TickerStagedReply(item: item, text: result.draft) == nil)
    }

    @Test("Raw status and metadata never turn a read-only alert into a request")
    func humanizer() {
        let logs = "Source: waf_logs · Rule: waf_curl_sensitive_path · Severity: BREACH"
        let item = TickerItem(text: "[NEEDS DECISION] [INVESTIGATING] [CONTAINED] [BREACH] Acesso suspeito · \(logs)",
                              details: logs, channel: "containment")
        let engine = TickerAILayerEngine(cacheURL: nil)
        #expect(engine.cleanLayer1Title(for: item) == "Acesso suspeito")
        #expect(engine.cleanLayer1Takeaway(for: item) == "Confira o alcance da contenção")
        #expect(TickerAILayerEngine.statusLabel(for: item) != "Sua decisão")
        #expect(item.observerEvidence.contains(logs))
    }

    @Test("Sol v3.1.0 Pass-1 regressions: skill content-hash consent, UTF-8 byte & merge caps, disabled-tool bus guard, ⌘T conflict check, coPilot hash keying")
    func solV310Regressions() async throws {
        // 1. P1-3: Modified skill file MUST lose enabled consent on rescan until re-reviewed!
        let suite = "minibox.test.sol31.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("minibox-skill-hash-\(UUID().uuidString)")
        let skillDir = dir.appendingPathComponent("review")
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let skillFile = skillDir.appendingPathComponent("SKILL.md")
        try "Safe initial skill instructions".write(to: skillFile, atomically: true, encoding: .utf8)

        let vault = MiniBoxContextVault(defaults: defaults)
        vault.setDirectories([dir.resolvingSymlinksInPath().path])
        for _ in 0..<40 where vault.scanning { try await Task.sleep(for: .milliseconds(15)) }
        let initialSkill = try #require(vault.entries.first(where: { $0.title == "review" && $0.kind == .skill }))
        vault.toggle(initialSkill)
        #expect(vault.entries.first(where: { $0.id == initialSkill.id })?.enabled == true)

        // Unchanged rescan preserves consent
        vault.refresh()
        for _ in 0..<40 where vault.scanning { try await Task.sleep(for: .milliseconds(15)) }
        #expect(vault.entries.first(where: { $0.id == initialSkill.id })?.enabled == true)

        // Modified content on disk MUST disable consent!
        try "Injected replacement instructions".write(to: skillFile, atomically: true, encoding: .utf8)
        vault.refresh()
        for _ in 0..<40 where vault.scanning { try await Task.sleep(for: .milliseconds(15)) }
        #expect(vault.entries.first(where: { $0.id == initialSkill.id })?.enabled == false)

        // Passing the STALE pre-modification entry to toggle() MUST NOT enable the replacement content!
        vault.toggle(initialSkill)
        #expect(vault.entries.first(where: { $0.id == initialSkill.id })?.enabled == false)

        // 1b. P1-4: PrismSessionRecord persists & restores isTickerDraft across JSON round-trip
        let draftRecord = PrismSessionRecord(
            title: "Ticker handoff",
            sourceAppName: "Ticker",
            captureMethod: "Ticker",
            sourceText: "Card evidence",
            isTickerDraft: true
        )
        let encodedRec = try JSONEncoder().encode(draftRecord)
        let decodedRec = try JSONDecoder().decode(PrismSessionRecord.self, from: encodedRec)
        #expect(decodedRec.isTickerDraft == true)

        // 1c. P2-4: MiniAppRegistry refuses to assign global ⌘T (reserved for Prism Ticker drawer)
        let cmdT = HotkeyDescriptor(keyCode: 17, carbonModifiers: UInt32(0x0100))
        #expect(MiniAppRegistry.isReservedLocalShortcut(cmdT) == true)

        // 2. P2-1: Injection cap strictly enforces UTF-8 bytes (even with 4-byte emoji) & aggregate merge cap
        var emojiBlock = MiniBoxContextVault.Entry(title: "Emoji", body: String(repeating: "🔥", count: 5_000)) // 20,000 UTF-8 bytes
        emojiBlock.enabled = true
        vault.upsert(emojiBlock)
        let inj = vault.injection
        #expect(inj.utf8ByteCount <= MiniBoxContextVault.injectionByteLimit)
        #expect(inj.truncated == true)
        let hugeExisting = String(repeating: "A", count: 30_000)
        let merged = try #require(inj.merging(hugeExisting))
        #expect(merged.utf8.count <= MiniBoxContextVault.mergedByteLimit)

        // 3. P2-3: Unified bus hides bridge when disabled and blocks dock when Prism is disabled
        final class DummyBridge: MiniBoxTickerSurfaceBridge {
            var feedSnapshot: MiniBoxTickerFeedSnapshot { .init(total: 1, pending: 1) }
            var detachedCalls: [Bool] = []
            func setDetached(_ detached: Bool) { detachedCalls.append(detached) }
            func makeRail() -> AnyView { AnyView(EmptyView()) }
        }
        let bus = MiniBoxUnifiedSurfaceBus(defaults: defaults)
        let dummy = DummyBridge()
        var tickerEnabled = true
        var prismEnabled = true
        var revealCount = 0
        bus.connect(
            dummy,
            isBridgeEnabled: { tickerEnabled },
            isPrismEnabled: { prismEnabled },
            reveal: { revealCount += 1 }
        )
        #expect(bus.bridge != nil)
        tickerEnabled = false
        #expect(bus.bridge == nil)
        bus.detach()
        prismEnabled = false
        bus.dock(reveal: true)
        #expect(bus.detached == true)
        #expect(revealCount == 0)

        // 4. P1-2: Co-Pilot conversation key changes when item content changes (preventing stale turns on reopen)
        var item = TickerItem(text: "Original", details: "v1")
        let key1 = TickerAILayerEngine.coPilotKey(for: item)
        item.details = "v2"
        let key2 = TickerAILayerEngine.coPilotKey(for: item)
        #expect(key1 != key2)
    }
}
