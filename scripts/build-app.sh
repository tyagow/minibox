#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MiniBox"
# The name people see (menu bar, permission prompts, the macOS capture indicator). The bundle, the binary and
# /Applications/MiniBox.app keep their names so permissions and the updater keep working.
DISPLAY_NAME="Veto"
BUNDLE_ID="com.tiago.minibox"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"

# Read canonical version from VERSION file (overridable via MINIBOX_VERSION or --version)
if [[ -n "${MINIBOX_VERSION:-}" ]]; then
  VERSION="${MINIBOX_VERSION#v}"
elif [[ -f "$ROOT_DIR/VERSION" ]]; then
  VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
  VERSION="${VERSION#v}"
else
  VERSION="2.1.0"
fi

INSTALL_TO_APPLICATIONS=false
CREATE_RELEASE_ZIP=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)
      INSTALL_TO_APPLICATIONS=true
      shift
      ;;
    --release-zip)
      CREATE_RELEASE_ZIP=true
      shift
      ;;
    --version)
      shift
      if [[ $# -eq 0 ]]; then
        echo "ERROR: --version requires a value (e.g. --version 2.1.0)" >&2
        exit 1
      fi
      VERSION="${1#v}"
      shift
      ;;
    *)
      echo "ERROR: Unknown option '$1' (supported: --install, --release-zip, --version X.Y.Z)" >&2
      exit 1
      ;;
  esac
done

BUILD_NUMBER="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo "1")"
ARCH="$(uname -m)"

echo "==> Building ${APP_NAME} v${VERSION} (build ${BUILD_NUMBER}, release)..."
cd "$ROOT_DIR"
DEVELOPER_DIR_ACTIVE="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEVELOPER_DIR_ACTIVE" == "/Library/Developer/CommandLineTools"* && -z "${SDKROOT:-}" && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
# Filter Apple CommandLineTools' benign missing-Developer-dir linker notice (real compiler/linker warnings still print).
set +e
swift build -c release 2>&1 | grep -v "ld: warning: search path '/Library/Developer/CommandLineTools/Developer/"
BUILD_STATUS="${PIPESTATUS[0]}"
set -e
if [[ "$BUILD_STATUS" -ne 0 ]]; then
  exit "$BUILD_STATUS"
fi

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
strip -x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

# MiniBoxAgentSkillInstaller copies these into ~/.minibox/bin for agent hooks and listeners.
for helper in minibox-listen.sh minibox-hook.sh; do
  install -m 0755 "$ROOT_DIR/scripts/$helper" "$APP_BUNDLE/Contents/Resources/$helper"
done

# Builds do Veto (docs/BUILDS.md): what changed and how to test, shown in Ajustes → Versão → O que mudou.
BUILD_DATE="$(date '+%d/%m/%Y %H:%M')"
BUILD_NOTES_STATE="$(python3 "$ROOT_DIR/scripts/build-notes.py" "$ROOT_DIR/docs/BUILDS.md" \
  "$APP_BUNDLE/Contents/Resources/BUILDS.md" "$BUILD_NUMBER" "$BUILD_DATE")"

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Veto uses Screen Recording for screenshots you take and, only while you turn it on, for Replay.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Veto uses the microphone only when you dictate to the Radar or the Chat.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Veto uses Speech Recognition to turn what you dictate into text.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>${BUNDLE_ID}.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>minibox</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

SIGN_IDENTITY="${MINIBOX_SIGN_IDENTITY:-}"
SIGN_TRUSTED=false
if [[ -z "$SIGN_IDENTITY" ]]; then
  if security find-identity -v -p codesigning "${HOME}/Library/Keychains/login.keychain-db" 2>/dev/null | grep -Fq '"MiniBox Local Dev"'; then
    SIGN_IDENTITY="MiniBox Local Dev"
    SIGN_TRUSTED=true
  elif security find-identity -p codesigning "${HOME}/Library/Keychains/login.keychain-db" 2>/dev/null | grep -Fq '"MiniBox Local Dev"'; then
    SIGN_IDENTITY="MiniBox Local Dev"
    SIGN_TRUSTED=false
  fi
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  if [[ "$SIGN_TRUSTED" == "true" ]]; then
    echo "==> Code signing with trusted stable identity '${SIGN_IDENTITY}'..."
  else
    echo "⚠️  Code signing with '${SIGN_IDENTITY}', but it is NOT trusted for Code Signing (macOS TCC will re-prompt on reinstall)."
    echo "    Fix once with: ./scripts/setup-signing.sh"
  fi
  codesign --force --deep --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP_BUNDLE"
else
  echo "==> Ad-hoc code signing (tip: run ./scripts/setup-signing.sh once so macOS keeps permissions across rebuilds)..."
  codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE"
fi

echo "==> Built: $APP_BUNDLE (v${VERSION}, build ${BUILD_NUMBER})"

if [[ "$CREATE_RELEASE_ZIP" == "true" ]]; then
  ZIP_NAME="MiniBox-v${VERSION}-macos-${ARCH}.zip"
  ZIP_PATH="$DIST_DIR/$ZIP_NAME"
  SHA_PATH="${ZIP_PATH}.sha256"
  echo "==> Packaging release archive: $ZIP_PATH..."
  rm -f "$ZIP_PATH" "$SHA_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
  (cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" > "$SHA_PATH")
  echo "==> Archive ready: $ZIP_PATH"
  echo "==> SHA-256: $(cat "$SHA_PATH")"
fi

if [[ "$INSTALL_TO_APPLICATIONS" == "true" ]]; then
  TARGET_APP="/Applications/${APP_NAME}.app"
  STAGED_APP="/Applications/.${APP_NAME}.app.staging.$$"
  echo "==> Installing atomically to ${TARGET_APP} (preserving macOS TCC bundle continuity)..."
  rm -rf "$STAGED_APP"
  ditto "$APP_BUNDLE" "$STAGED_APP"
  if [[ -d "$TARGET_APP" ]]; then
    BACKUP_APP="/Applications/.${APP_NAME}.app.prev.$$"
    rm -rf "$BACKUP_APP"
    mv "$TARGET_APP" "$BACKUP_APP"
    if mv "$STAGED_APP" "$TARGET_APP"; then
      rm -rf "$BACKUP_APP"
    else
      mv "$BACKUP_APP" "$TARGET_APP"
      rm -rf "$STAGED_APP"
      exit 1
    fi
  else
    mv "$STAGED_APP" "$TARGET_APP"
  fi
  echo "==> Installed: ${TARGET_APP}"
  if [[ "$BUILD_NOTES_STATE" == "stamped" ]]; then
    python3 "$ROOT_DIR/scripts/build-notes.py" "$ROOT_DIR/docs/BUILDS.md" "$ROOT_DIR/docs/BUILDS.md" \
      "$BUILD_NUMBER" "$BUILD_DATE" --fresh >/dev/null
    echo "==> docs/BUILDS.md: build ${BUILD_NUMBER} recorded. Commit it and post the entry on the Radar."
  else
    echo "WARNING: docs/BUILDS.md has nothing under 'Próximo build'. Write what changed and how to test, then reinstall." >&2
  fi
fi
