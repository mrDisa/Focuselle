import AppKit
import Foundation

@main
struct ActivityTrackingTests {
    @MainActor static func main() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        func sample(_ time: Double, _ id: String? = "app.one", _ status: String = "active") -> ActivitySample {
            ActivitySample(date: midnight.addingTimeInterval(time), uptime: time + 100, status: status, bundleID: id)
        }
        var ledger = ActivityLedger()
        ledger.advance(sample(-5), calendar: calendar)
        ledger.advance(sample(5, "app.two"), calendar: calendar)
        precondition(ledger.days["2026-11-30"]?.applications["app.one"] == 5)
        precondition(ledger.days["2026-12-01"]?.applications["app.one"] == 5)
        precondition(ledger.days["2026-12-01"]?.switches == 1)
        ledger.advance(sample(15, nil, "idle"), calendar: calendar)
        ledger.advance(sample(25, nil, "unknown"), calendar: calendar)
        precondition(ledger.days["2026-12-01"]?.idle == 10)
        ledger.advance(sample(1000), calendar: calendar)
        precondition(ledger.days["2026-12-01"]?.applications["app.two"] == 10, "Long gap must not become app usage")
        ledger.stop()
        ledger.advance(sample(2000), calendar: calendar)
        precondition(ledger.days["2026-12-01"]?.applications["app.one"] == 5, "Stopped time is not usage")
        ledger.exclude("app.one")
        precondition(!ledger.days.values.contains { $0.applications["app.one"] != nil })
        let encoded = try JSONEncoder().encode(ledger)
        var reopened = try JSONDecoder().decode(ActivityLedger.self, from: encoded)
        reopened.advance(sample(5000), calendar: calendar)
        precondition(reopened.days["2026-12-01"]?.applications["app.one"] == nil, "Open intervals must not survive restart")
        reopened.retainRecentDays(now: midnight.addingTimeInterval(86400 * 30), calendar: calendar)
        precondition(reopened.days.isEmpty)
        var weekly = ActivityLedger()
        weekly.days["2026-11-24"] = ActivityDay(applications: ["outside": 80])
        weekly.days["2026-11-25"] = ActivityDay(applications: ["app.one": 10], idle: 5, switches: 1)
        weekly.days["2026-11-30"] = ActivityDay(idle: 20)
        weekly.days["2026-12-01"] = ActivityDay(applications: ["app.one": 30, "app.two": 12], unknown: 8, switches: 2)
        weekly.days["2026-12-02"] = ActivityDay(applications: ["future": 60])
        let week = weekly.week(ending: midnight, calendar: calendar)
        precondition(week.entries.count == 7 && week.entries.first?.active == 10 && week.entries.last?.active == 42)
        precondition(week.entries[1].day == nil && week.entries[5].day?.idle == 20)
        precondition(week.total.applications == ["app.one": 40, "app.two": 12])
        precondition(week.total.idle == 25 && week.total.unknown == 8 && week.total.switches == 3)
        var selfCheck = ActivityLedger()
        selfCheck.advance(sample(0, "dev.focuselle.local"), calendar: calendar)
        selfCheck.advance(sample(10, "app.one"), calendar: calendar)
        selfCheck.advance(sample(20, "dev.focuselle.local"), calendar: calendar)
        selfCheck.advance(sample(30, "app.two"), calendar: calendar)
        precondition(selfCheck.days["2026-12-01"]?.applications["dev.focuselle.local"] == nil)
        precondition(selfCheck.days["2026-12-01"]?.applications["app.one"] == 10)
        var finderCheck = ActivityLedger()
        finderCheck.advance(sample(0, "com.apple.finder"), calendar: calendar)
        finderCheck.advance(sample(10, "app.one"), calendar: calendar)
        finderCheck.advance(sample(20, "com.apple.finder"), calendar: calendar)
        precondition(finderCheck.days["2026-12-01"]?.applications["com.apple.finder"] == nil)
        finderCheck.days["2026-12-01"]?.applications["com.apple.finder"] = 500
        precondition(finderCheck.removeSelfFromHistory())
        precondition(finderCheck.days["2026-12-01"]?.applications["com.apple.finder"] == nil)
        precondition(selfCheck.days["2026-12-01"]?.switches == 0)
        selfCheck.days["2026-12-01"]?.applications["dev.focuselle.local"] = 500
        selfCheck.categories["dev.focuselle.local"] = .neutral
        precondition(selfCheck.removeSelfFromHistory())
        precondition(selfCheck.days["2026-12-01"]?.applications["dev.focuselle.local"] == nil && selfCheck.categories["dev.focuselle.local"] == nil)
        precondition(selfCheck.days["2026-12-01"]?.applications["app.one"] == 10)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("activity-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "dev.focuselle.activity-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = folder.appendingPathComponent("activity-summary.json")
        let base = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        var now: Double = 0
        var reads = 0
        var selectedApp = "app.one"
        let source: () -> ActivitySample = {
            reads += 1
            return ActivitySample(date: base.addingTimeInterval(now), uptime: now + 100,
                                  status: "active", bundleID: selectedApp)
        }
        let tracker = ActivityTracker(defaults: defaults, url: url, source: source)
        precondition(!tracker.enabled && reads == 0, "No source access before consent")
        tracker.start()
        now = 10; tracker.refresh()
        precondition(tracker.ledger.days[ActivityLedger.key(base)]?.applications["app.one"] == 10)
        tracker.pause()
        let pausedReads = reads
        now = 100; tracker.refresh()
        precondition(reads == pausedReads, "Pause must stop source access")
        tracker.start()
        now = 110; tracker.refresh()
        precondition(tracker.ledger.days[ActivityLedger.key(base)]?.applications["app.one"] == 20)
        now = 115
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        let sleepingReads = reads
        now = 200; tracker.refresh()
        precondition(reads == sleepingReads)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        now = 210; tracker.refresh()
        tracker.pause(); tracker.save(wait: true)
        let persisted = try JSONDecoder().decode(ActivityLedger.self, from: Data(contentsOf: url))
        precondition(persisted.days[ActivityLedger.key(base)]?.applications["app.one"] == 35, "Sleep and pause must not count")
        let second = ActivityTracker(defaults: defaults, url: url, source: source, systemEvents: false)
        precondition(!second.enabled && second.consented)
        precondition(second.ledger.days[ActivityLedger.key(base)]?.applications["app.one"] == 35)
        second.exclude("app.one"); second.save(wait: true)
        let excluded = try JSONDecoder().decode(ActivityLedger.self, from: Data(contentsOf: url))
        precondition(excluded.days.values.allSatisfy { $0.applications.isEmpty })
        precondition(excluded.excluded.contains("app.one"))
        second.deleteHistory()
        precondition(!second.consented && !second.enabled && second.ledger.days.isEmpty)
        let cleared = try JSONDecoder().decode(ActivityLedger.self, from: Data(contentsOf: url))
        precondition(cleared.days.isEmpty && cleared.excluded.isEmpty)
        try Data("bad json".utf8).write(to: url)
        let damaged = ActivityTracker(defaults: defaults, url: url, source: source, systemEvents: false)
        damaged.start()
        precondition(damaged.error && !damaged.enabled, "Corrupt history must not be silently overwritten")
        let original = try String(contentsOf: url, encoding: .utf8)
        precondition(original == "bad json")
        damaged.pause() // Also called when the application terminates.
        damaged.setCategory(.neutral, for: "app.one")
        damaged.updateReminders { $0.enabled = true }
        damaged.exclude("app.one")
        damaged.include("app.one")
        damaged.save(wait: true)
        let preserved = try Data(contentsOf: url)
        precondition(preserved == Data(original.utf8), "An unreadable history must survive pause, settings changes and shutdown saves")
        damaged.deleteHistory()
        precondition(!damaged.error)
        let futureURL = folder.appendingPathComponent("future.json")
        let futureData = Data(#"{"version":999,"futureHistory":[1,2,3]}"#.utf8)
        try futureData.write(to: futureURL)
        let future = ActivityTracker(defaults: defaults, url: futureURL, source: source, systemEvents: false)
        future.start(); future.pause(); future.save(wait: true)
        precondition(future.error && !future.enabled)
        let preservedFuture = try Data(contentsOf: futureURL)
        precondition(preservedFuture == futureData, "A newer schema must never be replaced by an empty ledger")
        now = 0
        let reminders = ActivityTracker(defaults: defaults, url: url, source: source, systemEvents: false)
        reminders.setCategory(.distracting, for: "app.one")
        reminders.updateReminders { $0.enabled = true; $0.thresholdMinutes = 1; $0.quietHours = false }
        reminders.start()
        for time in [20.0, 40, 60] { now = time; reminders.refresh() }
        precondition(reminders.reminder?.bundleID == "app.one")
        let priorTime = reminders.ledger.days[ActivityLedger.key(base)]?.applications["app.one"]
        reminders.setCategory(.neutral, for: "app.one")
        precondition(reminders.reminder == nil && reminders.ledger.days[ActivityLedger.key(base)]?.applications["app.one"] == priorTime)
        reminders.pause(); reminders.save(wait: true)
        let classified = ActivityTracker(defaults: defaults, url: url, source: source, systemEvents: false)
        precondition(classified.ledger.categories["app.one"] == .neutral)
        precondition(classified.ledger.reminderHistory.lastSent != nil && classified.ledger.reminderSettings.enabled)
        classified.exclude("app.one"); classified.save(wait: true)
        precondition(classified.ledger.categories["app.one"] == nil)
        classified.deleteHistory()
        precondition(classified.ledger.categories.isEmpty && !classified.ledger.reminderSettings.enabled)
        let autoURL = folder.appendingPathComponent("auto.json")
        now = 0
        let automatic = ActivityTracker(defaults: defaults, url: autoURL, source: source, systemEvents: false,
                                        categoryType: { _ in "public.app-category.developer-tools" })
        automatic.start(); now = 20; automatic.refresh()
        precondition(automatic.category(for: "app.one") == .helpful && automatic.ledger.categories.isEmpty)
        automatic.setCategory(.neutral, for: "app.one")
        precondition(automatic.category(for: "app.one") == .neutral, "Manual category takes priority over an automatic suggestion")
        automatic.pause(); automatic.save(wait: true)
        let restoredAuto = ActivityTracker(defaults: defaults, url: autoURL, source: source, systemEvents: false,
                                           categoryType: { _ in "public.app-category.productivity" })
        precondition(restoredAuto.category(for: "app.one") == .neutral)
        restoredAuto.setCategory(.unknown, for: "app.one")
        precondition(restoredAuto.category(for: "app.one") == .helpful, "Reset returns to app-type suggestion")
        restoredAuto.setCategory(.distracting, for: "app.one")
        precondition(restoredAuto.category(for: "app.one") == .distracting)
        restoredAuto.deleteHistory()
        precondition(restoredAuto.automaticCategories.isEmpty)
        let v2 = Data(#"{"version":2,"days":{},"excluded":[]}"#.utf8)
        let upgraded = try JSONDecoder().decode(ActivityLedger.self, from: v2)
        precondition(upgraded.version == 3 && upgraded.dailyLimits.isEmpty && upgraded.limitNotified.isEmpty)
        let limitURL = folder.appendingPathComponent("limits.json")
        var limitLedger = ActivityLedger()
        limitLedger.dailyLimits["app.one"] = 1
        limitLedger.reminderSettings.enabled = true
        limitLedger.reminderSettings.quietHours = false
        limitLedger.days[ActivityLedger.key(base)] = ActivityDay(applications: ["app.one": 59])
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: base)!
        limitLedger.days[ActivityLedger.key(tomorrow)] = ActivityDay(applications: ["app.one": 60])
        try JSONEncoder().encode(limitLedger).write(to: limitURL)
        now = 0
        let limited = ActivityTracker(defaults: defaults, url: limitURL, source: source, systemEvents: false)
        var shielded: [String?] = []
        limited.showLimitShield = { shielded.append($0) }
        limited.start()
        precondition(limited.reminder == nil, "A limit must not fire early")
        now = 1; limited.refresh()
        precondition(limited.reminder?.isDailyLimit == true && limited.reminder?.seconds == 60)
        precondition(limited.blockedAppID == "app.one" && shielded.last! == "app.one")
        limited.updateReminders { $0.enabled = false }
        now = 2; limited.refresh()
        precondition(limited.blockedAppID == "app.one", "Blocking is independent of notification settings")
        limited.updateReminders { $0.enabled = true }
        limited.pause(); limited.save(wait: true)
        precondition(limited.blockedAppID == nil && shielded.last! == nil, "Pause removes the shield")
        let restarted = ActivityTracker(defaults: defaults, url: limitURL, source: source, systemEvents: false)
        restarted.start()
        precondition(restarted.reminder == nil, "Restart must not repeat today's limit")
        precondition(restarted.blockedAppID == "app.one", "An exhausted limit blocks again after restart")
        selectedApp = "app.two"; restarted.refresh()
        precondition(restarted.blockedAppID == nil, "Other applications remain accessible")
        selectedApp = "app.one"; restarted.refresh()
        precondition(restarted.blockedAppID == "app.one", "Returning to the app restores the shield")
        selectedApp = "dev.focuselle.local"; restarted.refresh()
        precondition(restarted.blockedAppID == nil, "Selecting Focuselle removes the cover")
        selectedApp = "app.one"
        precondition(!restarted.isLimited("com.apple.systempreferences", at: base))

        now = 20; restarted.refresh()
        precondition(restarted.reminder == nil)
        now = tomorrow.timeIntervalSince(base); restarted.refresh()
        precondition(restarted.reminder?.isDailyLimit == true, "The next local day gets a new reminder")
        restarted.setDailyLimit(nil, for: "app.one")
        precondition(restarted.ledger.dailyLimits["app.one"] == nil && restarted.reminder == nil && restarted.blockedAppID == nil)
        restarted.setDailyLimit(30, for: "app.one")
        restarted.exclude("app.one")
        precondition(restarted.ledger.dailyLimits["app.one"] == nil)
        precondition(restarted.ledger.limitNotified.values.allSatisfy { !$0.contains("app.one") })
        restarted.pause(); restarted.save(wait: true)

        var budgetAdvisor = DistractionAdvisor()
        var budgetHistory = ReminderHistory()
        var budgetSettings = DistractionSettings()
        budgetSettings.enabled = true
        budgetSettings.quietHours = false
        budgetSettings.snoozedUntil = midnight.addingTimeInterval(100)
        precondition(budgetAdvisor.evaluate(sample(0), categories: [:], settings: budgetSettings,
                                           history: &budgetHistory, calendar: calendar, dailyLimitSeconds: 60) == nil)
        budgetSettings.snoozedUntil = nil
        budgetSettings.quietHours = true
        precondition(budgetAdvisor.evaluate(sample(0), categories: [:], settings: budgetSettings,
                                           history: &budgetHistory, calendar: calendar, dailyLimitSeconds: 60) == nil)
        budgetSettings.quietHours = false
        precondition(budgetAdvisor.evaluate(sample(0), categories: [:], settings: budgetSettings,
                                           history: &budgetHistory, calendar: calendar, dailyLimitSeconds: 60)?.isDailyLimit == true)
        precondition(budgetAdvisor.evaluate(sample(10, "app.two"), categories: [:], settings: budgetSettings,
                                           history: &budgetHistory, calendar: calendar, dailyLimitSeconds: 60) == nil)
        let limitContent = ActivityNotification.content(ActivityReminder(bundleID: "app.one", seconds: 60, isDailyLimit: true), title: "Focuselle", body: "Limit")
        precondition(limitContent.categoryIdentifier == ActivityNotification.limitCategory)
        print("Daily limits passed: exact threshold, restart, next local day, removal, exclusions, quiet hours, snooze and shared cooldown")
        let preferenceSuite = "dev.focuselle.preference-test." + UUID().uuidString
        let preferences = UserDefaults(suiteName: preferenceSuite)!
        defer { preferences.removePersistentDomain(forName: preferenceSuite) }
        let preferenceURL = folder.appendingPathComponent("preferences.json")
        let firstLaunch = ActivityTracker(defaults: preferences, url: preferenceURL, source: source, systemEvents: false)
        precondition(firstLaunch.trackingChoice == nil && !firstLaunch.enabled)
        firstLaunch.setTrackingEnabled(false)
        let declined = ActivityTracker(defaults: preferences, url: preferenceURL, source: source, systemEvents: false)
        precondition(declined.trackingChoice == false && !declined.enabled, "Declining must suppress future prompts")
        declined.setTrackingEnabled(true)
        declined.shutdown()
        precondition(preferences.bool(forKey: "activityTrackingChoice"), "Quitting must preserve the choice")
        let automaticRestart = ActivityTracker(defaults: preferences, url: preferenceURL, source: source, systemEvents: false)
        precondition(automaticRestart.enabled && automaticRestart.trackingChoice == true)
        automaticRestart.setTrackingEnabled(false)
        let disabledRestart = ActivityTracker(defaults: preferences, url: preferenceURL, source: source, systemEvents: false)
        precondition(!disabledRestart.enabled && disabledRestart.trackingChoice == false)
        preferences.removeObject(forKey: "activityTrackingChoice")
        preferences.set(true, forKey: "activityConsent")
        preferences.set(false, forKey: "activityEnabled")
        let legacy = ActivityTracker(defaults: preferences, url: preferenceURL, source: source, systemEvents: false)
        precondition(legacy.enabled && legacy.trackingChoice == true, "Existing consent migrates to automatic tracking")
        legacy.shutdown()
        print("PASS tracking preference: first prompt, decline, settings enable/disable, shutdown, restart, prior consent")
        let native = ActivityNotification.content(ActivityReminder(bundleID: "app.one", seconds: 60), title: "Focuselle", body: "Reminder")
        precondition(native.categoryIdentifier == ActivityNotification.category)
        precondition(native.title == "Focuselle" && native.body == "Reminder")
        precondition(native.sound == nil && native.attachments.isEmpty, "Use the system banner without sound or a custom rendering")
        precondition(native.userInfo.count == 1 && native.userInfo["bundleID"] as? String == "app.one", "Native actions must target the classified app")
        print("Activity tracking passed: consent → app totals → pause/resume → sleep → persistence → exclusions → delete; midnight, gaps, retention and corrupt file")
        print("Category/reminder scenario passed: classify → enable → threshold → reminder → correct category without losing time → persist → exclude → delete")
    }
}
