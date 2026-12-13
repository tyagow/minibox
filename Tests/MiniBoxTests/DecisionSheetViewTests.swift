import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore

/// Tiago's real `brain-review` card: 4 decisions, one of them money (high stakes).
/// PNGs: `MINIBOX_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter DecisionSheetViewTests`.
enum DecisionSheetFixtures {
    static let brainReview = MiniBoxDecisionSheet(
        title: "Revisão do plano do brain",
        summary: "4 decisões antes de começar. Você responde aqui e envia tudo de uma vez.",
        items: [
            .init(id: "D1", title: "Aprovar o plano?", recommendation: "Recomendo sim",
                  meaning: "O plano tem 3 fases e a primeira só mexe em leitura.",
                  ifAccept: "Começo a fase 1 hoje; nada é apagado.",
                  ifOpposite: "Paro e reescrevo o plano com o que você mudar.",
                  evidence: ["Fase 1 só lê dados", "Rollback testado em staging"]),
            .init(id: "D2", title: "1 leitor no devops?", recommendation: "Recomendo sim",
                  meaning: "Um único processo lê a fila, para não ler o mesmo item duas vezes.",
                  ifAccept: "1 leitor; sem duplicatas, um pouco mais lento.",
                  ifOpposite: "2 leitores; mais rápido, exige trava na fila."),
            .init(id: "D3", title: "Subir limite para US$ 450?", recommendation: "Recomendo sim",
                  meaning: "O gasto do mês já está em US$ 380 de US$ 400.",
                  ifAccept: "Limite US$ 450; os jobs não param no fim do mês.",
                  ifOpposite: "Fica em US$ 400; os jobs param quando bater.",
                  stakes: .high,
                  evidence: ["Gasto atual: US$ 380", "Média dos 3 últimos meses: US$ 410"]),
            .init(id: "D4", title: "Construir direto dos protótipos?", recommendation: "Recomendo sim",
                  ifAccept: "Uso as telas aprovadas como base; economiza 2 dias.",
                  ifOpposite: "Refaço as telas do zero no padrão do app.")
        ]
    )

    /// Every state on one sheet: accept, opposite with note, change with note, accept.
    static let mixedAnswers: [String: MiniBoxDecisionAnswer] = [
        "D1": .init(choice: .accept),
        "D2": .init(choice: .opposite, note: "Com trava na fila"),
        "D3": .init(choice: .change, note: "US$ 400"),
        "D4": .init(choice: .accept)
    ]

    static let scales: [(String, MiniBoxScaleMetrics)] = [
        ("100", .init(text: 1)), ("125", .init(text: 1.25)), ("144xl", .init(text: 1.44, density: .xl))
    ]
}

@MainActor
struct DecisionSheetViewTests {
    typealias F = DecisionSheetFixtures
    typealias P = MiniBoxDecisionSheetPalette

    // MARK: Initial answers (safety)

    @Test func initialAnswersPreselectNormalOnlyAndNeverHighStakes() {
        let answers = F.brainReview.initialAnswers()
        #expect(answers["D1"] == .init(choice: .accept))
        #expect(answers["D2"] == .init(choice: .accept))
        #expect(answers["D4"] == .init(choice: .accept))
        #expect(answers["D3"] == nil)
        #expect(answers.count == 3)
    }

    @Test func highStakesNeverPreselectedEvenWhenEveryItemIsHigh() {
        let sheet = MiniBoxDecisionSheet(items: (1...12).map {
            .init(id: "D\($0)", title: "Q\($0)", recommendation: "Sim", stakes: .high)
        })
        #expect(sheet.initialAnswers().isEmpty)
        #expect(sheet.acceptingPendingNormal([:]).isEmpty)
    }

    @Test func preselectOffLeavesEverythingEmpty() {
        let sheet = MiniBoxDecisionSheet(preselectNormalRecommendations: false, items: F.brainReview.items)
        #expect(sheet.initialAnswers().isEmpty)
    }

    @Test func acceptPendingFillsNormalItemsAndKeepsExistingAnswers() {
        let sheet = MiniBoxDecisionSheet(preselectNormalRecommendations: false, items: F.brainReview.items)
        let filled = sheet.acceptingPendingNormal(["D2": .init(choice: .opposite), "D4": .init(choice: .change)])
        #expect(filled["D1"] == .init(choice: .accept))
        #expect(filled["D2"] == .init(choice: .opposite))
        #expect(filled["D3"] == nil)
        #expect(filled["D4"] == .init(choice: .change))
    }

    // MARK: Progress

