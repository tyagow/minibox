# Deep Applied Research: Human Information Ingestion for Multi-Agent Supervision

**Date:** 2026-12-13  
**Scope:** MiniBox Radar & Chat (macOS native, M5 Max 125B local Qwen3.8-Flash @ 147 tok/s / 540ms TTFT)  
**Synthesis:** Converged multi-model research lab across Cognitive Science & HCI Primitives (GPT-6.3 Astra), Frontier GenUI Tear-Down & Quiet-Cockpit Instruments (Grok 4.7), and Applied M5 Max Visual Compiler Architecture (Gemini 4 Neon), grounded against Tiago's real 58-item Radar corpus.

---

## 1. Executive Thesis

> **The fundamental unit of Radar must NOT be a message. It must be a verified CHANGE in the human's mental model of an ongoing Situation.**

Resizable windows, calm colors, and 5 static card templates (`VetoPresentation`) are *cockpit hygiene* — necessary plumbing, not an ingestion breakthrough. They still leave the human performing the most expensive cognitive and physical operations by hand:
1. Mentally joining 5–6 fragmented cards about the same incident/subnet (worse, `humanizeHeadline` and `sanitizeHighlightText` actively *delete* `entity:` and `inc_` join keys before `Faixa` paints!).
2. Serially reading 34–56 line Markdown dumps (~58 seconds at 238 wpm per Brysbaert) or trusting a lossy 3-bullet prefix cut that treats position as salience.
3. Flicking vertically with an injured wrist through unchanged status lines just to discover *what actually changed since the last glance*.

---

## 2. Empirical Audit of Tiago's Real Radar Corpus (`ticker-board.json`)

| Measurement (58 real records: 15 active, 43 archived) | Value | Architectural Implication |
|---|---|---|
| Records with `fullContent` | 49 / 58 (81,943 chars total) | Optimize for dense operational/technical dossiers, not tweet-sized notifications |
| `fullContent` length | Median **1,320 chars (~34 lines)** · p90 **3,746 chars** · max **6,975 chars (56+ lines)** | Serial reading costs ~1 min per card; vertical scrolling hurts wrist ergonomics |
| Markdown tables | **36 / 58 (62%)** (15 `Field\|Value`, 9 `Metric\|Value`, 6 recurring sensor-status) | Majority of state deltas & coverage gaps are deterministically extractable before any LLM call |
| Incident / entity repetition | **29 records** cite incident IDs; **18 distinct IDs**, **7 recurring**; one ID spans **5 records, 4 dedupe keys, 2 separate interactions** | Message-level `dedupe_key` fails completely; requires a **many-to-many** Situation graph preserving independent decision branches |
| Multi-incident digests | **4 records** cite multiple incident IDs | Naive 1-to-1 clustering conflates separate incidents; digests must *link* to situations without merging histories |
| Prose-only incidents | ~75% lack pre-built `visual.series` charts | Detached `Lente` rarely triggers today because prose has no deterministic visual instrument |

---

## 3. Cognitive Science & Pioneering HCI Foundations

