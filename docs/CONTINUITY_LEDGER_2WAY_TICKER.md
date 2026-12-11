# Continuity Ledger — MiniBox Ticker Two-Way AI Billboard & Command Center (v2.5.0)

> **Mission:** Transform MiniBox Ticker into a calm, secure, zero-dependency **Two-Way AI Billboard & Command Center over MCP** where any AI (local Claude Code / Codex / Antigravity / proxies, or remote laptops via T3 Code + Tailscale Serve HTTPS) can send declarative dynamic widget cards + action buttons and reliably receive the user's atomic decisions & inputs back.
> **Tracking Rule:** Every item below MUST reach `[x]` and pass `./scripts/ai-verify.sh --release-check` + independent code review before completion.

---

## Locked Architectural Decisions (User-Confirmed)
- **Full Scope ("Fase Total"):** Build complete engine + declarative widgets + templates + 2-way MCP + SSE response stream + War Room/HUD/Calm Radar UI + Tailscale security hardening in one cohesive release (`v2.5.0`).
- **Declarative Native Widgets (Zero Remote JS):** Native SwiftUI widget engine (`TickerWidgetBlock`) extensible over time, 5 built-in named templates, plus user-saved custom templates discoverable by AIs. Keep existing `"Ask Prism"` handoff for heavy Mermaid/HTML deep-dives.
- **No External Relay Server:** Same Mac uses `http://127.0.0.1:4789/mcp`; remote laptops / T3 Code use **Tailscale Serve HTTPS** (or `ssh -R`) pointing to the same loopback endpoint with fail-closed scoped Bearer tokens.
- **MiniBox Guardrails (`minibox.rules.json`):** Zero external SPM deps (R07), `TickerTool` isolated from sibling `*Tool` (R01), `MiniBoxCore` pure (R02), `minibox.ticker.*` defaults namespace (R06), Swift 6 strict concurrency (R08), AppKit `hidesOnDeactivate = false` (APPKIT-002).

---

## Wave 1 — Foundation: Models, Widgets, Templates, Broker & Principals
- [x] `Sources/TickerTool/TickerInteractionModels.swift` created:
  - [x] `TickerWidgetBlock` (`callout`, `key_value`, `code_diff`, `progress`, `checklist`, `choice_group`, `text_input`) with clean flat-JSON `Codable` + `Sendable`.
  - [x] `TickerCardAction`, `TickerActionStyle`, `TickerCardInputSpec`, `TickerInteractionStatus` (`pending`, `viewed`, `responded`, `expired`, `cancelled`), `TickerUserResponse`, `TickerInteractionState`.
  - [x] 5 built-in templates (`approval`, `decision`, `read_ack`, `diff_review`, `progress`) + `TickerTemplateCompiler`.
  - [x] `TickerTemplateStore` (disk persistence + test-isolated root dir + save/list/delete custom templates).
  - [x] `TickerResponseBroker` (atomic first-click commit, idempotent receipt, `pending -> viewed -> responded|expired|cancelled`, bounded async waiters with cancellation cleanup, SSE event fan-out).
  - [x] `TickerPrincipalToken` / `TickerPrincipalStore` (Keychain-backed multi-agent tokens, `.tickerOnly` vs `.fullSuite` scopes, verified provenance identity, backwards-compatible with legacy `mcpBearerToken`).
- [x] `Sources/TickerTool/TickerModels.swift` updated:
  - [x] `TickerItem.interaction: TickerInteractionState?` + `messageType: String?` (backwards-compatible `Codable` + `toDictionary()`).
  - [x] `TickerStore.visibleItems` includes pending interactions in `.breakingAndPinned` (`FOCUS`) filter.
  - [x] `TickerStore.postWithOutcome` preserves committed responses on idempotent upsert & fires `onItemPosted`.
  - [x] `TickerStore` lookup/update helpers (`item(interactionID:)`, `pendingActionItems`, `updateInteraction(interactionID:_:)`), broker notification on dismiss/clear.
  - [x] `TickerConfigStore` persists principal metadata under `minibox.ticker.*` + `strictRemoteAuth`.

