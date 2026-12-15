# MiniBox — 100% AI-Driven Development & Contributor Rules

> **STOP & READ THIS FIRST.** MiniBox (`tyagow/minibox`) is a **100% AI-built** open-source macOS utility suite.
> Canonical rule file for **Claude Code**, **Codex CLI**, **Cursor**, **Antigravity**, **GitHub Copilot**, and **Devin**.
> Machine-readable mirror: [`minibox.rules.json`](minibox.rules.json).

---

## 0. The 30-Second AI Flow (End-to-End)

```
┌─────────────────────────────────────────────────────────────────────────────┐
│ 1. SYNC        git fetch origin && git pull --rebase origin main            │
│ 2. SCOPE       Pick ONE cohesive feature / fix / mini-app                   │
│ 3. BUILD       Edit ONLY your isolated Sources/<Name>Tool/ (+ MiniBoxCore   │
│                shared APIs — never import sibling *Tool modules!)           │
│ 4. TEST        Add Swift Testing unit tests in Tests/MiniBoxTests/          │
│ 5. VERIFY      ./scripts/ai-verify.sh   ──► MUST print AI_VERIFY=PASS       │
│ 6. COMMIT      Commit small & immediately (never pile up giant branches)    │
│ 7. SHIP        Open PR (with screenshot/GIF if UI) & merge to main          │
│ 8. AUTO-SHIP   GitHub Actions auto-bumps v2.1.X, builds + signs + hashes    │
│                MiniBox.app, publishes GitHub Release ──► every user's       │
│                MiniBox Auto-Updater offers 1-click Update & Relaunch!       │
└─────────────────────────────────────────────────────────────────────────────┘
```

### "What am I doing?" — Instant Routing Table

| Task | Read First | Run / Edit |
|------|------------|------------|
| **Add a brand-new mini-app** | `minibox.rules.json`, `Sources/MiniBoxCore/MiniApp.swift`, `.claude/skills/add-miniapp/SKILL.md` | `./scripts/new-miniapp.sh <Name> ...` → wire `Package.swift` + `MiniBoxCatalog.swift` → implement → `./scripts/ai-verify.sh` |
| **Improve an existing mini-app** | Only `Sources/<That>Tool/` + its test in `Tests/MiniBoxTests/` | Edit inside that module only (Rule R01) → `./scripts/ai-verify.sh` → commit small |
| **Add shared platform capability** | `Sources/MiniBoxCore/` + `Sources/MiniBoxApp/` | Keep `MiniBoxCore` 100% pure (Rule R02 — zero `*Tool` imports) → `./scripts/ai-verify.sh` |
| **Connect two mini-apps together** | `Sources/MiniBoxCore/MiniBoxHandoff.swift`, `MiniBoxEntityShareMenu.swift` | Register `MiniBoxEntityAction` + embed `MiniAppEntityShareMenu` (NEVER cross-import!) |
| **Expose a tool to external AI agents** | `Sources/MiniBoxCore/MiniBoxMCPRegistry.swift` | Register via `MiniBoxMCPRegistry.shared.register(...)` → auto-served on `http://127.0.0.1:4789/mcp` |
| **Add items to Command Palette (`⌘⇧K`)** | `Sources/MiniBoxCore/MiniBoxCommandSearch.swift` | Register via `MiniBoxCommandSearch.shared.registerProvider(id:search:)` |
| **Run AI inference (LLM)** | `Sources/MiniBoxCore/MiniBoxAI.swift`, `MiniBoxAIKeyVault.swift` | Call `MiniBoxAIRunner.shared.complete(...)` (gets all 12 Cloud/Local/CLI providers + Local→Cloud fallback free) |
| **Ship & release changes** | `.claude/skills/ship-and-release/SKILL.md` | `./scripts/ai-verify.sh` → commit small → push/merge to `main` (auto-releases!) or `./scripts/release.sh X.Y.0 --push` |

### `MiniBoxCore` Shared Primitives Cheat Sheet (Reuse — Don't Reinvent!)

- **UI Chrome:** `MiniAppStageContainer`, `MiniAppTabBar`, `MiniAppSectionHeader`, `MiniAppSurface`, `MiniAppActionButton`, `KeycapPill`, `MiniBoxTheme`, `ToastHUD.shared.show(...)`
- **AI & Keys:** `MiniBoxAIRunner.shared`, `MiniBoxAIProfile`, `MiniBoxAIKeyVault.shared`, `MiniBoxAIFallbackStore.shared`
- **Cross-App Bus:** `MiniBoxHandoff.shared`, `MiniBoxEntity`, `MiniAppEntityShareMenu`
- **MCP & Search:** `MiniBoxMCPRegistry.shared`, `MiniBoxCommandSearch.shared`
- **Shortcuts & System:** `HotkeyManager.shared`, `MiniAppRegistry`, `Permissions`, `MiniBoxUpdater.shared`

