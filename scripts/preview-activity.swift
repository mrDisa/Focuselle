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
        var frames: [CGWindowID: CGRect] = [1: CGRect(x: 140, y: 120, width: 680, height: 480)]
        var front: String? = "preview.target"
        let shield = ActivityLimitShield(windowFrames: { _ in frames }, frontmostID: { front })
        summary.language = "ru"
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "activity-limit-shield" }),
              let host = window.contentView as? NSHostingView<ActivityLimitShieldView>,
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        precondition(host.rootView.bundleID == "preview.target", "Rendered shield must receive the app ID used for rule explanations and exceptions")
        precondition(window.frame == ActivityLimitShield.contentFrame(frames[1]!) && window.level == .normal && window.canBecomeKey)
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("limit-shield.png"))
        frames[1] = CGRect(x: -600, y: 160, width: 420, height: 400)
        frames[2] = CGRect(x: 600, y: 120, width: 320, height: 240)
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        precondition(window.frame == ActivityLimitShield.contentFrame(frames[1]!), "Moving and resizing an app window must move the cover")
        precondition(NSApp.windows.filter { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }.count == 2)
        frames.removeValue(forKey: 2)
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        precondition(NSApp.windows.filter { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }.count == 1)
        front = Bundle.main.bundleIdentifier
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(!window.isVisible, "Focuselle must remain unobstructed")
        front = "preview.target"
        shield.present(id: "preview.target", state: summary, openFocuselle: {})
        front = "preview.other"
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(!window.isVisible, "Switching to another app removes the cover")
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