## Wave 2A — Protocol, Async MCP, SSE Stream & Tailscale Security
- [x] `Sources/TickerTool/TickerMCPServer.swift` updated:
  - [x] Per-connection active `Task` tracking + `connection.stateUpdateHandler` cancellation on client disconnect + cleanup in `stop()`.
  - [x] Streaming SSE response mode (`Content-Type: text/event-stream`, 20s `: ping` keepalives, live push from `TickerResponseBroker`).
  - [x] Peer loopback detection (`isLoopback`) passed into `TickerHTTPRequest`.
- [x] `Sources/TickerTool/TickerMCPHandler.swift` updated:
  - [x] Fail-closed Bearer auth on non-loopback / remote / required auth (never skips when token is empty!).
  - [x] Strict `Origin` validation (no open wildcard `Access-Control-Allow-Origin: *`).
  - [x] Principal resolution & verified `provenance` binding (caller `source` is display-only, never trusted for badge/ownership).
  - [x] Scoped `.tickerOnly` remote principals blocked from bridged `MiniBoxMCPRegistry` tools.
  - [x] `executeNativeToolAsync` async dispatch path.
  - [x] MCP tools: `ticker_post` (now accepts `visual`, `blocks`, `actions`, `input`, `template`, `expires_in_seconds`, `idempotency_key`), `ticker_post_interactive`, `ticker_get_response(interaction_id, wait_ms)`, `ticker_cancel_interaction(interaction_id)`, `ticker_ask`, `ticker_templates`.
  - [x] REST mirrors: `POST /api/interactions`, `GET /api/interactions/<id>?wait_ms=...`, `POST /api/interactions/<id>/cancel`, `GET/POST /api/templates`, `GET /api/responses/stream` (SSE).
  - [x] `TickerInstructionPackBuilder` & `minibox_agent_instructions` updated with full 2-way MCP contract, templates, and Tailscale Serve instructions.