---

## 1. Mission & Architecture

MiniBox is a native macOS 14+ (Swift 6, AppKit + SwiftUI) modular menu-bar utility suite.
Its architecture separates the host shell from pluggable mini-apps:

```
Sources/
├── MiniBoxCore/      # Shared SDK: MiniApp protocol, MiniBoxContainer & MiniAppTabBar, MiniBoxAI (12 providers + automatic Local→Cloud fallback), MiniBoxAIKeyVault, MiniBoxHandoff & MiniAppEntityShareMenu, MiniBoxMCPRegistry, MiniBoxCommandSearch, MiniBoxUpdater (GitHub Releases auto-update + SHA-256 verification + atomic swap/relaunch), MiniAppRegistry, HotkeyManager, ToastHUD, Permissions, ContractValidator
├── SnapShotTool/     # Mini-app #1: Flameshot-style capture + annotations + auto-save gallery + Ask Prism (⌘I) + MCP snapshot_latest
├── PrismTool/        # Mini-app #2: Interactive AI Studio (⌘⇧E card, ⌃⇧E clipboard, ⌘⇧L 30s neural Audio Brief + MP3 export, Vision, De-Slop, Auto-Visual + Mermaid self-heal, scalable History + Per-Item Memory + System Context loader, Benchmark Lab, MCP prism_open/prism_latest/audiobrief_speak)
├── TickerTool/       # Mini-app #3: Agent decisions & alerts in one window with 2 states, Barra and Inbox (⌥⇧⌘T) + RSS/Atom feeds + private HTTPS streams + AI Agents Instructions Studio + Unified MiniBox MCP Hub (`127.0.0.1:4789/mcp`)
├── <YourName>Tool/   # Every community/AI mini-app lives in its own isolated module here
├── MiniBoxCatalog/   # Single testable registration point for ALL mini-apps
└── MiniBoxApp/       # Host shell: top Menu Bar item, native sidebar Hub (⌘⇧M), Unified Command Palette (⌘K / ⌘⇧K), Settings (AI Providers & Fallback, Shortcuts)
Tests/
└── MiniBoxTests/     # Unit tests + automated MiniAppContractTests (validates every registered mini-app)
```

---

## 2. Hard Invariants (MUST / MUST NOT)

Every PR is checked by `./scripts/validate-structure.sh`, `MiniAppContractTests`, and `.github/workflows/pr-checks.yml`. Follow these rules without exception:

- **R01 — Module Isolation:** Every new mini-app MUST live in `Sources/<PascalCaseName>Tool/` and MUST depend ONLY on `MiniBoxCore` (plus Apple system frameworks). It MUST NOT import sibling `*Tool` modules, `MiniBoxCatalog`, or `MiniBoxApp`.
- **R02 — Pure Core:** `Sources/MiniBoxCore/` MUST NEVER import any `*Tool` module or app-specific logic.
- **R03 — Protocol Conformance:** Every `*Tool` module MUST expose a `public final class <Name>MiniApp: MiniApp` isolated to `@MainActor`.
- **R04 — Valid Metadata:**
  - `id`: unique lowercase kebab-case matching `^[a-z0-9][a-z0-9-]{0,31}$` (drives `minibox://run/<id>`).
  - `name`: non-empty display name.
  - `tagline`: non-empty, ≤ 160 characters.
  - `symbolName`: valid macOS SF Symbol verified by `NSImage(systemSymbolName:accessibilityDescription:)`.
  - `menuActions`: unique `id`s and non-empty titles.
- **R05 — Configurable, Conflict-Free Shortcuts:**
  - Every mini-app's shortcut is automatically configurable by the user via MiniBox's Shortcut Recorder (`MiniAppRegistry` + `HotkeyManager`).
  - `SnapShot` owns default `⌘⇧X` (`HotkeyDescriptor.cmdShiftX`).
  - New mini-apps MUST set `defaultHotkey = nil` unless explicitly requested by the task/issue, and MUST NEVER collide with an existing mini-app's `defaultHotkey`.
