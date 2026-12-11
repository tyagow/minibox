# MiniBox — Master Roadmap & Product Vision Ledger

> Living ledger capturing Tiago's product vision, shipped releases, active execution, and upcoming milestones so nothing is ever forgotten across sessions.

---

## North Star Vision
**MiniBox = A Provider-Agnostic Human↔AI Mission Control OS on macOS.**
- Calm by default, alive on hover, spatial like **Prism Orbit** (floating translucent glass islands — never heavy opaque boxes).
- **Provider-agnostic 2-way surface:** any AI (Claude Code, Codex, Pi/Qwen local, Gemini, remote laptops over Tailscale Serve, webhooks, scripts) talks to Tiago dynamically and receives decisions, voice/text replies, and closed-loop receipts.
- **Universal Draggable Hover Widget:** MiniBox itself evolves into the sleek draggable floating widget/dock with **auto-hide + hover expansion** and **per-app configurable profiles** (attach any macOS app to custom HUD layouts, widgets, and `pi` folders).

---

## Shipped & Verified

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

## Upcoming Milestones (Captured from Tiago's Vision)

- [ ] **Cross-Machine Agent Wakeup Bridge (Optional Adapter):**
  - First-class adapter presets for `callback_url` (waking local scripts, OpenClaw, tmux panes, or remote Tailscale agents when a 2-way button is clicked while the agent is idle).

### `v2.8.0` — Dynamic AI-Composed Views & Multi-Surface Orchestration
- [ ] Full `HUD_ASSISTANT_ARCHITECTURE.md` Phase 2: Quick Assistant (`⌘5`) spawning/arranging multi-surface Orbit canvases (side-by-side comparison cards, live incident boards, voice-driven layout choreography) persisted as named **Workspaces / Scenes** (`Deep Work`, `Incident War Room`, `Morning Brief`, `Review Flow`).
- [ ] Real-time voice conversational loop on the Spatial Dock (speak → AI updates HUD or replies to an agent → confirms with gentle chime/AudioBrief).
