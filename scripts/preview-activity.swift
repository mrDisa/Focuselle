import AppKit
import SwiftUI

@main
struct ActivityPreview {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/activity-previews")
        let temporary = output.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suite = "dev.focuselle.activity-preview." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let bundle = Bundle(path: root.appendingPathComponent(".build/Focuselle.app").path)!
        func state() -> AppState {
            let value = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("preview.sqlite"), resourceBundle: bundle)
            value.language = "ru"; value.screen = .activity
            return value
        }
        try render(state(), size: CGSize(width: 1000, height: 850), to: output.appendingPathComponent("welcome.png"))
        // Synthetic example only, in disposable storage. No real collection is enabled.
        var ledger = ActivityLedger()
        ledger.days[ActivityLedger.key(Date())] = ActivityDay(applications: ["com.apple.Safari": 2640, "com.apple.TextEdit": 1980, "com.apple.finder": 360], idle: 420, unknown: 10, switches: 12)
        ledger.categories = ["com.apple.Safari": .distracting, "com.apple.TextEdit": .helpful, "com.apple.finder": .neutral]
        ledger.reminderSettings.enabled = true
        ledger.dailyLimits = ["com.apple.Safari": 60]
        try JSONEncoder().encode(ledger).write(to: temporary.appendingPathComponent("activity-summary.json"))
        defaults.set(true, forKey: "activityConsent")
        defaults.set(false, forKey: "activityTrackingChoice")
        let summary = state()
        try render(summary, size: CGSize(width: 1000, height: 1250), to: output.appendingPathComponent("summary.png"))
        try render(summary, size: CGSize(width: 400, height: 720), to: output.appendingPathComponent("compact.png"))
        summary.language = "en"
        try render(summary, size: CGSize(width: 1000, height: 1000), to: output.appendingPathComponent("summary-en.png"))
        let large = CGRect(x: 140, y: 120, width: 680, height: 480)
        let small = CGRect(x: 140, y: 120, width: 340, height: 440)
        var frames: [CGWindowID: CGRect] = [1: large]
        var front: String? = "preview.target"
        let shield = ActivityLimitShield(windowFrames: { _ in frames }, frontmostID: { front })
        summary.language = "ru"
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "activity-limit-shield" }),
              let host = window.contentView as? NSHostingView<ActivityLimitShieldView> else {
            throw CocoaError(.fileWriteUnknown)
        }
        precondition(host.rootView.bundleID == "preview.target", "Rendered shield must receive the app ID used for rule explanations and exceptions")
        precondition(window.frame == ActivityLimitShield.contentFrame(frames[1]!) && window.level == .normal && window.canBecomeKey)
        // The summary is paused. Supply synthetic activity so the panel shows a real blocking reason.
        let target = host.rootView.bundleID
        let now = Date()
        var usage = ActivityLedger()
        usage.dailyLimits[target] = 1
        usage.days[ActivityLedger.key(now)] = ActivityDay(applications: [target: 60])
        let file = temporary.appendingPathComponent("shield.json")
        try JSONEncoder().encode(usage).write(to: file)
        let tracker = ActivityTracker(defaults: defaults, url: file, source: {
            ActivitySample(date: Date(), uptime: ProcessInfo.processInfo.systemUptime, status: "active", bundleID: target)
        }, systemEvents: false, categoryType: { _ in nil })
        tracker.start()
        defer { tracker.shutdown() }
        host.rootView = ActivityLimitShieldView(state: summary, tracker: tracker, appName: "Example", bundleID: target, openFocuselle: {})
        func capture(_ name: String, _ frame: CGRect, _ dark: Bool, _ language: String) throws {
            summary.language = language
            frames[1] = frame
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            shield.present(id: target, state: summary, openFocuselle: {})
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        precondition(tracker.restrictionState(for: target, at: now).reason == .dailyLimit)
        try capture("limit-shield", large, false, "ru")
        try capture("limit-shield-small", small, true, "en")
        let nextHour = (Calendar.current.component(.hour, from: now) + 1) % 24
        tracker.setRestriction(minutes: nil, window: .init(startMinute: nextHour * 60, endMinute: (nextHour + 1) % 24 * 60), for: target)
        precondition(tracker.restrictionState(for: target, at: now).reason == .outsideWindow)
        try capture("schedule-shield", large, true, "en")
        try capture("schedule-shield-small", small, false, "ru")
        frames[1] = CGRect(x: -600, y: 160, width: 420, height: 400)
        frames[2] = CGRect(x: 600, y: 120, width: 320, height: 240)
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        precondition(window.frame == ActivityLimitShield.contentFrame(frames[1]!), "Moving and resizing an app window must move the cover")
        precondition(NSApp.windows.filter { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }.count == 2)
        frames.removeValue(forKey: 2)
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        precondition(NSApp.windows.filter { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }.count == 1)
        func checkDismissal(onSwitchTo id: String) {
            func hasShield() -> Bool {
                NSApp.windows.contains { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }
            }
            precondition(hasShield())
            front = id
            let deadline = Date().addingTimeInterval(2)
            while hasShield(), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            precondition(!hasShield(), "Switching applications must remove every cover")
        }
        checkDismissal(onSwitchTo: "dev.focuselle.local")
        front = "preview.target"
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        checkDismissal(onSwitchTo: "preview.other")
        shield.dismiss()
        let content = ActivityLimitShield.contentFrame(CGRect(x: 100, y: 200, width: 680, height: 480))
        precondition(content == CGRect(x: 100, y: 200, width: 680, height: 442), "Native window controls remain uncovered")
        precondition(ActivityLimitShield.appKitFrame(CGRect(x: -300, y: -200, width: 200, height: 100), mainScreenTop: 900)
                     == CGRect(x: -300, y: 1000, width: 200, height: 100))
        print("PASS window shield: exact size, move, resize, multiple windows, removal, app switching, display coordinates")
        summary.language = "ru"
        print("Activity UI previews (synthetic data): \(output.path)")
    }
    @MainActor static func render(_ state: AppState, size: CGSize, to url: URL) throws {
        let view = WorkspaceView(state: state, showMini: {})
            .environment(\.colorScheme, .light).environment(\.locale, state.locale)
            .frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        window.orderOut(nil)
    }
}
