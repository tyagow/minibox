import Foundation
import MiniBoxCore

public enum TickerProtocolContract {
    static let originInstructions = """
    Include origin on posts and asks. T3 Code clients use {app:"t3code",environment_id,thread_id} with the actual IDs.
    Other clients use {app,url} with an HTTPS link without credentials, query or fragment.
    Keep a stable session_id for the same local agent on every call, including ticker_inbox.
    A wake requests collection of one response_id. It grants no approval. Confirm only after reading the reply.
    """

    public static let initializeInstructions = """
    \(originInstructions)
    \(MiniBoxCapabilityRegistry.listenerRule)
    Read minibox_agent_instructions for standing rules (protocol generation \(MiniBoxCapabilityRegistry.currentGeneration)). \(MiniBoxCapabilityRegistry.discoveryRuleLine) \(MiniBoxCapabilityRegistry.postingRule) \(MiniBoxCapabilityRegistry.replyRule)
    Rich-Context Rule: keep text as a short human headline and ALWAYS dump full, un-abbreviated context in full_content (entities, metrics, tables, diffs, logs, risks, verification, rollback) on BOTH ticker_post updates and 2-way decisions — MiniBox's private AI reads everything before the human does and decides what reaches them, so say what changed, what it costs and what you need. Your own priority does not decide. Never send bare 1-liners with empty full_content. Decision Sheets: when asking Tiago for 1–12 structured decisions (plans, tradeoffs, approvals), NEVER send a passive card that only offers "Enviar dúvida" or asks him to confirm on an external webpage — use template="decision_sheet" + decision_sheet: { items: [{ id, title, recommendation, meaning?, if_accept?, if_opposite?, stakes: "normal"|"high", evidence? }] } and read structured decision_answers (accept | opposite | change + note) back in TickerUserResponse. \(MiniBoxCapabilityRegistry.convertedDecisionsRule) Visual Mocks: Radar natively renders offline sandboxed HTML, SVG, and PNG/JPEG/WebP UI mocks inside the card via template="visual_review" + visual_mock (1-4 A/B/C/D variants) and returns selected_variant_id + numbered visual_pins (#1, #2, #3). Use ticker_ask to post and wait, or ticker_post_interactive to return immediately. Set multi_turn for follow-up decisions. On timeout, follow next.listen or use ticker_wait. Check ticker_inbox at session start and before ending a turn. For each human response call ticker_update with id=item_id, response_id and agent_receipt_phase=received, then completed or failed with a truthful result. Use ticker_reply with response_id to continue a thread. Delivery alone confirms no action. Never fake execution.
    """

    // Use the same port-specific bytes as the installer and its on-disk hash.
    public static let skillMarkdown = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown()

    public static func skillMarkdown(serverPort: Int) -> String {
        MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(serverPort: serverPort)
    }

