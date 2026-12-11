# MiniBox v2.6.0 Architecture Spec — Quick Assistant & Dynamic Multi-Surface HUD Director

> **Status:** Implementation-ready follow-on architecture built directly on top of MiniBox `v2.5.0` (Two-Way AI Ticker + Prism Quick Chat).
> **Design Goal:** Let the user talk naturally to a lightweight **Quick Assistant** inside Prism Quick Chat (`⌥⇧Space`) or Ticker Mission Control to dynamically split, route, style, and adapt **multiple simultaneous Ticker HUD surfaces** across the macOS desktop — with live context-aware presets, visual preview, 1-click Apply, and instant Undo — while strictly preserving MiniBox's modular guardrails (`minibox.rules.json` R01–R08, zero external SPM deps, Swift 6 strict concurrency).

---

## 1. Product Concept — "Quick Assistant" Mode

### 1.1 Where It Lives (Zero New App to Learn)
Instead of building a separate chat app, **Quick Assistant** plugs directly into MiniBox's existing surfaces:

1. **5th On-the-Fly Mode in Prism Quick Chat (`⌥⇧Space`):**
   - Extends `PrismChatMode` in `Sources/PrismTool/PrismModels.swift` alongside `.fast` (`⌘1`), `.web` (`⌘2`), `.visual` (`⌘3`), and `.deep` (`⌘4`) with:
     - `.assistant` — Title: **`Assistente`**, Shortcut: **`⌘5`**, Symbol: `rectangle.3.group`, Accent: Broadcast Sky (`Color(red: 0.24, green: 0.62, blue: 0.88)`).
   - Inherits Prism's floating glass card, `⌘M` on-the-fly Model/Harness/Effort switcher (works with local Splash/Qwen, Ollama, Codex CLI, Claude CLI, OpenAI, Anthropic, Gemini), and persistent session history/memory.
2. **1-Click Launch from Ticker Surfaces:**
   - **Ticker HUD control cluster:** Compact `✦` button (`Organizar HUD com IA`) on any active HUD surface.
   - **Ticker Mission Control (`TickerWarRoomView`) & Design Studio (`TickerMainView`):** `"Assistente de Layout"` button in the toolbar.
   - **Calm Radar (`MiniBoxCalmRadar`):** Optional non-intrusive suggestion pill when context signals detect a high-leverage layout improvement.
   - All Ticker entrypoints open Prism directly in `.assistant` mode via `MiniBoxHandoff.shared.openQuickAssistant(...)` — zero cross-module imports (Rule R01).

### 1.2 What Quick Assistant Controls in Natural Language
Supports PT-BR and English instructions covering 5 control domains:

| Domain | Example User Prompts | Target Subsystem |
|---|---|---|
| **Multi-Surface HUD Split** | *"Coloca aprovações no Inbox Stack na direita e deixa notícias no Strip fino no topo"* | `TickerHUDWorkspaceConfig` / `TickerHUDSurfaceSlot` |
| **Routing & Filtering** | *"No Strip do topo mostra só `ai-news` e `tech-news`, sem repetir o que já tá no Inbox"* | `TickerHUDFilterPredicate` + exclusive slot routing |
| **Presets & Context Switch** | *"Entra em Deep Work por 1 hora"* / *"Modo War Room de deploy"* | `TickerWorkspacePreset` + DND timer |
| **Urgency, Sounds & DND** | *"Silencia notícias normais, toca som Hero só pra `approval` e `breaking`"* | `TickerUrgencyRule` / `TickerUrgencyEngine` + `dndEnabled` |
| **Templates & Standing Rules** | *"Cria um template `deploy_gate` com checklist e botões Aprovar/Rollback"* | `TickerTemplateStore` + `TickerAgentInstructions` |

### 1.3 Core Safety Principle: Plan → Visual Preview → 1-Click Apply → Undo
The AI **never blindly scrambles the user's desktop**:
- Every Assistant mutation turn produces a validated `QuickAssistantProposal` rendered natively inside `PrismFloatingCard`.
- The proposal card shows:
  1. **Mini Desktop Layout Schematic** (visualizing where each surface sits on screen + its view mode badge).
  2. **Per-Surface Live Item Preview** (exact count of matching items right now, e.g., *"Inbox Stack (Direita): 3 aprovações · Billboard Strip (Topo): 12 notícias"*).
  3. **Rule / DND Diff Chips** (e.g., `DND: 60 min`, `approval → Som: Hero`, `ai-news → Silencioso`).
  4. **Action Row:** **`Aplicar`** (commits + records undo snapshot) · **`Testar 10s`** (ephemeral live preview that auto-reverts unless confirmed) · **`Desfazer`** (1-click rollback after apply).

---

## 2. Multi-Surface HUD Composition Model

