#!/usr/bin/env python3
"""Portable, public-key-only verification of the signed Mac release gate.
The owner-only publisher signs DOMAIN + exact UTF-8 JSON with update-signing.sh.
Never load a private key in this program or in CI.
"""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile

DOMAIN = b'Focuselle release attestation v1\0'
REPO = 'mrDisa/Focuselle'
PAGE = 'https://mrdisa.github.io/Focuselle/'
NS = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
GATES = {'nativeTests': True, 'accountSyncTests': True, 'installerVerified': True,
         'archiveVerified': True, 'sparkleSDKVerified': True}
SPKI = bytes.fromhex('302a300506032b6570032100')  # RFC 8410: Ed25519 public key
MAX_METADATA = 128 * 1024

def require(ok, message):
    if not ok:
        raise ValueError(message)

def regular(path):
    require(path.is_file() and not path.is_symlink() and stat.S_ISREG(path.stat().st_mode),
            'Missing or unsafe regular file: ' + path.name)
    return path

def digest(path):
    h = hashlib.sha256()
    with regular(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''): h.update(chunk)
    return h.hexdigest()

def bounded(path, limit=MAX_METADATA):
    require(regular(path).stat().st_size <= limit, 'Metadata too large: ' + path.name)
    return path.read_bytes()

def strict_json(data):
    def pairs(xs):
        result = {}
        for k, v in xs:
            require(k not in result, 'Duplicate JSON key')
            result[k] = v
        return result
    return json.loads(data, object_pairs_hook=pairs, parse_constant=lambda _: (_ for _ in ()).throw(ValueError('Invalid JSON number')))

def b64(value, size):
    require(isinstance(value, str), 'Invalid base64')
    result = base64.b64decode(value, validate=True)
    require(len(result) == size and base64.b64encode(result).decode('ascii') == value, 'Invalid canonical base64')
    return result

def openssl():
    choice = os.environ.get('FOCUSELLE_OPENSSL')
    if not choice and Path('/opt/homebrew/opt/openssl@3/bin/openssl').is_file():
        choice = '/opt/homebrew/opt/openssl@3/bin/openssl'
    return choice or 'openssl'

def verify_ed25519(path, public, signature):
    with tempfile.TemporaryDirectory(prefix='focuselle-public-verify-') as tmp:
        tmp = Path(tmp)
        (tmp/'public.der').write_bytes(SPKI + b64(public, 32))
        (tmp/'signature.bin').write_bytes(b64(signature, 64))
        cmd = [openssl(), 'pkeyutl', '-verify', '-pubin', '-keyform', 'DER', '-inkey',
               str(tmp/'public.der'), '-rawin', '-in', str(path), '-sigfile', str(tmp/'signature.bin')]
        result = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        require(result.returncode == 0, 'Ed25519 signature verification failed: ' + path.name)

def info_at(root):
    info = plistlib.loads(bounded(root/'Focuselle/Info.plist'))
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', info.get('CFBundleShortVersionString','')), 'Invalid source release version')
    require(re.fullmatch(r'[1-9][0-9]*', info.get('CFBundleVersion','')), 'Invalid source build')
    require(info.get('SUVerifyUpdateBeforeExtraction') is True, 'Signed updates before extraction must be enabled')
    require(info.get('SUFeedURL') == PAGE+'appcast.xml', 'Unexpected Sparkle feed URL')
    b64(info.get('SUPublicEDKey'), 32)
    return info

def asset_names(version):
    stem = f'Focuselle-{version}-arm64'
    return [stem+'.dmg', stem+'.dmg.sha256', stem+'.zip', stem+'.zip.sha256',
            stem+'.attestation.json', stem+'.attestation.sig']

def asset_info(path):
    size = regular(path).stat().st_size
    require(size > 0, 'Empty release artifact: '+path.name)
    checksum = bounded(path.with_name(path.name+'.sha256'), 1024).decode('ascii')
    match = re.fullmatch(r'([a-fA-F0-9]{64})[ \t]+\*?'+re.escape(path.name)+r'\r?\n?', checksum)
    h = digest(path)
    require(match and match[1].lower() == h, 'Invalid checksum: '+path.name)
    return {'name':path.name, 'length':size, 'sha256':h}

