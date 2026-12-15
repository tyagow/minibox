import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// "Arquivar tudo que não espera resposta" once swept a pinned, unread report off the board while the
/// agent that posted it saw an empty board. A pin now survives every batch archive, and every removal
/// leaves a row in the card's history saying who removed it and how.
@MainActor
@Suite("Radar: batch archive keeps pins and every removal is recorded")
struct TickerArchiveKeepsPinsTests {
    private func store() -> (TickerStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.archive.\(UUID()).json")
        return (TickerStore(storageURL: url), url)
    }

    private func cleanup(_ url: URL) {
        let fm = FileManager.default
        for suffix in ["", ".history.sqlite", ".history.sqlite-wal", ".history.sqlite-shm"] {
            try? fm.removeItem(atPath: url.path + suffix)
        }
    }

    @Test("A pinned card, read or unread, survives the batch archive and the group archive")
    func batchArchiveSkipsPins() throws {
        let (store, url) = store()
        defer { cleanup(url) }
        let pinned = try #require(store.post(text: "Relatório fixado de exemplo", fullContent: "Texto inventado", pinned: true))
        let pinnedRead = try #require(store.post(text: "Outro relatório fixado", pinned: true))
        store.markRead(id: pinnedRead.id)
        let plain = try #require(store.post(text: "Aviso comum"))

        let batch = store.archiveCompletedAndRead()
        #expect(batch.map(\.id) == [plain.id])
        #expect(Set(store.activeItems.map(\.id)) == [pinned.id, pinnedRead.id])
        #expect(store.archiveGroup([pinned.id, pinnedRead.id]).isEmpty)
        #expect(store.activeItems.count == 2)
        #expect(!TickerStore.isBatchArchivable(pinned) && TickerStore.isBatchArchivable(plain))

        // Its own Arquivar still works.
        #expect(store.archive(id: pinned.id)?.id == pinned.id)
        #expect(store.activeItems.map(\.id) == [pinnedRead.id])
    }

    @Test("Every removal path writes who removed the card into its history, and it survives a reload")
    func removalsAreRecorded() throws {
        let (store, url) = store()
        defer { cleanup(url) }
        let bulk = try #require(store.post(text: "Aviso para arquivar em lote", source: "agente-demo"))
        let single = try #require(store.post(text: "Aviso fixado de exemplo", source: "agente-demo", pinned: true))
        let dismissed = try #require(store.post(text: "Aviso que a IA retira", source: "agente-demo"))

        #expect(store.dismiss(id: dismissed.id, principal: "local:agente-demo"))
        _ = store.archiveCompletedAndRead()
        _ = store.archive(id: single.id)

        let reloaded = TickerStore(storageURL: url)
        func removal(_ item: TickerItem) -> TickerConversationEvent? {
            reloaded.history.timeline(item.id.uuidString).last { $0.kind == .removed }
        }
        let bulkRow = try #require(removal(bulk))
        #expect(bulkRow.text.contains("Arquivar tudo que não espera resposta"))
        #expect(bulkRow.choice == "archive_all · human")
        #expect(try #require(removal(single)).text == "Arquivado por você")
        let dismissRow = try #require(removal(dismissed))
        #expect(dismissRow.text == "Removido por local:agente-demo")
        #expect(dismissRow.kind.isReceipt)
    }

    @Test("The removal words name the path in plain Portuguese")
    func removalWords() {
        #expect(TickerConversationStore.removalText(reason: "capacity_archive", principal: "system")
            == "Arquivado pelo Veto: o quadro passou de \(TickerStore.maxStoredItems) cards")
        #expect(TickerConversationStore.removalText(reason: "expired", principal: "system") == "Removido pelo Veto: o prazo do card acabou")
        #expect(TickerConversationStore.removalText(reason: "clear_all", principal: "local:x") == "Removido por local:x (clear_all)")
    }
}