### 2.1 Architecture Principle: One Store, Many Filtered Surfaces
`TickerStore.shared` (`@Observable`) remains the **single source of truth** for items, feeds, and interactions. Zero store duplication, zero duplicated timers, zero duplicated inspect popovers.

```mermaid
flowchart LR
    Store["TickerStore.shared\n(Single @Observable Store)"]
    Config["TickerConfigStore.shared\n(workspaceConfig + urgencyRules)"]
    Router["TickerSurfaceRouter\n(Pure filter + claim-dedupe)"]
    Ctrl["TickerHUDController\n(surfacePanels: [SlotID: TickerHUDPanel])"]

    Store --> Router
    Config --> Router
    Router --> S1["Slot 1: Top Billboard Strip\n(ai-news, tech-news · excludeClaimed=true)"]
    Router --> S2["Slot 2: Right AI Inbox Stack\n(pendingActionsOnly + deploys · order=0)"]
    Router --> S3["Slot 3: Bottom-Left Calm Pill\n(monitoring, progress · order=1)"]
    Ctrl --> S1
    Ctrl --> S2
    Ctrl --> S3
```

### 2.2 Core Swift 6 Data Models (`Sources/TickerTool/TickerWorkspaceModels.swift`)

All models are `Codable`, `Equatable`, `Sendable`, and backwards-compatible with `v2.5.0`.

```swift
import Foundation
import MiniBoxCore

/// Screen anchor geometry for a single HUD surface slot.
public enum TickerHUDSurfaceAnchor: Codable, Equatable, Sendable {
    case topEdge
    case bottomEdge
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case rightRail
    case leftRail
    case floatingCustom(x: Double, y: Double, width: Double, height: Double?)
}

/// Target display selection for multi-monitor macOS setups.
public enum TickerScreenTarget: Codable, Equatable, Sendable {
    case primary
    case activeCursor
    case secondary
    case displayID(UInt32)
}

/// Deterministic item predicate attached to a single HUD surface slot.
public struct TickerHUDFilterPredicate: Codable, Equatable, Sendable {
    /// Normalized channel slugs to include. Empty = all non-muted channels.
    public var includeChannels: [String] = []
    /// Normalized channel slugs explicitly excluded from this surface.
    public var excludeChannels: [String] = []
    /// Built-in or custom template IDs (e.g. "approval", "decision", "diff_review").
    public var templates: [String] = []
    /// Custom `TickerItem.messageType` values (e.g. "deploy", "metric", "rss").
    public var messageTypes: [String] = []
    /// Exact source labels (e.g. "Claude", "Codex", "CI", "Hacker News"). Empty = all.
    public var sources: [String] = []
    /// Minimum priority threshold (`normal` <= `urgent` <= `breaking`).
    public var minPriority: TickerPriority? = nil
    /// Only items with an open/pending interactive card (`item.hasPendingInteraction`).
    public var pendingActionsOnly: Bool = false
    /// Only unread items (`!item.isRead`).
    public var unreadOnly: Bool = false
    /// Only pinned items (`item.isPinned`).
    public var pinnedOnly: Bool = false
    /// When true, items already matched by a higher-priority slot (lower `routingOrder`)
    /// are omitted from this surface so alerts aren't duplicated across HUDs.
    public var excludeClaimedByEarlierSlots: Bool = true
}

/// Optional per-surface visual & behavior overrides (nil inherits global TickerConfigStore defaults).
public struct TickerHUDSurfaceStyle: Codable, Equatable, Sendable {
    public var appearanceTheme: TickerAppearanceTheme? = nil
    public var accentSwatch: TickerAccentSwatch? = nil
    public var density: TickerDensity? = nil
    public var displayMode: TickerDisplayMode? = nil
    public var speed: TickerSpeed? = nil
    public var opacity: Double? = nil
    public var widthFraction: Double? = nil
    public var maxVisibleCards: Int? = nil          // For AI Inbox Stack (clamped 1...6, default 3)
    public var hideWhenEmpty: Bool = false          // Auto-collapse surface when 0 items match
}

/// One live desktop HUD surface fed by TickerStore.shared.
public struct TickerHUDSurfaceSlot: Identifiable, Codable, Equatable, Sendable {
    public var id: String                           // Stable slug, e.g. "slot-approvals", "slot-news"
    public var title: String                        // Human label, e.g. "Approvals Inbox", "News Strip"
    public var viewMode: TickerHUDViewMode          // .billboardStrip | .aiInboxStack | .calmPill (from v2.5.0)
    public var anchor: TickerHUDSurfaceAnchor
    public var screen: TickerScreenTarget = .primary
    public var routingOrder: Int                    // Lower number claims items first when deduping
    public var isEnabled: Bool = true
    public var filter: TickerHUDFilterPredicate = .init()
    public var style: TickerHUDSurfaceStyle = .init()
}

/// Complete multi-surface HUD workspace configuration persisted under `minibox.ticker.workspaceConfig`.
public struct TickerHUDWorkspaceConfig: Codable, Equatable, Sendable {
    public static let maxSurfaces = 4               // Hard ergonomic cap to keep macOS calm
    public var schemaVersion: Int = 1
    public var activePresetID: TickerWorkspacePresetID? = nil
    public var name: String = "Default"
    public var surfaces: [TickerHUDSurfaceSlot]
    public var dndUntil: Date? = nil                // Optional auto-expiring DND session
    public var updatedAt: Date = Date()
}
```

