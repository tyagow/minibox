#!/bin/bash
# Build, provision, install and open MiniBox Mobile on one paired iPhone.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.local/bin:$PATH"

if [[ $# -gt 1 || ( $# -eq 1 && $1 != --check ) ]]; then
    echo "Usage: $0 [--check]" >&2
    exit 2
fi
missing=0
if ! xcodegen --version >/dev/null 2>&1; then
    echo "Missing XcodeGen. Install the official release as described in Mobile/README.md."
    missing=1
fi
developer=$(xcode-select -p 2>/dev/null || true)
if [[ "$developer" != */Xcode*.app/Contents/Developer ]]; then
    echo "Full Xcode required. Current selection: ${developer:-none}"
    echo "Install and open Xcode with iOS support, then run:"
    echo "sudo xcode-select -s /Applications/Xcode.app"
    echo "sudo xcodebuild -license accept"
    echo "Signing and iPhone checks require Xcode."
    exit 1
fi
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 || ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    echo "Open Xcode, finish installing iOS support and accept the license (sudo xcodebuild -license accept)."
    exit 1
fi

# Honor a team already selected in Xcode before regenerating the project.
project=Mobile/MiniBoxMobile.xcodeproj
team=${DEVELOPMENT_TEAM:-}
if [[ -z "$team" && -d "$project" && ${1:-} != --check ]]; then
    team=$(xcodebuild -project "$project" -target MiniBoxMobile -configuration Debug -showBuildSettings 2>/dev/null |
        awk '$1 == "DEVELOPMENT_TEAM" {print $3}' || true)
fi
# Fresh projects have no team setting. Check the teams Xcode lists for signed-in accounts.
if [[ -z "$team" ]]; then
    for key in IDEProvisioningTeamByIdentifier IDEProvisioningTeams; do
        team=$(defaults read com.apple.dt.Xcode "$key" 2>/dev/null |
            awk '$1 == "teamID" {gsub(/[";]/, "", $3); print $3}' | sort -u || true)
        [[ -z "$team" ]] || break
    done
fi
if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "No unique signing team. Sign in under Xcode → Settings → Accounts and select your Personal Team."
    echo "If needed, set DEVELOPMENT_TEAM to the 10-character Team ID."
    missing=1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
xcrun devicectl list devices --json-output "$tmp/devices.json" >/dev/null
# xcodebuild takes the hardware UDID. devicectl takes the CoreDevice identifier.
if ! device=$(python3 - "$tmp/devices.json" "${IPHONE_UDID:-}" <<'PY'
import json, sys
phones = []
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw = d.get("hardwareProperties", {})
    conn = d.get("connectionProperties", {})
    udid = hw.get("udid")
    if not udid or (sys.argv[2] and udid != sys.argv[2]):
        continue
    if not hw.get("productType", hw.get("deviceType", "")).startswith("iPhone") or hw.get("reality") == "simulated":
        continue
    if conn.get("pairingState") != "paired" or conn.get("transportType") == "sameMachine":
        continue
    if conn.get("tunnelState") == "unavailable" or not (conn.get("transportType") or conn.get("tunnelState") == "connected"):
        continue
    phones.append((udid, d["identifier"], d.get("deviceProperties", {})))
if not phones:
    sys.exit("Connect and unlock the iPhone, trust this Mac and pair it in Xcode.")
if len(phones) > 1:
    sys.exit("Multiple iPhones detected. Set IPHONE_UDID to the intended device UDID.")
udid, identifier, props = phones[0]
if props.get("developerModeStatus") == "disabled":
    sys.exit("Enable Developer Mode under Settings → Privacy & Security on the iPhone.")
print(udid, identifier)
PY
); then
    missing=1
fi
[[ "$missing" == 0 ]] || exit 1
if [[ ${1:-} == --check ]]; then
    echo "Xcode, iOS SDK, XcodeGen, signing team and paired iPhone detected."
    exit 0
fi

read -r udid identifier <<< "$device"
xcodegen generate --spec Mobile/project.yml
derived="$PWD/Mobile/DerivedData"
xcodebuild -project "$project" -scheme MiniBoxMobile -configuration Debug \
    -destination "platform=iOS,id=$udid" -derivedDataPath "$derived" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration DEVELOPMENT_TEAM="$team" build
app="$derived/Build/Products/Debug-iphoneos/MiniBoxMobile.app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun devicectl device install app --device "$identifier" "$app"
if ! xcrun devicectl device process launch --device "$identifier" "$bundle"; then
    echo "Keep the iPhone unlocked. If prompted, trust the developer under Settings → General → VPN & Device Management, then open MiniBox."
    exit 1
fi
echo 'On the Mac, open Settings → Mobile → “Conectar iPhone”. Scan the QR code in MiniBox on the iPhone.'