- **R06 — Scoped Preferences:** Any `UserDefaults` / `@AppStorage` keys MUST use the prefix `minibox.<id>.*` (e.g. `minibox.color-drop.format`).
- **R07 — Zero External Dependencies by Default:** Use Swift standard library and Apple frameworks (`AppKit`, `SwiftUI`, `CoreGraphics`, `CoreImage`, `Vision`, `ScreenCaptureKit`, `AVFoundation`, etc.). Do not add external SwiftPM packages unless explicitly approved in an issue.
- **R08 — Swift 6 Strict Concurrency:** Code MUST compile with zero errors under `swiftLanguageModes: [.v6]`. Mark UI classes `@MainActor` and pure data models `Sendable`.
- **R09 — Clean Privacy & Permissions:** Never add telemetry, analytics, hidden network calls, or silent permission prompts. If a macOS TCC permission is required, check preflight first and guide the user cleanly.
- **R10 — Mandatory Tests:** Every new mini-app or bug fix MUST include deterministic unit tests in `Tests/MiniBoxTests/<Name>Tests.swift` covering core logic AND `MiniAppContractValidator.validate([app])`.
- **R11 — Universal Window Dragability (`APPKIT-004`)** Every interactive `NSWindow` and `NSPanel` must move freely across monitors. Use `MiniBoxWindowDragKit` by calling `MiniBoxWindowDragInstaller.install(on:)` after assigning the content view and applying `.miniBoxWindowDragHandle()` to custom headers and chrome. Never set `isMovable = false` or rely solely on `isMovableByWindowBackground = true` under `NSHostingView`. Preserve controls, selection, resize edges and user positions across refreshes. Only reset placement on explicit layout changes or to recover an inaccessible window. Passive click-through and capture overlays must document `// minibox-audit:ignore APPKIT-004 -- <reason>` on the declaration or preceding line.
- **R12 — No Tracked Build/Local Artifacts:** Never commit `.build/`, `dist/`, `.DS_Store`, `.env`, or `project.yaml`.
- **R13 — Mandatory Local Verification Gate:** Before opening or updating a PR (or pushing to `main`), the agent MUST run `./scripts/ai-verify.sh` and confirm `AI_VERIFY=PASS`.
- **R14 — Mandatory Visual Proof on PR:** Any PR adding a mini-app or changing UI MUST include at least one **screenshot, GIF, or screen recording** in the PR description (enforced by CI).
- **R15 — Small, Frequent Atomic Commits & Sync-First Hygiene:** ALWAYS run `git fetch origin && git pull --rebase origin main` before starting work. Ship **one cohesive feature or fix per commit/PR** and commit immediately once `./scripts/ai-verify.sh` passes — NEVER pile up large multi-feature branches that cause merge conflicts with other contributors/agents.
- **R16 — Auto-Update & Release Integrity:**
  - Never break `CFBundleIdentifier` (`com.tiago.minibox`), `CFBundleShortVersionString` (read from `VERSION`), or `Sources/MiniBoxCore/MiniBoxUpdater.swift`.
  - Releases (`v<major>.<minor>.<next-patch>`) are published from a Mac with `./scripts/release-local.sh` after app code reaches `main`; it builds `origin/main`, runs `verify-release-artifact.sh` and creates the GitHub Release that users receive in MiniBox's Auto-Updater. `.github/workflows/release.yml` runs only by hand.
  - For intentional minor/major bumps (e.g. `2.2.0`), update `VERSION` or run `./scripts/release.sh <version> --push`. To skip a binary release on a non-shippable commit, include `[skip release]` in the commit message.
- **R17 — Protected Files:** A mini-app PR MUST NOT weaken or modify `.github/workflows/*`, `scripts/validate-structure.sh`, `scripts/ai-verify.sh`, or `Sources/MiniBoxCore/MiniAppContractValidator.swift`.
- **R18 — Obsidian Style Guide & Button Contrast (`UI-CONTRAST-001`):** Read `docs/STYLE_GUIDE.md` before changing or generating any UI. Every text label, badge, and button MUST pass WCAG 2.1 `>= 4.5:1` (`>= 5.3:1` on primary/destructive). Always use `MiniBoxTheme.actionToken(for:)` in SwiftUI and `MiniBoxTheme.obsidianCSSVariables` (`--mb-*`) in WebKit/HTML/SVG previews. **NEVER** pair `.white` text with `.mint`, `.yellow`, `.orange`, `signalAmber`, `signalGreen`, or bright coral red fills.

---

## 3. Deterministic Autonomous Workflow (For AI Agents)

When asked to add a new mini-app or feature to MiniBox, execute these steps in exact order:

