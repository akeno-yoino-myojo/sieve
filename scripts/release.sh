#!/bin/bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: ./scripts/release.sh <version> [--dry-run]" >&2
  echo "Example: ./scripts/release.sh 1.0.0" >&2
  exit 1
fi

RAW_VERSION="$1"
VERSION="${RAW_VERSION#v}"
DRY_RUN=0

for arg in "$@"; do
  if [ "$arg" = "--dry-run" ]; then
    DRY_RUN=1
  fi
done

if ! echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$'; then
  echo "ERROR: Invalid semantic version: $RAW_VERSION" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DIST_DIR="${PROJECT_ROOT}/dist"
APP_BUNDLE="${PROJECT_ROOT}/build/Sieve.app"
ZIP_NAME="Sieve-v${VERSION}-arm64.zip"
ZIP_PATH="${DIST_DIR}/${ZIP_NAME}"

mkdir -p "$DIST_DIR"

echo "==> Building release bundle for v${VERSION}..."
APP_VERSION="$VERSION" "$SCRIPT_DIR/build.sh" --no-install

echo "==> Creating zip archive: ${ZIP_PATH}..."
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
echo "==> Artifact ready:"
echo "    File:   ${ZIP_PATH}"
echo "    SHA256: ${SHA256}"

if [ "$DRY_RUN" -eq 1 ]; then
  echo "==> Dry run enabled; skipping GitHub Release upload."
  exit 0
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "ERROR: gh CLI not found. Install GitHub CLI or run with --dry-run." >&2
  exit 1
fi

TAG="v${VERSION}"
echo "==> Uploading ${ZIP_NAME} to GitHub Release ${TAG}..."
gh release create "$TAG" "$ZIP_PATH" \
  --title "Sieve ${TAG}" \
  --notes "Sieve ${TAG} (macOS 14+ / Apple Silicon)

SHA-256: \`${SHA256}\`"

echo "==> Release ${TAG} published."
