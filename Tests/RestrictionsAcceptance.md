# Schedule restrictions: acceptance still required

The 2026-12-03 cloud change advances ROADMAP item 4 for applications. It does not complete that item and does not add website blocking. No release or production action is authorized by this checklist.

## Verified cloud source

- Restored `focuselle-handoff-2026-12-02.zip`, SHA-256 `f2342820155871995eff6c8b3f5a7130814087193d1dd40f62211aab84c51777`.
- Exact upstream base: `0ea7edc5db124908669b4bf2eab6ff17b5ee1060`; `git apply --check` passed before applying the handoff; untracked paths were copied only when absent.
- Standalone restored baseline commit: `02c4a23` (`chore: restore verified private Mac handoff baseline`). Remote HEAD matched the upstream base at the start of work.
- Linux, Swift 6.0.3 in Swift 5 mode. `scripts/test-portable.sh` passes the restriction, distraction advisor, timer and report-range suites, plus 13 browser tests. Six `UpdatePackagingTests.py` tests pass.
- Changed native sources parse with Swift's frontend. Parsing is not macOS type checking or a UI test. The main `scripts/test.sh` reaches and passes the new restriction suite, then stops because `xcrun` is absent. `ReleaseSigningTests.py` also stops in setup for missing `xcrun`; zero signing tests ran.
- A pre-existing production-browser test failure was reproduced on the restored baseline: its session-key expectation omitted the existing `bridgeError` diagnostic. The expectation now includes that field and verifies it is null after a successful handshake; the hostname/privacy assertions remain.

## Implemented behavior

App exceptions last ten minutes, override both the daily budget and allowed window for that app, retain usage and saved rules, survive restart until their absolute expiry, and can be ended early. The global ten-minute emergency pause overrides all app restrictions and remains independent of activity collection. Exclusion/removal cleans up app exceptions. Ledger v4 reads v1–v3; older builds reject v4, so use a disposable copy when testing rollback.

The shared restriction decision supplies the blocking reason and the next allowed date. A daily budget resets at the next local day. A schedule can keep the app blocked until its next permitted window. The usual ten-second poll moves forward for a known deadline, including an exception, pause, active budget or change in allowed hours. Actual window latency still needs measurement on a desktop.

## Local checks on 2026-12-28

The arm64 build on macOS 27.2.1 used the local working tree based on `c314e27`. The checks used disposable storage, synthetic app identifiers and process-local workspace notifications.

- `ActivityTrackingTests` checks immediate rule changes, invalid windows, time credited to goals, per-app exceptions, global pause and restart. It also checks overlapping sleep, display, session and lock events, duplicate notifications, expiry during sleep, next-day access and manual tracking shutdown.
- `AppRestrictionTests` checks the next poll against the next app deadline, including a budget ending before a scheduled change. `WebsitePlanRestrictionTests`, `NotificationTests` and `StorageTests` also passed.
- A separate timer check used local sleep and wake notifications with temporary SQLite storage. Reopening kept the timer paused with the same remaining time. Manual resume and finish saved a single session with the original identifier.
- In one synthetic run the tracker requested the cover 12 ms after an exception expired without a forced refresh. This measures the callback only. The offscreen panel preview used fake window frames and checked both blocking reasons in Russian and English, resizing, two windows and removal on switching apps. It waits up to two seconds for the main run loop to process dismissal and checks all panels.

Launch Services returned `-10827` for both Focuselle and a control bundle. The process had no accessible Core Graphics session or displays. Direct diagnostic execution worked. Offscreen checks cannot establish behavior over real application windows, physical sleep or screen lock.

## Mac automated gates

On macOS 14 or the minimum supported target, in a clean local checkout with disposable data:

```sh
./scripts/test.sh
./scripts/build.sh
./scripts/preview-activity.sh
python3 Tests/BrowserHostRuntimeTests.py
```

`WebsitePlanRestrictionTests.swift` now covers the tracker entry points for exception expiry, restart, revocation, protected applications and removing rules; it has not executed in the cloud. The preview exercises the real panel construction and checks that it receives the target bundle ID. Inspect Russian/English, small windows and light/dark appearance. Record OS, hardware, build commit and outcomes. Do not mark these gates passed merely because parsing or model tests pass.

## Mac user-entry acceptance

1. Open Activity, add a test app via the app chooser, save a daytime window and daily budget, relaunch, and verify the rules persisted. Test editing, removal, invalid equal start/end, and an overnight window.
2. Activate the app outside the window. Verify its actual windows are covered, its work is retained, the displayed reason and reopening time match the rules, and the exception action is visible. Verify multiple windows, move/resize, full screen and more than one display. Native title-bar controls, Focuselle and unrelated apps must remain accessible through Command-Tab.
3. Allow that app for ten minutes from the shield. Verify immediate release, continued accounting, the saved budget/window, exception end time in Activity, and no effect on a second restricted app. End the exception early. Repeat with an expired daily budget and with simultaneous budget/window blocking.
4. From the menu bar, pause all restrictions without opening the main window. Verify immediate release, continued app tracking, the displayed expiry and manual resume. Confirm expiry restores the correct saved rule and measure application latency against the existing ten-second poll.
5. Relaunch during an app exception and during the global pause; each must retain its original expiry, not restart its ten minutes. Repeat after expiry. Force-quit using disposable work, ensure no orphan cover remains, relaunch, and verify menu-bar escape works. Confirm missing/corrupt activity storage fails open and preserves the unreadable file, rather than trapping access.
6. Test midnight, time-zone change, sleep/wake and lock/unlock. Ensure suspended/uncertain periods do not become app time. Confirm schedule/exception labels agree with enforcement after each transition. Check responsiveness and energy use on the minimum supported system.

## One-browser gate before website scheduling

Use Google Chrome first. Through Focuselle's actual connection UI, separately opt into website accounting and install the bundled extension/native host. Confirm no tab reads before consent, no path/query/title/credentials in snapshots, private windows and permission revocation clear the domain, switching browsers cannot borrow a domain, stale/native-host-disconnected snapshots stop accruing, and reconnect does not silently grant consent. Stop collection from Focuselle and verify the extension stops tab reads. Test extension restart, Chrome restart, denied permissions and host termination.

Production extension unit tests are mocked browser API tests, not this live acceptance. Website schedules, site exceptions and actual website blocking remain unfinished. Roadmap items 1–3 also retain their existing device/energy acceptance gates; items 5–6 were not started. The handoff's link to `docs/FOCUSELLE_2_RESEARCH.md` points to ignored material absent from the archive, so its prior device evidence could not be audited here.
