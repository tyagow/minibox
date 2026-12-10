#!/usr/bin/env bash
set -euo pipefail

# MiniBox Tiered Deterministic Verification Gate
#
# Modes:
#   --quick          (~0.4s) Structure + Deterministic Static/AppKit Auditor (L0)
#   --fast           (~3-8s) L0 + Diff-aware incremental unit tests (L1, ideal for inner dev loop & pre-push)
#   --full (default) Full pre-deploy gate: L0 + Full Tests + Release .app Build + Live Signed Binary --smoke-check (L2/L3)
#   --release-check  Same as --full plus strict VERSION == CHANGELOG.md enforcement

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="full"
RELEASE_CHECK=false
DIFF_BASE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --quick)
      MODE="quick"
      shift
      ;;
    --fast)
      MODE="fast"
      shift
      ;;
    --full)
      MODE="full"
      shift
      ;;
    --release-check)
      MODE="full"
      RELEASE_CHECK=true
      shift
      ;;
    --diff)
      DIFF_BASE="${2:-}"
      shift 2
      ;;
    *)
      echo "ERROR: Unknown option '$1' (supported: --quick, --fast, --full, --release-check, --diff <ref>)" >&2
      exit 1
      ;;
  esac
done

AUDIT_ARGS=()
if [[ "$RELEASE_CHECK" == "true" ]]; then
  AUDIT_ARGS+=(--release-check)
fi
if [[ -n "$DIFF_BASE" ]]; then
  AUDIT_ARGS+=(--diff "$DIFF_BASE")
fi

echo "============================================================"
echo " MiniBox AI Verification Gate (mode: ${MODE})"
echo "============================================================"

# Gentle 1-line onboarding reminder if versioned pre-commit/pre-push hooks aren't active locally
if [[ -z "${CI:-}" ]] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  HOOKS_PATH="$(git config --get core.hooksPath || true)"
  if [[ "$HOOKS_PATH" != ".githooks" ]]; then
    echo "💡 Tip: run './scripts/setup.sh' once to enable instant pre-commit (~0.3s) & fast pre-push checks."
  fi
fi

echo ""
echo "[L0] Structure, boundaries, rule manifest & AppKit/Swift6 hazard audit..."
./scripts/validate-structure.sh
if [[ ${#AUDIT_ARGS[@]} -gt 0 ]]; then
  python3 ./scripts/deterministic-audit.py "${AUDIT_ARGS[@]}"
else
  python3 ./scripts/deterministic-audit.py
fi

if [[ "$MODE" == "quick" ]]; then
  echo ""
  echo "============================================================"
  echo " AI_VERIFY=PASS (quick · L0 static + AppKit hazards clean)"
  echo "============================================================"
  exit 0
fi

echo ""
if [[ "$MODE" == "fast" ]]; then
  echo "[L1] Diff-aware incremental unit tests..."
  if [[ -n "$DIFF_BASE" ]]; then
    ./scripts/test.sh --changed "$DIFF_BASE"
  else
    ./scripts/test.sh --changed
  fi
  echo ""
  echo "============================================================"
  echo " AI_VERIFY=PASS (fast · L0 + L1 incremental tests green)"
  echo "============================================================"
  exit 0
fi

echo "[L1] Full unit tests & MiniApp contract invariants..."
./scripts/test.sh

echo ""
echo "[L2] Release macOS .app bundle build..."
./scripts/build-app.sh

echo ""
echo "[L3] Release artifact contract, strict codesign & live binary --smoke-check..."
./scripts/verify-release-artifact.sh

echo ""
echo "============================================================"
echo " AI_VERIFY=PASS"
echo " Ready for PR / Deploy — remember a screenshot/GIF for UI!"
echo "============================================================"
