#!/usr/bin/env bash
set -euo pipefail

# MiniBox 1-Command Developer & AI Agent Onboarding Setup
# Activates versioned pre-commit (~0.3s) + pre-push (~4-10s) hooks via `core.hooksPath=.githooks`,
# verifies required tools, and confirms the repo passes L0 checks right away.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Configuring MiniBox versioned Git hooks (.githooks/)..."
chmod +x .githooks/pre-commit .githooks/pre-push scripts/*.sh scripts/deterministic-audit.py
git config core.hooksPath .githooks

# Clean up legacy copied hook so .githooks/ is the single source of truth
rm -f .git/hooks/pre-push .git/hooks/pre-commit

echo "==> Checking toolchain..."
command -v swift >/dev/null 2>&1 || { echo "❌ swift not found in PATH" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "❌ python3 not found in PATH" >&2; exit 1; }
echo "✅ $(swift --version | head -n 1)"
echo "✅ $(python3 --version)"

echo "==> Running instant L0 verification..."
./scripts/ai-verify.sh --quick

echo ""
echo "🎉 MiniBox dev environment ready!"
echo "   • Every 'git commit' now runs instant L0 checks (~0.3s)"
echo "   • Every 'git push' runs diff-aware incremental tests (~4-10s)"
echo "   • Manual commands:"
echo "       ./scripts/ai-verify.sh --quick         # ~0.3s static & AppKit audit"
echo "       ./scripts/ai-verify.sh --fast          # ~4-10s diff-aware tests"
echo "       ./scripts/ai-verify.sh                 # Full release build + live --smoke-check"
echo "   • Optional: ./scripts/setup-signing.sh     # Keep macOS permissions across local builds"
