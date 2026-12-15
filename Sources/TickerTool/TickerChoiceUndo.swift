import Foundation
import MiniBoxCore
import Observation
import SwiftUI

/// Which visual option an action chooses, in a card with A/B/C/D options (`visual_review`).
/// An action belongs to an option when its id names the option (`pick_b`, `choose-b`, `b`) or its label starts with the
/// option's letter (`B · Linha de Receita`, `Opção B`). An option claimed by two actions belongs to neither.
enum TickerVariantActionMatch {
    struct Variant: Equatable, Sendable {
        let id: String
        let label: String
    }

    static let letters = ["A", "B", "C", "D"]

    static func variants(of item: TickerItem) -> [Variant] {
        (item.visual?.visualMock?.variants ?? []).map { Variant(id: $0.id, label: $0.label) }
    }

    /// Action id → option id, for every action that names exactly one option that no other action names.
    static func map(actions: [TickerCardAction], variants: [Variant]) -> [String: String] {
        guard variants.count >= 2 else { return [:] }
        var found: [String: String] = [:]
        for action in actions {
            if let variant = variant(for: action, in: variants) { found[action.id] = variant }
        }
        let claimed = Dictionary(grouping: found, by: \.value)
        return found.filter { claimed[$0.value]?.count == 1 }
    }

    static func variant(for action: TickerCardAction, in variants: [Variant]) -> String? {
        let id = action.id.lowercased()
        let byID = variants.filter { variant in
            let v = variant.id.lowercased()
            return id == v || id.hasSuffix("_" + v) || id.hasSuffix("-" + v)
        }
        if byID.count == 1 { return byID[0].id }
        let label = action.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let byLetter = variants.enumerated().filter { index, _ in
            guard index < letters.count else { return false }
            return startsWithLetter(label, letters[index].lowercased())
        }.map(\.element)
        if byLetter.count == 1 { return byLetter[0].id }
        return nil
    }

    /// "b", "b · …", "b - …", "b: …", "b) …", "opção b", "option b", "variante b". Never "a partir de".
    private static func startsWithLetter(_ label: String, _ letter: String) -> Bool {
        for prefix in ["", "opção ", "opcao ", "option ", "variante ", "versão ", "versao "] {
            guard label.hasPrefix(prefix + letter) else { continue }
            let rest = label.dropFirst(prefix.count + letter.count).drop { $0 == " " }
            if rest.isEmpty { return true }
            if let first = rest.first, "·•-–—:).|/".contains(first) { return true }
        }
        return false
    }
}

/// A choice waiting in its undo window. The card stays open, and nothing reaches the sender until the window ends.
struct TickerPendingChoice: Equatable, Sendable {
    let itemID: UUID
    let actionID: String
    let label: String
    /// The option the action chooses, when it chooses one.
    let variantID: String?
    let variantLetter: String?
    /// The option shown before the click, given back by Desfazer when the click switched it.
    let previousVariantID: String?
    let startedAt: Date
    let duration: TimeInterval

    var switchedVariant: Bool { variantID != nil && previousVariantID != nil && variantID != previousVariantID }
    var deadline: Date { startedAt.addingTimeInterval(duration) }

    func remaining(at now: Date) -> TimeInterval { max(0, deadline.timeIntervalSince(now)) }
    func progress(at now: Date) -> Double { duration > 0 ? min(1, max(0, 1 - remaining(at: now) / duration)) : 1 }

    /// "Você escolheu B · Linha de Receita" when the click changed the option on screen, else "Enviando “…”…".
    var headline: String {
        if switchedVariant, let variantLetter {
            let rest = label.lowercased().hasPrefix(variantLetter.lowercased()) ? label : "\(variantLetter) · \(label)"
            return "Você escolheu \(rest)"
        }
        return "Enviando “\(label)”…"
    }
}

/// The undo window of every choice that closes a card without typed words: the open card, the Teatro (same dock),
/// a row of the Lista and the quick answers of a row. The click starts a window of `window`; Desfazer or Esc ends it
/// with nothing sent; at its end the exact same commit as before runs, once.
@MainActor @Observable
final class TickerChoiceUndo {
    static let window: TimeInterval = 4

