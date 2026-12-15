import Foundation

@main
struct TaskTimeTests {
    static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { fatalError(message) }
    }
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("time.sqlite")
        let store = try FocusStore(url: url)
        let now = Date()
        let task = FocusTask(title: "Write API", plannedDay: LocalDay.string(now))
        try store.saveTask(task)
        let goal = PersonalGoal(title: "Development", taskIDs: [task.id])
        try store.saveGoal(goal)
        let controller = try SessionController(store: store)
        try controller.selectTask(task, goal: goal)
        try controller.toggle(now: 0, date: now.addingTimeInterval(-600))
        try controller.pause(now: 600, date: now)
        try controller.reset(now: 600, date: now)
        try store.recordTaskTime(taskID: task.id, totalSeconds: 1800, goal: goal, complete: true, date: now)
        let sessions = try store.sessions()
        try check(store.tasks().first!.isCompleted, "Completing a task saves its state")
        try check(sessions.count == 2 && sessions.reduce(0) { $0 + $1.focusSeconds } == 1800, "Entered total includes existing timer time")
        try check(sessions.first(where: \.isManual)?.focusSeconds == 1200, "Only unrecorded time is added")
        let insights = FocusInsights(sessions: sessions, endingAt: now, count: 1)
        try check(insights.totalSeconds == 1800 && insights.completedCount == 0, "Manual focus is time, not an invented Pomodoro completion")
        try check(GoalProgress(goal: goal, tasks: [task], sessions: sessions, now: now).seconds == 1800, "Time is attributed to the goal once")
        try store.recordTaskTime(taskID: task.id, totalSeconds: 1800, goal: goal, complete: true, date: now)
        try check(store.sessions().count == 2, "Retrying completion must not duplicate time")
        try store.recordTaskTime(taskID: task.id, totalSeconds: 2400, goal: goal, complete: false, date: now)
        try check(store.sessions().reduce(0) { $0 + $1.focusSeconds } == 2400, "Editing replaces the manual adjustment")
        try store.recordTaskTime(taskID: task.id, totalSeconds: 900, goal: goal, complete: false, date: now)
        try check(store.sessions().reduce(0) { $0 + $1.focusSeconds } == 900, "Manual time can be corrected down")
        do { try store.recordTaskTime(taskID: task.id, totalSeconds: 100, goal: goal, complete: false); fatalError("Erased timer time") } catch { }
        try check(store.sessions().reduce(0) { $0 + $1.focusSeconds } == 900, "Invalid edits preserve recorded time")
        let second = FocusTask(title: "Offline task", plannedDay: LocalDay.string(now))
        try store.saveTask(second)
        try store.database.execute("CREATE TRIGGER reject_manual BEFORE INSERT ON sessions BEGIN SELECT RAISE(ABORT, 'test failure'); END")
        do { try store.recordTaskTime(taskID: second.id, totalSeconds: 600, goal: nil, complete: true); fatalError("Accepted failed write") } catch { }
        try check(store.tasks().first { $0.id == second.id }!.isCompleted == false, "Failed time entry must not complete the task")
        try store.database.execute("DROP TRIGGER reject_manual")
        try store.recordTaskTime(taskID: second.id, totalSeconds: 600, goal: nil, complete: true, date: now)
        let reopened = try FocusStore(url: url)
        try check(reopened.tasks().first { $0.id == second.id }!.isCompleted, "Manual completion survives reopen")
        try check(reopened.sessions().filter(\.isManual).count == 2, "Manual records survive reopen")
        var undone = try reopened.tasks().first { $0.id == second.id }!
        undone.isCompleted = false; undone.completedAt = nil; try reopened.saveTask(undone)
        try check(reopened.sessions().filter(\.isManual).count == 2, "Reopening a task keeps the work already recorded")
        print("PASS: task total tops up timer, manual focus/goal attribution, idempotent completion, corrections, atomic failure, reopen and undo")
    }
}
