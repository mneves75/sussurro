#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

cmd="${1:-check}"
# Swift Build is the SwiftPM default; the deprecated native backend misses the
# FoundationModels macro plugin on Xcode 27.2.
swift_test=(swift test --force-resolved-versions --disable-index-store -debug-info-format none)

if [[ -n "${SWIFTPM_BUILD_DIR:-}" ]]; then
  swift_test+=(--scratch-path "$SWIFTPM_BUILD_DIR")
fi

case "$cmd" in
  check)
    echo "==> Checking @unchecked Sendable and SUSSURRO_DIAGNOSTICS..."
    reject_matches() {
      if git grep --untracked -n -F "$@"; then
        echo "Disallowed release setting: $1" >&2
        exit 1
      else
        [[ $? == 1 ]] || exit 1
      fi
    }
    reject_matches '@unchecked Sendable' -- Sources ios
    reject_matches SUSSURRO_DIAGNOSTICS -- ios/project.yml Scripts/package_app.sh

    echo "==> Checking all TLA+ models with everystate in parallel..."
    pids=()
    for spec in Specs/*.tla; do
      everystate -workers auto "$spec" &
      pids+=($!)
    done
    for pid in "${pids[@]}"; do
      wait "$pid"
    done

    echo "==> Running fast native unit test suite..."
    # Avoid running unrelated tests during the two-second main-actor paste checks.
    "${swift_test[@]}" --no-parallel --skip IntegrationTests
    ;;
  check-models)
    echo "==> Running live-weight model integration tests..."
    # Core ML keeps a compiled model warm while any suite holds it, which hides a slow first dictation.
    if [[ -f "$HOME/.cache/cohere-metal/nano/weights.bin" ]]; then
      "${swift_test[@]}" --no-parallel --filter IntegrationTests
    else
      echo "Note: skipping CohereMetalIntegrationTests (weights absent at ~/.cache/cohere-metal/nano/weights.bin)."
      "${swift_test[@]}" --no-parallel --filter CoreMLIntegrationTests
    fi
    ;;
  web)
    port="${2:-4173}"
    echo "==> Serving docs/ on http://127.0.0.1:$port"
    exec python3 -m http.server "$port" --directory docs
    ;;
  ios-gen)
    echo "==> Staging bundled model and regenerating Xcode project..."
    ./Scripts/stage_ios_bundled_model.sh
    xcodegen generate --spec ios/project.yml
    ;;
  *)
    echo "Usage: ./init.sh [check|check-models|web [port]|ios-gen]" >&2
    exit 1
    ;;
esac
