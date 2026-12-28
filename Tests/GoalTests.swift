import Foundation

@main
struct GoalTests {
    static func expect(_ value: @autoclosure () throws -> Bool, _ message: String = "Goal assertion failed") throws {
        let result = try value()
        precondition(result, message)
    }
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("goals.sqlite")
        let now = ISO8601DateFormatter().date(from: "2026-12-02T10:00:00Z")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let keys: Set<String> = ["2026-11-29", "2026-12-01", "2026-12-02", "2026-12-03"]
        let snapshot = ProfileActivitySummary(visits: keys, plans: [
            DailyGoalPlan(day: "2026-12-02", goalID: "one", title: "One", targetSeconds: 100, seconds: 100),
            DailyGoalPlan(day: "2026-12-02", goalID: "two", title: "Two", targetSeconds: 100, seconds: 40),
            DailyGoalPlan(day: "2026-12-01", goalID: "one", title: "One", targetSeconds: 100, seconds: 100)
        ], now: now, calendar: calendar)
        precondition(snapshot.streak == 2 && snapshot.visitedThisWeek == 3 && snapshot.completed == 1 && snapshot.planned == 2)
        precondition(snapshot.days.count == 7 && snapshot.days.last?.id == "2026-12-02")
        let empty = ProfileActivitySummary(visits: [], plans: [], now: now, calendar: calendar)
        precondition(empty.streak == 0 && empty.visitedThisWeek == 0 && empty.planned == 0)
        let heatmap = ProfileActivityCalendar(visits: keys, plans: [
            DailyGoalPlan(day: "2026-12-02", goalID: "one", title: "One", targetSeconds: 100, seconds: 100),
            DailyGoalPlan(day: "2026-12-02", goalID: "two", title: "Two", targetSeconds: 100, seconds: 40),
            DailyGoalPlan(day: "2026-11-30", goalID: "one", title: "One", targetSeconds: 100, seconds: 100)
        ], now: now, calendar: calendar)
        precondition(heatmap.days.count == 365 && heatmap.weeks.count == 53)
        precondition(heatmap.year == 2026 && heatmap.days.first?.id == "2026-01-01" && heatmap.days.last?.id == "2026-12-31")
        precondition(heatmap.days.first(where: { $0.id == heatmap.todayID })?.strength == 2 && heatmap.todayID == "2026-12-02")
        precondition(heatmap.days.first(where: { $0.id == "2026-11-30" })?.strength == 3)
        precondition(heatmap.days.first(where: { $0.id == "2026-12-01" })?.strength == 1)
        precondition(heatmap.visitCount == 3 && heatmap.completedCount == 2)
        precondition(heatmap.weeks.last![6] == nil && heatmap.days.filter(\.isFuture).allSatisfy { $0.id > "2026-12-02" && $0.strength == 0 && !$0.visited })
        let leapNow = ISO8601DateFormatter().date(from: "2024-01-01T10:00:00Z")!
        let leap = ProfileActivityCalendar(visits: ["2023-12-31", "2024-01-01", "2024-02-29"], plans: [], now: leapNow, calendar: calendar)
        precondition(leap.year == 2024 && leap.days.count == 366 && leap.visitCount == 1 && leap.currentWeek == 0)
        precondition(leap.days.first(where: { $0.id == "2024-02-29" })?.isFuture == true)
        let emptyHeatmap = ProfileActivityCalendar(visits: [], plans: [], now: now, calendar: calendar)
        precondition(emptyHeatmap.days.allSatisfy { $0.strength == 0 })
        var first = FocusTask(title: "Learn Swift", plannedDay: "2026-12-02")
        first.isCompleted = true; first.completedAt = now
        let second = FocusTask(title: "Practice", plannedDay: "2026-12-01")
        var goal = PersonalGoal(title: "Development", taskIDs: [first.id])
        do {
            let store = try FocusStore(url: url)
            try store.saveTask(first); try store.saveTask(second)
            try store.saveGoal(goal)
        }
        let store = try FocusStore(url: url)
        try expect(store.goals() == [goal], "Goals and links survive reopening")
        let entryID = FocusSession.newGoalTimeID()
        let previousDay = now.addingTimeInterval(-86_400)
        let dayKey = LocalDay.string(previousDay)
        try store.saveDailyGoalPlans([DailyGoalPlan(day: dayKey, goalID: goal.id, title: goal.title,
                                                  targetSeconds: 3000, seconds: 600)], day: dayKey)
        try store.recordGoalTime(id: entryID, goalID: goal.id, minutes: 25, date: previousDay, now: now)
        try store.recordGoalTime(id: entryID, goalID: goal.id, minutes: 25, date: previousDay, now: now)
        let reopened = try FocusStore(url: url)
        let added = try reopened.sessions()
        precondition(added.count == 1 && added[0].isManualGoalTime && added[0].taskID == nil)
        let yesterday = GoalProgress(goal: goal, tasks: [], sessions: added, now: previousDay, calendar: calendar)
        precondition(yesterday.seconds == 1500 && yesterday.focusSeconds == 0 && yesterday.manualGoalSeconds == 1500)
        try expect(reopened.dailyGoalPlans().first?.seconds == 2100)
        try expect(reopened.dailyGoalPlans().first?.targetSeconds == 3000)
        try store.recordGoalTime(id: entryID, goalID: goal.id, minutes: 35, date: now, now: now)
        try expect(store.dailyGoalPlans().first(where: { $0.day == dayKey })?.seconds == 600)
        try expect(store.dailyGoalPlans().first(where: { $0.day == LocalDay.string(now) })?.seconds == 2100)
        try store.deleteGoalTime(id: entryID, goalID: goal.id)
        try expect(store.sessions().isEmpty)
        try expect(store.dailyGoalPlans().first(where: { $0.day == LocalDay.string(now) })?.seconds == 0)
        func session(_ id: String, _ task: FocusTask, day: String, seconds: Double) -> FocusSession {
            FocusSession(id: id, taskID: task.id, taskTitle: task.title, startedAt: now,
                         endedAt: now, focusSeconds: seconds, status: "completed", localDay: day, timeZoneID: calendar.timeZone.identifier)
        }
        let today = session("today", first, day: "2026-12-02", seconds: 1500)
        let history = [today, today, session("monday", first, day: "2026-11-30", seconds: 600),
                       session("sunday", first, day: "2026-11-29", seconds: 900),
                       session("other", second, day: "2026-12-02", seconds: 1200)]
        var result = GoalProgress(goal: goal, tasks: [first, second], sessions: history, now: now, calendar: calendar)
        precondition(result.seconds == 1500 && result.completedTasks == 1 && result.totalTasks == 1)
        goal.period = .week
        result = GoalProgress(goal: goal, tasks: [first, second], sessions: history, now: now, calendar: calendar)
        precondition(result.seconds == 2100, "Weeks start Monday, duplicate sessions excluded")
        goal.taskIDs = [second.id]
        try store.saveGoal(goal)
        result = GoalProgress(goal: goal, tasks: [first, second], sessions: history, now: now, calendar: calendar)
        precondition(result.seconds == 1200 && result.completedTasks == 0, "Changing links recalculates history")
        var invalid = goal; invalid.taskIDs = ["missing"]
        do { try store.saveGoal(invalid); fatalError("Invalid link accepted") } catch { }
        try expect(store.goals() == [goal], "Failed updates roll back links and goal")
        invalid = goal; invalid.targetMinutes = 0
        do { try store.saveGoal(invalid); fatalError("Zero target accepted") } catch { }
        try store.saveTask(first, goalIDs: [goal.id])
        try expect(store.goals().first?.taskIDs == [first.id, second.id], "Task editor can link an existing goal")
        var edited = first; edited.title = "Must roll back"
        do { try store.saveTask(edited, goalIDs: ["missing-goal"]); fatalError("Missing goal accepted") } catch { }
        try expect(store.tasks().contains(first), "Task and links roll back together")
        try expect(store.goals().first?.taskIDs == [first.id, second.id])
        try store.saveTask(first, goalIDs: [])
        try expect(store.goals().first?.taskIDs == [second.id], "Unlinking preserves other linked tasks")
        try store.deleteTask(id: second.id)
        try expect(store.goals().first?.taskIDs.isEmpty == true, "Deleted tasks leave no stale links")
        try store.deleteGoal(id: goal.id)
        try expect(store.tasks() == [first], "Deleting a goal preserves tasks")
        try expect(store.goals().isEmpty)
        // One task, same real interval observed passively and by Pomodoro.
        // Passive activity has no task attribution and is not an input to GoalProgress.
        var ledger = ActivityLedger()
        ledger.days["2026-12-02"] = ActivityDay(applications: ["test.editor": 1500])
        let overlapping = PersonalGoal(title: "One interval", taskIDs: [first.id])
        result = GoalProgress(goal: overlapping, tasks: [first], sessions: [today], now: now, calendar: calendar)
        precondition(ledger.days["2026-12-02"]!.applications["test.editor"] == result.seconds && result.seconds == 1500)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        precondition(GoalProgress(goal: overlapping, tasks: [first], sessions: history, now: tomorrow, calendar: calendar).seconds == 0)
        print("PASS: goals persist, links recalculate, Monday weeks, day reset, no double count, atomic rollback, deletion preserves tasks")
    }
}
