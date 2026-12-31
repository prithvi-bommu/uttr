#!/usr/bin/env bash
# Signs Uttr.app for distribution, innermost code first, with the hardened
# runtime and a secure timestamp (both required by Apple's notary service).
#
# Sparkle's helpers ship ad-hoc signed, so each one is signed explicitly:
# a single unsigned helper makes notarization reject the whole app.
#
# Usage: sign-app.sh <path-to-app> <identity> [team-id]
# With a team ID, also verifies that the result is a Developer ID signature
# from that team.
set -euo pipefail

APP="${1:?Usage: sign-app.sh <path-to-app> <identity> [team-id]}"
IDENTITY="${2:?Usage: sign-app.sh <path-to-app> <identity> [team-id]}"
TEAM_ID="${3:-}"
ENTITLEMENTS="$(cd "$(dirname "$0")/.." && pwd)/Uttr/Supporting/Uttr.entitlements"

sign() {
    codesign --force --sign "$IDENTITY" --timestamp --options runtime "$@"
}

SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
SPARKLE_CODE="$SPARKLE/Versions/B"

echo "==> Signing Sparkle helpers..."
for helper in \
    "$SPARKLE_CODE/XPCServices/Installer.xpc" \
    "$SPARKLE_CODE/XPCServices/Downloader.xpc" \
    "$SPARKLE_CODE/Autoupdate" \
    "$SPARKLE_CODE/Updater.app"; do
    # A missing helper means Sparkle's layout changed: stop, don't skip it.
    test -e "$helper" || { echo "Missing Sparkle helper: $helper" >&2; exit 1; }
    sign --preserve-metadata=entitlements "$helper"
done

echo "==> Signing frameworks..."
find "$APP/Contents/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0 |
    while IFS= read -r -d '' item; do sign "$item"; done

echo "==> Signing app..."
sign --entitlements "$ENTITLEMENTS" "$APP"

echo "==> Verifying..."
codesign --verify --strict --deep --verbose=2 "$APP"

if [[ -n "$TEAM_ID" ]]; then
    for code in "$APP" "$SPARKLE" "$SPARKLE_CODE/Autoupdate" "$SPARKLE_CODE/Updater.app" \
        "$SPARKLE_CODE/XPCServices/Installer.xpc" "$SPARKLE_CODE/XPCServices/Downloader.xpc"; do
        info=$(codesign -dvv "$code" 2>&1)
        if ! grep -q "^Authority=Developer ID Application:" <<< "$info" ||
            ! grep -qx "TeamIdentifier=$TEAM_ID" <<< "$info"; then
            echo "Not signed with the expected Developer ID: $code" >&2
            exit 1
        fi
    done
fi
echo "==> Signed: $APP"
