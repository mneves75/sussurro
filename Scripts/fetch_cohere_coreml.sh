#!/usr/bin/env bash
set -euo pipefail

EXPECTED_BYTES=518807947
EXPECTED_SHA256="978146f4df1c52f6ea76775f37abbeb07a6067a3c899604d73b495ec64ad60cd"
TAG="${EXPECTED_SHA256:0:16}"
HF_URL="https://huggingface.co/whispernotes/cohere-transcribe-2-nano-coreml/resolve/212777cb7025541cf20a715c95cfd022e6ad11d1/cohere-transcribe-2-nano-coreml.zip"

DEFAULT_DIR="$HOME/Library/Application Support/Sussurro/Models/cohere-nano-coreml-v2"
TARGET_DIR="${1:-${SUSSURRO_COHERE_COREML_DIR:-$DEFAULT_DIR}}"
TARGET_DIR="${TARGET_DIR%/}"
ZIP_CACHE="${SUSSURRO_COHERE_COREML_ZIP:-}"

validate_target_dir() {
  local dir="$1"
  if [[ -z "$dir" || "$dir" == "/" || "$dir" == "." || "$dir" == ".." || "$dir" == "$HOME" || -L "$dir" ]]; then
    echo "Error: refusing unsafe target directory: ${dir:-<empty>}" >&2
    exit 1
  fi
  if [[ -e "$dir" && ! -d "$dir" ]]; then
    echo "Error: target exists and is not a directory: $dir" >&2
    exit 1
  fi
  if [[ -d "$dir" ]]; then
    local listing
    if ! listing="$(ls -A "$dir")"; then
      echo "Error: cannot inspect existing directory: $dir" >&2
      exit 1
    fi
    if [[ -n "$listing" ]]; then
      if [[ ! -f "$dir/.complete" ]] || [[ ! "$(tr -d '[:space:]' < "$dir/.complete")" =~ ^[0-9a-fA-F]{64}$ ]]; then
        echo "Error: refusing to overwrite existing non-bundle directory: $dir" >&2
        exit 1
      fi
    fi
  fi
}

validate_target_dir "$TARGET_DIR"

if [[ -f "$TARGET_DIR/.complete" ]] && [[ "$(tr -d '[:space:]' < "$TARGET_DIR/.complete")" == "$EXPECTED_SHA256" ]]; then
  all_present=1
  for pkg in CohereEncoder NanoDecoderStep NanoCrossKV NanoBoundary; do
    if [[ ! -d "$TARGET_DIR/${pkg}.${TAG}.mlmodelc" ]]; then
      all_present=0
      break
    fi
  done
  for sidecar in NanoCTC.bf16 cohere_v2.json ctc_vocab.json mel_filters.bin tokenizer.json; do
    if [[ ! -f "$TARGET_DIR/$sidecar" ]]; then
      all_present=0
      break
    fi
  done
  if [[ "$all_present" -eq 1 ]]; then
    echo "Whisper Notes Core ML bundle already installed and verified at: $TARGET_DIR"
    exit 0
  fi
fi

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/sussurro-coreml.XXXXXXXX")"
STAGE_DEST=""
ZIP_TMP=""
cleanup() {
  rm -rf "$WORKDIR"
  if [[ -n "${STAGE_DEST:-}" && -e "$STAGE_DEST" ]]; then
    rm -rf "$STAGE_DEST"
  fi
  if [[ -n "${ZIP_TMP:-}" && -e "$ZIP_TMP" ]]; then
    rm -f "$ZIP_TMP"
  fi
}
trap cleanup EXIT

if [[ -n "$ZIP_CACHE" ]]; then
  ZIP_PATH="$ZIP_CACHE"
  mkdir -p "$(dirname "$ZIP_PATH")"
else
  ZIP_PATH="$WORKDIR/cohere-transcribe-2-nano-coreml.zip"
fi

