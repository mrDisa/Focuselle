import Foundation

@main
struct DistractionAdvisorTests {
    static func main() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        func sample(_ seconds: Double, _ id: String? = "app.one", status: String = "active", date: Date? = nil) -> ActivitySample {
            ActivitySample(date: date ?? base.addingTimeInterval(seconds), uptime: seconds, status: status, bundleID: id)
        }
        var settings = DistractionSettings()
        settings.enabled = true; settings.thresholdMinutes = 1; settings.quietHours = false
        var history = ReminderHistory()
        var engine = DistractionAdvisor()
        let categories: [String: ActivityCategory] = ["app.one": .distracting, "app.two": .distracting]
        func check(_ time: Double, _ id: String = "app.one", status: String = "active") -> ActivityReminder? {
            engine.evaluate(sample(time, id, status: status), categories: categories, settings: settings, history: &history, calendar: calendar)
        }
        precondition(check(0) == nil && check(20) == nil && check(40) == nil && check(59) == nil)
        precondition(check(60)?.seconds == 60, "Reminder must fire at the exact threshold")
        precondition(check(80) == nil && history.dailyCounts["2026-12-01"] == 1, "One reminder per uninterrupted visit")
        precondition(check(90, "app.two") == nil)
        for time in [110.0, 130, 150] { precondition(check(time, "app.two") == nil) }
        precondition(history.dailyCounts["2026-12-01"] == 1, "Cooldown is shared across apps")
        let restored = try JSONDecoder().decode(ReminderHistory.self, from: JSONEncoder().encode(history))
        history = restored; engine.reset()
        for time in stride(from: 160.0, through: 220, by: 20) { precondition(check(time) == nil) }
        precondition(history.dailyCounts["2026-12-01"] == 1, "Restart must retain cooldown")
        engine.reset(); history = ReminderHistory(); settings.dailyMaximum = 1
        for time in [0.0, 20, 40] { precondition(check(time) == nil) }
        precondition(check(60) != nil)
        history.lastSent = nil; engine.reset()
        for time in [100.0, 120, 140, 160] { precondition(check(time) == nil) }
        precondition(history.dailyCounts["2026-12-01"] == 1, "Daily maximum applies even without cooldown")

        for status in ["idle", "unknown", "sleep", "excluded"] {
            engine.reset(); history = ReminderHistory()
            precondition(check(0) == nil && check(20) == nil)
            precondition(check(30, status: status) == nil)
            for time in [40.0, 60, 80] { precondition(check(time) == nil) }
            precondition(check(100) != nil, "Non-active periods must reset continuous use")
        }
        engine.reset(); history = ReminderHistory()
        precondition(check(0) == nil && check(20) == nil && check(500) == nil)
        for time in [520.0, 540] { precondition(check(time) == nil) }
        precondition(check(560) != nil, "Unobserved gap must not count toward threshold")

        for category in [ActivityCategory.unknown, .neutral, .helpful] {
            var local = DistractionAdvisor(); var records = ReminderHistory()
            for time in stride(from: 0.0, through: 120, by: 20) {
                precondition(local.evaluate(sample(time), categories: ["app.one": category], settings: settings, history: &records, calendar: calendar) == nil)
            }
        }
        settings.muted = ["app.one"]; engine.reset(); history = ReminderHistory()
        for time in [0.0, 20, 40, 60] { precondition(check(time) == nil) }
        settings.muted = []; settings.snoozedUntil = base.addingTimeInterval(3600)
        for time in [80.0, 100, 120] { precondition(check(time) == nil) }
        settings.snoozedUntil = nil; settings.quietHours = true; settings.quietStart = 22; settings.quietEnd = 8
        engine.reset(); history = ReminderHistory()
        let night = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23))!
        for time in stride(from: 0.0, through: 120, by: 20) {
            precondition(engine.evaluate(sample(time, date: night.addingTimeInterval(time)), categories: categories, settings: settings, history: &history, calendar: calendar) == nil)
        }
        precondition(history.dailyCounts.isEmpty, "Quiet hours do not consume daily allowance")
        settings.quietHours = false
        engine.reset(); history = ReminderHistory(); history.lastSent = base.addingTimeInterval(3600)
        for time in [0.0, 20, 40, 60] { precondition(check(time) == nil) }
        precondition(history.dailyCounts.isEmpty, "Clock rollback must not bypass cooldown")

        let old = Data("{\"version\":1,\"days\":{\"2026-12-01\":{\"applications\":{\"app.one\":123},\"idle\":5,\"unknown\":2,\"switches\":3}},\"excluded\":[\"private.app\"]}".utf8)
        let migrated = try JSONDecoder().decode(ActivityLedger.self, from: old)
        precondition(migrated.version == 3 && migrated.days["2026-12-01"]?.applications["app.one"] == 123)
        precondition(migrated.excluded.contains("private.app") && migrated.categories.isEmpty && !migrated.reminderSettings.enabled)
        for type in ["productivity", "developer-tools", "education", "business", "graphics-design"] {
            precondition(AppCategorySuggestion.category(bundleID: "work.app", declaredType: "public.app-category." + type) == .helpful)
        }
        for type in [nil, "public.app-category.games", "public.app-category.entertainment", "unsupported"] {
            precondition(AppCategorySuggestion.category(bundleID: "unknown.app", declaredType: type) == .neutral)
        }
        precondition(AppCategorySuggestion.category(bundleID: "com.apple.Safari", declaredType: "public.app-category.productivity") == .neutral)
        precondition(AppCategorySuggestion.category(bundleID: "com.google.Chrome", declaredType: "public.app-category.developer-tools") == .neutral)
        print("Auto categories passed: app-declared work types suggest helpful; missing/ambiguous types and browsers suggest neutral; no automatic distracting labels")
        print("Distraction advisor passed: exact threshold, one per visit, shared cooldown/restart, daily maximum, idle/sleep/gaps, categories, muted apps, snooze, quiet hours, clock rollback and v1 history preservation")
    }
}
