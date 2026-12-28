#!/bin/bash
# Portable public-key verifier for the exact release and exact source commit.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(python3 -c 'import plistlib;print(plistlib.load(open("Focuselle/Info.plist","rb"))["CFBundleShortVersionString"])')
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
tag="v$version"
repository="${GITHUB_REPOSITORY:-mrDisa/Focuselle}"
[[ "$repository" == mrDisa/Focuselle ]] || { echo 'Unexpected release repository.' >&2; exit 1; }
head=$(git rev-parse HEAD)
[[ "$head" =~ ^[0-9a-f]{40}$ && "${GITHUB_SHA:-$head}" == "$head" ]] || { echo 'Source checkout SHA mismatch.' >&2; exit 1; }
# Resolve the exact tag ref (annotated tags peeled to commit), not a mutable branch.
resolve_tag() {
    git ls-remote --tags "https://github.com/$repository.git" "refs/tags/$tag" "refs/tags/$tag^{}" | python3 -c '
import re,sys
tag=sys.argv[1]; rows={}
for line in sys.stdin:
    sha,ref=line.rstrip("\n").split("\t")
    if not re.fullmatch(r"[a-f0-9]{40}",sha) or ref not in ("refs/tags/"+tag,"refs/tags/"+tag+"^{}") or ref in rows: raise SystemExit("Unexpected tag reference")
    rows[ref]=sha
if "refs/tags/"+tag not in rows: raise SystemExit("Missing release tag")
print(rows.get("refs/tags/"+tag+"^{}",rows["refs/tags/"+tag]))
' "$tag"
}
source_sha=$(resolve_tag)
[[ "$source_sha" == "$head" ]] || { echo 'Release tag does not resolve to this exact source commit.' >&2; exit 1; }
mkdir -p .build landing/dist/downloads
stage=$(mktemp -d "$PWD/.build/signed-download.XXXXXX")
trap 'rm -rf "$stage"' EXIT
# Obtain the specific release's asset IDs, not name-pattern downloads. No key.
gh api "repos/$repository/releases/tags/$tag" > "$stage/release.json"
python3 - "$stage/release.json" "$version" "$stage/assets.tsv" <<'PY'
import json,re,sys
def require(ok,message):
    if not ok: raise SystemExit(message)
release=json.load(open(sys.argv[1]));version=sys.argv[2]
require(release['tag_name']=='v'+version and release['draft'] is False and release['prerelease'] is False, 'Expected a published stable versioned release')
stem=f'Focuselle-{version}-arm64'
expected={stem+s for s in ('.dmg','.dmg.sha256','.zip','.zip.sha256','.attestation.json','.attestation.sig')}
assets=release['assets']
require(len(assets)==len(expected) and set(a['name'] for a in assets)==expected, 'Release must contain exactly the six signed assets')
require(len({a['id'] for a in assets})==len(expected),'Duplicate release asset IDs')
with open(sys.argv[3],'w') as f:
    for a in assets:
        require(type(a['id']) is int and a['id']>0 and a['state']=='uploaded','Invalid release asset')
        require(type(a['size']) is int and 0<a['size']<=1_000_000_000,'Invalid release asset length')
        digest=a.get('digest') or '-'
        require(digest=='-' or re.fullmatch(r'sha256:[a-f0-9]{64}',digest),'Invalid GitHub asset digest')
        f.write(f"{a['id']}\t{a['name']}\t{a['size']}\t{digest}\n")
PY
while IFS=$'\t' read -r asset_id name length checksum; do
    # GitHub's authenticated REST asset endpoint streams or redirects binary bytes.
    gh api -H 'Accept: application/octet-stream' "repos/$repository/releases/assets/$asset_id" > "$stage/$name"
    python3 - "$stage/$name" "$length" "$checksum" <<'PY'
import hashlib,sys
from pathlib import Path
p=Path(sys.argv[1])
if p.stat().st_size!=int(sys.argv[2]): raise SystemExit('GitHub asset length mismatch')
if sys.argv[3]!='-':
    h=hashlib.sha256()
    with p.open('rb') as f:
        for chunk in iter(lambda:f.read(1024*1024),b''): h.update(chunk)
    if 'sha256:'+h.hexdigest()!=sys.argv[3]: raise SystemExit('GitHub asset digest mismatch')
PY
done < "$stage/assets.tsv"
# Verify signed attestation before installing a single artifact into Pages.
python3 scripts/release-attestation.py verify --downloads "$stage" --attestation-dir "$stage" --commit "$source_sha" --tag "$tag" --write-metadata
# Recheck release metadata/IDs and exact tag after download so replacement or
# dispatch race fails rather than publishing a moving target.
gh api "repos/$repository/releases/tags/$tag" > "$stage/release-after.json"
python3 - "$stage/release.json" "$stage/release-after.json" <<'PY'
import json,sys
before,after=(json.load(open(p)) for p in sys.argv[1:]);keys=('id','tag_name','draft','prerelease','immutable')
def identity(r):
    return [r.get(k) for k in keys], sorted((a['id'],a['name'],a['size'],a['state'],a.get('digest')) for a in r['assets'])
if identity(before)!=identity(after): raise SystemExit('Release changed during verification')
PY
[[ "$(resolve_tag)" == "$source_sha" ]] || { echo 'Release tag changed.' >&2; exit 1; }
python3 - "$stage" "$version" <<'PY'
import hashlib,shutil,sys
from pathlib import Path
stage=Path(sys.argv[1]);version=sys.argv[2];destination=Path('landing/dist/downloads')
stem=f'Focuselle-{version}-arm64'
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for data in iter(lambda:f.read(1024*1024),b''):h.update(data)
    return h.digest()
files=[]
for suffix in ('.dmg','.dmg.sha256','.zip','.zip.sha256'):
    source=stage/(stem+suffix); target=destination/source.name
    if target.is_symlink() or (target.exists() and (not target.is_file() or sha(target)!=sha(source))): raise SystemExit('Refusing to overwrite a different release artifact: '+source.name)
    files.append((source,target))
for source,target in files:
    if not target.exists(): shutil.copy2(source,target)
# Preserve verified public attestation in the disposable build cache for auditing.
cache=Path('.build/verified-release-attestation');cache.mkdir(parents=True,exist_ok=True)
for suffix in ('.attestation.json','.attestation.sig'): shutil.copy2(stage/(stem+suffix),cache/(stem+suffix))
PY
if [[ -n "${GITHUB_ENV:-}" ]]; then
    printf 'FOCUSELLE_RELEASE_SHA=%s\n' "$source_sha" >> "$GITHUB_ENV"
fi
