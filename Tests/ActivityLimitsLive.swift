import AppKit
import SwiftUI

// Opt-in device acceptance: real foreground samples and real window discovery.
// Uses disposable storage; only TextEdit receives a restriction.
@main
struct ActivityLimitsLive {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--consent") else {
            fputs("Use --consent for the live TextEdit limit check.\n", stderr)
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("focuselle-limits-live-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "dev.focuselle.limits-live." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let bundle = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/Focuselle.app")!
        let state = AppState(defaults: defaults, storageURL: directory.appendingPathComponent("check.sqlite"), resourceBundle: bundle)
        state.language = "ru"
        let shield = ActivityLimitShield()
        let window = NSWindow(contentRect: CGRect(x: 120, y: 180, width: 580, height: 360),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Focuselle — проверка лимита TextEdit"
        window.isReleasedWhenClosed = false
        state.activity.showLimitShield = { id in
            if let id {
                shield.present(id: id, state: state) {
                    window.makeKeyAndOrderFront(nil)
                    app.activate(ignoringOtherApps: true)
                }
            } else { shield.dismiss() }
        }
        window.contentView = NSHostingView(rootView: LiveLimitControls(tracker: state.activity))
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        var previous = ""
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let tracker = state.activity
                let panels = NSApp.windows.filter { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }
                let seconds = tracker.ledger.days[ActivityLedger.key(Date())]?.applications["com.apple.TextEdit"] ?? 0
                let snapshot = "seconds=\(Int(seconds)) blocked=\(tracker.blockedAppID == "com.apple.TextEdit") panels=\(panels.count) enabled=\(tracker.enabled)"
                if snapshot != previous { print(snapshot); fflush(stdout); previous = snapshot }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        app.run()
        timer.invalidate()
        state.activity.pause()
        shield.dismiss()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

private struct LiveLimitControls: View {
    @ObservedObject var tracker: ActivityTracker
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Проверка лимита TextEdit").font(.title2.bold())
            Text("Временная история. Лимит — одна реальная минута. Откройте пустой документ TextEdit и оставьте его активным.")
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let seconds = tracker.ledger.days[ActivityLedger.key(Date())]?.applications["com.apple.TextEdit"] ?? 0
                Text("TextEdit: \(Int(seconds)) с · учёт: \(tracker.enabled ? "включён" : "выключен") · блокировка: \(tracker.blockedAppID == "com.apple.TextEdit" ? "да" : "нет")")
                    .monospacedDigit()
            }
            HStack {
                Button("Запустить проверку") {
                    tracker.setDailyLimit(1, for: "com.apple.TextEdit")
                    tracker.start()
                }
                Button("Пауза ограничений") { tracker.pauseRestrictions(true) }
                Button("Вернуть ограничения") { tracker.pauseRestrictions(false) }
            }
            HStack {
                Button("Снять лимит") { tracker.setDailyLimit(nil, for: "com.apple.TextEdit") }
                Button("Остановить учёт") { tracker.pause() }
                Button("Завершить проверку") { NSApp.stop(nil) }
            }
        }.padding(24).frame(minWidth: 560, minHeight: 300)
    }
}
