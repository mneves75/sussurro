#!/usr/bin/env bash
# Notarizes a Mac app that package_app.sh has signed, and attaches Apple's ticket to it.
# Without this, other Macs refuse a downloaded copy. It uploads the app to Apple.
# Needs the asc command, signed in once with `asc auth login`.
set -euo pipefail

APP=${1:-/Applications/Sussurro.app}

codesign --verify --deep --strict "$APP"
SIGNATURE=$(codesign -dv --verbose=4 "$APP" 2>&1)
if ! grep -q "Authority=Developer ID Application" <<<"$SIGNATURE" || ! grep -q "flags=.*runtime" <<<"$SIGNATURE"; then
  echo "ERROR: $APP needs a Developer ID signature with the hardened runtime. Build it with package_app.sh release." >&2
  exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ditto -c -k --keepParent "$APP" "$WORK/app.zip"
asc notarization submit --file "$WORK/app.zip" --wait

# Fails unless Apple accepted this exact app.
xcrun stapler staple "$APP"
codesign --verify --deep --strict "$APP"
spctl --assess --type execute --verbose=2 "$APP"
echo "Notarized $APP"
