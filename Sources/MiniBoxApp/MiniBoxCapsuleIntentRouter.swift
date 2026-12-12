import Foundation
import MiniBoxCore
import PrismTool
import TickerTool

/// Deterministic, safe routing outcome for a single Living Capsule utterance (voice or text).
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
    case applyPreset(TickerSurfacePreset)
    case maximizeHUD
    case switchSplashTier(MiniBoxSplashTier)
    /// Route B: Explicit HUD / DND / filter control with instant inline Undo.
    case applyHUDControl(
        plan: TickerHUDLayoutPlan,
        summary: String
    )
    /// Route C: Ask Prism / ⚡ Pi / Live Web Search (opens editable Quick Chat draft, never runs unreviewed shell tools).
    case askPrism(
        prompt: String,
        mode: PrismChatMode,
        workspacePath: String?,
        preferPiFullPower: Bool
    )
}

/// Single-brain deterministic router powering the MiniBox Living Capsule.
/// Routes one natural utterance across:
///  A. Replying to an active pending 2-way Ticker AI card (with mandatory inline confirmation)
///  B. Explicit Ticker HUD / DND / mode controls (with 1-click inline Undo)
///  C. Prism Quick Chat / Live Web Search / ⚡ Pi Full Power
@MainActor
enum MiniBoxCapsuleIntentRouter {

    /// Routes an utterance captured against `activePendingItem` and `appContext`.
    static func route(
        utterance rawUtterance: String,
        activePendingItem: TickerItem?,
        appContext: MiniBoxAppContextSnapshot
    ) async -> MiniBoxCapsuleRoute {
        let trimmed = rawUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .askPrism(prompt: "", mode: .fast, workspacePath: nil, preferPiFullPower: false)
        }

        let normalized = normalizeForMatch(trimmed)

        // Match entire commands before card labels. Never switch models for a question or a draft.
        switch normalized.trimmingCharacters(in: CharacterSet(charactersIn: ".! ")) {
        case "pilula", "modo pilula", "abre a pilula", "pill", "pill mode", "calm pill":
            return .applyPreset(.pill)
        case "barra", "modo barra", "abre a barra", "strip", "strip mode", "modo strip", "bar":
            return .applyPreset(.strip)
        case "inbox", "modo inbox", "abre o inbox", "abre inbox", "abrir inbox",
             "open inbox", "open the inbox", "inbox mode", "spatial inbox":
            return .applyPreset(.inbox)
        case "split", "modo split", "abre o split", "abre split", "split mode", "open split", "split view":
            return .applyPreset(.split)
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

        if let plan = TickerHUDAssistantEngine.sizingCommand(trimmed, current: TickerConfigStore.shared.readingScale) {
            return .applyHUDControl(plan: plan, summary: plan.summary)
        }

        // Route A: Explicit reply to the currently displayed pending 2-way card.
        if let pending = activePendingItem,
           let interaction = pending.interaction,
           interaction.isPendingAction,
           looksLikeCardReply(normalized: normalized, interaction: interaction),
           let draft = await TickerHUDAssistantEngine.draftReply(for: pending, instruction: trimmed),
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

        // Route B: Explicit HUD / DND / view mode controls (narrow grammar so general questions never misfire).
        if looksLikeExplicitHUDControl(normalized: normalized) {
            let plan = TickerHUDAssistantEngine.parseDeterministicFallback(for: trimmed, current: TickerConfigStore.shared.readingScale)
            if plan.hasChanges {
                let summary = plan.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                return .applyHUDControl(
                    plan: plan,
                    summary: summary.isEmpty ? "HUD atualizado" : summary
                )
            }
        }

        // Route C: Ask Prism / Live Web Search / ⚡ Pi (with optional active app workspace).
        let isWebSearch = hasLeadingWebIntent(normalized: normalized)
        let mode: PrismChatMode = isWebSearch ? .web : .fast
        let workspace: String? = {
            guard !isWebSearch else { return nil }
            guard appContext.isContextEngineEnabled,
                  let rawPath = appContext.profile?.defaultWorkspacePath else { return nil }
            let expanded = NSString(string: rawPath).expandingTildeInPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
                return nil
            }
            return expanded
        }()
        let prefersPi = workspace != nil && PrismWorkspaceStore.shared.autoActivatePiOnFolderAttach
        return .askPrism(
            prompt: trimmed,
            mode: mode,
            workspacePath: workspace,
            preferPiFullPower: prefersPi
        )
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

    private static func looksLikeExplicitHUDControl(normalized: String) -> Bool {
        // Never treat obvious questions as HUD commands
        if normalized.hasSuffix("?") || normalized.hasPrefix("como ") || normalized.hasPrefix("o que ") || normalized.hasPrefix("qual ") || normalized.hasPrefix("por que ") || normalized.hasPrefix("porque ") || normalized.hasPrefix("explica ") {
            return false
        }
        let controlPhrases = [
            "silencia", "silenciar", "modo dnd", "ativa dnd", "ativar dnd", "liga dnd", "ligar dnd",
            "desativa dnd", "desativar dnd", "desliga dnd", "desligar dnd", "nao perturbe",
            "modo calmo", "calm pill", "modo inbox", "spatial inbox", "modo strip", "modo barra",
            "ativa auto hide", "ativar auto hide", "desativa auto hide", "desativar auto hide",
            "esconder ticker", "oculta ticker", "ocultar ticker", "mostrar ticker", "mostra ticker",
            "aumenta fonte", "aumentar fonte", "diminui fonte", "diminuir fonte",
            "so alertas", "so deploys", "so criticos", "mostra so ", "mostrar so ",
            "mute all", "unmute", "quiet mode", "focus mode"
        ]
        return controlPhrases.contains { normalized.contains($0) }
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
