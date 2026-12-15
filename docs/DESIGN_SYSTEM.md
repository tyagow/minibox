# MiniBox Design System

> Read with [`STYLE_GUIDE.md`](STYLE_GUIDE.md). The style guide says **why** (contrast, surfaces, §6 interaction rules).
> This file says **what to use**: the tokens that exist in code, the components, and the rules a reviewer checks.
> Every new view uses these tokens. A number that is not here gets a token first.

---

## 0. How to review a screen (the checklist)

A change to the UI passes review only when every line is true:

1. **Colors come from tokens** (§2). No `Color(red:…)`, `Color(white:…)`, `NSColor(srgbRed:…)` or `SRGB(r:…)` in a view file.
2. **Radii come from `MiniBoxTheme.Radius`** through `metrics.corner(_:)` (§3). No `cornerRadius: 12`.
3. **Sizes scale**: fonts through `metrics.font(_:)`, spacing through `metrics.space(_:)`, controls through `metrics.controlHeight(_:)` (§4). The screen works at 1.0×, 1.25× and 1.44×.
4. **Motion uses `MiniBoxTheme.Motion`** and passes `nil` when Reduce Motion is on (§5).
5. **A floating panel or popover follows §6.3**: it hangs from the control that opened it, is only as tall as its content, and never covers the whole window.
6. **Keyboard first**: every list has ↑↓, Return and Esc. Esc closes and gives focus back.
7. **Words**: plain Brazilian Portuguese, the state in words (“3 conversas · 5 trechos”, not a dot alone).
8. **Pictures**: invented data rendered at the sizes the window really has (1070×910 and 760×700 for the main window).
9. **One window glass** (§6.4): a window, panel or desk card is made through `.miniBoxWindowShell()` and
   `MiniBoxWindowShellHost.prepare(_:)` (or `MiniBoxDesktopCard`); a popover or sheet wears `MiniBoxPopoverShell` or `.miniBoxPopoverGlass()`.

`Tests/MiniBoxTests/DesignSystemLiteralTests.swift` checks rules 1 and 2 on the files already moved onto tokens (§7).
`Tests/MiniBoxTests/DesignSystemShellGuardTests.swift` checks rule 9 in all of `Sources/` and stops any file from gaining a
color, radius or spring literal (§7).

---

## 1. Where the tokens live

| Token set | File | Scope |
|---|---|---|
| `MiniBoxTheme` (accents, action roles, legacy scales) | `Sources/MiniBoxCore/MiniBoxTheme.swift:8` | Everything |
| `MiniBoxTheme.Obsidian` (+ `.RGB`) | `Sources/MiniBoxCore/MiniBoxTheme.swift:253` | Solid dark surfaces and inks |
| `MiniBoxTheme.Space`, `MiniBoxTheme.Radius` | `Sources/MiniBoxCore/MiniBoxTheme.swift:315`, `:325` | Current spacing and radius scales |
| `MiniBoxTheme.GlassShell` | `Sources/MiniBoxCore/MiniBoxTheme.swift:542` | The main window's crystal glass |
| `MiniBoxTheme.VetoGlass`, `MiniBoxWindowShell`, `MiniBoxWindowShellHost` | `Sources/MiniBoxCore/MiniBoxWindowShell.swift:10`, `:85`, `:144` | The navy glass of every window outside the main one (§6.4) |
| `MiniBoxAppearance`, `MiniBoxGlassBackdrop`, `MiniBoxTransparency` | `Sources/MiniBoxCore/MiniBoxAppearance.swift:97`, `:178`, `:6` | The one transparency setting (Vidro, Fosco, Sólido) and the backdrop every surface draws (§6.5) |
| `MiniBoxTheme.PlaceAccent`, `MiniBoxTheme.Motion`, `MiniBoxTheaterGlass`, `MiniBoxFloatingPanelLayout` | `Sources/MiniBoxCore/MiniBoxDesignTokens.swift` | Place colors, springs, the opaque Teatro stage glass, floating-panel placement |
| `MiniBoxScaleMetrics` | `Sources/MiniBoxSharedCore/MiniBoxDisplayScale.swift:27` | Text scale and density |
| `MainGlassPalette` | `Sources/MiniBoxApp/MainWindowView.swift:85` | The glass bar and place pills (host only) |
| `RadarGlass` (= `MiniBoxTheme.VetoGlass`), `TickerHUDPalette` | `Sources/TickerTool/TickerHUDWindow.swift:1050`, `:1053` | Radar list and popovers |
| `StudioDusk` (the Estúdio theme) | `Sources/PrismTool/ImageStudioTheme.swift:10` | The Estúdio dusk sky and its glass |
| `ChatStyle`, `prismAccent` | `Sources/PrismTool/ChatStyle.swift:5` | The Chat |

