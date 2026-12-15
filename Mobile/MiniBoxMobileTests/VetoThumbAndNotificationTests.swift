import Foundation
import Testing
@testable import MiniBoxMobile

// Pure rules of the one-thumb Radar: theme contrast at every glass step, swipe plans, notification content.
// Invented content only.

private func card(_ title: String, summary: String? = nil, source: String = "Claude Code",
                  actions: [MobileRadarAction] = [], read: Bool = false, age: TimeInterval = 0,
                  now: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> MobileRadarCard {
    let pending = !actions.isEmpty
    let date = now.addingTimeInterval(-age)
    let id = UUID()
    return MobileRadarCard(id: id, revision: "1", source: source, title: title, summary: summary,
                           createdAt: date, updatedAt: date, isPendingDecision: pending,
                           interactionID: pending ? id.uuidString : nil, roundID: nil, expiresAt: nil, actions: actions,
                           bodyDigest: nil, decisionSheet: nil, visualMock: nil, receiptPhase: nil,
                           canArchive: true, isArchived: false, isRead: read)
}

private let publish = MobileRadarAction(id: "publish", label: "Publicar", role: .primary, requiresHold: false,
                                        requiresEvidence: false, requiresInput: false)
private let wait = MobileRadarAction(id: "wait", label: "Esperar", role: .secondary, requiresHold: false,
                                     requiresEvidence: false, requiresInput: false)
private let reply = MobileRadarAction(id: "reply", label: "Responder", role: .secondary, requiresHold: false,
                                      requiresEvidence: false, requiresInput: true)
private let now = Date(timeIntervalSince1970: 1_800_000_000)

// MARK: - Theme

struct VetoThemeTests {
    /// sRGB blend of a fill over the lightest stage stop: what the eye sees under the text.
    private func over(_ hex: UInt32, _ opacity: Double, base: UInt32 = Veto.stageTopHex) -> UInt32 {
        var out: UInt32 = 0
        for shift in [16, 8, 0] as [UInt32] {
            let top = Double((hex >> shift) & 0xFF), bottom = Double((base >> shift) & 0xFF)
            out |= UInt32((top * opacity + bottom * (1 - opacity)).rounded()) << shift
        }
        return out
    }

    @Test(arguments: VetoGlassStep.allCases)
    func everyInkPassesOnEveryGlassStep(step: VetoGlassStep) {
        let inks: [(String, UInt32)] = [("ink", 0xFFFFFF), ("pearl", Veto.pearlHex), ("mist", Veto.mistHex),
                                        ("coral", Veto.coralHex), ("mint", Veto.mintHex), ("amber", Veto.amberHex),
                                        ("danger", Veto.dangerHex)]
        let fills: [(String, UInt32)] = [
            ("stage", Veto.stageTopHex),
            ("card", over(Veto.Glass.cardHex, step.cardOpacity)),
            ("inset", over(Veto.Glass.insetHex, step.insetOpacity)),
            ("band", over(Veto.Glass.bandHex, step.bandOpacity))
        ]
        for (inkName, ink) in inks {
            for (fillName, fill) in fills {
                let ratio = VetoContrast.ratio(ink, fill)
                #expect(ratio >= 4.5, "\(inkName) on \(fillName) at \(step.label): \(ratio)")
            }
        }
    }

    @Test func swipeFillsCarryWhiteLabels() {
        for fill in [Veto.archiveFillHex, Veto.needsYouFillHex, Veto.actionFillHex] {
            #expect(VetoContrast.ratio(0xFFFFFF, fill) >= 5.3, "white on \(String(fill, radix: 16))")
        }
        #expect(VetoContrast.ratio(Veto.mintHex, 0x0F1D36) >= 5.3, "dark ink on mint")
        #expect(VetoContrast.ratio(Veto.coralHex, 0x0F1D36) >= 5.3, "dark ink on coral")
    }

    @Test func glassStepsGetMoreOpaqueInOrder() {
        let steps = VetoGlassStep.allCases
        #expect(steps.map(\.label) == ["Vidro", "Fosco", "Sólido"])
        for (a, b) in zip(steps, steps.dropFirst()) {
            #expect(a.cardOpacity < b.cardOpacity && a.bandOpacity < b.bandOpacity && a.insetOpacity < b.insetOpacity)
            #expect(a.blurOpacity <= b.blurOpacity || b == .solido)
        }
        #expect(VetoGlassStep.solido.cardOpacity == 1 && VetoGlassStep.solido.blurOpacity == 0)
    }

    @Test func glassStepIsOneStoredSetting() {
        let defaults = UserDefaults(suiteName: "veto.glass.test.\(UUID().uuidString)")!
        #expect(VetoGlassSettings(defaults: defaults).step == .vidro)
        defaults.set("fosco", forKey: VetoGlassSettings.key)
        #expect(VetoGlassSettings(defaults: defaults).step == .fosco)
        defaults.set("bogus", forKey: VetoGlassSettings.key)
        #expect(VetoGlassSettings(defaults: defaults).step == .vidro)
    }
}

// MARK: - Swipes

struct MobileThumbActionsTests {
    @Test func swipeRightOnADecisionReviewsItsMainChoice() {
        let item = card("Publicar a versão 2.4 agora?", actions: [wait, publish])
        let main = MobileThumbActions.main(for: item, now: now)
        #expect(main.label == "Publicar")
        #expect(main.intent == .review(actionID: "publish"))
        #expect(MobileThumbActions.archive(for: item)?.intent == .archive, "Archive is never impossible")
        #expect(MobileThumbActions.archiveVerdict(for: item, now: now) == .confirmFirst,
                "An open, answerable decision asks before it is archived")
        #expect(MobileThumbActions.archiveHint(for: item, now: now).contains("confirmação"))
    }

    @Test func swipeRightOnAReplyOpensTheReplyReview() {
        let item = card("Apagar a tabela antiga?", actions: [reply])
        let main = MobileThumbActions.main(for: item, now: now)
        #expect(main.label == "Responder")
        #expect(main.intent == .review(actionID: "reply"))
    }

    @Test func swipeRightOnAnUpdateAsksAndSwipeLeftArchives() {
        let item = card("A galeria abre em menos de um segundo.")
        #expect(MobileThumbActions.main(for: item, now: now) ==
                MobileThumbAction(label: "Perguntar", symbol: "bubble.left.and.text.bubble.right.fill", intent: .ask))
        #expect(MobileThumbActions.archive(for: item)?.intent == .archive)
        #expect(MobileThumbActions.archive(for: item)?.label == "Arquivar")
    }

    @Test func undoWindowIsFiveSecondsWithAFreshToken() {
        let item = card("Legendas sincronizadas.")
        let a = MobileArchiveUndo(card: item, now: now)
        let b = MobileArchiveUndo(card: item, now: now)
        #expect(a.deadline.timeIntervalSince(now) == 5)
        #expect(a.id != b.id)
        #expect(a.message == "Arquivado")
    }
}

