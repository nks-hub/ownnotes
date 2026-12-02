#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for package in notes_protocol notes_store notes_collab; do
  (
    cd "packages/$package"
    dart --suppress-analytics pub get --enforce-lockfile
    if [[ "$package" == notes_collab ]]; then
      (cd tool && npm ci --no-audit --no-fund && npm test && node build.mjs --check)
    fi
    dart format --output=none --set-exit-if-changed lib test
    dart analyze --fatal-infos
    dart --suppress-analytics test --reporter expanded
  )
done
