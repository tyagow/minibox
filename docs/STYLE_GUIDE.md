# MiniBox Obsidian Precision Style Guide (Rule R18 · `UI-CONTRAST-001`)

> **Single source of truth for EVERY contributor and EVERY AI model** (Claude, Codex, Astra, Neon, Opus, Qwen, Flash, Cursor) generating SwiftUI views, AppKit chrome, or generative HTML/SVG/Mermaid UI inside MiniBox.

---

## 1. Non-Negotiable Contrast Floor (WCAG 2.1)

Every text label, icon, badge, and button MUST pass:
- **Body text & interactive buttons:** **≥ 4.5:1** (aim for **≥ 6.5:1** on primary & destructive actions).
- **Large titles (≥ 18pt bold):** **≥ 3.0:1** (aim for **≥ 7.0:1**).
- **Metadata / secondary labels:** minimum `#9AA3B2` on `#111318` (**6.9:1**). Never use `Color.white.opacity(< 0.55)` for readable copy.

### Forbidden Pairings (Mechanically Blocked by `UI-CONTRAST-001`)
- **NEVER** put `.white` text on `.mint`, `.yellow`, `.orange`, `MiniBoxTheme.signalAmber`, `MiniBoxTheme.signalGreen`, or bright coral/salmon red (`#E8452B` / `#FF5A5F` = ~3.9:1, fails WCAG AA).
- **NEVER** put saturated red text on a saturated red fill, or pale pink text on a bright red fill.
- **NEVER** rely on generic CSS `var(--destructive-foreground)` without an explicit high-contrast fallback (`#FFFFFF` on `#B91C1C`, or `#FF8A93` on `#2E1115`).

---

## 2. Canonical Semantic Button & Surface Palette

Always use `MiniBoxTheme.ActionRole` in SwiftUI and `MiniBoxTheme.obsidianCSSVariables` (`--mb-*`) in HTML/WebKit surfaces:

| Role | Surface (BG) | Ink (FG) | Border | Contrast | When to use |
|---|---|---|---|---|---|
| `primary` | `#C7331F` (`vermilionDeep`) | `#FFFFFF` | `rgba(255,255,255,0.20)` | **5.4:1** | Primary solid CTA in dark standalone HUDs |
| `primaryMint` | `#34D399` | `#071013` | `transparent` | **10.0:1** | Primary CTA in embedded Mint Ticker surfaces |
| `destructive` | `#2E1115` | `#FF8A93` | `rgba(239,68,68,0.45)` | **7.2:1** | Default destructive action (revoke, delete, reject) |
| `destructiveSolid` | `#B91C1C` | `#FFFFFF` | `rgba(255,255,255,0.18)` | **6.5:1** | High-stakes solid destructive confirmation button |
| `secondary` | `#1E222B` | `#EDF1F7` | `rgba(255,255,255,0.14)` | **12.1:1** | Neutral secondary action |
| `warning` | `#2B1E0C` | `#FCD34D` | `rgba(245,158,11,0.40)` | **10.1:1** | Warning callout, caution badge, pending risk |
| `positive` | `#0E291D` | `#6EE7B7` | `rgba(52,211,153,0.38)` | **9.4:1** | Verified receipt, healthy KPI, completed status |

For solid amber/emerald pills (`#F59E0B` / `#34D399`), **ALWAYS use Obsidian Ink `#071013`**, never `#FFFFFF`.

---

## 3. Obsidian Surface Hierarchy (No Box-Inside-Box Clutter)

Use **at most 3 tonal layers** on dark canvases:
1. **Canvas:** `#0B0D12` (deep obsidian background)
2. **Card / Panel:** `#13161E` + `1px` hairline border `rgba(255,255,255,0.09)`
3. **Inset Control / KPI / Code:** `#1A1E28` + `1px` hairline `rgba(255,255,255,0.11)`

Avoid stacking heavy opaque cards inside cards. Prefer subtle dividers (`rgba(255,255,255,0.08)`) and generous breathing room.

