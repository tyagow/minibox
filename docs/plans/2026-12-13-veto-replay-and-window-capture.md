# Veto Replay + 1-Click Capture Modes (`Área · Janela · Monitor`)

Architecture blueprint authored by GPT-6.3 Astra and implemented in Wave 8 (`PR #25`, `Veto v5.2.23`).

## 1. Architecture
- **`SnapShotTool`** owns all capture modes, hardware HEVC replay recording, ring-buffer storage, privacy guardrails, and the Direction D Cinema Time-Ribbon scrubber (`ReplayLiveStageView` / `ReplayScrubberStageView`).
- **`MiniBoxCore`** exposes `MiniBoxImageStudioBus` so Replay frames and SnapShot captures hand off cleanly to Veto's **A + D Spatial Cinema Darkroom Image Studio** (`PrismTool`) with zero cross-tool imports (Rule R01/R02).

## 2. 1-Click Capture Modes (`Área · Janela · Monitor`)
- **`CaptureModePicker`:** Floating Liquid Glass pill with 1-click switching (zero awkward modifier holds).
- **`CaptureWindowResolver`:** Uses `SCShareableContent` + `CGWindowListCopyWindowInfo` + `SCContentFilter(desktopIndependentWindow:)` + `SCScreenshotManager.captureImage` to capture any window across multi-monitor setups (including negative-origin ultrawides and vertical displays) at full native Retina resolution without leaking overlapping windows or requiring Accessibility permission.

## 3. Multi-Monitor Hardware HEVC Replay (`2 fps`, Adjustable `1–60 min`)
- One `SCStream` per active display (`SCContentFilter(display:excludingApplications:exceptingWindows:)` excluding Veto and blocked privacy apps at source).
- NV12 `queueDepth = 3`, `minimumFrameInterval = 0.5s` (`2 fps`), longest edge capped at `1440 px` (all 3 monitor queues combined `~15.25 MB`, keeping total Replay RAM increment `< 50 MB`).
- Persistent `VTCompressionSession` per display with `kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder = true` (`~800 kbps` aggregate = `~6 MB/min` disk; `~30 MB` for 5 min, `~360 MB` for 60 min).
- Atomic 15-second `.partial.mov` → `.mov` segments in `~/Library/Caches/Veto/Replay/<displayUUID>/` (`0700` dir, `0600` files) with startup orphan cleanup, immediate retention eviction, and generation-safe `clear()`.
- Strictly opt-in (`enabled = false` by default), auto-pauses on sleep/lock/sensitive apps (`1Password`, `Keychain Access`, `Passwords`, `Bitwarden`, user-editable), and suppressed in test environments (`XCTestConfigurationFilePath` / `MINIBOX_QUIET_TESTS`).