Rule of placement: a token used by two modules goes to `MiniBoxCore` (pure values, no `*Tool` import: R02).
A token used by one module stays in that module, built from `MiniBoxCore` values where one exists.

---

## 2. Color

### 2.1 Surfaces and inks (solid, standalone windows)

| Token | sRGB | Use |
|---|---|---|
| `Obsidian.void` | `#07080B` | Window backing, sidebars |
| `Obsidian.canvas` | `#0B0D12` | Page floor |
| `Obsidian.elevated` (`card`) | `#12151C` | Cards, panels, popovers |
| `Obsidian.raised` (`inset`) | `#191D26` | Selected rows, inputs, bubbles |
| `Obsidian.glass` | `#0F1117` | Floating chrome over a blur |
| `Obsidian.ink` | `#EDF1F7` | Primary text |
| `Obsidian.muted` | `#B6BECB` | Secondary text |
| `Obsidian.faint` | `#9AA3B2` | Metadata, hints (the floor: never dimmer) |
| `Obsidian.darkInk` | `#071013` | Text on a bright fill (violet, amber, mint, coral) |
| `Obsidian.line` / `.lineStrong` | white 7% / 11% | Hairlines between rows and groups |
| `Obsidian.hover` / `.pressed` | white 5% / 8% | Hover and press washes |
| `Obsidian.rimTop`, `.rimGradient` | white 10% → 3% | The lit top edge of a lifted surface |

### 2.2 Glass (inside the main window)

`MiniBoxTheme.GlassShell`: `tint` (slate, 6.5%), `sheen`, `specularRim`, `card` (`#090E17` at 88%), `selected` (`#111724` at 92%),
`column` (85%), `composer` (92%), `cardRim`, `composerRim`, `hairline` (white 6%), `windowRadius` 18, `composerRadius` 34.
Use `MiniBoxGlassAwareFill(solid:glass:)` so one view is solid in a standalone window and glass inside the shell.

`MiniBoxTheme.VetoGlass` is the navy glass of every other window (Radar, desk cards, floating Chat, ⌘K, pinned capture):
`pane` (`#2A3A6A` → `#272852` → `#16243C`, 79–88% over a `.hudWindow` blur), `surface` and `row` for cards on it, `popover`
(98%) for popovers and toasts, `hairline` (white 28%), inks `primary`/`secondary`/`tertiary` and accents `amber`/`orange`/`metric`.
`.miniBoxWindowShell()` puts it behind a view and sets `miniboxIsGlassShell`, so every `MiniBoxGlassAwareFill` inside turns glass too.

### 2.3 Accents

| Token | Value | Use |
|---|---|---|
| `PlaceAccent.radar` | `#FF8A63` | Radar (AIs call you) |
| `PlaceAccent.chat` (`prismAccent`) | `#BBAAFF` | Chat and Estúdio (you ask) |
| `PlaceAccent.snapshot` | `#73CCE8` | SnapShot and Replay |
| `signalGreen` / `signalAmber` / `signalRed` | `#2EBF6B` / `#F2A324` / `#E6423D` | Status only, never under white text |
| `signalCritical` | `#FA473D` | A critical state the Radar writes on its navy glass (metric value, callout, chart over its threshold): 4.6:1 on `VetoGlass.row`, where `signalRed` gives 3.9:1 |
| `actionToken(for:)` | `STYLE_GUIDE.md` §2 | Every button fill + ink pair (WCAG-checked) |

A found word, a selected row and a focus ring use the place accent: text in the accent on a 16–17% wash of it.

---

## 3. Corner radii

The one scale for new work is `MiniBoxTheme.Radius`, always through `metrics.corner(_:)`:

| Token | pt | Use |
|---|---|---|
| `Radius.small` | 6 | Keycaps, tiny badges |
| `Radius.control` | 8 | Buttons, icon buttons, fields, one-line rows |
| `Radius.card` | 12 | Two-line rows, cards, the undo bar |
| `Radius.panel` | 16 | Floating panels, popovers, sheets |
| `Radius.floating` | 22 | Large floating chrome, Estúdio panels |
| `GlassShell.windowRadius` | 18 | The main window |
| `GlassShell.composerRadius` | 34 | The writing capsule |

An icon button may round to a share of its side (`side * 0.32`) so its shape stays the same at every size.

---

## 4. Space, type and scale

- **Spacing**: `MiniBoxTheme.Space` — 4 · 8 · 12 · 16 · 24 · 32. Pass through `metrics.space(_:)` so density (Compacto, Equilibrado, Amplo, XL) applies.
- **Type**: `MiniBoxScaleMetrics.Style` — title 18 semibold · headline 14 semibold · body 13 · callout 12 · caption 11 · micro 10 · mono 11.5.
  Always `metrics.font(.body)` or `metrics.font(size, weight:, design:)`; never `Font.system(size:)`. `design:` keeps a
  monospaced or rounded face through the scale. Text follows the size Tiago picks in Ajustes ("Vale para todo o Veto").
