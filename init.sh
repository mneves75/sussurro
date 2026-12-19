#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

cmd="${1:-check}"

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
    swift test --build-system native --force-resolved-versions --disable-index-store -debug-info-format none --skip IntegrationTests
    ;;
  check-models)
    echo "==> Running live-weight model integration tests..."
    if [[ -f "$HOME/.cache/cohere-metal/nano/weights.bin" ]]; then
      swift test --build-system native --force-resolved-versions --disable-index-store -debug-info-format none --filter IntegrationTests
    else
      echo "Note: skipping CohereMetalIntegrationTests (weights absent at ~/.cache/cohere-metal/nano/weights.bin)."
      swift test --build-system native --force-resolved-versions --disable-index-store -debug-info-format none --filter CoreMLIntegrationTests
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
