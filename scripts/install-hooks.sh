#!/usr/bin/env bash
set -euo pipefail

# Backwards-compatible alias that activates MiniBox's versioned .githooks/ (pre-commit + pre-push).
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "$ROOT_DIR/scripts/setup.sh"