| Domain & Primary Literature | Core Mechanism | Direct MiniBox Mechanism |
|---|---|---|
| **Pre-Attentive Vision** — Treisman & Gelade (1980), Healey/Booth/Enns, Ware (*Information Visualization*), Palmer (1992), Cleveland & McGill (1984), Blascheck et al. (smartwatch thresholds <300ms) | Parallel detection of hue, aligned position, length, enclosure, and proximity happens in **200–300 ms**; serial reading runs at ~238 wpm (Brysbaert, 190-study meta-analysis). | **0.3s** = *where attention is needed* (stable peripheral slot + single salient accent); **3s** = *what changed* (aligned diff / disagreement); **15s** = *exact grounded proof*. |
| **Cognitive Load & Working Memory** — Sweller (1988, 2010), Cowan (2001: 3–5 chunks) | Reconstructing prior state, decoding slugs, and diffing two reports in working memory is pure *extraneous load*. | AI performs state reconciliation against **Tiago's last reviewed baseline** (`lastSeenRevision`), delivering only **Identity + Baseline + Verified Delta + Decision Implication**. |
| **Display-by-Exception (Quiet Cockpit)** — Boeing / NASA glass-cockpit HCI, Bloomberg stable spatial addresses | Agreement stays **dark**. Only disagreement/exception is lit. Stable spatial addresses turn location into memory; layout variance destroys calm. | **Disagreement-Only Glass**: fixed Obsidian SwiftUI grammar; unchanged fields collapse dark; LLM selects grounded claims & spans, **never** arbitrary random HTML layouts. |
| **Micro-Macro, Small Multiples & Sparklines** — Edward Tufte (*Envisioning Information*), Gleicher et al. (2011 explicit difference encoding) | Explicit encoding of `Last Reviewed → Now → Δ` eliminates mental subtraction across separate cards. | Native **Aligned Baseline Diff** & **Coverage Exception Matrix** sorted worst-gaps-first. |
| **Viewspecs, Semantic Zoom & Explorable Explanations** — Engelbart (NLS), Bederson & Hollan (Pad++), Bret Victor (*Magic Ink*, *Explorable Explanations*), Ink & Switch (*Potluck*, *Embark*, *Malleable Software* 2025) | Zooming changes **representation**, not font size; source text remains the live substrate so hovering any visual element lights its exact source span. | **4-Level Semantic Zoom (`Z0 → Z1 → Z2 → Z3`)** + **Sentence Playhead** (horizontal scrub along deterministic heat spine starting at first new mark — zero vertical wrist flicking!). |
| **Dual-Coding & Modality Effect** — Paivio & Csapo (1973), Mayer & Moreno (1998), Mayer/Heiser/Lonn (2001 redundancy penalty), Martin (1988 irrelevant speech) | Pairing persistent visual geometry with a short non-redundant spoken *implication* (5–8s, 11–18 words) cuts eye fatigue; unsolicited speech disrupts reading. | **Opt-in 6-Second AudioBrief Whisper** (`⌘⇧A`, offline macOS voice <120ms start, instant cancel) explaining *why the visual change matters* without reading labels aloud. |
| **Attention Residue & Interruption Cost** — Leroy (2009), Leroy & Glomb (2017), Mark/Gudith/Klocke (CHI 2008), Iqbal & Bailey (CHI 2008) | Interrupted humans compensate by working faster while suffering higher stress & errors; breakpoint scheduling cuts cost. | 3 explicit tiers: **Peripheral** (silent, zero focus steal), **Available** (consolidated at natural break), **Interruptive** (explicit rule only). |

---

## 4. Converged Architecture: Four Breakthrough Instruments (Zero Visual Slop)

