# MiniBox Changelog

All notable user-facing improvements, polish passes, and fixes to MiniBox are recorded here.
Format follows a clean, anti-bloat release log (newest first).

## [Unreleased]

- **Praxis-Grade 2-Way Decision Sheet Contract & Protocol Generation 3 (`template: "decision_sheet"`):**
  - **Multi-Decision Obsidian Surface (`MiniBoxDecisionSheetView`):** Any connected AI can now send `1–12` structured decisions on a single Radar card with per-item recommendation, `if_accept` / `if_opposite` consequences, collapsible evidence, inline `Mudar…` notes, **Lista** and **Uma por vez (Foco)** views, and widescreen 65/35 **Teatro de Decisões (`⌘⇧T`)**.
  - **High-Stakes Safety Rail & Atomic Single-Click Send:** Normal-stakes items pre-select the AI's recommendation for 10-second triage, while `stakes: "high"` items (budget, limits, prod deploys) NEVER pre-select automatically and block submission until explicitly answered; one single primary **`Enviar N respostas`** button returns structured `decision_answers` (`{ "D1": { "choice": "accept|opposite|change", "note": "..." } }`) over MCP, REST, and same-origin remote streams.
  - **Self-Adapting Passive-Decision Contract Guard & Protocol Gen 3:** Bumped `MiniBoxCapabilityRegistry` to Generation 3 (`decision_sheet`), updated managed `SKILL.md` prompts, and added an automatic `contract_warning` detector in `TickerMCPHandler` so any AI posting a passive decision card (e.g. only `"Enviar dúvida"` or external webpage confirmation) immediately receives the exact `decision_sheet` contract to adapt on the fly.

- **Q-03 Living Composable Visual Synthesis, Adaptive Fullscreen Theater, Detached Prototype Stage & Figma × Linear UI Review Studio:**
  - **Zero-Slop Living Visual Engine (`IndexedSourceDocument` + `VisualSceneSpec` + `VisualSceneCompiler`):** Deterministically extracts spans, quantities, arithmetic contradictions (e.g. `relatado 96% · calculado 84.4%`), coverage gaps (`+5 não listados`), and explicit relations; compiles into 7 native SwiftUI Obsidian primitives (`deltaStrip`, `exceptionMatrix`, `magnitudeBars` with hatched `desconhecido`, `quadrant2D` with emerald Pareto frontier, `stageSpine`, `flowGraph`, `evidenceClaims` Sentence Playhead) with instant local lens switching and 1-click `Desfazer`, backed by strict 100% span traceability and a hard Anti-Slop Quality Gate across 4 real benchmarks.
  - **Adaptive Fullscreen Theater Mode (`⌘⇧T` / `Teatro`):** Transforms both **Radar** cards (Visual Mock Studio, Loopback Prototype Stage, or Living Visual Canvas + structured evidence + conversation + welded decision dock) and **Chat** (`Lentes` → `Teatro` via a dedicated widescreen `MiniBoxVisualTheaterWindowController`) into a true 65/35 Obsidian widescreen stage with live proof rail and native macOS fullscreen support.
  - **Detached Interactive Prototype Stage Satellite (`Lente`):** Automatically detaches `visual_mock` reviews and trusted local loopback prototypes (`127.0.0.1` / `localhost`, click-to-load with non-persistent `WKWebView`, same-origin navigation/redirect/WebSocket guard, and RSS/remote-stream isolation) into an independent fluid satellite window right beside `Leitura`.
  - **Figma × Linear UI Review Studio:** Upgraded `MiniBoxVisualMockReviewView` with animated gliding `A/B/C/D` variant switching, 1-click synchronized Side-by-Side **Compare `A × B`**, category-tagged pins (`[Layout]`, `[Texto]`, `[Fluxo]`, `[Visual]`) with stable monotonic numbering and auto-save on outside click, responsive right-hand Comment Flow Rail (`Desta opção` / `Todas`), and full forwarding of `selected_variant_id` + `visual_pins` on remote 2-way submissions.
  - **MiniBox Mobile (iOS/iPadOS) Architecture Plan:** Added comprehensive companion-app engineering blueprint (`docs/plans/2026-12-13-minibox-mobile-architecture.md`) covering shared Swift core modules, Tailscale + QR pairing, Face ID destructive approval gates, and a 3-week TestFlight rollout.