### 2.3 Pure Surface Routing Algorithm (`TickerSurfaceRouter`)
A pure, unit-testable function computes the exact `[TickerItem]` list for every enabled surface in a single pass:

```swift
public enum TickerSurfaceRouter {
    /// Routes `store.activeItems` across enabled slots sorted by `routingOrder`.
    /// Guarantees O(N * S) where S <= 4, zero side effects, and deterministic deduplication.
    public static func route(
        items: [TickerItem],
        mutedChannels: Set<String>,
        workspace: TickerHUDWorkspaceConfig
    ) -> [String: [TickerItem]]
}
```

**Matching rules (per slot, evaluated in ascending `routingOrder`):**
1. Drop items whose `channel` is in `mutedChannels` **unless** `item.hasPendingInteraction` AND `slot.filter.pendingActionsOnly == true` (safety invariant: explicit approval stacks are never silently blinded by a muted channel).
2. If `slot.filter.excludeClaimedByEarlierSlots` is `true`, skip items whose `id` is already in `claimedItemIDs`.
3. Evaluate predicate conjunction (`includeChannels`, `excludeChannels`, `templates` matching `item.interaction?.templateID`, `messageTypes` matching `item.messageType`, `sources`, `minPriority` using `priority.sortRank <= min.sortRank`, `pendingActionsOnly`, `unreadOnly`, `pinnedOnly`).
4. Add matched item IDs to `claimedItemIDs` and store the slice under `result[slot.id]`.

**Example 3-Surface Composition (Zero Duplication):**
- **Slot 0 (`slot-approvals`, `routingOrder: 0`):** `AI Inbox Stack` @ `.rightRail` — `pendingActionsOnly: true` OR `channels: ["deploys"]`, `maxVisibleCards: 4`, `hideWhenEmpty: true`.
- **Slot 1 (`slot-monitoring`, `routingOrder: 1`):** `Calm Pill` @ `.bottomLeft` — `channels: ["monitoring", "status"]`, `messageTypes: ["progress", "heartbeat"]`.
- **Slot 2 (`slot-news`, `routingOrder: 2`):** `Billboard Strip` @ `.topEdge` — `channels: ["ai-news", "tech-news", "rss"]`, `excludeClaimedByEarlierSlots: true`, `density: .slim`, `displayMode: .calmFade`.

### 2.4 Multi-Panel `TickerHUDController` Lifecycle & v2.5.0 Backwards Compatibility
- `TickerHUDController` upgrades its single `private var hudPanel: TickerHUDPanel?` to:
  - `private var surfacePanels: [String: TickerHUDPanel] = [:]`
  - `private var sharedInspectPanel: TickerItemInspectPanel?` (anchors dynamically to whichever `slot.id` panel triggered the click!)
  - `private var sharedExpiryTimer: Timer?` (single 30s timer prunes expired items + expires timed `dndUntil` sessions).
