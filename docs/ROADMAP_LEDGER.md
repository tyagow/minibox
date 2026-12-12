# MiniBox — Master Roadmap & Product Vision Ledger

> Living ledger capturing Tiago's product vision, shipped releases, active execution, and upcoming milestones so nothing is ever forgotten across sessions.

---

## North Star Vision
**MiniBox = the AI on your side: it filters what other AIs write, in a mission control that adapts to you.**
- **Measure:** of every 10 items put in front of the user, how many were used. Goal 7, with zero lost decisions.
- Calm by default: three mini-apps (SnapShot, Prism, Ticker), one opaque Obsidian surface, one text scale.
- **Provider-agnostic 2-way surface:** any AI (Claude Code, Codex, Pi/Qwen local, Gemini, remote laptops over Tailscale Serve, webhooks, scripts) talks to Tiago dynamically and receives decisions, voice/text replies, and closed-loop receipts.
- **One window per job:** Prism is the chat; Ticker is one draggable window with two states, Barra and Inbox. No per-app profiles, no hover widget.

---

## Release ledger · 2026-12-11 – 2026-12-12

### `v5.1.0` — Private filter, clean Ticker and clean Prism
- [x] **Safety** — Open decisions and uncollected answers survive clear, expiry and replacement. Receipts state only what happened.
- [x] **Filter** — One `TickerReading` per item (needs you, good to know, noise) with literal quotes, on private models only. Replaces the older summary and brief engines.
- [x] **Ticker** — One window, two states (Barra, Inbox), one opaque Obsidian surface.
- [x] **Prism** — An animated tool dock keeps every mode and tool one click away; the menu keeps only rare window options.
- [x] **Removed** — 3D/Orbit Stage, Digest, Prumo, per-app profiles, War Room, floating widgets, layout assistant, Pulso IA and the older Ticker themes. Entries below describe them as they shipped.

### Next — `v5.2`
- [ ] **Learns from use** — Adapt the filter from “Trazer de volta”, archive and answers, with every learned rule visible and removable.
- [ ] **Rules by voice** — Say what to hide or show, and see the rule before it applies.
- [ ] **Hub language** — Translate the remaining English labels in the Prism tab of the Hub.

### `v5.0.1` — Six P0 fixes
- [x] **Connectivity** — Emit only `NSAllowsArbitraryLoads` and report an App Transport Security block as its own error.
- [x] **Prism** — One new-chat action, no automatic clipboard send, questions saved at submit, and no running state left after a cancel or a chat switch.
- [x] **Ticker** — Forward questions to Prism while an item is open, respect `autoSwitchTickerLayout == false`, and remove “Segure Espaço” with its dead helpers.
- [x] **Live check** — Confirmed live HTTP 200 directly from M5 Max Flash 125B in signed `/Applications/MiniBox.app` (`TTFT 541ms · 147 tok/s`, zero `-1022` ATS errors).

### `v5.0.0` — Prumo, Desfazer o Tempo and M5 Max smart routing
- [x] **Prumo** — Measure WCAG contrast and size from real pixels, refuse rules that already pass (anti-hallucination gate), and verify the window again automatically.
- [x] **Desfazer o Tempo** — Hold Space to compare each card with its previous state, keyed by `(streamID, dedupeKey)`. Separate local agents by session ID and remove dead Ticker synthesis code.
- [x] **M5 Max Flash 125B smart routing** — No thinking for Ticker JSON, `low` for Co-Pilot and everyday Prism routes, `xhigh` for the agent tier. Fall back to local M4 Splash before any cloud provider, and never send Ticker evidence to the cloud.
- [x] **Obsidian Style Guide** — Rule R18 (`UI-CONTRAST-001`) with WCAG action tokens and an automated audit check.
- [ ] **Routing follow-ups** — Add a button for the Flash preset in Prism settings. Let AudioBrief use `low` effort (it currently asks for no thinking). Show which machine answered in Ticker, where the label still says “Qwen local”.

