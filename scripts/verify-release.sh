#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Focuselle/Info.plist)
dmg="$PWD/landing/dist/downloads/Focuselle-$version-arm64.dmg"
mkdir -p .build
archive="$PWD/landing/dist/downloads/Focuselle-$version-arm64.zip"
mount=$(mktemp -d "$PWD/.build/verify-dmg.XXXXXX")
stage=$(mktemp -d "$PWD/.build/verify-zip.XXXXXX")
cleanup() {
    hdiutil detach "$mount" -quiet || true
    rmdir "$mount" || true
    rm -rf "$stage"
}
trap cleanup EXIT
hdiutil verify "$dmg"
hdiutil attach "$dmg" -nobrowse -readonly -mountpoint "$mount"
python3 scripts/verify-release.py "$mount/Focuselle.app" "$dmg"
(cd landing/dist/downloads && shasum -a 256 -c "Focuselle-$version-arm64.dmg.sha256" && shasum -a 256 -c "Focuselle-$version-arm64.zip.sha256")
# Only extract after verify-release.py checked the Sparkle signature.
ditto -x -k "$archive" "$stage"
codesign --verify --deep --strict "$stage/Focuselle.app"
[[ "$(lipo -archs "$stage/Focuselle.app/Contents/MacOS/Focuselle")" == arm64 ]]
