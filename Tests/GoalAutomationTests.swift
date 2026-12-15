import Foundation

@main
struct GoalAutomationTests {
    static func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try value() else { fatalError(message) }
    }
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("auto.sqlite")
        let t = ISO8601DateFormatter().date(from: "2026-12-02T10:00:00Z")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var goal = PersonalGoal(title: "Development", applicationIDs: ["test.editor"])
        let other = PersonalGoal(title: "Reading", applicationIDs: ["test.reader"])
        let store = try FocusStore(url: url)
        try store.saveGoal(goal); try store.saveGoal(other)
        var conflict = other; conflict.applicationIDs = ["test.editor"]
        do { try store.saveGoal(conflict); fatalError("App mapped to two goals") } catch { }
        try check(store.goals() == [goal, other], "Rule conflict must roll back the entire edit")
        func span(_ a: Double, _ b: Double) -> FocusSpan { FocusSpan(start: t.addingTimeInterval(a), end: t.addingTimeInterval(b)) }
        func auto(_ a: Double, _ b: Double, _ id: String? = nil) -> GoalActivitySegment {
            GoalActivitySegment(goalID: id ?? goal.id, bundleID: "test.editor", start: t.addingTimeInterval(a), end: t.addingTimeInterval(b))
        }
        func session(_ id: String, _ goalID: String, _ spans: [FocusSpan]) -> FocusSession {
            FocusSession(id: id, startedAt: t, endedAt: t.addingTimeInterval(30), focusSeconds: 20,
                         status: "interrupted", localDay: "2026-12-02", timeZoneID: "GMT",
                         goalID: goalID, focusSpans: spans)
        }
        let timer = session("timer", goal.id, [span(0, 10), span(20, 30)])
        let progress = GoalProgress(goal: goal, tasks: [], sessions: [timer, timer], activity: [auto(5, 25)], now: t, calendar: cal)
        try check(progress.seconds == 30 && progress.focusSeconds == 20 && progress.automaticSeconds == 20,
                  "Union must exclude pauses, merge overlap, include app work during a timer pause, and deduplicate")
        let explicit = session("other-goal", other.id, [span(10, 20)])
        let a = GoalProgress(goal: goal, tasks: [], sessions: [explicit], activity: [auto(0, 30)], now: t, calendar: cal)
        let b = GoalProgress(goal: other, tasks: [], sessions: [explicit], activity: [], now: t, calendar: cal)
        try check(a.seconds == 20 && b.seconds == 10, "Explicit goal takes priority over another app rule")
        try store.recordGoalActivity(auto(0, 10)); try store.recordGoalActivity(auto(10, 20))
        try check(store.goalActivity().count == 1, "Adjacent samples should coalesce")
        try check(FocusStore(url: url).goalActivity().first?.end == t.addingTimeInterval(20), "Automatic progress persists")
        let controller = try SessionController(store: store)
        try controller.selectGoal(goal)
        try controller.toggle(now: 0, date: t)
        _ = try controller.refresh(now: 10, date: t.addingTimeInterval(10))
        try controller.pause(now: 10, date: t.addingTimeInterval(10))
        try controller.toggle(now: 100, date: t.addingTimeInterval(100))
        try controller.pause(now: 110, date: t.addingTimeInterval(110))
        try controller.reset(now: 110, date: t.addingTimeInterval(110))
        let recorded = try store.sessions().first!
        try check(recorded.goalID == goal.id && recorded.taskID == nil && recorded.focusSeconds == 20, "Goal timer needs no task")
        try check(recorded.focusSpans == [span(0, 10), span(100, 110)], "Paused time must never appear in timer intervals")
        let restored = try SessionController(store: FocusStore(url: url))
        try check(restored.active.goalID == goal.id, "Chosen goal survives reset and reopening")
        try restored.toggle(now: 200, date: t.addingTimeInterval(200))
        try restored.pause(now: 210, date: t.addingTimeInterval(210))
        let resumed = try SessionController(store: FocusStore(url: url))
        try resumed.toggle(now: 1000, date: t.addingTimeInterval(1000))
        try resumed.pause(now: 1010, date: t.addingTimeInterval(1010))
        try resumed.reset(now: 1010, date: t.addingTimeInterval(1010))
        try check(store.sessions().last?.focusSpans == [span(200, 210), span(1000, 1010)], "Restart must not invent downtime")
        goal.applicationIDs = []
        try store.saveGoal(goal)
        try check(store.goalActivity().count == 1, "Changing app rules must not move prior goal history")
        try store.deleteGoalActivity(bundleID: "test.editor")
        try check(store.goalActivity().isEmpty && store.sessions().count == 2, "Deleting activity preserves focus history")
        var ledger = ActivityLedger()
        _ = ledger.advance(ActivitySample(date: t, uptime: 0, status: "active", bundleID: "test.editor"), calendar: cal)
        let earned = ledger.advance(ActivitySample(date: t.addingTimeInterval(10), uptime: 10, status: "idle", bundleID: nil), calendar: cal)
        try check(earned.count == 1 && earned[0].start == t && earned[0].end == t.addingTimeInterval(10), "Only verified app intervals are emitted")
        try check(ledger.advance(ActivitySample(date: t.addingTimeInterval(20), uptime: 20, status: "active", bundleID: "test.editor"), calendar: cal).isEmpty, "Idle does not accrue")
        try check(ledger.advance(ActivitySample(date: t.addingTimeInterval(100), uptime: 100, status: "active", bundleID: "test.editor"), calendar: cal).isEmpty, "Unknown gaps do not accrue")
        let midnight = ISO8601DateFormatter().date(from: "2026-12-02T00:00:00Z")!
        let crossing = GoalActivitySegment(goalID: goal.id, bundleID: "test.editor", start: midnight.addingTimeInterval(-10), end: midnight.addingTimeInterval(10))
        try check(GoalProgress(goal: goal, tasks: [], sessions: [], activity: [crossing], now: t, calendar: cal).seconds == 10, "Activity splits at local midnight")
        // A paused timer from the previous build keeps its earned time, then
        // records exact new intervals so new app tracking cannot count them twice.
        var old = restored.active
        old.id = "legacy-active"; old.startedAt = t; old.localDay = "2026-12-02"
        old.remaining = old.duration - 12; old.focusSpans = nil; old.legacyFocusSeconds = nil
        try store.checkpoint(old)
        let upgraded = try SessionController(store: store)
        try upgraded.toggle(now: 2000, date: t.addingTimeInterval(2000))
        try upgraded.pause(now: 2010, date: t.addingTimeInterval(2010))
        try upgraded.reset(now: 2010, date: t.addingTimeInterval(2010))
        let legacy = try store.sessions().first { $0.id == "legacy-active" }!
        try check(legacy.focusSeconds == 22 && legacy.legacyFocusSeconds == 12 && legacy.focusSpans == [span(2000, 2010)], "Legacy active timer migrates without invented intervals")
        let legacyProgress = GoalProgress(goal: goal, tasks: [], sessions: [legacy], activity: [auto(2000, 2010)], now: t, calendar: cal)
        try check(legacyProgress.seconds == 22, "New activity overlaps only new exact time, not the legacy balance")
        // Recreate a genuine v4 schema and prove that its existing records survive.
        try store.database.execute("DROP TABLE goal_sites")
            try store.database.execute("DROP TABLE goal_day_plans")
            try store.database.execute("DROP TABLE goal_apps")
        try store.database.execute("DROP TABLE goal_activity")
        for column in ["goal_id", "goal_title", "focus_spans", "legacy_seconds"] {
            try store.database.execute("ALTER TABLE sessions DROP COLUMN " + column)
        }
        try store.database.execute("PRAGMA user_version = 4")
        let migrated = try FocusStore(url: url)
        try check(migrated.goals().map(\.title) == [goal.title, other.title] && migrated.sessions().count == 3, "v4→v6 migration preserves goals and sessions")
        print("PASS: automatic app rules, conflict rollback, exact union, priority, pauses/restart, direct goal timer, retention and midnight")
    }
}
