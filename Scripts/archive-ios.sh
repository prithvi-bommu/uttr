#!/usr/bin/env bash
# Builds the iPhone app as it would be uploaded to TestFlight, and checks it.
# Uploads nothing. The build number is the date and time, so it always rises.
set -euo pipefail
cd "$(dirname "$0")/.."

archive="build/UttrMobile.xcarchive"
rm -rf "$archive"
xcodebuild archive -quiet \
    -project UttrMobile/UttrMobile.xcodeproj -scheme UttrMobile -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$archive" \
    CURRENT_PROJECT_VERSION="$(date -u +%Y%m%d.%H%M)" "$@"

app="$archive/Products/Applications/UttrMobile.app"
keyboard="$app/PlugIns/UttrMobileKeyboard.appex"
value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"; }
fail() { echo "error: $1" >&2; exit 1; }

for bundle in "$app" "$keyboard"; do
    plutil -lint -s "$bundle/PrivacyInfo.xcprivacy" || fail "no valid privacy file in $bundle"
    value "$bundle" NSMicrophoneUsageDescription >/dev/null || fail "no microphone text in $bundle"
    codesign --verify --strict "$bundle" || fail "bad signature on $bundle"
done
[[ $(value "$app" CFBundleVersion) == $(value "$keyboard" CFBundleVersion) ]] || fail "build numbers differ"
value "$app" CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName >/dev/null || fail "no app icon"
[[ $(value "$app" ITSAppUsesNonExemptEncryption) == false ]] || fail "encryption question not answered"
ls "$archive"/dSYMs/*.dSYM >/dev/null || fail "no crash symbols"

echo "Ready: $archive, version $(value "$app" CFBundleShortVersionString) ($(value "$app" CFBundleVersion))"
