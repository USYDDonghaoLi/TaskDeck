#!/bin/zsh
set -euo pipefail

cd "${0:A:h:h}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/taskdeck-parity.XXXXXXXX")"
trap 'rm -rf -- "$WORK_DIR"' EXIT

SDK_PATH="${TASKDECK_SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
MODULE_CACHE="$WORK_DIR/module-cache"
mkdir -p "$MODULE_CACHE"
env SDKROOT="$SDK_PATH" CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" \
    "$(xcrun --find swiftc)" \
    -sdk "$SDK_PATH" \
    -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$MODULE_CACHE" \
    Sources/TaskDeck/Localization.swift \
    Sources/TaskDeck/TaskItem.swift \
    Sources/TaskDeck/FocusModels.swift \
    Sources/TaskDeck/TaskDatabase.swift \
    Sources/TaskDeck/TaskDeckArchive.swift \
    Sources/TaskDeck/SharedTaskAccess.swift \
    Sources/TaskDeck/Planner.swift \
    Sources/TaskDeck/TaskStore.swift \
    Sources/TaskDeck/FocusStore.swift \
    scripts/web_archive_check.swift \
    -o "$WORK_DIR/archive-check"

for state in paused running; do
    "$WORK_DIR/archive-check" export "$state" > "$WORK_DIR/native.json"
    node web-tests/parity.mjs "$state" "$WORK_DIR"
    "$WORK_DIR/archive-check" verify "$WORK_DIR"
done
print "TaskDeck macOS and web archive checks passed (paused and running timers)."

for zone in Asia/Shanghai America/Los_Angeles; do
    TZ="$zone" node web-tests/planning-parity.mjs "$WORK_DIR/archive-check"
    TZ="$zone" node web-tests/record-parity.mjs "$WORK_DIR/archive-check" "$WORK_DIR"
    TZ="$zone" node web-tests/handoff-parity.mjs "$WORK_DIR/archive-check" "$WORK_DIR"
done

for zone in Asia/Shanghai America/Los_Angeles Australia/Lord_Howe America/Sao_Paulo Pacific/Apia; do
    TZ="$zone" node web-tests/timeline-parity.mjs "$WORK_DIR/archive-check"
    TZ="$zone" node web-tests/delivery-parity.mjs "$WORK_DIR/archive-check"
done
