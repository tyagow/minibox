# MiniBox

[![CI](https://github.com/tyagow/minibox/actions/workflows/ci.yml/badge.svg)](https://github.com/tyagow/minibox/actions/workflows/ci.yml)
[![Release](https://github.com/tyagow/minibox/actions/workflows/release.yml/badge.svg)](https://github.com/tyagow/minibox/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138)

A **100% AI-built**, open-source, modular native macOS menu-bar utility suite (Swift 6, AppKit + SwiftUI) — engineered so AI agents and humans can ship focused native macOS mini-apps fast, safely, and conflict-free with automatic updates.

---

## Included Mini-Apps & Platform

### 1. SnapShot (`⌘⇧X` · `⌃⇧V` · `⌃⇧G`)
Flameshot-style frozen-screen capture & live annotations across displays (`ScreenCaptureKit`, Retina PNG):
- Diagonal corner & edge resize, Pen (`P`), Highlighter (`H`), Arrow (`A`), Line (`L`), Rect (`R`), Ellipse (`O`), Text (`T`), Blur (`B`), Step Numbers (`N`), Undo/Redo (`⌘Z`/`⌘⇧Z`), Pin (`⌘P`), **Ask Chat (`⌘I`)**.
- Always-on auto-save to `~/Pictures/MiniBox/SnapShot/`, visual **SnapShot Gallery**, **Paste Last Screenshot (`⌃⇧V`)**, dynamic `Send To…` sharing, and MCP tool `snapshot_latest`.

### 2. Veto Chat (`⌘⇧E` · `⌃⇧E` · `⌘⇧L`)
One clean AI card with calm summaries, Vision, Audio Briefs & Memory:
- **Calm summaries**: what needs you, what you can ignore and a reply ready to copy. Full Markdown is one click away.
- **De-Slop, Vision (`⌘I` from SnapShot), Auto-Visual (Mermaid self-heal + HTML/SVG)**, multi-turn Q&A with auto-scroll toggle & `↓ Bottom`, 2-tier scalable History + Per-Item Memory + System Context loader, and Benchmark Lab.
- **30s Neural Audio Brief (`⌘⇧L`)**: free Microsoft **Edge Neural** voices (`Thalita` PT-BR, `Andrew` EN), **OpenAI TTS**, or **macOS Offline**, auto-saved `.mp3` files + 1-click **Copy MP3**.
- MCP tools: `prism_open`, `prism_latest`, `audiobrief_speak`.

### 3. Veto Radar (`⌥⇧⌘T`)
Queue for agent decisions and alerts + **Unified MiniBox MCP Hub**:
- One window with two states: **Barra** (compact) and **Inbox** (queue and detail). Drag it anywhere and resize it from any edge; the window height selects the state.
- **Private filter**: every agent message is read by your own local model and marked as needs you, good to know or noise. Open decisions and failures are never hidden, and nothing goes to a cloud provider.
- Two-way cards with receipts, charts, diagrams, archive and undo, RSS/Atom feeds, private HTTPS streams, and **AI Agents Instructions Studio** (1-click copyable `CLAUDE.md` / Universal Prompt / MCP packs).
- Embedded Streamable HTTP MCP server (`http://127.0.0.1:4789/mcp`) serving all registered mini-app MCP tools + `GET /api/v1/instructions`.

### Built-In Platform Shell
- **Global Hub (`⌘⇧M`)** & **Unified Command Palette (`⌘⇧K` anywhere / `⌘K` in Hub)** searching actions, screenshots, Chat conversations and Radar messages.
- **Shared AI Engine & Key Vault**: 12 Cloud, Local, and CLI providers + automatic Local → Cloud fallback configured once in **Settings → AI Providers**.
- **Native Auto-Updater**: checks GitHub Releases automatically (on launch + every 6 hours), shows update banners in Menu Bar & Hub, verifies **SHA-256**, swaps `MiniBox.app` atomically with rollback protection, and relaunches in 1 click.

---

## Install (Users)

Download the latest `MiniBox-v*-macos-arm64.zip` from **[GitHub Releases](https://github.com/tyagow/minibox/releases)**, unzip, drag `MiniBox.app` to `/Applications`, and open it. Future updates are delivered automatically inside MiniBox!

Or build from source (macOS 14+, Swift 6):
```bash
./scripts/build-app.sh --install
open /Applications/MiniBox.app
```

---

## 100% AI-Built — Agent Quickstart Flow

Every AI agent (**Claude Code**, **Codex CLI**, **Cursor**, **Antigravity**, **GitHub Copilot**) can contribute autonomously in one loop:

```
git pull --rebase origin main
  ──► read CLAUDE.md + minibox.rules.json
  ──► scaffold or edit ONE isolated Sources/<Name>Tool/
  ──► add tests in Tests/MiniBoxTests/
  ──► ./scripts/ai-verify.sh   (must print AI_VERIFY=PASS)
  ──► commit small & immediately + open PR (screenshot/GIF if UI)
  ──► merge to main ──► GitHub Actions auto-releases v2.1.X ──► Auto-Updater updates all users
```

### AI Entrypoints (Auto-Discovered)
- **Canonical Rules & Flow:** [`CLAUDE.md`](CLAUDE.md) / [`AGENTS.md`](AGENTS.md) (`R01`–`R16` + 30-second routing table + `MiniBoxCore` API cheat sheet)
- **Machine-Readable Spec:** [`minibox.rules.json`](minibox.rules.json)
- **IDE / Agent Rules:** [`.cursor/rules/minibox-contributor.mdc`](.cursor/rules/minibox-contributor.mdc) · [`.github/copilot-instructions.md`](.github/copilot-instructions.md)
- **Skills:** [`.claude/skills/add-miniapp/SKILL.md`](.claude/skills/add-miniapp/SKILL.md) · [`.claude/skills/ship-and-release/SKILL.md`](.claude/skills/ship-and-release/SKILL.md)

### Key Commands
```bash
# 1. Scaffold a brand-new isolated mini-app
./scripts/new-miniapp.sh ColorDrop \
  --category capture \
  --symbol eyedropper \
  --tagline "Pick any pixel color on screen and copy HEX/RGB."

# 2. Single AI verification gate (structure + tests + release build + codesign)
./scripts/ai-verify.sh

# 3. Cut an explicit minor/major release (patch releases happen automatically on merge to main)
./scripts/release.sh 2.2.0 --push
```

---

## Architecture

```
Sources/
├── MiniBoxCore/      # Pure shared SDK: MiniApp, MiniBoxContainer, MiniBoxAI + KeyVault + Fallback, MiniBoxHandoff, MiniBoxMCPRegistry, MiniBoxCommandSearch, MiniBoxUpdater, HotkeyManager, ToastHUD, Permissions
├── SnapShotTool/     # Mini-app #1: Flameshot-style capture, annotations, gallery, Ask Chat (⌘I)
├── PrismTool/        # Mini-app #2: AI Card, calm summaries, Vision, Auto-Visual, Audio Brief, History & Memory
├── TickerTool/       # Mini-app #3: Agent decisions & alerts (⌥⇧⌘T), RSS/Atom feeds, private streams, AI Agents Studio & Unified MCP Hub
├── MiniBoxCatalog/   # Single testable registration catalog for all mini-apps
└── MiniBoxApp/       # Host shell: Menu Bar, Hub (⌘⇧M), Command Palette (⌘⇧K), Settings & Auto-Update UI
```

See **[CONTRIBUTING.md](CONTRIBUTING.md)** for PR requirements and mini-app ideas.

## License

MIT
