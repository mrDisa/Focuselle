import AppKit
import SwiftUI

@main @MainActor struct DailyRetentionTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let calendar = Calendar.current
        let now = calendar.startOfDay(for: .now).addingTimeInterval(12*3600)
        let today = LocalDay.string(now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: now)!
        let item = Pastime(id: "test-english", category: "learn", minutes: 45, energy: 1, resource: "book", name: "Английский", detail: nil)
        let late = ActivityPlan(item: item, day: today, startMinute: 480)
        let next = ActivityPlan(item: item, day: today, startMinute: 780)
        let flexible = ActivityPlan(item: item, day: today, startMinute: nil)
        let prior = ActivityPlan(item: item, day: LocalDay.string(yesterday), startMinute: nil)
        var book = DayBook()
        book.activityPlans = [late, flexible, next, prior]
        precondition(DailyMenuPlan.next(in: book, now: now) == next)
        let moved = DailyMenuPlan.tomorrow(next, in: book, now: now)!
        precondition(moved.day == LocalDay.string(tomorrow) && moved.id == next.id && moved.startMinute == next.startMinute)
        let edited = book.editingFuturePlan(moved, replacing: next, dayLimit: 1440, now: now)!
        precondition(CalendarMoveUndo(original: next, moved: moved).restoring(in: edited, now: now)?.activityPlans == book.activityPlans)
        var conflict = book
        conflict.activityPlans!.append(ActivityPlan(item: item, day: LocalDay.string(tomorrow), startMinute: 780))
        precondition(DailyMenuPlan.tomorrow(next, in: conflict, now: now) == nil)
        precondition(DailyMenuPlan.tomorrow(late, in: book, now: now) == nil)
        book.history = [
            DayEntry(item: item, start: now.addingTimeInterval(-3600), end: now.addingTimeInterval(-1800)),
            DayEntry(item: item, start: now.addingTimeInterval(-3000), end: now.addingTimeInterval(-1200)),
            DayEntry(item: item, start: now.addingTimeInterval(-900), end: now.addingTimeInterval(-900), loggedMinutes: 10),
            DayEntry(item: item, start: calendar.startOfDay(for: now).addingTimeInterval(-600), end: calendar.startOfDay(for: now).addingTimeInterval(600)),
            DayEntry(item: item, start: lastWeek.addingTimeInterval(-3600), end: lastWeek)
        ]
        let data = DailyRecap(book: book, sessions: [], activity: [], date: now, now: now)
        precondition(data.summary.measured == 3000 && data.summary.manual == 600 && data.summary.overlap == 1200)
        precondition(data.summary.planned == 135 && data.summary.assumed == 1 && data.summary.counted == 1)
        precondition(data.recent.count == 7 && data.recent.last!.measured == 3000 && data.sameDayLastWeek == 3600)
        let past = DailyRecap(book: book, sessions: [], activity: [], date: yesterday, now: now)
        precondition(past.summary.measured == 600 && past.summary.manual == 0 && past.summary.assumed == 1)
        precondition(DailyRecap(book: DayBook(), sessions: [], activity: [], date: now, now: now).sameDayLastWeek == nil)
        print("PASS next, exact tomorrow move, conflict, stale/elapsed, undo; dated measured/assumed/manual and cross-midnight")

        let suite = "focuselle.daily-retention." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let out = root.appendingPathComponent(".build/daily-retention-previews")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let tracker = ActivityTracker(defaults: defaults, url: temp.appendingPathComponent("usage.json"),
            source: { ActivitySample(date: now, uptime: 0, status: "unknown", bundleID: nil) }, systemEvents: false)
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("guest.sqlite"),
            resourceBundle: Bundle(url: root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration: nil, supabaseProject: nil, activityTracker: tracker, allowBrowserHostInstallation: false)
        state.finishAccountAuth(initial: true); state.closeOnboarding(); state.language = "ru"
        let goal = PersonalGoal(title: "Выучить английский")
        precondition(state.saveGoal(goal))
        book.history[0].goalID = goal.id
        book.own = [item]
        state.day = book
        let captureNow = Date()
        let latestMinute = PlannerCalendarGeometry.earliestManualMinute(date: captureNow, now: captureNow) ?? 1440
        if let gap = PlannerCalendarGeometry.manualGaps(state.day, date: captureNow, now: captureNow)
            .first(where: { $0.count >= 45 && $0.lowerBound >= latestMinute }) {
            var upcoming = item; upcoming.name = "Монтаж портфолио"
            state.day.activityPlans?.append(ActivityPlan(item: upcoming, day: LocalDay.string(captureNow), startMinute: gap.lowerBound + min(5, gap.count-45)))
        }
        let captured = CalendarQuickPlan.makeUntimed(name: "Разобрать новые слова", selectedID: nil, duration: 25,
            date: captureNow, book: state.day, items: state.pastimes, now: captureNow, title: state.title)!
        let workspace = state.proWorkspaceGeneration
        precondition(state.commitCalendarEdit(captured.book, workspace: workspace))
        precondition(state.day.plans(on: captureNow).contains { $0.id == captured.plan.id && $0.startMinute == nil })
        precondition(!state.commitCalendarEdit(captured.book, workspace: UUID()))
        let presentation = DailyMenuPresentation()
        presentation.beginCapture(now: captureNow)
        precondition(presentation.captureDate != nil && presentation.captureUntimed)
        presentation.beginCapture(now: captureNow, untimed: false)
        precondition(presentation.captureUntimed, "Reopen must not reset an existing capture")
        presentation.closeCapture(); presentation.beginCapture(now: captureNow, untimed: false)
        precondition(!presentation.captureUntimed)
        presentation.closeCapture()
        precondition(state.quickCaptureShortcutEnabled)
        state.quickCaptureShortcutEnabled = false
        precondition(defaults.object(forKey: "quickCaptureShortcutEnabled") as? Bool == false)
        state.quickCaptureShortcutEnabled = true
        for dark in [false, true] {
            state.theme = dark ? .dark : .light
            let palette = FocusPalette(phase: .focus, dark: dark, style: .focuselle)
            let tag = dark ? "dark" : "light"
            try await render(DailyRecapPanel(state: state, date: now, now: now, palette: palette).frame(width: 350),
                             dark: dark, path: out.appendingPathComponent("recap-" + tag + ".png"))
            try await render(TodaySummaryView(state: state, palette: palette, now: now, agenda: DayAgenda(state.day, date: now, now: now), embedded: true).frame(width: 510),
                             dark: dark, path: out.appendingPathComponent("summary-" + tag + ".png"))
            try await render(TodaySummarySheet(state: state, palette: palette, close: {}).frame(width: 550, height: 600).background(palette.panel),
                             dark: dark, path: out.appendingPathComponent("sheet-" + tag + ".png"))
            let menu = DailyMenuPresentation()
            menu.hotKeyAvailable = true
            try await render(MenuContent(state: state, dailyMenu: menu, showMain: {}), dark: dark,
                             path: out.appendingPathComponent("menu-" + tag + ".png"))
            menu.beginCapture(now: captureNow)
            try await render(MenuContent(state: state, dailyMenu: menu, showMain: {}), dark: dark,
                             path: out.appendingPathComponent("capture-" + tag + ".png"))
        }
        // Register/unregister only the exact shortcut, without sending keys or
        // asking for Accessibility. A collision must leave the app usable.
        let hotkey = DailyCaptureHotKey {}
        hotkey.start()
        print(hotkey.registered ? "PASS global hotkey registered" : "INFO global shortcut already reserved; fallback menu remains available")
        hotkey.stop()
        precondition(!hotkey.registered)
        print("PASS isolated native capture, scope safety, summary and menu previews")
    }

    static func render<V: View>(_ view: V, dark: Bool, path: URL) async throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light)
            .fixedSize(horizontal: false, vertical: true))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(210))
        guard host.bounds.width > 0, host.bounds.height > 0,
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: path)
        window.orderOut(nil)
    }
}