    private(set) var pending: [UUID: TickerPendingChoice] = [:]
    @ObservationIgnored private var commits: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored private var restores: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Tests replace the clock and the wait.
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var sleep: @Sendable (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    /// True when the click should wait in a window: a choice that closes the card or picks an option, made by a click
    /// the user has not already confirmed. Typed answers and confirmed high-stakes actions keep their own flow.
    static func applies(to action: TickerCardAction, choosesVariant: Bool, confirmed: Bool) -> Bool {
        guard !confirmed else { return false }
        if choosesVariant { return true }
        return action.closesCard && !action.requiresInput
    }

    /// Starts the window. Returns false when this card already waits on a choice.
    @discardableResult
    func schedule(_ choice: TickerPendingChoice, restore: (@MainActor () -> Void)? = nil,
                  commit: @escaping @MainActor () -> Void) -> Bool {
        guard pending[choice.itemID] == nil else { return false }
        let id = choice.itemID
        pending[id] = choice
        commits[id] = commit
        restores[id] = restore
        let wait = sleep, duration = choice.duration
        tasks[id] = Task { @MainActor [weak self] in
            await wait(duration)
            guard !Task.isCancelled else { return }
            self?.fire(id)
        }
        return true
    }

    /// Desfazer or Esc: nothing is sent, and the option shown before the click comes back.
    @discardableResult
    func cancel(_ itemID: UUID) -> Bool {
        guard pending.removeValue(forKey: itemID) != nil else { return false }
        tasks.removeValue(forKey: itemID)?.cancel()
        commits[itemID] = nil
        restores.removeValue(forKey: itemID)?()
        return true
    }

    /// The window ended: the commit runs once.
    func fire(_ itemID: UUID) {
        guard pending.removeValue(forKey: itemID) != nil else { return }
        tasks.removeValue(forKey: itemID)?.cancel()
        restores[itemID] = nil
        commits.removeValue(forKey: itemID)?()
    }

    /// Waits until the window of `itemID` ends or is cancelled. For tests.
    func settle(_ itemID: UUID) async {
        await tasks[itemID]?.value
    }
}

/// "Enviando “Publicar”… Desfazer" in place of the buttons, with a bar that fills over the window. Esc is Desfazer.
struct TickerUndoChoiceBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let choice: TickerPendingChoice
    var large = false
    let onUndo: () -> Void