### `v4.5.0` — Prism Artifact Studio
- [x] Browse conversation artifacts in a resizable preview and source pane inside Prism, alongside the existing Ticker dock.
- [x] Show transient provider reasoning, elapsed time and reported decode speed.
- [x] Add keyboard slash commands, starter cards and per-answer actions for diagrams, Orbit, AudioBrief, Ticker and Markdown copy.

### `v4.4.0` — Two-way enforcement, Ticker and Prism visuals, M5 Max connectivity
- [x] **M5 Max** — Adjust App Transport Security for Tailscale and retry cold starts.
- [x] **Prism** — Render Mermaid diagrams inline and support Obsidian-style tables.
- [x] **Ticker HUD** — Show visible quick filters and three layers for headlines, visual summaries and source evidence.
- [x] **Two-way protocol** — Require evidence for decisions and diff reviews, split long headlines, surface unacknowledged replies per agent, and expose enforcement counters over MCP and REST.

### `v4.3.1` — Ticker archive and two-way agent onboarding
- [x] **Ticker HUD** — Persistent archive, group triage, restore and undo, plus keyboard navigation and archiving.
- [x] **Agent setup** — Hub connection flow with file confirmation, automatic Codex and Cursor MCP setup, missing-skill prompt in AI Agents and runtime-specific storage labels.
- [x] **HTTP fallback** — Bilingual skill triggers and a real localhost test covering evidence, simulated approval with a note, inbox recovery and both agent receipts.

### `v4.3.0` — Flagship Obsidian Redesign, Zero-Password Local Secrets, Command-Center Menu Bar & Splash Recovery
- [x] **W1 (Zero-Password Reinstalls):** `MiniBoxProtectedSecretStore` (`0700`/`0600` atomic symlink-safe store) with seamless one-time Keychain migration for self-signed builds + `setup-signing.sh` System Trust (`-d`) verification.
- [x] **W2 (Flagship Ticker Visual Redesign):** Obsidian tonal layering, clean queue rows, pinned frosted bottom **Action Dock** verified pixel-identical across scrolling at 1.0× and 1.44×/XL, `⌘⇧F` / header double-click Maximize, smarter Split auto-wake.
- [x] **W3 (Command-Center Menu Bar & Voice Intents):** 1-click Ticker presets, Maximize, live pending badge, and async Splash Fast/Deep toggle in Menu Bar + PT-BR/EN voice/text intents wired in `AppRegistration`.
- [x] **W4 (Splash Recovery, `⌘M` Recents & Orbit Ergonomics):** Live Splash swap progress & 1-click start recovery, persisted last-3 Recent models in `⌘M`, Orbit `V`/`C`/`R`/`Space` shortcuts, and 1-click **Enviar pro Ticker**.

### `v4.2.0` — Shipped · `7257be2`
- [x] **Track A (Hub & Navigation):** Command Palette 2.0 (uncapped results, stable ID selection, contextual preview), actionable Calm Radar + sidebar attention badges, Hover OS live simulator, separated Agent Connect diagnostics, adaptive Settings at 1.44× / XL.
- [x] **Track B (Ticker 2-Way OS):** 42pt slim header (+102pt vertical space), 1-click Maximize (`⤢`), scale-aware Inbox/Split sizes, intelligent dump clustering, interactive charts / copyable tables / local Mermaid flowcharts inside 2-Way cards, realistic Design Studio preview.
- [x] **Track C (Prism, Orbit & AudioBrief):** Orbit multi-card reasoning (Compare / Find Relationships / Visualize Together), dual side-by-side visual canvases, per-block code copy & coalesced streaming, live AudioBrief HUD voice/speed switching.
- [x] **Track D (SnapShot & Digest):** Local Vision OCR → Ticker editable handoff, Pinned Image Prism/Ticker actions & full-resolution export, source-linked Digest executive briefings, keyboard-first triage (`J/K/E/Return/P/L`).

