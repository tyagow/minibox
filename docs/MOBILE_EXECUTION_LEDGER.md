# MiniBox Mobile (iPhone & iPadOS) — Separate Agile Execution Ledger

**Operating Mode:** High-velocity agile delivery in ONE unified Swift repo (`projects/minibox`). Zero web fork. Zero duplicated visual engines.  
**Orchestration Rule:** Isolated from desktop Q-02/Q-04 queue; big parallel milestones (`M1`, `M2`, `M3`), full adversarial review at major milestone integration gates (not micro-ceremony per slice).

---

## Active Sprint 1 — Full Vertical Slice

| Milestone | Owner | Branch / Scope | Status |
|---|---|---|---|
| **M1** | **Gemini 4 Neon** | `t3/mobile-m1-shared-core` (`6f76583`) — Pure cross-platform `MiniBoxSharedCore` SwiftPM library (`.macOS(.v14)` + `.iOS(.v17)`), shared `IndexedSourceDocument`, `VisualSceneSpec`, `VisualSceneCompiler`, `MiniBoxDiagram*`, `MiniBoxDisplayScale`, canonical `MiniBoxMobileProtocol` wire DTOs, `CryptoKit` P-256 signature helper & `MobileSSELineParser`. | **DONE & INTEGRATED (`6f76583`)** |
| **M2** | **GPT-6.3 Astra** | `t3/mobile-m2-mac-operator-hub` (`c9f31e9` + `1897af1`) — Dedicated default-off loopback Operator HTTP/SSE Server (`127.0.0.1:4790`), `TickerMobilePairingStore` (90s single-use QR secret, SHA-256 token digests, P-256 keys, instant revoke), serialized Mac-vs-iPhone race-safe decision authority (`challenge` + `respond` + `operation_id`), Gen 3 `decision_sheet` + `decision_answers`, bidirectional archive, allowlisted asset proxy, and **Settings → Mobile** QR UI. | **DONE & INTEGRATED (`1897af1`)** |
| **M3** | **Claude Opus 5.5** | `t3/mobile-m3-ios-app` (`a30ffc1`) — Complete native SwiftUI iPhone & iPadOS app (`Mobile/MiniBoxMobile/`, 28 files, 7,260 lines), `Mobile/project.yml` (XcodeGen), Keychain + Secure Enclave Face ID signing, QR scanner, Z0/Z1/Z2 paged Radar + iPad 65/35 Teatro, **Decision Sheet (`Uma por vez` + `Lista`)**, 850ms hold-to-confirm bar, A/B/C/D Mock Deck with 72pt 2× loupe, pt-BR Voice-to-Lens + 6s AudioBrief, direct M5 Max Quick Chat, and Dynamic Island Live Activity (`Mobile/MiniBoxMobileWidgets/`). | **DONE & INTEGRATED (`a30ffc1`)** |
| **M4** | **Integration & Wire Alignment** | Unified branch `feat/minibox-mobile-v1` — M1 ↔ M2 ↔ M3 byte-identical wire alignment (snake_case envelopes, DER SPKI P-256 public key export, `minibox.mobile.pairing.code` 6-digit formula, `MobileCanonicalCrypto.buildChallengeBytes` & `MobileSSELineParser` verified directly against compiled `MiniBoxSharedCore`) → rebase onto `main` after PR #17 → full verification + PR #18. | **MERGED in [#18](https://github.com/tyagow/minibox/pull/18) (`2ad6214`)** |

### First iPhone build pending

Ready for the first build. The app and widget have **never been compiled for iOS**. XcodeGen 2.49.1
generated the project, both plists and the shared scheme. The Mac suite covers the shared core and
Hub, including rejection of signed mock pins on external streams. These checks do not verify the iOS SDK.

Follow the [device setup](../Mobile/README.md#first-iphone-build), then run `Mobile/scripts/build-ios.sh`
from the repository root. Confirm launch, QR pairing, a signed local decision and Live Activity on the
phone before marking device verification complete. APNs stays disabled.

---

## Agile Product Backlog (Mac + Mobile Unified)

| Priority | Item | Scope |
|---|---|---|
| **Next-1** | **Canais por IA (Mac + Mobile)** | Cada IA tem seu próprio canal com Tiago no Radar — filtrar e agrupar por IA todas as pages, mocks, decision sheets, alertas e mensagens daquela IA (+ filtros combináveis por data `Hoje/24h/7d/Tudo`, tipo de contrato e status `Aguardando/Respondidos/Arquivados`). |
| **Next-2** | **Adaptador Inteligente de Decision Sheets (Local AI)** | Quando uma IA externa enviar decisões em texto passivo com botão único (ex.: `brain-review` com apenas `"Enviar dúvida"` + URL externa), detectar automaticamente e oferecer 1-clique `"Abrir página do plano"` + opção de sintetizar/responder as decisões de forma estruturada direto no Radar. |
| **Next-3** | **T3 Code Push-Wake Bridge (Protocol Gen 4)** | Assinar `GET http://127.0.0.1:4789/api/responses/stream` (SSE) e injetar respostas do Radar diretamente em threads idle do T3 Code via `thread_id`. |
| **Next-4** | **Q-02 Active Defense Prod 2-Way & Q-04 `MiniBoxBench` (58-item)** | Deploy 2-way de aprovação de bloqueios no Active Defense + benchmark contínuo anti-slop. |
