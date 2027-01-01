#!/bin/bash
# Owner's Mac only. Private update key stays in the existing local signing tool.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" != true ]] || { echo 'Never attest in CI.' >&2; exit 1; }
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo 'Apple Silicon Mac required.' >&2; exit 1; }
: "${GITHUB_SHA:?Set the exact committed release source}"
[[ "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ && "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || { echo 'Source commit mismatch.' >&2; exit 1; }
[[ -z "$(git status --porcelain --untracked-files=normal)" ]] || { echo 'Release requires a clean source checkout.' >&2; exit 1; }
[[ -x scripts/test-account-sync.sh ]] || { echo 'Required account sync suite missing.' >&2; exit 1; }
export FOCUSELLE_RELEASE_SHA="$GITHUB_SHA"
version=$(python3 -c 'import plistlib;print(plistlib.load(open("Focuselle/Info.plist","rb"))["CFBundleShortVersionString"])')
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
public_key=$(python3 -c 'import plistlib;print(plistlib.load(open("Focuselle/Info.plist","rb"))["SUPublicEDKey"])')
out="$PWD/.build/release-attestation"
mkdir -p "$out"
# Do not leave an old successful signature usable after a failed test/sign.
rm -f "$out/Focuselle-$version-arm64.attestation.json" "$out/Focuselle-$version-arm64.attestation.sig" "$out/sign-input.bin"
# Keep the entire Mac test gate. Both test suites use synthetic accounts/keys.
FOCUS_TEST_NETWORK=1 ./scripts/test.sh
./scripts/test-account-sync.sh
# Daily workflow, keyboard discovery and scaling are first-class release gates.
./scripts/test-daily-retention.sh
./scripts/test-today-queue.sh
./scripts/test-evening-review.sh
./scripts/test-shortcut-onboarding.sh --skip-build
./scripts/test-pro-shield.sh
./scripts/test-progress-insight.sh
# Test the retired bundled cues are absent and local system sample without playing audio.
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Tests/TransitionCueTests.swift -o .build/TransitionCueTests
.build/TransitionCueTests "$PWD/.build/Focuselle.app"
python3 Tests/ReleaseAttestationTests.py
./scripts/prepare-sparkle.sh
./scripts/verify-release.sh
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" && -z "$(git status --porcelain --untracked-files=normal)" ]] || { echo 'Source changed during gate.' >&2; exit 1; }
python3 scripts/release-attestation.py make --downloads landing/dist/downloads --attestation-dir "$out" --commit "$GITHUB_SHA"
signature=$(./scripts/update-signing.sh sign "$out/sign-input.bin")
./scripts/update-signing.sh verify "$out/sign-input.bin" "$public_key" "$signature"
printf '%s\n' "$signature" > "$out/Focuselle-$version-arm64.attestation.sig"
rm -f "$out/sign-input.bin"
python3 scripts/release-attestation.py verify --downloads landing/dist/downloads --attestation-dir "$out" --commit "$GITHUB_SHA" --tag "v$version"
echo "Local Mac release attestation signed for $GITHUB_SHA"