- Every `TickerHUDPanel` retains `APPKIT-002` invariants: `hidesOnDeactivate = false`, `level = .statusBar`, `styleMask = [.borderless, .nonactivatingPanel]`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`.
- **Edge Collision Avoidance:** When two slots share the same display and adjacent edges (e.g., `.topEdge` strip + `.rightRail` stack), `TickerHUDLayoutSolver` automatically insets the vertical rail below the top strip's `barHeight + 8pt` gap so panels never overlap.
- **Zero-Break Migration from v2.5.0:** If `UserDefaults` has no `minibox.ticker.workspaceConfig`, `TickerConfigStore` synthesizes a 1-slot workspace directly from `hudViewMode`, `position`, `focusFilter`, `density`, and `displayMode`. Toggling single-surface controls in Design Studio continues updating Slot 0 seamlessly.

---

## 3. Context-Aware Layout Presets & Proactive Suggestions

### 3.1 Built-In Smart Workspace Presets (`TickerWorkspacePresetID`)

| Preset ID | Display Name | Surfaces Composition | Urgency / DND Policy | Best Context |
|---|---|---|---|---|
| `deep_work` | **Deep Work** | 1 surface: `.bottomLeft` **`Calm Pill`** (`pendingActionsOnly: true` or `minPriority: .breaking`, `hideWhenEmpty: false`) | Mute `normal` news sounds; `wakeHUD` only on `approval` & `breaking` | Coding IDE / Terminal active, high focus, no active incident storm |
| `deploy_war_room` | **Deploy & War Room** | 2 surfaces: `.topEdge` **`Billboard Strip`** (`deploys`, `incidents`, `status`, `alerts`; `.compact`, `.scroll`) + `.rightRail` **`AI Inbox Stack`** (`pendingActionsOnly: true`, `templates: ["approval", "diff_review"]`, `maxVisibleCards: 4`) | `Hero` sound on `breaking`/`approval`, `Glass` on `deploy` updates; `tech-news`/`ai-news` excluded | Active breaking/deploy alert or `diff_review` / `approval` burst |
| `multi_agent_triage` | **Multi-Agent Triage** | 3 surfaces: `.rightRail` **`AI Inbox Stack`** (`pendingActionsOnly: true`, `routingOrder: 0`) + `.bottomLeft` **`Calm Pill`** (`templates: ["progress"]`, `channels: ["agents", "monitoring"]`, `routingOrder: 1`) + `.topEdge` **`Billboard Strip`** (remaining unread items, `.slim`, `excludeClaimed: true`, `routingOrder: 2`) | Distinct sounds per template (`approval` → `Hero`, `decision` → `Ping`, `progress` → `Off`) | Multiple parallel agents (Claude/Codex/T3) with ≥ 2 pending actions + ongoing progress |
| `morning_briefing` | **Morning Briefing** | 2 surfaces: `.topEdge` **`Billboard Strip`** (`ai-news`, `tech-news`, `rss`, `radar`; `.editorial`, `.calmFade`, `.slow`) + `.topRight` **`Calm Pill`** (`pendingActionsOnly: true` or `minPriority: .urgent`, `hideWhenEmpty: true`) | Soft sounds only (`Purr` for urgent, `Off` for news) | Morning window (06:00–11:00) with unread RSS/news backlog |

Users can also save any Assistant-generated composition as a named custom workspace under `minibox.ticker.savedWorkspaces`.

### 3.2 Lightweight Local Context Signals (`TickerContextSignals`)
100% local, zero permissions required (no Accessibility / Screen Recording APIs), zero external network calls:

```swift
public enum TickerAppFocusCategory: String, Codable, Sendable {
    case codingIDE      // Xcode, Cursor, VS Code, Windsurf, Zed, JetBrains
    case terminal       // Ghostty, iTerm2, Warp, Terminal, Kitty, Alacritty
    case browser        // Safari, Chrome, Arc, Dia, Firefox, Brave
    case communication  // Slack, Discord, Mail, Messages, Telegram, WhatsApp
    case meeting        // Zoom, Meet/Teams Electron, FaceTime, Loom
    case other
}

public enum TickerTimeOfDayBucket: String, Codable, Sendable {
    case morning        // 06:00–11:29
    case workday        // 11:30–17:59
    case evening        // 18:00–22:29
    case lateNight      // 22:30–05:59
}

