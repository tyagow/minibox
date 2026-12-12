# MiniBox 4.0 · One surface

## Goal and boundaries

Keep a decision in place as the user moves between the desktop and Prism. The three waves share Core contracts. Installation and release require coordinator sign-off. Leave transport, broker persistence, inference policy, permissions, updater and module boundaries intact.

## Wave 1 · Ownership

MiniBoxApp wires the Core bridge, command routing and Prism reveal. Prism hosts the bridge view and reserves ⌘T. Ticker owns the floating nonactivating panel, native drag and edge handlers, and the same TickerSurfaceView in both hosts. MiniBoxSurfaceState on the main actor owns attachment, expansion, dimensions, selection, editing, pins and saved views. Height through 68 pt means Whisper. Width at least 640 and height above 180 means split. All other sizes use stack, including shallow wide windows.

Remove the five HUD bodies, separate Inspect, Director, widget windows, capsule window and Prism-specific feed. Keep MCP mode names as geometry requests, widget specs as filter presets, and the existing command parser and Undo. Quick Post remains an independent authoring action.

TickerDecisionSession retains the form, focused field and UTF-16 selection outside SwiftUI. Item, interaction, last thread message and SHA-256 evidence bind a draft to one round. Freeze the displayed queue while deciding. New arrivals may update counters only. Recheck the live key and open state before the single UI commit. An Observer draft requires a deliberate action click. Docking never sends a response. Stop voice capture only for the departing host.

## Wave 2 · Personalization and reading

Combine alternatives within a facet and intersect different facets. Count hidden pending decisions against the entire active queue, including muted channels. A single click reveals them without changing the profile. Map legacy decks by stable ID. Offer an eight-second per-app suggestion after explicit geometry, pin or informational mute changes. Only acceptance writes the profile. Undo restores the previous rule and layout. Switching apps must not move an active form.

Checkpoint explicit reads locally by item ID, retaining 300 most recently opened items and bounded excerpts. Compare evidence, severity, thread, incident, text and update time before advancing the checkpoint. First reads show the normal detail. Changed reads show Antes and Agora with access to the complete current source.

## Wave 3 · Connected decisions

MiniBoxApp wires MiniBoxPrismSnippetProvider through Core. Only the titles and visible previews of pinned and recent sessions are selectable. A MiniBoxContextSnapshot holds dated MiniBoxContextReference values. Cards follow current visible evidence. Skills require current, enabled SHA-256 consent. A changed snippet or skill must be selected again. Up to 12 references share a 12,000-byte UTF-8 budget with active context and policy entries. Requests identify the main card as [0] and number the sources. Observer and Co-Pilot use separate conversation keys for each context and serialized loopback Qwen with redirects and provider fallback disabled. Attachments stay out of transport and response fields.

Aguardar… keeps the original interaction pending. Conditions bind to an item, interaction and conversation round under `minibox.ticker.returnConditions`. A new or substantive persisted update from another local card must match the source substring and every populated constraint. Revision markers are whole tokens. Agent results require an explicit result type, agent reply or terminal report. Error clearance requires a positive resolved, completed or no_pending_errors event and no active incident or failure in that source and channel. Reads, delivery ACKs and human replies cannot wake a decision. A match promotes the decision and attaches the live source. Manual return opens the decision and cancellation clears the wait. Neither path responds.

Focused dictation runs on device and suggests an existing action immediately. Local Qwen may refine the wording until the first edit. Only a deliberate click can submit the selected action through TickerDecisionSession after rechecking the live round. The four stages are Salvo, Transporte confirmado, Agente confirmou and Concluído or Falhou. A transport callback only records delivery of the matching response. Owner reports via ticker_update or REST PATCH require the current response_id. Resolving ticker_reply follows the existing state machine. Item and receipt edits persist atomically.

## Acceptance

Exercise the dimension boundaries and urgent arrival during drafting. Transfer a partially selected multi-field answer in both directions, then reject stale rounds and keyboard submission of Observer text. Verify profile save and undo, legacy migration, combined filters, hidden decisions, changed reads and eviction. Require a clean deterministic audit and all Swift tests with zero warnings. Check actual focus, panel motion and appearance on macOS before release.
