#!/usr/bin/env bash
set -euo pipefail

EXPECTED_BYTES=77756697
EXPECTED_SHA256="4e2fbc0dd3acbc2b71c68f467099b5b3ab5d5f74ab2acbb04663eacf9e818ea1"
HF_URL="https://huggingface.co/FeanorLabs/Kirinki-110M/resolve/88389c943868e346a8588d456ee0163779a4be43/kirinki-110m-coreml.zip"

DEFAULT_DIR="$HOME/Library/Application Support/Sussurro/Models/kirinki-110m-coreml"
TARGET_DIR="${1:-${SUSSURRO_KIRINKI_COREML_DIR:-$DEFAULT_DIR}}"
TARGET_DIR="${TARGET_DIR%/}"
ZIP_CACHE="${SUSSURRO_KIRINKI_COREML_ZIP:-}"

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

is_same_or_within() {
  python3 -c '
import os, sys, unicodedata
cand = os.path.realpath(sys.argv[1])
bound = os.path.realpath(sys.argv[2])
bound_exists = os.path.exists(bound)
cur = cand
while True:
    if bound_exists and os.path.exists(cur):
        try:
            if os.path.samefile(cur, bound):
                sys.exit(0)
        except OSError:
            pass
    parent = os.path.dirname(cur)
    if parent == cur:
        break
    cur = parent
if sys.platform == "darwin":
    cand_cf = unicodedata.normalize("NFC", cand).casefold()
    bound_cf = unicodedata.normalize("NFC", bound).casefold()
    if cand_cf == bound_cf or cand_cf.startswith(bound_cf.rstrip(os.sep) + os.sep):
        sys.exit(0)
else:
    if cand == bound or cand.startswith(bound.rstrip(os.sep) + os.sep):
        sys.exit(0)
sys.exit(1)
' "$1" "$2"
}

validate_target_dir "$TARGET_DIR"

OVERRIDE_DIR="${SUSSURRO_KIRINKI_COREML_DIR:-}"
if [[ -n "$OVERRIDE_DIR" ]]; then
  OVERRIDE_DIR="${OVERRIDE_DIR%/}"
  if is_same_or_within "$TARGET_DIR" "$OVERRIDE_DIR"; then
    echo "Error: refusing to mutate read-only override directory SUSSURRO_KIRINKI_COREML_DIR: $TARGET_DIR" >&2
    exit 1
  fi
fi

if [[ -n "$ZIP_CACHE" ]]; then
  if [[ -L "$ZIP_CACHE" || -d "$ZIP_CACHE" ]]; then
    echo "Error: refusing unsafe ZIP cache path (symlink or directory): $ZIP_CACHE" >&2
    exit 1
  fi
  if is_same_or_within "$ZIP_CACHE" "$TARGET_DIR" || is_same_or_within "$(dirname "$ZIP_CACHE")" "$TARGET_DIR"; then
    echo "Error: ZIP cache path must not reside inside target directory: $ZIP_CACHE" >&2
    exit 1
  fi
  if [[ -n "$OVERRIDE_DIR" ]] && { is_same_or_within "$ZIP_CACHE" "$OVERRIDE_DIR" || is_same_or_within "$(dirname "$ZIP_CACHE")" "$OVERRIDE_DIR"; }; then
    echo "Error: ZIP cache path must not reside inside read-only override directory: $ZIP_CACHE" >&2
    exit 1
  fi
fi

if [[ -f "$TARGET_DIR/.complete" ]] && [[ "$(tr -d '[:space:]' < "$TARGET_DIR/.complete")" == "$EXPECTED_SHA256" ]]; then
  all_present=1
  for bundle in Preprocessor Decoder JointDecision KirinkiEdit; do
    if [[ ! -d "$TARGET_DIR/${bundle}.mlmodelc" ]]; then
      all_present=0
      break
    fi
  done
  for sidecar in parakeet_vocab.json kirinki_edit_vocab.txt kirinki_edit_config.json; do
    if [[ ! -f "$TARGET_DIR/$sidecar" ]]; then
      all_present=0
      break
    fi
  done
  if [[ "$all_present" -eq 1 ]]; then
    echo "Kirinki-110M Core ML bundle already installed and verified at: $TARGET_DIR"
    exit 0
  fi
fi

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/sussurro-kirinki.XXXXXXXX")"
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
  ZIP_PATH="$WORKDIR/kirinki-110m-coreml.zip"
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
  echo "Downloading Kirinki-110M Core ML bundle (74.2 MB) from Hugging Face..."
  ZIP_TMP="${ZIP_PATH}.tmp.$$"
  curl -fL --proto '=https' --proto-redir '=https' --max-filesize "$EXPECTED_BYTES" --retry 3 -o "$ZIP_TMP" "$HF_URL"
  mv -f "$ZIP_TMP" "$ZIP_PATH"
  ZIP_TMP=""
fi

actual_bytes="$(wc -c < "$ZIP_PATH" | tr -d '[:space:]')"
if [[ "$actual_bytes" -ne "$EXPECTED_BYTES" ]]; then
  echo "Error: expected $EXPECTED_BYTES bytes, got $actual_bytes" >&2
  exit 1
fi
echo "$EXPECTED_SHA256  $ZIP_PATH" | shasum -a 256 -c -

PARENT_DIR="$(dirname "$TARGET_DIR")"
mkdir -p "$PARENT_DIR"
STAGE_DEST="$(mktemp -d "$PARENT_DIR/.sussurro-kirinki-stage.XXXXXXXX")"
echo "Unpacking pre-compiled Core ML bundles..."
unzip -q "$ZIP_PATH" -d "$STAGE_DEST"

for bundle in Preprocessor Decoder JointDecision KirinkiEdit; do
  if [[ ! -d "$STAGE_DEST/${bundle}.mlmodelc" ]]; then
    echo "Error: missing ${bundle}.mlmodelc in archive" >&2
    exit 1
  fi
done
for sidecar in parakeet_vocab.json kirinki_edit_vocab.txt kirinki_edit_config.json; do
  if [[ ! -f "$STAGE_DEST/$sidecar" ]]; then
    echo "Error: missing $sidecar in archive" >&2
    exit 1
  fi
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
else
  mv "$STAGE_DEST" "$TARGET_DIR"
  STAGE_DEST=""
fi

echo "Installed and verified Kirinki-110M Core ML at: $TARGET_DIR"