### `v4.1.1` — Shipped · `ed10d51`
- [x] Floating Ticker HUD presets (`Pílula · Barra · Inbox · Split`), direct auto-wake on incoming 2-Way decisions, compact-frame & Prism-dock restoration, adaptive Layer-2 Decision Studio UI, and all 6 Opus 5.5 UX disconnection fixes.

### `v4.1.0` — Shipped · `cc5e0c9`
- [x] Universal window dragging with MiniBoxWindowDragKit and automated Rule R11 (`APPKIT-004`).
- [x] Confirmed atomic Codex and Cursor registration, Claude Code command and Tailscale pairing.
- [x] Live authenticated handshake, inbox and listener diagnostics, five-layer Studio packs and copyable saved replies.
- [x] Terminal CLI for health, verification, updates, questions and inbox retrieval.
- Signing, installation and publication remain with the release coordinator.

### `v4.0.2` — Shipped · `e62d1ba`
- [x] Scale-aware popovers, model selection across local and cloud providers, and Splash tier comparison.

### `v4.0.1` — Shipped · `e900132`
- [x] Native Prism, Juntos and Ticker layouts, pane visibility shortcuts and preserved drafts.

### `v4.0.0` — Shipped · `6ae8398`

[Unified surface specification](specs/V4_0_UNIFIED_MINIBOX_SURFACE.md)

- [x] Share the docked and floating decision session, expose saved views and compare changed reads.
- [x] Attach local evidence, defer decisions until an exact match and prepare dictated replies for review.
- [x] Separate transport confirmation from owner-reported processing and outcomes.
- [x] Fluid sizing and typography, five-layer agent protocol, skill installer and dual-tier Splash switching.

### `v3.1.0` — Shipped · `d4dcb4c`

[Unified Prism and Ticker specification](specs/V3_1_UNIFIED_PRISM_TICKER_OS.md)

- [x] Core bridge and native Ticker rail for both Prism hosts, detachable HUD and individual detail windows.
- [x] Local observer, microphone opt-in, staged replies and Skills & Contexto library.
- [x] Shared Focus deck, semantic alert labels and original v3 receipt path.

## Shipped & Verified

### `v2.10.0` – `v2.10.1` — `TickerSurfaceEngine`, Movable Obsidian Director, Living Capsule Drag & `⌥⇧⌘T` (`6ecb1c9`, `bfa25ae`)
- [x] **Unified `TickerSurfaceEngine` (`TickerSurfaceEngine.swift`)**: declarative `TickerHUDViewSpec`, pure `TickerSurfaceGeometry` clamping/resize math, non-blocking 5-edge `TickerSurfaceResizeHandle`, zero modal `nextEvent` loops, smart 120Hz panel drag on `Strip` and `Calm Pill`.
- [x] **Movable & Resizable Obsidian HUD Director (`740×580` → `1120×860`)**: unified-compact window with 3 calm tabs (`Visualizações`, `Widgets & Filtros`, `Urgência & Sons`).
- [x] **Living Capsule 120Hz Drag & Per-App Ergonomics**: 30pt draggable header bar, 6-dot grip + app icon pill, 170ms hover-intent delay, drag-locked hover across all monitors.
- [x] **Browser-Safe Ticker Hotkey**: moved from `⌘⇧T` to `⌥⇧⌘T` so Chrome/browser Reopen Closed Tab works cleanly.

### `v2.9.0` – `v2.9.2` — Prism Quick Chat Obsidian Zen Redesign & Ticker Deadlock Fixes (`9380997`, `a8869a8`, `e2844f2`)
- [x] Prism Quick Chat 42pt unified-compact `.darkAqua` header, tactile shortcut pills, zero-collision side-aligned tooltips, centered empty canvas, multiline 1..6-line obsidian composer, 20Hz RMS waveform.
- [x] Fixed Ticker HUD `Calm Pill` + Living Capsule show deadlock and direct 1-click mode switcher.

