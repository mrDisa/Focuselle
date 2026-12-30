#!/usr/bin/env python3
"""Authenticate a site-only update without replacing the existing Mac release.
The original release gate is unchanged; this gate verifies a separate signed
site tree and rejects any changes to native software, PWA, feed, or release CI.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DOMAIN = b'Focuselle landing attestation v1\0'
MANIFEST = 'landing/site-attestation.json'
SIGNATURE = 'landing/site-attestation.sig'
EXACT = {'landing/dist/index.html','landing/dist/style.css','landing/dist/workspace.js',
         'landing/dist/app.js','landing/dist/overview.js','landing/dist/requisites.html','landing/dist/subscription.html',
         'scripts/render-merchant-page.py','Tests/MerchantPageTests.py','scripts/preview-landing.sh','scripts/preview-landing.swift',
         'scripts/landing-attestation.py','Tests/LandingAttestationTests.py','.github/workflows/deploy-landing.yml',
         MANIFEST,SIGNATURE,'scripts/LANDING-DEPLOY.md'}
spec = importlib.util.spec_from_file_location('release_attestation', ROOT/'scripts/release-attestation.py')
release = importlib.util.module_from_spec(spec); spec.loader.exec_module(release)
require = release.require

def git(*args):
    return subprocess.check_output(['git','-C',str(ROOT),*args])

def sha(ref):
    result=git('rev-parse','--verify',ref+'^{commit}').decode().strip()
    require(re.fullmatch(r'[0-9a-f]{40}',result), 'Invalid commit')
    return result

def paths_changed(a,b):
    return {p.decode('utf-8') for p in git('diff','--no-renames','--name-only','-z',a,b).split(b'\0') if p}

def allowed(path):
    return path in EXACT or bool(re.fullmatch(r'landing/dist/assets/[A-Za-z0-9_.\-/]+\.(?:png|jpg|jpeg|webp|svg|avif|gif|woff2)',path))

def changes_ok(paths):
    bad=sorted(p for p in paths if not allowed(p))
    require(not bad, 'Not a landing-only update: '+', '.join(bad))

def final_manifest_only(paths):
    require(paths=={MANIFEST,SIGNATURE},'Only the detached site manifest may follow the signed source')

def check_ancestor(parent,child):
    require(subprocess.run(['git','-C',str(ROOT),'merge-base','--is-ancestor',parent,child]).returncode==0,'Release/site ancestry mismatch')

def tree_files(commit):
    files={}
    for row in git('ls-tree','-r','-z','--full-tree',commit,'landing/dist').split(b'\0'):
        if not row: continue
        meta,name=row.split(b'\t',1); mode,kind,oid=meta.decode().split(); path=name.decode('utf-8')
        require(mode in ('100644','100755') and kind=='blob','Unsafe site path: '+path)
        content=git('cat-file','blob',oid)
        require(len(content)<=25_000_000,'Site file too large: '+path)
        on_disk=ROOT/path
        require(on_disk.is_file() and not on_disk.is_symlink() and on_disk.read_bytes()==content,'Site checkout does not match signed tree: '+path)
        files[path]={'sha256':hashlib.sha256(content).hexdigest(),'length':len(content)}
    return files

def build(site,base):
    require(site==sha(site) and base==sha(base),'Exact commits required')
    check_ancestor(base,site); changes_ok(paths_changed(base,site))
    info=release.info_at(ROOT); version=info['CFBundleShortVersionString']; tag='v'+version
    require(sha(tag)==base,'Release tag mismatch')
    files=tree_files(site)
    feed=git('show',base+':landing/dist/appcast.xml')
    require(files['landing/dist/appcast.xml']['sha256']==hashlib.sha256(feed).hexdigest(),'Appcast differs from existing release')
    index=(ROOT/'landing/dist/index.html').read_text()
    links=re.findall(r'href="(downloads/[^\"]+\.dmg)"',index)
    require(len(links)>=2 and set(links)=={f'downloads/Focuselle-{version}-arm64.dmg'},'Installer links do not match release')
    return {'schema':'dev.focuselle.landing-attestation.v1','repository':'mrDisa/Focuselle','releaseTag':tag,'releaseCommit':base,'siteCommit':site,'files':files}

def signed_bytes(doc): return DOMAIN+release.canonical(doc)

def make(site,base):
    require(sha('HEAD')==site,'Only current source can be attested')
    doc=build(site,base)
    (ROOT/MANIFEST).write_bytes(release.canonical(doc))
    out=ROOT/'.build/landing-sign-input.bin'; out.parent.mkdir(exist_ok=True); out.write_bytes(signed_bytes(doc))
    print(out)

def verify(base,head):
    require(sha('HEAD')==head,'Exact dispatch checkout required')
    raw=release.bounded(ROOT/MANIFEST,1024*1024)
    signature=release.bounded(ROOT/SIGNATURE,1024).decode('ascii').strip()
    # Only public key from the existing release's unchanged Info.plist is used.
    changes_ok(paths_changed(base,head))
    with tempfile.TemporaryDirectory() as td:
        f=Path(td)/'signed'; f.write_bytes(DOMAIN+raw)
        release.verify_ed25519(f,release.info_at(ROOT)['SUPublicEDKey'],signature)
    doc=release.strict_json(raw); site=doc['siteCommit']
    require(re.fullmatch(r'[0-9a-f]{40}',site),'Invalid signed site commit')
    check_ancestor(site,head)
    final_manifest_only(paths_changed(site,head))
    expected=build(site,base)
    require(raw==release.canonical(expected),'Signed site manifest does not describe this tree')
    print('Verified landing-only attestation:',site,'using released Mac build',doc['releaseTag'],base)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('action',choices=['make','verify']);p.add_argument('--release-commit',required=True);p.add_argument('--commit',required=True);a=p.parse_args()
    if a.action=='verify': verify(a.release_commit,a.commit)
    else: make(a.commit,a.release_commit)
