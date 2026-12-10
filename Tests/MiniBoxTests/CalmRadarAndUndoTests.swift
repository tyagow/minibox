import DigestTool
import Foundation
import MiniBoxCore
import PrismTool
import SwiftUI
import Testing
import TickerTool

@Suite("Calm Radar & Undo Restore Tests")
struct CalmRadarAndUndoTests {
    @MainActor
    @Test("MiniBoxCalmRadar orders signals by urgency, filters allowed apps, and increments revision")
    func calmRadarOrderingAndFiltering() {
        let radar = MiniBoxCalmRadar.shared
        let idA = "test.radar.urgent.\(UUID().uuidString)"
        let idB = "test.radar.calm.\(UUID().uuidString)"
        defer {
            radar.unregisterProvider(id: idA)
            radar.unregisterProvider(id: idB)
        }

        let beforeRev = radar.revision
        radar.registerProvider(id: idB) {
            [
                MiniBoxRadarSignal(
                    id: "sig-calm",
                    appID: "prism",
                    label: "Último Prism · 2m",
                    symbolName: "diamond.fill",
                    accent: .blue,
                    urgency: .calm
                ) {}
            ]
        }
        radar.registerProvider(id: idA) {
            [
                MiniBoxRadarSignal(
                    id: "sig-urgent",
                    appID: "digest",
                    label: "2 Act Today · Digest",
                    symbolName: "flame.fill",
                    accent: .orange,
                    urgency: .urgent
                ) {}
            ]
        }
        #expect(radar.revision > beforeRev)

        let filtered = radar.collectSignals(allowedAppIDs: ["digest", "prism"])
            .filter { $0.id == "sig-urgent" || $0.id == "sig-calm" }
        #expect(filtered.map(\.id) == ["sig-urgent", "sig-calm"])

        let prismOnly = radar.collectSignals(allowedAppIDs: ["prism"])
            .filter { $0.id == "sig-urgent" || $0.id == "sig-calm" }
        #expect(prismOnly.map(\.id) == ["sig-calm"])
    }

    @MainActor
    @Test("DigestStore.restoreItem and TickerStore.restoreItems cleanly undo deletions and clears")
    func digestAndTickerUndoRestore() throws {
        // Digest restore round-trip
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-undo-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let digestFile = tmpDir.appendingPathComponent("digest.json")
        let digestStore = DigestStore(storageURL: digestFile)
        let enqueued = digestStore.enqueue(rawText: "Approve Q3 rollout plan by 5pm", sourceName: "Slack")
        #expect(digestStore.items.count == 1)

        digestStore.delete(id: enqueued.id)
        #expect(digestStore.items.isEmpty)

        digestStore.restoreItem(enqueued)
        #expect(digestStore.items.count == 1)
        #expect(digestStore.items.first?.id == enqueued.id)

        // Ticker restoreItems round-trip
        let tickerFile = tmpDir.appendingPathComponent("ticker.json")
        let tickerStore = TickerStore(storageURL: tickerFile)
        let a = try #require(tickerStore.post(text: "Deploy v2.3.0 green", source: "CI", channel: "deploys", priority: .urgent))
        let b = try #require(tickerStore.post(text: "PR #1 merged", source: "GitHub", channel: "deploys", priority: .normal))
        let snapshot = [a, b]
        tickerStore.clear(keepPinned: false)
        #expect(tickerStore.items.isEmpty)

        tickerStore.restoreItems(snapshot)
        #expect(tickerStore.items.count == 2)
        #expect(Set(tickerStore.items.map(\.id)) == Set([a.id, b.id]))
    }

    @MainActor
    @Test("PrismSessionStore.restoreSession restores deleted session record and PNG payload cleanly")
    func prismSessionUndoRestore() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-prism-undo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let store = PrismSessionStore(rootDirectory: tmpRoot)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let record = PrismSessionRecord(
            title: "Architecture Spec",
            sourceAppName: "Arc",
            captureMethod: "Accessibility",
            sourceText: "Key architecture decisions for MiniBox v2.3.0",
            imagePixelWidth: 100,
            imagePixelHeight: 80
        )
        store.saveSession(record, imagePNGData: png)
        #expect(store.index.contains(where: { $0.id == record.id }))

        store.deleteSession(id: record.id)
        #expect(!store.index.contains(where: { $0.id == record.id }))

        store.restoreSession(record, imagePNGData: png)
        #expect(store.index.contains(where: { $0.id == record.id }))
        let reloaded = try #require(store.loadSession(id: record.id))
        #expect(reloaded.record.title == "Architecture Spec")
        #expect(reloaded.imagePNGData == png)
    }
}