### `v2.8.0` — MiniBox Living Capsule (Unified Voice + 2-Way Decision + Command Ribbon)
- [x] **4-State Dynamic-Island Obsidian Glass Capsule** (`MiniBoxUniversalWidgetWindow.swift`): Calm Whisper (30pt), Live Decision Pill (36pt with 1-click inline 2-way commit), Unified Command & Decision Ribbon (452pt with Prism Orbit glass & whisper monochrome chrome), and real-time 20Hz RMS Canvas Voice Waveform (`MiniBoxVoiceDictation.swift`).
- [x] **Single-Brain Intent Router** (`MiniBoxCapsuleIntentRouter.swift`): routes one voice/text utterance across (A) 2-way card reply with mandatory inline confirmation, (B) explicit Ticker HUD/DND controls with 1-click inline Undo, and (C) Prism Quick Chat / Live Web Search / `⚡ Pi`.
- [x] **Single-Surface Coexistence & Live Visual QA**: Living Capsule owns `.calmPill` (zero duplicate pills), filters macOS system daemons (`loginwindow`, `Spotlight`, etc.), visually inspected & polished from real live screenshots.

### `v2.7.0` — MiniBox Universal Draggable Hover Widget + Per-App Context OS
- [x] **Pure `MiniBoxCore` App Context Engine (`Sources/MiniBoxCore/MiniBoxAppContextEngine.swift`)**:
  - Live `NSWorkspace.didActivateApplicationNotification` tracking ignoring MiniBox self-activation (`lastExternalBundleID` / `lastExternalAppName`), exact bundle-ID precedence over same-name apps (honoring disabled exact bundle IDs), decoupled multi-observer bus (Rule R01/R02), `minibox.appContext.*` scoped persistence (Rule R06).
  - Editable starter presets (`Cursor`, `Xcode`, `Google Chrome`, `Slack`, `zoom.us`, `Terminal`) + live running app discovery + `/Applications` scan + Finder `.app` picker (`NSOpenPanel`) for **any macOS app** (re-picking an existing app preserves its saved rules).
- [x] **MiniBox Universal Draggable Hover Widget (`Sources/MiniBoxApp/MiniBoxUniversalWidgetWindow.swift`)**:
  - Non-activating Orbit Glass floating pill (`NSPanel`, `hidesOnDeactivate = false`, zero Space switching, 120Hz non-blocking AppKit drag across all monitors, persisted origin, zero horizontal/vertical drift near screen edges/midpoint).
  - Auto-Hide + smart edge-aware hover bloom showing live Calm Radar signals, active app's linked `⚡ Pi` workspace + quick prompt draft, 1-click mini-app launchpad (`Ticker`, `⚡ Pi`, `SnapShot`, `Digest`), `📌` Pin, and 1-click `⚙ Configurar`.
- [x] **Per-App Hover OS Studio (`Sources/MiniBoxApp/MiniBoxAppProfilesView.swift`)**:
  - Integrated into Hub Sidebar (`Workspace OS → Hover & Apps`), Menu Bar, and `⌘⇧K` Command Palette.
  - Full per-app rules: Ticker HUD behavior (`keep` / `inboxStack` / `calmPill` / `strip` / `autoHide` / `hidden`), Automatic DND with persisted baseline save/restore across restarts while preserving manual overrides, live per-app `focusChannels` HUD filtering, Universal Widget per-app visibility, `⚡ Pi` project folder binding, and quick hover prompt.
- [x] **Decoupled Ticker & Prism Integrations (`TickerMiniApp` + `PrismMiniApp` + `PrismFloatingCard`)**:
  - `TickerMiniApp` recovers persisted override baseline on launch, applies initial app context, enforces `.hidden` suppression across MCP/REST/local posts, and wires live `focusChannels` into `TickerStore.visibleItems`.
  - `PrismMiniApp` automatically binds the active app's `defaultWorkspacePath` on interactive Quick Chat / Hover Widget drafts (never silently escalating Command Palette auto-runs), clears stale workspaces when switching to unprofiled apps, and preserves unsent `commandText` drafts across session switches & back/forward navigation.
