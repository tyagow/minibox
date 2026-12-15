import AppKit
import Foundation
import MiniBoxCore
import MiniBoxSharedCore
import SwiftUI
import Testing
@testable import TickerTool

@MainActor
@Suite("TickerHandsFreeIntegration")
struct TickerHandsFreeIntegrationTests {
    private let baseNow = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeIsolatedDefaults() throws -> (defaults: UserDefaults, suiteName: String) {
        let suite = "minibox.test.handsfree.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    private func makeItem(
        source: String,
        text: String,
        details: String? = nil,
        channel: String = "engineering",
        category: String? = nil,
        messageType: String? = nil,
        priority: TickerPriority = .normal,
        metrics: [TickerMetricCard] = [],
        actions: [String] = [],
        ageSeconds: TimeInterval = 0
    ) -> TickerItem {
        let interaction: TickerInteractionState? = actions.isEmpty
            ? nil
            : TickerInteractionState(
                status: .pending,
                actions: actions.enumerated().map { idx, label in
                    TickerCardAction(id: "act_\(idx)", label: label)
                }
            )
        let visual: TickerVisualPayload? = metrics.isEmpty ? nil : TickerVisualPayload(metrics: metrics)
        return TickerItem(
            text: text,
            details: details,
            source: source,
            channel: channel,
            category: category,
            messageType: messageType,
            priority: priority,
            visual: visual,
            createdAt: baseNow.addingTimeInterval(-ageSeconds),
            interaction: interaction
        )
    }

    // MARK: - 1. Persistent Z0 Faixa Spatial Slots

