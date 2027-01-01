#!/usr/bin/env bash
set -euo pipefail

CONF=${1:-release}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

source "$ROOT/version.env"

APP_NAME=${APP_NAME:-Sussurro}
BUNDLE_ID=${BUNDLE_ID:-dev.mneves.Sussurro}
MACOS_MIN_VERSION=${MACOS_MIN_VERSION:-26.0}
MENU_BAR_APP=${MENU_BAR_APP:-1}
SIGNING_MODE=${SIGNING_MODE:-}
APP_IDENTITY=${APP_IDENTITY:-}
INSTALL_APPS=${INSTALL_APPS:-0}

ARCH_LIST=( ${ARCHES:-} )
if [[ ${#ARCH_LIST[@]} -eq 0 ]]; then
  HOST_ARCH=$(uname -m)
  ARCH_LIST=("$HOST_ARCH")
fi

EXPECTED_COHERE_METAL_SHA="f48edd5f476d1e65d2cb652f2f1a6458dce51aec"
if [[ "$CONF" == "release" && "${ALLOW_UNPINNED_COHERE:-0}" != "1" ]]; then
  if ! grep -q "$EXPECTED_COHERE_METAL_SHA" "$ROOT/Package.swift"; then
    echo "ERROR: Package.swift must pin cohere-metal at $EXPECTED_COHERE_METAL_SHA. Set ALLOW_UNPINNED_COHERE=1 to override." >&2
    exit 1
  fi
  if [[ -f "$ROOT/Package.resolved" ]] && ! grep -q "$EXPECTED_COHERE_METAL_SHA" "$ROOT/Package.resolved"; then
    echo "ERROR: Package.resolved does not match pinned cohere-metal SHA $EXPECTED_COHERE_METAL_SHA. Run 'swift package resolve' or set ALLOW_UNPINNED_COHERE=1." >&2
    exit 1
  fi
fi

# Resolve artifacts using the same backend that compiled them, even if both are cached.
BUILD_DIR=${SWIFTPM_BUILD_DIR:-"$ROOT/.build"}
BUILD_SYSTEM=${SWIFTPM_BUILD_SYSTEM:-swiftbuild}
for ARCH in "${ARCH_LIST[@]}"; do
  swift build --scratch-path "$BUILD_DIR" --build-system "$BUILD_SYSTEM" -c "$CONF" --arch "$ARCH"
done

APP="$ROOT/${APP_NAME}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

# Generate Icon.icns if needed
ICON_SCRIPT="$ROOT/Scripts/generate_icon.swift"
ICON_TARGET="$ROOT/Icon.icns"
if [[ -f "$ICON_SCRIPT" ]]; then
  if [[ ! -f "$ICON_TARGET" || "$ICON_SCRIPT" -nt "$ICON_TARGET" ]]; then
    ICONSET_DIR="$BUILD_DIR/Sussurro.iconset"
    rm -rf "$ICONSET_DIR"
    swift "$ICON_SCRIPT" "$ICONSET_DIR"
    iconutil -c icns "$ICONSET_DIR" -o "$ICON_TARGET"
    rm -rf "$ICONSET_DIR"
  fi
fi

LSUI_VALUE="false"
if [[ "$MENU_BAR_APP" == "1" ]]; then
  LSUI_VALUE="true"
fi

BUILD_TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
GIT_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${MARKETING_VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key><string>${MACOS_MIN_VERSION}</string>
    <key>LSUIElement</key><${LSUI_VALUE}/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleIconFile</key><string>Icon</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Marcus Neves. MIT License.</string>
    <key>NSMicrophoneUsageDescription</key><string>Sussurro uses the microphone to transcribe your speech on this Mac and to test the input level.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>${BUNDLE_ID}</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>sussurro</string>
            </array>
        </dict>
    </array>
    <key>UTImportedTypeDeclarations</key>
    <array/>
    <key>BuildTimestamp</key><string>${BUILD_TIMESTAMP}</string>
    <key>GitCommit</key><string>${GIT_COMMIT}</string>
</dict>
</plist>
PLIST

build_product_path() {
  local name="$1"
  local arch="$2"
  local dir
  dir=$(swift build --scratch-path "$BUILD_DIR" --build-system "$BUILD_SYSTEM" -c "$CONF" --arch "$arch" --show-bin-path)
  echo "$dir/$name"
}

install_binary() {
  local name="$1"
  local dest="$2"
  local binaries=()
  for arch in "${ARCH_LIST[@]}"; do
    local src
    src=$(build_product_path "$name" "$arch")
    if [[ ! -f "$src" ]]; then
      echo "ERROR: Missing ${name} build for ${arch} at ${src}" >&2
      exit 1
    fi
    binaries+=("$src")
  done
  if [[ ${#ARCH_LIST[@]} -gt 1 ]]; then
    lipo -create "${binaries[@]}" -output "$dest"
  else
    cp "${binaries[0]}" "$dest"
  fi
  chmod +x "$dest"
}

install_binary "$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"

# SwiftUI, Shortcuts and privacy prompts look up translations in the host bundle.
for lang in en pt-BR; do
  for table in Localizable AppShortcuts InfoPlist; do
    plutil -lint "$ROOT/Resources/$lang.lproj/$table.strings" >/dev/null
  done
  cp -R "$ROOT/Resources/$lang.lproj" "$APP/Contents/Resources/"
done

# Copy SwiftPM resource bundles (including cohere-metal_CohereMetal.bundle) into Contents/Resources/
PREFERRED_BUILD_DIR="$(dirname "$(build_product_path "$APP_NAME" "${ARCH_LIST[0]}")")"
shopt -s nullglob
SWIFTPM_BUNDLES=("${PREFERRED_BUILD_DIR}/"*.bundle)
shopt -u nullglob
if [[ ${#SWIFTPM_BUNDLES[@]} -gt 0 ]]; then
  for bundle in "${SWIFTPM_BUNDLES[@]}"; do
    cp -R "$bundle" "$APP/Contents/Resources/"
  done
fi

if [[ ! -d "$APP/Contents/Resources/cohere-metal_CohereMetal.bundle" ]]; then
  echo "ERROR: cohere-metal_CohereMetal.bundle missing from $APP/Contents/Resources" >&2
  exit 1
fi

if [[ -f "$ICON_TARGET" ]]; then
  cp "$ICON_TARGET" "$APP/Contents/Resources/Icon.icns"
fi

# Extract AppIntents metadata using Xcode 27 SwiftPM intermediate constvalues
if PROCESSOR=$(xcrun --find appintentsmetadataprocessor 2>/dev/null); then
  CONST_LIST="$BUILD_DIR/appintents-constvals.txt"
  SRC_LIST="$BUILD_DIR/appintents-sources.txt"
  find "$BUILD_DIR/out/Intermediates.noindex/Sussurro.build" -name '*.swiftconstvalues' 2>/dev/null > "$CONST_LIST" || true
  find "$ROOT/Sources" -name '*.swift' > "$SRC_LIST"
  XCODE_BUILD=$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}' || echo "27C47")
  if [[ -s "$CONST_LIST" ]]; then
    # The processor creates Metadata.appintents inside its output directory.
    METADATA_OUT="$APP/Contents/Resources/Metadata.appintents"
    if "$PROCESSOR" \
      --output "$APP/Contents/Resources" \
      --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
      --module-name SussurroApp \
      --sdk-root "$(xcrun --show-sdk-path)" \
      --xcode-version "$XCODE_BUILD" \
      --platform-family macOS \
      --deployment-target "${MACOS_MIN_VERSION}" \
      --target-triple "${ARCH_LIST[0]}-apple-macosx${MACOS_MIN_VERSION}" \
      --source-file-list "$SRC_LIST" \
      --swift-const-vals-list "$CONST_LIST" \
      --force >/dev/null 2>&1 && [[ -s "$METADATA_OUT/extract.actionsdata" ]]; then
      echo "Extracted AppIntents metadata into Metadata.appintents"
    else
      rm -rf "$METADATA_OUT"
      echo "Note: appintentsmetadataprocessor skipped"
    fi
  fi
fi

chmod -R u+w "$APP"
xattr -cr "$APP"
find "$APP" -name '._*' -delete

APP_ENTITLEMENTS="$ROOT/Resources/Sussurro.entitlements"
if [[ "$CONF" == "release" && "$SIGNING_MODE" != "adhoc" && ( -z "$APP_IDENTITY" || "$APP_IDENTITY" == "-" ) ]]; then
  APP_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)
fi
if [[ "$CONF" == "release" && ( "$SIGNING_MODE" == "adhoc" || -z "$APP_IDENTITY" || "$APP_IDENTITY" == "-" ) && "${ALLOW_ADHOC_RELEASE:-0}" != "1" ]]; then
  echo "ERROR: Release packaging requires Developer ID signing (APP_IDENTITY); adhoc signing is blocked unless ALLOW_ADHOC_RELEASE=1." >&2
  exit 1
fi
if [[ "$SIGNING_MODE" == "adhoc" || -z "$APP_IDENTITY" ]]; then
  CODESIGN_ARGS=(--force --sign "-")
else
  CODESIGN_ARGS=(--force --timestamp --options runtime --sign "$APP_IDENTITY")
fi

# Sign nested resource bundles or frameworks if they contain code
for bundle in "$APP/Contents/Resources/"*.bundle; do
  if [[ -d "$bundle" ]]; then
    xattr -cr "$bundle"
  fi
done

codesign "${CODESIGN_ARGS[@]}" \
  --entitlements "$APP_ENTITLEMENTS" \
  "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
if [[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" != "$MARKETING_VERSION" ||
      "$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")" != "$BUILD_NUMBER" ]]; then
  echo "ERROR: signed app version differs from version.env" >&2
  exit 1
fi
if [[ "$CONF" == "release" && "${ALLOW_ADHOC_RELEASE:-0}" != "1" ]]; then
  CODESIGN_INFO=$(codesign -dv --verbose=4 "$APP" 2>&1)
  grep -q "Authority=Developer ID Application" <<<"$CODESIGN_INFO"
fi
echo "Created and signed $APP"

if [[ "$INSTALL_APPS" == "1" ]]; then
  pkill -f "/Applications/${APP_NAME}.app/Contents/MacOS/${APP_NAME}" 2>/dev/null || true
  if [[ -d "/Applications/${APP_NAME}.app" ]]; then
    mv "/Applications/${APP_NAME}.app" "$HOME/.Trash/${APP_NAME}-prev-$(date +%s).app"
  fi
  ditto "$APP" "/Applications/${APP_NAME}.app"
  codesign --verify --deep --strict --verbose=2 "/Applications/${APP_NAME}.app"
  echo "Installed /Applications/${APP_NAME}.app"
fi