- [x] **GPT-6.2 Sol Adversarial Sign-Off (Pass 5 GO) + `AI_VERIFY=PASS` (198/198 tests) + Installed & Pushed.**

### `v2.6.0` — Spatial Orbit Ticker OS, Closed-Loop 2-Way, Voice/Text Director & Versatile Pi Quick Chat (`de3349c`)
- [x] **Front A — Versatile Quick Chat (`pi` Qwen 4 Full Power + Folders `⌘O`)**:
  - [x] `PrismWorkspaceStore` (`minibox.prism.savedProjects`, `minibox.prism.recentFolders`, `minibox.prism.autoPiFullPower`).
  - [x] `PrismWorkspacePopover` (`⌘O`): pick folder (`NSOpenPanel`), pin projects (⭐), navigate subfolders (`cd` / `↑`), symlink-safe + regular-file-guarded `@file` mention insertion.
  - [x] Full Power `pi` CLI (Qwen 4 local) + `claude` + `codex` + `customCLI` running with `cwd = workspaceURL` and full tools enabled, plus read-only folder snapshot for HTTP backends.
  - [x] Safe `⚡ Pi` handoff from Ticker cards (stages prompt for review before executing tools, matches project folder, never occluded by HUD).
- [x] **Front B — Spatial Orbit Ticker OS, Closed-Loop 2-Way & Voice/Text Director**:
  - [x] **Spatial Orbit Glass Islands (`TickerGlassIsland`)**: removed opaque outer box in Inbox mode; floating translucent islands with open desktop air, 36pt single header capsule, calm type scale (`13.5pt`/`11.5pt`), single warm amber decision signal + ice-white primary button, 2-line Pulso IA ribbon, 28pt noise rows, 40pt unified bottom Dock pill.
  - [x] **Live Pulso IA (`TickerAISynthesisStore`)**: strictly local Qwen 4 synthesis (`allowFallback: false`) translating raw technical logs into calm PT-BR human brief, preserving ALL pending decisions with topic groups.
  - [x] **Closed-Loop Two-Way OS**:
    - Post-click `AgentReceipt` (`received` / `completed` / `failed` via `ticker_update`).
    - Live agent presence via `ticker_heartbeat` (`Aguardando você` / `Sinal há Xm`).
    - Safe optional `callback_url` webhook delivery (loopback / Tailscale `*.ts.net` only, redirects blocked — SSRF-safe) to wake idle agents.
    - Safe batch confirmation for canonical `read_ack` cards (rejects custom/destructive actions and interactive form blocks).
    - Native macOS Voice (`🎙️ SFSpeechRecognizer`) + Text HUD Assistant (`TickerHUDAssistantEngine` + `draftReply` + `ticker_set_hud_layout` restricted to `.fullSuite`) + inline voice dictation on 2-way cards.
    - Multi-Widget Floating Deck (`TickerWidgetDeckStore`) with independent per-widget filters and Hover Auto-Hide.
  - [x] **Native Fluidity & Multi-Monitor Polish**:
    - Non-blocking `mouseDown`/`mouseDragged`/`mouseUp` native drag in `TickerHeaderDragNSView` on `.nonactivatingPanel` (zero Space/Desktop switching on click).
    - In-place `requires_input` quick-reply directly on Inbox & Widget action buttons; card body opens comfortable Orbit Glass **Detail Card (`580–640 × 460–520pt`)** respecting manual multi-monitor drag placement.
    - **Auto-Hide on Idle + Hover Expand (`minibox.ticker.autoHideOnIdle`)** for Spatial Inbox and Floating Widgets.
    - Strip polish (`1 AÇÃO` `.fixedSize()`, zero `🔔`/`⏸` overlap).