public struct TickerContextSignals: Codable, Equatable, Sendable {
    public let pendingApprovalsCount: Int
    public let pendingDecisionsCount: Int
    public let breakingItemsCount: Int
    public let urgentItemsCount: Int
    public let unreadNewsCount: Int
    public let activeDeployOrIncidentCount: Int
    public let distinctActiveAgentSources: Int
    public let channelCounts: [String: Int]
    public let timeOfDay: TickerTimeOfDayBucket
    public let frontmostAppCategory: TickerAppFocusCategory
    public let screenCount: Int
    public let dndEnabled: Bool
}
```

- `frontmostAppCategory` uses a static `bundleIdentifier` prefix table via `NSWorkspace.shared.frontmostApplication?.bundleIdentifier` (instant, read-only, zero privacy prompt).
- Evaluated on a debounced 15-second coalesced check (and immediately on `TickerStore.onItemPosted` for breaking/pending spikes).

### 3.3 Proactive Suggestion Engine (`TickerWorkspaceSuggestionEngine`)
Pure deterministic rules — **zero LLM cost** until the user explicitly opens Quick Assistant:

| Trigger Condition | Suggested Action | Localized Rationale Example |
|---|---|---|
| `pendingApprovalsCount >= 2 && unreadNewsCount >= 5` and current workspace has 1 surface | Split into `multi_agent_triage` or custom 2-surface (`AI Inbox Stack` right + silent `Billboard Strip` top) | *"Você tem 3 aprovações pendentes e 12 notícias — quer separar aprovações no Inbox Stack à direita e deixar notícias silenciosas no Strip?"* |
| `breakingItemsCount >= 1 || activeDeployOrIncidentCount >= 2` and preset != `deploy_war_room` | Switch to `deploy_war_room` | *"Incidente/deploy ativo detectado — ativar layout Deploy & War Room?"* |
| `frontmostAppCategory == .meeting` and HUD has scrolling strip visible | Switch to `deep_work` (`Calm Pill` + DND 45m) | *"Reunião detectada — recolher Ticker para Calm Pill silencioso?"* |
| `timeOfDay == .morning && unreadNewsCount >= 6 && pendingApprovalsCount == 0` | Switch to `morning_briefing` | *"Bom dia — 14 notícias novas. Ativar Morning Briefing (Calm Fade no topo)?"* |
| `frontmostAppCategory in [.codingIDE, .terminal]` and `breakingItemsCount == 0 && pendingApprovalsCount == 0` and > 1 surface active | Switch to `deep_work` | *"Tudo tranquilo enquanto você coda — recolher para Deep Work?"* |

**Anti-Nag Guardrails:**
- Per-suggestion-key cooldown: **30 minutes** after dismiss; **60 minutes** after apply.
- Never opens a modal or steals focus; publishes at most **1** `.calm` signal to `MiniBoxCalmRadar` + appears as the top 1-click suggestion chip when Quick Assistant opens.

---

## 4. Rule R01-Compliant Bridge (`PrismTool` ↔ `TickerTool`)

### 4.1 Strict Module Dependency Graph (`minibox.rules.json` R01 & R02)

```mermaid
flowchart TB
    subgraph Core["MiniBoxCore (Pure — Zero *Tool Imports, R02)"]
        MCPReg["MiniBoxMCPRegistry.shared\ninvoke(name:arguments:) async"]
        Handoff["MiniBoxHandoff.shared\nonOpenQuickAssistant(QuickAssistantLaunchContext)"]
        AI["MiniBoxAI\n(Shared multi-provider LLM runner)"]
        Radar["MiniBoxCalmRadar.shared"]
    end

    subgraph Prism["PrismTool (Cannot import TickerTool, R01)"]
        Card["PrismFloatingCard\n(.assistant mode / ⌘5)"]
        Coord["PrismQuickAssistantCoordinator\n(Snapshot → LLM → Preview → Apply/Undo)"]
        PropUI["QuickAssistantProposalCard\n(Desktop Schematic + Diff + Apply/Undo)"]
    end

    subgraph Ticker["TickerTool (Cannot import PrismTool, R01)"]
        Director["TickerWorkspaceDirector\n(Validate, Preview, Apply, Undo Ring)"]
        HUD["TickerHUDController\n(Multi-panel surface manager)"]
        Suggest["TickerWorkspaceSuggestionEngine"]
        MCP["TickerMCPHandler\n(External HTTP/Tailscale MCP)"]
    end

    Card --> Coord
    Coord -->|"1. Read status & preview/apply/undo"| MCPReg
    Coord -->|"2. Structured JSON proposal"| AI
    Coord --> PropUI
    Ticker -->|"Registers ticker_workspace_* tools"| MCPReg
    MCPReg -->|"Dispatches in-process"| Director
    Director --> HUD
    Suggest --> Radar
    Ticker -->|"Opens Quick Assistant"| Handoff
    Handoff -->|"Presents Prism Card in .assistant mode"| Card
    MCP -->|"Exposes same tools to Claude/Codex"| Director
```

### 4.2 Pure `MiniBoxCore` Contract Additions (Minimal & Generic)
Add to `Sources/MiniBoxCore/MiniBoxHandoff.swift` (pure Foundation types only, zero Ticker/Prism terminology leaking):

```swift
public struct QuickAssistantLaunchContext: Equatable, Sendable {
    public let domain: String          // e.g. "ticker_hud"
    public let initialPrompt: String?  // Optional pre-filled user prompt
    public let suggestionID: String?   // Optional proactive suggestion to preview immediately
    public let sourceAppID: String     // e.g. "ticker"

