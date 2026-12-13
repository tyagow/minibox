# MiniBox Modo Livre — Converged Fluid Spatial Core Architecture

**Date:** 2026-12-12  
**War Room:** GPT-6.3 Astra (`codex`) × Gemini 4 Neon (`antigravity`), converged over 2 adversarial rounds.

## Core Thesis
Break content out of a single monolithic container into up to **4 independent, borderless, opaque-Obsidian `NSPanel` silhouettes** driven by a shared pure-Swift spatial & 120Hz spring engine in `MiniBoxCore`:

1. **`Faixa` (`strip`)** — Compact ambient capsule (`400–520×50`, `r=25`): urgency dot, sender + 1-line headline or `120s` receipt, `+N` queue badge, quick answers, `Livre ↔ Clássico` toggle. Passive (`canBecomeKey = false`).
2. **`Leitura` (`reading`)** — Editorial reading & decision sheet (`480–540×580`, `r=16`): Markdown evidence, interactive forms, conversation, and **welded `TickerDock` footer** (composer + `Sua IA / Worker` + model picker + decision buttons + inline `"Confirmar e enviar"`). Never detached, preserving remote confirmation causality and form focus. Key on explicit click (`canBecomeKey = true`, `.nonactivatingPanel` so zero `NSApp` activation / zero Space jump).
3. **`Lente` (`lens`)** — Adaptive companion window (`r=16`) spawned **only** from real structured payload (`metrics` → `Número`, `series` → `Gráfico`, `diagramMermaid` → `Diagrama`, `.codeDiff` → `Código`). Suppresses duplicate block inside `Leitura` while detached; 1-click `"Acoplar"` folds it back inline; automatically folds inline on constrained `1.44× XL` displays.
4. **`Resposta` (`answer`)** — Concise Chat / Center floating card (`440×184`, `r=16`): source badge, ≤ 4-line summary, `Copiar`, `"Abrir conversa"` handoff, 1-click dismiss. Passive (`canBecomeKey = false`).

## Non-Negotiable Motion, Focus & Safety Laws
- **Split-Plane 120Hz Motion:** `NSView.displayLink` (`CADisplayLink`) calls **only** pixel-snapped `setFrameOrigin(_:)`. Zero `setFrameSize`, zero `invalidateShadow()`, zero SwiftUI state writes inside the vsync loop. Display link invalidates on rest (`dist < 0.25pt && speed < 2pt/s`) → **0% idle CPU**.
- **Zero Space Jumps & Zero Focus Steal:** `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`, `hidesOnDeactivate = false`, `orderFrontRegardless()` on arrival. Never combine `.canJoinAllSpaces` with `.moveToActiveSpace`.
- **3-Phase Hybrid Drag Physics:**
  1. Open/switch: deterministic collision-free AABB placement inside active screen `visibleFrame` (12 pt gutter, signed multi-monitor coordinates).
  2. During drag: 1:1 pointer tracking via `MiniBoxWindowDragKit`; nearest unpinned auto-placed sibling yields smoothly up to `12pt × max(0, 1 - d/72)^2` (never moving pinned/focused/editing siblings).
  3. On drop: 14 pt magnetic edge snap (12 pt gutter, zero inertial fling); if dropped overlapping an unpinned sibling by `≥ 15%`, spring only the displaced sibling to the nearest non-overlapping slot.
- **Opaque Obsidian (`R18`):** `#0B0D12` / `#13161E` / `#1A1E28` + `1px` crisp hairline (`white@11%`, `white@20%` hover/active), WCAG ≥ 4.5:1, zero translucent blur behind text.
- **Lifecycle Safety:** `isSendingRemote` hoisted to `TickerDecisionSession.Draft`; `minibox.core.presentationMode` orthogonal to `TickerHUDPresentation`; `850ms` confirmation + `120s` receipt preserved.