- [x] **GPT-6.2 Sol Adversarial Sign-Off + `AI_VERIFY=PASS` + Installed & Pushed.**

### `v2.5.0` — Two-Way Ticker Command Center & Prism Quick Chat `⌘M` Switcher (`3b35cbb`)
- [x] Bidirectional MCP & REST protocol (`ticker_post_interactive`, `ticker_get_response`, `ticker_cancel_interaction`, `ticker_ask`, `ticker_templates`, `/api/interactions`, `/api/templates`, `/api/responses/stream` SSE).
- [x] 7 native SwiftUI widgets (`callout`, `key_value`, `code_diff`, `progress`, `checklist`, `choice_group`, `text_input`) + 5 built-in templates + custom template store.
- [x] Tailscale Serve multi-laptop security hardening (Keychain scoped tokens `Ticker Only` / `Full Suite`, fail-closed remote auth, `Host`/`Origin` validation, ownership isolation, SSE revocation on token rotation).
- [x] Editable Urgency & Sound Rules (`TickerUrgencyStore`) + DND.
- [x] Prism Quick Chat `⌘M` on-the-fly Harness/Model/Effort switcher (zero reset, UTF-8 exact-byte credential hydration, 8-turn cross-harness window, 500-session cap, safe auto-distillation).

---

## Shipped — `v3.0.0`: AI-Native Layered Dump OS & Trustworthy 2-Way Relay