---

## 4. Layout, Typography & Fluid Scale Discipline

> The tokens to use in code, the components, the floating-panel size rules and the review checklist are in
> [`DESIGN_SYSTEM.md`](DESIGN_SYSTEM.md). New code uses `MiniBoxTheme.Space` and `MiniBoxTheme.Radius`; the scales
> below are the older ones still in use (see DESIGN_SYSTEM.md §8).

- **Spacing scale:** `4` (`XXS`) · `6` (`XS`) · `10` (`SM`) · `16` (`MD`) · `22` (`LG`) · `28` (`XL`).
- **Corner radii:** `5` (`XS` keycaps) · `7` (`SM` buttons) · `10` (`MD` inputs/cards) · `14` (`LG` panels/HUD).
- **Scale invariant:** Every interactive surface MUST honor `@Environment(\.miniboxScale)` and remain unclipped and usable at **both `1.0×` and `1.44× / XL`** (Tiago's daily setting).
- **Action visibility:** Primary & destructive decision buttons stay pinned in the bottom Action Dock and never scroll off-screen under long evidence dumps.

---

## 5. Generative UI Rules (Local Qwen / Flash HTML, SVG & Mermaid)

When generating HTML, SVG, or Mermaid inside Prism / Ticker:
- Always inherit `MiniBoxTheme.obsidianCSSVariables` (`--mb-bg`, `--mb-card`, `--mb-fg`, `--mb-muted`, `--mb-primary-bg`, `--mb-primary-fg`, `--mb-destructive-bg`, `--mb-destructive-fg`, `--mb-warning-bg`, `--mb-warning-fg`, `--mb-positive-bg`, `--mb-positive-fg`).
- Never emit raw neon fills (`#ff0000`, `#00ff00`, `#ffff00`) or light backgrounds (`#ffffff`) with dark-mode text.
- Keep Mermaid node labels concise (≤ 30 chars/line) and quote labels containing parentheses, brackets, or colons.

---

## 6. Interaction Rules (every screen)

**Names.** The suite is MiniBox. Inside it, **Veto** has two sides: **Radar** (AIs call you, `dot.radiowaves.left.and.right`, `#FF8A64`) and **Chat** (you ask, `bubble.left.fill`, `#BBAAFF`). SnapShot is blue, `#74CBE8`. Interface text is plain Brazilian Portuguese: no Ticker, Prism, HUD, MCP, routing, harness, L1/L2.

1. **Tools are visible icons** with hover, motion and a name. Frequent action = icon. Never hide one in a `…` menu. Exception: the thin Radar bar stays clean, without text buttons.
2. **One bar above the content, at most.** One thing in one place. A new element says what it replaces.
3. **Few clicks, large targets.** 28 pt or more, 30 pt is better. No step needs a precise drag. Everything works from the keyboard.
4. **Windows move from every point of the header**, also when the press starts on a button, and have large visible corners to resize (`MiniBoxWindowDragKit`).
5. **Motion is relative and continuous.** Elements move from where they are, with springs, and answer to the pointer. Never jump to an absolute place. Respect Reduce Motion.
6. **The place decides the form.** A floating element takes the shape that fits its place on the screen.
7. **Nothing waits for the AI.** Standard content appears at once. AI content fills a kept place, so no target moves under the pointer.
8. **A finished thing leaves.** An answered card confirms, leaves with motion and stays one click away.
9. **One field.** A screen has one place to write. The app decides who answers.
10. **The AI gives data, MiniBox draws.** Diagrams come as Mermaid and are drawn with native views, never as a web page.
11. **Show the state in words.** “Gemini respondeu há 2 min”, not a colored dot alone. A problem has a button that solves it beside it.
12. **Private stays private.** Screen text and Radar messages go only to the user's own models.

**Before you say it is done:** run it in the installed app, look at a picture of it at 1.0×, 1.25× and 1.44×, and quote what you measured.