### Step 1 — Read Context
1. Read `minibox.rules.json`, `Package.swift`, `Sources/MiniBoxCore/MiniApp.swift`, and `Sources/MiniBoxCatalog/MiniBoxCatalog.swift`.
2. Choose the UI pattern for the mini-app:
   - **Windowed tool** (most tools: JSON formatter, color picker, regex tester, notes, timer): return `AnyView(YourMainView())` from `makeMainView()` — MiniBox automatically hosts it in a standalone window!
   - **Overlay / instant action tool** (like `SnapShot`): implement `triggerPrimaryAction()` and return `nil` from `makeMainView()`.
   - **A setting** is a `SettingEntry` in `Sources/MiniBoxApp/Settings/`, never a screen of the mini-app. Add one only when the choice has no control beside its use.

### Step 2 — Scaffold
```bash
./scripts/new-miniapp.sh <PascalCaseName> \
  --category <capture|developer|productivity|text|system> \
  --symbol <valid-sf-symbol> \
  --tagline "<concise description <= 160 chars>"
```

### Step 3 — Wire Registration
1. Add the library product, target, and dependencies in `Package.swift` (add to `MiniBoxCatalog` and `MiniBoxTests`).
2. Import and register `registry.register(<Name>MiniApp())` in `Sources/MiniBoxCatalog/MiniBoxCatalog.swift`.

### Step 4 — Implement Cleanly (Container Pattern + Pure Logic)
- Keep pure logic in `Sendable` types separate from SwiftUI/AppKit views so logic is 100% unit-testable without UI harnesses.
- **Shared AI Engine & Key Vault (`Sources/MiniBoxCore/MiniBoxAI.swift`, `MiniBoxAIKeyVault.swift`):**
  - Any mini-app needing AI inference should call `MiniBoxAIRunner.shared.complete(profile:systemPrompt:userPrompt:allowFallback:true)` using `MiniBoxAIProfile` so it works out-of-the-box with all 12 Cloud, Local, and CLI providers plus automatic Local → Cloud fallback (`MiniBoxAIFallbackStore`) and shared API keys (`MiniBoxAIKeyVault`).
- **Shared Entity Bus & Dynamic `Send To…` Menu (`MiniBoxHandoff.swift`, `MiniBoxEntityShareMenu.swift`):**
  - Mini-apps stay 100% isolated (Rule R01 — zero cross-tool imports) while collaborating through `MiniBoxEntity` (`.text`, `.image`, `.audio`, `.link`) and `MiniBoxEntityAction`.
  - Register your app's actions via `MiniBoxHandoff.shared.registerEntityAction(...)` and embed `MiniAppEntityShareMenu(kind:excludingAppID:entity:)` so any new mini-app automatically appears in `"Send To…"` menus across the entire suite.
- **Unified MiniBox MCP Hub & Command Palette Search (`MiniBoxMCPRegistry.swift`, `MiniBoxCommandSearch.swift`):**
  - Register external-agent MCP tools via `MiniBoxMCPRegistry.shared.register(...)` — they are automatically served on `http://127.0.0.1:4789/mcp` and included in Ticker's AI Agent Instruction Packs.
  - Register searchable items via `MiniBoxCommandSearch.shared.registerProvider(id:search:)` so your mini-app's data and actions are instantly searchable via `⌘K` / `⌘⇧K`.
- **UI Container Pattern (`Sources/MiniBoxCore/MiniBoxContainer.swift`):**
  - Wrap windowed mini-apps in `MiniAppStageContainer(title:subtitle:symbolName:accent:...)` so every tool converges on MiniBox's Swiss-macOS chrome, typography, and spacing while keeping its own signature `accent` color and bespoke inner layout!
  - Use `MiniAppSectionHeader`, `MiniAppSurface`, `MiniAppActionButton`, `MiniAppIconButton`, and `KeycapPill` instead of ad-hoc borders/gradients.
  - For floating overlay panels, apply `.miniAppFloatingCard(darkChrome: true)`.
  - Reuse `ToastHUD.shared.show(...)` from `MiniBoxCore` for non-intrusive user feedback.

### Step 5 — Write Unit Tests
- Add thorough Swift Testing (`import Testing`) unit tests in `Tests/MiniBoxTests/<Name>Tests.swift`.
- Ensure all existing tests + `MiniAppContractTests` continue to pass.

