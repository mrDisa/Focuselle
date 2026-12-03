import AppKit
import Foundation

// Opt-in smoke on the real console session; all persistence is disposable.
@main
struct ActivityTrackingLive {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--consent") else {
            fputs("Real app/idle source smoke requires --consent.\n", stderr)
            exit(2)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-activity-live-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "dev.focuselle.activity-live." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = directory.appendingPathComponent("activity-summary.json")
        let tracker = ActivityTracker(defaults: defaults, url: url)
        precondition(!tracker.enabled && tracker.ledger.days.isEmpty)
        tracker.start()
        RunLoop.main.run(until: Date().addingTimeInterval(12))
        tracker.pause(); tracker.save(wait: true)
        let measured = tracker.ledger.days.values.reduce(0) { $0 + $1.applications.values.reduce(0, +) + $1.idle }
        guard measured >= 10, !tracker.error else {
            fputs("Real console source unavailable or insufficient active/idle samples; smoke did not pass.\n", stderr)
            exit(1)
        }
        let saved = try Data(contentsOf: url)
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        tracker.refresh(); tracker.save(wait: true)
        let paused = try Data(contentsOf: url)
        precondition(trySame(saved, paused), "Paused time must not change persisted totals")
        let reopened = ActivityTracker(defaults: defaults, url: url, systemEvents: false)
        precondition(!reopened.enabled && reopened.consented && !reopened.error)
        let recovered = reopened.ledger.days.values.reduce(0) { $0 + $1.applications.values.reduce(0, +) + $1.idle }
        precondition(abs(recovered - measured) < 0.01)
        reopened.deleteHistory()
        let cleared = try JSONDecoder().decode(ActivityLedger.self, from: Data(contentsOf: url))
        precondition(cleared.days.isEmpty && !reopened.enabled && !reopened.consented)
        print("PASS real console source: consent, \(Int(measured))s app/idle totals, pause, disk restore and delete. No user history modified.")
    }
    static func trySame(_ first: Data, _ second: Data) -> Bool {
        guard let a = try? JSONSerialization.jsonObject(with: first) as? NSDictionary,
              let b = try? JSONSerialization.jsonObject(with: second) as? NSDictionary else { return false }
        return a == b
    }
}