> **Core Product Principle (from Tiago's live HUD feedback, 2026-12-11):**
> *"O objetivo do app é sempre reduzir leitura desnecessária e dar somente o que precisa ser feito para o usuário — com arquitetura em LAYERS: IA limpa e traduz ruído/IDs na camada superficial, e no detalhe monta uma UI dinâmica on-the-fly com cache para o contexto completo. E 2-way precisa ser honesto e confiável (saber se o agente realmente pegou a resposta)."*

### Phase 1 — Trustworthy 2-Way Delivery, Multi-Turn Thread & Compact Toggle (`[x]`)
- [x] **Honest 4-Stage Transport-Confirmed Delivery State**:
  - `awaiting_human` → `saved_pending_pickup` (🟡 Salvo localmente · aguardando agente buscar) → `delivered_to_agent` (🔵 Entregue ao agente — **stamped strictly AFTER `NWConnection.send` `.contentProcessed` `sendError == nil` on REST GET, MCP `ticker_get_response`/`ticker_ask`, live SSE frame send, or webhook HTTP 2xx, matching exact `expectedResponseID`**) → `agent_working` / `completed` / `failed` (with turn-bound `response_id` validation on `ticker_update` & REST PATCH).
- [x] **Honest Presence & Persistence Rollback**:
  - Card clearly distinguishes live listener (`🟢 Ouvindo ao vivo` / `Conectado (SSE)` / `Push ativo`) vs `🟡 Assíncrono (salva na fila até o agente buscar)` + 1-click **`Copiar`** fallback; failed disk writes roll back cleanly and surface inline + toast errors.
  - Long-poll revocation closes open waiters immediately and returns `401 Unauthorized` without leaking responses or stamping ACK.
- [x] **Multi-Turn 2-Way Conversation (`ticker_reply` + `thread_messages`)**:
  - `multi_turn: true` on `ticker_post_interactive` / `ticker_ask`, plus MCP tool **`ticker_reply`** and REST `POST /api/interactions/:id/reply` with strict ownership, strict state machine (409 on expired/cancelled/completed/single-turn reopen, `.cancelled` when resolving open card without human response), atomic `fullContent` + state write, SHA-256 `idempotency_key` replay/conflict detection, and message-UUID form reseeding past 40-turn trimming.
- [x] **Universal Compact / Full Toggle (`⚡ Enxuto` ↔ `📄 Completo`)**:
  - Available on every dynamic/interactive card and Layer 2 Generative Detail view.
- [x] **Tests**: `TickerLayered2WayTests.swift` (210/210 suite tests green).

### Phase 2 — Layered MCP Contract (`full_content`) + AI Layer 1 Humanizer & Root-Cause Grouper (`[x]`)
- [x] **2-Layer Payload Contract (`full_content`, 64 KB UTF-8 byte cap)**:
  - Added `full_content` to `TickerItem`, `ticker_post`, `ticker_post_interactive`, `ticker_ask`, `ticker_update`, `ticker_reply`, REST `/api/items`, `PATCH /api/items/:id`, `/api/interactions`, and `TickerRemoteEventPayload` (read-only remote streams keep `full_content` + read-only informational `blocks` while strictly stripping outbound webhooks/actions/inputs and enforcing bidirectional `streamID` isolation).
  - Upgraded `minibox_agent_instructions` to teach agents the Layer 1 headline / Layer 2 `full_content` contract.
- [x] **Layer 1 AI Cleaner & Humanizer with Persistent Disk Cache (`TickerAILayerEngine.swift`)**:
  - Strictly local Qwen (`allowFallback: false`, loopback no-redirect `URLSession` — zero cloud leakage) + 0ms deterministic humanizer stripping `inc_...`, `entity:...`, and snake_case slugs while preserving exact raw entities in Layer 2.
  - `buildSemanticClusters(for:)` correlates dump items by pending decisions → shared IP/PR/entity → operational domain.
  - Serialized disk cache (`~/Library/Application Support/MiniBox/ticker-ai-layer-cache.json`) keyed by SHA-256 `contentHash` (including `category`, status, action/block counts), 16-section Markdown cap, LRU 500 entries, strict 2 MB disk cap.

### Phase 3 — Layer 2: Dynamic Generative UI Detail View with Cache + Inline Co-Pilot (`[x]`)
- [x] **On-the-Fly Generative UI Blueprint (`TickerGenerativeDetailView.swift`)**:
  - Typed archetypes (`.planReview`, `.securityIncident`, `.codeDiff`, `.statusDigest`, `.agentConversation`, `.generalDump`), executive summary, `Key Facts` grid, collapsible Markdown sections, `IA · em cache` badge, `⚡ Enxuto / 📄 Completo`, `Bruto`, and `Regenerar`.
  - **Inline Local Co-Pilot** inside Layer 2 Detail for ANY item (including 1-way Active Defense alerts) backed strictly by local Qwen (`allowFallback: false`).

### Phase 4 — 5 AI-Driven Dump Lenses (`[x]`)
- [x] Evolved HUD modes on `TickerSurfaceEngine`: `Radar` (Strip), `Inbox` (Layer 1 humanized triage + Pulso IA), **`Mapa IA`** (Layer 1.5 dynamic semantic root-cause cluster islands replacing dead empty Kanban columns, with 1-click `Colunas` toggle), `Focus` (Layer 2 decisions/threads), and `Pill` (Calm Whisper).

### Mandatory Quality & Sign-Off Gates (`v3.0.0`)
- [x] **L0–L3 `./scripts/ai-verify.sh --release-check`** passes with 210/210 tests green.
- [x] **GPT-6.2 Sol Adversarial Code & Security Review**: **Pass 5 GO** (all P1/P2 findings closed).
- [x] **Live Visual + Functional Verification**: real screenshots inspected via `read_file` for `Mapa IA`, `Inbox IA`, and Layer 2 Generative Detail.

---

## Upcoming — `v3.1`: Unified Prism ↔ Ticker OS, Always-On Local AI Co-Pilot & Injectable Skills/Context
- [ ] Unified consolidator inside Prism for Ticker (seamless dock/detach) + always-on local AI watching active conversation content + injectable Skills & Context sector (awaiting Tiago's model choice for the deep architecture spec).
- [ ] Chronological `Story` timeline briefing lens + 1-click Audio Brief digest.
