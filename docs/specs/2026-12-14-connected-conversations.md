# Connected conversations in Veto · 14 December 2026

## Goal and acceptance

A person who answers Norte can see where that answer is, forward it when the agent is asleep, and return to the same private conversation from a card, a later session or a paired iPhone. The private assistant can find earlier decisions and open questions across that agent's cards. A second Mac can enroll without anyone pasting a permanent password. Acceptance uses invented data, isolated directories, a fresh store, transport acknowledgements, a failed transport, an in-memory secret store and offscreen SwiftUI renders.

## What stays untouched

No changes to deployment, third-party packages, other tools, the visual system, existing remote-stream approval rules or the owner's running services. No unattended approval, polling daemon, public relay, exporting private notes to agents, reading T3 credentials or promises of exactly-once execution across two processes. Conversations already lost from RAM cannot be recovered.

## Delivery

The inbox remains the durable handoff. Preserve response IDs and the principal that owns them. A human submission records a sent turn. A successful HTTP/SSE write or same-origin callback records delivery. Only an explicit received receipt or a correlated follow-up establishes agent acknowledgment. Record completed or failed only on a terminal report. Do not infer any of these from a heartbeat, a copy, a process exit, or an opened URL. Show event times and a specific undelivered state with a forward control. Late receipts belong to their response, including after archive and a new turn.

[T3 external access](https://github.com/pingdotgg/t3code/blob/cbbafdc59cb278ec7524739c5f649c1ef6f4c0f8/docs/user/outside-agents.md) documents authorized MCP and a host CLI. [The send tool](https://github.com/pingdotgg/t3code/blob/cbbafdc59cb278ec7524739c5f649c1ef6f4c0f8/apps/server/src/mcp/toolkits/orchestrator/tools.ts#L291-L305) starts an idle thread. [The contract](https://github.com/pingdotgg/t3code/blob/cbbafdc59cb278ec7524739c5f649c1ef6f4c0f8/packages/contracts/src/orchestratorMcp.ts#L619-L651) distinguishes queued and started from read. [The host CLI](https://github.com/pingdotgg/t3code/blob/cbbafdc59cb278ec7524739c5f649c1ef6f4c0f8/apps/server/src/cli/thread.ts#L1160-L1218) authenticates itself and queues a message unless a question is pending.

Accept origin on plain posts and questions. For T3 use app, environment_id, thread_id. Only wake locally after the operator enables the specific agent and destination. Check the exact host thread with zero messages and refuse pending questions. Pass a fixed inbox notice and correlation identifiers to t3 thread send via stdin, without a shell, private notes or decisions. Verify the result's thread, delivery and message ID. A queued wake is its own event. The preflight and send cannot be atomic with T3. Keep manual retry and copy/open via the T3 deep link for other environments and absent CLIs. Generic app and HTTPS URL are user-opened links only. Existing validated callback_url is the push transport for other agents. Never POST to a self-asserted arbitrary URL. Avoid duplicate wakes for active waiters or already delivered turns.

## One local index

The existing atomic JSON board and inbox remain the compatibility and recovery records. Place a system SQLite database beside each board. On first use back up existing JSON atomically, import live, archived and inbox history into a temporary database in one transaction, close and rename it. Stable event keys plus incremental reconciliation allow repeated startup and recovery after interrupted writes. Preserve full posted evidence, human and agent turns and separate per-response receipts beyond the board and thread caps. Append private turns at creation. Order by event time and insertion sequence. Index card, agent and time, with SQLite FTS5 for content. Bound retrieval, include recent and outstanding items and show sources. Age and payload budgets prune oldest inactive conversations first. Protect open questions and unacknowledged decisions. Explain the limits in settings.

Group by principal plus normalized agent identity on shared sessions or machines. Treat source labels as display data, never as authorization. The agent space is a private notebook with its own turns. Only private inference via the existing reader may use retrieved history. On-card cloud choice is explicit and single-use, with no automatic cloud fallback. A remote agent cannot fetch the notebook or private chat over MCP. The separate mobile operator transport serves the timeline to paired devices and accepts private turns from write-enabled devices. A history update must invalidate cached mobile evidence without changing its proof digest.

## Other Macs

A single-use random challenge lives only in memory, expires in five minutes and is bound to the chosen Tailscale host. Exchange through the loopback HTTPS proxy on port 14789. Scope the new principal to Radar. Store credentials in Keychain, fail closed on storage failure and return the secret once with no-store. The copied setup uses the host URL, reads the short code separately and writes the returned value straight to the other Mac's Keychain. Keep last use and revocation in the existing principal list. Publish the configured endpoint to authenticated agents. Never change local authentication just because a Mac enrolled.

## Small additions

- Cross-card search and opening a matched transcript let the operator verify what the assistant cited, even after a card has left the board.
- Reuse source quiet rules so a frequent sender's history stays searchable without more interruptions.
- Markdown copy gives the owner a portable, explicit handoff. Keep it separate from forwarding a reply, which never includes private exchanges.
- Offer prompts about outstanding requests and decisions. They limit the effort of starting a review without scheduling background inference.

## Compatibility and recovery

- A local client should reuse the same `session_id` and source name across its threads. The first part of the source before `·` identifies the agent within that principal. A paired Mac has a separate principal. Two machines with the same display name cannot silently combine private histories.
- The T3 host must be running and its `t3` command available. The preflight compares the supplied destination with [the link T3 returns](https://github.com/pingdotgg/t3code/blob/cbbafdc59cb278ec7524739c5f649c1ef6f4c0f8/apps/server/src/mcp/McpInvocationContext.ts#L186-L201). An ambiguous failure leaves the inbox intact. A manual retry can repeat a notice, so the receiver must check that exact response ID before acting. Old cards without an origin retain the copy control.
- A newly paired write-enabled iPhone receives `conversation.sync`. Existing grants stay unchanged. Re-pair to enable it. A read-only iPhone sees the shared exchanges only. Local turns wait in protected storage while disconnected and retain their IDs on retry. Unpairing erases phone caches, including unsent turns.
- Default limits are 365 days and 256 MiB of text, adjustable in Radar settings. Active cards, the board archive and any card with an unacknowledged response remain protected. Limits apply at open, on settings changes and periodically on writes. They exclude SQLite overhead, JSON and the migration backups. Each legacy file gets a sibling `.before-history` backup before first import. Only the history database contains the private notebook. Keep it when restoring a board.
