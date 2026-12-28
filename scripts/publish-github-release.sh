#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" != true ]] || { echo 'Publish locally signed releases from the owner computer, not CI.' >&2; exit 1; }
: "${GITHUB_REPOSITORY:?Set the verified release repository}"
: "${GITHUB_SHA:?Set the exact release source commit}"
[[ "$GITHUB_REPOSITORY" == mrDisa/Focuselle ]] || { echo 'Unexpected release repository.' >&2; exit 1; }
[[ "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ && "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || { echo 'Source commit mismatch.' >&2; exit 1; }
[[ -z "$(git status --porcelain --untracked-files=normal)" ]] || { echo 'Release requires a clean source checkout.' >&2; exit 1; }
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Focuselle/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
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
# Require main to contain the exact committed source, including appcast/landing.
remote="https://github.com/$GITHUB_REPOSITORY.git"
remote_main="$(git ls-remote "$remote" refs/heads/main)"
[[ "$remote_main" == "$GITHUB_SHA"$'\trefs/heads/main' ]] || { echo 'Push the exact release commit to main first.' >&2; exit 1; }
remote_tag="$(git ls-remote --tags "$remote" "refs/tags/$tag")"
[[ -z "$remote_tag" ]] || { echo 'Tag already exists; reconcile the release manually, never replace.' >&2; exit 1; }
# Full Mac gate precedes owner-local signing, no signing key in CI.
./scripts/attest-release.sh
[[ "$(git ls-remote "$remote" refs/heads/main)" == "$GITHUB_SHA"$'\trefs/heads/main' ]] || { echo 'Main advanced during the Mac gate.' >&2; exit 1; }
remote_tag="$(git ls-remote --tags "$remote" "refs/tags/$tag")"
[[ -z "$remote_tag" ]] || { echo 'Tag appeared during the Mac gate.' >&2; exit 1; }
gh release create "$tag" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
    --title "Focuselle $version" --notes-file "releases/notes-$version.md" \
    "landing/dist/downloads/Focuselle-$version-arm64.dmg" \
    "landing/dist/downloads/Focuselle-$version-arm64.dmg.sha256" \
    "landing/dist/downloads/Focuselle-$version-arm64.zip" \
    "landing/dist/downloads/Focuselle-$version-arm64.zip.sha256" \
    ".build/release-attestation/Focuselle-$version-arm64.attestation.json" \
    ".build/release-attestation/Focuselle-$version-arm64.attestation.sig"

# Prove the published bytes and exact remote tag before dispatching Pages.
./scripts/download-signed-release.sh
# CI repeats public-key verification on Linux; never signs. Main must remain exact.
gh workflow run deploy-pages.yml --repo "$GITHUB_REPOSITORY" --ref main
