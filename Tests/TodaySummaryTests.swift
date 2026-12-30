import AppKit
import SwiftUI

@main @MainActor struct TodaySummaryTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let suite = "focuselle.summary." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.build/today-summary")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("day.sqlite")
        let midnight = Calendar.current.startOfDay(for: .now)
        func at(_ seconds: Int) -> Date { midnight.addingTimeInterval(Double(seconds)) }
        let now = at(14 * 3600)
        let t = 10 * 3600
        do {
            let store = try FocusStore(url: url)
            let clock = try SessionController(store: store)
            try clock.toggle(now: 0, date: at(t))
            try clock.pause(now: 900, date: at(t + 900))
            try clock.toggle(now: 1500, date: at(t + 1500))
            let done = try clock.refresh(now: 2100, date: at(t + 2100))
            precondition(done)
        }
        let tracker = ActivityTracker(defaults: defaults, url: dir.appendingPathComponent("usage.json"),
            source: { ActivitySample(date: now, uptime: 0, status: "unknown", bundleID: nil) }, systemEvents: false)
        let state = AppState(defaults: defaults, storageURL: url, resourceBundle: Bundle(path: FileManager.default.currentDirectoryPath + "/.build/Focuselle.app")!, accountConfiguration: nil, supabaseProject: nil,
                             activityTracker: tracker)
        state.closeOnboarding()
        state.language = "ru"
        precondition(state.sessions.count == 1 && state.sessions[0].focusSpans?.count == 2)
        let initial = TodayTimeSummary(book: state.day, sessions: state.sessions, activity: [], now: now)
        precondition(initial.measured == 1500 && initial.overlap == 0 && initial.manual == 0)
        let work = Pastime(id: "work1", category: "work", minutes: 25, energy: 1, resource: "none", name: "Конспект")
        var read = work
        read.id = "read"; read.name = "Чтение"; read.minutes = 15
        var next = work
        next.id = "next"; next.name = "Разобрать обратную связь по монтажу и выбрать кадры для следующей версии"
        next.minutes = 30
        let key = LocalDay.string(now)
        let plan = ActivityPlan(item: read, day: key, startMinute: 720)
        state.day.activityPlans = [ActivityPlan(item: work, day: key, startMinute: 600, completedAt: at(t + 2100)),
                                   plan, ActivityPlan(item: next, day: key, startMinute: 900)]
        precondition(state.recordPlannedActivity(plan, minutes: 15, now: at(12 * 3600)))
        precondition(!state.recordPlannedActivity(plan, minutes: 15, now: at(12 * 3600)))
        state.day.history.append(DayEntry(item: work, start: at(t + 1800), end: at(t + 2400)))
        let segment = GoalActivitySegment(goalID: "test", bundleID: "test.app", start: at(t), end: at(t + 180))
        let summary = TodayTimeSummary(book: state.day, sessions: state.sessions + state.sessions,
                                       activity: [segment], now: now)
        precondition(summary.measured == 1800 && summary.overlap == 480 && summary.manual == 900)
        precondition(summary.completed == 2 && summary.planned == 70)
        var sample = DayBook()
        sample.history = [DayEntry(item: work, start: at(-500), end: at(40))]
        sample.active = DayEntry(item: work, start: at(50), end: at(100))
        let cross = TodayTimeSummary(book: sample, sessions: [], activity: [], now: at(70))
        precondition(cross.measured == 60)
        let agenda = DayAgenda(state.day, date: now, now: now)
        for dark in [false, true] {
            let palette = FocusPalette(phase: .focus, dark: dark)
            for width in [360, 800] {
                let name = "today-\(width)-" + (dark ? "dark" : "light")
                let view = TodaySummaryView(state: state, palette: palette, now: now, agenda: agenda)
                    .padding(16).background(palette.background)
                let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light)
                    .frame(width: CGFloat(width)).fixedSize(horizontal: false, vertical: true))
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
                window.orderFront(nil)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(200))
                guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
                host.cacheDisplay(in: host.bounds, to: image)
                try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
                // Send only to this offscreen fixture, never the active application.
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 90, y: 51), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                    window.sendEvent(event)
                }
                try await Task.sleep(for: .milliseconds(100))
                precondition(state.screen == .planner && state.highlightedPlanID == agenda.upcoming.first?.id)
                state.highlightedPlanID = nil
                state.screen = .home
                window.orderOut(nil)
            }
        }
        print("PASS Today summary: SQLite reopen, paused focus, overlaps, manual, active and midnight, calendar click, both widths and themes")
    }
}
