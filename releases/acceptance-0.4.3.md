# Focuselle 0.4.3 / build 7 — release verification record

Repository checkout: `/Users/disa/codex/Focuselle-release-review-20261203/repo`.
Original user checkout `/Users/disa/codex/Pomodoro` remains untouched. All fixtures, databases, defaults suites and package staging are separate. The normal user instance has not been deliberately stopped or replaced.

## Completed

- [x] Upstream and official releases inspected: latest published version is 0.4.2, build 6. Existing DMG/ZIP assets remain immutable.
- [x] Current Mac work snapshotted separately at `644148d29984999289976b4086814d95765d80fa` (66 changed files). Content manifest captured for all 124 source files.
- [x] Overnight incremental patch SHA-256 `e5816b602e5127ea35fe946cf563cca40ee842371f8daedd4f8b48d1d122b1d0` verified; `git apply --check` passed before integration. Integrated at `6406996` without overwriting the original checkout.
- [x] Full native `scripts/test.sh` passed after integration, including app exceptions, persistence/revocation and migrations.
- [x] Separate `FOCUS_TEST_NETWORK=1 ./scripts/test-updates.sh` passed real Sparkle startup HTTP discovery, retained badge and no unwanted archive download/window.
- [x] `python3 Tests/BrowserHostRuntimeTests.py` passed pinned origin, framed transport, domain-only messages, private clearing, consent revocation and EOF cleanup using a temporary test root.
- [x] Normal arm64 build targeting macOS 14 passed on macOS 27.2.1 / Apple Silicon.
- [x] `scripts/preview-activity.sh` passed exact shield geometry, move/resize, multiple windows, removal, app switching and display-coordinate fixture tests. These are synthetic panels, not proof of live blocking in another app.
- [x] `scripts/preview-goals.sh` passed synthetic goal/timer UI scenarios in disposable data, and generated the landing screenshot.
- [x] Landing retains the existing GitHub Pages URL and visual identity. Reviewed at 390×844 and 1440×1000: no horizontal document overflow, readable headline/buttons, images loaded, 50/10 and 90/10 demo modes work, FAQ expands. Browser viewport reset after QA.
- [x] Both download links point to `downloads/Focuselle-0.4.3-arm64.dmg`; local HTTP download responds 200 with the prepared DMG.
- [x] Landing promises no website blocking or account synchronization. New image uses synthetic goals/tasks only.
- [x] Local DMG created and `hdiutil verify` passed. Signed ZIP and appcast created with the existing project update key, without printing/copying private signing bytes.
- [x] `scripts/verify-release.sh` passed mounted-installer metadata, arm64, app signature, app/volume icon, verified Sparkle SDK, matching ZIP metadata, Ed25519 verification, feed URL/size and DMG checksum. Existing appcast history preserved.
- [x] Release publishing reads versioned notes and refuses draft markers. Version 0.4.3 notes describe verified capabilities and the remaining early-access limitations.

## GUI verification and owner decision

The owner explicitly stopped further automated Review/button testing and authorized normal push/publication on December 3, 2026. Unperformed checks below remain unperformed; they are not reported as passes. Native automated checks and signed-package verification were completed before this decision.

- [x] Computer Use successfully accessed the specific isolated Focuselle Review app.
- [x] App chooser → disposable target → allowed window 00:00–00:01 → Save completed through the real Review UI. The UI showed “Outside allowed hours” and the next local midnight.
- [x] “Allow this app for 10 minutes” showed an exception and its end time; “End this exception” restored the saved restriction.
- [x] “Pause restrictions for 10 minutes” showed a global pause and its end time; “Resume restrictions” restored the rule. These actions were tested from Activity.
- [x] The isolated review app launched after its preferences-suite fix; its process and separate SQLite database were verified. No production database was migrated.
- [ ] Real target-window shielding and the menu-bar entry were not manually verified. Computer Use did not approve access to the disposable Acceptance Target, and that action was stopped without a bypass.
- [ ] Full crash/relaunch UI acceptance, expiry latency, device sleep/lock/energy and minimum-macOS hardware checks remain open for pilot testing.
- [ ] Live Chrome integration remains unverified. Website blocking is not included or promised.
- [ ] CI publication and official downloaded-asset checks are recorded after the normal push succeeds.

## Evidence

Logs are under the checkout's sibling `logs/`: `full-candidate-tests.log`, `full-candidate-activity-preview.log`, `goals-preview-prepatch.log`, `isolated-review-build.log`, `candidate-dmg.log`, `candidate-signed-update.log`, `candidate-release-verification.log`, `native-browser-host.log`, `sparkle-http-integration.log`.

Local candidate packages are also copied to sibling `local-candidate-unaccepted/` and must not be confused with an accepted/published release. `candidate-receipt.json` records exact hashes and source commits. The app has an ad hoc code signature, not Apple notarization; the update ZIP's Ed25519 signature is a separate authenticity check.

## Review launch correction

The initial isolated review harness crashed because its UserDefaults suite matched its own bundle identifier. The review-only builder now uses a distinct `.data` suite. The same review app path and bundle ID were retained, rebuilt, and successfully launched for the user. Production app code and candidate DMG/ZIP are unchanged. Review UI access was subsequently confirmed and the limited GUI checks above passed. The owner deferred further automated GUI tests.

## Local-signing publication flow

The owner chose to retain the signing key exclusively on the Mac. The earlier workflow waiting for an encrypted-key handoff was cancelled. The blocked handoff command never executed; no key or encrypted derivative was uploaded for 0.4.3.

The local publisher verifies existing signed archives and creates immutable GitHub release assets, then dispatches the deployment workflow. CI has repository read permission, downloads those public files, validates checksums and the existing public Ed25519 signature, and deploys Pages. The old CI key-transfer helper now fails closed. No signing-key secret is referenced by the active workflow.
