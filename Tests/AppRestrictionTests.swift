import Foundation

@main
struct AppRestrictionTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }
    static func main() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
        let app = "test.app", other = "test.other"
        let morning = date("2026-12-03T14:00:00Z") // 09:00 local
        let night = date("2026-12-03T23:00:00Z") // 18:00 local
        let nextMorning = date("2026-12-04T14:00:00Z")
        let window = AppAllowedWindow(startMinute: 540, endMinute: 1080)
        check(window.contains(morning, calendar: calendar), "Opening is inclusive")
        check(!window.contains(night, calendar: calendar), "Closing is exclusive")
        check(window.nextAllowedDate(onOrAfter: night, calendar: calendar) == nextMorning, "Next opening uses local day")
        let overnight = AppAllowedWindow(startMinute: 1320, endMinute: 120)
        check(overnight.contains(date("2026-12-04T06:59:59Z"), calendar: calendar), "Overnight includes early morning")
        check(!overnight.contains(date("2026-12-04T07:00:00Z"), calendar: calendar), "Overnight closing is exclusive")
        let invalid = AppAllowedWindow(startMinute: 0, endMinute: 0)
        check(!invalid.contains(morning, calendar: calendar) && invalid.nextAllowedDate(onOrAfter: morning, calendar: calendar) == nil, "Invalid windows cannot turn into all-day permission")
        var ledger = ActivityLedger()
        ledger.allowedWindows[app] = window
        func nextCheck(_ time: Date, status: String = "active") -> Date? {
            let sample = ActivitySample(date: time, uptime: 0, status: status, bundleID: app)
            let decision = ledger.restrictionState(for: app, at: time, calendar: calendar)
            return ledger.nextRestrictionCheck(for: sample, decision: decision, calendar: calendar)
        }
        check(ledger.restrictionState(for: app, at: morning, calendar: calendar).reason == .available, "Inside allowed window")
        check(nextCheck(night.addingTimeInterval(-2)) == night, "Window closing shortens the next poll")
        check(nextCheck(morning.addingTimeInterval(-2)) == morning, "Window opening shortens the next poll")
        check(ledger.restrictionState(for: app, at: night, calendar: calendar) == .init(reason: .outsideWindow, until: nextMorning), "Schedule blocks with exact next opening")
        ledger.dailyLimits[app] = 10
        ledger.days[ActivityLedger.key(morning, calendar: calendar)] = ActivityDay(applications: [app: 599])
        check(!ledger.restrictionState(for: app, at: morning, calendar: calendar).isBlocked, "Budget just below boundary")
        check(nextCheck(morning) == morning.addingTimeInterval(1), "Use the remaining second of active budget")
        check(nextCheck(morning, status: "idle") == nil, "Idle time does not consume a daily budget")
        check(nextCheck(night.addingTimeInterval(-0.5)) == night, "The earlier window boundary wins")
        ledger.days[ActivityLedger.key(morning, calendar: calendar)]?.applications[app] = 600
        check(ledger.restrictionState(for: app, at: morning, calendar: calendar) == .init(reason: .dailyLimit, until: nextMorning), "Budget resets into next allowed window, not blocked midnight")
        check(ledger.restrictionState(for: app, at: night, calendar: calendar).reason == .dailyLimit, "Budget reason wins when both rules block")
        let expiry = night.addingTimeInterval(600)
        ledger.restrictionExceptions[app] = expiry
        check(nextCheck(night) == expiry, "An exception schedules its original expiry")
        check(ledger.restrictionState(for: app, at: night, calendar: calendar) == .init(reason: .temporaryException, until: expiry), "Exception overrides both restrictions")
        check(ledger.restrictionState(for: app, at: expiry, calendar: calendar).isBlocked, "Exception expires at exact boundary")
        ledger.allowedWindows[other] = window
        check(ledger.restrictionState(for: other, at: night, calendar: calendar).isBlocked, "Exception does not affect another app")
        ledger.restrictionsPausedUntil = expiry.addingTimeInterval(60)
        check(nextCheck(night) == expiry.addingTimeInterval(60), "Global pause takes precedence for polling")
        check(ledger.restrictionState(for: app, at: night, calendar: calendar).reason == .paused, "Emergency global pause takes priority")
        check(ledger.restrictionState(for: other, at: expiry.addingTimeInterval(60), calendar: calendar).isBlocked, "Pause ends at exact boundary")
        let restored = try JSONDecoder().decode(ActivityLedger.self, from: JSONEncoder().encode(ledger))
        check(restored.restrictionState(for: app, at: night, calendar: calendar) == ledger.restrictionState(for: app, at: night, calendar: calendar), "Exception and pause survive restart")
        check(restored.days[ActivityLedger.key(morning, calendar: calendar)]?.applications[app] == 600, "Exception never erases daily usage")
        ledger.retainRecentDays(now: expiry.addingTimeInterval(60), calendar: calendar)
        check(ledger.restrictionExceptions.isEmpty && ledger.restrictionsPausedUntil == nil, "Expired exceptions and pause are pruned")
        ledger.restrictionExceptions[app] = expiry
        ledger.exclude(app)
        check(ledger.restrictionExceptions[app] == nil && ledger.allowedWindows[app] == nil && ledger.dailyLimits[app] == nil, "Exclusion deletes all app restriction data")
        for version in 1...3 {
            let old = Data("{\"version\":\(version),\"days\":{},\"excluded\":[],\"allowedWindows\":{\"test.app\":{\"startMinute\":540,\"endMinute\":1080}}}".utf8)
            let migrated = try JSONDecoder().decode(ActivityLedger.self, from: old)
            check(migrated.version == 4 && migrated.restrictionExceptions.isEmpty && migrated.allowedWindows[app] == window, "v\(version) migration retains existing schedule")
        }
        do {
            _ = try JSONDecoder().decode(ActivityLedger.self, from: Data("{\"version\":999}".utf8))
            preconditionFailure("Unknown future versions must be rejected")
        } catch { }
        // A syntactically valid corrupt tracking file must fail decoding before
        // numeric UI conversions, never become a freshly reset ledger.
        for malformed in [
            ActivityDay(applications:[app:1e100]), ActivityDay(applications:[app:-1]),
            ActivityDay(idle:-1), ActivityDay(unknown:1e100), ActivityDay(switches:Int.max)
        ] {
            var corrupt=ActivityLedger();corrupt.days["2026-11-01"]=malformed
            let raw=try JSONEncoder().encode(corrupt)
            do {_ = try JSONDecoder().decode(ActivityLedger.self,from:raw);preconditionFailure("Unsafe activity history accepted")} catch is CocoaError {}
        }
        var dstHistory=ActivityLedger();dstHistory.days["2026-11-01"]=ActivityDay(applications:[app:90_000],unknown:100_000,switches:25)
        let validHistory=try JSONDecoder().decode(ActivityLedger.self,from:JSONEncoder().encode(dstHistory))
        check(validHistory.days["2026-11-01"]?.applications[app]==90_000,"DST and long unknown gaps preserved")
        var malformedReminder=ActivityLedger();malformedReminder.reminderSettings.quietStart=Int.max
        do {_ = try JSONDecoder().decode(ActivityLedger.self,from:JSONEncoder().encode(malformedReminder));preconditionFailure("Invalid reminder accepted")} catch is CocoaError {}
        // Spring forward: nonexistent opening resolves to the first permitted instant.
        let spring = AppAllowedWindow(startMinute: 150, endMinute: 240)
        check(spring.nextAllowedDate(onOrAfter: date("2026-03-08T06:00:00Z"), calendar: calendar) == date("2026-03-08T07:00:00Z"), "Skipped opening uses 03:00")
        let skipped = AppAllowedWindow(startMinute: 150, endMinute: 165)
        check(skipped.nextAllowedDate(onOrAfter: date("2026-03-08T06:00:00Z"), calendar: calendar) == date("2026-03-09T06:30:00Z"), "Entirely skipped window stays blocked until next day")
        // Fall back: the clock transition can reopen a window before the next nominal start.
        let repeated = AppAllowedWindow(startMinute: 60, endMinute: 90)
        check(repeated.nextAllowedDate(onOrAfter: date("2026-11-01T05:45:00Z"), calendar: calendar) == date("2026-11-01T06:00:00Z"), "Repeated hour reopens at the transition")
        let repeatedLater = AppAllowedWindow(startMinute: 75, endMinute: 90)
        check(repeatedLater.nextAllowedDate(onOrAfter: date("2026-11-01T05:45:00Z"), calendar: calendar) == date("2026-11-01T06:15:00Z"), "Opening inside a repeated hour uses its second occurrence")
        let noSchedule = ActivityLedger()
        check(noSchedule.restrictionState(for: app, at: morning, calendar: calendar).reason == .available, "Absent rules never block")
        print("PASS: app windows, exact boundaries, combined budget end time, per-app exceptions, pause precedence, restart, migrations, cleanup and DST")
    }
}