    @Test func changeRequiresANonEmptyNote() {
        #expect(MiniBoxDecisionAnswer(choice: .accept).isValid)
        #expect(MiniBoxDecisionAnswer(choice: .opposite).isValid)
        #expect(!MiniBoxDecisionAnswer(choice: .change).isValid)
        #expect(!MiniBoxDecisionAnswer(choice: .change, note: "   \n ").isValid)
        #expect(MiniBoxDecisionAnswer(choice: .change, note: " US$ 400 ").isValid)
    }

    @Test func progressCountsPendingHighStakesAndInvalidChanges() {
        let sheet = F.brainReview
        let initial = sheet.progress(for: sheet.initialAnswers())
        #expect(initial == .init(totalCount: 4, answeredCount: 3, pendingCount: 1, pendingHighStakesCount: 1,
                                 invalidChangeCount: 0, firstPendingID: "D3"))
        #expect(!initial.isReadyToSubmit)

        var answers = sheet.initialAnswers()
        answers["D3"] = .init(choice: .change, note: "  ")
        let invalid = sheet.progress(for: answers)
        #expect(invalid.pendingCount == 0 && invalid.pendingHighStakesCount == 0)
        #expect(invalid.invalidChangeCount == 1 && invalid.answeredCount == 3)
        #expect(invalid.firstPendingID == "D3")
        #expect(!invalid.isReadyToSubmit)

        answers["D3"]?.note = "US$ 400"
        let ready = sheet.progress(for: answers)
        #expect(ready.isReadyToSubmit && ready.answeredCount == 4 && ready.firstPendingID == nil)

        let stray = sheet.progress(for: ["X9": .init(choice: .accept)])
        #expect(stray.answeredCount == 0 && stray.pendingCount == 4)
        #expect(!MiniBoxDecisionSheet(items: []).progress(for: [:]).isReadyToSubmit)
    }

    // MARK: Summary

    @Test func formattedSummaryReadsInOneLine() {
        #expect(F.brainReview.formattedSummary(for: [
            "D1": .init(choice: .accept), "D2": .init(choice: .accept),
            "D3": .init(choice: .change, note: " US$ 400 "), "D4": .init(choice: .opposite)
        ]) == "D1: Aceitar · D2: Aceitar · D3: Mudar (US$ 400) · D4: Oposto")
        #expect(F.brainReview.formattedSummary(for: F.mixedAnswers)
                == "D1: Aceitar · D2: Oposto (Com trava na fila) · D3: Mudar (US$ 400) · D4: Aceitar")
        #expect(F.brainReview.formattedSummary(for: ["D1": .init(choice: .change, note: "a\nb")])
                == "D1: Mudar (a b) · D2: Pendente · D3: Pendente · D4: Pendente")
    }

    // MARK: Codable

    @Test func decodesSnakeCase() throws {
        let json = """
        {"title":"Plano","summary":"s","preselect_normal_recommendations":false,"items":[
          {"id":"D1","title":"Aprovar?","recommendation":"Recomendo sim","meaning":"m",
           "if_accept":"a","if_opposite":"o","accept_label":"Sim","opposite_label":"Não",
           "stakes":"high","evidence":["e1"]}]}
        """
        let sheet = try JSONDecoder().decode(MiniBoxDecisionSheet.self, from: Data(json.utf8))
        #expect(!sheet.preselectNormalRecommendations)
        let item = try #require(sheet.items.first)
        #expect(item == .init(id: "D1", title: "Aprovar?", recommendation: "Recomendo sim", meaning: "m",
                              ifAccept: "a", ifOpposite: "o", acceptLabel: "Sim", oppositeLabel: "Não",
                              stakes: .high, evidence: ["e1"]))
        #expect(item.resolvedAcceptLabel == "Sim" && item.resolvedOppositeLabel == "Não")
    }

    @Test func decodesCamelCaseAndDefaults() throws {
        let json = """
        {"preselectNormalRecommendations":true,"items":[
          {"id":"D1","title":"Q","recommendation":"R","ifAccept":"a","ifOpposite":"o",
           "acceptLabel":"","oppositeLabel":null}]}
        """
        let sheet = try JSONDecoder().decode(MiniBoxDecisionSheet.self, from: Data(json.utf8))
        let item = try #require(sheet.items.first)
        #expect(item.ifAccept == "a" && item.ifOpposite == "o")
        #expect(item.stakes == .normal && item.evidence.isEmpty && item.meaning == nil)
        #expect(item.resolvedAcceptLabel == "Aceitar" && item.resolvedOppositeLabel == "Oposto")
        #expect(sheet.title == nil && sheet.preselectNormalRecommendations)
        let bare = try JSONDecoder().decode(MiniBoxDecisionSheet.self, from: Data(#"{"items":[]}"#.utf8))
        #expect(bare.preselectNormalRecommendations)
    }

    @Test func unknownStakesFailSafeToHigh() throws {
        #expect(MiniBoxDecisionStakes.parse("critical") == .high)
        #expect(MiniBoxDecisionStakes.parse("HIGH") == .high)
        #expect(MiniBoxDecisionStakes.parse("low") == .normal)
        let json = #"{"items":[{"id":"D1","title":"Q","recommendation":"R","stakes":"critical"}]}"#
        let sheet = try JSONDecoder().decode(MiniBoxDecisionSheet.self, from: Data(json.utf8))
        #expect(sheet.initialAnswers().isEmpty)
    }

    @Test func roundTripsAndEncodesSnakeCase() throws {
        let data = try JSONEncoder().encode(F.brainReview)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"if_accept\"") && text.contains("\"if_opposite\"")
                && text.contains("\"preselect_normal_recommendations\""))
        #expect(!text.contains("ifAccept"))
        #expect(try JSONDecoder().decode(MiniBoxDecisionSheet.self, from: data) == F.brainReview)

        let answers = try JSONDecoder().decode([String: MiniBoxDecisionAnswer].self,
                                               from: JSONEncoder().encode(F.mixedAnswers))
        #expect(answers == F.mixedAnswers)
    }

    @Test func missingIDFailsToDecode() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MiniBoxDecisionItem.self, from: Data(#"{"title":"Q"}"#.utf8))
        }
    }

    // MARK: Labels and layout plan

    @Test func headerLabels() {
        typealias V = MiniBoxDecisionSheetView
        let sheet = F.brainReview
        #expect(V.progressLabel(sheet.progress(for: sheet.initialAnswers())) == "3/4 respondidas")
        #expect(V.progressLabel(sheet.progress(for: F.mixedAnswers)) == "4/4 prontas")
        #expect(V.highStakesLabel(0) == nil && V.highStakesLabel(1) == "1 alto impacto pendente")
        #expect(V.highStakesLabel(2) == "2 altos impactos pendentes")
        #expect(V.missingNoteLabel(1) == "1 mudança sem texto")
        #expect(V.counterLabel(index: 1, total: 4) == "2 de 4")
        #expect(V.startIndex(sheet: sheet, answers: sheet.initialAnswers()) == 2)
        #expect(V.startIndex(sheet: sheet, answers: F.mixedAnswers) == 0)
        #expect(V.DisplayMode.allCases.map(\.label) == ["Lista", "Uma por vez"])
    }

    @Test func tilesSitSideBySideOnlyWhenEachColumnFits() {
        typealias L = MiniBoxDecisionTileLayout
        #expect(L.columns(width: 520, count: 3, minColumn: 200, spacing: 8) == 1)
        #expect(L.columns(width: 820, count: 3, minColumn: 200, spacing: 8) == 3)
        #expect(L.columns(width: nil, count: 3, minColumn: 200, spacing: 8) == 1)
        #expect(L.columns(width: .infinity, count: 3, minColumn: 200, spacing: 8) == 1)
        // Radar card (560 wide, ~496 inside) stacks; Theater (880 wide, ~797 inside) sits 3-up even at 1.44× XL.
        typealias V = MiniBoxDecisionSheetView
        #expect(L.columns(width: 496, count: 3, minColumn: V.minTileColumn(text: 1), spacing: 8) == 1)
        #expect(L.columns(width: 797, count: 3, minColumn: V.minTileColumn(text: 1.44), spacing: 13.5) == 3)
    }

    // MARK: R18 contrast and symbols

    @Test func everyInkPassesOnEverySurface() {
        for ink in P.inks {
            for surface in P.surfaces {
                let ratio = MiniBoxTheme.wcagContrastRatio(ink, surface)
                #expect(ratio >= 4.5, "\(ink.hex) on \(surface.hex) is \(ratio)")
            }
        }
        var chips = [P.stateChip(for: nil)]
        chips += [MiniBoxDecisionChoice.accept, .opposite, .change].map { P.stateChip(for: .init(choice: $0)) }
        for chip in chips {
            #expect(MiniBoxTheme.wcagContrastRatio(chip.foreground, chip.background) >= 4.5, "\(chip.label)")
        }
        for choice in [MiniBoxDecisionChoice.accept, .opposite, .change] {
            let tone = P.tone(for: choice)
            #expect(MiniBoxTheme.wcagContrastRatio(tone.ink, tone.fill) >= 5.3, "\(choice)")
            #expect(MiniBoxTheme.wcagContrastRatio(P.ink, tone.fill) >= 5.3, "\(choice)")
        }
        #expect(MiniBoxTheme.actionToken(for: .secondary).contrastRatio >= 5.3)
        #expect(MiniBoxTheme.actionToken(for: .positive).contrastRatio >= 5.3)
    }

    @Test func everySymbolExists() {
        let names = ["checkmark", "exclamationmark.triangle.fill", "pencil", "checkmark.circle", "sparkle",
                     "largecircle.fill.circle", "circle", "square.and.pencil", "chevron.down", "chevron.right",
                     "chevron.left"]
        for name in names {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    // MARK: Layout (no rasterizing here, so the default suite stays fast)

    static func sheetView(_ answers: [String: MiniBoxDecisionAnswer], mode: MiniBoxDecisionSheetView.DisplayMode,
                          theater: Bool = false, sheet: MiniBoxDecisionSheet = F.brainReview) -> some View {
        MiniBoxDecisionSheetView(sheet: sheet, answers: .constant(answers), initialMode: mode,
                                 isTheaterMode: theater, accent: Color(red: 1.0, green: 0.541, blue: 0.392))
    }

    @discardableResult
    static func layout(_ view: some View, width: CGFloat, metrics: MiniBoxScaleMetrics) -> CGSize {
        _ = NSApplication.shared
        let root = view.frame(width: width).environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 1200)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @Test(arguments: [MiniBoxDecisionSheetView.DisplayMode.list, .focus])
    func rendersAtEveryScale(mode: MiniBoxDecisionSheetView.DisplayMode) async {
        var heights: [CGFloat] = []
        for (name, metrics) in F.scales {
            var mixedHeight: CGFloat = 0
            for (idx, answers) in [F.brainReview.initialAnswers(), F.mixedAnswers, [:]].enumerated() {
                let size = Self.layout(Self.sheetView(answers, mode: mode), width: 560, metrics: metrics)
                #expect(size.width.isFinite && size.height.isFinite && size.height > 120, "\(mode) at \(name)")
                if idx == 1 { mixedHeight = size.height }
                await Task.yield()
            }
            let theater = Self.layout(Self.sheetView(F.mixedAnswers, mode: mode, theater: true), width: 880, metrics: metrics)
            #expect(theater.height > 120, "theater \(mode) at \(name)")
            heights.append(mixedHeight)
            await Task.yield()
        }
        #expect(heights[2] > heights[0] * 1.2, "1.44× XL must grow the sheet: \(heights)")
    }

    @Test func focusModeIsShorterThanTheListAndSingleItemHidesTheSwitcher() {
        let list = Self.layout(Self.sheetView(F.mixedAnswers, mode: .list), width: 560, metrics: .init(text: 1))
        let focus = Self.layout(Self.sheetView(F.mixedAnswers, mode: .focus), width: 560, metrics: .init(text: 1))
        #expect(focus.height < list.height * 0.6, "focus \(focus.height) vs list \(list.height)")

        let one = MiniBoxDecisionSheet(items: [F.brainReview.items[0]])
        let single = Self.layout(Self.sheetView(one.initialAnswers(), mode: .focus, sheet: one), width: 560,
                                 metrics: .init(text: 1))
        #expect(single.height > 120)
        #expect(Self.layout(Self.sheetView([:], mode: .list, sheet: .init(items: [])), width: 560,
                            metrics: .init(text: 1)).height > 0)
    }

    @Test func twelveItemsFitInFocusAt144XL() {
        let many = MiniBoxDecisionSheet(items: (1...12).map {
            .init(id: "D\($0)", title: "Decisão \($0)?", recommendation: "Recomendo sim",
                  ifAccept: "Segue.", ifOpposite: "Para.", stakes: $0 % 4 == 0 ? .high : .normal)
        })
        let size = Self.layout(Self.sheetView(many.initialAnswers(), mode: .focus, sheet: many), width: 560,
                               metrics: .init(text: 1.44, density: .xl))
        #expect(size.width <= 561, "dot strip must not widen the card: \(size.width)")
    }

    // MARK: Pictures

    static func write(_ view: some View, width: CGFloat, _ metrics: MiniBoxScaleMetrics, _ name: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let root = view.padding(18).frame(width: width)
            .background(P.canvas.color)
            .environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
        let probe = NSHostingView(rootView: root.fixedSize(horizontal: false, vertical: true))
        probe.layoutSubtreeIfNeeded()
        let size = NSSize(width: width, height: ceil(probe.fittingSize.height))
        let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
    }

    /// Writes the 3 review pictures. Runs only with `MINIBOX_PREVIEW_DIR` set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func pictures() async throws {
        let sheet = F.brainReview
        try await Self.write(Self.sheetView(sheet.initialAnswers(), mode: .list), width: 560,
                             .init(text: 1), "decisionsheet-list-100")
        try await Self.write(Self.sheetView(sheet.initialAnswers(), mode: .focus), width: 560,
                             .init(text: 1.25), "decisionsheet-focus-125")
        try await Self.write(Self.sheetView(F.mixedAnswers, mode: .list, theater: true), width: 880,
                             .init(text: 1.44, density: .xl), "decisionsheet-theater-144xl")
    }
}