need_download=1
if [[ -f "$ZIP_PATH" ]]; then
  actual_bytes="$(wc -c < "$ZIP_PATH" | tr -d '[:space:]')"
  if [[ "$actual_bytes" -eq "$EXPECTED_BYTES" ]]; then
    actual_sha="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
    if [[ "$actual_sha" == "$EXPECTED_SHA256" ]]; then
      need_download=0
    fi
  fi
fi

if [[ "$need_download" -eq 1 ]]; then
  echo "Downloading Whisper Notes Core ML bundle (519 MB) from Hugging Face..."
  ZIP_TMP="${ZIP_PATH}.tmp.$$"
  curl -fL --retry 3 -o "$ZIP_TMP" "$HF_URL"
  mv -f "$ZIP_TMP" "$ZIP_PATH"
  ZIP_TMP=""
fi

actual_bytes="$(wc -c < "$ZIP_PATH" | tr -d '[:space:]')"
if [[ "$actual_bytes" -ne "$EXPECTED_BYTES" ]]; then
  echo "Error: expected $EXPECTED_BYTES bytes, got $actual_bytes" >&2
  exit 1
fi
echo "$EXPECTED_SHA256  $ZIP_PATH" | shasum -a 256 -c -

UNPACK_DIR="$WORKDIR/unpack"
mkdir -p "$UNPACK_DIR"
echo "Unpacking Core ML packages..."
unzip -q "$ZIP_PATH" -d "$UNPACK_DIR"

PARENT_DIR="$(dirname "$TARGET_DIR")"
mkdir -p "$PARENT_DIR"
STAGE_DEST="$(mktemp -d "$PARENT_DIR/.sussurro-coreml-stage.XXXXXXXX")"

SRC_ROOT="$UNPACK_DIR/cohere-transcribe-2-nano-coreml"
MODEL_SRC="$SRC_ROOT/model"
for f in NanoCTC.bf16 cohere_v2.json ctc_vocab.json mel_filters.bin tokenizer.json; do
  if [[ ! -f "$MODEL_SRC/$f" ]]; then
    echo "Error: missing required sidecar $f in archive" >&2
    exit 1
  fi
  cp "$MODEL_SRC/$f" "$STAGE_DEST/$f"
done

for opt in LICENSE NOTICE MODEL.json README.md SHA256SUMS; do
  if [[ -f "$SRC_ROOT/$opt" ]]; then
    cp "$SRC_ROOT/$opt" "$STAGE_DEST/$opt"
  fi
done

for pkg in CohereEncoder NanoDecoderStep NanoCrossKV NanoBoundary; do
  echo "Compiling ${pkg}.mlpackage..."
  xcrun coremlcompiler compile "$MODEL_SRC/${pkg}.mlpackage" "$STAGE_DEST" >/dev/null
  if [[ ! -d "$STAGE_DEST/${pkg}.mlmodelc" ]]; then
    echo "Error: compiled bundle ${pkg}.mlmodelc missing" >&2
    exit 1
  fi
  mv "$STAGE_DEST/${pkg}.mlmodelc" "$STAGE_DEST/${pkg}.${TAG}.mlmodelc"
done
printf '%s' "$EXPECTED_SHA256" > "$STAGE_DEST/.complete"

validate_target_dir "$TARGET_DIR"

if [[ -d "$TARGET_DIR" ]]; then
  python3 -c '
import ctypes, os, sys
libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
rc = libc.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 0x00000002)
if rc != 0:
    err = ctypes.get_errno()
    sys.stderr.write(f"Error: atomic directory swap failed (errno={err}): {os.strerror(err)}\n")
    sys.exit(1)
' "$STAGE_DEST" "$TARGET_DIR"
  # STAGE_DEST now holds the prior bundle and will be removed by the EXIT cleanup trap.
else
  mv "$STAGE_DEST" "$TARGET_DIR"
  STAGE_DEST=""
fi

echo "Installed Whisper Notes Core ML v2 bundle to: $TARGET_DIR"
ls -lh "$TARGET_DIR"