    public init(
        domain: String = "ticker_hud",
        initialPrompt: String? = nil,
        suggestionID: String? = nil,
        sourceAppID: String = "ticker"
    ) { ... }
}
```
On `MiniBoxHandoff`:
- `public var onOpenQuickAssistant: (@MainActor (QuickAssistantLaunchContext) -> Void)?`
- `public var canOpenQuickAssistant: Bool { onOpenQuickAssistant != nil }`
- `@discardableResult public func openQuickAssistant(_ context: QuickAssistantLaunchContext) -> Bool`

### 4.3 MCP Tool Contracts Registered by `TickerTool` in `MiniBoxMCPRegistry.shared`
Because `TickerMCPHandler.allToolDefinitions()` already merges & deduplicates `MiniBoxMCPRegistry.shared.tools`, registering these tools in `TickerMiniApp` simultaneously powers:
1. **In-process Prism Quick Assistant** (`MiniBoxMCPRegistry.shared.invoke(...)` — sub-millisecond, zero HTTP overhead).
2. **External AI agents** (Claude Code, Codex, Antigravity, remote T3 Code over Tailscale Serve).

#### Tool 1: `ticker_workspace_status` (Read-Only)
- **Principal Scope:** Allowed for in-process, loopback, `.tickerOnly`, and `.fullSuite`.
- **Arguments:** `{}`
- **Returns JSON:**
```json
{
  "workspace": { "schemaVersion": 1, "activePresetID": "multi_agent_triage", "name": "Multi-Agent Triage", "surfaces": [ ... ] },
  "surface_counts": { "slot-approvals": 3, "slot-news": 12 },
  "context_signals": {
    "pendingApprovalsCount": 3,
    "unreadNewsCount": 12,
    "breakingItemsCount": 0,
    "timeOfDay": "workday",
    "frontmostAppCategory": "codingIDE",
    "screenCount": 2,
    "dndEnabled": false
  },
  "available_presets": ["deep_work", "deploy_war_room", "multi_agent_triage", "morning_briefing"],
  "active_channels": ["ai-news", "deploys", "agents", "tech-news"],
  "available_templates": ["approval", "decision", "read_ack", "diff_review", "progress"],
  "urgency_rules_count": 5,
  "can_undo": true,
  "top_suggestion": {
    "id": "split-approvals-news",
    "title": "Separar Aprovações & Notícias",
    "rationale": "Você tem 3 aprovações pendentes e 12 notícias — quer separar aprovações no Inbox Stack à direita e deixar notícias silenciosas no Strip?",
    "preset_id": "multi_agent_triage"
  }
}
```

#### Tool 2: `ticker_configure_workspace` (Preview / Apply / Timed Preview / Undo / Preset)
- **Principal Scope:** `preview` allowed for all authenticated principals; `apply` / `preset` / `undo` / `ephemeral_preview` allowed for in-process (`MiniBoxMCPRegistry`), local loopback, and `.fullSuite` principals (blocked for remote `.tickerOnly` principals).
- **Input Schema:**
```json
{
  "type": "object",
  "properties": {
    "mode": {
      "type": "string",
      "enum": ["preview", "apply", "ephemeral_preview", "undo", "preset"],
      "description": "preview validates & returns diff + item counts without mutating; apply commits with undo snapshot; ephemeral_preview applies temporarily for preview_seconds (default 10) then auto-reverts; undo reverts last applied workspace; preset switches to a built-in preset_id."
    },
    "preset_id": {
      "type": "string",
      "enum": ["deep_work", "deploy_war_room", "multi_agent_triage", "morning_briefing"]
    },
    "workspace": {
      "type": "object",
      "description": "Full TickerHUDWorkspaceConfig JSON (1..4 surfaces with viewMode, anchor, screen, routingOrder, filter, style)."
    },
    "urgency_rules_patch": {
      "type": "array",
      "description": "Optional TickerUrgencyRule upserts to apply atomically with the workspace."
    },
    "dnd_enabled": { "type": "boolean" },
    "dnd_minutes": { "type": "integer", "minimum": 1, "maximum": 480 },
    "preview_seconds": { "type": "integer", "minimum": 3, "maximum": 30 },
    "undo_token": { "type": "string" }
  },
  "required": ["mode"]
}
```
- **Returns JSON (`preview` & `apply`):**
```json
{
  "ok": true,
  "mode": "preview",
  "applied": false,
  "undo_token": "ws-undo-8f2a1c",
  "summary": "2 surfaces: Approvals Stack (Right Rail, 3 items) + Silent News Strip (Top Edge, 12 items)",
  "changes": [
    "+ AI Inbox Stack · Direita (pendingActionsOnly, 3 itens)",
    "~ Billboard Strip · Topo (ai-news, tech-news · excludeClaimed, 12 itens)",
    "~ Regra: normal → Som Off"
  ],
  "surfaces_preview": [
    { "id": "slot-approvals", "title": "Approvals", "viewMode": "aiInboxStack", "anchor": "rightRail", "matched_count": 3 },
    { "id": "slot-news", "title": "News", "viewMode": "billboardStrip", "anchor": "topEdge", "matched_count": 12 }
  ],
  "normalized_workspace": { ... }
}
```

#### Tool 3: `ticker_suggest_workspace` (Read-Only)
- Evaluates `TickerWorkspaceSuggestionEngine` on current `TickerContextSignals` and returns ranked `[TickerWorkspaceSuggestion]` with ready-to-preview `workspace` payloads.

#### Tool 4: `ticker_urgency_rules` (Inspect / Mutate Urgency Rules & DND)
- `action: "list" | "upsert" | "delete" | "set_dnd"` — lets Quick Assistant (and external agents with `.fullSuite`) edit `TickerUrgencyRule` rules and DND timers cleanly without rewriting the whole workspace.

### 4.4 End-to-End Quick Assistant Turn Loop (Preview → Apply → Undo)

```
User (⌥⇧Space → ⌘5): "Separa aprovações na direita, notícias no topo silenciosas, DND 45 min"
   │
   ├─► 1. PrismQuickAssistantCoordinator invokes MiniBoxMCPRegistry.invoke("ticker_workspace_status", [:])
   │
   ├─► 2. Builds compact system prompt (live channels, current surfaces, presets, strict JSON schema)
   │      and calls MiniBoxAI.run(...) using session.effectiveProfile (respects ⌘M model/harness/effort!)
   │
   ├─► 3. Extracts fenced ```hud-proposal JSON block (or conversational answer if pure question)
   │
   ├─► 4. Calls MiniBoxMCPRegistry.invoke("ticker_configure_workspace", ["mode": "preview", ...])
   │      → TickerWorkspaceDirector validates bounds (max 4 surfaces, valid anchors, clamped opacity/cards)
   │      → Runs TickerSurfaceRouter dry-run to compute live matched_count per surface
   │
   ├─► 5. Renders QuickAssistantProposalCard inside PrismFloatingCard turn:
   │      • Mini desktop schematic (Top Strip + Right Rail)
   │      • Diff chips & live item counts
   │      • [Aplicar]  [Testar 10s]  [Refinar]
   │
   └─► 6. User clicks [Aplicar]:
          → invoke("ticker_configure_workspace", ["mode": "apply", "workspace": normalized, ...])
          → TickerWorkspaceDirector pushes prior config onto 10-entry TickerWorkspaceUndoStack
          → TickerHUDController animates panel diff (creates/moves/closes only changed slots)
          → Card flips to committed state with 1-click [Desfazer] button (calls mode: "undo")
```

