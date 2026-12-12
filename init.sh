#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

echo "==> Checking exported Cohere Nano model weights..."
if [[ ! -f "$HOME/.cache/cohere-metal/nano/weights.bin" ]]; then
  echo "Missing ~/.cache/cohere-metal/nano/weights.bin. Run tools/export.py in ~/dev/cohere-metal first." >&2
  exit 1
fi

echo "==> Model-checking TLA+ specifications..."
for spec in Specs/*.tla; do
  everystate -workers auto -json "$spec"
done

echo "==> Running Swift Testing suite..."
swift test

echo "==> Measuring cognitive complexity (cccc)..."
if command -v cccc >/dev/null 2>&1; then
  cccc --table Sources ios
fi

echo "==> Building, signing, and installing Sussurro.app..."
INSTALL_APPS=1 ./Scripts/package_app.sh release
codesign --verify --deep --strict --verbose=2 /Applications/Sussurro.app
