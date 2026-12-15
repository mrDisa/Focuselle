import Foundation

// Probe only: no production database, no inference across process restarts.
struct ProbeState: Codable, Equatable {
    let status: String
    let bundleID: String?

    static func application(_ bundleID: String?, idle: Double?, threshold: Double,
                            excluded: Set<String>) -> ProbeState {
        guard let bundleID else { return ProbeState(status: "unknown", bundleID: nil) }
        guard !excluded.contains(bundleID) else {
            return ProbeState(status: "excluded", bundleID: nil)
        }
        guard let idle, idle.isFinite, idle >= 0 else {
            return ProbeState(status: "unknown", bundleID: nil)
        }
        return ProbeState(status: idle >= threshold ? "idle" : "active", bundleID: bundleID)
    }
}

struct ProbeInterval: Encodable {
    let startUTC: Date
    let endUTC: Date
    let durationSeconds: Double
    let state: ProbeState
    let source = "workspace-cgevent-probe"
}

struct ProbeTimeline {
    private var current: (state: ProbeState, wall: Date, monotonic: Double)?

    mutating func transition(to state: ProbeState?, wall: Date, monotonic: Double) -> ProbeInterval? {
        guard current?.state != state else { return nil }
        let previous = current
        current = state.map { ($0, wall, monotonic) }
        guard let previous else { return nil }
        return ProbeInterval(startUTC: previous.wall, endUTC: wall,
                             durationSeconds: max(0, monotonic - previous.monotonic),
                             state: previous.state)
    }
}