- **Glyphs**: an SF Symbol inside a line of text takes `metrics.font(size)` so it grows with its words. A glyph that fills a
  button or badge takes `metrics.iconFont(size)`, which grows with the density like the box around it. A glyph in a box of
  fixed size keeps `.system(size:)` with a `// fixed: <reason>` comment on its line.
- **Own panels**: a view hosted in its own `NSHostingView` (a toast, a HUD, the SnapShot toolbar) has no scaled window above
  it. Host it as `MiniBoxScaledRoot(view)` so it reads the text size and follows changes live; a panel of fixed size grows its
  frame with `metrics.text` too.
- **Controls**: `metrics.controlHeight(28)` is the smallest target (STYLE_GUIDE §6.3), 30–32 is better. Fields are 32.
- **Native controls do not follow the text size.** The AppKit push button (24 pt), pop-up, segmented control, switch knob,
  stepper and borderless menu keep the system size whatever `.font` says. Use the drawn ones in `MiniBoxScaledControls.swift`:
  `.buttonStyle(.miniBoxSecondary)` / `.miniBoxPrimary` / `.miniBoxDestructive` (R18 pairs from `actionToken(for:)`),
  `.textFieldStyle(.miniBoxField)`, `.toggleStyle(.miniBoxSwitch)` / `.miniBoxLabeledSwitch`, `MiniBoxMenuPicker`,
  `MiniBoxSegmentedPicker` and `.miniBoxDrawnMenu()`. Each keeps the native height at 1.0× and grows with `metrics.text`.
  `MiniBoxSegmentedPicker(fillsWidth: true, height: 30)` gives equal segments across a panel (the Estúdio inspector tabs);
  `MiniBoxPushButtonStyle(role:fillsWidth: true)` fills a cell of a two-column grid, so a third button never wraps alone.
  A text button never carries a leading icon: an action is words, or an icon with its name on hover, never both in a pill.
  `MiniBoxPopoverShell` gives an unstyled button `.miniBoxSecondary`. Ajustes keeps the macOS Settings controls.
