import Foundation

@main
struct WebsitePlanRestrictionTests {
    static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws { guard try condition() else { fatalError(message) } }
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "dev.focuselle.website-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try check(WebsiteHost.normalize("https://Docs.Example.com/article?q=hidden") == "docs.example.com", "Only hostname is retained")
        for input in ["localhost", "127.0.0.1", "https://user:pass@example.com", "file:///private/file", "example.com:8080", "example..com"] {
            try check(WebsiteHost.normalize(input) == nil, "Invalid/private host: " + input)
        }
        try check(WebsiteHost.matches("docs.example.com", rule: "example.com") && !WebsiteHost.matches("notexample.com", rule: "example.com"), "DNS label matching")
        let helpers = root.appendingPathComponent("with 'quote'")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let echo = helpers.appendingPathComponent("echo-host")
        try Data("#!/bin/sh\nprintf '%s\\n' \"$@\"\n".utf8).write(to: echo)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: echo.path)
        let launcher = root.appendingPathComponent("launcher")
        try Data(BrowserActivity.launcherScript(executable: echo.path, browserID: "com.google.Chrome", origin: "chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/").utf8).write(to: launcher)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        let process = Process(); let output = Pipe()
        process.executableURL = launcher; process.arguments = ["caller-origin"]; process.standardOutput = output
        try process.run(); process.waitUntilExit()
        let arguments = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        try check(process.terminationStatus == 0 && arguments.contains("com.google.Chrome\n") && arguments.hasSuffix("caller-origin\n"), "Installed shell launcher must execute and preserve each argument, including paths with quotes")
        let browser = BrowserActivity(defaults: defaults, root: root)
        browser.selectedID = "com.google.Chrome"; browser.enabled = true; browser.setActivityEnabled(true)
        let sessions = root.appendingPathComponent("BrowserSessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let now = Date()
        func snapshot(_ status: String, _ age: Double, domain: String? = nil, file: String = "one") throws {
            var value: [String: Any] = ["browserID":"com.google.Chrome", "observedAt":now.addingTimeInterval(-age).timeIntervalSince1970, "status":status]
            value["domain"] = domain
            try JSONSerialization.data(withJSONObject: value).write(to: sessions.appendingPathComponent(file + ".json"))
        }
        try snapshot("domain", 2, domain: "docs.example.com")
        try check(browser.snapshot(for: "com.google.Chrome", at: now)?.domain == "docs.example.com", "Fresh domains are accepted")
        try check(browser.snapshot(for: "com.apple.Safari", at: now) == nil, "Other frontmost apps cannot borrow a domain")
        try snapshot("unavailable", 0, file: "private")
        try check(browser.snapshot(for: "com.google.Chrome", at: now) == nil, "A private/unknown update invalidates an older domain")
        try FileManager.default.removeItem(at: sessions.appendingPathComponent("private.json"))
        try snapshot("unavailable", 2, file: "same-time-private")
        try check(browser.snapshot(for: "com.google.Chrome", at: now) == nil,
                  "A simultaneous private update must invalidate a visible domain independent of file order")
        try FileManager.default.removeItem(at: sessions.appendingPathComponent("same-time-private.json"))
        let oversized=sessions.appendingPathComponent("oversized.json")
        try Data(repeating:65,count:4097).write(to:oversized)
        try check(browser.snapshot(for: "com.google.Chrome", at: now)?.domain == "docs.example.com",
                  "A malformed oversized file cannot replace the last valid snapshot")
        try snapshot("domain", 20, domain: "docs.example.com")
        try check(browser.snapshot(for: "com.google.Chrome", at: now) == nil, "Stale hosts never accrue time")
        browser.setActivityEnabled(false)
        try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("browser-consent").path), "Pausing app tracking revokes host collection")
        let store = try FocusStore(url: root.appendingPathComponent("plans.sqlite"))
        let first = PersonalGoal(title: "Development", siteHosts: ["example.com"])
        try store.saveGoal(first)
        var second = PersonalGoal(title: "Reading", siteHosts: ["example.com"])
        do { try store.saveGoal(second); fatalError("Duplicate website rule accepted") } catch { }
        try check(store.goals() == [first], "Conflicting website edits roll back")
        second.siteHosts = ["docs.example.com"]; try store.saveGoal(second)
        let yesterday = LocalDay.string(Calendar.current.date(byAdding: .day, value: -1, to: now)!)
        let old = DailyGoalPlan(day: yesterday, goalID: first.id, title: first.title, targetSeconds: 600, seconds: 300)
        try store.saveDailyGoalPlans([old], day: yesterday)
        let today = DailyGoalPlan(day: LocalDay.string(now), goalID: first.id, title: first.title, targetSeconds: 1200, seconds: 1200)
        try store.saveDailyGoalPlans([today], day: today.day)
        try check(store.dailyGoalPlans().contains(old), "Today's target cannot rewrite historical colors")
        try store.deleteGoal(id: first.id)
        try check(store.dailyGoalPlans().contains(old), "Deleting a goal preserves its historical plan")
        try check(GoalPlanDay(date: now, plans: [old, today]).score == 0.75, "Plan intensity averages capped completion")
        let cal = Calendar.current
        let at = { (hour: Int, minute: Int) in cal.date(bySettingHour: hour, minute: minute, second: 0, of: now)! }
        let day = AppAllowedWindow(startMinute: 540, endMinute: 1080)
        try check(day.contains(at(9, 0)) && !day.contains(at(18, 0)), "Allowed windows use inclusive start, exclusive end")
        let overnight = AppAllowedWindow(startMinute: 1320, endMinute: 120)
        try check(overnight.contains(at(23, 0)) && overnight.contains(at(1, 0)) && !overnight.contains(at(12, 0)), "Midnight windows work")
        var ledger = ActivityLedger()
        let app = "test.app"
        ledger.days[ActivityLedger.key(now)] = ActivityDay(applications: [app:600])
        ledger.dailyLimits[app] = 10
        let activityURL = root.appendingPathComponent("activity.json")
        try JSONEncoder().encode(ledger).write(to: activityURL)
        let tracker = ActivityTracker(defaults: defaults, url: activityURL, source: { ActivitySample(date: now, uptime: 0, status: "active", bundleID: app) }, systemEvents: false)
        tracker.start()
        try check(tracker.isLimited(app, at: now), "Existing daily limits still enforce")
        tracker.pauseRestrictions(true)
        try check(!tracker.isLimited(app, at: now) && tracker.enabled, "Emergency pause keeps collection enabled")
        tracker.pauseRestrictions(false)
        tracker.setRestriction(minutes: nil, window: day, for: app)
        try check(tracker.isLimited(app, at: at(20, 0)) && !tracker.isLimited(app, at: at(10, 0)), "Schedule enforces independently of a daily budget")
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let blocked = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: tomorrow)!
        tracker.allowTemporarily(true, for: app, at: blocked)
        try check(tracker.restrictionState(for: app, at: blocked).reason == .temporaryException, "Tracker exposes the same exception decision as enforcement")
        try check(!tracker.isLimited(app, at: blocked.addingTimeInterval(599)) && tracker.isLimited(app, at: blocked.addingTimeInterval(600)), "Tracker respects the exact exception boundary")
        tracker.shutdown()
        let restarted = ActivityTracker(defaults: defaults, url: activityURL, source: { ActivitySample(date: now, uptime: 0, status: "active", bundleID: app) }, systemEvents: false)
        restarted.start()
        try check(restarted.restrictionState(for: app, at: blocked).reason == .temporaryException, "App exception survives a tracker restart")
        restarted.allowTemporarily(false, for: app)
        try check(restarted.isLimited(app, at: blocked), "Ending an exception restores the saved schedule")
        restarted.allowTemporarily(true, for: "com.apple.systempreferences")
        try check(restarted.ledger.restrictionExceptions["com.apple.systempreferences"] == nil, "Protected applications cannot acquire an exception rule")
        restarted.allowTemporarily(true, for: app, at: blocked)
        restarted.setRestriction(minutes: nil, window: nil, for: app)
        try check(restarted.ledger.restrictionExceptions[app] == nil && !restarted.isLimited(app, at: blocked), "Removing all rules also removes the exception")
        restarted.shutdown()
        print("PASS: website privacy/freshness, browser selection, rule conflicts, historical plans, theme scores, allowed hours and non-destructive restriction pause")
    }
}