    enum Tool {
        static let instructions = "Read live standing rules, the minibox-2way skill, templates and available tools before posting."
        static let post = "Send an update with a short headline in text and rich, un-abbreviated evidence/context (metrics, entities, logs, tables) in full_content — MiniBox's local AI distills it into Layer-1/Layer-2 visuals. Use dedupe_key to refresh, or ticker_ask for a 2-way decision."
        static let interactive = "Ask without waiting. Put a short headline in text and dump full context/evidence (options, diff, risks, checks, rollback) in full_content. For 1–12 structured decisions use template='decision_sheet' + decision_sheet (returns decision_answers). Supports native offline HTML/SVG/PNG UI mock review via template='visual_review' + visual_mock (returns selected_variant_id & visual_pins). Save interaction_id and use next.listen or a t3code origin before going idle. Recover replies in ticker_inbox."
        static let ask = "Ask and wait up to 25 seconds (15 by default). Put a short headline in text and dump full context/evidence (options, diff, risks, checks, rollback) in full_content. For 1–12 structured decisions use template='decision_sheet' + decision_sheet (returns decision_answers). Supports native offline HTML/SVG/PNG UI mock review via template='visual_review' + visual_mock (returns selected_variant_id & visual_pins). On timeout follow next without reposting."
        static let poll = "Poll your interaction for up to 25000 ms. Acknowledge the returned response_id with ticker_update."
        static let answer = "Answer a question addressed to your local session_id using interaction_id, question_revision, action_id and an optional note."
        static let wait = "Wait up to 55000 ms for new replies, unreceipted retries after 30 seconds, questions_for_you or expired_questions. Reuse your session_id."
        static let inbox = "Recover unacknowledged replies, oldest first, and open questions_for_you. Reading leaves them pending. Use include_acknowledged for history and since for pagination."
        static let reply = "Supply the current response_id and message. Use mode=ask to reopen, inform for progress or resolve to close. Without mode, actions, input or a request for context imply ask. Only a received receipt implies inform. resolve=true also closes."
        static let update = "Edit an item or confirm a human response. Supply id, response_id and agent_receipt_phase received, then completed or failed with agent_receipt_detail."
        static let cancel = "Withdraw an open question when you no longer need an answer."
        static let templates = "Choose a card template or save and delete custom templates."
        static let heartbeat = "Report liveness. Keys are optional. To register or recover a lost key while idle, omit session_key and send request_session_key=true with the same session_id. If blocked, ask Tiago to reset the session in Veto (Ajustes → Agentes → Sessões das IAs)."
        static let list = "Inspect the visible board. Use ticker_inbox for durable replies."
        static let dismiss = "Remove a single board item by id or dedupe_key."
        static let clear = "Clear eligible board items. Human replies remain in ticker_inbox."
        static let channels = "Find an existing channel for your update."
        static let subscribe = "Subscribe the board to a feed for recurring updates."
        static let visible = "Show or hide the floating Veto Radar window when requested."
        static let layout = "Adjust the HUD layout when requested."
        static let status = "Check HUD state and board activity before changing settings."
    }

    static func acceptsContext(tool: String, arguments: [String: Any], headline: String) -> Bool {
        guard let content = TickerInteractionRuntime.nonEmptyString(arguments["full_content"]) else {
            let payload = ["details", "raw_dump", "actions", "blocks", "input", "decision_sheet", "decisionSheet",
                           "visual", "visual_mock", "requires_evidence", "url"]
            return tool == "ticker_post" && arguments["template"] as? String == "progress"
                && headline.count <= 90 && !headline.contains(where: \.isNewline)
                && !payload.contains { arguments[$0] != nil }
        }
        func length(_ value: String) -> Int { value.split(whereSeparator: \.isWhitespace).joined(separator: " ").count }
        return length(content) >= max(280, length(headline) + 80) && !isInsufficientEvidence(content)
    }

    static let evidenceGuidance = """
    Retry with evidence in full_content. Replace each bracketed field with the actual details.
    "full_content": "Change or options [details and diff]. Risks [impact and rollback]. Verification [checks and results]."
    """

    static func isDecision(_ template: String?) -> Bool {
        template?.lowercased() == "decision" || template?.lowercased() == "diff_review"
    }

    static func headlineOverflow(_ args: [String: Any]) -> String? {
        guard TickerInteractionRuntime.nonEmptyString(args["full_content"]) == nil,
              TickerInteractionRuntime.nonEmptyString(args["raw_dump"]) == nil,
              let text = TickerInteractionRuntime.nonEmptyString(args["text"]), text.count > 320 else { return nil }
        return text
    }

    static func isInsufficientEvidence(_ content: String?) -> Bool {
        let compact = (TickerItem.sanitizeFullContent(content) ?? "").lowercased().filter { !$0.isWhitespace }
        return compact.count < 24 || compact.range(
            of: #"^(?:todo|placeholder|option\d+|[.\-_*…])+$"#, options: .regularExpression
        ) != nil
    }