// MARK: - Notifications

struct MobileNotificationContentTests {
    @Test func decisionNotificationLeadsWithTheHeadlineAndOffersTheChoice() {
        let item = card("Publicar a versão 2.4 agora?",
                        summary: "O salvamento automático passou nos testes.\nTestes: 212/212 · Pessoas: 38",
                        actions: [publish, wait], age: 120)
        let content = MobileNotificationPlan.content(for: item, now: now)
        #expect(content.title == "Publicar a versão 2.4 agora?")
        #expect(content.subtitle == "Precisa de você · Claude Code · há 2 min")
        #expect(content.body == "O salvamento automático passou nos testes.")
        #expect(content.needsYou)
        #expect(content.choice?.label == "Publicar")
        #expect(content.categoryID == "veto.decision.publicar")
        #expect(content.threadID == "veto.radar")
    }

    @Test func updateNotificationUsesSourceAndAgeAndOffersArchive() {
        let item = card("A galeria abre em menos de um segundo.", summary: "Tempo: 820 ms", source: "Codex")
        let content = MobileNotificationPlan.content(for: item, now: now)
        #expect(content.subtitle == "Codex · agora")
        #expect(content.body == "Tempo: 820 ms")
        #expect(!content.needsYou)
        #expect(content.choice == nil)
        #expect(content.categoryID == MobileNotificationPlan.itemCategory)
    }

