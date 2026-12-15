import Foundation
import MiniBoxCore
import PrismTool
import TickerTool

/// Deterministic, safe routing outcome for one typed or spoken Ticker command.
enum MiniBoxCapsuleRoute: Equatable {
    /// Route A: Reply to the currently displayed pending 2-way AI card (always previewed & confirmed before commit).
    case confirmCardReply(
        itemID: UUID,
        interactionID: String,
        sourceName: String,
        headline: String,
        actionID: String,
        actionLabel: String,
        requiresInput: Bool,
        note: String
    )
    case arrangeWindows
    case maximizeHUD
    case switchSplashTier(MiniBoxSplashTier)
    /// Route B: One exact window, Do Not Disturb, filter or text size command, with Undo.
    case applyHUDControl(TickerHUDCommand)
    /// Route C: Send the user’s own question to a new Chat turn, with no attached workspace.
    case askPrism(prompt: String, mode: PrismChatMode)
}

/// Deterministic router for the Ticker command field and dictation.
/// Routes one natural utterance across:
///  A. Replying to an active pending 2-way Ticker AI card (with mandatory inline confirmation)
///  B. Explicit Ticker HUD / DND / mode controls (with 1-click inline Undo)
///  C. Prism Quick Chat / Live Web Search
@MainActor
enum MiniBoxCapsuleIntentRouter {

    /// Routes an utterance captured against `activePendingItem`.
    static func route(utterance rawUtterance: String, activePendingItem: TickerItem?) async -> MiniBoxCapsuleRoute {
        let trimmed = rawUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .askPrism(prompt: "", mode: .fast)
        }

        let normalized = normalizeForMatch(trimmed)

        // Match entire commands before card labels. Never switch models for a question or a draft.
        switch normalized.trimmingCharacters(in: CharacterSet(charactersIn: ".! ")) {
        case "organizar janelas", "organizar as janelas":
            return .arrangeWindows
        case "maximiza", "maximizar", "maximiza o ticker", "maximiza ticker", "maximizar o ticker",
             "maximize", "maximize ticker", "maximize the ticker":
            return .maximizeHUD
        case "troca pro deep", "troca para o deep", "troca para deep", "modo deep", "switch to deep", "deep mode":
            return .switchSplashTier(.deep)
        case "troca pro fast", "troca para o fast", "troca para fast", "modo fast", "switch to fast", "fast mode":
            return .switchSplashTier(.fast)
        default:
            break
        }

        if let command = TickerHUDCommand.parse(trimmed, currentScale: TickerConfigStore.shared.readingScale) {
            return .applyHUDControl(command)
        }

        // Route A: Explicit reply to the currently displayed pending 2-way card.
        if let pending = activePendingItem,
           let interaction = pending.interaction,
           interaction.isPendingAction,
           looksLikeCardReply(normalized: normalized, interaction: interaction),
           let draft = await TickerReplyDrafter.draftReply(for: pending, instruction: trimmed),
           let matchedAction = interaction.actions.first(where: { $0.id == draft.actionID }) {
            return .confirmCardReply(
                itemID: pending.id,
                interactionID: interaction.interactionID,
                sourceName: interaction.provenance.isEmpty ? pending.source : interaction.provenance,
                headline: pending.text,
                actionID: matchedAction.id,
                actionLabel: matchedAction.label,
                requiresInput: matchedAction.requiresInput,
                note: draft.note
            )
        }

        // Route C: Ask Prism or the web.
        return .askPrism(prompt: trimmed, mode: hasLeadingWebIntent(normalized: normalized) ? .web : .fast)
    }

    // MARK: - Strict Matchers (Zero False Triggers)

    private static func looksLikeCardReply(normalized: String, interaction: TickerInteractionState) -> Bool {
        // Explicit direct match on any real action label or ID of the displayed card
        for action in interaction.actions {
            let labelNorm = normalizeForMatch(action.label)
            let idNorm = normalizeForMatch(action.id.replacingOccurrences(of: "_", with: " "))
            if !labelNorm.isEmpty, normalized == labelNorm || normalized.hasPrefix("\(labelNorm) ") || normalized.hasPrefix("\(labelNorm),") || normalized.hasPrefix("\(labelNorm):") {
                return true
            }
            if !idNorm.isEmpty, normalized == idNorm || normalized.hasPrefix("\(idNorm) ") || normalized.hasPrefix("\(idNorm),") || normalized.hasPrefix("\(idNorm):") {
                return true
            }
        }

        // Explicit PT-BR / EN decision verbs at the start of the utterance
        let decisionPrefixes = [
            "aprova", "aprovar", "aprove", "approve", "aceita", "aceitar",
            "rejeita", "rejeitar", "recusa", "recusar", "reject", "nega", "negar",
            "segura", "segurar", "hold", "pausa", "pausar", "pause",
            "pede ajuste", "pedir ajuste", "request changes",
            "marca como lido", "marcar como lido", "li e entendi", "ok entendi", "ack"
        ]
        return decisionPrefixes.contains { prefix in
            normalized == prefix || normalized.hasPrefix("\(prefix) ") || normalized.hasPrefix("\(prefix),") || normalized.hasPrefix("\(prefix):")
        }
    }

    private static func hasLeadingWebIntent(normalized: String) -> Bool {
        let webPrefixes = [
            "pesquisa ", "pesquisar ", "pesquise ",
            "busca ", "buscar ", "busque ",
            "procura ", "procurar ",
            "web ", "google ", "search "
        ]
        return webPrefixes.contains { normalized.hasPrefix($0) }
    }

    private static func normalizeForMatch(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
}
