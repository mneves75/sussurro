#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
COHERE_METAL_DIR="${COHERE_METAL_DIR_REPO:-$ROOT_DIR/../cohere-metal}"
OUT_CACHE="${COHERE_NANO_Q8Q4_DIR:-$HOME/.cache/cohere-metal/nano-q8q4}"
STAGED_DIR="$ROOT_DIR/ios/BundledModel"

if [[ ! -f "$OUT_CACHE/weights.bin" || ! -f "$OUT_CACHE/index.json" || ! -f "$OUT_CACHE/vocab.json" || ! -f "$OUT_CACHE/alignment.json" ]]; then
    if [[ ! -f "$COHERE_METAL_DIR/tools/export.py" && -z "${COHERE_METAL_DIR_REPO:-}" ]]; then
        (cd "$ROOT_DIR" && swift package --force-resolved-versions resolve)
        COHERE_METAL_DIR="$ROOT_DIR/.build/checkouts/cohere-metal"
    fi
    echo "Exporting Cohere Transcribe 2.0 Nano (encoder q8 / decoder q4) to $OUT_CACHE..."
    mkdir -p "$OUT_CACHE"
    export HF_HUB_DISABLE_TELEMETRY=1
    if [[ -d "/Volumes/MARCUS_S7/.hf_home" ]]; then
        export HF_HOME="/Volumes/MARCUS_S7/.hf_home"
    fi
    if mount | grep -q ' on /Volumes/MARCUS_S7 '; then
        export UV_CACHE_DIR="${UV_CACHE_DIR:-/Volumes/MARCUS_S7/ARCHIVE/dev-scratch/sussurro/uv-cache}"
        mkdir -p "$UV_CACHE_DIR"
    fi
    uv run --no-project \
        --with-requirements "$COHERE_METAL_DIR/tools/requirements.txt" \
        python "$COHERE_METAL_DIR/tools/export.py" \
        --encoder-quant q8 \
        --decoder-quant q4 \
        --out "$OUT_CACHE"
fi

mkdir -p "$STAGED_DIR"
for f in weights.bin index.json vocab.json alignment.json; do
    if [[ ! -f "$OUT_CACHE/$f" ]]; then
        echo "Missing required exported file: $OUT_CACHE/$f" >&2
        exit 1
    fi
    if cp -c "$OUT_CACHE/$f" "$STAGED_DIR/$f.tmp" 2>/dev/null; then
        mv -f "$STAGED_DIR/$f.tmp" "$STAGED_DIR/$f"
    else
        cp "$OUT_CACHE/$f" "$STAGED_DIR/$f.tmp"
        mv -f "$STAGED_DIR/$f.tmp" "$STAGED_DIR/$f"
    fi
done

echo "Staged bundled model into $STAGED_DIR:"
ls -lh "$STAGED_DIR"
du -sh "$STAGED_DIR"
