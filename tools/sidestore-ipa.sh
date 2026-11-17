#!/bin/bash
# Build an ad-hoc signed Release .ipa for SideStore (no paid Apple account needed).
# SideStore re-signs it and keeps the App Group, unlike iloader.
# publish.py raises the build number past the last published one, so BUILD=N is optional.
# Publish with ~/Projects/fidele007.github.io/sidestore/publish.py <ipa> "notes".
set -euo pipefail
cd "$(dirname "$0")/.."

DD=build/altstore-dd
OUT=build/altstore-ipa
IPA=$OUT/Akkhara-Keyboard-Altstore.ipa

xcodebuild -scheme Akkhara -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO ${BUILD:+CURRENT_PROJECT_VERSION=$BUILD} build

APP=$(find "$DD/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' | head -1)

# Apple's portal rejects Khmer in the App ID name SideStore derives from the display name.
for p in "$APP/Info.plist" "$APP"/PlugIns/*.appex/Info.plist; do
  /usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Akkhara' "$p"
done

# Sign appexes first, then the app, each with its own entitlements if it has a file.
sign() { # path entitlements-file
  if [ -f "$2" ]; then codesign -f -s - --entitlements "$2" "$1"; else codesign -f -s - "$1"; fi
}
for x in "$APP"/PlugIns/*.appex; do
  n=$(basename "$x" .appex); sign "$x" "$n/$n.entitlements"
done
sign "$APP" AkkharaKeyboard/AkkharaKeyboard.entitlements

rm -rf "$OUT" && mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/"
(cd "$OUT" && zip -qry "$(basename "$IPA")" Payload && rm -rf Payload)
cp "$IPA" ~/Sync/Sideload/ && cmp "$IPA" ~/Sync/Sideload/"$(basename "$IPA")"
echo "$IPA"