    @Test func spatialSlotsStayPinnedAcrossArrivalsUpdatesTombstoneAndUrgentReclaim() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let coordinator = TickerHandsFreeCoordinator(
            defaults: defaults,
            whisperPlayer: TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine()),
            maxSlots: 3,
            cooldownSeconds: 8.0
        )

        let midas = makeItem(source: "Midas", text: "Rebalanceamento pronto", ageSeconds: 30)
        let vita = makeItem(source: "Vita", text: "HRV 72ms hoje", ageSeconds: 20)
        let noise = makeItem(source: "RSS", text: "Digest ignorado", ageSeconds: 10)

        let placements: [UUID: TickerReaderPlacement] = [
            midas.id: .goodToKnow,
            vita.id: .goodToKnow,
            noise.id: .filtered
        ]

        // Initial fill: filtered noise is excluded; Vita (newer) takes slot 0, Midas takes slot 1.
        let initial = coordinator.reconcileFaixaSlots(
            items: [midas, vita, noise],
            placement: { placements[$0.id] ?? .goodToKnow },
            now: baseNow
        )
        #expect(initial.slots.map { $0?.itemID } == [vita.id.uuidString, midas.id.uuidString, nil])
        #expect(initial.overflowCount == 0)
        #expect(coordinator.slotIndex(for: vita.id) == 0)
        #expect(coordinator.slotIndex(for: midas.id) == 1)
        #expect(coordinator.slotIndex(for: noise.id) == nil)

        // Arrival + in-place update: Midas gets updated text & promoted to needsYou, CI arrives urgent.
        // Vita MUST remain at slot 0 and Midas MUST remain at slot 1 — ZERO horizontal jump!
        var midasUpdated = midas
        midasUpdated.text = "Aprovar ordem de R$ 12.400"
        let ciUrgent = makeItem(
            source: "CI",
            text: "Deploy v5.3 aguardando aprovação",
            actions: ["Publicar", "Esperar"],
            ageSeconds: 2
        )
        let codexUpdate = makeItem(source: "Codex", text: "Build verde em 14s", ageSeconds: 1)

        let afterArrival = coordinator.reconcileFaixaSlots(
            items: [codexUpdate, ciUrgent, midasUpdated, vita],
            placement: { item in
                if item.id == midasUpdated.id || item.id == ciUrgent.id { return .needsYou }
                return .goodToKnow
            },
            now: baseNow.addingTimeInterval(1)
        )
        #expect(afterArrival.slots.map { $0?.itemID } == [
            vita.id.uuidString,
            midasUpdated.id.uuidString,
            ciUrgent.id.uuidString
        ])
        #expect(afterArrival.slots[1]?.priority == .needsYou)
        #expect(afterArrival.overflowItemIDs == [codexUpdate.id.uuidString])
        #expect(coordinator.item(atSlot: 1)?.text == "Aprovar ordem de R$ 12.400")

        // Archive Vita (slot 0) at t=2s: slot 0 becomes a nil tombstone for 8.0s.
        // Non-urgent waiting item (codexUpdate) MUST stay in overflow and NOT jump into slot 0 yet.
        let archivedTombstone = coordinator.reconcileFaixaSlots(
            items: [codexUpdate, ciUrgent, midasUpdated],
            placement: { item in
                if item.id == midasUpdated.id || item.id == ciUrgent.id { return .needsYou }
                return .goodToKnow
            },
            now: baseNow.addingTimeInterval(2)
        )
        #expect(archivedTombstone.slots.map { $0?.itemID } == [
            nil,
            midasUpdated.id.uuidString,
            ciUrgent.id.uuidString
        ])
        #expect(archivedTombstone.overflowItemIDs == [codexUpdate.id.uuidString])

        // At t=5s (still inside 8.0s cooldown), a brand-new urgent .needsYou item CAN reclaim tombstone slot 0 immediately.
        let hubUrgent = makeItem(
            source: "Hub",
            text: "PR #412 precisa de veto",
            actions: ["Aprovar", "Bloquear"],
            ageSeconds: 0
        )
        let reclaimed = coordinator.reconcileFaixaSlots(
            items: [codexUpdate, ciUrgent, midasUpdated, hubUrgent],
            placement: { item in
                if item.id == midasUpdated.id || item.id == ciUrgent.id || item.id == hubUrgent.id {
                    return .needsYou
                }
                return .goodToKnow
            },
            now: baseNow.addingTimeInterval(5)
        )
        #expect(reclaimed.slots.map { $0?.itemID } == [
            hubUrgent.id.uuidString,
            midasUpdated.id.uuidString,
            ciUrgent.id.uuidString
        ])
        #expect(reclaimed.overflowItemIDs == [codexUpdate.id.uuidString])

        // Archive CI (slot 2) at t=6s -> tombstone until t=14s. At t=13.9s codexUpdate still waits; at t=14.0s it fills slot 2.
        let beforeExpiry = coordinator.reconcileFaixaSlots(
            items: [codexUpdate, midasUpdated, hubUrgent],
            placement: { item in
                if item.id == midasUpdated.id || item.id == hubUrgent.id { return .needsYou }
                return .goodToKnow
            },
            now: baseNow.addingTimeInterval(6)
        )
        #expect(beforeExpiry.slots.map { $0?.itemID } == [hubUrgent.id.uuidString, midasUpdated.id.uuidString, nil])

        let stillCooling = coordinator.reconcileFaixaSlots(
            items: [codexUpdate, midasUpdated, hubUrgent],
            placement: { item in
                if item.id == midasUpdated.id || item.id == hubUrgent.id { return .needsYou }
                return .goodToKnow
            },
            now: baseNow.addingTimeInterval(13.9)
        )
        #expect(stillCooling.slots[2] == nil)
        #expect(stillCooling.overflowItemIDs == [codexUpdate.id.uuidString])

        let afterCooldown = coordinator.reconcileFaixaSlots(
            items: [codexUpdate, midasUpdated, hubUrgent],
            placement: { item in
                if item.id == midasUpdated.id || item.id == hubUrgent.id { return .needsYou }
                return .goodToKnow
            },
            now: baseNow.addingTimeInterval(14.0)
        )
        #expect(afterCooldown.slots.map { $0?.itemID } == [
            hubUrgent.id.uuidString,
            midasUpdated.id.uuidString,
            codexUpdate.id.uuidString
        ])
        #expect(afterCooldown.overflowCount == 0)
    }

    // MARK: - 2. Offline AudioBrief Whisper (`⌘⇧A`) + Silent-Test Guard

    @Test func whisperToggleStartBudgetInstantCancelAndCompletion() throws {
        let mock = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: mock, language: "pt-BR")

        let item = makeItem(
            source: "Hub",
            text: "PR #412 pronto",
            metrics: [TickerMetricCard(label: "Latência", value: "184ms", delta: "-18%")],
            actions: ["Publicar", "Esperar", "Adiar"]
        )

        #expect(player.phase == .idle)
        #expect(player.isSpeaking == false)
        #expect(player.activeItemID == nil)

        // Toggle start (`⌘⇧A`): with no private AI in tests, speaks the grounded brief with the number and every choice.
        let script = try #require(player.toggleWhisper(for: item))
        #expect(player.isSpeaking == true)
        #expect(player.activeItemID == item.id)
        #expect(player.lastScript == script)
        #expect(player.phase == .speaking(itemID: item.id.uuidString, script: script))
        #expect(script.wordCount <= TickerSpokenBriefComposer.maxWords)
        #expect(script.estimatedDurationSeconds <= 40.0)
        #expect(script.text.contains("Hub"))
        #expect(script.text.contains("184ms"))
        #expect(script.text.contains("Publicar"))
        #expect(script.text.contains("Esperar"))
        #expect(script.text.contains("Adiar"))
        #expect(mock.spokenCalls.count == 1)
        #expect(mock.spokenCalls.first?.language == "pt-BR")
        #expect((player.lastStartLatencyMs ?? 999) < 120.0)

        // Second toggle press cancels immediately (< 5ms).
        let secondResult = player.toggleWhisper(for: item)
        #expect(secondResult == nil)
        #expect(player.isSpeaking == false)
        #expect(player.activeItemID == nil)
        #expect(player.phase == .cancelled(itemID: item.id.uuidString))
        #expect(mock.stopCount == 1)
        #expect((player.lastCancelLatencyMs ?? 999) < 5.0)

        // Restart and verify `cancelImmediately()` (Esc / click / window hide) + natural completion.
        let restarted = try #require(player.toggleWhisper(for: item))
        #expect(player.phase == .speaking(itemID: item.id.uuidString, script: restarted))
        player.cancelImmediately()
        #expect(player.isSpeaking == false)
        #expect(player.phase == .cancelled(itemID: item.id.uuidString))
        #expect(mock.stopCount == 2)

        // Restart and simulate natural speech finish.
        _ = try #require(player.toggleWhisper(for: item))
        mock.simulateFinish(itemID: item.id)
        #expect(player.isSpeaking == false)
        #expect(player.activeItemID == nil)
        #expect(player.phase == .completed(itemID: item.id.uuidString))
    }

    @Test func silentTestGuardKeepsTheSharedVoiceQuietInTests() throws {
        #expect(TickerAudioBriefWhisperPlayer.shouldSuppressRealAudio == true)

        let voice = MiniBoxVoice()
        let engine = SharedVoiceWhisperSpeechEngine(voice: voice)
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        let item = makeItem(source: "CI", text: "Suite verde: 42 testes passaram em 3,2s")

        let script = try #require(player.toggleWhisper(for: item))
        #expect(script.wordCount <= TickerSpokenBriefComposer.maxWords)
        #expect(script.estimatedDurationSeconds <= 40.0)
        #expect(engine.didReachSharedVoice == false)
        #expect(engine.suppressedSpeakCount == 1)
        #expect(engine.lastSuppressedText == script.text)

        player.cancelImmediately()
        #expect(engine.didReachSharedVoice == false)
        #expect(player.isSpeaking == false)
    }

    // MARK: - 3. Voice-to-Lens Commands & UserDefaults Preferred Perspective Persistence

    @Test func voiceToLensCommandsAndUserDefaultsPerspectivePersistence() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let coordinator = TickerHandsFreeCoordinator(
            defaults: defaults,
            whisperPlayer: TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine())
        )

        let midasItem = makeItem(
            source: "Midas",
            text: "Relatório diário de carteira",
            messageType: "daily-report"
        )
        let deployItem = makeItem(
            source: "Codex",
            text: "Diff do PR #412 pronto",
            messageType: "pull-request"
        )

        // PT-BR command with memory: "mostra como tabela sempre assim"
        let tableRes = try #require(coordinator.handleVoiceCommand("mostra como tabela sempre assim", for: midasItem))
        #expect(tableRes.perspective == .table)
        #expect(tableRes.target == .table)
        #expect(tableRes.vetoKind == .compare)
        #expect(tableRes.didRemember == true)
        #expect(coordinator.preferredPerspective(for: midasItem) == .table)

        // PT-BR one-shot diff command: "só o que mudou"
        let diffRes = try #require(coordinator.handleVoiceCommand("só o que mudou", for: deployItem))
        #expect(diffRes.perspective == .diff)
        #expect(diffRes.target == .diff)
        #expect(diffRes.didRemember == false)
        #expect(coordinator.preferredPerspective(for: deployItem) == nil)

        // PT-BR theater command: "abre no teatro"
        let theaterRes = try #require(coordinator.handleVoiceCommand("abre no teatro", for: deployItem))
        #expect(theaterRes.perspective == .theater)
        #expect(theaterRes.target == .theater)
        #expect(theaterRes.vetoKind == nil)
        #expect(theaterRes.didRemember == false)

        // Standalone memory command remembers the active perspective (.theater) for deployItem
        let rememberRes = try #require(coordinator.handleVoiceCommand("lembra disso", for: deployItem))
        #expect(rememberRes.perspective == .theater)
        #expect(rememberRes.didRemember == true)

        // EN commands
        let enTable = try #require(coordinator.handleVoiceCommand("show me a table", for: deployItem))
        #expect(enTable.perspective == .table)
        #expect(enTable.didRemember == false)

        let enBars = try #require(coordinator.handleVoiceCommand("always use bars", for: midasItem, reportKind: "*"))
        #expect(enBars.perspective == .bars)
        #expect(enBars.vetoKind == .metric)
        #expect(enBars.didRemember == true)

        // Regular conversational replies MUST return nil (never hijack a reply!)
        #expect(coordinator.handleVoiceCommand("concordo com o deploy", for: deployItem) == nil)
        #expect(coordinator.handleVoiceCommand("pode aprovar a tabela e subir", for: midasItem) == nil)
        #expect(coordinator.handleVoiceCommand("abre no teatro e depois publica", for: deployItem) == nil)

        // Verify persisted data exists under scoped key `minibox.ticker.preferredPerspectives`
        #expect(defaults.data(forKey: TickerHandsFreeCoordinator.preferredPerspectivesDefaultsKey) != nil)

        // Reload a brand-new coordinator backed by the same UserDefaults and confirm persistence per (source, reportKind)
        let reloaded = TickerHandsFreeCoordinator(
            defaults: defaults,
            whisperPlayer: TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine())
        )
        let futureMidasDaily = makeItem(source: "Midas", text: "Novo fechamento", messageType: "daily-report")
        let futureMidasOther = makeItem(source: "Midas", text: "Alerta genérico", messageType: "alert")
        let futureCodexPR = makeItem(source: "Codex", text: "PR #413 pronto", messageType: "pull-request")
        let futureUnknown = makeItem(source: "Vita", text: "Sono 8h10", messageType: "sleep")

        #expect(reloaded.preferredPerspective(for: futureMidasDaily) == .table)
        #expect(reloaded.preferredPerspective(for: futureMidasOther) == .bars) // wildcard "*" fallback
        #expect(reloaded.preferredPerspective(for: futureCodexPR) == .theater)
        #expect(reloaded.preferredPerspective(for: futureUnknown) == nil)
    }

    // MARK: - 4. Obsidian Z0 Spatial Slots View Layout & Preview PNG

    @Test func spatialSlotsViewMeasuresCleanlyAtStandardAndXLScale() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let mock = SilentWhisperSpeechEngine()
        let coordinator = TickerHandsFreeCoordinator(
            defaults: defaults,
            whisperPlayer: TickerAudioBriefWhisperPlayer(engine: mock),
            maxSlots: 5
        )
        let items = sampleStripItems()
        coordinator.reconcileFaixaSlots(
            items: items,
            placement: { $0.hasPendingInteraction ? .needsYou : .goodToKnow },
            now: baseNow
        )
        // Archive slot 1 so we exercise a live tombstone gap alongside active slots + overflow + whisper.
        let withTombstone = items.filter { $0.id != items[1].id }
        coordinator.reconcileFaixaSlots(
            items: withTombstone,
            placement: { $0.hasPendingInteraction ? .needsYou : .goodToKnow },
            now: baseNow.addingTimeInterval(1)
        )
        _ = coordinator.triggerWhisper(for: items[0])

        _ = NSApplication.shared
        for metrics in [MiniBoxScaleMetrics(text: 1.0), MiniBoxScaleMetrics(text: 1.44, density: .xl)] {
            let view = TickerFaixaSpatialSlotsView(
                coordinator: coordinator,
                selectedItemID: items[0].id
            )
            .environment(\.miniboxScale, metrics)
            .environment(\.colorScheme, .dark)

            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            #expect(size.width > 300)
            #expect(size.height >= 38)
            #expect(size.height <= 64)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func renderSpatialSlotsPreviewPNGs() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let coordinator = TickerHandsFreeCoordinator(
            defaults: defaults,
            whisperPlayer: TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine()),
            maxSlots: 5
        )
        let items = sampleStripItems()
        coordinator.reconcileFaixaSlots(
            items: items,
            placement: { $0.hasPendingInteraction ? .needsYou : .goodToKnow },
            now: baseNow
        )
        // Leave slot 2 as a tombstone gap + 2 items in overflow + Whisper active on slot 0.
        let extraA = makeItem(source: "Atlas", text: "Backup concluído", ageSeconds: 0.5)
        let extraB = makeItem(source: "Prism", text: "Resumo pronto", ageSeconds: 0.2)
        let active = [items[0], items[1], items[3], items[4], extraA, extraB]
        coordinator.reconcileFaixaSlots(
            items: active,
            placement: { $0.hasPendingInteraction ? .needsYou : .goodToKnow },
            now: baseNow.addingTimeInterval(1)
        )
        _ = coordinator.triggerWhisper(for: items[0])

        let configs: [(String, MiniBoxScaleMetrics)] = [
            ("faixa-spatial-slots-100", .init(text: 1.0)),
            ("faixa-spatial-slots-125", .init(text: 1.25)),
            ("faixa-spatial-slots-144xl", .init(text: 1.44, density: .xl))
        ]

        _ = NSApplication.shared
        for (name, scale) in configs {
            let root = TickerFaixaSpatialSlotsView(
                coordinator: coordinator,
                selectedItemID: items[0].id
            )
            .padding(16)
            .background(MiniBoxTheme.Obsidian.canvas)
            .environment(\.miniboxScale, scale)
            .environment(\.colorScheme, .dark)

            let probe = NSHostingView(rootView: root)
            probe.layoutSubtreeIfNeeded()
            let size = NSSize(width: ceil(probe.fittingSize.width), height: ceil(probe.fittingSize.height))
            let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
            }
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: folder.appendingPathComponent("\(name).png"))
            window.contentView = nil
            window.close()
        }
    }

    // MARK: - 5. Live Wiring: explicit Voice-to-Lens, whisper cancel, slot sizing, remembered lens on open

    private func makeLiveController() throws -> (TickerHUDController, TickerStore, cleanup: () -> Void) {
        let (defaults, suite) = try makeIsolatedDefaults()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = TickerStore(storageURL: url)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults), urgency: .init(defaults: defaults), defaults: defaults)
        return (hud, store, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    @Test func explicitIntentKeepsBareWordsAsReplies() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = TickerHandsFreeCoordinator(
            defaults: defaults,
            whisperPlayer: TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine())
        )
        let item = makeItem(source: "Codex", text: "Relatório de build")
        for reply in ["original", "completo", "a e b", "riscos", "o que mudou?"] {
            #expect(coordinator.handleVoiceCommand(reply, for: item, requireExplicitIntent: true) == nil)
        }
        #expect(coordinator.activePerspectives[item.id] == nil)
        // The lenient default keeps its contract for direct voice commands.
        #expect(coordinator.handleVoiceCommand("original", for: item)?.perspective == .original)
        coordinator.clearActivePerspective(for: item.id)

        let table = try #require(coordinator.handleVoiceCommand("mostra como tabela", for: item, requireExplicitIntent: true))
        #expect(table.target == .table)
        #expect(table.didRemember == false)
        let theater = try #require(coordinator.handleVoiceCommand("abre no teatro", for: item, requireExplicitIntent: true))
        #expect(theater.target == .theater)
        let remembered = try #require(coordinator.handleVoiceCommand("ver o original, sempre assim", for: item, requireExplicitIntent: true))
        #expect(remembered.perspective == .original)
        #expect(remembered.didRemember)
        #expect(TickerHUDController.voiceLensToastTitle(remembered) == "Lente: Original · lembrada")
        #expect(TickerHUDController.voiceLensToastTitle(table) == "Lente: Tabela")

        // A new card from the same sender opens with the remembered lens.
        let next = makeItem(source: "Codex", text: "Novo relatório", details: "Linha 1 do corpo.\nLinha 2 do corpo.")
        #expect(coordinator.effectivePerspective(for: next) == .original)
        #expect(TickerFluidCoordinator.opensOriginalExpanded(.original, item: next))
        #expect(!TickerFluidCoordinator.opensOriginalExpanded(.original, item: makeItem(source: "Codex", text: "Sem corpo")))
        #expect(!TickerFluidCoordinator.opensOriginalExpanded(.table, item: next))
        #expect(!TickerFluidCoordinator.allowsDetachedLens(.original))
        #expect(!TickerFluidCoordinator.allowsDetachedLens(.sentences))
        #expect(TickerFluidCoordinator.allowsDetachedLens(.diagram))
        #expect(TickerFluidCoordinator.allowsDetachedLens(nil))
    }

    @Test func controllerAppliesLensWithoutSendingAndLeavesRepliesAlone() throws {
        let (hud, store, cleanup) = try makeLiveController()
        defer { cleanup() }
        let item = try #require(store.post(text: "Deploy da 5.3 pronto", details: "Canário estável.", source: "Claude Code"))
        let draft = store.decisions.draft(for: item)

        draft.inputText = "Concordo com o deploy"
        #expect(hud.applyVoiceLens(draft.inputText, to: item) == false)
        #expect(draft.inputText == "Concordo com o deploy")
        #expect(hud.handsFree.activePerspectives[item.id] == nil)

        draft.inputText = "original"
        #expect(hud.applyVoiceLens(draft.inputText, to: item) == false)
        #expect(draft.inputText == "original")

        draft.inputText = "Mostra como tabela"
        #expect(hud.applyVoiceLens(draft.inputText, to: item))
        #expect(draft.inputText.isEmpty)
        #expect(hud.handsFree.activePerspectives[item.id] == .table)
        #expect(hud.engine.thinking.contains(item.id) == false)
        #expect(hud.handsFree.lastVoiceResolution?.displayLabel == "Tabela")
    }

    @Test func whisperStopsOnCardSwitchAndDetailClose() throws {
        let (hud, store, cleanup) = try makeLiveController()
        defer { cleanup() }
        let first = try #require(store.post(text: "Primeiro aviso com contexto suficiente", source: "Midas"))
        let second = try #require(store.post(text: "Segundo aviso com contexto suficiente", source: "Vita"))
        let player = hud.handsFree.whisperPlayer

        hud.open(first)
        hud.toggleAudioWhisper(for: first)
        #expect(player.isActive)
        hud.open(first)
        #expect(player.isActive, "Reopening the same card keeps the whisper")
        hud.open(second)
        #expect(!player.isActive, "Switching cards stops the whisper")

        hud.toggleAudioWhisper(for: second)
        #expect(player.isActive)
        hud.closeDetail()
        #expect(!player.isActive, "Closing the card stops the whisper")
    }

    @Test func faixaSlotSizingCapsWidthAndTrimsTrailingAddresses() {
        // 88 pt at 1.0×, scaled at 1.44×, never wider than the strip allows.
        #expect(TickerFaixaSpatialSlotsView.resolvedSlotWidth(base: 88, textScale: 1.0, slotCount: 3, maxWidth: nil,
                                                              reservedWidth: 0, spacing: 5) == 88)
        #expect(TickerFaixaSpatialSlotsView.resolvedSlotWidth(base: 88, textScale: 1.44, slotCount: 3, maxWidth: nil,
                                                              reservedWidth: 0, spacing: 5) == 127)
        let capped = TickerFaixaSpatialSlotsView.resolvedSlotWidth(base: 88, textScale: 1.44, slotCount: 5, maxWidth: 460,
                                                                   reservedWidth: 80, spacing: 6)
        #expect(capped * 5 + 6 * 4 + 80 <= 460)
        #expect(TickerFaixaSpatialSlotsView.resolvedSlotWidth(base: 88, textScale: 1.0, slotCount: 5, maxWidth: 100,
                                                              reservedWidth: 80, spacing: 6) == 44)

        var ledger = FaixaSlotLedger(maxSlots: 5, cooldownSeconds: 8)
        let entries = ["a", "b", "c"].enumerated().map { FaixaSlotEntry(itemID: $1, createdAt: baseNow.addingTimeInterval(Double($0))) }
        _ = ledger.update(entries, now: baseNow)
        // "b" leaves: its address stays as a tombstone between the two live slots.
        let snapshot = ledger.update([entries[0], entries[2]], now: baseNow.addingTimeInterval(1))
        #expect(snapshot.slots.map { $0?.itemID } == ["c", nil, "a", nil, nil])
        #expect(TickerFaixaSpatialSlotsView.visibleSlots(snapshot, trimTrailingEmpty: true).count == 3)
        #expect(TickerFaixaSpatialSlotsView.visibleSlots(snapshot, trimTrailingEmpty: false).count == 5)
        var emptyLedger = FaixaSlotLedger(maxSlots: 2)
        let empty = emptyLedger.update([], now: baseNow)
        #expect(TickerFaixaSpatialSlotsView.visibleSlots(empty, trimTrailingEmpty: true).isEmpty)

        #expect(!TickerFluidStripView.showsSpatialSlots(liveCount: 1, resolvedSlotWidth: 88))
        #expect(TickerFluidStripView.showsSpatialSlots(liveCount: 2, resolvedSlotWidth: 88))
        #expect(!TickerFluidStripView.showsSpatialSlots(liveCount: 4, resolvedSlotWidth: 44))
    }

    @Test func readingPlayheadAndLensRules() {
        #expect(TickerReadingView.showsSentencePlayhead(segmentCount: 4, perspective: nil, showFullReport: true, isHeightConstrained: false))
        #expect(!TickerReadingView.showsSentencePlayhead(segmentCount: 3, perspective: nil, showFullReport: true, isHeightConstrained: false))
        #expect(!TickerReadingView.showsSentencePlayhead(segmentCount: 6, perspective: .sentences, showFullReport: true, isHeightConstrained: false))
        #expect(!TickerReadingView.showsSentencePlayhead(segmentCount: 6, perspective: nil, showFullReport: true, isHeightConstrained: true))
        #expect(!TickerReadingView.showsSentencePlayhead(segmentCount: 6, perspective: nil, showFullReport: false, isHeightConstrained: false))
        #expect(TickerReadingView.canvasLens(for: .table) == .compare)
        #expect(TickerReadingView.canvasLens(for: .bars) == .bars)
        #expect(TickerReadingView.canvasLens(for: .risks) == .matrix)
        #expect(TickerReadingView.canvasLens(for: .original) == nil)
        #expect(TickerFluidReadingView.isHeightConstrained(cardHeight: 320, textScale: 1.0))
        #expect(!TickerFluidReadingView.isHeightConstrained(cardHeight: 560, textScale: 1.25))
        #expect(!TickerFluidReadingView.isHeightConstrained(cardHeight: 0, textScale: 1.0))
    }

    private func sampleStripItems() -> [TickerItem] {
        [
            makeItem(
                source: "Hub",
                text: "PR #412 pronto para deploy",
                metrics: [TickerMetricCard(label: "Latência", value: "184ms", delta: "-18%")],
                actions: ["Publicar", "Esperar"],
                ageSeconds: 50
            ),
            makeItem(source: "Midas", text: "Carteira +1,8% no fechamento", ageSeconds: 40),
            makeItem(source: "Codex", text: "Testes unitários verdes", ageSeconds: 30),
            makeItem(
                source: "CI",
                text: "Release v5.3 aguardando assinatura",
                actions: ["Assinar", "Cancelar"],
                ageSeconds: 20
            ),
            makeItem(source: "Vita", text: "Recuperação 88% hoje", ageSeconds: 10)
        ]
    }
}
