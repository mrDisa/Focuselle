#!/bin/bash
# Public artifacts only: this command must never need an update private key.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Focuselle/Info.plist)
repository="${GITHUB_REPOSITORY:-mrDisa/Focuselle}"
[[ "$repository" == mrDisa/Focuselle ]] || { echo 'Unexpected release repository.' >&2; exit 1; }
mkdir -p .build landing/dist/downloads
stage=$(mktemp -d "$PWD/.build/signed-download.XXXXXX")
trap 'rm -rf "$stage"' EXIT
gh release view "v$version" --repo "$repository" --json tagName,isDraft > "$stage/release.json"
python3 - "$stage/release.json" "$version" <<'PY'
import json,re,sys
release=json.load(open(sys.argv[1]));version=sys.argv[2]
assert re.fullmatch(r'\d+\.\d+\.\d+',version), 'Invalid release version'
assert release['tagName']=='v'+version and not release['isDraft'], 'Expected a published versioned release'
PY
gh release download "v$version" --repo "$repository" --dir "$stage" \
    --pattern "Focuselle-$version-arm64.dmg" --pattern "Focuselle-$version-arm64.dmg.sha256" \
    --pattern "Focuselle-$version-arm64.zip" --pattern "Focuselle-$version-arm64.zip.sha256"
python3 - "$stage" "$version" <<'PY'
import hashlib,re,shutil,sys
from pathlib import Path
stage=Path(sys.argv[1]);version=sys.argv[2];destination=Path('landing/dist/downloads')
files=[]
for suffix in ['dmg','zip']:
    name=f'Focuselle-{version}-arm64.{suffix}'
    artifact=stage/name; checksum=stage/(name+'.sha256')
    match=re.fullmatch(r'([a-fA-F0-9]{64})[ \t]+\*?'+re.escape(name)+r'\s*',checksum.read_text())
    assert match and artifact.is_file(), 'Invalid checksum filename or format: '+name
    digest=hashlib.sha256(artifact.read_bytes()).hexdigest()
    assert digest==match[1].lower(), 'Release checksum mismatch: '+name
    for source in [artifact,checksum]:
        target=destination/source.name
        assert not target.exists() or target.read_bytes()==source.read_bytes(), 'Refusing to overwrite a different release artifact: '+source.name
        files.append((source,target))
# Install only after every artifact and existing destination was checked.
for source,target in files:
    if not target.exists(): shutil.copy2(source,target)
print('Verified checksums and retained immutable locally signed release artifacts.')
PY

# A Pages-only rebuild can run on a newer commit than the signed binaries.
if [[ -n "${GITHUB_ENV:-}" ]]; then
    source_sha=$(gh api "repos/$repository/commits/v$version" --jq .sha)
    [[ "$source_sha" =~ ^[0-9a-f]{40}$ ]] || exit 1
    printf 'FOCUSELLE_RELEASE_SHA=%s\n' "$source_sha" >> "$GITHUB_ENV"
fi
