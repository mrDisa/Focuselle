import AppKit
import SwiftUI

@main
struct GoalPreview {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/goal-previews")
        let temporary = output.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suite = "dev.focuselle.goal-preview." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = temporary.appendingPathComponent("preview.sqlite")
        let bundle = Bundle(path: root.appendingPathComponent(".build/Focuselle.app").path)!
        let empty = AppState(defaults: defaults, storageURL: url, resourceBundle: bundle)
        empty.language = "ru"; empty.screen = .home
        try render(WorkspaceView(state: empty, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("empty.png"))
        let now = Date()
        let store = try FocusStore(url: url)
        var first = FocusTask(title: "Разобраться с конкурентностью в Go", plannedDay: LocalDay.string(now))
        first.isCompleted = true; first.completedAt = now
        let second = FocusTask(title: "Написать небольшой HTTP-сервис", plannedDay: LocalDay.string(now))
        try store.saveTask(first); try store.saveTask(second)
        let goal = PersonalGoal(title: "Развиваться в Go", period: .week, targetMinutes: 300, taskIDs: [first.id, second.id], applicationIDs: ["com.apple.dt.Xcode"])
        try store.saveGoal(goal)
        let session = FocusSession(id: "preview", taskID: first.id, taskTitle: first.title,
                                   startedAt: now.addingTimeInterval(-2400), endedAt: now,
                                   focusSeconds: 2400, status: "completed", localDay: LocalDay.string(now), timeZoneID: TimeZone.current.identifier)
        let controller = try SessionController(store: store)
        try store.checkpoint(controller.active, session: session)
        for offset in 1...84 {
            let day = LocalDay.string(Calendar.current.date(byAdding: .day, value: -offset, to: now)!)
            let plan = DailyGoalPlan(day: day, goalID: goal.id, title: goal.title, targetSeconds: 300 * 60 / 7,
                                    seconds: Double((offset * 37) % 120) / 100 * (300 * 60 / 7))
            try store.saveDailyGoalPlans([plan], day: day)
        }
        let state = AppState(defaults: defaults, storageURL: url, resourceBundle: bundle)
        state.language = "ru"; state.screen = .home
        state.browser.selectedID = "com.google.Chrome"
        state.activity.goalAccrual?([ActivityAccrual(bundleID: "com.apple.dt.Xcode", start: now.addingTimeInterval(-3600), end: now.addingTimeInterval(-2700))])
        precondition(state.goalActivity.count == 1, "Configured apps accrue goal time without a timer")
        // The live timer is included while running/paused and not added again after recording.
        precondition(state.screen == .home)
        state.selectPhase(.shortBreak)
        state.startTask(second)
        precondition(state.timer.phase == .focus && state.timer.isRunning && state.screen == .focus,
                     "Inline start selects work and opens Focus")
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        state.toggleTimer()
        precondition(state.currentGoalID == goal.id, "Task start automatically selects its goal")
        precondition(state.goalSessions.count == 2 && state.goalSessions.last!.focusSeconds > 0)
        let paused = state.goalSessions.last!.focusSeconds
        let remaining = state.timer.remaining
        state.startTask(second)
        precondition(state.timer.isRunning && state.timer.remaining == remaining, "Same-task play resumes existing work")
        state.toggleTimer()
        state.resetTimer()
        precondition(state.goalSessions.count == 2 && abs(state.goalSessions.last!.focusSeconds - paused) < 0.1)
        state.screen = .home
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("goals-ru.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 720), to: output.appendingPathComponent("compact.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 400), to: output.appendingPathComponent("minimum.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("dark.png"), dark: true)
        state.screen = .activity
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 900), to: output.appendingPathComponent("review.png"))
        state.screen = .focus
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 400), to: output.appendingPathComponent("focus-minimum.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1000, height: 740), to: output.appendingPathComponent("focus-main.png"))
        try render(AppRestrictionsView(state: state, tracker: state.activity), size: CGSize(width: 520, height: 600), to: output.appendingPathComponent("restrictions.png"))
        state.screen = .home
        try render(TaskEditorView(state: state, task: second), size: CGSize(width: 496, height: 600), to: output.appendingPathComponent("task-editor.png"))
        try render(GoalApplicationPicker(state: state, goalID: goal.id, selection: .constant(goal.applicationIDs)), size: CGSize(width: 376, height: 456), to: output.appendingPathComponent("app-picker.png"))
        try render(GoalEditorView(state: state, goal: goal), size: CGSize(width: 488, height: 630), to: output.appendingPathComponent("editor.png"))
        state.language = "en"
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("goals-en.png"))
        state.selectReportPeriod(.sevenDays)
        state.screen = .activity
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 1000), to: output.appendingPathComponent("review-seven-days.png"))
        state.screen = .home
        precondition(state.reportRange.count == 7 && state.periodTasks.count == 2, "Range persists between Home and Review")
        state.selectReportRange(start: Calendar.current.date(byAdding: .day, value: -5, to: now)!, end: Calendar.current.date(byAdding: .day, value: -2, to: now)!)
        precondition(state.periodTasks.isEmpty && state.periodSessions.isEmpty && state.reportInsights.totalSeconds == 0)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 720), to: output.appendingPathComponent("custom-range.png"))
        state.selectReportPeriod(.today)
        try render(NotificationTestControls(state: state, tracker: state.activity), size: CGSize(width: 340, height: 180), to: output.appendingPathComponent("notification-controls.png"))
        state.screen = .home
        state.activity.exclude("com.apple.dt.Xcode")
        precondition(state.goalActivity.isEmpty && state.sessions.count == 2, "Excluding an app removes its automatic goal time, preserving focus")
        state.startGoal(goal)
        precondition(state.currentTaskTitle == nil && state.currentGoalID == goal.id && state.timer.isRunning, "Goal timer does not require tasks")
        state.toggleTimer()
        state.resetTimer()
        let another = PersonalGoal(title: "Чтение")
        precondition(state.saveGoal(another))
        state.startGoal(goal)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        state.startGoal(another)
        precondition(state.currentGoalID == another.id && state.timer.isRunning && state.currentTaskID == nil,
                     "Switching goal saves previous work and starts the next goal")
        precondition(state.sessions.contains { $0.goalID == goal.id && $0.taskID == nil && $0.focusSeconds > 0 })
        state.selectGoal(goal)
        precondition(state.timer.isRunning && state.currentGoalID == goal.id, "Picker switching continues a running timer")
        state.toggleTimer()
        state.resetTimer()
        state.addTask(title: "Автоматическая привязка")
        let automaticTask = state.tasks.first { $0.title == "Автоматическая привязка" }!
        precondition(state.goals.first { $0.id == goal.id }!.taskIDs.contains(automaticTask.id), "New task inherits the visible goal")
        state.activity.deleteHistory()
        precondition(state.goalActivity.isEmpty && !state.sessions.isEmpty, "Clearing activity keeps Pomodoro sessions")
        state.selectReportPeriod(.today)
        let taskForManual = state.tasks.first { $0.id == automaticTask.id }!
        precondition(state.recordTaskTime(taskForManual, totalMinutes: 30, complete: true) == nil)
        precondition(state.tasks.first { $0.id == taskForManual.id }!.isCompleted && state.taskFocusSeconds(taskForManual) == 1800)
        precondition(state.goalSessions.contains { $0.isManual && $0.taskID == taskForManual.id })
        state.screen = .focus
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1000, height: 950), to: output.appendingPathComponent("focus-manual-time.png"))
        state.screen = .home
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 800), to: output.appendingPathComponent("task-time-compact.png"))
        try render(TaskRows(state: state, inline: true).padding(18), size: CGSize(width: 340, height: 600), to: output.appendingPathComponent("task-time-fields.png"))
        state.addTask(title: "Завершить текущую работу")
        let activeTask = state.tasks.first { $0.title == "Завершить текущую работу" }!
        state.startTask(activeTask)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(state.recordTaskTime(activeTask, totalMinutes: 2, complete: true) == nil)
        precondition(!state.timer.isRunning && abs(state.taskFocusSeconds(activeTask) - 120) < 0.1,
                     "Completing timed work stops it and tops up to the entered total")
        state.selectGoal(nil)
        state.toggleTimer()
        precondition(state.currentGoalID == nil, "Explicit free focus must not pick a sole goal automatically")
        state.toggleTimer(); state.resetTimer()
        var browserGoal = state.goals.first { $0.id == goal.id }!
        browserGoal.applicationIDs = ["com.google.Chrome"]
        precondition(state.saveGoal(browserGoal))
        let siteGoal = PersonalGoal(title: "Документация", siteHosts: ["docs.example.com"])
        precondition(state.saveGoal(siteGoal))
        let sampleEnd = Date()
        let prior = state.goalActivity.count
        state.activity.goalAccrual?([ActivityAccrual(bundleID: "com.google.Chrome", start: sampleEnd.addingTimeInterval(-10), end: sampleEnd, domain: "docs.example.com", domainEnd: sampleEnd.addingTimeInterval(-2))])
        let earned = state.goalActivity.suffix(state.goalActivity.count - prior)
        precondition(earned.count == 2 && abs(earned.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } - 10) < 0.01,
                     "Website priority and expired tail cannot duplicate a browser interval")
        precondition(earned.contains { $0.goalID == siteGoal.id && $0.bundleID.contains("site:") })
        precondition(state.dailyGoalPlans.contains { $0.goalID == goal.id && $0.day == LocalDay.string(Date()) })
        print("PASS: automatic rules, exclusion, direct goal start, live/paused timer, recorded timer deduplication; disposable UI previews: \(output.path)")
    }

    @MainActor static func render<V: View>(_ view: V, size: CGSize, to url: URL, dark: Bool = false) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host; window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        window.orderOut(nil)
    }
}