    /// Refusing is always safe to offer as a quick answer. Any other destructive action needs the full card.
    static func isRisky(_ action: TickerCardAction) -> Bool {
        action.style == .destructive && !["reject", "deny", "cancel", "decline"].contains(action.id.lowercased())
    }

    static func requiresEvidence(for item: TickerItem) -> Bool {
        guard let interaction = item.interaction else { return false }
        if interaction.requiresEvidence { return true }
        let template = interaction.templateID?.lowercased()
        if template == "approval" || isDecision(template) { return true }
        return interaction.actions.contains { action in
            let id = action.id.lowercased()
            let label = action.label.lowercased()
            if id.hasPrefix("approve_") || label.hasPrefix("approve ") || label.hasPrefix("aprovar ") { return true }
            if id == "approve", item.fullContent != nil { return true }
            return isRisky(action)
        }
    }

    static func requiresEvidence(_ args: [String: Any], actions: [TickerCardAction]) -> Bool {
        let template = TickerInteractionRuntime.nonEmptyString(args["template"])?.lowercased()
        let rawActions = (args["actions"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        return template == "approval" || isDecision(template)
            || TickerInteractionRuntime.parseBool(args["requires_evidence"]) == true
            || rawActions.contains {
                TickerInteractionRuntime.parseBool($0["requires_evidence"]) == true
                    || ($0["style"] as? String)?.lowercased() == "approval"
            }
            || actions.contains { action in
                let id = action.id.lowercased()
                let label = action.label.lowercased()
                // Bare approve/reject choices are also used for lightweight questions.
                if id.hasPrefix("approve_") || label.hasPrefix("approve ") || label.hasPrefix("aprovar ") { return true }
                if id == "approve", args["full_content"] != nil { return true }
                return isRisky(action)
            }
    }

    static func missingEvidence(_ args: [String: Any], content: String?, actions: [TickerCardAction]) -> Bool {
        guard requiresEvidence(args, actions: actions) else { return false }
        if isDecision(TickerInteractionRuntime.nonEmptyString(args["template"])) {
            return isInsufficientEvidence(args["full_content"] as? String)
        }
        return isInsufficientEvidence(content)
    }

    static func guidance(interactionID: String, itemID: UUID, status: TickerInteractionStatus,
                         responseID: UUID?, phase: String?, multiTurn: Bool, needsContext: Bool = false) -> [String: Any] {
        func step(_ tool: String, _ arguments: [String: Any], _ text: String) -> [String: Any] {
            ["next": ["tool": tool, "arguments": arguments], "guidance": text]
        }
        if status.isOpen {
            return step("ticker_get_response", ["interaction_id": interactionID, "wait_ms": 20000],
                        "Wait for the reply. Before ending your turn, run next.listen in the background or use a t3code origin.")
        }
        guard status == .responded, let responseID, phase == nil || phase == "received" else {
            return ["next": NSNull(), "guidance": "Closed (\(phase ?? status.rawValue)). No further action."]
        }
        if needsContext {
            return step("ticker_reply", ["interaction_id": interactionID, "response_id": responseID.uuidString],
                        "Nothing was approved. He wrote to you: read note (input_text) and answer it. Put the answer itself first in message, in plain words and in his language, and the proof in full_content. If he asked you to do something, do it and say the result. If you still need his decision, use mode=ask and wait. If not, set resolve=true. He can always write again.")
        }
        if phase == "received", multiTurn {
            return step("ticker_reply", ["interaction_id": interactionID, "response_id": responseID.uuidString],
                        "Use mode=inform for progress or mode=ask for a new question. Use mode=resolve after verified completion.")
        }
        return step("ticker_update", ["id": itemID.uuidString, "response_id": responseID.uuidString,
                                      "agent_receipt_phase": phase == nil ? "received" : "completed"],
                    phase == nil ? "Read the decision and explicitly confirm receipt."
                        : "Confirm completion only after verification, or report failed with agent_receipt_detail.")
    }
}
