"""Validate the exact native string catalog consumed by scripts/build.sh."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = {"ru", "en", "ja", "zh-Hans", "ko", "de", "fr", "es", "pt-BR"}


def no_duplicate_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate localization key: {key}")
        result[key] = value
    return result


class LocalizationTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads(
            (ROOT / "Focuselle/Resources/Localizable.xcstrings").read_text(),
            object_pairs_hook=no_duplicate_keys,
        )["strings"]
        self.shared = json.loads((ROOT / "pwa/day.json").read_text())["labels"]

    def test_native_build_has_nonempty_strings_for_every_language(self):
        for key, entry in self.catalog.items():
            with self.subTest(key=key):
                self.assertEqual(LANGUAGES, set(entry["localizations"]))
                for localization in entry["localizations"].values():
                    self.assertTrue(localization["stringUnit"]["value"].strip())

    def test_new_native_controls_resolve_from_native_catalog(self):
        for key in (
            "profileCacheUnavailable", "editSnapshotChanged",
            "dayStorageUnavailableTitle", "dayStorageUnavailableDetail",
            "activityLaunchUnavailable", "todayRecordsLabel", "calendarUndoMove",
            "calendarUndoMoveAccessibility", "calendarAddUntimed", "calendarMoved",
        ):
            with self.subTest(key=key):
                self.assertIn(key, self.catalog)
                # AppState.text consults the shared DayCatalog first. Avoid
                # silently shadowing full native translations with a RU/EN entry.
                self.assertNotIn(key, self.shared)


if __name__ == "__main__":
    unittest.main()
