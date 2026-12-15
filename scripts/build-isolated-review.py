#!/usr/bin/env python3
"""Build the real app entry point with only its state storage injected for local review.
No launch, production data access, signing-key copy, or installation is performed.
"""
from pathlib import Path
import json, plistlib, shutil, subprocess, uuid
repo=Path(__file__).resolve().parents[1]
root=repo/'.build'/('isolated-review-'+uuid.uuid4().hex)
root.mkdir(parents=True)
app=root/'Focuselle Review.app'
shutil.copytree(repo/'.build/Focuselle.app',app,symlinks=True)
identity='dev.focuselle.review.'+uuid.uuid4().hex
suite=identity+'.data'
info_path=app/'Contents/Info.plist'
info=plistlib.loads(info_path.read_bytes())
info.update(CFBundleIdentifier=identity,CFBundleName='Focuselle Review',CFBundleDisplayName='Focuselle Review')
info_path.write_bytes(plistlib.dumps(info))
data=root/'data';data.mkdir()
original=(repo/'Focuselle/App/FocuselleApp.swift').read_text()
needle='@StateObject private var state = AppState()'
assert original.count(needle)==1
injected='@StateObject private var state = AppState(defaults: UserDefaults(suiteName: '+json.dumps(suite)+')!, storageURL: URL(fileURLWithPath: '+json.dumps(str(data/'focuselle.sqlite'))+'))'
source=root/'FocuselleApp.swift';source.write_text(original.replace(needle,injected))
sources=sorted(str(p) for p in (repo/'Focuselle').rglob('*.swift') if p!=repo/'Focuselle/App/FocuselleApp.swift')
sdk=repo/'.build/Sparkle-2.9.1'
subprocess.run(['xcrun','swiftc','-parse-as-library','-swift-version','5','-target','arm64-apple-macosx14.0','-module-cache-path',str(repo/'.build/module-cache'),*sources,str(source),'-F',str(sdk),'-framework','Sparkle','-Xlinker','-rpath','-Xlinker','@executable_path/../Frameworks','-lsqlite3','-o',str(app/'Contents/MacOS/Focuselle')],check=True)
subprocess.run(['codesign','--force','--sign','-',str(app)],check=True)
subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
receipt={'app':str(app),'data_root':str(data),'defaults_suite':suite,'source_entry':'Focuselle/App/FocuselleApp.swift','difference':'State storage injection and distinct review bundle ID only. Never install this test app as a release.'}
(root/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
(repo/'.build/isolated-review-latest.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(json.dumps(receipt,indent=2))
