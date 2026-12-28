"""Public-key gate tests with disposable Ed25519 keys and tiny fake assets.
No production private key, Keychain, GitHub or mounted disk image is used.
"""
import base64
import hashlib
import importlib.util
import json
import os
import platform
import shutil
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('release_attestation',ROOT/'scripts/release-attestation.py')
release=importlib.util.module_from_spec(spec);spec.loader.exec_module(release)

class ReleaseAttestationTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.root=Path(self.temp.name)
        self.downloads=self.root/'landing/dist/downloads';self.downloads.mkdir(parents=True)
        self.att=self.root/'attest';self.att.mkdir()
        (self.root/'Focuselle').mkdir()
        self.version='9.8.7';self.commit='a'*40;self.tag='v'+self.version
        self.names=release.asset_names(self.version)
        self.dmg=self.downloads/self.names[0];self.archive=self.downloads/self.names[2]
        self.doc_path=self.att/self.names[4];self.sig_path=self.att/self.names[5]
        self.key=self.root/'disposable.pem'
        subprocess.run([release.openssl(),'genpkey','-algorithm','ED25519','-out',str(self.key)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        public=subprocess.check_output([release.openssl(),'pkey','-in',str(self.key),'-pubout','-outform','DER'])
        self.assertEqual(public[:len(release.SPKI)],release.SPKI)
        self.info={'CFBundleShortVersionString':self.version,'CFBundleVersion':'34','CFBundleIdentifier':'dev.focuselle.local',
                   'SUPublicEDKey':base64.b64encode(public[-32:]).decode(),'SUFeedURL':release.PAGE+'appcast.xml',
                   'SUVerifyUpdateBeforeExtraction':True,'LSMinimumSystemVersion':'14.0'}
        (self.root/'Focuselle/Info.plist').write_bytes(plistlib.dumps(self.info))
        self.dmg.write_bytes(b'disposable fake DMG test fixture only')
        self.write_zip(self.info)
        self.checksum(self.dmg);self.checksum(self.archive)
        self.feed_path=self.root/'landing/dist/appcast.xml'
        self.index_path=self.root/'landing/dist/index.html'
        self.index_path.write_text(('<a href="downloads/'+self.dmg.name+'">Download</a>')*2)
        self.write_feed()
        self.doc=release.artifacts(self.root,self.downloads,self.commit)
        (self.root/'landing/dist/release.json').write_text(json.dumps(release.metadata(self.doc)))
        release.make(self.root,self.downloads,self.commit,self.att)
        self.sig_path.write_text(self.sign(self.att/'sign-input.bin')+'\n')

    def tearDown(self): self.temp.cleanup()
    def checksum(self,path):
        path.with_name(path.name+'.sha256').write_text(hashlib.sha256(path.read_bytes()).hexdigest()+'  '+path.name+'\n')
    def write_zip(self,info):
        with zipfile.ZipFile(self.archive,'w') as bundle:
            bundle.writestr('Focuselle.app/Contents/Info.plist',plistlib.dumps(info))
    def sign(self,path):
        result=subprocess.check_output([release.openssl(),'pkeyutl','-sign','-inkey',str(self.key),'-rawin','-in',str(path)])
        return base64.b64encode(result).decode()
    def write_feed(self):
        root=ET.Element('rss');item=ET.SubElement(ET.SubElement(root,'channel'),'item')
        ET.SubElement(item,release.NS+'version').text=self.info['CFBundleVersion']
        ET.SubElement(item,release.NS+'shortVersionString').text=self.version
        ET.SubElement(item,release.NS+'minimumSystemVersion').text='14.0'
        ET.SubElement(item,'enclosure',{'url':f'https://github.com/{release.REPO}/releases/download/{self.tag}/{self.archive.name}',
                                      'length':str(self.archive.stat().st_size),'type':'application/octet-stream',
                                      release.NS+'edSignature':self.sign(self.archive)})
        ET.ElementTree(root).write(self.feed_path)
    def sign_raw(self,raw,domain=True):
        self.doc_path.write_bytes(raw)
        (self.att/'sign-input.bin').write_bytes((release.DOMAIN if domain else b'')+raw)
        self.sig_path.write_text(self.sign(self.att/'sign-input.bin')+'\n')
    def verify(self,commit=None,tag=None):
        return release.verify(self.root,self.downloads,self.att,commit or self.commit,tag or self.tag)
    @unittest.skipUnless(platform.system()=='Darwin','Owner signing CLI is macOS-only')
    def test_mac_signer_interoperability_disposable_key(self):
        seed=self.root/'test-only.seed';seed.write_bytes(bytes(range(32)));seed.chmod(0o600)
        env=dict(os.environ,FOCUS_SIGNING_KEY_FILE=str(seed))
        signer=str(ROOT/'scripts/update-signing.sh')
        public=subprocess.check_output([signer,'public-key'],env=env,text=True).strip()
        signature=subprocess.check_output([signer,'sign',str(self.att/'sign-input.bin')],env=env,text=True).strip()
        release.verify_ed25519(self.att/'sign-input.bin',public,signature)
        # No Keychain operation: explicit disposable key file supplied.
    def downloader(self,tag_sha=None,missing_signature=False,changed_release=False):
        # Exercise the actual shell entry point without GitHub or user data.
        scripts=self.root/'scripts';scripts.mkdir(exist_ok=True)
        for name in ('download-signed-release.sh','release-attestation.py'):
            shutil.copy2(ROOT/'scripts'/name,scripts/name)
        remote=self.root/'remote';remote.mkdir(exist_ok=True)
        assets=[]
        for i,name in enumerate(self.names,1):
            if missing_signature and name.endswith('.attestation.sig'):continue
            source=(self.att if '.attestation.' in name else self.downloads)/name
            path=remote/name;shutil.copy2(source,path)
            assets.append({'id':i,'name':name,'state':'uploaded','size':path.stat().st_size,
                           'digest':'sha256:'+hashlib.sha256(path.read_bytes()).hexdigest()})
        (remote/'release.json').write_text(json.dumps({'id':123,'tag_name':self.tag,'draft':False,'prerelease':False,'assets':assets}))
        mock=self.root/'mock';mock.mkdir(exist_ok=True)
        git=mock/'git';git.write_text("""#!/usr/bin/env python3
import os,sys
if sys.argv[1:]==['rev-parse','HEAD']:print(os.environ['FAKE_HEAD'])
elif sys.argv[1]=='ls-remote':print(os.environ['FAKE_TAG_SHA']+'\trefs/tags/'+os.environ['FAKE_TAG'])
else:raise SystemExit('unexpected git call')
""")
        gh=mock/'gh';gh.write_text("""#!/usr/bin/env python3
import json,os,sys
from pathlib import Path
root=Path(os.environ['FAKE_REMOTE']);r=json.loads((root/'release.json').read_text())
route=sys.argv[-1]
if '/releases/tags/' in route:
 counter=root/'count';n=int(counter.read_text())+1 if counter.exists() else 1;counter.write_text(str(n))
 if n>1 and os.environ.get('FAKE_CHANGED_RELEASE')=='yes':r['assets'][0]['id']+=99
 print(json.dumps(r))
elif '/releases/assets/' in route:
 i=int(route.split('/')[-1]);name=next(x['name'] for x in r['assets'] if x['id']==i)
 sys.stdout.buffer.write((root/name).read_bytes())
else:raise SystemExit('unexpected gh call')
""")
        git.chmod(0o755);gh.chmod(0o755)
        env=dict(os.environ,PATH=str(mock)+os.pathsep+os.environ['PATH'],
                 GITHUB_SHA=self.commit,GITHUB_REPOSITORY=release.REPO,FAKE_HEAD=self.commit,
                 FAKE_TAG_SHA=tag_sha or self.commit,FAKE_TAG=self.tag,FAKE_REMOTE=str(remote),
                 FAKE_CHANGED_RELEASE='yes' if changed_release else 'no')
        env.pop('GITHUB_ENV',None)
        return subprocess.run(['bash',str(scripts/'download-signed-release.sh')],cwd=self.root,env=env,capture_output=True,text=True)
    def test_downloader_exact_assets_and_tag(self):
        result=self.downloader()
        self.assertEqual(result.returncode,0,result.stderr+result.stdout)
        self.assertTrue((self.root/'.build/verified-release-attestation'/self.names[4]).is_file())
    def test_downloader_rejects_mismatched_tag(self):
        result=self.downloader(tag_sha='b'*40)
        self.assertNotEqual(result.returncode,0)
        self.assertIn('exact source commit',result.stderr)
    def test_downloader_rejects_missing_signature(self):
        result=self.downloader(missing_signature=True)
        self.assertNotEqual(result.returncode,0)
        self.assertIn('six signed assets',result.stderr)
    def test_downloader_rejects_changed_release_asset(self):
        result=self.downloader(changed_release=True)
        self.assertNotEqual(result.returncode,0)
        self.assertIn('Release changed',result.stderr)
    def test_roundtrip(self):
        self.assertEqual(self.verify(),self.doc)
    def test_tampered_attestation_and_wrong_domain(self):
        raw=self.doc_path.read_bytes()
        self.doc_path.write_bytes(raw.replace(b'arm64',b'x8664'))
        with self.assertRaises(ValueError):self.verify()
        self.sign_raw(raw,domain=False)
        with self.assertRaises(ValueError):self.verify()
    def test_validly_signed_wrong_commit_tag_version_build_arch_or_gates(self):
        for key,value in [('sourceCommit','b'*40),('tag','v9.8.6'),('version','9.8.6'),('build','33'),('architecture','x86_64'),('macGate',{'nativeTests':False})]:
            with self.subTest(key=key):
                self.sign_raw(release.canonical(dict(self.doc,**{key:value})))
                with self.assertRaises(ValueError):self.verify()
    def test_wrong_expected_commit_or_tag(self):
        for kwargs in [{'commit':'b'*40},{'tag':'v9.8.6'}]:
            with self.subTest(**kwargs),self.assertRaises(ValueError):self.verify(**kwargs)
    def test_tampered_dmg_even_with_rewritten_checksum(self):
        self.dmg.write_bytes(self.dmg.read_bytes()+b'!')
        self.checksum(self.dmg)
        with self.assertRaises(ValueError):self.verify()
    def test_tampered_zip_even_with_rewritten_checksum_and_length(self):
        self.archive.write_bytes(self.archive.read_bytes()+b'!')
        self.checksum(self.archive)
        tree=ET.parse(self.feed_path);tree.find('channel/item/enclosure').set('length',str(self.archive.stat().st_size));tree.write(self.feed_path)
        with self.assertRaises(ValueError):self.verify()
    def test_signed_zip_with_wrong_info(self):
        self.write_zip(dict(self.info,CFBundleVersion='35'))
        self.checksum(self.archive);self.write_feed()
        with self.assertRaises(ValueError):self.verify()
    def test_appcast_and_landing_rejected(self):
        original=self.feed_path.read_bytes()
        for attr,value in [('url','https://evil.invalid/download.zip'),('length','22'),(release.NS+'edSignature',base64.b64encode(bytes(64)).decode())]:
            tree=ET.fromstring(original);tree.find('channel/item/enclosure').set(attr,value);ET.ElementTree(tree).write(self.feed_path)
            with self.subTest(attr=attr),self.assertRaises(ValueError):self.verify()
        self.feed_path.write_bytes(original)
        self.index_path.write_text(self.index_path.read_text()+'<a href="downloads/other.dmg">Bad</a>')
        with self.assertRaises(ValueError):self.verify()
    def test_checksum_file_must_match_exact_name(self):
        self.archive.with_name(self.archive.name+'.sha256').write_text(hashlib.sha256(self.archive.read_bytes()).hexdigest()+'  wrong.zip\n')
        with self.assertRaises(ValueError):self.verify()
    def test_validly_signed_duplicate_or_unknown_attestation_fields(self):
        raw=self.doc_path.read_bytes();self.sign_raw(raw.replace(b'{',b'{"schema":"fake",',1))
        with self.assertRaises(ValueError):self.verify()
        self.sign_raw(release.canonical(dict(self.doc,extra='unexpected')))
        with self.assertRaises(ValueError):self.verify()
    def test_local_mac_metadata_must_match(self):
        bad=dict(release.metadata(self.doc), sourceCommit='c'*40)
        (self.root/'landing/dist/release.json').write_text(json.dumps(bad))
        with self.assertRaises(ValueError):release.make(self.root,self.downloads,self.commit,self.att)

if __name__=='__main__':unittest.main()
