# Veto 2-Way Protocol, generation 5: "no answer is ever in doubt"

Status: design accepted by the orchestrator, implementation on `t3/veto-2way-protocol`.

## 1. The incident (2026-12-14, invented content removed)

| Time (UTC) | Event |
|---|---|
| 21:47 | Agent `opus-minibox-driver` posts a `visual_review` card with `ticker_post_interactive`, then ends its turn. No long-poll, no SSE subscriber, no `callback_url`. |
| 21:48:46 | Tiago presses "Aprovar variante" (A). The response is stored in the board and in the response inbox. |
| 21:48:46 → 22:04:45 | The Radar shows "Não entregue. Local Agent não está ouvindo agora" plus "Copiar para a IA". Tiago believes the answer is lost. |
| 22:04:45 | The agent calls `ticker_inbox` on its own 30-minute fallback schedule. Delivered via `mcp_inbox`. |
| 22:04:52 | Receipt `received`. Answer-to-agent latency: 16 minutes. `average_ack_latency_ms` ≈ 926,000 across all cards. |

## 2. Root cause

### RC1. Nothing pushes an answer to an idle agent by default

`TickerResponseBroker.commitResponse` (`Sources/TickerTool/TickerInteractionModels.swift`) has four delivery routes:

1. resume a long-poll waiter (`ticker_get_response` / `GET /api/interactions/<id>?wait_ms`),
2. broadcast to SSE subscribers (`GET /api/responses/stream`),
3. POST to `callback_url`,
4. `store.wake.autoWake` → `TickerReplyWake.forward` → `t3 thread send` into the agent's T3 thread (`Sources/TickerTool/TickerReplyOrigin.swift`).

Routes 1–3 need the agent to be listening at the exact moment of the answer. An agent between turns is not listening. Route 4 is the only route that reaches an idle agent, and it is **off by default**: `autoWake` returns early unless `UserDefaults.standard.bool(forKey: item.wakeKey)` is true, a per-conversation toggle ("Chamar esta conversa do T3 ao responder") that defaults to `false`. So the protocol depended on the agent remembering to poll. The agent did not, and the answer waited 16 minutes.

### RC2. The UI equates "no live listener" with "not delivered"

`TickerReceiptLine.evaluate` (`Sources/TickerTool/TickerDock.swift`) falls through to `"Não entregue. \(sender) não está ouvindo agora"` whenever `deliveredToAgentAt == nil` and `hasActiveListeners` is false. At that moment the answer was already persisted twice (board + `TickerResponseInboxStore`). The line never says the answer is safe, shows no time, and uses the `.waiting` tone, which does not stand out. The truthful state was "Na fila: guardada, a IA ainda não leu".

### RC3. The receipt model has no time-based escalation

There is no deadline after which the Radar says plainly "ninguém buscou em 60 s" and offers recovery. The recovery buttons ("Encaminhar ao T3", "Copiar para a IA") appear under the same grey line from second 0, so they look like an error, not like a step.

### RC4. Agent replies reopen answered cards

`replyFromAgent` with `resolve=false` always sets `status = .pending`, clears `response`, `deliveredToAgentAt` and `agentReceipt`. An agent that sends a progress note ("recebi, trabalhando") without `resolve` reopens the question. That happened 3 times in the incident. An informational reply must never reopen the question.

### RC5. Instructions make polling the agent's job

`minibox_agent_instructions`, the `minibox-2way` skill and the `next` object returned by `ticker_post_interactive` tell the agent to repeat `ticker_get_response`. Nothing tells an agent that is about to end its turn to leave a listener behind. A protocol that only works when the agent remembers to poll is not acceptable.

## 3. Protocol design (generation 5)

### 3.1 One delivery state per answer, with times

Every human (or agent) answer has exactly one phase, derived by a pure function `TickerDeliveryPhase.evaluate(state, now, listeners)`:

