#!/usr/bin/env bash
# Publish a MiniBox release from this Mac, without GitHub's hosted macOS runners.
#
#   ./scripts/release-local.sh            # next patch of the VERSION series (v5.2.16 -> v5.2.17)
#   ./scripts/release-local.sh 5.3.0      # an explicit version
#
# Builds origin/main in a clean temporary worktree, signs ad hoc (the same as the old GitHub job, so the
# auto-updater and TCC see the same kind of bundle), runs verify-release-artifact.sh (SHA-256, unzip,
# codesign, headless --smoke-check), then creates the tag and the GitHub Release with the zip + .sha256.
# Needs `gh` logged in with push rights on the repo (GH_TOKEN in the environment works too).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="${MINIBOX_RELEASE_REPO:-tyagow/minibox}"
cd "$ROOT_DIR"

git fetch --quiet --tags origin main
SHA="$(git rev-parse origin/main)"

if [[ $# -ge 1 ]]; then
  VERSION="${1#v}"
else
  BASE="$(git show "${SHA}:VERSION" | tr -d '[:space:]')"; BASE="${BASE#v}"
  MAJOR="$(echo "$BASE" | cut -d. -f1)"; MINOR="$(echo "$BASE" | cut -d. -f2)"
  BASE_PATCH="$(echo "$BASE" | cut -d. -f3 | sed 's/[^0-9].*$//')"; BASE_PATCH="${BASE_PATCH:-0}"
  LATEST="$(git tag -l "v${MAJOR}.${MINOR}.*" --sort=-v:refname | head -n 1 || true)"
  if [[ -z "$LATEST" ]]; then
    VERSION="$BASE"
  else
    NEXT=$(( $(echo "${LATEST#v}" | cut -d. -f3 | sed 's/[^0-9].*$//') + 1 ))
    (( BASE_PATCH > NEXT )) && NEXT=$BASE_PATCH
    VERSION="${MAJOR}.${MINOR}.${NEXT}"
  fi
fi
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "ERROR: invalid version '$VERSION' (expected X.Y.Z)" >&2; exit 1
fi
TAG="v${VERSION}"
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null || gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "ERROR: ${TAG} already exists." >&2; exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/minibox-release.XXXXXX")"
cleanup() { git -C "$ROOT_DIR" worktree remove --force "$WORK/src" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
git worktree add --quiet --detach "$WORK/src" "$SHA"
cd "$WORK/src"

echo "==> MiniBox ${TAG} from origin/main ${SHA:0:7}"
./scripts/validate-structure.sh
python3 ./scripts/deterministic-audit.py
MINIBOX_SIGN_IDENTITY=- ./scripts/build-app.sh --version "$VERSION" --release-zip
ZIP="dist/MiniBox-v${VERSION}-macos-arm64.zip"
./scripts/verify-release-artifact.sh --expected-version "$VERSION" --zip "$ZIP"

PREV="$(git tag -l 'v*' --sort=-v:refname | head -n 1 || true)"
NOTES="$WORK/notes.md"
{
  echo "## What's Changed"; echo ""
  if [[ -n "$PREV" ]]; then
    git log "${PREV}..${SHA}" --no-merges --pretty=format:"- %s (%h)" | head -n 40; echo ""; echo ""
    echo "**Full Changelog**: https://github.com/${REPO}/compare/${PREV}...${TAG}"
  fi
  echo ""
  echo "Built and verified on a Mac with \`scripts/release-local.sh\`: SHA-256, unzip, codesign and live \`--smoke-check\`."
  echo ""
  echo "Archive SHA-256: \`$(awk '{print $1}' "${ZIP}.sha256")\`"
} > "$NOTES"

gh release create "$TAG" "$ZIP" "${ZIP}.sha256" --repo "$REPO" --target "$SHA" \
  --title "MiniBox ${TAG}" --notes-file "$NOTES"
git -C "$ROOT_DIR" fetch --quiet --tags origin
echo "==> Published ${TAG}: https://github.com/${REPO}/releases/tag/${TAG}"
