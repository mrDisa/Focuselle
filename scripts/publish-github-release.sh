#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Focuselle/Info.plist)
tag="v$version"
notes="releases/notes-$version.md"
[[ -s "$notes" ]] || { echo 'Release notes are missing.' >&2; exit 1; }
if /usr/bin/grep -q 'FOCUSELLE_RELEASE_NOTES_DRAFT' "$notes"; then
    echo 'Release notes are still a draft. Complete acceptance before publishing.' >&2
    exit 1
fi
if gh release view "$tag" --repo "$GITHUB_REPOSITORY" > /dev/null 2>&1; then
    echo 'Release already exists. Published update archives must never be replaced.' >&2
    exit 1
fi
gh release create "$tag" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
    --title "Focuselle $version" --notes-file "releases/notes-$version.md" \
    "landing/dist/downloads/Focuselle-$version-arm64.dmg" \
    "landing/dist/downloads/Focuselle-$version-arm64.dmg.sha256" \
    "landing/dist/downloads/Focuselle-$version-arm64.zip" \
    "landing/dist/downloads/Focuselle-$version-arm64.zip.sha256"
