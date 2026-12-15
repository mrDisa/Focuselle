#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/browser-bridge .build/module-cache
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$PWD/.build/module-cache" \
    Probes/BrowserBridge/BridgeState.swift Probes/BrowserBridge/main.swift \
    -o .build/browser-bridge/host
case "${1:-}" in
    --test) exec node --test Tests/BrowserBridgeTests.mjs ;;
    --stage)
        python3 - "${2:-}" "$PWD/.build/browser-bridge" <<'PY'
import json, pathlib, re, shlex, sys
extension_id, folder = sys.argv[1], pathlib.Path(sys.argv[2])
if not re.fullmatch('[a-p]{32}', extension_id):
    raise SystemExit('Expected the 32-letter extension ID (a-p) from chrome://extensions.')
origin = f'chrome-extension://{extension_id}/'
launcher = folder / 'launch-host.sh'
launcher.write_text('#!/bin/sh\nexec ' + shlex.quote(str(folder / 'host')) +
                    ' --allowed-origin ' + shlex.quote(origin) + ' "$@"\n')
launcher.chmod(0o700)
manifest = {'name': 'com.focuselle.domain_probe', 'description': 'Focuselle isolated domain probe',
            'path': str(launcher), 'type': 'stdio', 'allowed_origins': [origin]}
path = folder / 'com.focuselle.domain_probe.json'
path.write_text(json.dumps(manifest, indent=2) + '\n')
print(f'Staged only: {path}. No browser registration performed.')
PY
        ;;
    *) printf 'Built isolated host. Use --test or --stage EXTENSION_ID.\n' ;;
esac