    @Test func longTextIsShortenedAndMarkdownRemoved() {
        let item = card("# **" + String(repeating: "Relatório longo ", count: 12).trimmingCharacters(in: .whitespaces) + "**")
        let content = MobileNotificationPlan.content(for: item, now: now)
        #expect(content.title.count <= 80)
        #expect(content.title.hasSuffix("…"))
        #expect(!content.title.contains("*") && !content.title.contains("#"))
    }

    @Test func choiceCategoryIDsAreStableSlugs() {
        #expect(MobileNotificationPlan.categoryID(forChoice: "Publicar") == "veto.decision.publicar")
        #expect(MobileNotificationPlan.categoryID(forChoice: "Não publicar") == "veto.decision.nao-publicar")
    }

    @Test func onlyItemsNewAgainstAKnownBoardNotify() {
        let old = card("Antigo")
        let fresh = card("Novo")
        let quiet = card("Lido e filtrado", read: true)
        let first = MobileBoard(active: [old], archived: [], activeAgents: 1, serverTime: now, cursor: "a")
        let next = MobileBoard(active: [old, fresh, quiet], archived: [], activeAgents: 1, serverTime: now, cursor: "b")
        #expect(MobileNotificationPlan.newItems(previous: .empty, next: next).isEmpty, "The first board after launch never floods")
        #expect(MobileNotificationPlan.newItems(previous: first, next: next).map(\.title) == ["Novo"])
    }

    @Test func burstBecomesOneSummary() {
        #expect(MobileNotificationPlan.summary(count: 5, needsYou: 2).title == "2 decisões precisam de você")
        #expect(MobileNotificationPlan.summary(count: 5, needsYou: 0).title == "5 avisos novos no Radar")
    }

    @Test func buttonsComeBackAsRoutesThatNeverCommit() {
        let id = UUID()
        let info: [AnyHashable: Any] = [MobileNotificationPlan.itemKey: id.uuidString]
        #expect(MobileNotificationPlan.response(actionID: MobileNotificationPlan.archiveAction, categoryID: "", userInfo: info) == .archive(id))
        #expect(MobileNotificationPlan.response(actionID: "veto.choice.Publicar", categoryID: "", userInfo: info)
                == .choose(id, actionLabel: "Publicar"))
        #expect(MobileNotificationPlan.response(actionID: "com.apple.UNNotificationDefaultActionIdentifier",
                                                categoryID: "", userInfo: info) == .open(id))
        #expect(MobileNotificationPlan.response(actionID: MobileNotificationPlan.openAction, categoryID: "", userInfo: [:]) == nil)
    }

    @Test func liveActivitySpeaksInTheRadarVoice() {
        let state = RadarActivityAttributes.ContentState(pendingDecisions: 2, activeAgents: 4, updatedAt: now,
                                                         staleAt: now.addingTimeInterval(120))
        #expect(state.decisionsLine == "2 decisões precisam de você")
        #expect(state.detailLine(now: now.addingTimeInterval(180)) == "4 agentes ativos · há 3 min")
        let calm = RadarActivityAttributes.ContentState(pendingDecisions: 0, activeAgents: nil, updatedAt: now, staleAt: now)
        #expect(calm.decisionsLine == "Nada precisa de você")
        #expect(calm.detailLine(now: now) == "Agentes sem sinal · agora")
    }
}
