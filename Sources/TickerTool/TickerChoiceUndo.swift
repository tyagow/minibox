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

/// How the undo bar looks (W16Q): quieter than the answer it holds back. Pure values, pinned by tests.
enum TickerUndoBarStyle {
    /// Desfazer is a text button: no fill, no rim, no icon. A filled vermilion button outweighed the answer itself.
    static let undoIsFilled = false
    /// The bar has no rim: the old capsule rim drew stray vertical lines at both ends.
    static let hasRim = false
    /// The bar's own fill, white over the card's glass: enough to group the line, not enough to read as a button.
    static let fillOpacity = 0.05
    /// The progress is one line across the bar, at this height (1.0×).
    static let progressHeight: CGFloat = 2
    /// Desfazer's target height at 1.0× (§6.3: 28 pt or more).
    static let undoTargetHeight: CGFloat = 30

    /// "envia em 3 s", then "enviando" in the last instant.
    static func countdown(_ remaining: TimeInterval) -> String {
        let left = Int(remaining.rounded(.up))
        return left > 0 ? "envia em \(left) s" : "enviando"
    }
}

/// "Enviando “Publicar”…  envia em 3 s  Desfazer" in place of the buttons, with one thin line that fills over the
/// window. Esc is Desfazer.
struct TickerUndoChoiceBar: View {
    @Environment(\.miniboxScale) private var metrics
    let choice: TickerPendingChoice
    var large = false
    let onUndo: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(large ? 14 : 12), style: .continuous)
        VStack(alignment: .leading, spacing: metrics.space(7)) {
            HStack(spacing: metrics.space(10)) {
                Image(systemName: choice.switchedVariant ? "hand.point.up.left.fill" : "paperplane.fill")
                    .font(metrics.iconFont(12, weight: .semibold)).foregroundStyle(RadarGlass.amber)
                    .accessibilityHidden(true)
                Text(choice.headline).font(metrics.font(large ? 15 : 13, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: metrics.space(8))
                TickerUndoCountdown(choice: choice, large: large)
                TickerUndoTextButton(large: large, action: onUndo)
            }
            TickerUndoProgressLine(choice: choice)
        }
        .padding(.leading, metrics.space(12)).padding(.trailing, metrics.space(4))
        .padding(.top, metrics.space(4)).padding(.bottom, metrics.space(8))
        .background(Color.white.opacity(TickerUndoBarStyle.fillOpacity), in: shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choice.headline)
    }
}

/// "envia em 3 s": ticks every second.
private struct TickerUndoCountdown: View {
    @Environment(\.miniboxScale) private var metrics
    let choice: TickerPendingChoice
    let large: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(TickerUndoBarStyle.countdown(choice.remaining(at: context.date)))
                .font(metrics.font(large ? 13 : 11.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(MiniBoxTheme.VetoGlass.secondary).lineLimit(1).fixedSize()
        }
    }
}

/// One thin line under the bar's words. It fills smoothly, or once a second under Reduce Motion.
private struct TickerUndoProgressLine: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let choice: TickerPendingChoice

    var body: some View {
        let height = TickerUndoBarStyle.progressHeight
        TimelineView(.periodic(from: .now, by: reduceMotion ? 1 : 0.1)) { context in
            Capsule().fill(Color.white.opacity(0.12))
                .overlay(alignment: .leading) {
                    Capsule().fill(RadarGlass.amber)
                        .scaleEffect(x: choice.progress(at: context.date), y: 1, anchor: .leading)
                }
                .frame(maxWidth: .infinity).frame(height: height)
        }
        .padding(.trailing, metrics.space(8))
        .accessibilityHidden(true)
    }
}

/// Desfazer as a quiet text button: pearl words, a faint fill only on hover or press, a 30 pt target.
private struct TickerUndoTextButton: View {
    @Environment(\.miniboxScale) private var metrics
    @State private var hovering = false
    let large: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Desfazer").font(metrics.font(large ? 15 : 13, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.VetoGlass.secondary).lineLimit(1).fixedSize()
                .padding(.horizontal, metrics.space(10))
                .frame(minHeight: metrics.controlHeight(TickerUndoBarStyle.undoTargetHeight))
                .background(Color.white.opacity(hovering ? 0.10 : 0),
                            in: RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous))
                .miniBoxFocusRing(cornerRadius: metrics.corner(8), outset: 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(.cancelAction)
        .help("Desfazer: nada é enviado (Esc)")
        .accessibilityHint("Cancela o envio. Atalho Esc.")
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