| Phase | Condition | Text (pt-BR) | Tone |
|---|---|---|---|
| `sent` | response stored, < 3 s, no delivery | "Enviado · 21:48:46" | info |
| `queued` | stored, not delivered, < escalation deadline | "Na fila · guardada, a IA ainda não leu · há 12 s" | queued (blue, calm, never red) |
| `waking` | wake sent to the agent's thread | "Chamando a IA no T3 · há 4 s" | queued |
| `unclaimed` | stored, not delivered, ≥ deadline (default 60 s) | "Ninguém buscou há 2 min · sua resposta está guardada" + recovery actions | attention (amber, high contrast) |
| `delivered` | `deliveredToAgentAt` set | "Entregue à IA · 21:48:47 · via T3" | live (green) |
| `received` | agent receipt `received` | "IA confirmou leitura · 21:48:49" | live (green, filled) |
| `completed` | receipt `completed` | "Feito · detail" | done |
| `failed` | receipt `failed` | "Falhou · detail" | failed (red) |

"Não entregue" is removed. Failure wording is used only for a real failure (`failed` receipt, or a persistence error that kept the answer from being stored).

The view is a 5-step track (Enviado → Na fila → Entregue → Recebido → Feito) with the exact time of each step, shared by Mac Radar, Theater and the inline composer.

### 3.2 The agent learns at once: three push routes, all on by default

1. **T3 wake on by default.** When an item has a `t3code` origin owned by a local principal and no live listener exists at commit time, the server sends the wake (`t3 thread send`, identifiers only, approves nothing) immediately. The per-conversation toggle becomes an opt-out ("Não chamar esta conversa"). The wake also retries once when the answer is still undelivered at the escalation deadline.
2. **Listener lease for agents outside T3.** New endpoint `GET /api/inbox/wait?session_id=<id>&wait_ms=<≤55000>` (and MCP tool `ticker_wait`) returns the moment any undelivered reply for that session exists, and stamps delivery `via: "inbox_wait"`. `scripts/minibox-listen.sh --session-id <id>` loops it and exits with the reply JSON on the first reply. A Claude Code agent runs it as a background command before it ends its turn; the harness re-invokes the agent when the command exits. Codex and other CLIs use the same command or the SSE bridge (`scripts/t3-veto-bridge.py --once`).
3. **`next.listen` in every interactive post.** `ticker_post_interactive`, `ticker_ask` timeouts and `ticker_reply` return `next.listen` with the exact command for route 2, and the instructions (generation 5) require an agent that ends its turn with an open card to leave a listener or have a T3 origin.

An agent that has a listener registers it in the broker as a lease (`session_id`, expiry). The Radar shows "IA ouvindo" only while a lease, waiter, SSE subscriber or callback exists.

### 3.3 Escalation when no one listens

At `unclaimed` (default 60 s without delivery) the Radar shows, in the attention tone:

- "Chamar a IA no T3" (wake, also offered automatically once),
- "Enviar a outra sessão ativa" (re-route: lists sessions with a live lease or recent heartbeat; the answer is copied as a new inbox entry addressed to that session, with a `rerouted_from` link; the original stays queued),
- "Copiar com contexto" (clipboard text with card headline, question, answer and ids).

The answer stays queued and safe in all cases. Nothing in the UI can delete it.

### 3.4 Agent replies do not reopen answered cards

`ticker_reply` gains `mode`: `ask` (reopen for a follow-up, the old default when `multi_turn` is set), `inform` (append the agent message, keep the human answer, receipt and delivery stamps), `resolve` (close). When `mode` is omitted and `resolve` is false, the server uses `inform` if the latest human response already has a receipt from this agent, otherwise `ask`. Three acknowledgements in a row never reopen the card.

### 3.5 AI ↔ AI

An agent can address a question to another agent session: `ticker_post_interactive` / `ticker_ask` with `to_session_id`. The card is owned by the asker and addressed to the recipient. The recipient sees it in `ticker_inbox` under `questions_for_you` and through its listener (`ticker_wait` returns it), answers with `ticker_answer(interaction_id, action_id, note)`, which runs the same `commitResponse` with `responder = <recipient agent id>`. The asker receives the answer through the same push routes, and the same delivery phases and receipts apply. Tiago sees both sides in the Radar.

### 3.6 Proof

- End-to-end test (`Tests/MiniBoxTests/Veto2WayDeliveryE2ETests.swift`): in-process server on an ephemeral port with a temp data directory. Agent posts, goes idle with only a listener lease (route 2) or a T3 origin (route 1, with a fake `t3` command), human answers, agent receives within the target (p95 < 2 s), receipt is posted, phase reaches `received`. The same test fails on generation-4 code.
- Latency benchmark: 50+ runs, p50/p95 reported.
- Render-compare PNGs of every phase at 3 sizes (before/after), invented content only.
