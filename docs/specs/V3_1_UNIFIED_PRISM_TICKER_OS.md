# MiniBox 3.1 · Decide inside Prism

## Goal and scope

Read an incoming message, ask a private second opinion, review the evidence and explicitly answer the original agent without losing the current Prism conversation. Keep independent desktop operation one click away. Preserve the existing board, receiver, permission boundaries, delivery receipts and CLI workspace policy. No new server, provider, agent credentials, automatic decisions, package dependency or migration of the board.

## Audit of d8a5fe3

| Evidence | Failure in 3.0 | Acceptance |
| --- | --- | --- |
| v3_mapa_ia.png | Two read-only WAF rows say NEEDS DECISION. Repeated severity prose clips mid-word across the grid. Source, channel and age compete with the headline. | Only an open interaction can request action. Show a status pill, a readable two-line title and one short supporting line. Keep technical evidence in detail. |
| v3_inbox_ia.png | The QA card and a critical alert both look actionable. compactPreviewText reads raw details ahead of the compiled summary. Source, Rule and Severity escape. | One deterministic projection for Inbox, compact rows, map and rail. Ignore cached or generated prose for status. Distinguish action and read-only with words as well as color. |
| v3_focus_layer2.png | Focus embeds TickerInboxCardView, leaving a void under three lines. No facts, thread, local conversation or full document. | A scrollable deck with stable navigation, structured facts, collapsible Markdown, original evidence, Enxuto/Completo, observer and live form/receipt. Arrows never consume text editing. |
| Prism and Ticker | The existing Pi handoff opens a draft but cannot display the original form. A global card monitor accepts command-return anywhere in its window. | The same store-backed form must work in both Prism hosts. Chat submission, dictation, selecting an item or staging prose must produce zero broker commits. |

## Ownership and transitions

- Core owns a main-actor observable surface bus, a value snapshot and a view factory protocol. The app binds the registered Ticker and Prism instances. Prism sees counts and opaque UI only. Ticker owns selection, grouping, expiry, observer, validation and dispatch. No store copy or cross-tool import.
- Start docked. Command-T or the pending-count pill toggles the drawer in either host. Closing the drawer keeps the HUD suppressed. Separar switches to detached, removes the drawer and shows the existing HUD. Consolidar hides it, reopens the drawer and reveals Prism without running a prompt. Preserve the last placement across launch. Automatic urgency and profile changes must not create a second HUD while docked.
- Wide hosts reserve a right column. Narrow hosts overlay a trailing drawer so the chat keeps its minimum usable width. The rail shows pending items first, semantic groups, and a distinct empty state. Select by stable UUID. Pop-out uses the existing inspect panel. Resolve against live items and return to list if removed. Keep per-round form state separate.
- Native AppKit drag and resize stay on the existing responder path. No model requests, filesystem discovery, synchronous persistence or modal event loops in drag callbacks. Verify frame pacing on a ProMotion panel separately from logic tests.

## Local second opinion

1. On arrival and selection compute a synchronous PT-BR baseline. Name the request, flag evidence gaps or risk and propose a non-authorizing response. Use a bounded memory cache keyed by the content and exact context, including action, block and conversation changes. Separate different rounds and ignore stale results.
2. Refine in the background with local Qwen only. Use the literal Splash loopback endpoint, no redirects for discovery or completion, no fallback, cookies or external provider. Respect local synthesis preferences. Offline, malformed output or a missing Qwen must leave the baseline usable. Treat incoming text as untrusted evidence. No tool invocation.
3. Show text and on-device dictation in the same conversation. If offline speech recognition is unavailable, explain and keep typing available. The microphone starts by user action only. Stage the suggestion or an answer into the live note, without picking an action. Only an explicit action may commit. Never show a send affordance on one-way data.
4. Pi opens a reviewable draft using the trusted workspace resolver. Include text, full content, visual evidence, blocks, options and thread, excluding transport credentials. The user chooses whether to send. Preserve transport-confirmed Auto-ACK, stream isolation, exact response IDs, owner checks, legal reply transitions and persistence rollback.

## Skills and context

