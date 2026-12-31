#!/usr/bin/env bash
# Submits an .app or .dmg to Apple's notary service, waits for the verdict,
# and staples the ticket so it also opens on a Mac that is offline.
#
# Credentials, in priority order:
#   1. App Store Connect API key (CI): NOTARY_KEY_PATH, NOTARY_KEY_ID and
#      NOTARY_ISSUER_ID
#   2. The "uttr-notarize" keychain profile (local), created once with
#      `xcrun notarytool store-credentials uttr-notarize`
set -euo pipefail

TARGET="${1:?Usage: notarize.sh <path-to-app-or-dmg>}"

if [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
    AUTH=(--key "$NOTARY_KEY_PATH"
        --key-id "${NOTARY_KEY_ID:?NOTARY_KEY_ID is required}"
        --issuer "${NOTARY_ISSUER_ID:?NOTARY_ISSUER_ID is required}")
else
    AUTH=(--keychain-profile "uttr-notarize")
fi

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

SUBMISSION="$TARGET"
if [[ -d "$TARGET" ]]; then
    # The notary service takes archives, not bare bundles.
    SUBMISSION="$WORK_DIR/submission.zip"
    ditto -c -k --keepParent "$TARGET" "$SUBMISSION"
fi

echo "==> Submitting $(basename "$TARGET") for notarization..."
RESULT="$WORK_DIR/result.plist"
# notarytool can exit 0 for a rejected submission, so check the status itself.
xcrun notarytool submit "$SUBMISSION" "${AUTH[@]}" \
    --wait --timeout 20m --output-format plist > "$RESULT" || true
STATUS=$(/usr/libexec/PlistBuddy -c "Print :status" "$RESULT" 2>/dev/null || echo "no response")
if [[ "$STATUS" != "Accepted" ]]; then
    echo "Notarization failed: $STATUS" >&2
    cat "$RESULT" >&2
    if ID=$(/usr/libexec/PlistBuddy -c "Print :id" "$RESULT" 2>/dev/null); then
        xcrun notarytool log "$ID" "${AUTH[@]}" >&2 || true
    fi
    exit 1
fi

echo "==> Stapling ticket..."
xcrun stapler staple "$TARGET"
xcrun stapler validate "$TARGET"

echo "==> Checking Gatekeeper..."
if [[ -d "$TARGET" ]]; then
    spctl --assess --type execute --verbose "$TARGET"
else
    spctl --assess --type open --context context:primary-signature --verbose "$TARGET"
fi
echo "==> Notarized: $TARGET"
