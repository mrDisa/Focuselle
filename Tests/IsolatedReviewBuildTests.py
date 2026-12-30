"""Portable checks of the review bundle generator; never launches an app."""
import importlib.util
import plistlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('review', ROOT / 'scripts/build-isolated-review.py')
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)


class IsolatedReviewTests(unittest.TestCase):
    def test_guest_service_injection(self):
        original = (ROOT / 'Focuselle/App/FocuselleApp.swift').read_text()
        generated = review.isolated_entry_source(original, 'isolated.fixture.data', Path('/tmp/review fixture'))
        for fragment in ('accountConfiguration: nil', 'supabaseProject: nil', 'systemEvents: false',
                         'allowBrowserHostInstallation: false', 'UpdateController(backend: IsolatedReviewUpdates()',
                         'notificationClient: IsolatedReviewNotifications()', 'UserDefaults(suiteName: "isolated.fixture.data")',
                         'URL(fileURLWithPath: "/tmp/review fixture", isDirectory: true)'):
            self.assertIn(fragment, generated)
        self.assertNotIn('@StateObject private var state = AppState()', generated)
        self.assertNotIn('delegate.configureNotifications(state: state)', generated)
        self.assertIn('delegate.configureStatusMenu(state: state)', generated)
        # A future change to the entry point fails closed rather than
        # bypassing storage/account injection and launching production state.
        with self.assertRaises(ValueError):
            review.isolated_entry_source(original.replace('= AppState()', '= AppState(defaults: .standard)'),
                                        'test', Path('/tmp/test'))

    def test_update_and_login_metadata_removed(self):
        production = plistlib.loads((ROOT / 'Focuselle/Info.plist').read_bytes())
        identity = 'dev.focuselle.review.fixture'
        isolated = review.isolated_info(production, identity)
        self.assertEqual(isolated['CFBundleIdentifier'], identity)
        self.assertNotIn('SUFeedURL', isolated)
        self.assertNotIn('CFBundleURLTypes', isolated)
        for key in ('FocuselleSupabaseURL', 'FocuselleSupabasePublishableKey', 'FocuselleTelegramEnabled', 'FocuselleTelegramBotEnabled'):
            self.assertNotIn(key, isolated)
        for key in ('SUEnableAutomaticChecks', 'SUAutomaticallyUpdate', 'SUAllowsAutomaticUpdates'):
            self.assertFalse(isolated[key])
        self.assertNotEqual(production['CFBundleIdentifier'], identity)
        self.assertIn('SUFeedURL', production)


if __name__ == '__main__':
    unittest.main()