- Scan local skill roots, Prism workspaces and explicitly selected directories off the UI thread. Allow only AGENTS.md, CLAUDE.md and SKILL.md. Skip symlinks and non-regular files. Bound traversal and reads, reject invalid UTF-8, oversize and binary files. Discovery alone never injects anything.
- The Hub and Prism share one library. Add, edit, pin, enable, disable and remove context, persona and policy blocks. Persist user-managed data under minibox.core.contextVault.*. Keep discovered file contents out of preferences.
- The composer and observer show active names and the actual bounded character count with estimated tokens. Remove with one click. Snapshot at submission, preserving existing system context. HTTP, Pi, Claude and Codex use the same system prompt. No injection into background memory jobs or benchmarks.

## Exit criteria

Run ./scripts/ai-verify.sh --fast and all Swift Testing suites with no warnings. Exercise safe discovery and budget boundaries, preference round trips, surface transitions, baseline/refinement/cache, draft-only staging and raw prefix removal. Re-run v3 transport tests unchanged. Release QA must compare the three reference scenes, test both Prism hosts narrow and wide, drag/resize on a 120 Hz screen, disable Splash, deny microphone permission, then test one live multi-turn receipt. Installation, screenshots, review and publishing belong to the release coordinator.

## Concrete limits and failure behavior

| Boundary | Contract |
| --- | --- |
| Discovery | Up to 64 workspace roots, direct files only. Up to 32 library roots, 2,048 entries per root, depth 5, 256 results. Reject hard links, symlink components, non-regular descriptors, embedded NUL, invalid UTF-8 and files over 65,536 bytes. Read at most one extra byte on an already-open descriptor. |
| Selection | Pinned entries first, then title. Activation is explicit. File activation lasts for the session. Custom activation and pins persist. Count headers and separators inside the 12,000-character budget. Display partial-selection warning. One estimated token per four characters. |
| Cache | SHA-256 over the card evidence, category and interaction identity plus a digest of the selected context. 128 in-memory briefs, one running refinement and at most 32 waiting. The newest pending work runs first. Overflow keeps the deterministic preview available. A later selection can request refinement again. |
| Inference | Only a Qwen model advertised by Splash at http://127.0.0.1:8000/v1. No redirected discovery or completion. A model error cannot trigger fallback. Long evidence uses 12,000 leading and 4,000 trailing characters in the observer. Prism receives the full visible payload as an editable draft. |
| Placement | Persist minibox.core.tickerDetached. The collapsed drawer is transient. Rail width is 350–430 points, capped by host width. Below the split threshold it overlays the host with a dismissible scrim. Honor previously saved Focus frames. The fresh Focus default is 560 × 720 points. |
| Decision | Only an open, unexpired interaction with actions can stage. Revalidate the content hash against the live item. The embedded form has no window-wide commit monitor. A thread change resets the previous draft. The response broker alone validates and persists an action. |

## Acceptance scenarios for release

| Setup | Exercise | Required result |
| --- | --- | --- |
| Fresh placement, pending card and two alerts for one IP | Open both hosts, collapse and expand, detach, then dock with an unsent Prism prompt | One pending badge, one shared-IP group, unchanged prompt, zero automatic submissions. The HUD disappears on dock. |
| A pending card with a thread, text block and Markdown plan | Open Focus, inspect facts, collapse sections, dictate a question, stage the reply, change items with arrows | A caret moves inside text. Outside editing the arrows change cards. Other cards never inherit the note. |
| One-way card labelled NEEDS DECISION | Open Inbox, Mapa, Focus and Prism, then pop out the detail | Zero action buttons for that alert. Original logs remain inspectable. |
| Splash stopped or returning non-JSON | Select a sensitive card and ask a question | Immediate preview still renders. The question reports local unavailability. No cloud or CLI attempt. |
| New agent round after a staged reply | Reopen, commit once, simulate a failed send then deliver and retry the old receipt | No reuse of the prior draft. No speculative delivery. Only the exact response ID transitions. A persistence failure restores the prior state. |
| Long active skill and another block | Compare chips with outbound system context using synthetic data, then remove the skill | Budget never exceeds 12,000. Selected content appears exactly once in the system input. Removed content disappears on the next explicit turn. |
| ProMotion display | Drag and resize each mode for ten seconds in Instruments while receiving events | Record actual frame intervals, dropped frames and main-thread stalls. Target one refresh every 8.33 ms at 120 Hz. Passing geometry tests alone does not establish frame pacing. |
