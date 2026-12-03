# Focuselle 0.4.3 / build 7 — local candidate, not approved for publication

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
- [x] Release publishing now reads versioned notes and refuses their `FOCUSELLE_RELEASE_NOTES_DRAFT` marker. Current notes remain intentionally draft.

## Pending mandatory user-entry acceptance

- [ ] Permit control of the distinct **Focuselle Review** app through the existing ChatGPT application-access card (request issued 2026-12-03 08:43 UTC, approval ref `delicate-field-31563648`). A timeout did not establish permission or launch; do not bypass the card using another UI-control mechanism.
- [x] At the user’s explicit request, launched the isolated review app recorded in `.build/isolated-review-latest.json`; verified its process remained running and its separate SQLite database was created. It uses the actual `FocuselleApp` source with only state-storage injection and a distinct bundle ID. Its database is not the user's database; it never registers the production login item. `scripts/build-isolated-review.py` reproduces this build but creates a new app ID, so reuse the current build while access is pending.
- [ ] Through actual Activity, shield and menu-bar UI: add a disposable target app, verify its real windows are covered, inspect reason/end time, grant/end an exception, verify global pause and resume, restart and forced-crash recovery. Measure boundary latency. Do not stop the user's existing Focuselle or change its limits/history.
- [ ] Complete the device checks in `Tests/RestrictionsAcceptance.md`, including sleep/lock, energy and minimum-system limitations. Unit tests and a synthetic screenshot do not satisfy these gates.
- [ ] Complete the real Chrome consent/privacy/reconnect gate before accepting browser functionality; framed native-host tests do not prove live Chrome integration. Website blocking remains absent.
- [ ] Replace draft notes with verified behavior only; remove the publishing guard marker only after acceptance. Rebuild packages if any application source changes, and rerun signed-package verification.
- [ ] Recheck origin/main, push normally without force, follow CI signing handoff if needed, and verify the deployed Pages URL, release assets and downloaded DMG hashes. No push or publication has occurred during this preparation.

## Evidence

Logs are under the checkout's sibling `logs/`: `full-candidate-tests.log`, `full-candidate-activity-preview.log`, `goals-preview-prepatch.log`, `isolated-review-build.log`, `candidate-dmg.log`, `candidate-signed-update.log`, `candidate-release-verification.log`, `native-browser-host.log`, `sparkle-http-integration.log`.

Local candidate packages are also copied to sibling `local-candidate-unaccepted/` and must not be confused with an accepted/published release. `candidate-receipt.json` records exact hashes and source commits. The app has an ad hoc code signature, not Apple notarization; the update ZIP's Ed25519 signature is a separate authenticity check.

## Review launch correction

The initial isolated review harness crashed because its UserDefaults suite matched its own bundle identifier. The review-only builder now uses a distinct `.data` suite. The same review app path and bundle ID were retained, rebuilt, and successfully launched for the user. Production app code and candidate DMG/ZIP are unchanged. GUI automation permission and functional acceptance remain pending.