## Wave 2B — Multi-View HUD Modes, Dynamic Widgets, Mission Control + Inline Prism AI & Tailscale Studio
- [x] `Sources/TickerTool/TickerDynamicCardView.swift` created:
  - [x] Native SwiftUI renderer for all 7 `TickerWidgetBlock` types parameterized by `TickerVisualStyle`.
  - [x] Verified provenance header badge, expiry countdown, status pill, interactive form state (`checklist`, `choice_group`, `text_input`).
  - [x] Native Action Bar with `1`–`9` keyboard shortcuts + `⌘↩` submit, `requiresInput` guard, calm committed receipt state, and 1-click `"Salvar Template"`.
  - [x] **Inline Prism AI Quick-Ask Panel** (`TickerInlinePrismPanel` powered by `MiniBoxCore`'s shared `MiniBoxAI` — zero R01 coupling!) allowing instant Q&A (*"Qual o risco?"*, *"Resume em 2 linhas"*, or custom prompt) directly inside Mission Control / War Room right next to Approve/Reject, plus 1-click full Prism Card & Spatial Stage handoffs.
- [x] `Sources/TickerTool/TickerHUDWindow.swift` updated:
  - [x] **3 Swappable AI Inbox HUD View Modes** (`minibox.ticker.hudViewMode`, 1-click mode toggle on the HUD):
    1. `Billboard Strip` — classic thin scrolling marquee with glowing `ACTION` badge.
    2. `AI Inbox Stack` — floating vertical stack of top live interactive AI cards with 1-click inline action buttons directly on the desktop.
    3. `Calm Pill` — ultra-minimal floating status pill (`🟢 Tudo tranquilo` / `🔴 N ações · M alertas`) that stays completely out of the way until clicked.
  - [x] `TickerItemInspectView` marks `viewed` on open, embeds `TickerDynamicCardView`, dynamically re-measures panel height (`remeasureInspectPanel()`), and keeps `"Ask Prism"` intact.
- [x] `Sources/TickerTool/TickerWarRoomView.swift` updated:
  - [x] Upgraded to **AI Mission Control** with `.needsAction` filter segment + live count badge.
  - [x] `TickerDynamicCardView` + **Inline Prism AI Quick-Ask** integrated directly in detail inspector + Templates Manager popover.
- [x] `Sources/TickerTool/TickerMainView.swift` updated:
  - [x] **Tailscale Serve & Multi-Laptop MCP** setup panel (copyable `tailscale serve` command + remote MCP JSON snippet).
  - [x] **Scoped Agent Tokens (Principals)** CRUD UI (`Ticker Only` / `Full Suite`, copy token once, revoke).
- [x] `Sources/TickerTool/TickerMiniApp.swift` updated:
  - [x] Calm Radar emits dedicated `.urgent` pill for pending Ticker actions opening Mission Control on `Needs Action`.
- [x] **Editable Urgency & Message-Type Rules Engine (`TickerUrgencyRule`, `TickerUrgencyEngine`)**:
  - [x] Persisted editable rules under `minibox.ticker.urgencyRules` (`[TickerUrgencyRule]`) + 1-click **DND / Silenciar** toggle (`minibox.ticker.dndEnabled`) on HUD & Mission Control.
  - [x] Matches incoming messages by `matchKind`: `.priority` (`breaking`/`urgent`/`normal`), `.template` (`approval`/`decision`/`diff_review`/`read_ack`/`progress`/custom), `.channel` (e.g. `deploys`, `finance`), or `.messageType` (custom `type` field on `ticker_post` / `ticker_post_interactive`).
  - [x] Per-rule editable actions: **Sound** (`Off` | `Glass` | `Hero` | `Ping` | `Pop` | `Purr` | `Submarine` | `Tink` | `Basso`) + 1-click **Testar ▶**, **Acordar HUD (`wakeHUD`)**, **Promover pro FOCUS / Calm Radar (`promoteToFocus`)**, and **Enabled toggle**.
  - [x] Smart defaults pre-loaded (`approval`, `breaking`, `urgent`, `decision`, `normal`) + **"+ Nova Regra"** editor directly inside Ticker Studio / Settings (and quick DND + urgency editor shortcut from HUD!).
  - [x] Respects DND, muted channels, and NEVER plays sound in tests/headless (`XCTest` guard).

## Parallel Track — Prism Quick Chat Model/Harness/Effort Switcher & Long-Term Memory
- [x] Per-session persistent `profileOverride: PrismProfile?` on `PrismSessionRecord` & `PrismCardSession` (backwards-compatible `Codable`, zero visual reset, zero lost history/memory on switch).
- [x] Clickable on-the-fly **Model / Harness / Effort** switcher popover (`PrismModelSwitcherPopover` + `⌘M` shortcut) directly in the Prism command bar (all `MiniBoxAIBackend` harnesses, live `MiniBoxModelCatalog` + custom model input, `Off/Low/Med/High/xHigh` effort pills, per-chat instant apply + optional promote to default).
- [x] Long-term per-chat history & memory robustness: 8-turn cross-harness context window (HTTP + CLI), `PrismSessionFilter.chat` filter in History rail, `maxIndexedSessions = 500`, automatic silent background memory distillation every 3 completed turns.
- [x] Unit tests in `Tests/MiniBoxTests/PrismQuickChatMemoryTests.swift`.

## Architecture Track — Quick Assistant & Dynamic Multi-Surface HUD Director
- [x] `docs/HUD_ASSISTANT_ARCHITECTURE.md` structured by dedicated subagent connecting Quick Assistant mode (Prism / Mission Control) → dynamic Ticker HUD layout composition, channel/type view routing, and context-aware presets.

## Wave 3 — Tests, Independent Review & Production Deploy
- [x] `Tests/MiniBoxTests/TickerTwoWayInteractionTests.swift` created and green (widgets Codable, 5 templates + custom store, atomic state machine, async waiter wake/timeout/cancel, SSE fan-out, MCP JSON-RPC & REST end-to-end, fail-closed auth & Origin & scope security, plus Pass-2/Pass-3 regressions).
- [x] Independent read-only review passes by **GPT-6.2 Sol** (`codex / gpt-6.2-sol`) completed → **GO** (all 6 P0 + 7 P1 + Pass 2–5 edge cases fixed and verified).
- [x] `VERSION` bumped to `2.5.0` and `CHANGELOG.md` updated.
- [x] `./scripts/ai-verify.sh --release-check` → **`AI_VERIFY=PASS`** (L0 100 Swift files + 163/163 unit tests + signed Release `.app` + live `--smoke-check` `startupMs: 143`).
- [x] Installed to `/Applications/MiniBox.app`, relaunched cleanly, committed, and pushed to `origin/main`.
