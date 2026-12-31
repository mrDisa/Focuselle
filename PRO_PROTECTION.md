# Focuselle Pro protection — native
Work / Study / Rest profiles default to disabled. Rules are saved on this Mac in an account-specific preferences namespace, never uploaded or shared. Opt in to Activity tracking separately; profiles do not enable collection. Choose the default for a regular Focus timer; an active timed task's category selects a profile when recognized. A profile needs signed-in verified Pro and an active focus timer or actual timed activity. Pause, expiration, sign-out, account switching and ending focus remove the overlay. Existing free daily limits and time windows are unchanged. A temporary exception for the Pro shield is local and in-memory only.

Website rules accept host names; a rule includes subdomains, not lookalike suffixes. Native browser integration must be online and supply a fresh host for the *active* tab in supported Chromium browsers (Chrome/Canary, Edge, Brave). This feature uses the existing local window shield; it does not intercept browser network requests or imply extension-level or OS-level blocking. Safari website restrictions and PWA website restrictions are unsupported. Application rules can restrict the browser as a whole. No protected applications or excluded activity-monitoring apps can be added.

## Acceptance
On the Mac, build with the new model/view in the target, run tests, and capture a genuine native screenshot of the Pro screen. Using a disposable Pro account: confirm that the tracker remains off until manually enabled; enable Work, add a test app, check it blocks *only* during an active focus session. Test pause, temporary exception, session end, revocation, logout and switch to another account. Existing Free daily/window limits must remain active independently. Exercise sleep/lock, suspended tracker, and protected apps. With a connected supported browser, add a host, visit the host and then a different tab; verify shield releases on stale snapshot/disconnect, login expiry and session end. Do not promise website/network blocking before live verification.

Pure policy test:
```sh
xcrun swiftc -swift-version 5 Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift Focuselle/Models/ProProtection.swift Tests/ProProtectionTests.swift -o /tmp/FocuselleProProtectionTests
/tmp/FocuselleProProtectionTests
```

## Inline profiles
Use the shield disclosure in Focus or Time Tracking. Choose a timer default or edit a category independently. Strict mode is opt-in per profile. A matching strict rule has no ten-minute exception and ignores the pause of ordinary limits. It never writes to the Free allowance. Pause or stop focus, or finish the running timed activity, to edit a running strict profile. Stopping tracking still releases the shield.