- **Keyboard focus ring.** Every drawn control shows a ring while it has keyboard focus (`.miniBoxFocusRing`): the
  `MiniBoxTheme.Focus.ring` sky blue #8DC8FF, 2 pt, 1.5 pt off the control's edge, following its corners, with a 1 pt dark
  halo outside, all growing with `metrics.text`. It keeps ≥ 3:1 on every glass and solid surface (6.2:1 on the Radar pane
  top #2A3A6A; `FocusRingTests`). Buttons, switches, menus and segments take focus only by Tab with keyboard navigation on
  (System Settings › Keyboard) and never by a click, so a click shows no ring; a text field shows it whenever it holds the
  cursor, like the native field. A new drawn control adds `.miniBoxFocusRing(cornerRadius:)` in its face.
- **Glass shell sizes** (main window only): place 12 · title 23 · headline 16 · body 14 · gap 16 · inset 16 · margin 18 (`GlassShell`).

---

## 5. Motion

| Token | Value | Use |
|---|---|---|
| `Motion.settle` | spring 0.30 / 0.86 | A panel opening, a list or place settling |
| `Motion.pop` | spring 0.24 / 0.78 | A toggle, a selected pill |
| `Motion.hover` | ease-out 0.13 s | Hover washes, focus rings |
| `Motion.fade` | ease-out 0.14 s | Something appearing in place |

`withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle)`. A panel appears from its anchor: `opacity` + `scale(0.985, anchor: .topLeading)`.

---

## 6. Components

| Component | Where | When to use |
|---|---|---|
| **Window bar pills** | `MainGlassBar`, `MiniBoxApp/MainWindowView.swift:176` | The places of the main window. One bar above the content, at most. |
| **Place bar / bar button** | `MiniBoxPlaceBar`, `MiniBoxBarButton`, `MiniBoxCore/MiniBoxPlaceBar.swift:5`, `:95` | A standalone window's single header bar. |
| **Rail icons** | `ChatRail` (`PrismTool/ChatList.swift`), `MiniBoxToolDock` (`MiniBoxCore/MiniBoxToolDock.swift:37`) | Frequent tools as visible icons with a name on hover. Never a `…` menu. |
| **Toolbar icon button** | `ChatIconButton` (`PrismTool/ChatStyle.swift`), `MiniAppIconButton` (`MiniBoxCore/MiniBoxContainer.swift:668`); `MiniBoxIconButton` + `.miniBoxTooltip(_:)` (`MiniBoxCore/MiniBoxTooltip.swift`) | 28–30 pt square, accent when on, bounce on hover. **Tooltips belong to the tooltip work**: use `.miniBoxTooltip`, do not invent another. |
| **Glass card** | `.miniBoxGlassTile(accent:)`, `.obsidianSurface(_:radius:)` (`MiniBoxCore/MiniBoxTheme.swift`) | A reading surface. At most 3 tonal layers (STYLE_GUIDE §3); never a box inside a box. |
| **Row** | `ChatRowView` (`PrismTool/ChatList.swift`), `TickerRadarRow` (`TickerTool/TickerRadarRow.swift:170`), `ChatSearchRow` (`PrismTool/ChatSearchPanel.swift`) | Selected = accent wash 17–20%; hover = `Obsidian.hover`; tools appear on hover at the trailing edge. |
| **Radar lenses** | `lensSegment` in `TickerTool/TickerSurfaceView.swift`, `TickerRadarChrome.lenses` | The Radar's views (Lista, Colunas, Foco, Novidades, Caminhos) as one capsule at the top right of the content, on the line of the first section header (rail option B, 2026-12-15). Icon-only lenses carry their name and number key (1–5) on hover; the main window names the chosen one. The rail keeps only tools. A view with controls on its top line leaves the segment its corner (`tickerLensReserve`). |
| **One-line Radar row** | `TickerRadarLineRow` (`TickerTool/TickerRadarLineRow.swift`) | The detached Radar's Lista: dot, title, source · time and one small answer; the amber edge for “Precisa de você”. Click or Return opens the message in place; Esc goes back. 8 rows at the first size at 1.0×. |
| **Search field** | `ChatList.search`, `ChatSearchPanel.field` | Magnifier, one field, clear button, accent ring only while focused, height `controlHeight(32)`, `Radius.control`. |
| **Popover / floating panel** | `MiniBoxPopoverShell` (`MiniBoxCore/MiniBoxPopoverShell.swift:21`), `ChatSearchPanel` | See §6.3. |
| **Sheet** | `.miniAppFloatingCard(darkChrome:)` (`MiniBoxCore/MiniBoxContainer.swift:811`), `.miniBoxPopoverGlass()` | Only for a task that blocks the window (a confirmation). Otherwise a panel. |
| **Window glass** | `.miniBoxWindowShell(_:opaque:isOn:)`, `MiniBoxWindowShellHost.prepare(_:)` (`MiniBoxCore/MiniBoxWindowShell.swift`) | Every window, panel and HUD outside the main window. See §6.4. |
| **Desk card** | `MiniBoxDesktopCard.show(...)` (`MiniBoxCore/FluidPanelHost.swift:93`) | “Destacar na mesa” from the Radar, the Chat and the Estúdio. Never a hand-made panel. |
| **Empty state** | `ChatSearchPanel.message`, `ChatList.empty` | Icon in the accent, one bold line, one muted line that says what to do, and a button when there is one fix. |
| **Composer** | `ChatComposer` (`PrismTool/ChatComposer.swift`), `GlassShell.composer*` | One place to write per screen (§6.9). Capsule, radius 34, tools as ghost icons inside. |
| **Toast** | `ToastHUD.shared.show(...)` | Short confirmation; never for an error that needs a button. |

### 6.1 Rows and lists

- One-line row: `controlHeight(30)` minimum, `Radius.control`. Two-line row: `Radius.card`.
- Group headers: caption semibold, `Obsidian.muted`/`faint`, with `.isHeader` for VoiceOver.
- The arrows move a selection that the pointer also moves; Return opens the selected row.

### 6.2 Search

One field. It opens with focus, shows the newest items before a word is typed, searches off the main actor
after a 120 ms pause, groups results by their owner, marks the found words, and says the count in words.
↑↓ choose, Return opens at the match, Esc closes and gives focus back. Reference: `ChatSearchPanel`.

### 6.3 Floating panels and popovers: size and place

`MiniBoxFloatingPanelLayout.frame(anchor:in:preferredWidth:attachment:)` decides, in the coordinates of the window content:

| Rule | Value |
|---|---|
| Anchor | The control that opened it. `.over` for a field that grows into the panel, `.beside` for a rail icon, `.below` for a bar button. No anchor: the top-left margin. |
| Width | The preferred width, at most **62%** of the window width, at least 300 pt (or the room there is). |
| Height | Only as tall as the content (measure it), at most **72%** of the window height and never past the bottom margin. |
| Margin | 12 pt from every window edge; the panel slides left before it leaves the window. |
| Backdrop | None. Nothing dims; a click outside closes the panel. |
| Fill | `VetoGlass.popover` (98%, §6.4) through `MiniBoxPopoverShell` or `.miniBoxPopoverGlass()`, `Radius.panel`, soft shadow. |

**Never full-window unless it is a place.** A place (Radar, Chat, Estúdio, SnapShot, Replay, Ajustes) fills the window; nothing else does.
An app-wide window (⌘K “Buscar em tudo”) follows the same shares: it hangs under the magnifier of the main window when that
window is in front (`CommandPaletteController.frame`), grows with text only to 1.15×, and keeps no saved size between opens.

### 6.4 One window glass

Every surface outside the main window looks like the Radar glass (mocks A and D). There is one way to build each kind:

| Surface | Use | It gives |
|---|---|---|
| A window or panel | `MiniBoxWindowShellHost.prepare(window)` after the style mask, then `.miniBoxWindowShell()` on the root view (`.system` corners for a titled window) | Clear window (or the top stage color under a system title bar), navy pane over a `.hudWindow` blur, radius `GlassShell.windowRadius` 18, specular rim, dark scheme, `miniboxIsGlassShell` = true |
| “Destacar na mesa” | `MiniBoxDesktopCard.show(title:accent:size:content:)` | The same shell around a title row and the content |
| A popover or sheet | `MiniBoxPopoverShell` (with header and sections) or `.miniBoxPopoverGlass()` (a bare view) | `VetoGlass.popover`, dark scheme, glass fills inside |
| A toast or HUD card | `.miniAppFloatingCard(darkChrome: true)` or `VetoGlass.popover` + `GlassShell.specularRim` | The same navy |

- **Reduce Transparency** turns the pane into the opaque Theater stage (`MiniBoxTheaterGlass.stage`), never into Obsidian black.
- **Less transparency** is one app-wide setting, not a per-window flag (§6.5). The Chat's old “Fundo transparente” toggle is gone.
- **Inside the main window** the shell is off (`isOn: false`): the main window already paints the glass behind the place.
- `MiniBoxWindowPolicy.install` gives a titled window the same top stage color, so the system title bar matches the pane.
- Exceptions, each with its reason, are listed in `DesignSystemShellGuardTests.windowExceptions`: the main window itself, the tooltip,
  the full-screen capture overlay, and the round Center dot. Theater and its canvas window wear the shell like every window.

### 6.5 Estilo e tema: one transparency for every window

Tiago picks how much of the desktop shows through in **Ajustes → Estilo e tema**. The choice applies to every window at once, live.

| Step | Level | What it does |
|---|---|---|
| Vidro | 0 | Adapts to the wallpaper under the window: clear glass over a dark desktop, darker only as far as text needs over a light one. |
| Fosco | 0.6 | A 60% Theater-stage veil under the pane, blur still on. The desktop almost disappears. |
| Sólido | 1 | The opaque Theater stage under the pane, no blur. No desktop at all. |

- **One store.** `MiniBoxAppearance.shared` (`@Observable`, main actor) holds `level` (0…1) under the single key
  `minibox.appearance.transparency`. The fine slider in the Settings page sets any value between the steps.
  The first launch moves the old keys over once and deletes them: `minibox.ticker.appearanceTheme`, `minibox.ticker.opacity`,
  `minibox.prism.glassMode` (off becomes Sólido).
- **One backdrop.** Every surface draws `MiniBoxGlassBackdrop(.window)` or `MiniBoxGlassBackdrop(.popover)`: the window shell,
  the popover shell, `.miniBoxPopoverGlass()`, `.miniAppFloatingCard`, the toast, the Chat search panel, the slash menu and the
  Radar panes. Inside a window that already has a blur, pass `blurs: false`. A panel that floats over its own window's
  page (the Chat and Replay search panels) draws `MiniBoxGlassBackdrop(.panel)`: the opaque stage under the popover glass,
  no blur, so nothing of the page shows through (a second `.behindWindow` blur used to hide it; without one, 8/255 of the
  page leaked through the 96% fill). The main window's `MainGlassBackdrop` reads the same level.
  Because the body reads the store, an open window changes when the setting changes, with no reopen.
- **Replay** wears the main window glass like every place (its header was a black strip before 2026-12-14). Its bars and its
  short states (off, waiting, failed) sit on `GlassShell.card`, so their words stay legible at every step.
- **Vidro adapts to the desktop** (Tiago, option C, 2026-12-14). `MiniBoxAdaptiveGlass.veil(desktopLuminance:level:surface:)`
  is a pure function: the wallpaper's luminance under the window (0 black … 1 white) and the step in, the stage veil and
  the pane out. It returns the fixed look when every ink on that glass keeps `targetRatio` (4.5 × 1.06); otherwise it moves
  the pane toward today's opaque pane first, then lays the stage veil, and stops at the least darkening that passes.
  Over a black desktop Vidro is the glass before bd36c5c: the detached pane at 88/82.5/79%, the main-window Radar clear tint
  and sheen. Over white it reads at least as well as the opaque pane did. Fosco and Sólido never get lighter than their fixed
  look. Three surfaces: `.window` (every `MiniBoxGlassBackdrop(.window)`), `.mainReading` (the main-window Radar),
  `.mainClear` (Chat and Replay in the main window: their text sits on their own cards, so the veil defends Obsidian
  faint on the 85% `column`, the most see-through card). The Estúdio keeps its own sky; popovers stay at 98%.
- **How the desktop is read.** `MiniBoxDesktopTone` reads only the wallpaper file (`NSWorkspace.desktopImageURL(for:)`),
  never the screen: a 128-px copy, placed as System Settings places it (fill, fit, stretch, center), then the 90th
  percentile of a 12 × 8 grid under the window. Appearance wallpapers read the light or dark frame; time-of-day ones read
  every frame and keep the brightest. An unreadable wallpaper counts as 1 on a light Mac and 0.5 on a dark one. It re-reads
  when the window moves 48 pt or more, changes screen or size, the space changes, the app activates or the Dock posts a
  wallpaper change; decoded wallpapers are cached. `MiniBoxGlassHysteresis` takes a brighter desktop past +0.03 and a
  darker one only past −0.10, so the glass never flickers; the change animates with `Motion.settle` (none under Reduce
  Motion). Until the first reading, and in offscreen renders, the glass draws the white-desktop look;
  `\.miniboxDesktopLuminance` forces a value in previews and tests.
- **Limit.** Another app's window between the wallpaper and MiniBox is not seen: the veil follows the wallpaper.
- **Reduce Transparency** (macOS Accessibility) forces Sólido. The picker is then disabled and says why.
- **Contrast.** Every ink (primary, secondary, tertiary, filtered) stays at 4.5:1 or more over a white and a black desktop at every
  step, on the pane, the popover and the main-window card. `MiniBoxAppearanceTests` checks each step.
- **Rendered check.** `RenderedContrastAuditTests` (run with `W15K_DIR`, never in the normal suite) draws the Chat, the Replay
  and the Ajustes pages at each step over a dark, a near-white and a busy invented desktop and measures every text box on the
  pixels (2026-12-15: 5,769 rows, 0 under 4.5:1). Text set straight on the main-window glass wears `miniBoxGlassLabel()`;
  a selected dock tool lays its accent wash on `GlassShell.card`; a disabled button passes its final colors itself
  (`GlassShell.sendIdle`) instead of the plain style's 50% dimming.
- **Quick switch.** The glass bar's style button cycles Vidro → Fosco → Sólido; ⌘K has “Trocar estilo: Vidro / Fosco / Sólido”;
  the Chat's shortcuts popover has the same three-button picker (`MiniBoxTransparencyPicker`).
- **Theater** (the Radar's Teatro and the Chat's canvas Teatro) wears `.miniBoxWindowShell(.system)` and follows the step live.
  Its cards and bands sit on that glass; the decision dock lays a solid band before its coral tint, so "Precisa de você" keeps
  4.5:1 over a white desktop at Vidro (`TheaterThemeTests`).
- **Exceptions.** The tooltip stays 97% solid.

---

## 7. Files that use only tokens

`DesignSystemLiteralTests` fails when one of these files gains a color or a radius written as numbers:

- `Sources/PrismTool/ChatList.swift`
- `Sources/PrismTool/ChatSearch.swift`
- `Sources/PrismTool/ChatSearchPanel.swift`
- `Sources/PrismTool/ChatStyle.swift` (6 allowed lines: `panel`, `control` (§8) and the 4 answer-mode accents)

Add a file to the test's `guarded` list once it is moved onto tokens.

`MiniBoxTooltipTests.iconButtonsHaveHelp` covers all of `Sources/`: an icon-only `Button`, `Menu` or `Toggle` (an image, or a
glyph title such as `Button("−")`) needs exactly one `.miniBoxIconLabel(name:shortcut:side:)`. The gaps are counted per module
and may only go down; W16H (2026-12-15) took them from 2 (both in MiniBoxCore) to 0 everywhere, TickerTool included.

`DesignSystemShellGuardTests` covers all of `Sources/`:

- A file that makes an `NSWindow`, `NSPanel` or one of their subclasses must also use `.miniBoxWindowShell(`,
  `MiniBoxWindowShellHost.prepare(`, `MiniBoxDesktopCard` or `.miniAppFloatingCard(`, or be in `windowExceptions` with a reason.
- Every `.popover(` and `.sheet(` is counted per file in `popovers`, with the glass it wears. A new one needs a line.
- No surface draws its own desktop blur (`VisualEffectBlur(`, `NSVisualEffectView()`), sets its own window opacity
  (`window.isOpaque =`, `panel.backgroundColor =` …) or paints the pane, popover or stage fill (`VetoGlass.pane`,
  `VetoGlass.popover`, `TheaterGlass.stage`) outside the files listed with a reason in `materialFiles`, `windowOpacityFiles`
  and `paintFiles`. A listed file that no longer needs its line fails too, so the lists only shrink. This is what keeps §6.5 working
  everywhere.
- Color literals (`Color(red:`, `NSColor(srgbRed:`, `SRGB(r:` …), `cornerRadius: <number>` and springs (`.spring(`, `.bouncy` …)
  are counted per file outside `MiniBoxTheme.swift`, `MiniBoxDesignTokens.swift` and `MiniBoxWindowShell.swift`. The counts
  (2026-12-14: 148 colors in 28 files, 159 radii in 25, 75 springs in 27; 2026-12-15 W16A: 56 colors in 15 files, 19 radii in
  8) can only go down: a file over its number fails, and a file under it fails until its number is lowered.
- Native control styles (`.bordered`, `.borderedProminent`, `.switch`, `.roundedBorder`, `.menu`/`.segmented` pickers,
  `Stepper`, `.borderlessButton` menus) are counted per file in `nativeControls`, and `Button("…")` without a style in its
  own chain in `unstyledButtons`. 2026-12-15: 12 native styles in 5 files (Ajustes, Disk Sweep, two views shown nowhere),
  down from 31 in 18; 62 unstyled text buttons in 17 files, down from 67. Both only go down.
  `TheaterButtonStyleTests` holds the Teatro report view and the views it embeds at zero buttons, of any kind, without their own style.
- Fixed font sizes (`.system(size:`) are counted the same way in `fontSizeLiterals`, outside the token files and
  `MiniBoxDisplayScale.swift`. 2026-12-15: 59 in 16 files, of which 41 wait in the Estúdio and the Radar rail and 18 are glyphs
  in boxes of fixed size or marks on a screen picture, each with its reason on the line.
  W16D (rail option B, 2026-12-15): the Radar rail left the list; `TickerSurfaceView` now has no color, radius, spring or
  fixed font literal and moves with `MiniBoxTheme.Motion`.

---

## 8. Known divergences

Found on 2026-12-14. In the whole of `Sources/`: **250** color literals, **90** radius literals (most used: 9 ×14, 7 ×14, 10 ×10, 14 ×9),
and **24** different springs in 33 uses. Each line below is a place where one thing has two values.

| # | What | Values | Where | Note |
|---|---|---|---|---|
| 1 | Two spacing scales | `spaceXXS…XL` 4·6·10·16·22·28 vs `Space` 4·8·12·16·24·32 | `MiniBoxCore/MiniBoxTheme.swift:204` vs `:315` | STYLE_GUIDE §4 documents the first; new code uses `Space`. |
| 2 | Two radius scales | `radiusXS…LG` 5·7·10·14 vs `Radius` 6·8·12·16·22 | `MiniBoxTheme.swift:213` vs `:325` | Same. `MiniAppSurface` and `miniAppFloatingCard` still default to the first (`MiniBoxContainer.swift:414`, `:743`, `:812`). |
| 3 | ~~Window radius~~ | 18 | `MiniBoxWindowLayout.cornerRadius` = `GlassShell.windowRadius` | **Fixed 2026-12-14.** Every window rounds at 18. |
| 4 | Glass tile and label radii as numbers | 14, 12 | `MiniBoxTheme.swift:596`, `:614` | Should be `Radius.panel`/`Radius.card`. |
| 5 | Estúdio radii | 22 · 16 · 12 | `PrismTool/ImageStudioTheme.swift:59` | Match `Radius.floating`/`panel`/`card`; could alias. |
| 6 | Top rim | white 10% vs 9% | `Obsidian.rimTop` `MiniBoxTheme.swift:298` vs `ChatStyle.specularTop` `PrismTool/ChatStyle.swift:32`, `TickerHUDPalette.specular` `TickerTool/TickerHUDWindow.swift:1090` | |
| 7 | Hairline | 6% · 7% · 9% · 10% · 14% · 28% | `GlassShell.hairline` `MiniBoxTheme.swift:565`; `Obsidian.line` `:295`; `SettingRow.swift:11`; `ImageStudioTheme.swift:51`, `ReplayTimeRibbonView.swift:22`; `hudHairline` `MiniBoxTheme.swift:32`; `RadarGlass.hairline` `TickerHUDWindow.swift:1063` | Radar's 28% is on a lighter glass on purpose; the rest should be `line`/`lineStrong`. |
| 8 | Hover wash | 5% vs 6% vs 10% | `Obsidian.hover` vs `MainGlassPalette.hover` `MainWindowView.swift:98` vs `StudioDusk.hover` `ImageStudioTheme.swift:49` | |
| 9 | Chat panel and control fills | `#0E1117`, `#1A1E28` | `ChatStyle.panel` `ChatStyle.swift:20`, `ChatStyle.control` `:29` | Near `Obsidian.glass` `#0F1117` and `raised` `#191D26`. Allowed in the guard until a designer picks one. |
| 10 | ~~Chat violet written 5 more times~~ | `0.733/0.667/1` and `0.73/0.67/1` | `MainNavigation.swift:59`, `MiniBoxCenter.swift:279`, `SnapShotPage.swift:222`, `ImageStudioTheme.swift:28`, `SelectableMarkdownView.swift:337`, `:654` | **Fixed 2026-12-14** with `PlaceAccent`, `Obsidian.RGB.darkInk`, `signalAmberSRGB`, `VetoGlass.popover` and `Radius`. |
| 11 | ~~Radar coral written 6 times~~ | `1/0.54/0.39`; the guide says `#FF8A64` | `TickerModels.swift:15`, `MiniBoxCenter.swift:278`, `SettingEntry.swift:47`, `CenterActions.swift:18`, `ChatTurns.swift:386`, `SnapShotPage.swift:222`, `MainWindowView.swift:88` | **Fixed 2026-12-14** with `PlaceAccent`, `Obsidian.RGB.darkInk`, `signalAmberSRGB`, `VetoGlass.popover` and `Radius`. |
| 12 | ~~SnapShot blue~~ | `0.45/0.80/0.91` = `#73CCE8`; the guide says `#74CBE8` | `MainNavigation.swift:60` | **Fixed 2026-12-14** with `PlaceAccent`, `Obsidian.RGB.darkInk`, `signalAmberSRGB`, `VetoGlass.popover` and `Radius`. |
| 13 | ~~Copies of Obsidian values in the host~~ | `darkInkSRGB`, `badgeAmberSRGB` | `MainWindowView.swift:87`, `:89` | **Fixed 2026-12-14** with `PlaceAccent`, `Obsidian.RGB.darkInk`, `signalAmberSRGB`, `VetoGlass.popover` and `Radius`. |
| 14 | ~~Slash-command popover~~ | own fill `#1B1D26`, radius 16 and 8 as numbers | `PrismTool/ChatComposer.swift:345`–`:359` | **Fixed 2026-12-14** with `PlaceAccent`, `Obsidian.RGB.darkInk`, `signalAmberSRGB`, `VetoGlass.popover` and `Radius`. |
| 15 | Popover height caps | 640 pt / screen − 160 vs 560 pt × density | `MiniBoxPopoverShell.swift:39` vs `ChatView.swift:272` (model picker) | Should use §6.3 shares of the window. |
| 16 | Springs | 24 distinct pairs | `git grep '.spring(response'` | New code uses `MiniBoxTheme.Motion`; the Estúdio keeps `StudioDusk.spring` (0.36/0.84). |

**Consolidated in this change** (value-identical): the 8 Obsidian sRGB copies in `ChatStyle` now point at `MiniBoxTheme.Obsidian.RGB`;
`ChatStyle.hairline`/`hover` point at `Obsidian.line`/`hover`; `prismAccent` is `PlaceAccent.chat`; the Chat list, rows, undo bar and buttons
use `MiniBoxTheme.Radius` instead of 7, 9, 10 and 12.

**Consolidated on 2026-12-15 (W16A)**: colors 140 → 56, radii 145 → 19 in the ratchet. One corner family per surface: every card
in the Radar list, reader, presentation, dynamic card and passive decision is `Radius.card` (12; it was 9, 10, 12, 14 and 16 side
by side), every button, row and field inside them `Radius.control` (8; it was 7, 7.5, 8 and 9), the Radar panel `Radius.panel`
(16; was 17), the Radar pane and the Foco chips `Radius.floating` (22; was 21 and 22), and the reader's question field a
capsule. Ajustes cards (10, 12, 14) are `Radius.card`, its controls (7, 8) `Radius.control`. The SnapShot sheet and toolbar,
the Replay ribbon (15 → 16) and the Audio Brief HUD (legacy `radiusSM` 7 → `Radius.control`) follow the same scale. Colors that
copied a token now name it (Obsidian surfaces and inks, `actionToken` inks, `PlaceAccent`); near-equal pairs were unified: the
Radar's three status ambers and the Audio Brief amber are `signalAmber`, its two greens `signalGreen`, its four reds
`signalCritical`, the SnapShot cyans `PlaceAccent.snapshot`, the Center's tool colors the four Chat mode colors
(`PrismChatMode.color`, now public). What is left is either the Estúdio and the Radar rail (they wait on decisions), a named
palette (annotation colors, the Radar accent swatches, the Replay darkroom), or a value used once with no token near it.
