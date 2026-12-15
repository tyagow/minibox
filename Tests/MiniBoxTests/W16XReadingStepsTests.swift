import AppKit
import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16X: who sent a card, from where and when; the 3-step reading; and what the Foco shows after Arquivar.
/// Invented content only.
@MainActor @Suite
struct W16XReadingStepsTests {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return calendar
    }

    /// 2026-12-15 15:00 in São Paulo.
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 15, minute: 0))!

    static func origin(_ fields: [String: Any]) -> TickerReplyOrigin? { TickerReplyOrigin(fields) }

    // MARK: - Origin line

    @Test func originLineNamesWhoWhereAndWhen() throws {
        var item = TickerItem(text: "Rega automática ligada", source: "Agente Exemplo · Projeto Horta",
                              channel: "general", updatedAt: Self.now.addingTimeInterval(-12 * 60))
        item.origin = try #require(Self.origin(["app": "t3code", "environment_id": "env-1", "thread_id": "thread-9"]))
        let line = TickerCardOrigin.originLine(for: item, now: Self.now, calendar: Self.calendar)
        #expect(line.who == "Agente Exemplo")
        #expect(line.place == ["T3 Code", "Projeto Horta"])
        #expect(line.when == "há 12 min")
        #expect(line.text == "Agente Exemplo · T3 Code · Projeto Horta · há 12 min")
        #expect(line.spoken == "De Agente Exemplo, T3 Code, Projeto Horta, há 12 min")
    }

    @Test func narrowPlacesDropWholePartsOfTheOriginLine() throws {
        var item = TickerItem(text: "Rega", source: "Agente Exemplo · Projeto Horta", updatedAt: Self.now.addingTimeInterval(-12 * 60))
        item.origin = try #require(Self.origin(["app": "t3code", "environment_id": "env-1", "thread_id": "thread-9"]))
        let line = TickerCardOrigin.originLine(for: item, now: Self.now, calendar: Self.calendar)
        #expect(line.variants == ["Agente Exemplo · T3 Code · Projeto Horta · há 12 min",
                                  "Agente Exemplo · Projeto Horta · há 12 min",
                                  "Agente Exemplo · há 12 min"])
        let bare = TickerCardOrigin.originLine(for: TickerItem(text: "Oi", source: ""), now: Date(), calendar: Self.calendar)
        #expect(bare.variants == ["Origem desconhecida · agora"])
    }

    @Test func originLineUsesTheChannelAndTheLinkHostWhenThereIsNoProject() throws {
        var item = TickerItem(text: "Relatório", source: "Agente Exemplo", channel: "projeto-horta",
                              updatedAt: Self.now.addingTimeInterval(-3 * 3600))
        item.origin = try #require(Self.origin(["app": "web", "url": "https://www.exemplo.org/painel"]))
        let line = TickerCardOrigin.originLine(for: item, now: Self.now, calendar: Self.calendar)
        #expect(line.text == "Agente Exemplo · exemplo.org · Projeto horta · há 3 h")
    }

    @Test func originLineShowsWhatExistsAndNeverAnEmptySlot() {
        let bare = TickerItem(text: "Oi", source: "", channel: "general", updatedAt: Self.now.addingTimeInterval(-20))
        let line = TickerCardOrigin.originLine(for: bare, now: Self.now, calendar: Self.calendar)
        #expect(line.who == nil && line.place.isEmpty)
        #expect(line.text == "Origem desconhecida · agora")
        #expect(!line.text.contains("·  ·") && !line.text.hasPrefix(" ·"))

        let agentOnly = TickerItem(text: "Oi", source: "Agente Exemplo", channel: "news", updatedAt: Self.now.addingTimeInterval(-90))
        #expect(TickerCardOrigin.originLine(for: agentOnly, now: Self.now, calendar: Self.calendar).text == "Agente Exemplo · há 1 min")

        let stream = TickerItem(text: "Oi", source: "Agente Exemplo", streamID: UUID(), updatedAt: Self.now)
        #expect(TickerCardOrigin.originLine(for: stream, now: Self.now, calendar: Self.calendar).place == ["Stream remoto"])
    }

    @Test func relativeTimeSaysYesterdayAndOlderDatesPlainly() {
        let calendar = Self.calendar
        let yesterday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 18, minute: 40))!
        let older = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9, minute: 5))!
        #expect(TickerCardOrigin.relativeTime(yesterday, now: Self.now, calendar: calendar) == "ontem 18:40")
        #expect(TickerCardOrigin.relativeTime(older, now: Self.now, calendar: calendar) == "10/12 09:05")
        #expect(TickerCardOrigin.relativeTime(Self.now.addingTimeInterval(30), now: Self.now, calendar: calendar) == "agora")
    }

    // MARK: - Step 1 brief

    /// An invented report of about 2,000 words: headings, prose, lists, a table and code.
    static var longReport: String {
        var parts = ["# Relatório semanal do Projeto Horta",
                     "A rega automática da horta norte foi ligada e economizou 40 litros por dia na primeira semana de teste.",
                     "## O que mudou",
                     "- O sensor de umidade do canteiro 3 foi trocado por um modelo novo.",
                     "- A bomba agora liga só entre 5h e 7h da manhã.",
                     "## Decisão",
                     "Precisamos decidir se compramos mais 4 sensores para os canteiros do sul antes de janeiro.",
                     "## Risco",
                     "Se chover forte, o sensor novo ainda não foi testado com água parada."]
        for chapter in 1...18 {
            parts.append("## Capítulo \(chapter) do diário de campo")
            for paragraph in 1...4 {
                parts.append("No dia \(paragraph) do capítulo \(chapter) a equipe mediu a umidade de cada canteiro, anotou as plantas que murcharam, conferiu o filtro da bomba e comparou os números com a semana anterior para ver se a mudança de horário ajudou as mudas novas.")
            }
            parts.append("| Canteiro | Umidade | Litros |\n|---|---|---|\n| \(chapter) | 4\(chapter)% | 1\(chapter) |")
        }
        parts.append("```\nlog: bomba ligada 05:00\nlog: bomba desligada 07:00\n```")
        return parts.joined(separator: "\n\n")
    }

    @Test func briefOfATwoThousandWordReportStaysUnderSixtyWordsAndSaysWhatYouNeed() {
        let body = Self.longReport
        #expect(TickerReadingBrief.words(body) >= 2_000)
        var item = TickerItem(text: "Relatório semanal da horta", fullContent: body, source: "Agente Exemplo · Projeto Horta",
                              messageType: "report", updatedAt: Self.now)
        item.isRead = false
        let digest = TickerReportDigest(body: item.reportBody, reading: nil)
        let brief = TickerReadingBrief.make(for: item, reading: nil, digest: digest)
        #expect(brief.wordCount <= TickerReadingBrief.wordLimit)
        #expect(!brief.happened.isEmpty)
        #expect(!brief.needs.isEmpty)
        // The report asks for a decision in its "Decisão" section: the brief says so.
        #expect(brief.needsAction)
        #expect(brief.needs.contains("sensores"))
        // The first context line names the project, so the reader does not need to remember it.
        #expect(brief.context.first == "Projeto: Projeto Horta")
        #expect(brief.context.count <= 3)
        // No Markdown noise.
        let all = ([brief.happened, brief.needs] + brief.context).joined(separator: " ")
        #expect(!all.contains("#") && !all.contains("|") && !all.contains("```") && !all.contains("**"))
    }

    @Test func briefSaysNothingToDoForAPlainReport() {
        let brief = TickerReadingBrief.make(.init(title: "Backup concluído", body: "O backup noturno terminou em 6 minutos e salvou 18 GB.",
                                                  readingSentence: nil, digestSentence: nil, project: "Projeto Horta"))
        #expect(brief.needs == TickerReadingBrief.nothingToDo)
        #expect(!brief.needsAction)
        #expect(brief.happened == "O backup noturno terminou em 6 minutos e salvou 18 GB.")
    }

    @Test func briefNamesTheChoicesOfAQuestion() {
        let brief = TickerReadingBrief.make(.init(title: "Comprar sensores?", body: "", readingSentence: "O agente quer comprar 4 sensores.",
                                                  digestSentence: nil, missing: ["preço"], actions: ["Comprar", "Esperar"], pending: true))
        #expect(brief.needsAction)
        #expect(brief.needs == "Escolher “Comprar” ou “Esperar”. Falta: preço")
        #expect(brief.happened == "O agente quer comprar 4 sensores.")
    }

    @Test func briefUsesThePrivateReadingFirstAndClipsLongWords() {
        let long = Array(repeating: "palavra", count: 200).joined(separator: " ")
        let brief = TickerReadingBrief.make(.init(title: "T", body: long, readingSentence: long, digestSentence: nil,
                                                  points: Array(repeating: ("Mudou", long), count: 5), project: "Projeto Horta"))
        #expect(brief.wordCount <= TickerReadingBrief.wordLimit)
        #expect(brief.happened.hasSuffix("…"))
    }

    // MARK: - Steps

    @Test func everyCardOpensOnTheBriefAndOriginalIsNeverASendersDefault() {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("w16x-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: cache) }
        let reader = TickerReader(cacheURL: cache, infer: { _, _ in nil })
        let first = TickerItem(text: "Um", fullContent: "Texto longo de exemplo para o primeiro relatório.", source: "Agente Exemplo",
                               messageType: "report")
        let second = TickerItem(text: "Dois", fullContent: "Texto longo de exemplo para o segundo relatório.", source: "Agente Exemplo",
                                messageType: "report")
        #expect(reader.step(first) == .brief && reader.mode(first) == .summary)
        reader.select(.original, for: first)
        #expect(reader.step(first) == .original && reader.mode(first) == .original)
        // The next report of the same sender still opens on the brief, not on the whole text.
        #expect(reader.step(second) == .brief && reader.mode(second) == .summary)
        reader.setStep(.context, for: first)
        #expect(reader.mode(first) == .summary)
        reader.setStep(.brief, for: first)
        #expect(reader.step(first) == .brief)
    }

    // MARK: - Archive hand-off

    static func deck(_ count: Int) -> [TickerItem] {
        (1...count).map { TickerItem(text: "Card \($0)", source: "Agente \($0)", updatedAt: Self.now) }
    }

    @Test func archivingTheFrontCardBringsTheNextWithItsPlaceAndSender() {
        let cards = Self.deck(6)
        let after = cards.filter { $0.id != cards[1].id }
        let handoff = TickerArchiveHandoff.after(archiving: [cards[1].id], before: Array(cards[1...] + cards[..<1]),
                                                 front: cards[1].id, after: after)
        #expect(handoff == .next(id: cards[2].id, position: 2, total: 5, agent: "Agente 3"))
        #expect(handoff?.label == "Próximo · 2 de 5 · de Agente 3")
    }

    @Test func archivingTheLastCardOfTheDeckWrapsToTheOneBefore() {
        let cards = Self.deck(3)
        let handoff = TickerArchiveHandoff.after(archiving: [cards[2].id], before: [cards[2], cards[0], cards[1]],
                                                 front: cards[2].id, after: Array(cards[..<2]))
        #expect(handoff == .next(id: cards[0].id, position: 1, total: 2, agent: "Agente 1"))
    }

    @Test func archivingTheOnlyCardSaysAllRead() {
        let cards = Self.deck(1)
        let handoff = TickerArchiveHandoff.after(archiving: [cards[0].id], before: cards, front: cards[0].id, after: [])
        #expect(handoff == .allRead)
        #expect(handoff?.label == "Tudo lido")
    }

    @Test func archivingACardThatIsNotInFrontChangesNothing() {
        let cards = Self.deck(3)
        #expect(TickerArchiveHandoff.after(archiving: [cards[2].id], before: cards, front: cards[0].id,
                                           after: Array(cards[..<2])) == nil)
    }

    @Test func undoRemovesTheHandoff() {
        let handoff = TickerArchiveHandoff.allRead
        #expect(handoff.afterRestore([UUID()]) == nil)
        #expect(handoff.afterRestore([]) == .allRead)
    }

    @Test func focoArchiveShowsTheNextCardAndUndoPutsTheArchivedOneBackInFront() throws {
        let suite = "minibox.test.w16x.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults)
        hud.pointerScreenFrameOverride = NSRect(x: 0, y: 0, width: 1440, height: 900)
        defer {
            hud.hideHUD()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        hud.layout.view = .focus
        let actions = [TickerCardAction(id: "sim", label: "Sim", style: .primary), TickerCardAction(id: "nao", label: "Não")]
        for name in ["Agente A", "Agente B", "Agente C"] {
            _ = try #require(hud.store.post(text: "Pergunta de \(name)?", source: name,
                                            interaction: TickerInteractionState(templateID: "decision", ownerPrincipalID: "x", actions: actions)))
        }
        let before = hud.focusOrder
        #expect(before.items.count == 3)
        let front = try #require(before.item(at: 0))
        hud.archiveItem(front)
        guard case .next(let id, let position, let total, _)? = hud.archiveHandoff else {
            Issue.record("expected the next card, got \(String(describing: hud.archiveHandoff))"); return
        }
        #expect(total == 2 && position == hud.focusOrder.index + 1)
        #expect(hud.focusOrder.item(at: 0)?.id == id)
        #expect(hud.undoArchive())
        #expect(hud.archiveHandoff == nil)
        #expect(hud.focusOrder.item(at: 0)?.id == front.id)

        // Archive every card: the deck ends on "Tudo lido".
        for _ in 0..<3 { if let card = hud.focusOrder.item(at: 0) { hud.archiveItem(card) } }
        #expect(hud.focusOrder.items.isEmpty)
        #expect(hud.archiveHandoff == .allRead)
    }
}
