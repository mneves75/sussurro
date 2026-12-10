#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/version.env"

RUN_TESTS=0
INSTALL_APPS=1
for arg in "$@"; do
  case "${arg}" in
    --test|-t) RUN_TESTS=1 ;;
    --no-install) INSTALL_APPS=0 ;;
  esac
done

pkill -f "Sussurro.app/Contents/MacOS/Sussurro" 2>/dev/null || true

if [[ "$RUN_TESTS" == "1" ]]; then
  swift test -q
fi

INSTALL_APPS="$INSTALL_APPS" "$ROOT_DIR/Scripts/package_app.sh" release

TARGET_APP="/Applications/${APP_NAME}.app"
if [[ "$INSTALL_APPS" != "1" ]]; then
  TARGET_APP="$ROOT_DIR/${APP_NAME}.app"
fi

open "$TARGET_APP"
for _ in {1..15}; do
  if pgrep -f "${TARGET_APP}/Contents/MacOS/${APP_NAME}" >/dev/null 2>&1; then
    echo "OK: ${APP_NAME} is running from ${TARGET_APP}"
    exit 0
  fi
  sleep 0.4
done
echo "ERROR: ${APP_NAME} exited immediately" >&2
exit 1