**Fallback Resilience:** If the chosen small local model emits slightly malformed JSON, `PrismQuickAssistantCoordinator` runs a single deterministic repair pass (normalizing aliases like `"right"` → `"rightRail"`, `"strip"` → `"billboardStrip"`, `"stack"` → `"aiInboxStack"`, `"pill"` → `"calmPill"`) inside `TickerWorkspaceDirector.parseLoose(...)` before ever failing — identical to `TickerWidgetBlock.parse(from:)` in `v2.5.0`.

---

## 5. Clean Incremental Build Plan (`v2.6.0` on top of `v2.5.0`)

**Zero rework of `v2.5.0`:**
- Reuses `TickerHUDViewMode`, `TickerUrgencyRule`, `TickerUrgencyEngine`, `TickerInteractionState`, `TickerTemplateStore`, `TickerDynamicCardView`, `TickerMCPHandler`, `PrismChatMode`, `PrismFloatingCard`, `PrismModelSwitcherPopover`, `MiniBoxMCPRegistry`, and `MiniBoxHandoff` as-is.
- All new defaults keys live strictly under `minibox.ticker.*` (Rule R06):
  - `minibox.ticker.workspaceConfig`
  - `minibox.ticker.savedWorkspaces`
  - `minibox.ticker.dismissedSuggestions`

### 5.1 File Manifest