def artifacts(root, downloads, commit):
    require(re.fullmatch(r'[a-f0-9]{40}', commit), 'Exact source commit is required')
    source = info_at(root)
    version = source['CFBundleShortVersionString']; build = source['CFBundleVersion']
    names = asset_names(version)
    dmg = asset_info(downloads/names[0]); archive = asset_info(downloads/names[2])
    feed_path = root/'landing/dist/appcast.xml'
    index_path = root/'landing/dist/index.html'
    links = re.findall(r'href="(downloads/[^"]+\.dmg)"', bounded(index_path, 4*1024*1024).decode('utf-8'))
    require(len(links) >= 2 and set(links) == {'downloads/'+dmg['name']}, 'Landing installer links mismatch')
    feed = ET.fromstring(bounded(feed_path, 4*1024*1024))
    items = feed.findall('channel/item')
    require(feed.tag == 'rss' and bool(items), 'Invalid appcast')
    builds = [i.findtext(NS+'version') for i in items]
    require(all(b and re.fullmatch(r'[1-9][0-9]*', b) for b in builds) and
            len(set(builds)) == len(builds) and int(build) == max(map(int, builds)),
            'Appcast contains invalid/duplicate or newer build')
    matches = [i for i in items if i.findtext(NS+'version') == build]
    require(len(matches) == 1, 'Expected exactly one current appcast item')
    item = matches[0]
    require(item.findtext(NS+'shortVersionString') == version and item.findtext(NS+'minimumSystemVersion') == source.get('LSMinimumSystemVersion','14.0'), 'Appcast version/minimum system mismatch')
    enclosures = item.findall('enclosure')
    require(len(enclosures) == 1, 'Invalid current enclosure')
    enclosure = enclosures[0]
    url = f'https://github.com/{REPO}/releases/download/v{version}/{archive["name"]}'
    require(enclosure.get('url') == url and enclosure.get('length') == str(archive['length'])
            and enclosure.get('type') == 'application/octet-stream', 'Appcast ZIP URL/length/type mismatch')
    signature = enclosure.get(NS+'edSignature',''); b64(signature, 64)
    zip_path = downloads/archive['name']
    # Signature is verified before examining the archive. No extraction on Linux.
    verify_ed25519(zip_path, source['SUPublicEDKey'], signature)
    with zipfile.ZipFile(zip_path) as bundle:
        records = [x for x in bundle.infolist() if x.filename == 'Focuselle.app/Contents/Info.plist']
        require(len(records)==1 and records[0].file_size<=MAX_METADATA, 'Invalid archived Info.plist')
        zipped = plistlib.loads(bundle.read(records[0]))
    for key in ('CFBundleShortVersionString', 'CFBundleVersion', 'CFBundleIdentifier', 'SUPublicEDKey',
                'SUFeedURL', 'SUVerifyUpdateBeforeExtraction', 'LSMinimumSystemVersion'):
        require(zipped.get(key) == source.get(key), 'ZIP Info.plist mismatch: '+key)
    return {
        'schema':'dev.focuselle.mac-release-attestation.v1', 'repository':REPO,
        'tag':'v'+version, 'sourceCommit':commit, 'version':version, 'build':build,
        'architecture':'arm64', 'bundleID':source['CFBundleIdentifier'],
        'macGate':GATES, 'assets':{'dmg':dmg,'zip':archive},
        'update':{'url':url, 'edSignature':signature, 'sparkleVersion':'2.9.1',
                  'feedURL':source['SUFeedURL'], 'appcastSHA256':digest(feed_path)},
        'landing':{'downloadURL':PAGE+'downloads/'+dmg['name'], 'indexSHA256':digest(index_path)},
    }

def metadata(doc):
    return {'version':doc['version'], 'build':doc['build'], 'architecture':doc['architecture'],
            'downloadURL':doc['landing']['downloadURL'], 'sha256':doc['assets']['dmg']['sha256'],
            'sourceCommit':doc['sourceCommit'], 'updateURL':doc['update']['url'],
            'updateSHA256':doc['assets']['zip']['sha256'], 'updateSignature':doc['update']['edSignature'],
            'sparkleVersion':doc['update']['sparkleVersion'], 'sparkleSDKVerified':True}

def canonical(doc):
    return (json.dumps(doc, sort_keys=True, indent=2, ensure_ascii=True) + '\n').encode('utf-8')

def make(root, downloads, commit, dest):
    doc = artifacts(root, downloads, commit)
    local = strict_json(bounded(root/'landing/dist/release.json'))
    require(local == metadata(doc), 'Actual verified Mac release metadata missing or does not match assets')
    names = asset_names(doc['version'])
    dest.mkdir(parents=True, exist_ok=True)
    dest_path = dest/names[4]
    data = canonical(doc)
    dest_path.write_bytes(data)
    # This file is only the input to the existing owner-key tool; never publish it.
    (dest/'sign-input.bin').write_bytes(DOMAIN + data)
    return dest_path

def verify(root, downloads, attestation_dir, commit, tag, write_metadata=False):
    source = info_at(root)
    version=source['CFBundleShortVersionString']
    require(tag == 'v'+version and re.fullmatch(r'[a-f0-9]{40}', commit), 'Unexpected release tag/commit')
    names=asset_names(version)
    raw=bounded(attestation_dir/names[4]); signature=bounded(attestation_dir/names[5],1024).decode('ascii').strip()
    with tempfile.TemporaryDirectory(prefix='focuselle-attestation-') as tmp:
        signed=Path(tmp)/'release-attestation.domain'
        signed.write_bytes(DOMAIN+raw)
        # Attestation authenticity is checked before trusting or parsing metadata.
        verify_ed25519(signed,source['SUPublicEDKey'],signature)
    doc=strict_json(raw)
    expected=artifacts(root,downloads,commit)
    # Canonical narrow schema: rejects extra/duplicate fields and substitutions,
    # including booleans disguised as numbers (compare exact canonical bytes).
    require(raw == canonical(expected) and doc['tag'] == tag,
            'Signed release attestation does not match source/tag/commit/bytes')
    if write_metadata:
        (root/'landing/dist/release.json').write_text(json.dumps(metadata(expected),indent=2)+'\n')
    print('Verified signed attestation, Sparkle ZIP, DMG hash, appcast and landing:',tag,commit)
    return doc

if __name__ == '__main__':
    p=argparse.ArgumentParser()
    p.add_argument('action',choices=['make','verify'])
    p.add_argument('--root',type=Path,default=Path('.'))
    p.add_argument('--downloads',type=Path,required=True)
    p.add_argument('--attestation-dir',type=Path,required=True)
    p.add_argument('--commit',required=True)
    p.add_argument('--tag')
    p.add_argument('--write-metadata',action='store_true')
    a=p.parse_args()
    if a.action=='make':
        make(a.root,a.downloads,a.commit,a.attestation_dir)
    else:
        verify(a.root,a.downloads,a.attestation_dir,a.commit,a.tag,a.write_metadata)
