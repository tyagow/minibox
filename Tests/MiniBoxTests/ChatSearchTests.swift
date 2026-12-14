import Foundation
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// "Buscar nas conversas": ranking, grouping, the marked words, the keys, and the search off the main actor.
@MainActor @Suite("Chat search across every conversation")
struct ChatSearchTests {
    private static func document(_ title: String, _ turns: [(String, String)], days: Double = 0, pinned: Bool = false) -> ChatSearchDocument {
        ChatSearchDocument(id: UUID(), title: title, updatedAt: Date(timeIntervalSince1970: 1_800_000_000 - days * 86400), isPinned: pinned,
                           turns: turns.map { (UUID(), $0.0, $0.1) })
    }

    /// A folder of invented conversations written the way the store writes them.
    private static func folder(_ records: [PrismSessionRecord]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.chat-search.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        for record in records {
            try encoder.encode(record).write(to: url.appendingPathComponent("\(record.id.uuidString).json"))
        }
        return url
    }

    private static func record(_ title: String, question: String, answer: String, days: Double = 0) -> PrismSessionRecord {
        let date = Date(timeIntervalSince1970: 1_800_000_000 - days * 86400)
        let turn = PrismConversationTurn(prompt: question, markdown: answer, isRunning: false, tier: .quickSummary).toStoredTurn()
        return PrismSessionRecord(title: title, sourceAppName: "Quick Chat", captureMethod: "Quick Chat", sourceText: "", turns: [turn],
                                  createdAt: date, updatedAt: date)
    }

    private static func summaries(_ records: [PrismSessionRecord]) -> [PrismSessionSummary] { records.map { $0.makeSummary() } }

    // MARK: Engine

    @Test("Words are folded: case and accents do not matter, repeats count once")
    func terms() {
        #expect(ChatSearchEngine.terms("  Orçamento   ORCAMENTO cozinha ") == ["orcamento", "cozinha"])
        #expect(ChatSearchEngine.terms("   ").isEmpty)
    }

    @Test("Every word must be in the conversation, and a title match ranks first")
    func ranking() {
        let body = Self.document("Reforma", [("Quanto custa?", "O orçamento da cozinha fica em R$ 9.400.")], days: 0)
        let titled = Self.document("Orçamento da cozinha", [("Bancada", "Granito.")], days: 30)
        let partial = Self.document("Cozinha nova", [("Piso", "Vinílico.")], days: 0)
        let found = ChatSearchEngine.search("orcamento cozinha", in: [body, partial, titled]).groups
        #expect(found.map(\.id) == [titled.id, body.id])
        #expect(ChatSearchEngine.search("cozinha", in: [body, partial, titled]).total == 3)
    }

    @Test("Equal scores fall back to the newest conversation")
    func recencyBreaksTies() {
        let old = Self.document("Viagem", [("a", "b")], days: 9)
        let new = Self.document("Viagem", [("a", "b")], days: 1)
        #expect(ChatSearchEngine.search("viagem", in: [old, new]).groups.map(\.id) == [new.id, old.id])
    }

    @Test("Results are grouped by conversation: at most three lines, in reading order, each with its turn")
    func grouping() throws {
        let first = UUID(), second = UUID()
        let document = ChatSearchDocument(id: UUID(), title: "Roteiro", updatedAt: .now, isPinned: false, turns: [
            (first, "Onde ir na viagem?", "Na viagem vá a Alfama.\nDepois Belém.\nA viagem termina em Sintra."),
            (second, "E a volta da viagem?", "Volte de trem.")
        ])
        let group = try #require(ChatSearchEngine.search("viagem", in: [document]).groups.first)
        #expect(group.hitCount == 4)
        #expect(group.hits.count == ChatSearchEngine.hitsPerConversation)
        #expect(group.hits.map(\.order) == group.hits.map(\.order).sorted())
        #expect(group.hits.first?.turn == first && group.hits.first?.part == .question)
        #expect(group.hits.allSatisfy { $0.conversation == document.id })
    }

    @Test("Lines that hold more of the words come before lines that hold one")
    func bestLinesFirst() throws {
        let document = Self.document("Notas", [("piso", "Só o piso.\nO piso da cozinha é vinílico.\nA cozinha é clara.\nDe novo o piso.")])
        let group = try #require(ChatSearchEngine.search("piso cozinha", in: [document]).groups.first)
        #expect(group.hits.contains { $0.excerpt == "O piso da cozinha é vinílico." })
    }

    @Test("The marks point at the found words in the original text, accents included")
    func marks() {
        let text = "Orçamento total: o ORÇAMENTO fecha."
        let marks = ChatSearchEngine.marks(in: text, terms: ["orcamento"])
        let words = marks.map { range in String(Array(text)[range]) }
        #expect(words == ["Orçamento", "ORÇAMENTO"])
    }

