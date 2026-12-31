#!/usr/bin/env python3
"""Build a guest-only, offline native review with isolated device data.

No launch, production account access, notification permission, browser host
installation, update check, signing-key copy or release installation is performed.
The generated entry point differs from production only in injected services.
"""
from pathlib import Path
import json
import plistlib
import shutil
import subprocess
import uuid
import sys


def isolated_entry_source(original: str, suite: str, data: Path) -> str:
    needle = '@StateObject private var state = AppState()'
    if original.count(needle) != 1:
        raise ValueError('Production entry changed; refusing to build a review without verified isolation')
    replacement = '@StateObject private var state = makeIsolatedReviewState()'
    helpers = '''
// Test-only implementations deliberately cannot contact the production
// account or update service, sample the user's applications or send alerts.
@MainActor private final class IsolatedReviewUpdates: UpdateBackend {
    var canCheck: Bool { false }
    var isBusy: Bool { false }
    var automaticallyChecks: Bool { false }
    func start(_ receive: @escaping (UpdateEvent) -> Void) { receive(.canCheck(false)) }
    func probe() {}
    func present() {}
}

@MainActor private struct IsolatedReviewNotifications: ActivityNotificationClient {
    func access() async -> NotificationAccess {
        NotificationAccess(authorization: .denied, banners: false, notificationCenter: false)
    }
    func request() async throws -> Bool { false }
    func sendTest(id: String, title: String, body: String) async throws {}
    func wasDelivered(id: String) async -> Bool { false }
}

@MainActor private func makeIsolatedReviewState() -> AppState {
    let defaults = UserDefaults(suiteName: SUITE_LITERAL)!
    let root = URL(fileURLWithPath: DATA_LITERAL, isDirectory: true)
    let tracker = ActivityTracker(defaults: defaults, url: root.appendingPathComponent("activity-summary.json"),
        source: { ActivitySample(date: Date(), uptime: ProcessInfo.processInfo.systemUptime, status: "unknown", bundleID: nil) },
        systemEvents: false, notificationClient: IsolatedReviewNotifications())
    return AppState(defaults: defaults, storageURL: root.appendingPathComponent("focuselle.sqlite"),
                    accountConfiguration: nil, supabaseProject: nil, activityTracker: tracker,
                    updateController: UpdateController(backend: IsolatedReviewUpdates(), defaults: defaults, automaticallyMonitor: false),
                    allowBrowserHostInstallation: false)
}
'''.replace('SUITE_LITERAL', json.dumps(suite, ensure_ascii=False)).replace('DATA_LITERAL', json.dumps(str(data), ensure_ascii=False))
    result = original.replace(needle, replacement)
    # Installation/permission UI is deliberately not part of this guest
    # fixture. Status menu rendering remains exactly the production path.
    notification_setup = 'delegate.configureNotifications(state: state) { openWindow(id: "main"); delegate.showMain() }'
    if result.count(notification_setup) != 2:
        raise ValueError('Notification entry changed; refusing to build a review without verified isolation')
    result = result.replace(notification_setup, '// Disabled in isolated guest review.')
    return result + helpers


def isolated_info(base: dict, identity: str) -> dict:
    info = dict(base)
    info.update(CFBundleIdentifier=identity, CFBundleName='Focuselle Review', CFBundleDisplayName='Focuselle Review',
                SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False, SUAllowsAutomaticUpdates=False)
    info.pop('SUFeedURL', None)
    # The review bundle must not claim production login callbacks or contain
    # a default production service configuration. Dependencies are also
    # explicitly disabled in the generated entry point.
    info.pop('CFBundleURLTypes', None)
    for key in ('FocuselleSupabaseURL', 'FocuselleSupabasePublishableKey',
                'FocuselleTelegramEnabled', 'FocuselleTelegramBotEnabled'):
        info.pop(key, None)
    return info


def main():
    repo = Path(__file__).resolve().parents[1]
    prior = None
    if sys.argv[1:] == ['--reuse-review-data']:
        prior = json.loads((repo / '.build/isolated-review-latest.json').read_text())
        previous_app = Path(prior['app']).resolve()
        previous_data = Path(prior['data_root']).resolve()
        build = (repo / '.build').resolve()
        if not (previous_app.is_relative_to(build) and previous_app.name == 'Focuselle Review.app'
                and previous_data.is_relative_to(build) and previous_data.name == 'data' and previous_data.is_dir()):
            raise ValueError('Refusing to reuse anything outside the isolated review checkout')
        previous_identity = plistlib.loads((previous_app/'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
        if not previous_identity.startswith('dev.focuselle.review.') or prior['defaults_suite'] != previous_identity+'.data':
            raise ValueError('Refusing to reuse production settings')
    elif sys.argv[1:]:
        raise ValueError('Unknown review argument')
    root = repo / '.build' / ('isolated-review-' + uuid.uuid4().hex)
    root.mkdir(parents=True)
    app = root / 'Focuselle Review.app'
    shutil.copytree(repo / '.build/Focuselle.app', app, symlinks=True)
    identity = previous_identity if prior else 'dev.focuselle.review.' + uuid.uuid4().hex
    suite = identity + '.data'
    info_path = app / 'Contents/Info.plist'
    info = isolated_info(plistlib.loads(info_path.read_bytes()), identity)
    info_path.write_bytes(plistlib.dumps(info))
    data = previous_data if prior else root / 'data'
    if not prior:
        data.mkdir()

    original = (repo / 'Focuselle/App/FocuselleApp.swift').read_text()
    source = root / 'FocuselleApp.swift'
    source.write_text(isolated_entry_source(original, suite, data))
    sources = sorted(str(p) for p in (repo / 'Focuselle').rglob('*.swift') if p != repo / 'Focuselle/App/FocuselleApp.swift')
    sdk = subprocess.check_output([str(repo / 'scripts/prepare-sparkle.sh')], cwd=repo, text=True).strip()
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5', '-target', 'arm64-apple-macosx14.0',
                    '-module-cache-path', str(repo / '.build/module-cache'), *sources, str(source), '-F', sdk, '-framework', 'Sparkle',
                    '-Xlinker', '-rpath', '-Xlinker', '@executable_path/../Frameworks', '-lsqlite3',
                    '-o', str(app / 'Contents/MacOS/Focuselle')], check=True)
    subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    receipt = {'app': str(app), 'data_root': str(data), 'defaults_suite': suite,
               'source_entry': 'Focuselle/App/FocuselleApp.swift',
               'difference': 'Isolated guest storage; account and payment services, update network, real usage sampling, browser host installation and notification prompts disabled. Never install this test app as a release.'}
    (root / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    (repo / '.build/isolated-review-latest.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps(receipt, indent=2))


if __name__ == '__main__':
    main()
