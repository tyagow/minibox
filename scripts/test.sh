#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

FILTER=""
CHANGED_MODE=false
DIFF_BASE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --filter)
      FILTER="${2:-}"
      shift 2
      ;;
    --changed)
      CHANGED_MODE=true
      if [[ $# -ge 2 && "${2}" != --* ]]; then
        DIFF_BASE="$2"
        shift 2
      else
        shift
      fi
      ;;
    *)
      echo "ERROR: Unknown option '$1' (supported: --filter <regex>, --changed [base-ref])" >&2
      exit 1
      ;;
  esac
done

# Auto-derive targeted Swift Testing filter when --changed is requested (keeps inner loop ~3-8s)
if [[ "$CHANGED_MODE" == "true" && -z "$FILTER" ]]; then
  if [[ -z "$DIFF_BASE" ]]; then
    if git rev-parse --verify --quiet origin/main >/dev/null 2>&1; then
      DIFF_BASE="origin/main"
    else
      DIFF_BASE="HEAD"
    fi
  fi

  CHANGED_FILES="$({
    git diff --name-only "${DIFF_BASE}...HEAD" 2>/dev/null || true
    git diff --name-only 2>/dev/null || true
    git diff --cached --name-only 2>/dev/null || true
    git ls-files --others --exclude-standard 2>/dev/null || true
  } | sort -u)"

  # Fall back to full test suite if shared core/catalog/app/manifest changed or nothing detected
  if [[ -n "$CHANGED_FILES" ]] && ! echo "$CHANGED_FILES" | grep -qE '^(Sources/(MiniBoxCore|MiniBoxCatalog|MiniBoxApp)/|Package\.swift$)'; then
    PATTERNS=()
    echo "$CHANGED_FILES" | grep -qE '^(Sources/PrismTool/|Tests/MiniBoxTests/(Prism|UnifiedPrism|AudioBrief))' && PATTERNS+=("Prism|AudioBrief")
    echo "$CHANGED_FILES" | grep -qE '^(Sources/TickerTool/|Tests/MiniBoxTests/Ticker)' && PATTERNS+=("Ticker")
    echo "$CHANGED_FILES" | grep -qE '^(Sources/SnapShotTool/|Tests/MiniBoxTests/(MiniBoxTests|SnapShot))' && PATTERNS+=("SnapShot|MiniBox")

    if [[ ${#PATTERNS[@]} -gt 0 ]]; then
      FILTER="$(IFS='|'; echo "${PATTERNS[*]}")"
      echo "==> Diff-aware fast test filter: --filter '${FILTER}' (base: ${DIFF_BASE})"
    fi
  else
    echo "==> Core/shared files changed — running full test suite."
  fi
fi

EXTRA_FLAGS=()
DEVELOPER_DIR_ACTIVE="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEVELOPER_DIR_ACTIVE" == "/Library/Developer/CommandLineTools"* ]]; then
  # Git hooks and xcrun may export SDKROOT=MacOSX27.0.sdk / MacOSX.sdk which lacks SwiftUIMacros under CLT.
  if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
    if [[ -z "${SDKROOT:-}" || "${SDKROOT}" == *"MacOSX27."* || "${SDKROOT}" == *"MacOSX.sdk" ]]; then
      export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    fi
  fi
  if [[ -f "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib" ]]; then
    EXTRA_FLAGS+=(-Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib)
  fi
fi

if [[ -n "$FILTER" ]]; then
  EXTRA_FLAGS+=(--filter "$FILTER")
fi

# Each test has its own preference domain with a UUID in its name, and macOS keeps the empty file. Remove only those.
# Leftovers only: several runs share this Mac's $TMPDIR and preference folder (one per worktree or agent), and a run that
# ends must never delete the folders and defaults of a run still in progress. A test makes and removes its own folder in
# seconds, and a full run stays under two hours, so nothing touched in the last 3 hours is swept.
sweep() {
  local prefs="$HOME/Library/Preferences" uuid='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  find -E "$prefs" -maxdepth 1 -type f -mmin +180 -regex "$prefs/(com\.tiago\.)?minibox[^/]*${uuid}[^/]*\.plist" -delete 2>/dev/null || true
  find -E "${TMPDIR:-/tmp}" -maxdepth 1 -mmin +180 -regex ".*/minibox\.(test|preview)\.[^/]*${uuid}" -exec rm -rf {} + 2>/dev/null || true
  find -E "${TMPDIR:-/tmp}/minibox-tests" -mindepth 1 -maxdepth 1 -mmin +180 -regex ".*${uuid}" -exec rm -rf {} + 2>/dev/null || true
}
trap sweep EXIT

if [[ ${#EXTRA_FLAGS[@]} -gt 0 ]]; then
  swift test "${EXTRA_FLAGS[@]}"
else
  swift test
fi
