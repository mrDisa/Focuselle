import Foundation

@main
struct ActivityProbeTests {
    static func main() throws {
        let active = ProbeState.application("app.a", idle: 1, threshold: 300, excluded: [])
        let idle = ProbeState.application("app.a", idle: 300, threshold: 300, excluded: [])
        precondition(active.status == "active" && idle.status == "idle")
        for value in [Double.nan, .infinity, -1] {
            precondition(ProbeState.application("app.a", idle: value, threshold: 300, excluded: []).status == "unknown")
        }
        precondition(ProbeState.application(nil, idle: 1, threshold: 300, excluded: []).status == "unknown")
        let excluded = ProbeState.application("private.app", idle: 1, threshold: 300, excluded: ["private.app"])
        precondition(excluded.bundleID == nil && excluded.status == "excluded")
        var timeline = ProbeTimeline()
        func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        precondition(timeline.transition(to: active, wall: date(100), monotonic: 0) == nil)
        precondition(timeline.transition(to: active, wall: date(105), monotonic: 5) == nil)
        let first = timeline.transition(to: idle, wall: date(110), monotonic: 10)!
        precondition(first.durationSeconds == 10 && first.startUTC == date(100))
        // Wall clock rollback does not change measured elapsed time.
        let second = timeline.transition(to: excluded, wall: date(50), monotonic: 20)!
        precondition(second.durationSeconds == 10 && second.endUTC == date(50))
        let last = timeline.transition(to: nil, wall: date(60), monotonic: 30)!
        precondition(last.durationSeconds == 10)
        let encoded = String(data: try JSONEncoder().encode(last), encoding: .utf8)!
        precondition(!encoded.contains("private.app"))
        precondition(timeline.transition(to: nil, wall: date(70), monotonic: 40) == nil)
        precondition(timeline.transition(to: active, wall: date(1000), monotonic: 1000) == nil)
        let resumed = timeline.transition(to: nil, wall: date(1002), monotonic: 1002)!
        precondition(resumed.durationSeconds == 2, "Stopped period must not be counted")
        print("Passed: idle boundary, invalid samples, exclusions before output, deduplication, clock rollback, stop/restart")
    }
}
