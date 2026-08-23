#!/usr/bin/env bash
set -euo pipefail

DMG_PATH="${1:?Usage: notarize.sh <path-to-dmg>}"

: "${APPLE_NOTARY_ISSUER_ID:?APPLE_NOTARY_ISSUER_ID is required}"
: "${APPLE_NOTARY_KEY_ID:?APPLE_NOTARY_KEY_ID is required}"
: "${APPLE_NOTARY_KEY_P8_BASE64:?APPLE_NOTARY_KEY_P8_BASE64 is required}"

KEY_PATH="$(mktemp)"
trap 'rm -f "$KEY_PATH"' EXIT
printf '%s' "$APPLE_NOTARY_KEY_P8_BASE64" | base64 -D > "$KEY_PATH"

echo "==> Submitting for notarization..."
xcrun notarytool submit "$DMG_PATH" \
    --issuer "$APPLE_NOTARY_ISSUER_ID" \
    --key-id "$APPLE_NOTARY_KEY_ID" \
    --key "$KEY_PATH" \
    --wait

echo "==> Stapling ticket..."
xcrun stapler staple "$DMG_PATH"

echo "==> Notarization complete."
