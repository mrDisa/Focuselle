import base64, hashlib, json, os, pathlib, struct, subprocess, tempfile, time
root = pathlib.Path(__file__).resolve().parents[1]
manifest = json.loads((root / 'Focuselle/Resources/BrowserExtension/manifest.json').read_text())
digest = hashlib.sha256(base64.b64decode(manifest['key'])).digest()[:16]
extension_id = ''.join(chr(97 + (b >> 4)) + chr(97 + (b & 15)) for b in digest)
origin = 'chrome-extension://' + extension_id + '/'
with tempfile.TemporaryDirectory() as folder:
    path = pathlib.Path(folder)
    (path / 'browser-consent').write_text('com.google.Chrome')
    env = dict(os.environ)
    env['FOCUSELLE_BROWSER_TEST_ROOT'] = folder
    executable = os.environ.get('FOCUS_BROWSER_HOST', str(root / '.build/Focuselle.app/Contents/MacOS/FocuselleBrowserHost'))
    process = subprocess.Popen([executable, '--browser', 'com.google.Chrome', '--origin', origin, origin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    def receive():
        header = process.stdout.read(4)
        assert len(header) == 4
        return json.loads(process.stdout.read(struct.unpack('=I', header)[0]))
    hello = receive()
    assert hello['type'] == 'hello' and hello['allowed'] is True
    def send(sequence, status, domain=None):
        value = dict(version=1, type='snapshot', session=hello['session'], sequence=sequence, status=status, observedAt=time.time()*1000)
        if domain: value['domain'] = domain
        data = json.dumps(value).encode()
        process.stdin.write(struct.pack('=I', len(data)) + data); process.stdin.flush()
        return receive()
    assert send(1, 'domain', 'docs.example.com')['allowed'] is True
    snapshots = list((path / 'BrowserSessions').glob('*.json'))
    assert len(snapshots) == 1
    data = json.loads(snapshots[0].read_text())
    assert data['domain'] == 'docs.example.com' and set(data) == {'browserID', 'status', 'domain', 'observedAt'}
    send(2, 'unavailable')
    assert 'domain' not in json.loads(snapshots[0].read_text())
    (path / 'browser-consent').unlink()
    assert send(3, 'domain', 'docs.example.com')['allowed'] is False
    assert 'domain' not in json.loads(snapshots[0].read_text())
    process.stdin.close(); process.wait(timeout=5)
    assert process.returncode == 0 and not snapshots[0].exists()
print('PASS: native host pinned origin, framed protocol, domain-only transport, private clearing, consent revocation and EOF cleanup')
