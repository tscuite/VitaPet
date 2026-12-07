#!/usr/bin/env bash
# Compile the real EventBus sources needed by FSEventsMonitor and run the live
# callback checks in a temp directory. No home watch, no production data.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/vitapet-fse.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
SDK="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
FLAGS=(-sdk "$SDK" -target "$(uname -m)-apple-macosx14.0" -swift-version 6 -strict-concurrency=complete)
swiftc "${FLAGS[@]}" -enable-testing -emit-library -emit-module -module-name EventBus \
  Modules/EventBus/Sources/AppEvent.swift \
  Modules/EventBus/Sources/EventBus.swift \
  Modules/EventBus/Sources/EventSource.swift \
  Modules/EventBus/Sources/EventPublicationTracker.swift \
  Modules/EventBus/Sources/FSEventsMonitor.swift \
  -emit-module-path "$CHECK_DIR/EventBus.swiftmodule" -o "$CHECK_DIR/libEventBus.dylib"
swiftc "${FLAGS[@]}" -parse-as-library -D FSEVENTS_CHECKS -I "$CHECK_DIR" -L "$CHECK_DIR" -lEventBus \
  -Xlinker -rpath -Xlinker "$CHECK_DIR" \
  scripts/FSEventsChecks.swift -o "$CHECK_DIR/FSEventsChecks"
"$CHECK_DIR/FSEventsChecks"