- **Q-01 Supreme Quality Hotfix (Fluid Pill Clicks, Ice-Cold Idle CPU, Persistent Remote Archive, Visual Mock Polish & Smart Multi-Monitor Window Placement):**
  - **First-click responsive `Faixa` Pill & responsive `ViewThatFits` layout:** Replaced plain `NSHostingView` with `FluidHostingView` (`acceptsFirstMouse = true`), switched `FluidResizeChromeModifier` to strictly edge-only `7pt`/`20pt` strips, and upgraded `TickerFluidStripView` to progressive `ViewThatFits` tiers so trailing controls (`Clássico`, `×`) never clip off-screen at `340pt` across `1.0×`, `1.25×`, and `1.44× XL` (verified live on macOS 27 WindowServer click #1).
  - **Ice-cold idle CPU (`38%–114%` → `0.1%–1.6%`):** Replaced continuous 120Hz `.symbolEffect(.pulse, isActive: ...)` animations on always-on idle indicators (`TickerSurfaceView`, `MiniBoxPlaceBar`, `MiniBoxToolDock`, `MiniBoxCenter`) with one-shot transitions, gated `TickerDock` `TimelineView` to time-dependent states only, and throttled settled `MiniBoxCenterWindow` displayLink ticks.
  - **Permanent Remote Archive Suppression & Dual-Host Sync:** Persisted SHA-256 `archivedRemoteFingerprints` at the `TickerStore` boundary (with lossy decode resilience, automatic backfill for pre-upgrade archived items, partial-update `[NEEDS DECISION] → [CONTAINED]` tracking, volatile `Status Digest (HH:MM UTC)` normalization, newest-first/oldest-first snapshot collapse, persisted SSE `lastEventID`, cross-stream key isolation, and live dual-host `TickerHUDController` sync).
  - **Readable Offline Visual Mock Review Canvas & Pin Collision Separation:** Added explicit full-height sizing (`380–580pt`), 2-row responsive toolbar keeping `A/B/C/D` and `100%` zoom always accessible, readable zoom floor for oversized `1920×1400` mocks, deterministic radial pin separation (`≥ 28pt` including corners), direct edit from comment summary, and honest PT-BR notice for remote alerts arriving without decision actions.
  - **Smart Multi-Monitor Main Window Placement:** `MainWindowController` now opens centered on the pointer's active screen and clamps restored frames cleanly inside the visible monitor (never half off-screen across monitor seams).

- **Calm Anti-Slop Modo Livre, Free Resizing, Native Visual Mock Review & Self-Updating AI Protocol (Gen 2):**
  - **Free 8-edge resizing + dynamic content-aware sizing:** Every Fluid panel (`Leitura`, `Lente`, `Resposta`) resizes smoothly from all 8 edges & corners (`Faixa` resizes horizontally) with a visible corner grip and double-click auto-size reset, plus content-aware sizing (`compactBrief`, `standardDecision`, `wideData`, `visualMock`) anchored cleanly at the top edge.
  - **Deterministic Anti-Slop Visual Compiler (`VetoPresentation`):** Local private AI compiles walls of AI Markdown into 5 verified native archetypes (`decision`, `metric`, `compare`, `timeline`, `brief`) with substring grounding and zero hallucinations; raw original Markdown collapses quietly behind `› Original · N linhas · Copiar`.
  - **Calm bottom bar, progressive hover `Conversar` drawer, `NOVO` unread clarity, `Fixar` & fixed `Arquivar`:** Replaced the always-open bottom composer with a quiet `52pt` decision bar + `[✨ Conversar]` pill that expands on hover/click, added unmistakable `NOVO` unread badges and PT-BR relative timestamps (`agora`, `há 15s`, `há 4m`) across Radar lists and Modo Livre, added `Fixar` (keep card open after answering), and fixed `Arquivar` so it always clears and closes/advances immediately.
  - **Generic Offline Visual Mock Review (`template: "visual_review"` + `visual_mock`):** Any connected AI can send 1–4 A/B/C/D HTML, SVG, or PNG/JPEG/WebP mock variants rendered inside a strictly offline hardened `WKWebView` (`allowsContentJavaScript = false`, strict CSP) or native image view, and receive exact `selected_variant_id` + numbered `#1/#2/#3` pin comments (`x_pct`, `y_pct`, `note`) in `TickerUserResponse`.
  - **Self-Updating AI Protocol (Generation 2):** Added `MiniBoxCapabilityRegistry` (`GET /api/v1/capabilities`, `X-MiniBox-Protocol-Generation: 2`), one-shot `minibox_update` protocol deltas on MCP tool calls (zero token spam), and silent startup auto-sync of managed agent `SKILL.md` files.
- **Modo Livre (Fluid Spatial Core):** Converged multi-window architecture (`Faixa`, `Leitura`, `Lente`, `Resposta`) over a shared pure-Swift 120Hz Split-Plane spring & spatial layout engine in `MiniBoxCore`, with 3-phase hybrid drag physics, non-activating multi-Space safety, hoisted remote-send protection, and 1-click `Livre ↔ Clássico` switching.
- **Seamless Local AI vs Worker toggle + live Markdown streaming in Radar cards** — Every Radar card composer now lets you switch in 1 click between **Sua IA** (direct conversational chat with live token-by-token Markdown streaming using M5 Max, local Mac, CLIs, or cloud models — never silently forwarded to the worker) and **Worker** (sends your words straight to the originating agent). Rich Radar pages also now flow naturally top-to-bottom: visual evidence → continuous Markdown page → interactive form inputs right above the decision buttons.
- **Fixed Qwen3.8-Flash tool-call loop (`"O modelo só pediu buscas e não respondeu"`)** — `PrismToolLoop` now removes tool-call instructions from the system prompt and injects an explicit no-tools final-answer system directive on the final pass (and immediately when a search repeats or tools are disallowed), preventing Flash from obeying stale system `<tool_call>` instructions instead of answering.
- **Antigravity CLI (`agy`) without API keys** — Added native `antigravityCLI` backend using your logged-in `agy` CLI (`gemini-4-neon`, `gemini-4-carbon`, `gemini-4-hydrogen`, `claude-opus-5-5`, `claude-sonnet-5-5`) across Chat, Radar card model switcher (with full CLI model submenus for Codex, Claude Code, Antigravity, and Pi), and Settings → IA.
- **Secure same-origin 2-way remote streams** — Remote defense/monitoring streams (such as Active Defense) can now send interactive approval cards with explicit confirmation; responses go strictly to `<stream.baseURL>/interactions/<id>/respond` over HTTPS with Keychain Bearer auth and no HTTP redirects, never trusting arbitrary `callback_url` values, with zero fake success on `401`/`403`/`409`.
- **Native Obsidian Markdown Radar cards** — Rich cards open immediately with formatted headings, GFM tables, checklists, quotes, and copyable code blocks via `MiniBoxMarkdownView` instead of hiding behind a collapsed raw monospace dump.
- **Model switcher inside Radar cards** — Every Radar card composer now includes a model selector pill (Automático Privado, M5 Max, Este Mac, xAI Grok, Claude, Gemini, OpenAI, OpenRouter, and local CLIs) so you can pick any configured AI when discussing a card.
- **xAI Grok provider** — Added native xAI Grok (`https://api.x.ai/v1`, `XAI_API_KEY`, curated `grok-4`, `grok-4-fast`, `grok-3`, `grok-3-mini` + live `/models` discovery) across Key Vault, Settings → IA, Chat, and Radar.
- **Crisper screen reading & native Vision in the Center (`⌥⇧Space`)** — Switched screen OCR from `.fast` (no language correction) to `.accurate` with language correction and row-preserving table grouping (` | ` between columns), and passes the captured window image directly to Vision models (M5 Max Qwen3.8-Flash) when you click a suggestion so benchmark charts and tables are read directly without OCR distortion.
- **Adaptive Radar filter (learns from use + voice/personal rules)** — Rescuing a filtered item or quickly archiving 3 unread routine updates learns a visible, removable filter rule; say or type `"filtrar …"` / `"sempre mostrar …"` in the Radar bar (with 1-click Undo), click `"Filtrar parecidos"` on any update, or manage all rules and the live `X/10` usefulness metric in **Ajustes → Radar**. Open decisions are never hidden by any rule.

## [5.2.0] - 2026-12-12

- **Veto: Radar and Chat** — Ticker is now **Radar**, where your AIs call you. Prism is now **Chat**, where you ask. Together they are **Veto**. MCP tool names, links, settings and data stay the same, so connected AIs keep working.
- **Actions around the pointer** — `⌥⇧Space` opens all actions around the mouse. They are there at once. Then your private AI reads the window in front and adds up to three ideas that fit it. Nothing goes to a cloud model, password managers are never read, and only a click keeps the text.
- **Diagrams drawn by MiniBox** — The AI only describes the diagram in Mermaid, a standard language, and MiniBox draws it with native views. No web page, no download. One click changes the same data between flow, step by step, columns, timeline and bars, without a new request. “Percorrer” walks through it with the arrow keys, and one click asks about a step. The drawing grows while the answer arrives.
- **Diagram in one click** — With a text in the field or an answer on screen, the Diagram icon draws at once. Before, it only changed the mode and waited for another message, and the model could answer with a full HTML page.
- **Anonymous conversation** — The mask icon (`⌘⇧N`) opens a conversation that is never saved: no history, no search, no memory, no title. It is gone when you close the window or click “Apagar agora”. The window says if the text stays in your network or goes to a cloud model.
- **“Conectar IA”** — The icon in the open Radar window, the button in an empty list and the menu bar copy the instruction for another AI. The instruction now asks the AI to keep using Radar for the whole conversation. The thin bar has no such button.
- **Right address on screen** — The MCP setup message showed the port as 4.789 on a Mac in Portuguese. The saved address was always correct.

- **A real conversation in every message** — One field at the bottom. Your private AI answers what the message already says, and only with a proof from its text. Everything else goes to the AI that wrote to you, in your own words. You can write on any message, also before it asks. The status line says if that AI read you, is working or is away.
- **An answered card leaves** — The card confirms, goes up and gives the screen back. One click on the bar opens it again.
- **Seven ways to see the Radar** — Bar, list, columns, focus, recap, paths and filter, each with its own window size and options.
- **The window moves from every point of its header** — Also when you press on a button. Corners to resize are larger and visible.
- **The Center** — A dot that you place anywhere on the screen. Its actions take the form that fits the place: ring, row, column or fan, and they follow the pointer.
- **One shortcut for each action** — `⌘⇧E` empty chat, `⌥⇧A` anonymous chat, `⌥⇧D` diagram of the copied text, `⌥⇧V` voice, `⌥⇧E` explain the selection. The chat shortcut no longer reads the clipboard.
- **Your own server is always in the model list** — A private server on another Mac stayed out of the list while another model was active.
- **No more jump to another desktop** — A capture, the search or a MiniBox window no longer moves you to another desktop. Windows open on the desktop in use, also over an app in full screen, on every monitor. All monitors are captured at the same moment, and the keyboard follows the pointer between them.
- **A complete Chat in the main window** — Conversations by day at the left, with search, pin and delete with undo. The answer is in the center. A diagram or a long answer opens beside it, in two widths.
- **One conversation, two windows** — The main window and the floating one show the same conversation. One click moves it between them and the answer goes on. Opening another conversation no longer stops an answer.
- **New main window, menu and search** — A slim rail for Radar, Chat, SnapShot, Buscar (`⌘K`) and Ajustes (`⌘,`), with live counts of open questions and settings to repair. One bar at the top, full drag support, recovered window frame across monitors, and a concise Portuguese menu bar.
- **One Settings screen for everything** — Replaces three settings places and five reset buttons with nine panes, one search without accents, instant save with 5-second undo (`⌘Z`), one-click agent connection, and a single reset that keeps keys and notes.
- **Quiet tests** — A test run opens no visible window, takes no focus, leaves the clipboard alone and removes its files.

## [5.1.1] - 2026-12-12

- **Prism finishes what the model asks for** — When a model asks for a web search or a page, Prism does it, gives the result back and the model answers. Before, the raw request appeared in the chat and nothing happened. You see each search while it runs, and the sources after it. The limit is 3 rounds with 3 requests each. Prism opens only public addresses, and a model gets no web access in a chat that has context from your vault, unless you choose Web.
- **Old unfinished answers** — An old answer that stopped at such a request now shows “Tentar de novo”.
- **Links in answers** — A link shows its title and opens with a click. “Fontes” lists each site once.

## [5.1.0] - 2026-12-12

MiniBox now reads what your AIs write and shows you only what matters.

- **Private filter in Ticker** — Each agent message gets one reading: needs you, good to know, or noise. The reading gives the fact, the action, the deadline and a literal quote from the message. Noise becomes one line with the reason and “Trazer de volta”. Open decisions, failures and messages that could not be read are never filtered.
- **Only your own models** — The filter runs on your private Splash server or on this Mac, never on a cloud provider. If neither answers, the original message appears as it was sent.
- **The content decides, not the sender** — A message marked urgent no longer opens the window by itself.
- **Missing information** — When a decision arrives without what you need, Ticker lists what is missing. One click on “Pedir o que falta” asks the agent.
- **Honest receipts** — One line says where your answer is: saved, delivered to the agent, or done with the result. Ticker does not say “done” before the agent reports it.
- **Safer decisions** — Clearing, expiring and replacing items no longer drops an open decision or an answer that the agent has not collected.
- **Ticker with two states** — One window: **Barra** (compact) or **Inbox** (queue and detail). The window height selects the state. Removed floating widgets, the layout assistant, Pulso IA, “Aguardar…”, the five themes and the opacity slider.
- **Teach any AI in one click** — An icon in Ticker, and an item in the menu bar, copy one message. Paste it into an AI and it starts to ask and report in Ticker. If the skill is installed, saying “me responde pelo Ticker” is enough.
- **Ticker tools in sight** — Teach an AI, only decisions, dictate and archive are icons with a name on hover. The menu keeps the rare options.
- **Prism tool dock** — Modes, folder, skills, memory, instructions, clipboard, files and capture are icons above the field. Point at one: it grows, shows its name, and the field says what the mode does. The active mode colors the field. While you type, the dock can suggest a better mode, but never switches by itself. Copy, Listen, Diagram and the reading modes are icons on the answer. Removed starter cards, the scratch composer, the visual tab and back/forward. If your model does not answer, Prism says so.
- **Ticker comes back after an update** — Quitting or updating MiniBox no longer leaves the Ticker window hidden. Prism opens at once, also when the screen is locked.
- **Three mini-apps** — MiniBox is now SnapShot, Prism and Ticker. Removed the 3D/Orbit Stage, Digest, Prumo, per-app profiles and the War Room tab. Files of the removed apps stay in `~/Library/Application Support/MiniBox/`.
- **One text size** — Text size and spacing are the same in the Hub, Prism and Ticker. Your current size is kept.
- **Private streams** — Connect and manage private servers in Ticker → Feeds & Streams. Invite links open there.
- **Agents** — `ticker_set_hud_layout` accepts `bar` and `inbox` (older mode names still work) and lists the arguments that had no effect. `digest_enqueue`, `digest_list` and `prism_stage_open` are gone.

## [5.0.1] - 2026-12-12

- **Private servers over HTTP** — Removed the network setting that made macOS block plain HTTP to private servers such as the M5 Max over Tailscale (error -1022). If macOS blocks a request, Prism now says so instead of reporting the server as offline.
- **New chat in Prism** — `+ Novo` is always the first button. It does the same as `⌘N`: open a clean chat and place the cursor in it. `⌘⇧E` without a selection also opens an empty chat and never sends the clipboard. Empty chats are no longer saved to the history.
- **Interrupted answers** — Prism saves each question when you send it. If you cancel, send another question or switch chats, the answer shows “Interrompido · Tentar de novo” instead of a spinner that never stops.
- **Questions from Ticker** — A question typed with an item open now reaches Prism. If a command cannot be delivered, Ticker puts the text back in the field.
- **Automatic layout off means off** — With automatic switching off, changing apps no longer moves or resizes Ticker or changes its filters and channels.
- **Removed** — “Segure Espaço” (Desfazer o Tempo) and unused helper code. Ticker still shows what changed since you last opened an alert.

## [5.0.0] - 2026-12-12

- **Prumo** — Measure WCAG contrast or element size from the pixels of a SnapShot selection. Prumo only accepts a rule that fails right now, so an agent cannot claim a fix for a problem that was never there. It then measures the window again by itself and reports when the rule passes.
- **Desfazer o Tempo** — Hold Space in Ticker to see what each card said before its last change, including the worst state of the past 8 hours. History follows the same alert when it is posted again or MiniBox restarts. Local agents can send a session ID so each one receives only its own replies. Unused Ticker synthesis code is gone.
- **M5 Max smart routing** — When Prism has a private Flash server configured, Ticker uses it too: without thinking for card summaries and at low effort for Co-Pilot questions. Prism can route everyday work at low effort and the agent tier at xhigh. If the server is offline, both use the local Splash model, and Prism tells you. Ticker evidence stays on your private servers and never goes to a cloud provider.
- **Obsidian Style Guide** — Rule R18 (`UI-CONTRAST-001`) sets a minimum text contrast of 4.5:1, and the automated audit blocks white text on bright fills.

## [4.5.0] - 2026-12-12

- **Prism Studio** — Open diagrams, SVG, HTML, tables and code beside the conversation. Resize the pane, browse artifacts, switch between preview and source, or copy a visual as PNG.
- **Quick Chat** — Type `/` for eight keyboard commands. Turn a specific answer into a diagram, explore it in Orbit, listen in Portuguese, send a takeaway to Ticker or copy Markdown.
- **Streaming** — Expand the reasoning drawer when the provider shares reasoning. Decode speed appears when the server reports it.

## [4.4.0] - 2026-12-12

- **M5 Max over Tailscale** — Adjusted App Transport Security for local model connections and added a retry when the server is still starting.
- **Prism** — Read Mermaid diagrams inline and view Obsidian-style Markdown tables directly in answers.
- **Ticker** — The three-layer view separates headlines, visual summaries and original evidence. Quick filters stay visible on the HUD.
- **Two-way enforcement** — MCP and REST reject decisions and diff reviews without evidence, preserve long headlines in `full_content`, and show each agent its outstanding replies until acknowledged. Protocol health and `ticker_status` report rejections, advisories and receipts.

## [4.3.1] - 2026-12-12

- **Ticker archive and keyboard triage** — Move through the HUD with J/K or the arrow keys, archive with E or Delete, and undo with ⌘Z. Restore items from the archive or clear a group while leaving pending decisions in place.
- **Connect agents from the Hub** — Review the file list once to install or update the skill for detected agents and configure MCP for Codex and Cursor. Ticker highlights missing skills and shows where this build stores tokens.
- **Two-way messages without MCP** — The bilingual `minibox-2way` skill includes local HTTP examples for decisions, replies and receipts. A loopback integration test runs those curl examples against the Ticker server and checks that a simulated approval and note reach the agent and leave the inbox after acknowledgment.

## [4.3.0] - 2026-12-12

- **Flagship Ticker HUD Visual Redesign & Pinned Action Dock** — Flattened nested borders into clean Obsidian tonal layers, simplified queue rows with vertical status indicators and collapsible clusters, pinned the reply composer + voice + primary/secondary actions in a frosted bottom **Action Dock** that stays visible while scrolling 200+ lines of evidence at 1.44× / XL, added `⌘⇧F` / header double-click Maximize, and smarter Split auto-wake geometry.
- **Zero-Password Local Secret Store & System-Trust Signing** — Added symlink-safe, `0700`/`0600` atomic `MiniBoxProtectedSecretStore` with seamless one-time migration from legacy Keychain items for locally-signed builds (Apple Team ID builds continue using Keychain), and upgraded `scripts/setup-signing.sh` to verify macOS System Trust (`-d`) required by `tccd`.
- **Command-Center Menu Bar & PT-BR/EN Voice Intents** — Added 1-click Ticker presets (`Pílula · Barra · Inbox · Split`), Maximize, pending badge, and async Splash Fast/Deep switching directly in the macOS Menu Bar, plus natural voice/text routing for presets, Maximize, and Splash tiers.
- **Splash Recovery UX, Recent Models in `⌘M` & Orbit Ergonomics** — Added live Splash swap progress and 1-click recovery buttons (`Iniciar Qwen4 Fast` / `Iniciar Qwen3.8 Deep`), persisted the last 3 used models in a **Recentes** strip at the top of `⌘M`, added Orbit keyboard shortcuts (`V` visual toggle, `C` compare pin, `R` reset layout, `Space` speak/pause) and 1-click **Enviar pro Ticker** from Orbit answers.

## [4.2.0] - 2026-12-11

- **Spacious Ticker HUD & Maximize (`⤢`)** — Collapsed the floating HUD header to a single 42pt bar (+102pt more vertical space for content at 1.44× / XL), added 1-click Maximize/Restore (`⤢`), scale-aware comfortable Inbox/Split opening sizes, intelligent agent/channel/entity clustering, interactive charts, copyable tables, local Mermaid flowcharts inside 2-Way cards, fixed `Enxuto → Bruto` and MCP server activation, and realistic Inbox/Split Design Studio preview.
- **Hub, Command Palette 2.0 & Hover OS** — Removed the 16-result Command Palette cap, preserved selection by stable ID with contextual footer & result count, upgraded Calm Radar with priority decision + `+N` overflow + sidebar badges, added a live Hover OS simulator & profile search, separated Agent Connect diagnostics with recovery actions, and made Settings adaptive at 1.44× / XL.
- **Prism, Orbit Multi-Card Reasoning & AudioBrief HUD** — Select multiple Orbit insight cards to Compare / Find Relationships / Visualize Together, pin a second visual canvas side-by-side with independent zoom & turn-bound Mermaid repair, copy any individual fenced code block with language labels in Prism, and switch AudioBrief provider/voice/speed live inside the Player HUD without re-summarizing.
- **SnapShot OCR→Ticker & Keyboard-First Digest** — Added **Send to Ticker** via on-device Apple Vision OCR with editable preview, added Ask Prism / Send to Ticker actions and full-resolution export on Pinned Image HUDs, linked Digest executive briefing bullets to source items with stale-queue indicators, and added Vim/Linear keyboard triage (`J`/`K`/`E`/`Return`/`P`/`L`).

## [4.1.1] - 2026-12-11

- **Ticker HUD** wakes for incoming decisions and urgent alerts when the Ticker pane is out of sight. Visible Prism queues stay docked. Use ⌥⇧⌘T to bring the floating Inbox back.
- **Pílula, Barra, Inbox and Split** are one click away in the Hub and floating HUD. Resize freely, dock in Prism, or select **Testar Card 2-Way** to try a local decision with evidence and an optional note.

## [4.1.0] - 2026-12-11

- **Prism model palette** opens inside the card with ⌘M. Search local models, CLIs and cloud providers, switch Splash tiers, or adjust thinking effort without losing chat history. Use ↑ / ↓ and Return to choose, or Esc to close the palette.
- **Prism sticky auto-scroll** follows streaming replies until you scroll up. Orbit’s live visual canvas opens diagrams inline with zoom, pan, fit, theater expansion and PNG copy.
- **Universal window dragging** with `MiniBoxWindowDragKit` across Prism Orbit, Stage and Card, Ticker HUD and Quick Post, AudioBrief, Command Palette, Pinned Image, Hub, Settings and mini-apps. Rule R11 (`APPKIT-004`) checks window dragging in the automated audit.
- **Connect agents** in one click after confirming the file. MiniBox updates Codex TOML and Cursor JSON atomically, refuses symlinks and keeps other servers intact. Copy the Claude Code CLI command or a Tailscale pairing guide for another Mac or VPS. Credentials stay in the client environment.
- **Test 2-Way live** with a nonce handshake at `/api/v1/verify-2way`, inbox counts from `/api/v1/protocol-health` and an installed-skill checklist. AI Agents Studio shows saved, uncollected and acknowledged replies alongside SSE and long-poll listeners.
- **Follow the same five-layer protocol** from the skill and Studio examples. Approval requests include `full_content` evidence. Saved replies show who still needs to pick them up, with one-click copy including the interaction and response IDs.
- **Terminal access** with `scripts/minibox-cli.sh` for `health`, `verify`, `post`, `ask` and `inbox`.

## [4.0.2] — 2026-12-11

- Browse local, CLI / MCP and cloud providers in ⌘M, compare Splash tiers and reveal custom model IDs on demand. Model, appearance, workspace, shortcut, context and Ticker popovers now share a layout that adapts to text size.

## [4.0.1] — 2026-12-11

- Switch between **Prism**, **Juntos** and **Ticker** in one native macOS window. Hide chat with ⌘\\, toggle Ticker with ⌘T, or hide and restore the entire window with ⌥⌘E. Your layout and drafts stay in place.
- Resize both panes without a dimmed overlay. Only pinned windows float across Spaces.

## [4.0.0] — 2026-12-11

- Move the same decision between Prism and the floating Ticker. The layout follows the available space, preserving drafts, selections and filters. Reopen a card to see what changed.
- Drop another card onto a decision or use **+ Contexto** to compare agent opinions, enabled skills and Prism previews with local Qwen.
- Choose **Aguardar…** to bring a decision back with the matching evidence, or bring it back yourself from the waiting drawer.
- Dictate a reply on device, edit its text and action, then click to send. Finishing dictation and keyboard shortcuts leave prepared replies unsent.
- Distinguish a local save from transport delivery, an agent acknowledgment and a final result. Agents reporting a receipt through MCP or REST must include the current human response UUID in `response_id`.
- **Dynamic Fluid Typography, Zoom & Adaptive Splits (`75%–200%`):** Instant `⌘+` / `⌘-` / `⌘0`, trackpad pinch, `⌘`+scroll, tactile `Aa` popover with 4 visual densities (`Compacto`, `Equilibrado`, `Amplo`, `XL`), optional window auto-fit, per-surface/per-app baselines with Undo, and draggable persisted split dividers across Prism ↔ Ticker and Wide Split Queue ↔ Detail.
- **5-Layer 2-Way Agent Protocol:** Persistent principal-scoped `ticker_inbox` / `GET /api/inbox` surviving restarts and board eviction, hypermedia `next` + `guidance` on every 2-way MCP/REST response, single-source contract + `GET /api/v1/skill.md`, `APPROVAL_REQUIRES_EVIDENCE` ingress gate, `response_id` verification on `ticker_reply`, and local protocol health / 2-way handshake (`GET /api/v1/protocol-health`, `POST /api/v1/verify-2way`).
- **1-Click Agent Skills Self-Installer:** Install/update/remove the canonical `minibox-2way` skill across Claude Code, Codex, Cursor, Antigravity, Pi, and custom project workspaces with symlink-safe atomic writes, SHA-256 drift detection, and 1-click *"Me responde pelo MiniBox"* prompt copy.
- **Live Splash Loopback Auto-Discovery, 48 GB Dual-Tier Mutual-Exclusion Switcher & Trusted Local Signing:** Automatically discovers live local Splash instances across loopback ports, safely switches between Fast (`:8000` `Qwen4-35B-A3B`) and Deep (`:8001` `Qwen3.8-27B`) with serialized stop→start→`/ready` mutual exclusion and in-flight inference protection (plus 1-click `⌘M` switcher in Prism), and adds trusted code-signing verification with atomic `ditto` app installation to preserve macOS TCC permissions across rebuilds.

## [3.1.0] — 2026-12-11

- Open Ticker inside Prism Quick Chat or the main window. Toggle the drawer with ⌘T, detach the HUD, or open a single card in its own window.
- Review an agent request with an instant second opinion, local Qwen refinement and on-device dictation. Stage a note for explicit confirmation or open a draft in Prism.
- Manage Skills & Contexto from the Hub or Prism. Select local Markdown skills, personas and policies for the observer and Prism HTTP or CLI prompts. The composer shows usage and lets you remove selections.
- Focus now includes the full document, facts, thread, actions and receipts. Inbox and Mapa IA separate decisions from read-only alerts and keep raw metadata in detail.

## [3.0.0] — 2026-12-11

### AI-Native Layered Dump OS & Trustworthy 2-Way Relay
- **Phase 1 — Trustworthy 2-Way Delivery, Multi-Turn Threads & Compact Toggle:**
  - **Honest Presence & Auto-ACK Delivery:** Cards distinguish `🟢 Ouvindo ao vivo / Push ativo` from `🟡 Assíncrono (salva na fila)` before clicking. After clicking, responses stay honestly marked `🟡 Salvo no MiniBox · aguardando agente buscar` (with 1-click **Copiar**) until the owning agent picks them up via `ticker_get_response`, SSE, REST, or HTTP 2xx webhook — which automatically stamps `delivered_to_agent_at` + `🔵 Entregue ao agente`.
  - **Multi-Turn 2-Way Conversations (`ticker_reply` + `POST /api/interactions/:id/reply`):** Agents can continue conversations directly inside the same card (appending replies, updating `blocks`/`actions`/`full_content`, and reopening for the human's next turn or resolving with `.completed`) with strict principal ownership enforcement.
  - **Universal `⚡ Enxuto / 📄 Completo` Toggle:** Every interactive card lets you collapse non-essential info blocks to just the core decision + buttons in 1 click, and expands inline `full_content` plans/docs right inside the card.
- **Phase 2 — 2-Layer MCP Contract (`full_content`) & Layer 1 AI Cleaner (`TickerAILayerEngine`):**
  - Added `full_content` (up to 64 KB) across `TickerItem`, MCP tools (`ticker_post`, `ticker_post_interactive`, `ticker_ask`, `ticker_reply`, `ticker_update`), REST endpoints, `minibox_agent_instructions`, and `TickerRemoteEventPayload` (2-way + SSRF-safe ready for Active Defense streams).
  - **0ms Layer 1 Humanizer + Local Qwen Refinement:** Strips raw cryptographic IDs (`(inc_...)`, `on entity:...`) and snake_case rule slugs from Layer 0/1 headlines into clean PT-BR while preserving exact raw IDs and entities in Layer 2.
- **Phase 3 — Layer 2 Dynamic Generative UI Detail with Disk Cache + Inline Co-Pilot (`TickerGenerativeDetailView`):**
  - Opening any item compiles a context-adaptive UI Blueprint (`archetype`, `executiveSummary`, `keyFacts` grid, collapsible Markdown `sections`, `Bruto` view, `⚡ Enxuto / 📄 Completo`) cached on disk by SHA-256 `contentHash` (`ticker-ai-layer-cache.json`, LRU 500, strictly local Qwen `allowFallback: false`).
  - Added an **Inline Local Qwen Co-Pilot** inside Layer 2 Detail for ANY item (including 1-way Active Defense alerts!) with context-aware 1-click suggested questions.
- **Phase 4 — 5 AI-Driven Lenses (Replaced Static Kanban Board with `Mapa IA`):**
  - **`Mapa IA` (Layer 1.5)** replaces the static 3-column Board by default, dynamically clustering the dump into floating spatial glass islands by **Pending Decisions**, **Correlated Entities/IPs** (e.g. grouping multiple alerts for the same IP into 1 island), and **Operational Domains** — zero empty dead columns, with 1-click switch to custom `Colunas` when desired.

## [2.10.1] — 2026-12-11

### Architecture & Flexibility Upgrade
- **Unified `TickerSurfaceEngine` (Single Source of Truth for All 5 Views):**
  - Replaced scattered per-view geometry/resize/drag special cases and blocking `nextEvent` modal resize loops with a clean, declarative **`TickerHUDViewSpec`** + pure **`TickerSurfaceGeometry`** + non-blocking **`TickerSurfaceResizeHandle`** (`leading`, `trailing`, `bottom`, `bottomLeading`, `bottomTrailing`) shared across every view mode.
- **Bulletproof Drag & Resize in Strip & Calm Pill:**
  - Added a non-blocking **Smart Panel Drag** state machine directly on `TickerHUDPanel` (`>= 5pt` drag moves the entire Strip or Pill smoothly at 120Hz from *anywhere* on the bar; short `< 5pt` clicks still activate headlines and buttons cleanly).
  - Left/right resize handles are now **always active in Strip mode** (even when starting docked), and any deliberate horizontal (`>= 18pt`) or vertical (`>= 14pt`) drag detaches cleanly into Free Float without snapping back.
- **Truly Flexible `Board` & `Focus` Views:**
  - **`Board`:** Replaced hardcoded 3 columns with **user-configurable, persisted `boardColumns`** — toggle any column on/off, click **`+ #canal`** to add dedicated channel columns (`#waf-attacks`, `#app-security`, etc.), 1-click **`Vazias`** to auto-hide empty columns, reorder (`←`/`→`), detach any column into an independent floating widget (`↗`), and toggle **`Compacto / Expandido`** cards (with 2-line headlines + inline 2-way actions).
  - **`Focus`:** Added inline lens/channel filters (`Tudo · Ações · Alertas · #canais`) and **`←`/`→` keyboard navigation**.

## [2.10.0] — 2026-12-11

### Added & Redesigned
- **5 Purpose-Driven Ticker HUD Views (Every Mode Has a Clear Cognitive Job):**
  - **`Strip`** — Peripheral horizontal radar while coding/writing without taking vertical space.
  - **`Inbox`** — Flexible AI-prioritized triage queue with **new inline lens/channel filters (`Tudo` · `Ações` · `Alertas` · `#canais`)**, 1-click **`+ Widget` channel detach**, and **`Compacto / Confortável`** card density toggle.
  - **`Board` (NEW)** — Wide, resizable 3-column parallel glass board (**`Ações & Decisões`** · **`Alertas & Incidentes`** · **`Feed & Canais`**) so pending decisions are never buried under alert streams.
  - **`Focus` (NEW)** — Single-card Zen decision deck (`← 1 / N →`) with generous breathing room and auto-advance to eliminate cognitive overload.
  - **`Pill`** — Quiet ambient counter expanding in 1 click.
  - Every view persists its own independent screen position and resizable frame (`inboxFrame`, `boardFrame`, `focusFrame`, `pillOrigin`, `customFrame`).
- **Spacious, Freely Movable & Resizable Obsidian HUD Director Window:**
  - Replaced the cramped, immovable 472px `Assistente de HUD` / `Urgência` popover with a native, unified-compact, freely movable & resizable **Obsidian Glass Command Studio (`740 × 580pt`, resizable `580×440` → `1120×860`)** that stays open side-by-side while you test Ticker live.
  - Organized into 3 calm tabs (**`Visualizações`** with miniature visual wireframe previews & rationale for all 5 views, **`Widgets & Filtros`**, and **`Urgência & Sons`**) beneath a clean Quick-Chat-grade Voice + Natural Language command composer.
- **MiniBox Living Capsule (Per-App HUD) — Smooth 120Hz Dragging & Ergonomic Redesign:**
  - Fixed the bug where hovering over the small per-app pill immediately expanded it into an un-draggable ribbon with only an invisible 8pt top strip.
  - Added a dedicated **30pt draggable per-app top header bar** (6-dot grip + centered grabber + clickable active app icon/folder/DND badge + Pin + Collapse), full-surface background drag on both collapsed and expanded states, a **170ms hover-intent delay** so grabbing the pill never morphs under your cursor, and drag-locked hover state across all monitors.
- **Browser-Safe Ticker Hotkey (`⌥⇧⌘T`):**
  - Changed Ticker's global toggle hotkey from `⌘⇧T` to **`⌥⇧⌘T`** (`Option + Shift + Command + T`) so it never hijacks Chrome / Arc / Safari "Reopen Closed Tab" (`⌘⇧T`).

## [2.9.2] — 2026-12-11

### Fixed
- **Ticker HUD Show Deadlock & In-HUD Visualization Switching:**
  - Fixed a deadlock where `⌘⇧T` / Show Ticker HUD / Living Capsule Ticker button silently did nothing whenever Ticker was left in `Calm Pill` mode while Living Capsule was active. Explicitly toggling or showing Ticker now promotes out of delegated `Calm Pill` into your last visible mode (`Inbox` or `Strip`) immediately.
  - Replaced the non-responsive SwiftUI `Menu` mode switcher inside Spatial Inbox's `.nonactivatingPanel` header with direct, 1-click tactile **`Strip | Inbox | Pill`** buttons (and added a direct 1-click Mission Control button in the bottom dock).
  - Explicitly selecting `Pill` inside an open Ticker HUD or Studio now renders Ticker's compact Pill visibly instead of vanishing, and closing Ticker resets Living Capsule delegation cleanly.

## [2.9.1] — 2026-12-11

### Fixed & Polished
- **Prism Quick Chat Unified Header & Zero-Collision Tooltips:**
  - Eliminated the stray rounded-rect border cutting horizontally across the top header and aligned all controls cleanly to the native 38pt macOS unified-compact traffic lights (`toolbarStyle = .unifiedCompact`).
  - Upgraded top shortcuts (`Histórico`, `< >`, `+ Novo`, `🎙️ Voz`, `🧊 Orbit`, `🔖 Memória`, `📌 Fixar`, `⌨️ Atalhos`, `⋯`) into crisp, tactile 1-click glass pills directly visible in the header.
  - Fixed overlapping/misplaced tooltips by removing duplicate native `.help()` popups on custom-tooltip buttons, anchoring left/right header tooltips to their matching side (`topLeading` / `topTrailing`) and composer tooltips cleanly centered above the input, and auto-clearing on click/popover open.

## [2.9.0] — 2026-12-11

### Redesigned
- **Prism Quick Chat Obsidian Zen Redesign:**
  - **Minimal 42pt Header + Native Dark Titlebar:** Enforced `.darkAqua` panel appearance with edge-to-edge obsidian glass (eliminating the white Light-Mode titlebar strip) and collapsed Quick Chat's top chrome down to History, clean conversation title / New Chat (`⌘N`), `Pin`, and a consolidated `⋯` overflow menu.
  - **Centered Empty Canvas + Floating Multiline Composer:** Removed the duplicated 2×2 mode card grid and tutorial text. Quick Chat now opens to a calm centered focal stack with an elevated **auto-growing multiline obsidian composer (`1…6` lines)**, a single compact **Mode selector popover (`⌘1–4`)**, aligned `Pasta (⌘O)` and `Modelo (⌘M)` pills, live **20Hz RMS voice waveform** (`⌥⇧V`), ice-white circular send button, and 1-click saved/recent project & clipboard triggers.
  - **Editorial Conversation Flow:** Constrained Quick Chat threads and composer to a readable centered column (`780pt`), replaced full-width tinted prompt banners with sleek right-aligned glass bubbles, removed redundant document chrome (`Alívio` bar) from pure chat sessions, and made per-turn action buttons appear cleanly on hover.

## [2.8.1] — 2026-12-11

### Fixed
- **Instant Hover Tooltips on All Floating Non-Activating Surfaces:** Replaced reliance on macOS `.help()` (which fails to appear on `.nonactivatingPanel` windows when MiniBox isn't focused) with instant in-panel hover tooltips across the **Living Capsule** footer/voice bar, **Ticker Spatial Inbox** header & dock, and **Ticker Floating Widgets**.

## [2.8.0] — 2026-12-11

### Added & Redesigned
- **MiniBox Living Capsule (Dynamic Island Obsidian Glass Redesign):**
  - Replaced the 2×2 floating shortcut menu with **ONE calm, morphing living surface** inspired by Prism Orbit obsidian glass (`MiniBoxLivingCapsuleView`):
    - **Calm Whisper (30pt):** Ultra-minimal frosted pill with breathing status orb, active app context (filtering macOS system daemons like `loginwindow`), and 1-click monochrome mic.
    - **Live Decision Pill (36pt):** Morphs smoothly with a soft warm-amber rim when an AI agent awaits a 2-way decision, showing the headline + ice-white 1-click primary action inline (zero extra windows, zero Space switches).
    - **Unified Command & Decision Ribbon (452pt):** Single **Voice + Text Brain Bar** (`MiniBoxCapsuleIntentRouter`) routing automatically across (A) 2-way card replies with mandatory inline confirmation preview, (B) explicit Ticker HUD/DND controls with 1-click inline Undo, and (C) Prism / `⚡ Pi` / Live Web Search, plus a whisper-quiet monochrome footer toolbar.
    - **Real-Time 20Hz RMS Audio Waveform:** Added thread-safe RMS metering in `MiniBoxVoiceDictationController` driving a pure SwiftUI `Canvas` waveform when speaking (`⌥⇧V` or mic click).
  - **Single-Surface Coexistence:** When Living Capsule is active and Ticker is in `.calmPill`, Ticker delegates the pill surface to the Living Capsule so two pills never compete on screen.

## [2.7.1] — 2026-12-11

### Fixed & Improved
- **Zero Ticker Layout Shift on `⌘Tab`:** Per-app automatic Ticker HUD mode switching is now **opt-in (`autoSwitchTickerLayout = false`)** and all starter profiles default to `Manter HUD atual`, so switching apps never causes jarring Ticker layout shifts unless explicitly enabled.
- **Fixed `⌥⌘E` Stuck in Orbit:** Opening Quick Chat/Card now cleanly dismisses Spatial Stage (Orbit), and `⌥⌘E` reliably toggles the Prism Card (or expands hidden Orbit into the full Prism Card / opens Quick Chat) instead of blinking Orbit panels.
- **Direct Voice Everywhere (`🎙️` + `⌥⇧V`):** Added shared `MiniBoxVoiceDictationController` in `MiniBoxCore`, a direct **`🎙️` Voice button + `PT/EN` toggle** inside Prism Card & Quick Chat's input bar, global shortcut **`⌥⇧V`** to open Prism already listening, and a 1-click **`🎙️`** mic button directly on the Hover Widget pill.
- **Cleaner, Zero-Clutter Hover Widget:** Replaced the 3 stacked boxes with a single compact, readable glass card showing **Voz (`⌥⇧V`)**, **Prism / Pi (`⌥⇧Space`)**, **Ticker (`⌘⇧T`)**, and **SnapShot (`⌘⇧X`)**.

## [2.7.0] — 2026-12-11

### Added
- **MiniBox Universal Draggable Hover Widget (`MiniBoxUniversalWidgetWindow`)**:
  - Transforms MiniBox into a sleek, freely draggable **Spatial Orbit Glass Pill** floating across all monitors and Spaces (`NSPanel` with `.nonactivatingPanel`, `hidesOnDeactivate = false`, zero Space switching, 120Hz non-blocking native AppKit drag).
  - **Auto-Hide on Idle + Smart Edge-Aware Hover Expansion**: Rests as a compact active-app status pill (`App Name · live Ticker action badge / DND / rule summary`) and blooms on hover into translucent Orbit islands showing live Calm Radar signals, the active app's linked `⚡ Pi` project folder + quick prompt draft, 1-click mini-app launchpad (`Ticker`, `⚡ Pi`, `SnapShot`, `Digest`), `📌` Pin toggle, and 1-click `⚙ Configurar` for the active app.
- **Per-App Hover & Context OS (`MiniBoxAppContextEngine` + `MiniBoxAppProfilesView`)**:
  - Live `NSWorkspace` frontmost app tracking in pure `MiniBoxCore` (ignores MiniBox itself so clicking MiniBox UI never drops your working app's context).
  - Configure rules for **any macOS application** — pick from currently running apps, `/Applications` discovery, or **any `.app` bundle via Finder (`NSOpenPanel`)**, with 6 editable starter presets (`Cursor`, `Xcode`, `Google Chrome`, `Slack`, `zoom.us`, `Terminal`).
  - Per-app configurable rules: **Ticker HUD behavior** (`Manter atual`, `Spatial Inbox`, `Calm Pill`, `Ticker Strip`, `Auto-Hide (Hover)`, `Ocultar HUD`), **Automatic DND** (e.g., Zoom meetings — saves and cleanly restores your exact pre-override baseline when leaving), **Focus Channels**, **Universal Hover Widget visibility**, **Default `⚡ Pi` Quick Chat project folder**, and **Quick Hover Prompt draft** (always staged safely with `autoRun: false`).
  - Integrated directly into Hub Sidebar (**Workspace OS → Hover & Apps**), Menu Bar, and `⌘⇧K` Command Palette.

## [2.6.0] — 2026-12-10

### Added
- **Prism Quick Chat — Full Power `pi` CLI (Qwen 4) + Folder/Project Explorer (`⌘O`)**:
  - Dedicated **`PrismWorkspaceStore`** (`minibox.prism.savedProjects`, `minibox.prism.recentFolders`, `minibox.prism.autoPiFullPower`) with `PrismWorkspacePopover` (`⌘O`) right next to the `⌘M` model switcher in the Quick Chat command bar.
  - Attach any folder via `NSOpenPanel`, pin favorite projects (⭐), **navigate subfolders (`cd` / `↑`)**, and click any file to insert `@relative/path` mentions directly into the prompt.
  - **Auto-activates Full Power `pi` CLI (Qwen 4 local)** when attaching a folder (with 1-click toggle and zero loss of turns/memory), running `pi`, `claude`, `codex`, and custom CLIs with `currentDirectoryURL = workspaceURL` and full tool access (`read`, `bash`, `edit`, `write`, MCP, `AGENTS.md`/`CLAUDE.md`, `--thinking xhigh`, `@image.png`), while HTTP backends receive a safe read-only folder snapshot + symlink-safe `@file` context.
  - Per-session persistent `workspacePath` across history reloads + pinned projects searchable directly in `⌘⇧K` Command Palette.
- **Ticker Command Center 2000% UX Upgrade — Editorial Legibility, Multi-Widget Floating Deck & Voice/Text HUD Assistant**:
  - **AAA Decoupled Reading Surfaces & Rendered Markdown**: Detail Cards, AI Inbox Stack, HUD Assistant, Urgency Popover, and Floating Widgets now stay crisp and legible (`0.96+` frosted contrast) even when the scrolling Strip runs at low opacity (`0.25`), with real inline Markdown rendering, resizable/draggable Detail Panel (`minibox.ticker.detailSize`), and instant **`A− / 100% / A+`** reading scale (`minibox.ticker.readingScale`).
  - **Fixed 2-Way `requires_input` & `NSPanel` Focus UX**: Clicking any `requires_input: true` action now focuses the note field automatically with clear amber visual cue and `⌘↩` submission, plus explicit `"✓ Resposta enviada ao agente"` confirmation.
  - **Independent Multi-Widget Floating Deck (`TickerWidgetDeckStore`)**: Spawn freely draggable & resizable floating glass widgets (`minibox.ticker.floatingWidgets`) with independent per-widget filters (`channels`, `priorities`, `onlyPendingActions`, `messageTypes`, `searchQuery`), compactness, accent, and opacity.
  - **Native macOS Voice (`🎙️`) + Text HUD Assistant (`TickerHUDAssistantEngine` + `TickerVoiceInputController`)**: Speak (PT-BR / EN-US via `Speech` + `AVFoundation`) or type natural-language commands (or pick 4 context-aware presets) to reconfigure HUD mode, reading scale, opacity, urgency/sound rules, DND, and floating widgets live with 1-click **Undo**, plus new MCP tool **`ticker_set_hud_layout`**.
  - **Calm Zero-Clutter HUD Bar**: Always-visible `Strip · Inbox · Pill` segmented control (with live action badge) + `✨` (Voice/Text Assistant & Widgets) + `🔔` (Quick Urgency/Sound Rules & DND).

## [2.5.0] — 2026-12-10

### Added
- **Ticker Two-Way AI Billboard & Command Center over MCP**:
  - **Bidirectional MCP & REST Contract**: Durable interaction IDs (`pending → viewed → responded | expired | cancelled`) with atomic first-click commit, per-principal idempotency, bounded long-poll waiters with TCP disconnect cancellation, and live SSE response stream (`GET /api/responses/stream`). New MCP tools: `ticker_post_interactive`, `ticker_get_response`, `ticker_cancel_interaction`, `ticker_ask`, `ticker_templates`, plus extended `ticker_post` (`visual`, `blocks`, `actions`, `template`, `message_type`).
  - **7 Native Declarative Widgets (`TickerWidgetBlock`) & Template Library**: Zero-JS SwiftUI widgets (`callout`, `key_value`, `code_diff`, `progress`, `checklist`, `choice_group`, `text_input`), 5 built-in named templates (`approval`, `decision`, `read_ack`, `diff_review`, `progress`), and 1-click `"Salvar Template"` custom template store discoverable by any AI.
  - **3 Swappable AI Inbox HUD Modes**: Switch live between **Billboard Strip**, **AI Inbox Stack** (floating desktop action cards), and **Calm Pill** (`🟢 Tudo tranquilo` / `🔴 N ações`), plus 1-click DND mute bell.
  - **AI Mission Control + Inline Prism AI**: War Room upgraded with `Ações (N)` triage filter, full interactive widget cards, Templates Manager, and an embedded **Quick Prism AI** assistant (`MiniBoxAIRunner`) right beside Approve/Reject buttons.
  - **Editable Urgency & Message-Type Rules (`TickerUrgencyStore`)**: Define custom sound (`Glass`/`Hero`/`Ping`/`Pop`/etc. with `Testar ▶`), HUD wake, and `FOCUS` promotion rules by `template`, `message_type`, `channel`, or `priority`, respecting DND and muted channels.
  - **Tailscale Serve Multi-Laptop Security Hardening**: Scoped per-agent Bearer tokens (`Ticker Only` vs `Full Suite`) with Keychain storage, verified provenance badges, strict `Origin` + `Host` (DNS rebinding) validation, fail-closed remote/forwarded auth, interaction ownership isolation across all board & SSE routes, immediate SSE termination on token revocation, and copyable Tailscale Serve setup in Ticker Studio.
- **Prism Quick Chat On-the-Fly Model/Harness/Effort Switcher & Long-Term Memory**:
  - Clickable **`Harness · Model · Effort`** popover (`⌘M`) directly in the Prism command bar supporting all 12 `MiniBoxAIBackend` harnesses, live `MiniBoxModelCatalog` + custom model IDs, and instant zero-reset Effort switching (`Off`–`xHigh`).
  - Per-session persistent `profileOverride` (secrets stripped before disk storage) & `chatMode` (`.fast`/`.web`/`.visual`/`.deep`), `Chat` filter in History rail, `500`-session cap, 8-turn cross-harness context window, and safe silent auto-distillation of per-chat long-term memory every 3 turns.
- **Quick Assistant & Multi-Surface HUD Architecture Blueprint**: Documented in `docs/HUD_ASSISTANT_ARCHITECTURE.md` ready for `v2.6.0`.

## [2.4.1] — 2026-12-10

### Fixed
- **Multi-Monitor Active-Screen Placement for Prism & Quick Chat**: Prism Card and Quick Chat now open and relocate directly onto the **active monitor containing your mouse cursor** (instead of silently appearing on another display where `cardFrame` was last saved), and reliably surface above all apps via `NSRunningApplication.current.activate` + `orderFrontRegardless()`.
- **Global Hotkey Reliability & Rebinding (`HotkeyManager` / `ShortcutRecorderView`)**: Switched Carbon hotkey target to `GetEventDispatcherTarget()`, added automatic hotkey suspension while recording a new shortcut, added intra-MiniBox collision detection (`MiniAppRegistry.conflictingActionTitle`) with clear Amber conflict toasts, and mapped all ANSI punctuation & symbol keyCodes (`/`, `.`, `,`, `;`, `'`, `[`, `]`, `-`, `=`, `` ` ``, `\`, arrows) so custom shortcuts like `⌥⇧/` render and register cleanly.
- **Live Shortcut Labels in Prism**: Quick Chat header pill and the `?` shortcuts helper popover now reflect your custom rebound shortcuts immediately instead of hardcoded defaults.

## [2.4.0] — 2026-12-10

### Added
- **Live Web Search for Splash/Qwen & Local Models (`PrismWebSearchService`)**: Zero-dependency native Swift web search + parallel page-text extraction (Exa/Brave when keys exist, zero-key DuckDuckGo HTML + Wikipedia fallback, 5-min query cache) so local Splash/Qwen models stream live, grounded web answers with clickable source domain pills (`domain ↗`) and inline `[Source](url)` citations in ~1s.
- **4-Mode On-the-Fly Switching (`⌘1–⌘4`)**: Switch instantaneously mid-conversation between **`⚡ Rápido (⌘1)`**, **`🌐 Web (⌘2)`**, **`✨ Diagrama (⌘3)`**, and **`🧠 Profundo (⌘4)`** via the sleek mode strip docked above the prompt bar, keyboard shortcuts (`⌘1–⌘4`), or slash prefixes (`/fast`, `/web`, `/visual`, `/deep`, `/clip`) — always preserving full conversation history.
- **Smart Quick Chat Follow-Up Chips**: After any Quick Chat reply, turn the conversation into a live Mermaid diagram (**`Diagramar resposta`**), fact-check online (**`Conferir na Web`**), build an HTML comparison card (**`Card comparativo`**), escalate to L3 reasoning (**`Aprofundar`**), or condense to 3 bullets (**`Mais direto`**) in 1 click.

## [2.3.2] — 2026-12-10

### Added
- **Prism Quick Chat AI (`⌥⇧Space`)**: Global shortcut that opens a clean, empty, immediately focused Prism chat card from anywhere on macOS — press `⌥⇧Space`, type your question, and hit `Enter` with zero friction (plus `⌘N` inside Prism for a fresh Quick Chat).
- **1-Click Live Web Research (`Web` / `/web`)**: Toggle live web search directly in the Quick Chat starter or command bar (or prefix any prompt with `/web`, `/pesquisa`, `/visual`, or `/clip`). Codex CLI L3 turns automatically enable native `--search` live web lookup with clean source links.
- **Direct Ask & Web Search from `⌘⇧K` Command Palette**: Typing any question directly into `⌘⇧K` now offers instant **`Perguntar ao Prism`** (`L1 Fast`) and **`Pesquisar na Web (Prism)`** (`L3 Web`) rows, plus `⌥⇧Space` Quick Chat at the top of Quick Actions.

### Improved
- **Pure Quick Chat Prompts & Multi-Turn Stability**: Fixed empty-source chats so `PrismPromptBuilder` never wraps direct questions in an empty `SELECTED TEXT` block or reverts follow-up turns to summary mode, and auto-titles Quick Chat sessions in history from your question.
- **Special Key `keyEquivalent` Formatting**: Fixed `HotkeyDescriptor.keyEquivalent` for `Space` (`" "`), `Return`, `Escape`, `Tab`, and `Delete` so macOS menubar items render `⌥⇧Space` cleanly.

## [2.3.1] — 2026-12-10

### Added
- **Persistent SHA-256 Content Cache (Prism Card, Spatial Stage & YouTube)**: Re-running `⌘⇧E` or `⌥⇧E` on text, screenshots, or YouTube videos you already analyzed now loads **instantly in `0ms`** from disk-backed caches (`PrismContentFingerprint`, `PrismStagePlanCache`, `PrismYouTubeTranscriptCache`) with a 1-click **`Re-executar` / `Cached ↻`** button whenever you want a fresh run.
- **1-Click Hide (`Esconder · ⌥⌘E`) While Running**: Added a dedicated `eye.slash` hide control in both the Prism Card header and Spatial Stage Dock, plus a prominent **`Esconder · ⌥⌘E`** pill inside the live thinking/streaming bar so you can tuck Prism into the background while it finishes generating.
- **Compact Prism Shortcuts Helper (`?`)**: Added a clean `questionmark.circle` popover in both Prism Card and Spatial Stage Dock listing Prism's most useful global and in-window shortcuts.

### Improved
- **Command Palette (`⌘⇧K`) Zen Redesign**: Slimmed to `580 × 412`, removed visual clutter (no counter pill, no redundant `Esc` box, no stacked double footer, hidden category bar until searching/filtering), and replaced the 50-item wall on open with a calm curated view (`6` Quick Actions with clean keycaps + `3` Recent items).

## [2.3.0] — 2026-12-10

### Added
- **Hub Calm Radar (`MiniBoxCalmRadar`)**: Serene 1-row status strip at the top of the MiniBox Hub (`⌘⇧M`) surfacing live clickable signals (`Act Today` / `Decide` in Digest, unread `Breaking`/`Urgent` alerts in Ticker, and recent Prism sessions) — or displaying *"Tudo tranquilo — nada precisa de você agora"* when everything is clear.
- **Interactive Action Toasts & 1-Click Undo (`Desfazer`)**: Upgraded `ToastHUD` with clickable pill actions, powering 4.4-second Undo (`Desfazer`) across Prism session deletion, Digest archive/delete/clear, and Ticker dismiss/clear, plus interactive **"Abrir (⌥⌘E)" / "Mostrar (⌥⌘E)"** notifications whenever a hidden Prism Card or Spatial Stage finishes generating in the background.
- **Spatial Stage 10/10 Upgrades (`⌥⇧E`)**:
  - Per-layout & per-display container frame memory (`minibox.prism.stageSavedFrames`) that remembers your custom panel positions/sizes across reopens and resets cleanly on **Re-align**.
  - Subtle toggleable Zen backdrop dimmer (`minibox.prism.stageZenDimmer`) for `Theater` & `3D Deck` (never dimming `Orbit` or `Focus Rail`).
  - Keyboard fluency: `Tab` / `Shift+Tab` cycles focus across Stage panels and `⌘C` copies the focused card.
- **Natural-Intent Command Palette (`⌘⇧K`)**: PT-BR + EN synonym/intent expansion (`"esconder"`, `"ouvir"`, `"print"`, `"resumo"`, `"fila"`, `"war room"`) plus a clean daily shortcuts footer strip (`⌘⇧E`, `⌥⌘E`, `⌘⇧X`, `⌘⇧D`).

### Improved
- **Prism Card Chrome Diet (`⌘⇧E`)**: Streamlined the Prism titlebar to calm primary controls (`Calm/Chat`, `Pin`, `Spatial Stage`, `Close`) while grouping secondary handoffs & utilities (`Audio Brief`, `Digest`, `Ticker`, `Copy`, `Zoom`) into a crisp overflow menu.
- **Consistent Keyboard Ergonomics**: Standardized `⌘F` (focus search), `Esc` (clear filter first), `↑/↓` (list navigation), and `⌘C` (copy selected item) across Prism Card, Digest, and Ticker.

## [2.2.5] — 2026-12-10

### Added
- **Toggle Prism Window Visibility (`⌥⌘E`)**: Global shortcut (customizable in Settings → Shortcuts) and Menu Bar action to smoothly hide or show the active Prism Floating Card (`⌘⇧E`) or Spatial Stage (`⌥⇧E`) without closing or cancelling the live session — and automatically reopen the most recent session if no Prism window is currently open.

## [2.2.4] — 2026-12-10

### Added
- **Versioned Pre-Commit & Pre-Push Hooks (`.githooks/` + `./scripts/setup.sh`)**: Single-command onboarding configures `core.hooksPath = .githooks` so every contributor and AI agent gets instant **pre-commit** deterministic checks (`~0.3s`: structure, AppKit/Swift6 hazards, secrets, Rule R01/R02/R06) before commits are created, plus fast diff-aware **pre-push** unit tests.
- **Automated Squash Auto-Merge → Auto-Release (`.github/workflows/auto-merge.yml`)**: Automatically enables native GitHub Squash Auto-Merge on trusted/maintainer-labeled PRs as soon as all 3 required deterministic gates pass (`Structure Validation`, `macOS Build, Test & Package`, `PR Requirements Check`), seamlessly triggering verified Auto-Release on merge to `main`.

### Fixed
- **Avoid Unsolicited macOS Permission Prompts (#1 by @GabrielFerrarini)**:
  - Run every Codex CLI invocation in Prism & shared `MiniBoxAI` inside an isolated `0o700` per-request temporary directory (`MiniBoxCodexWorkspace`) instead of inheriting LaunchServices' `/` working directory, eliminating unsolicited macOS Downloads / Media Library TCC prompts.
  - Switch `Permissions.checkScreenRecordingAccess()` back to non-prompting `CGPreflightScreenCaptureAccess()` on Hub/Settings focus, and surface real ScreenCaptureKit errors in `ScreenCaptureService` instead of firing duplicate permission prompts.
- **Release Version Resolution & Branch Protection Alignment**: Restored exact required status check job names (`Structure Validation`, `macOS Build, Test & Package`, `PR Requirements Check`) and fixed `release.yml` to honor explicit `VERSION` patch bumps (`max(VERSION, latest_patch + 1)`).

## [2.2.3] — 2026-12-10

### Added
- **4-Layer Deterministic CI, PR Review & Pre-Deploy Gate**:
  - **L0 Static & AppKit Hazard Auditor (`scripts/deterministic-audit.py`, `< 200ms`)**: Zero-dependency Python 3 scanner catching AppKit `CALayer.anchorPoint` frame drift, `NSPanel` missing `hidesOnDeactivate = false`, `NSApp.orderedWindows` with `NSPanel`, `Process` stdin `SIGPIPE` hazards, unscoped Rule R06 `UserDefaults` keys, `WKWebView` sandbox leaks, secrets/local paths, crash hazards, test-directory pollution, and `VERSION` ↔ `CHANGELOG.md` drift.
  - **L1 Tiered Speed & Diff-Aware Tests**: `./scripts/ai-verify.sh --quick` (`~0.4s`), `--fast` (`~3–8s`, diff-aware `swift test --filter` + optional `pre-push` hook via `./scripts/install-hooks.sh`), and `.build` caching in GitHub Actions (`ci.yml` + `release.yml`).
  - **L2 Headless Live Binary `--smoke-check`**: Built directly into `MiniBox` (`dist/MiniBox.app/Contents/MacOS/MiniBox --smoke-check`) to verify Mach-O boot, `com.tiago.minibox` bundle ID, SemVer, `MiniAppContractValidator`, zero hotkey collisions (including system shortcuts), MCP tool JSON schemas, and SF Symbols in `< 300ms` before deploy.
  - **L3 Pre-Deploy Release Verifier & Sticky PR Review Bot**: `scripts/verify-release-artifact.sh` simulates the real `MiniBoxUpdater` install flow (`shasum -a 256 -c` + `ditto -xk` unzip + post-unzip strict `codesign` + live `--smoke-check`), and `pr-checks.yml` posts one idempotent Deterministic Review Scorecard comment with Deploy Risk Tier (`LOW` / `MEDIUM` / `HIGH`).

### Fixed
- **Core SIGPIPE & ToastHUD Stability** (caught immediately by the new L0 auditor): Guarded `MiniBoxAI.runProcess` stdin pipes with `F_SETNOSIGPIPE` + async writes so early-exiting CLI subprocesses never abort MiniBox, and set `hidesOnDeactivate = false` on `ToastHUD`'s `NSPanel` so global-hotkey toasts stay reliably visible when MiniBox is in the background.

## [2.2.2] — 2026-12-10

### Improved
- **Smart Content-Aware Stage Containers & Free Resizing (`⌥⇧E`)**: Stage cards now automatically size to the real brief content (compact for concise Signal briefs without dead empty space, taller for rich 5–6 card Insights & Actions) across `Orbit`, `3D Deck`, `Focus Rail`, and `Theater`, and every Stage panel is now freely resizable from its edges/corners with live-tracking optical connectors and a subtle corner grip.
- **Easy Language Selector & User Default Respect**: Spatial Stage now respects your saved default language (`PT-BR` / `EN` / `Auto`) from the moment it opens, and exposes a 1-click language pill (`PT-BR ▾` / `EN ▾` / `Auto ▾`) right next to the Voice button in the Dock so you can choose or persist your default before speaking.

### Fixed
- **Voice Never Reloads Cards**: Isolated narration border state and per-button loading spinners from Stage card containers, and made switching the Dock language reload **only** the voice script/audio (never wiping, flickering, or re-composing Signal/Insights cards; explicit card re-briefing remains opt-in inside the menu). Also replaced the Dock UI-sound toggle icon (`bell`) so it no longer conflicts visually with Voice controls.

## [2.2.1] — 2026-12-10

### Fixed
- **Prism Spatial Stage Rendering & Hit-Testing (`⌥⇧E`)**: Replaced AppKit `CALayer.anchorPoint` mutation (which shifted 75% of every Stage panel's content off-window, broke drag handles, and clipped the Dock's Close button) with native SwiftUI `.rotation3DEffect` + `.scaleEffect` motion state and clipped glass blur inside `PrismStageGlassCard`.
- **Stage Connector Layering & Clarity**: Lowered the connector overlay strictly below `.floating` panels (`NSWindow.Level.floating - 1`), refined tethers to subtle `0.9pt` optical filaments, and removed the center-crossing `Signal → Insights` arc in `Orbit` so the center workspace stays completely clear.
- **Card Ergonomics & Language Consistency**: Added smooth bottom-edge scroll fades with native scroll indicators, subtle drag-grip icons in panel headers, clean markdown stripping in `Context` excerpts, visible Speak/Copy controls at rest, and same-language status label enforcement so English briefs never receive Portuguese status pills.

## [2.2.0] — 2026-12-10

### Added
- **Prism Spatial Stage (`⌥⇧E`)**: Multi-window 3D animated evolution of Prism over your live desktop with 4 morphable spatial formations (`Orbit`, `3D Deck`, `Focus Rail`, `Theater`), click-through luminous Bezier connector tethers (0% CPU at rest, live multi-monitor & drag tracking), procedural `AVAudioEngine` micro-sounds with route-change recovery, integrated neural voice narration (`SpeechEngine` PT-BR / EN-US), 1-click tailored contextual options, a flat razor-sharp live Assistant Dock, MCP tool `prism_stage_open`, and single-owner lossless handoff with Full Prism Card (`⌘⇧E`).
- **Digest Queue Search & Sort (`DigestTool`)**: Instant capsule search bar (title, TL;DR, action required, source, key points), 1-click `Priority` / `Newest First` toggle persisted under `minibox.digest.sortOrder`, 1-click Copy Action / Copy TL;DR micro-button on ready cards, and a clean empty-search state.

### Fixed
- **Ticker Idempotent Dedupe & Atomic Clear Read (`TickerTool`)**: Preserve read state and timestamps on unchanged RSS/dedupe re-polls (avoiding unnecessary disk writes and resurrected read items), and batch `Clear Read` into a single atomic save.
- **SnapShot Gallery Preview Cache & Keyboard Ergonomics (`SnapShotTool`)**: Cache 1200px Inspector previews to eliminate main-thread Retina PNG decode jank on mouse hover, keep Inspector selection synced with filter queries (`filename` + `dimensionsLabel`), and add `⌘F` (focus filter), `Esc` (clear), and `⌘C` (copy active screenshot).
- **Prism Reliability & Sandboxing (`PrismTool`)**: Prevent CLI stdin pipe deadlocks and `SIGPIPE` on long transcripts with `F_SETNOSIGPIPE` + async writes + real subprocess cancellation; render generated HTML/SVG visually sandboxed without JS or external navigation; guard Mermaid repair to the exact source/turn that failed; isolate `SpeechEngine` playback & MP3 attachments by owner.

## [2.1.7] — 2026-12-10

### Added
- **1-Click Prism History Filters**: Compact single-click `All` · `YouTube` · `Transcript` · `Snap` filter pills in both the Prism floating card history rail and the Prism Hub Sessions tab, with live counts and kind icons.

### Fixed
- **Prism Video Persistence**: `⌃⇧T` (Prism → Ticker Stream) now saves distilled videos and transcripts into Prism history; YouTube sessions preserve their real video title instead of being overwritten by AI meta-text; pasting a YouTube URL into the Scratchpad auto-fetches its transcript; cancelling mid-stream saves partial progress.
- **Zero Test Pollution**: `PrismSessionStore` isolates its root directory automatically during unit test runs so `swift test` never writes fixture sessions into the user's real history.

## [2.1.6] — 2026-12-10

### Added
- **Prism → Ticker Stream (`⌃⇧T`)**: Silently distills selected text, clipboard content, or YouTube URLs into a crisp 1-line headline + bullet details and broadcasts them to the live Ticker HUD with a configurable TTL (`15m`–`2h`, default `45m`).

### Fixed
- **Prism & SnapShot Floating Panel Disappearing Bug**: Fixed `NSPanel.hidesOnDeactivate` defaulting to `true` so pinned Prism cards and SnapShot pins stay reliably visible when switching apps; added persistent pin state, `Esc` protection when pinned, frame memory, and smooth fade-in/fade-out animations.
