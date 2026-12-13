# MiniBox Mobile (iPhone + iPad)

Native SwiftUI companion for the MiniBox Mac Radar. The Mac board stays authoritative; the phone renders,
shows proof, and sends deliberate, Face ID–signed answers over Tailscale HTTPS. Design and contract:
[`docs/plans/2026-12-13-minibox-mobile-architecture.md`](../docs/plans/2026-12-13-minibox-mobile-architecture.md).

## Generate and build

```bash
brew install xcodegen          # once
cd Mobile && xcodegen generate
open MiniBoxMobile.xcodeproj   # set your team under Signing & Capabilities
xcodebuild -project MiniBoxMobile.xcodeproj -scheme MiniBoxMobile \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Requirements before the first build:

- Full Xcode with the iOS 17+ SDK (Command Line Tools have no iPhoneOS SDK).
- The root `Package.swift` must declare `.iOS(.v17)` and the `MiniBoxSharedCore` library product (milestone M1).
  The app links only that product.

## Layout

| Path | What it holds |
|---|---|
| `project.yml` | XcodeGen spec: app target, WidgetKit extension, Info.plist keys, shared files |
| `MiniBoxMobile/App/` | App entry, background refresh, main-actor store, Tier-0 compiler actor, Live Activity controller |
| `MiniBoxMobile/Core/` | Foundation-only models and policies (origin, backoff, drafts, hold gate, pins, voice intents) |
| `MiniBoxMobile/Security/` | Keychain, Secure Enclave P-256 signer, protected offline store |
| `MiniBoxMobile/Networking/` | Hub client, SSE stream, M5 inference client, and `MobileWireBridge.swift` |
| `MiniBoxMobile/Views/` | Pairing, Radar shell (iPhone/iPad), card stage, blocks, decisions, mock deck, voice and chat |
| `MiniBoxMobileWidgets/` | `RadarActivityAttributes.swift` (shared with the app) and the Live Activity UI |

`Networking/MobileWireBridge.swift` is the only file that reads `MiniBoxSharedCore` wire DTO fields.
Its header lists every assumed field; align names there when M1 lands.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false`: the app uses HTTPS and Apple's CryptoKit/Security for
authentication and signing only. Confirm this answer in App Store Connect before the first TestFlight upload.