### Instrument 1 — Situation Collapse & Mental-Model Delta (`MiniBoxStory`)
- **Many-to-many entity graph** keyed strictly by **deterministic verifiable literals** (never embedding guesses): `CIDR /24` (auto-derived from IPv4), `entity:*`, `inc_*`, `WebACL`, `owner/repo#PR`, `streamID`, `dedupeKey`.
- Preserves **independent decision branches** (a story with 5 updates and 2 interactions keeps each interaction's status/expiry intact).
- Computes `StoryStructuralDiff` (table row/cell diffs, metric shifts, new entities) against **`lastSeenRevision`** (which advances *only* on explicit user view, never on auto-open!).
- Zero-change repeats fold silently into `×N` without waking the HUD or spending an M5 Max call.
- **Stop deleting join keys** in `TickerAILayerEngine` — display human-readable situation identity (`80.253.249.0/24 · QWINS`) with provenance intact.

### Instrument 2 — Disagreement-Only Glass & Aligned Baseline Diff
- **Quiet-Cockpit Rule:** Agreement stays dark (`12 campos sem mudança` collapsed). Only verified exceptions/deltas are lit.
- **Coverage Audits** (`8 blind WebACLs, 30 unprotected origins`): extracts Commanded vs Actual grounded sets and lights **only the uncovered set difference**. `← / →` steps one uncovered item at a time in one fixed band; `Space` pins it directly into the reply draft. **Zero vertical scrolling.**
- **Recurring Tables/Digests**: renders aligned `Última leitura → Agora → Δ` (`94% → 98% (+4 pp)`) with strict unit/denominator matching (changed definitions break continuity visibly; missing data stays `desconhecido`).

### Instrument 3 — 4-Level Semantic Zoom (`Z0 → Z1 → Z2 → Z3`) + Sentence Playhead & Hover-to-Proof
Zoom changes **representation**, never font size (controlled by keys `1–4`, `Space`, `Esc`, `⌘+Scroll` haptic detents):
- **`Z0` · Peripheral Horizon (0.3s):** Stable horizontal slots per ongoing workstream in `Faixa` (quiet streams stay put — nothing reorders underneath your eyes), posture dot, grammar glyph, `×N · +Δ` badge, distinct decision outline.
- **`Z1` · Visual Synthesis Surface (3s):** Fixed Obsidian visual grammar chosen by topology (`situationDiff`, `disagreementMatrix`, `topologyMap` via deterministic Swift `ObsidianSVGCompiler` inside zero-JS CSP sandbox + native `hitRegions`, `decisionGate` Risk×Reversibility×Confidence instrument, `draftDiff`), plus optional **6-second AudioBrief Whisper**. **LLM NEVER emits raw HTML/CSS.**
- **`Z2` · Sentence Playhead & 180ms Hover-to-Proof (15s):**
  - **Sentence Playhead (for long prose/architecture dumps):** Verbatim source tape with a deterministic **heat spine** marking lines containing numbers, entities, paths, or negations. Playhead starts on the **first NEW mark** (not line 1!). Horizontal two-finger scrub or `← / →` glides sentence-by-sentence while the eye stays locked in ONE calm horizontal band (millimeters of lateral movement instead of flicking 56 lines).
  - **Hover-to-Proof:** 180ms hover dwell on any `Z1` node/cell/metric projects its exact verified line range (`[M6:L05]`) into `Lente`, with explicit **`Observado` / `Derivado` / `Inferido`** badges (zero silent inference promoted to fact!).
- **`Z3` · Full Story Dossier & Direct Steer:** Switch across all folded messages (`#1..#N`), edit drafts inline, drop visual mock pins, or voice-steer (`"mostra só as WebACLs sem rate-limit"`).

### Instrument 4 — M5 Max 125B Re-Architected as a Fast, Grounded Reconciler
- **100% static KV-cached system prompt** (move dynamic filter rules to user prompt) → warm TTFT drops from ~540ms to **~180–260ms**.
- **Deterministic 0ms first paint** (Situation collapse + table diff + heat spine render *before* the model speaks — no spinner ever blocks the glass!).
- **2-lane inference gate** (Lane 0 = interactive/open story preempts Lane 1 background triage; `duplicateNoChange` folds skipped).
- **Compact `VisualGrammarIR`** (70–150 tokens @ 147 tok/s → **~0.5–1.0s** decode) with span-scoped verification (`[msgIdx, startLine, endLine]`), ±2-line rescue, and strict drop/downgrade ladder (100.0% numeric grounding invariant).

---

## 5. Falsifiable KPIs & Real-Corpus Benchmark Gate

| KPI | Operational Definition | Phase 1 Acceptance Target |
|---|---|---|
| **1. Time to accurate decision** | Stimulus → first correct disposition + reason (counterbalanced 300ms / 3s / 15s probes) | **≥ 40% faster** median, 0 accuracy drop |
| **2. Physical interaction cost** | Clicks + key presses + vertical scrolls + window switches per decision | **≥ 60% fewer** clicks/scrolls, 0 mandatory window switches |
| **3. Evidence-preserving compression** | `1 − displayed words / source words` + observed factual precision | **≥ 75% prose reduction**, **100.0%** observed precision |
| **4. Story compression** | Source records ÷ independent story reviews on the 58-item corpus | **≥ 35% fewer** rows (≥ 2× on recurring incidents), **0** false merges, **100%** decision preservation |
| **5. Interruption recovery & Latency** | Resumption latency + warm M5 Max E2E | **≥ 30% faster** recovery; **0ms** deterministic first paint; **≤ 1.1s** p50 M5 Max IR upgrade |

---

## 6. Recommended Build Order (3 Focused, Verifiable PRs)

1. **PR-Next-1 — Situation Collapse + Aligned Baseline Diff + Disagreement-Only Glass** *(kills ~40% of rows & vertical scroll on Tiago's real 58-item corpus; includes `MiniBoxBench` real-corpus scorecard).*
2. **PR-Next-2 — Sentence Playhead + 4-Level Semantic Zoom (`Z0→Z3`) + 180ms Hover-to-Proof in `Lente` + Static KV-Cached M5 Max `VisualGrammarIR` + `ObsidianSVGCompiler`.**
3. **PR-Next-3 — Opt-In 6-Second AudioBrief Whisper (`⌘⇧A`) + Persistent Spatial Peripheral Map + Voice Steer.**


---

## 7. Round 2 Adversarial Cross-Fire — Final Converged Ruling (Astra 6.3 × Grok 4.7 × Neon)

Tiago challenged Round 1 directly: *did locking to 3 fixed cockpit views kill flexible, custom on-the-fly visual synthesis?* All three models cross-examined Round 1 against real adversarial dumps (Praxis performance report, 58-item Radar corpus, unseen 6-model benchmarks, Norte positioning) and converged on **one binding architecture**:

### Core Thesis
> **"Keep the cockpit predictable. Let the explanation change radically. Compile the evidence once; recompose the explanation repeatedly."**

### 5 Binding Decisions (Resolving All Round 1 Clashes)
1. **Composable Native Visual Scene Graph (`MiniBoxVisualCanvas`), NOT a Closed 1-of-N Template Picker AND NOT Raw LLM HTML/SVG:**
   - **Dropped `ObsidianSVGCompiler` / `customSVG`:** Zero second paint path, zero LLM-authored coordinates/HTML/CSS. SwiftUI owns 100% of geometry, typography, WCAG contrast, and `miniboxScale`, reusing existing `MiniBoxDiagramView` for `flowGraph`.
   - **8 Orthogonal Native Primitives composed into 1–3 blocks on 4 deterministic Obsidian grids (`1`, `h+r`, `2up`, `h/2`):** `deltaStrip`, `exceptionMatrix`, `magnitudeBars`, `quadrant2D`, `stageSpine`, `flowGraph` (via `MiniBoxDiagram`), `postureDial`, and `evidenceLens` (`Sentence Playhead` as residue & prose fallback).
2. **Two-Tier Malleable On-the-Fly Reframing (`VisualLensReprojector`):**
   - **Tier 0 (`0 ms`, zero LLM):** Pure Swift re-projection over the compiled `EvidenceTable` (`Comparar ↔ Barras ↔ 2D ↔ Matriz ↔ Estágios ↔ Fluxo ↔ Frases`). Enforces **anti-quiet-slop gates**: refuses to plot a 2D quadrant unless 2 numeric axes exist in source (shows `"eixo ausente no texto"`), refuses a flow without ≥2 explicit verb-edges, never stretches a bar for missing data (`desconhecido`).
   - **Tier 1 (M5 Max 125B, async, never blocks):** Semantic reframing for open human questions (*"Vale migrar?"*, *"Isola só riscos irreversíveis"*, *"O que falta provar?"*) over the same immutable `IndexedSourceDocument` with `⌘Z` undo stack.
3. **Hardened Grounding & Real Adversarial Guards (Fixing `VetoPresentation.swift:208`):**
   - Both sides of a comparison (entity, value, unit, scope) must ground to verified `[M#:L##]` spans (`Observado` / `Derivado` / `Inferido`).
   - **Arithmetic contradiction detector** (catches real Praxis trap: `5,187 / 6,144 MB` reported as `96%` vs `84.4%` actual).
   - **Explicit unknowns & partial lists** (catches real Radar trap: `30 origins` with only `25` listed preserves `+5 não listados` instead of pretending completeness; never fabricates links across unrelated reports or resurrects expired approvals).
4. **Honest Latency Contract:**
   - **0 ms deterministic first paint** (extracted Fact Table / Compare / Exception Matrix paints immediately — zero spinner blocking the glass!).
   - Asynchronous M5 Max 125B upgrade (~1.0–1.6s realistic E2E; static KV-cached system prompt + 2-lane priority gate benchmarked empirically rather than assumed).
5. **Flipped Build Order (Approved 2–1 by Astra + Neon; delivers on-the-fly visual magic on Day 1!):**
   - **PR 1 — Living Composable Visual Synthesis (`MiniBoxVisualCanvas`)**: `IndexedSourceDocument` + `EvidenceTable` + `VisualSceneSpec` + `VisualSceneVerifier` (with contradiction & unknown guards) + 6 core native primitives (`deltaStrip`, `exceptionMatrix`, `magnitudeBars`, `quadrant2D`, `stageSpine`, `flowGraph` via `MiniBoxDiagram`) + **Tier-0 (`0ms`) & Tier-1 On-the-Fly Reframing** inside **BOTH Radar and Chat**, gated on 4 diverse real dumps (Praxis CPU vs VPS, Active Defense WebACL, unseen 6-model benchmark, Norte prose strategy).
   - **PR 2 — Persistent Situational Intelligence**: Many-to-many `MiniBoxStory` Situation Collapse (stop stripping `entity:`/`inc_` before indexing), independent decision branches, `lastSeenRevision` baseline diffs, `timelineRibbon`, `Sentence Playhead` (`evidenceLens`), 180ms Hover-to-Proof in `Lente`, and automated 58-item `MiniBoxBench` scorecard.
   - **PR 3 — Hands-Free Mastery**: Persistent `Z0` peripheral slots in `Faixa`, opt-in 6-second AudioBrief Whisper (`⌘⇧A`), voice-to-lens reframing, and persistent preferred perspectives per report type.
