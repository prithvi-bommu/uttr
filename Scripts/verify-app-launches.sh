#!/usr/bin/env bash
# Launches a signed app and fails if it dies within a few seconds.
#
# `codesign --verify` cannot see this: under the hardened runtime, macOS
# refuses at launch to load a library signed by another team, and dyld aborts
# an app whose signature otherwise verifies (ADR-013).
#
# Usage: verify-app-launches.sh <path-to-app> [seconds]
# Runs the app for real, so use it on CI rather than on a Mac where Uttr is in use.
set -euo pipefail

APP="${1:?Usage: verify-app-launches.sh <path-to-app> [seconds]}"
WAIT_SECONDS="${2:-15}"
NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")

LOG=$(mktemp)
"$APP/Contents/MacOS/$NAME" > "$LOG" 2>&1 &
PID=$!
trap 'kill "$PID" 2>/dev/null || true; rm -f "$LOG"' EXIT

echo "==> Watching $NAME (pid $PID) for ${WAIT_SECONDS}s..."
for ((second = 0; second < WAIT_SECONDS; second++)); do
    sleep 1
    if ! kill -0 "$PID" 2>/dev/null; then
        STATUS=0
        wait "$PID" || STATUS=$?
        echo "App exited during launch (status $STATUS):" >&2
        tail -40 "$LOG" >&2
        exit 1
    fi
done
echo "==> Launched and still running."