    @Test("A long line is cut around its first match and the marks move with the cut")
    func excerpt() throws {
        let line = String(repeating: "palavra ", count: 30) + "achado no meio " + String(repeating: "fim ", count: 40)
        let cut = ChatSearchEngine.excerpt(line, terms: ["achado"])
        #expect(cut.text.hasPrefix("…") && cut.text.hasSuffix("…"))
        #expect(cut.text.count <= ChatSearchEngine.excerptLength + 2)
        let mark = try #require(cut.marks.first)
        #expect(String(Array(cut.text)[mark]) == "achado")
    }

    @Test("Markdown marks never show in a result line")
    func plainLines() {
        #expect(ChatSearchEngine.plain("## **Passo 1**: abra") == "Passo 1: abra")
        #expect(ChatSearchEngine.plain("- `git` pronto") == "git pronto")
        #expect(ChatSearchEngine.plain("| --- | --- |") == "")
        #expect(ChatSearchEngine.plain("```swift") == "")
        #expect(ChatSearchEngine.plain("| Preço | R$ 0 |") == "Preço · R$ 0")
    }

    // MARK: Library

    @Test("The library reads the files off the main thread and reads each one once until it changes")
    func libraryCachesOffMain() async throws {
        var records = [Self.record("Viagem a Lisboa", question: "Roteiro?", answer: "Alfama a pé."),
                       Self.record("Receita", question: "Pão?", answer: "Sem sova.")]
        let url = try Self.folder(records)
        defer { try? FileManager.default.removeItem(at: url) }
        let library = ChatSearchLibrary(folder: url)
        let entries = { (records: [PrismSessionRecord]) in
            records.map { ChatSearchLibrary.Entry(id: $0.id, title: $0.title, updatedAt: $0.updatedAt, isPinned: $0.isPinned) }
        }
        #expect(await library.runsOnMainThread() == false)
        #expect(await library.search("alfama", entries: entries(records)).groups.map(\.id) == [records[0].id])
        #expect(await library.readCount() == 2)
        _ = await library.search("sova", entries: entries(records))
        #expect(await library.readCount() == 2)

        records[1].updatedAt = records[1].updatedAt.addingTimeInterval(60)
        records[1].turns = [PrismConversationTurn(prompt: "Pão?", markdown: "Com fermento natural.", isRunning: false, tier: .quickSummary).toStoredTurn()]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records[1]).write(to: url.appendingPathComponent("\(records[1].id.uuidString).json"))
        #expect(await library.search("fermento", entries: entries(records)).groups.map(\.id) == [records[1].id])
        #expect(await library.readCount() == 3)
    }

    @Test("A missing file still finds the conversation by its title")
    func missingFile() async {
        let library = ChatSearchLibrary(folder: FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.none.\(UUID())"))
        let id = UUID()
        let found = await library.search("jardim", entries: [.init(id: id, title: "Ideias para o jardim", updatedAt: .now, isPinned: false)])
        #expect(found.groups.map(\.id) == [id])
    }

    @Test("Five hundred conversations: the first search reads each file once, the next reads none, all off the main thread")
    func fiveHundred() async throws {
        let records = (0..<500).map { index in
            Self.record("Conversa \(index)", question: "Pergunta sobre o tema \(index % 25)",
                        answer: String(repeating: "Uma linha de resposta comum. ", count: 12) + "\nO orçamento é R$ \(index).", days: Double(index))
        }
        let url = try Self.folder(records)
        defer { try? FileManager.default.removeItem(at: url) }
        let library = ChatSearchLibrary(folder: url)
        let entries = records.map { ChatSearchLibrary.Entry(id: $0.id, title: $0.title, updatedAt: $0.updatedAt, isPinned: false) }
        let first = await library.search("orcamento", entries: entries)
        #expect(first.total == 500 && first.groups.count == 80)
        #expect(await library.readCount() == 500)
        let second = await library.search("tema 7", entries: entries)
        #expect(second.total > 0 && second.groups.allSatisfy { $0.hits.count <= ChatSearchEngine.hitsPerConversation })
        #expect(await library.readCount() == 500)
        #expect(await library.runsOnMainThread() == false)
    }

    // MARK: Model

    @Test("Typing fast searches once, for the last words, after a short pause")
    func debounce() async throws {
        let records = [Self.record("Viagem a Lisboa", question: "Roteiro?", answer: "Alfama."),
                       Self.record("Treino", question: "Corrida?", answer: "Três por semana.")]
        let url = try Self.folder(records)
        defer { try? FileManager.default.removeItem(at: url) }
        let library = ChatSearchLibrary(folder: url)
        let model = ChatSearchModel(library: library, entries: { Self.summaries(records) })
        model.query = "v"
        model.query = "vi"
        model.query = "corrida"
        #expect(model.isSearching)
        #expect(model.summary == "Buscando…")
        await model.settle()
        #expect(model.answered == "corrida")
        #expect(model.groups.map(\.id) == [records[1].id])
        #expect(await library.readCount() == 2)
        #expect(model.summary == "1 conversa · 1 trecho")
    }

    @Test("The arrows walk from a conversation to its lines and stop at the ends; Return opens the chosen turn")
    func keyboard() async throws {
        let records = [Self.record("Viagem a Lisboa", question: "Roteiro da viagem?", answer: "A viagem tem quatro dias."),
                       Self.record("Lista da viagem", question: "O que levar?", answer: "Casaco.")]
        let url = try Self.folder(records)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ChatSearchModel(library: ChatSearchLibrary(folder: url), entries: { Self.summaries(records) })
        model.query = "viagem"
        await model.settle()
        let targets = model.targets
        #expect(targets.count == 4)
        // The first line that matches is chosen, so Return lands where the words are.
        #expect(model.selected?.turn == records[0].turns[0].id)
        model.move(-1)
        #expect(model.selected?.id == targets[0].id && model.selected?.turn == nil)
        model.move(-1)
        #expect(model.selected?.id == targets[0].id)
        for _ in 0..<10 { model.move(1) }
        #expect(model.selected?.id == targets.last?.id)
    }

    @Test("Before any word the panel lists the newest conversations; a kind filter narrows them")
    func emptyAndFilter() async throws {
        let records = (0..<10).map { Self.record("Conversa \($0)", question: "q", answer: "a", days: Double($0)) }
        let url = try Self.folder(records)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ChatSearchModel(library: ChatSearchLibrary(folder: url), entries: { Self.summaries(records) })
        model.reset()
        #expect(model.recent.count == 8)
        #expect(model.recent.first?.id == records[0].id)
        #expect(model.summary == "Recentes")
        #expect(model.selected?.conversation == records[0].id)
        model.filter = .youtube
        #expect(model.recent.isEmpty)
        #expect(model.summary == "Nenhuma conversa ainda")
    }

    @Test("Nothing found says so in words")
    func noResults() async throws {
        let records = [Self.record("Viagem", question: "q", answer: "a")]
        let url = try Self.folder(records)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ChatSearchModel(library: ChatSearchLibrary(folder: url), entries: { Self.summaries(records) })
        model.query = "xyzw"
        await model.settle()
        #expect(model.groups.isEmpty && model.summary == "Nada encontrado")
        #expect(model.selected == nil)
    }

    // MARK: Placement

    @Test("A floating panel hangs from its control and never takes the whole window")
    func panelLayout() {
        typealias Layout = MiniBoxFloatingPanelLayout
        let window = CGSize(width: 1070, height: 860)
        let field = CGRect(x: 18, y: 96, width: 250, height: 32)
        let over = Layout.frame(anchor: field, in: window, preferredWidth: 610)
        #expect(over.origin == CGPoint(x: 18, y: 96))
        #expect(over.width == 610)
        #expect(over.height <= window.height * Layout.maxHeightFraction)

        let narrow = CGSize(width: 760, height: 640)
        let capped = Layout.frame(anchor: field, in: narrow, preferredWidth: 610)
        #expect(capped.width <= narrow.width * Layout.maxWidthFraction)
        #expect(capped.maxX <= narrow.width - Layout.margin)

        let icon = CGRect(x: 8, y: 60, width: 30, height: 30)
        let beside = Layout.frame(anchor: icon, in: narrow, preferredWidth: 400, attachment: .beside)
        #expect(beside.minX == icon.maxX + Layout.gap && beside.minY == icon.minY)

        // Near the right edge it slides left instead of leaving the window.
        let edge = Layout.frame(anchor: CGRect(x: 700, y: 20, width: 30, height: 30), in: narrow, preferredWidth: 400)
        #expect(edge.maxX <= narrow.width - Layout.margin)

        // No anchor: the top-left margin.
        let loose = Layout.frame(anchor: nil, in: narrow, preferredWidth: 400)
        #expect(loose.origin == CGPoint(x: Layout.margin, y: Layout.margin))
    }

    @Test("Buscar em tudo hangs under the main window's magnifier and never covers the window, even at 1.44×")
    func paletteFrame() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        for (text, host) in [(1.0, CGRect(x: 300, y: 100, width: 1070, height: 760)), (1.44, CGRect(x: 300, y: 100, width: 760, height: 700))] {
            let frame = CommandPaletteController.frame(text: text, screen: screen, host: host, barHeight: 44)
            #expect(frame.width <= max(CommandPaletteController.minimum.width, host.width * MiniBoxFloatingPanelLayout.maxWidthFraction))
            #expect(frame.height <= (host.height - 44) * MiniBoxFloatingPanelLayout.maxHeightFraction)
            #expect(frame.maxX == host.maxX - MiniBoxFloatingPanelLayout.margin)
            #expect(frame.maxY == host.maxY - 48)
        }
        // From another app: centered on the screen, at most 1.15× the base size.
        let alone = CommandPaletteController.frame(text: 1.44, screen: screen, host: nil, barHeight: 0)
        #expect(alone.width <= 624 * 1.15 + 8 && alone.height <= 464 * 1.15 + 8)
        #expect(abs(alone.midX - screen.midX) <= 4)
    }
}
