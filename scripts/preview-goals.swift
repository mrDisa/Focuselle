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
        let emptySuite = suite + ".empty"
        let emptyDefaults = UserDefaults(suiteName: emptySuite)!
        defer { emptyDefaults.removePersistentDomain(forName: emptySuite) }
        let empty = AppState(defaults: emptyDefaults, storageURL: temporary.appendingPathComponent("empty.sqlite"), resourceBundle: bundle)
        empty.language = "ru"; empty.screen = .home
        try render(WorkspaceView(state: empty, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("empty.png"))
        empty.openTodayPlan()
        precondition(empty.plannerCatalogOpen && Calendar.current.isDateInToday(empty.plannerDate))
        empty.screen = .home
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
        precondition(LocalDay.date(second.plannedDay).map { LocalDay.string($0) } == second.plannedDay)
        state.selectPhase(.shortBreak)
        state.chooseTask(second, forFocus: true)
        precondition(state.screen == .focus && state.timer.phase == .focus && !state.timer.isRunning)
        precondition(state.currentTaskID == second.id && state.currentGoalID == goal.id)
        state.selectGoal(nil, keepingTask: true)
        precondition(state.currentTaskID == second.id && state.currentGoalID == nil)
        state.selectGoal(goal, keepingTask: true)
        precondition(state.currentTaskID == second.id && state.currentGoalID == goal.id)
        state.toggleTimer()
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        state.screen = .home
        state.chooseTask(first, forFocus: true)
        precondition(state.screen == .home && state.currentTaskID == second.id && state.timer.isRunning)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 900, height: 660),
                   to: output.appendingPathComponent("focus-flow-today.png"), dark: true)
        state.chooseTask(second, forFocus: true)
        precondition(state.screen == .focus && state.timer.isRunning)
        state.toggleTimer()
        precondition(!state.timer.isRunning && state.hasProgress)
        precondition(state.goalSessions.count == 2 && state.goalSessions.last!.focusSeconds > 0)
        let paused = state.goalSessions.last!.focusSeconds
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 400),
                   to: output.appendingPathComponent("focus-flow-paused-compact.png"), dark: true)
        state.finishInterval()
        precondition(!state.hasOpenInterval && state.goalSessions.count == 2)
        precondition(abs((state.lastFinishedFocus?.focusSeconds ?? 0) - paused) < 0.1)
        precondition(state.lastFinishedFocus?.taskID == second.id)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1200, height: 760),
                   to: output.appendingPathComponent("focus-flow-saved.png"))
        state.screen = .home
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("goals-ru.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 720), to: output.appendingPathComponent("compact.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 400), to: output.appendingPathComponent("minimum.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 720), to: output.appendingPathComponent("dark.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1200, height: 760), to: output.appendingPathComponent("today.png"))
        let activity = state.pastimes.first { $0.id == "rest3" }!
        let current = Date()
        state.day.endHour = 24
        let savedDay = state.day
        state.day.activityPlans = ["learn1", "move4", "work3", "social4", "home4"].enumerated().map { index, id in
            let item = state.catalog.items.first { $0.id == id }!
            return ActivityPlan(item: item, day: LocalDay.string(now), startMinute: index < 3 ? (9 + index) * 60 : nil,
                                completedAt: index == 0 ? now : nil)
        }
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 760),
                   to: output.appendingPathComponent("visual-today.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 760),
                   to: output.appendingPathComponent("visual-today-light.png"))
        state.openPlanner()
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1000, height: 800),
                   to: output.appendingPathComponent("visual-planner.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1000, height: 800),
                   to: output.appendingPathComponent("visual-planner-light.png"))
        let normalPlan = state.day
        let nowMinute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        if nowMinute < 1370 {
            state.day.activityPlans = [
                ActivityPlan(item: state.catalog.items.first { $0.id == "social4" }!, day: LocalDay.string(now), startMinute: nowMinute + 20),
                ActivityPlan(item: state.catalog.items.first { $0.id == "home4" }!, day: LocalDay.string(now), startMinute: nil),
                ActivityPlan(item: state.catalog.items.first { $0.id == "learn1" }!, day: LocalDay.string(now), startMinute: nil)
            ]
            state.screen = .home
            try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 710),
                       to: output.appendingPathComponent("day-window.png"), dark: true)
            state.openPlanner()
            try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 710),
                       to: output.appendingPathComponent("schedule-window.png"), dark: true)
            try render(GapPicker(state: state, day: LocalDay.string(now), range: (nowMinute + 1)..<(nowMinute + 20),
                                 listHeight: 300, onSave: { _ in }), size: CGSize(width: 420, height: 440),
                       to: output.appendingPathComponent("gap-picker.png"), dark: true)
            state.day = normalPlan
        }
        let smallPlan = state.day
        var example = DayBook()
        example.endHour = 12
        let morning = Calendar.current.date(bySettingHour: 9, minute: 40, second: 0, of: now)!
        var short = activity
        short.minutes = 15
        var long = activity
        long.minutes = 30
        let call = ActivityPlan(item: long, day: LocalDay.string(now), startMinute: 600)
        let mail = ActivityPlan(item: short, day: call.day, startMinute: nil)
        let read = ActivityPlan(item: long, day: call.day, startMinute: nil)
        example.activityPlans = [call, read, mail]
        let before = DayAgenda(example, date: morning, now: morning)
        precondition(before.freeNow == 20 && before.suggested?.id == mail.id)
        precondition(before.gaps == [580..<600, 630..<720] && before.remaining == 65)
        let partial = DayAgenda(example, date: morning, now: morning.addingTimeInterval(12))
        precondition(partial.schedulable(580..<600) == 581..<600)
        precondition(partial.schedulable(630..<720) == 630..<720)
        let during = DayAgenda(example, date: morning, now: morning.addingTimeInterval(1200))
        precondition(during.current == call && during.freeNow == 0)
        let lateStart = morning.addingTimeInterval(1530)
        var lateBook = example
        var shortened = long
        shortened.minutes = 25
        precondition(lateBook.beginTodayChoice(shortened, now: lateStart, planID: call.id, alignToMinute: true))
        precondition(lateBook.active?.end == morning.addingTimeInterval(3000))
        lateBook.finish(morning.addingTimeInterval(3010))
        precondition(lateBook.history.last?.duration == 1470 && lateBook.history.last?.planID == call.id)
        precondition(DayAgenda(example, date: morning, now: morning.addingTimeInterval(1)).freeNow == 19)
        let after = DayAgenda(example, date: morning, now: morning.addingTimeInterval(3000))
        precondition(after.missed == [call] && after.suggested == read)
        example.endMinute = 0
        example.endHour = 11
        let overloaded = DayAgenda(example, date: morning, now: morning.addingTimeInterval(3000))
        precondition(overloaded.remaining == -45)
        var filled = mail
        filled.startMinute = before.gaps[0].lowerBound
        precondition(example.savePlan(filled) && example.plans(on: morning).count == 3)
        precondition(example.recordPlan(filled.id, minutes: 5, goalID: nil, now: morning))
        let finished = DayAgenda(example, date: morning, now: morning)
        precondition(finished.freeNow == 20 && finished.suggested == nil)
        let denseItems = state.catalog.items.prefix(24)
        state.day.activityPlans = denseItems.enumerated().map { index, item in
            var copy = item
            if index == 1 { copy.minutes = 1 }
            return ActivityPlan(item: copy, day: LocalDay.string(now), startMinute: nil,
                                completedAt: index < 2 ? now : nil)
        }
        state.day.history = state.catalog.items.suffix(3).map {
            DayEntry(item: $0, start: now.addingTimeInterval(-87000), end: now.addingTimeInterval(-86400))
        }
        state.highlightedPlanID = state.day.activityPlans?.last?.id
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 760),
                   to: output.appendingPathComponent("dense-planner.png"), dark: true)
        state.highlightedPlanID = nil
        state.language = "en"
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 780, height: 640),
                   to: output.appendingPathComponent("dense-planner-en.png"))
        state.language = "ru"
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 540),
                   to: output.appendingPathComponent("dense-planner-narrow.png"))
        state.screen = .home
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 760),
                   to: output.appendingPathComponent("dense-today.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 780),
                   to: output.appendingPathComponent("dense-today-narrow.png"))
        state.day = smallPlan
        state.screen = .focus
        let savedTimer = state.timer
        let savedFace = state.timerFace
        state.timer = FocusTimer(phase: .focus, duration: 1500, remaining: 982)
        for face in TimerFace.allCases {
            state.timerFace = face
            try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 680),
                       to: output.appendingPathComponent("visual-\(face).png"), dark: true)
        }
        state.timerFace = .scale
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 680),
                   to: output.appendingPathComponent("visual-scale-light.png"))
        state.timerFace = savedFace
        state.timer = savedTimer
        state.screen = .home
        state.day = savedDay
        state.day.setWindow(60, now: current)
        let migratedID = "legacy-task-" + second.id
        let migrated = state.day.plans(on: now)
        precondition(migrated.contains { $0.id == migratedID && $0.startMinute == nil })
        precondition(migrated.contains { $0.id == "legacy-task-" + first.id && $0.completedAt != nil })
        precondition(state.day.goalAssignments?[migratedID] == goal.id)
        var plannerFixture = state.day
        plannerFixture.migratePlanner(tasks: [first, second], goals: [goal])
        precondition(plannerFixture.plans(on: now).count == migrated.count)
        let timed = ActivityPlan(item: activity, day: LocalDay.string(now), startMinute: 10 * 60)
        let overlap = ActivityPlan(item: activity, day: timed.day, startMinute: 10 * 60 + 1)
        let nextSlot = ActivityPlan(item: activity, day: timed.day, startMinute: 10 * 60 + activity.minutes)
        precondition(plannerFixture.savePlan(timed) && !plannerFixture.savePlan(overlap) && plannerFixture.savePlan(nextSlot))
        precondition(plannerFixture.availableStart(on: now, minutes: 25, after: 9 * 60) == 9 * 60)
        precondition(plannerFixture.availableStart(on: now, minutes: 25, after: 10 * 60) == 10 * 60 + 2 * activity.minutes)
        precondition(plannerFixture.availableStart(on: now, minutes: 25, after: 1430) == nil)
        let roundedTrip = try JSONDecoder().decode(DayBook.self, from: JSONEncoder().encode(plannerFixture))
        precondition(roundedTrip.plans(on: now).contains(timed))
        state.day = roundedTrip
        let shortActivity = state.pastimes.first { $0.id == "rest1" }!
        let destination = Calendar.current.date(byAdding: .day, value: 3, to: now)!
        state.plannerDate = destination
        state.openPlanner(catalog: true)
        precondition(state.screen == .planner && state.plannerCatalogOpen)
        let focusRequest = state.catalogFocusRequest
        state.addToPlanner(shortActivity)
        precondition(state.plannerCatalogOpen)
        state.addToPlanner(shortActivity)
        let additions = state.day.plans(on: destination).filter { $0.item.id == shortActivity.id }
        precondition(additions.count == 1 && additions[0].startMinute == nil)
        precondition(state.highlightedPlanID == additions[0].id && state.plannerCatalogOpen)
        let secondActivity = state.pastimes.first { $0.id == "rest2" }!
        state.addToPlanner(secondActivity)
        let batch = state.day.plans(on: destination)
        precondition(batch.count == 2 && batch.contains(additions[0]))
        precondition(batch.contains { $0.item.id == secondActivity.id && $0.id == state.highlightedPlanID })
        precondition(state.plannerCatalogOpen && state.plannerDate == destination && state.catalogFocusRequest == focusRequest)
        precondition(state.day.plans(on: now) == roundedTrip.plans(on: now))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 936, height: 740),
                   to: output.appendingPathComponent("merged-planner.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 380, height: 670),
                   to: output.appendingPathComponent("batch-compact.png"), dark: false)
        state.openTodayPlan()
        precondition(Calendar.current.isDateInToday(state.plannerDate) && !state.plannerCatalogOpen && state.highlightedPlanID == nil)
        state.screen = .home
        state.day = roundedTrip
        let testTime = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: current)!
        precondition(state.day.todayChoices([activity], now: testTime).isEmpty)
        var quickBook = DayBook()
        let quickPlan = ActivityPlan(item: shortActivity, day: LocalDay.string(now), startMinute: nil)
        precondition(quickBook.savePlan(quickPlan))
        precondition(quickBook.todayChoices([activity, shortActivity], now: testTime).map(\.id) == [activity.id])
        precondition(quickBook.beginTodayChoice(activity, now: testTime))
        quickBook.finish(testTime.addingTimeInterval(60))
        precondition(quickBook.history.last?.planID == nil && quickBook.plans(on: testTime) == [quickPlan])
        precondition(quickBook.recordPlan(quickPlan.id, minutes: 5, goalID: nil, now: testTime))
        precondition(quickBook.todayChoices([shortActivity], now: testTime).count == 1)
        let oldHistory = state.day.history
        precondition(state.day.beginTodayChoice(activity, now: testTime, goalID: goal.id, planID: timed.id))
        state.day.finish(testTime.addingTimeInterval(60))
        precondition(state.day.plans(on: now).contains { $0.id == timed.id && $0.completedAt != nil })
        precondition(state.goalProgressSessions.contains { $0.goalID == goal.id && $0.id.hasPrefix("activity-") && $0.focusSeconds == 60 })
        precondition(!state.focusTimelineSessions.contains { $0.id.hasPrefix("activity-") })
        state.day.history = oldHistory
        var manualPlan = ActivityPlan(item: activity, day: LocalDay.string(now), startMinute: nil)
        precondition(state.day.savePlan(manualPlan))
        state.day.goalAssignments = (state.day.goalAssignments ?? [:]).merging([activity.id: goal.id]) { _, new in new }
        precondition(state.recordPlannedActivity(manualPlan, minutes: 17, now: now))
        precondition(!state.recordPlannedActivity(manualPlan, minutes: 17, now: now))
        precondition(state.lastActivityResult?.planID == manualPlan.id && state.lastActivityResult?.duration == 1020)
        precondition(state.day.history.last?.duration == 1020 && state.day.history.last?.loggedMinutes == 17)
        precondition(state.goalProgressSessions.contains { $0.isRecordedActivityTime && $0.focusSeconds == 1020 && $0.goalID == goal.id })
        precondition(!state.focusTimelineSessions.contains { $0.isRecordedActivityTime })
        let savedBook = try JSONDecoder().decode(DayBook.self, from: JSONEncoder().encode(state.day))
        precondition(savedBook.history.last?.planID == manualPlan.id && savedBook.plans(on: now).contains { $0.id == manualPlan.id && $0.completedAt != nil })
        manualPlan = ActivityPlan(item: activity, day: LocalDay.string(now.addingTimeInterval(86_400)), startMinute: nil)
        precondition(state.day.savePlan(manualPlan) && !state.recordPlannedActivity(manualPlan, minutes: 17, now: now))
        manualPlan.day = LocalDay.string(now)
        manualPlan.startMinute = 11 * 60
        precondition(state.day.savePlan(manualPlan))
        precondition(state.day.plans(on: now).contains(manualPlan))
        precondition(!state.day.plans(on: now.addingTimeInterval(86_400)).contains { $0.id == manualPlan.id })
        state.day.history = oldHistory
        state.lastActivityResult = nil
        var expiredWindow = DayBook()
        expiredWindow.setWindow(15, now: testTime.addingTimeInterval(-3600))
        expiredWindow.queue = [shortActivity, activity]
        let deadline = expiredWindow.deadline
        let filtered = expiredWindow.todayChoices([activity, shortActivity], upTo: 5, now: testTime)
        precondition(filtered.map(\.id) == [shortActivity.id])
        precondition(expiredWindow.deadline == deadline && expiredWindow.queue.count == 2)
        precondition(expiredWindow.beginTodayChoice(shortActivity, now: testTime))
        precondition(expiredWindow.active?.item.id == shortActivity.id && expiredWindow.queue == [activity])
        precondition(!expiredWindow.beginTodayChoice(activity, now: testTime))
        expiredWindow.finish(testTime.addingTimeInterval(60))
        precondition(expiredWindow.history.last?.item == shortActivity && expiredWindow.active == nil)
        let lastMonth = testTime.addingTimeInterval(-32 * 86_400)
        expiredWindow.history += [
            DayEntry(item: activity, start: lastMonth, end: lastMonth.addingTimeInterval(60)),
            DayEntry(item: activity, start: testTime, end: testTime.addingTimeInterval(30)),
            DayEntry(item: shortActivity, start: testTime, end: testTime.addingTimeInterval(40))
        ]
        let recent = expiredWindow.recentActivities([activity, shortActivity], now: testTime.addingTimeInterval(120))
        precondition(recent.map(\.id) == [shortActivity.id, activity.id])
        expiredWindow.hidden.insert(shortActivity.id)
        precondition(expiredWindow.recentActivities([activity, shortActivity], now: testTime.addingTimeInterval(120)) == [activity])
        let savedDeadline = expiredWindow.deadline
        let afterSession = testTime.addingTimeInterval(120)
        precondition(expiredWindow.addToTodayQueue(shortActivity, now: afterSession))
        precondition(!expiredWindow.addToTodayQueue(shortActivity, now: afterSession))
        precondition(expiredWindow.deadline == savedDeadline && expiredWindow.active == nil)
        precondition(expiredWindow.queuedToday(afterSession).map(\.id) == [activity.id, shortActivity.id])
        precondition(expiredWindow.queuedToday(afterSession.addingTimeInterval(86_400)).isEmpty)
        precondition(expiredWindow.todayChoices([activity], now: expiredWindow.dayEnd(testTime)).isEmpty)
        let savedPlans = state.day.activityPlans
        let savedFocusCount = state.focusTimelineSessions.count
        let historyCount = state.day.history.count
        let entryID = UUID().uuidString
        precondition(!state.recordUnplannedActivity(activity, minutes: 0, entryID: entryID))
        precondition(!state.recordUnplannedActivity(activity, minutes: 1441, entryID: entryID))
        precondition(state.recordUnplannedActivity(activity, minutes: 12, entryID: entryID))
        precondition(!state.recordUnplannedActivity(activity, minutes: 12, entryID: entryID))
        precondition(state.day.history.count == historyCount + 1 && state.day.history.last?.planID == nil)
        precondition(state.lastActivityResult?.duration == 720 && state.day.activityPlans == savedPlans)
        precondition(state.focusTimelineSessions.count == savedFocusCount && state.day.active == nil)
        let credits = state.goalProgressSessions.filter { $0.id == "manual-activity-" + entryID }
        precondition(credits.count == 1 && credits[0].goalID == goal.id && credits[0].focusSeconds == 720)
        let savedManual = try JSONDecoder().decode(DayBook.self, from: defaults.data(forKey: "dayBook.v1")!)
        precondition(savedManual.history.last?.id == entryID && savedManual.history.last?.loggedMinutes == 12)
        state.day.history = oldHistory
        state.lastActivityResult = nil
        let beforePicker = state.day
        state.day = DayBook()
        state.day.energy = 0
        state.day.interests = ["art", "rest"]
        state.day.dayEndMinutes = 1440
        state.day.window = 30
        for dark in [false, true] {
            let style = dark ? "dark" : "light"
            for language in ["ru", "en"] {
                state.language = language
                for small in [false, true] {
                    let width = small ? 340 : 520
                    let name = "today-picker-\(language)-\(width)-\(style).png"
                    try render(TodayActivityPicker(state: state, listHeight: small ? 172 : 188),
                               size: CGSize(width: width, height: small ? 400 : 430),
                               to: output.appendingPathComponent(name), dark: dark)
                    try render(PlanLogEditor(state: state, plan: nil),
                               size: CGSize(width: small ? 320 : 400, height: 275),
                               to: output.appendingPathComponent("log-" + name), dark: dark)
                }
            }
        }
        state.language = "ru"
        state.day = beforePicker
        state.day.begin(activity, now: current)
        precondition(state.day.active?.item.id == activity.id)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 756, height: 610),
                   to: output.appendingPathComponent("activity-running.png"), dark: true)
        state.day.finish(current.addingTimeInterval(30))
        precondition(state.day.active == nil && state.day.last == activity && state.day.history.last?.item == activity)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 756, height: 610),
                   to: output.appendingPathComponent("activity-completed.png"), dark: true)
        state.openPlanner(catalog: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 756, height: 610),
                   to: output.appendingPathComponent("activity-library.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 480),
                   to: output.appendingPathComponent("activity-library-compact.png"), dark: true)
        state.day.last = nil
        state.day.queue = state.pastimes.filter { ["rest1", "rest3", "home2"].contains($0.id) }
        state.screen = .home
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1200, height: 760),
                   to: output.appendingPathComponent("day-timeline-dark.png"), dark: true)
        let chartEnd = Date()
        let sampleStart = Calendar.current.startOfDay(for: chartEnd)
        let originalHistory = state.day.history
        let sampleCategories = ["rest", "move", "learn"]
        state.day.history = sampleCategories.enumerated().compactMap { index, category in
            guard let item = state.pastimes.first(where: { $0.category == category }) else { return nil }
            return DayEntry(item: item, start: max(sampleStart, chartEnd.addingTimeInterval(Double(-1800 + 300 * index))),
                            end: max(sampleStart, chartEnd.addingTimeInterval(Double(-120 * index))))
        }
        try render(TodayView(state: state, wide: true, contentHeight: 525).padding(20), size: CGSize(width: 720, height: 525),
                   to: output.appendingPathComponent("today-activity-chart.png"), dark: true)
        state.day.history[0].planID = timed.id
        state.progressSection = .activities
        state.selectReportPeriod(.today)
        state.screen = .activity
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 760),
                   to: output.appendingPathComponent("mixed-progress.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 360, height: 820),
                   to: output.appendingPathComponent("mixed-progress-light.png"), dark: false)
        state.progressSection = nil
        state.screen = .home
        state.day.history = originalHistory
        let beforeSettings = state.day
        state.day.interests = ["rest", "work", "learn", "social"]
        state.day.resources = ["phone", "book", "screen"]
        try render(SettingsView(state: state, initialArea: .routine), size: CGSize(width: 797, height: 712),
                   to: output.appendingPathComponent("profile-dark.png"), dark: true)
        for area in [SettingsView.Area.timer, .tracking, .shortcuts] {
            try render(SettingsView(state: state, initialArea: area), size: CGSize(width: 880, height: 620),
                       to: output.appendingPathComponent("settings-\(area).png"), dark: true)
        }
        try render(SettingsView(state: state, compact: true, initialArea: .routine), size: CGSize(width: 284, height: 460),
                   to: output.appendingPathComponent("profile-compact.png"))
        try render(SettingsView(state: state, compact: true, initialArea: .tracking), size: CGSize(width: 284, height: 900),
                   to: output.appendingPathComponent("tracking-compact.png"), dark: true)
        state.day = beforeSettings
        state.progressSection = .goals
        state.screen = .activity
        let manualGoalEntry = FocusSession.newGoalTimeID()
        precondition(state.recordGoalTime(id: manualGoalEntry, goal: goal, minutes: 25, date: .now) == nil)
        precondition(state.goalSessions.contains { $0.isManualGoalTime && $0.id == manualGoalEntry })
        precondition(!state.focusTimelineSessions.contains { $0.id == manualGoalEntry })
        try render(GoalTimeEditor(state: state, goal: goal), size: CGSize(width: 440, height: 385),
                   to: output.appendingPathComponent("goal-manual-time.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 900, height: 660),
                   to: output.appendingPathComponent("goal-actions-dark.png"), dark: true)
        let manualEntry = state.goalSessions.first { $0.id == manualGoalEntry }!
        precondition(state.deleteGoalTime(manualEntry, for: goal) == nil)
        state.progressSection = nil
        state.screen = .settings
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 500), to: output.appendingPathComponent("settings-compact.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1200, height: 760), to: output.appendingPathComponent("settings.png"))
        state.openPlanner(catalog: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1440, height: 900), to: output.appendingPathComponent("library.png"), dark: true)
        state.openPlanner()
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 756, height: 610),
                   to: output.appendingPathComponent("activity-planner.png"), dark: true)
        try render(ActivityPlanEditor(state: state, date: now, search: "Посмотреть"), size: CGSize(width: 460, height: 416),
                   to: output.appendingPathComponent("activity-planner-search.png"), dark: true)
        try render(ActivityPlanEditor(state: state, date: now, existing: nextSlot), size: CGSize(width: 460, height: 365),
                   to: output.appendingPathComponent("activity-planner-schedule.png"), dark: true)
        try render(ActivityPlanEditor(state: state, date: now, scheduleFirst: true), size: CGSize(width: 340, height: 330),
                   to: output.appendingPathComponent("planner-add-first-light.png"))
        try render(ActivityPlanEditor(state: state, date: now, scheduleFirst: true), size: CGSize(width: 420, height: 330),
                   to: output.appendingPathComponent("planner-add-first-dark.png"), dark: true)
        try render(MiniTimerView(state: state), size: CGSize(width: 220, height: 142),
                   to: output.appendingPathComponent("menu-timer-light.png"))
        try render(MiniTimerView(state: state), size: CGSize(width: 220, height: 142),
                   to: output.appendingPathComponent("menu-timer-dark.png"), dark: true)
        try render(PlanLogEditor(state: state, plan: nextSlot), size: CGSize(width: 400, height: 275),
                   to: output.appendingPathComponent("activity-planner-log.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 480),
                   to: output.appendingPathComponent("activity-planner-narrow.png"))
        state.screen = .activity
        empty.screen = .activity
        empty.progressSection = .focus
        try render(WorkspaceView(state: empty, showMini: {}), size: CGSize(width: 820, height: 610),
                   to: output.appendingPathComponent("progress-empty.png"), dark: true)
        empty.progressSection = .goals
        empty.language = "ru"
        let sparse = PersonalGoal(title: "Практика английского", period: .day, targetMinutes: 60)
        precondition(empty.saveGoal(sparse))
        precondition(empty.recordGoalTime(id: FocusSession.newGoalTimeID(), goal: sparse, minutes: 2, date: now) == nil)
        for width in [340, 800, 1080] {
            try render(WorkspaceView(state: empty, showMini: {}), size: CGSize(width: width, height: 820),
                       to: output.appendingPathComponent("classic-goals-\(width).png"), dark: true)
        }
        let previous = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        state.selectReportRange(start: previous, end: previous)
        try render(GoalTimeEditor(state: state, goal: goal), size: CGSize(width: 440, height: 285),
                   to: output.appendingPathComponent("classic-date-entry.png"), dark: true)
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 980, height: 760),
                   to: output.appendingPathComponent("classic-history.png"), dark: true)
        state.selectReportPeriod(.today)
        state.progressSection = .activities
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 820, height: 610),
                   to: output.appendingPathComponent("progress-activity.png"), dark: true)
        state.progressSection = nil
        state.screen = .activity
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 920, height: 900), to: output.appendingPathComponent("review.png"))
        state.screen = .focus
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 340, height: 400), to: output.appendingPathComponent("focus-minimum.png"))
        try render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 1200, height: 760), to: output.appendingPathComponent("focus-main.png"))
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
        state.finishInterval()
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
        state.finishInterval()
        state.addTask(title: "Автоматическая привязка")
        let automaticTask = state.tasks.first { $0.title == "Автоматическая привязка" }!
        precondition(state.goals.first { $0.id == goal.id }!.taskIDs.contains(automaticTask.id), "New task inherits the visible goal")
        let oldDay = Calendar.current.date(byAdding: .day, value: -7, to: now)!
        state.selectReportRange(start: oldDay, end: oldDay)
        precondition(state.addTask(title: "Без привязки", on: now, linkSuggestedGoal: false))
        let quickTask = state.tasks.first { $0.title == "Без привязки" }!
        precondition(quickTask.plannedDay == LocalDay.string(now))
        precondition(!state.goals.contains { $0.taskIDs.contains(quickTask.id) })
        state.deleteTask(quickTask)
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
        try render(TaskTimeEditor(state: state, task: second), size: CGSize(width: 420, height: 320),
                   to: output.appendingPathComponent("task-time-editor.png"))
        try render(TaskRows(state: state).padding(18), size: CGSize(width: 340, height: 600), to: output.appendingPathComponent("task-time-fields.png"))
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
        state.toggleTimer(); state.finishInterval()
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