    var body: some View {
        let height = metrics.controlHeight(large ? 38 : 32)
        HStack(spacing: metrics.space(10)) {
            Image(systemName: choice.switchedVariant ? "hand.point.up.left.fill" : "paperplane.fill")
                .font(metrics.iconFont(12, weight: .semibold)).foregroundStyle(RadarGlass.amber)
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                Text(choice.headline).font(metrics.font(large ? 15 : 13, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                TimelineView(.periodic(from: .now, by: reduceMotion ? 1 : 0.1)) { context in
                    let left = Int(choice.remaining(at: context.date).rounded(.up))
                    HStack(spacing: metrics.space(8)) {
                        if !reduceMotion {
                            Capsule().fill(Color.white.opacity(0.12)).frame(width: metrics.space(90), height: 3)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(RadarGlass.amber)
                                        .frame(width: metrics.space(90) * choice.progress(at: context.date), height: 3)
                                }
                        }
                        Text(left > 0 ? "envia em \(left) s" : "enviando")
                            .font(metrics.font(11.5, weight: .medium)).monospacedDigit()
                            .foregroundStyle(MiniBoxTheme.VetoGlass.secondary)
                    }
                }
            }
            Spacer(minLength: metrics.space(8))
            Button(action: onUndo) {
                Label("Desfazer", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.miniBoxPrimary)
            // 30 pt at 1.0×: a large target, never the 24 pt push button.
            .controlSize(.large)
            .keyboardShortcut(.cancelAction)
            .help("Desfazer: nada é enviado (Esc)")
            .accessibilityHint("Cancela o envio. Atalho Esc.")
        }
        .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(6))
        .frame(minHeight: height)
        .background(RadarGlass.amber.opacity(0.10), in: Capsule())
        .overlay(Capsule().strokeBorder(RadarGlass.amber.opacity(0.45), lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choice.headline)
    }
}

extension TickerHUDController {
    /// The click on an action of the open card (main window, Foco, Teatro). Returns true when it now waits in the undo
    /// window. An action of another option first shows that option, and Desfazer brings the previous one back.
    @discardableResult
    func scheduleChoice(_ action: TickerCardAction, for item: TickerItem, draft: TickerDecisionSession.Draft,
                        confirmed: Bool, animation: Animation? = nil) -> Bool {
        let variants = TickerVariantActionMatch.variants(of: item)
        let actions = item.interaction?.actions ?? []
        let variant = TickerVariantActionMatch.map(actions: actions, variants: variants)[action.id]
        guard item.streamID == nil, TickerChoiceUndo.applies(to: action, choosesVariant: variant != nil, confirmed: confirmed) else {
            return false
        }
        guard choiceUndo.pending[item.id] == nil else { return true }
        let previous = draft.selectedVisualVariantID ?? variants.first?.id
        let letter = variant.flatMap { id in variants.firstIndex { $0.id == id }.map { TickerVariantActionMatch.letters[$0] } }
        let choice = TickerPendingChoice(itemID: item.id, actionID: action.id, label: action.label, variantID: variant,
                                         variantLetter: letter, previousVariantID: previous, startedAt: choiceUndo.now(),
                                         duration: TickerChoiceUndo.window)
        if let variant, variant != previous {
            withAnimation(animation) { draft.selectedVisualVariantID = variant }
        }
        let restore: (@MainActor () -> Void)?
        if choice.switchedVariant {
            restore = { @MainActor in draft.selectedVisualVariantID = previous }
        } else {
            restore = nil
        }
        choiceUndo.schedule(choice, restore: restore) { [weak self] in self?.commitChoice(action, for: item, draft: draft) }
        return true
    }

    /// The commit a click always made. An action that chooses an option sends that option, whatever tab is on screen.
    func commitChoice(_ action: TickerCardAction, for item: TickerItem, draft: TickerDecisionSession.Draft) {
        let variants = TickerVariantActionMatch.variants(of: item)
        if let variant = TickerVariantActionMatch.map(actions: item.interaction?.actions ?? [], variants: variants)[action.id] {
            draft.selectedVisualVariantID = variant
        }
        guard let result = store.decisions.commit(draft, actionID: action.id, explicitClick: true, store: store) else { return }
        if let problem = TickerDecisionSession.problem(result) { draft.commitFeedback = problem }
        else { didRespond(to: item.id) }
    }
}

/// The Teatro's own answer buttons send words, not an action id: the decision dock under the stage and the AI's
/// first-question button. They take the same undo window as every other click, so a click never looks like nothing.
enum TickerTheaterWords {
    static let decisions = "theater.decisions"
    static let firstQuestion = "theater.first-question"
}

extension TickerHUDController {
    /// The click on a Teatro stage button: "Enviando “…”… Desfazer" for `TickerChoiceUndo.window`, then the same
    /// `askSender` the reply box uses, once. Desfazer or Esc ends it with nothing sent. Returns true when the click now
    /// waits (or another choice of this card already waits); false when the sender cannot receive.
    @discardableResult
    func scheduleWords(_ words: String, label: String, actionID: String, about item: TickerItem,
                       onSent: (@MainActor (Bool) -> Void)? = nil) -> Bool {
        guard item.canReachSender, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard choiceUndo.pending[item.id] == nil else { return true }
        let choice = TickerPendingChoice(itemID: item.id, actionID: actionID, label: label, variantID: nil, variantLetter: nil,
                                         previousVariantID: nil, startedAt: choiceUndo.now(), duration: TickerChoiceUndo.window)
        choiceUndo.schedule(choice) { [weak self] in
            let saved = self?.askSender(words, about: item) ?? false
            onSent?(saved)
        }
        return true
    }
}
