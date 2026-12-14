# MiniBox Mobile (iPhone + iPad)

Native SwiftUI companion for the MiniBox Mac Radar. The Mac board stays authoritative; the phone renders,
shows proof, and sends deliberate, Face ID–signed answers over Tailscale HTTPS. Design and contract:
[`docs/plans/2026-12-13-minibox-mobile-architecture.md`](../docs/plans/2026-12-13-minibox-mobile-architecture.md).

## First iPhone build

**Ready for the first build.** M4 merged in [#18](https://github.com/tyagow/minibox/pull/18).
XcodeGen 2.49.1 generated both targets and the plists. The app has never been compiled for iOS.
Signing, installation, pairing, Face ID and Live Activities still need a physical device.

1. Install full Xcode with iOS support (Swift 6, Xcode 16.4 or newer compatible with your phone).
   Open it once, finish setup and sign in under Settings → Accounts. A free Personal Team works for
   development. If the command line still selects Command Line Tools, run
   `sudo xcode-select -s /Applications/Xcode.app` and `sudo xcodebuild -license accept`.
2. Connect the unlocked iPhone (iOS 17+) by USB, trust the Mac and pair in Xcode. Enable Developer
   Mode under Settings → Privacy & Security and restart the phone if prompted.
3. From the repository root run `Mobile/scripts/build-ios.sh`. It regenerates the ignored project,
   builds Debug with automatic provisioning, installs the app and launches it. If iOS asks for
   developer trust, use Settings → General → VPN & Device Management, then open MiniBox.
4. With Tailscale connected on both devices, open **Settings → Mobile → Conectar iPhone** on the
   Mac and scan its QR code in MiniBox. This Mac action sets up the private HTTPS route.

`Mobile/scripts/build-ios.sh --check` reports prerequisites without generating, provisioning,
building or installing. It exits nonzero if setup is incomplete. If Xcode lists multiple teams or
phones, set `DEVELOPMENT_TEAM` (10-character team ID) or `IPHONE_UDID` (hardware UDID).
Both bundle IDs include the team ID. The widget adds `.widgets`. Push and APNs are disabled.
The app requires HTTPS on `*.ts.net` for pairing and inference. ATS has no exceptions.
Mobile mock pins are local to the Mac and phone. External stream answers with pins are rejected.

### XcodeGen on a new Mac

Download `xcodegen.zip` from the [official releases](https://github.com/yonaskolb/XcodeGen/releases/latest)
and verify its SHA-256 against the release asset digest. Extract the `xcodegen` directory to
`~/.local/xcodegen`, then link both the binary and its settings presets once.

```bash
mkdir -p ~/.local/bin ~/.local/share
ln -s "$HOME/.local/xcodegen/bin/xcodegen" ~/.local/bin/xcodegen
ln -s "$HOME/.local/xcodegen/share/xcodegen" ~/.local/share/xcodegen
```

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
The app links only the root Swift package’s `MiniBoxSharedCore` product.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false`: the app uses HTTPS and Apple's CryptoKit/Security for
authentication and signing only. Confirm this answer in App Store Connect before the first TestFlight upload.
