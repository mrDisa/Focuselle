import AppKit
import SwiftUI

@main struct EmptyStatePreview {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/empty-state-previews")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-empty-preview-" + UUID().uuidString)
        let suite = "dev.focuselle.empty-preview." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(false, forKey: "activityEnabled")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: temp)
        }
        let bundle = Bundle(path: root.appendingPathComponent(".build/Focuselle.app").path)!
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("fixture.sqlite"),
                             resourceBundle: bundle, accountConfiguration: nil, supabaseProject: nil)
        state.closeOnboarding()
        state.language = "ru"
        state.day.dayEndMinutes = 1440
        precondition(state.storageReady && !state.dayError && state.tasks.isEmpty && state.goals.isEmpty && state.sessions.isEmpty)
        precondition(state.day.plans(on: .now).isEmpty && state.day.history.isEmpty)
        state.screen = .home
        try await render(state, name: "today-empty-dark", size: CGSize(width: 1200, height: 760), dark: true, output: output)
        try await render(state, name: "today-empty-compact", size: CGSize(width: 420, height: 740), output: output)
        state.openTodayPlan()
        precondition(state.screen == .planner && state.plannerCatalogOpen)
        state.plannerCatalogOpen = false
        try await render(state, name: "planner-empty", size: CGSize(width: 930, height: 740), output: output)
        state.plannerDate = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        try await render(state, name: "planner-past-empty", size: CGSize(width: 850, height: 640), dark: true, output: output)
        state.screen = .activity
        for (section, name) in [(ProgressSection.goals, "goals"), (.focus, "focus"), (.activities, "activities"), (.apps, "apps")] {
            state.progressSection = section
            try await render(state, name: "progress-" + name + "-empty", size: CGSize(width: 930, height: 740), dark: section == .goals || section == .apps, output: output)
        }
        // Exercise the underlying first-use actions against disposable data only.
        let goal = PersonalGoal(title: "Учиться каждый день", targetMinutes: 30)
        precondition(state.saveGoal(goal))
        let item = state.catalog.items.first { $0.id == "learn1" } ?? state.catalog.items.first!
        state.day.setHabit(item.id, enabled: true)
        state.plannerDate = .now
        state.addToPlanner(item)
        precondition(state.goals.count == 1 && state.day.habitIDs?.contains(item.id) == true && state.day.plans(on: .now).count == 1)
        precondition(state.recordUnplannedActivity(item, minutes: 5, entryID: UUID().uuidString))
        precondition(state.day.history.count == 1)
        state.screen = .home
        try await render(state, name: "today-first-records", size: CGSize(width: 1200, height: 760), dark: true, output: output)
        print("PASS: empty-state routes rendered; first activity, goal and habit create real records in isolated fixture")
    }

    @MainActor static func render(_ state: AppState, name: String, size: CGSize, dark: Bool = false, output: URL) async throws {
        let host = NSHostingView(rootView: WorkspaceView(state: state, showMini: {})
            .environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds),
              let png = ({ host.cacheDisplay(in: host.bounds, to: bitmap); return bitmap.representation(using: .png, properties: [:]) })()
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: output.appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}