| Module | File | Action | Responsibility |
|---|---|---|---|
| `MiniBoxCore` | `Sources/MiniBoxCore/MiniBoxHandoff.swift` | Edit (+25 lines) | Add `QuickAssistantLaunchContext` + `onOpenQuickAssistant` / `openQuickAssistant(_:)` |
| `TickerTool` | `Sources/TickerTool/TickerWorkspaceModels.swift` | **Create** | `TickerHUDWorkspaceConfig`, `TickerHUDSurfaceSlot`, `TickerHUDFilterPredicate`, `TickerHUDSurfaceAnchor`, `TickerScreenTarget`, `TickerSurfaceRouter`, 4 built-in `TickerWorkspacePresetID` factories |
| `TickerTool` | `Sources/TickerTool/TickerWorkspaceDirector.swift` | **Create** | Validation, loose-JSON parser, dry-run preview/diff builder, apply + 10-step undo ring, ephemeral 10s preview timer, `TickerContextSignals` collector, `TickerWorkspaceSuggestionEngine` |
| `TickerTool` | `Sources/TickerTool/TickerModels.swift` | Edit (+35 lines) | Add `workspaceConfig` + `savedWorkspaces` persistence on `TickerConfigStore` with automatic v2.5.0 1-slot migration |
| `TickerTool` | `Sources/TickerTool/TickerHUDWindow.swift` | Edit (scoped) | Upgrade single `hudPanel` to `surfacePanels: [String: TickerHUDPanel]`, add `TickerHUDLayoutSolver` (edge collision inset + multi-screen anchor math), add compact `✦` Quick Assistant trigger button |
| `TickerTool` | `Sources/TickerTool/TickerMiniApp.swift` | Edit (+90 lines) | Register `ticker_workspace_status`, `ticker_configure_workspace`, `ticker_suggest_workspace`, `ticker_urgency_rules` in `MiniBoxMCPRegistry.shared`; wire `TickerWorkspaceSuggestionEngine` pill into `MiniBoxCalmRadar` |
| `TickerTool` | `Sources/TickerTool/TickerMCPHandler.swift` | Edit (+25 lines) | Enforce `.tickerOnly` read-only vs `.fullSuite` write guard for `ticker_configure_workspace` / `ticker_urgency_rules`; include workspace tools in `TickerInstructionPackBuilder` |
| `TickerTool` | `Sources/TickerTool/TickerWarRoomView.swift` | Edit (+20 lines) | Add `"Assistente de Layout"` button calling `MiniBoxHandoff.shared.openQuickAssistant(...)` + preset quick-switcher menu |
| `PrismTool` | `Sources/PrismTool/PrismModels.swift` | Edit (+25 lines) | Add `PrismChatMode.assistant` (`Assistente`, `⌘5`, `rectangle.3.group`) + `QuickAssistantProposal` Codable DTO (pure Prism view model, no Ticker import!) |
| `PrismTool` | `Sources/PrismTool/PrismQuickAssistantCoordinator.swift` | **Create** | Fetches `ticker_workspace_status` via `MiniBoxMCPRegistry`, builds system prompt, parses ` ```hud-proposal `, calls `preview` / `apply` / `ephemeral_preview` / `undo` |
| `PrismTool` | `Sources/PrismTool/PrismQuickAssistantProposalView.swift` | **Create** | Native SwiftUI proposal card: mini desktop layout schematic, per-surface live item counts, diff pills, `Aplicar` / `Testar 10s` / `Desfazer` buttons, and proactive suggestion quick chips |
| `PrismTool` | `Sources/PrismTool/PrismFloatingCard.swift` | Edit (+60 lines) | Wire `⌘5` shortcut, `.assistant` empty-state suggestion chips, route `.assistant` submissions to `PrismQuickAssistantCoordinator`, render `PrismQuickAssistantProposalView` on turns with a proposal |
| `PrismTool` | `Sources/PrismTool/PrismMiniApp.swift` | Edit (+15 lines) | Subscribe `MiniBoxHandoff.shared.onOpenQuickAssistant` to present Quick Chat pre-selected in `.assistant` mode |
| `Tests` | `Tests/MiniBoxTests/TickerWorkspaceDirectorTests.swift` | **Create** | Unit tests for routing, exclusive claim deduplication, presets, context suggestions, preview/apply/undo, loose JSON normalization, scope security, and v2.5.0 migration |
| `Tests` | `Tests/MiniBoxTests/PrismQuickAssistantTests.swift` | **Create** | Unit tests for `.assistant` mode (`⌘5`), proposal parsing, mock `MiniBoxMCPRegistry` round-trip, and R01 isolation |

### 5.2 Phased Implementation Order (3 Clean Waves)

1. **Wave 1 — Pure Engine & Multi-Surface HUD (`TickerTool`):**
   - Implement `TickerWorkspaceModels.swift`, `TickerWorkspaceDirector.swift`, `TickerConfigStore` migration, and multi-panel `TickerHUDController` with `TickerHUDLayoutSolver`.
   - Land `TickerWorkspaceDirectorTests.swift` green.
2. **Wave 2 — R01 Bridge & MCP Exposure (`MiniBoxCore` + `TickerTool`):**
   - Add `QuickAssistantLaunchContext` to `MiniBoxHandoff`.
   - Register the 4 workspace tools in `MiniBoxMCPRegistry.shared` from `TickerMiniApp`, enforce `.tickerOnly` vs `.fullSuite` scopes in `TickerMCPHandler`, and hook suggestion pills into `MiniBoxCalmRadar`.
3. **Wave 3 — Prism Quick Assistant UI (`PrismTool` + Mission Control Entrypoints):**
   - Add `PrismChatMode.assistant` (`⌘5`), `PrismQuickAssistantCoordinator`, and `PrismQuickAssistantProposalView`.
   - Wire `✦` launch buttons in `TickerHUDWindow` and `TickerWarRoomView`.
   - Land `PrismQuickAssistantTests.swift` and run `./scripts/ai-verify.sh --release-check`.

### 5.3 Verification & Guardrail Checklist
- **R01 Module Isolation:** `deterministic-audit.py` verifies zero `import TickerTool` in `PrismTool` and zero `import PrismTool` in `TickerTool`.
- **R02 Pure Core:** `MiniBoxCore` only adds `QuickAssistantLaunchContext` (Foundation-only `Sendable` struct).
- **R06 Defaults Namespace:** Every new preference key starts with `minibox.ticker.*`.
- **R07 Zero External Deps:** 100% SwiftUI + AppKit + Foundation.
- **R08 Swift 6 Strict Concurrency:** All DTOs/predicates/signals `Sendable`; UI & stores `@MainActor`.
- **APPKIT-002:** Every spawned `TickerHUDPanel` sets `hidesOnDeactivate = false` and passes live `--smoke-check` with zero orphaned windows on hide/revert.