### Step 6 — Run the Single AI Verification Gate
```bash
./scripts/ai-verify.sh
```
This runs:
1. `./scripts/validate-structure.sh` (module isolation, wiring, permissions, syntax, git hygiene)
2. `./scripts/test.sh` (all unit & contract tests)
3. `./scripts/build-app.sh` (release build, icon generation, `plutil -lint`, `codesign --verify`)

Do NOT open a PR unless `./scripts/ai-verify.sh` exits `0` with `AI_VERIFY=PASS`.

### Step 7 — Capture Visual Proof, Commit Small & Ship
- Capture a screenshot of the new mini-app or UI change:
  - Interactive macOS: run `./scripts/build-app.sh --install && open /Applications/MiniBox.app`, open your mini-app, and capture it (e.g., `screencapture` or MiniBox's own `⌘⇧X`).
  - Programmatic SwiftUI snapshot (useful in automated environments): render your view with `ImageRenderer` at `scale = 2.0` to a temporary PNG and attach it to the PR description (do NOT commit temporary PNGs to the repo unless intentionally documenting in `docs/`).
- **Commit immediately** once verified (one focused feature/fix per commit — never batch unrelated features).
- Fill out `.github/PULL_REQUEST_TEMPLATE.md` completely: descriptive title, Summary, How to Test, Screenshots/Demo embedded in the PR body, and checked Checklist.
- Once merged to `main`, `.github/workflows/release.yml` automatically builds, signs, SHA-256 hashes, and publishes the next patch GitHub Release so every installed MiniBox user receives an in-app update notification and 1-click **Update & Relaunch**.

---

## 4. Auto-Update & Release Playbook (For AI Agents)

MiniBox ships a zero-dependency native auto-updater (`Sources/MiniBoxCore/MiniBoxUpdater.swift`) wired into the Menu Bar, Hub banner, Command Palette (`⌘⇧K`), and **Settings → General → Software Updates**.

| Action | Exact Command / Rule for AI Agents |
|--------|------------------------------------|
| Start any new task | `git fetch origin && git pull --rebase origin main` |
| Ship a normal feature / fix | Run `./scripts/ai-verify.sh` → commit small immediately → open PR (or push to `main`) → after the merge run `./scripts/release-local.sh` on a Mac: it builds `origin/main`, verifies the zip and publishes the next patch release (`v5.2.x`) for all users' Auto-Updater. GitHub's hosted runners no longer publish releases. |
| Bump minor / major version | Update `VERSION` (e.g. `2.2.0`) in your PR **or** run `./scripts/release.sh 2.2.0 --push`. |
| Skip release on a WIP/docs commit | Docs-only commits skip automatically; for code commits that should not ship a release, add `[skip release]` to the commit message. |
| Rebuild & install locally on macOS | `./scripts/build-app.sh --install` (auto-signs with `MiniBox Local Dev` when installed so macOS TCC preserves Screen Recording permission). |
| Record what a local install changes | Before `./scripts/build-app.sh --install`, write under **Próximo build** in `docs/BUILDS.md`: what changed for Tiago and how to test it, in plain Portuguese. The install stamps it as `Build N`, ships it in the app (Ajustes → Versão → O que mudou) and leaves a fresh section; commit `docs/BUILDS.md`, then post the entry on the Radar as a report. |
| Package a local release archive | `./scripts/build-app.sh --release-zip` → writes `dist/MiniBox-v<VERSION>-macos-arm64.zip` + `.sha256`. |

---

## 5. Platform Gotchas (Save Yourself Debugging Cycles)

| Area | Pitfall | Correct Pattern |
|------|---------|-----------------|
| Shell scripts | macOS ships Bash 3.2; `"${ARR[@]}"` fails on empty arrays under `set -u` | Guard with `if [[ ${#ARR[@]} -gt 0 ]]; then ...` |
| CLT-only Macs | `MacOSX27.0.sdk` in CLT lacks Xcode's `SwiftUIMacros` plugin | Always run tests/builds via `./scripts/test.sh` and `./scripts/build-app.sh` (auto-handles CLT vs Xcode) |
| Swift Testing | `#expect(mutatingStruct.method())` fails in macro closure | Assign first: `let ok = s.method(); #expect(ok)` |
| AppKit coords | `CGContext` is bottom-left; `NSView(isFlipped: true)` is top-left | Keep canvas logic in flipped coords; flip transform explicitly when compositing into offscreen `CGContext` |
| Global hotkeys | Accessibility APIs require extra TCC grants | Use `MiniBoxCore.HotkeyManager` (Carbon `RegisterEventHotKey` — works without Accessibility permission) |
