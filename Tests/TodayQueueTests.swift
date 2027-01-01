import AppKit
import SwiftUI

@MainActor private final class NoUpdates: UpdateBackend {
    let canCheck = false, isBusy = false, automaticallyChecks = false
    func start(_ receive: @escaping (UpdateEvent) -> Void) {}
    func probe() {}
    func present() {}
}

@MainActor private struct NoNotifications: ActivityNotificationClient {
    func access() async -> NotificationAccess {
        NotificationAccess(authorization: .denied, banners: false, notificationCenter: false)
    }
    func request() async throws -> Bool { false }
    func sendTest(id: String, title: String, body: String) async throws {}
    func wasDelivered(id: String) async -> Bool { false }
}

@main @MainActor struct TodayQueueTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/today-queue")
        let suite = "dev.focuselle.test.today." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = output.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let tracker = ActivityTracker(defaults: defaults, url: folder.appendingPathComponent("usage.json"),
            source: { ActivitySample(date: .now, uptime: 0, status: "unknown", bundleID: nil) },
            systemEvents: false, notificationClient: NoNotifications())
        let state = AppState(defaults: defaults, storageURL: folder.appendingPathComponent("guest.sqlite"),
            resourceBundle: Bundle(url: root.appendingPathComponent(".build/TodayQueue.bundle"))!,
            accountConfiguration: nil, supabaseProject: nil, activityTracker: tracker,
            updateController: UpdateController(backend: NoUpdates(), defaults: defaults, automaticallyMonitor: false),
            allowBrowserHostInstallation: false)
        state.finishAccountAuth(initial: true)
        state.closeOnboarding()
        state.language = "ru"
        state.screen = .home
        state.soundEnabled = false
        if CommandLine.arguments.contains("--morning") {
            try await morning(state, output: output)
            return
        }
        let now = Date()
        let today = LocalDay.string(now)
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let item = Pastime(id: "books", category: "work", minutes: 25, energy: 1, resource: "none", name: "Чтение")
        let plan = ActivityPlan(id: "books", item: item, day: today, startMinute: 600)
        let owner = state.proWorkspaceGeneration
        state.day.own = [item]
        state.day.habitIDs = [item.id]
        state.day.activityPlans = [plan]
        precondition(plan.elapsed(at: now) && state.storageReady && !state.dayError)
        precondition(!state.setTodaySkipped(plan, skipped: true, workspace: UUID()))
        precondition(!state.setTodaySkipped(plan, skipped: true, workspace: owner, now: tomorrow))
        var changed = plan
        changed.startMinute = 540
        precondition(!state.setTodaySkipped(changed, skipped: true, workspace: owner))
        precondition(!state.setTodaySkipped(plan, skipped: false, workspace: owner))
        precondition(state.setTodaySkipped(plan, skipped: true, workspace: owner))
        let skipped = state.day.activityPlans!.first!
        precondition(!state.setTodaySkipped(plan, skipped: true, workspace: owner))
        precondition(!state.setTodaySkipped(skipped, skipped: false, workspace: owner, now: tomorrow))
        precondition(!state.setTodaySkipped(skipped, skipped: false, workspace: UUID()))
        precondition(state.day.plans(on: now) == [skipped] && state.day.history.isEmpty)
        precondition(state.setTodaySkipped(skipped, skipped: false, workspace: owner))
        precondition(!state.setTodaySkipped(skipped, skipped: false, workspace: owner))
        var current = plan
        current.startMinute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) - 1
        state.day.activityPlans = [current]
        precondition(!state.setTodaySkipped(current, skipped: true, workspace: owner))
        precondition(state.day.plans(on: now) == [current] && state.day.history.isEmpty)
        print("PASS stale snapshots, workspace mismatch, rollover, current slot and duplicate actions")

        // Build actual recurring instances, then move just the first one.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let preview = CalendarRecurrence.prepare(base: plan, expected: nil, cadence: .weekly,
            count: 2, book: DayBook(), now: yesterday)!
        let repeats = preview.preview.added
        precondition(repeats.count == 2)
        var moved = plan
        moved.day = LocalDay.string(tomorrow)
        var conflict = moved
        conflict.id = "occupied"
        state.day.activityPlans = repeats + [conflict]
        precondition(!state.saveCalendarPlan(moved, replacing: plan, workspace: owner))
        precondition(state.day.activityPlans == repeats + [conflict])
        print("PASS occupied slot keeps both occurrences intact")

        for style in VisualStyle.allCases {
            for dark in [false, true] {
                for compact in [false, true] {
                    let language = compact ? "en" : "ru"
                    // Moving a slot opens Calendar. Each matrix row starts on Today again.
                    state.workspaceModal = nil
                    state.screen = .home
                    state.language = language
                    state.visualStyle = style
                    state.theme = dark ? .dark : .light
                    var localized = repeats
                    if compact {
                        for i in localized.indices { localized[i].item.name = "Reading" }
                    }
                    state.day.own = [localized[0].item]
                    state.day.activityPlans = localized
                    let width: CGFloat = compact ? 390 : 980
                    let height: CGFloat = 800
                    let name = [style.title, language, String(Int(width)), dark ? "dark" : "light"].joined(separator: "-")
                    let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: width, height: height),
                                          styleMask: [.borderless], backing: .buffered, defer: false)
                    let host = NSHostingView(rootView: WorkspaceView(state: state)
                        .environment(\.colorScheme, dark ? .dark : .light).frame(width: width, height: height))
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    window.orderFront(nil)
                    defer { window.orderOut(nil) }

                    // All coordinates are local to this offscreen native workspace.
                    func click(_ x: CGFloat, _ top: CGFloat) async throws {
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: height - top),
                                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
                        }
                        try await Task.sleep(for: .milliseconds(350))
                    }
                    func capture(_ step: String) throws {
                        host.layoutSubtreeIfNeeded()
                        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
                        host.cacheDisplay(in: host.bounds, to: image)
                        try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + "-" + step + ".png"))
                    }

                    try await Task.sleep(for: .milliseconds(400))
                    try capture("collapsed")
                    try await click(180, compact ? 567 : 541)
                    try capture("expanded")
                    try capture("actions")
                    try await click(compact ? 96 : 112, compact ? 611 : 588)
                    try capture("skipped")
                    let agenda = DayAgenda(state.day, date: now, now: now)
                    precondition(agenda.pending.isEmpty && agenda.plans.first?.review?.outcome == .skipped, name + " skip")
                    precondition(state.day.history.isEmpty && state.sessions.isEmpty && state.day.habitDays(since: yesterday).isEmpty)
                    try await click(compact ? 96 : 112, compact ? 611 : 588)
                    precondition(state.day.activityPlans == localized, name + " undo last skip")
                    try await click(compact ? 350 : 925, compact ? 611 : 588)
                    try capture("move")
                    try await click(compact ? 315 : 686, height / 2 - 67)
                    try capture("tomorrow")
                    precondition(state.day.activityPlans == localized, name + " date selection must be a draft")
                    try await click(compact ? 292 : 655, height / 2 + 144)
                    localized[0].day = moved.day
                    precondition(state.day.activityPlans == localized, name + " reschedule one occurrence")
                    precondition(state.day.history.isEmpty && state.sessions.isEmpty)
                    print("PASS", name, "skip, undo last item, move confirmed, sibling and ID preserved")
                }
            }
        }
    }

    static func morning(_ state: AppState, output: URL) async throws {
        precondition(!state.hasPro && !state.hasOpenInterval)
        state.visualStyle = .focuselle
        state.day.activityPlans = []
        state.day.habitIDs = []
        state.day.own = []
        state.day.dayEndMinutes = 23 * 60
        let now = Date()
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let start = parts.hour! * 60 + parts.minute!
        let name = "Разобрать конспект"
        let goal = PersonalGoal(title: "Подготовиться к экзамену")
        let study = Pastime(id: "study", category: "work", minutes: 30, energy: 1, resource: "none", name: name)
        let plans = [45, 90, 150, 210].map {
            ActivityPlan(item: study, day: LocalDay.string(now), startMinute: start + $0)
        }
        for width: CGFloat in [980, 340] {
            for dark in [false, true] {
                state.language = (dark == (width == 340)) ? "ru" : "en"
                state.theme = dark ? .dark : .light
                state.screen = .planner
                let height: CGFloat = 800
                let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: width, height: height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                let host = NSHostingView(rootView: WorkspaceView(state: state)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: width, height: height))
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderFront(nil)
                defer { window.orderOut(nil) }
                func capture(_ suffix: String) async throws {
                    try await Task.sleep(for: .milliseconds(350))
                    host.layoutSubtreeIfNeeded()
                    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let file = "morning-\(Int(width))-\(dark ? "dark" : "light")-\(suffix).png"
                    try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(file))
                }
                try await Task.sleep(for: .milliseconds(400))
                func tap(_ x: CGFloat, _ top: CGFloat) async throws {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: height - top),
                            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
                    }
                    try await Task.sleep(for: .milliseconds(350))
                }
                try await tap(28, 27)
                precondition(state.screen == .home)
                if state.goals.isEmpty {
                    try await capture("empty")
                    precondition(state.saveGoal(goal))
                    state.day.own = [study]
                    state.day.goalAssignments = [study.id: goal.id]
                    state.day.activityPlans = plans
                }
                try await capture("overview")
                if width == 980 && !dark {
                    try await tap(590, 294)
                    try await capture("expanded")
                    try await tap(175, 212)
                    guard let running = state.day.active else { preconditionFailure("Early start failed") }
                    precondition(running.planID == plans[0].id && running.goalID == goal.id)
                    try await capture("running")
                    precondition(state.discardActivity(expectedID: running.id))
                }
                if width == 980 && dark {
                    // Select a real calendar cell, then navigate to its date in Progress.
                    let history = ProfileActivityCalendar(visits: state.profileVisitDays, plans: state.dailyGoalPlans, now: now)
                    let first = history.weeks.suffix(10).first!.first!!
                    try await tap(725, 187)
                    try await capture("contribution-selected")
                    try await tap(925, 124)
                    precondition(state.screen == .activity && state.progressSection == .goals)
                    precondition(state.reportRange.count == 1 && LocalDay.string(state.reportRange.end) == first.id)
                    try await tap(28, 27)
                    precondition(state.screen == .home)
                }
                precondition(state.day.activityPlans == plans && state.day.history.isEmpty && state.sessions.isEmpty)
            }
        }
        print("PASS Free Calendar → Today via sidebar, populated and empty, 340/980, RU/EN, dark/light")
    }
}
