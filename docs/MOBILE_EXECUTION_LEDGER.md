# MiniBox Mobile (iPhone & iPadOS) — Separate Agile Execution Ledger

**Operating Mode:** High-velocity agile delivery in ONE unified Swift repo (`projects/minibox`). Zero web fork. Zero duplicated visual engines.  
**Orchestration Rule:** Isolated from desktop Q-02/Q-04 queue; big parallel milestones (`M1`, `M2`, `M3`), full adversarial review at major milestone integration gates (not micro-ceremony per slice).

---

## Active Sprint 1 — Full Vertical Slice (In Parallel Right Now)

| Milestone | Owner | Branch / Scope | Status |
|---|---|---|---|
| **M1** | **Gemini 4 Neon** | `t3/mobile-m1-shared-core` (`b189c1d`) — Pure cross-platform `MiniBoxSharedCore` SwiftPM library (`.macOS(.v14)` + `.iOS(.v17)`), shared `IndexedSourceDocument`, `VisualSceneSpec`, `VisualSceneCompiler`, `MiniBoxDiagram*`, `MiniBoxDisplayScale`, canonical `MiniBoxMobileProtocol` wire DTOs, `CryptoKit` P-256 signature helper & `MobileSSELineParser`. | **DONE (`b189c1d` · 460/460 PASS)** |
| **M2** | **GPT-6.3 Astra** | `t3/mobile-m2-mac-operator-hub` (`5c04381`) — Dedicated default-off loopback Operator HTTP/SSE Server (`127.0.0.1:4790`), `TickerMobilePairingStore` (90s single-use QR secret, SHA-256 token digests, P-256 keys, instant revoke), serialized Mac-vs-iPhone race-safe decision authority (`challenge` + `respond` + `operation_id`), bidirectional archive, allowlisted asset proxy, and **Settings → Mobile** QR UI. | **DONE (`5c04381` · 457/457 PASS)** |
| **M3** | **Claude Opus 5.5** | `t3/mobile-m3-ios-app` — Complete native SwiftUI iPhone & iPadOS app (`Mobile/MiniBoxMobile/`), `Mobile/project.yml` (XcodeGen), Keychain + Secure Enclave Face ID signing, QR scanner, Z0/Z1/Z2 paged Radar + iPad 65/35 Teatro, **Decision Sheet (`Uma por vez` + `Lista`)**, 850ms hold-to-confirm bar, A/B/C/D Mock Deck with 72pt 2× loupe, pt-BR Voice-to-Lens + 6s AudioBrief, direct M5 Max Quick Chat, and Dynamic Island Live Activity (`Mobile/MiniBoxMobileWidgets/`). | **RUNNING** |
| **M4** | **Orchestrator + Dual Review** | Unified integration branch `feat/minibox-mobile-v1` (merges M1 + M2 + M3 + adds `MiniBoxDecisionSheetView` into `MiniBoxSharedCore` once PR #16 merges) → macOS full verification (`./scripts/ai-verify.sh --full`) + iOS Xcode CI job / build + big milestone review + live Mac Hub build with QR pairing! | **QUEUED** |
