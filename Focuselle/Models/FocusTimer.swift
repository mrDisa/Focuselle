import Foundation

/// The display tick is only a refresh signal. A monotonic clock measures active work.
struct FocusTimer: Equatable {
    enum Phase: String, Codable {
        case focus, shortBreak, longBreak
        var transitionCueName:String { self == .focus ? "Focuselle-Return":"Focuselle-Rest" }
        // Existing macOS alert effects, played from the operating system,
        // never copied into or distributed with the application.
        // The native signals are deliberately the same glass strike, with
        // a slightly quicker return cue. The system audio stays on the Mac.
        var systemTransitionCueName:String { "Glass" }
        var systemTransitionCueRate:Float { self == .focus ? 1.12 : 0.95 }
        var systemTransitionCueVolume:Float { self == .focus ? 1 : 0.78 }
    }
    static let maximumDuration:TimeInterval=24*60*60
    static func displaySeconds(_ remaining:TimeInterval)->Int {
        guard remaining.isFinite else{return 0}
        return Int(ceil(min(maximumDuration,max(0,remaining))))
    }
    var displaySeconds:Int {Self.displaySeconds(remaining)}
    var displayDigits:String {String(format:"%02d:%02d",displaySeconds/60,displaySeconds%60)}

    /// Intention follows the existing selected task/goal, without inventing
    /// a target during a break or requiring the user to enter it twice.
    static func subject(phase:Phase,task:String?,goal:String?,free:String,breakTitle:String)->String {
        guard phase == .focus else{return breakTitle}
        return [task,goal].compactMap{$0}.first{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty} ?? free
    }

    private(set) var phase: Phase = .focus
    private(set) var duration: TimeInterval = 25 * 60
    private(set) var remaining: TimeInterval = 25 * 60
    private(set) var isRunning = false
    private var deadline: TimeInterval?

    init() {}

    /// A restored timer never counts time spent without the process running.
    init(phase: Phase, duration: Double, remaining: Double) {
        self.phase = phase
        self.duration = duration
        self.remaining = remaining
    }

    mutating func toggle(now: TimeInterval) {
        if isRunning {
            _ = refresh(now: now)
            isRunning = false
            deadline = nil
        } else if remaining > 0 {
            deadline = now + remaining
            isRunning = true
        }
    }

    @discardableResult
    mutating func refresh(now: TimeInterval) -> Bool {
        guard isRunning, let deadline else { return false }
        remaining = max(0, deadline - now)
        guard remaining == 0 else { return false }
        isRunning = false
        self.deadline = nil
        return true
    }

    mutating func reset() {
        remaining = duration
        deadline = nil
        isRunning = false
    }

    mutating func select(_ phase: Phase, minutes: Int) {
        self.phase = phase
        duration = Double(min(1440,max(1,minutes)))*60
        reset()
    }
}


/// A timed calendar activity is distinct from a Pomodoro. Keep its active
/// session visible even when the user navigates away from Today.
enum WorkspaceIntervalPresentation: Equatable {
    case idle, pomodoro, activity

    static func resolve(hasPomodoro: Bool, hasActivity: Bool) -> Self {
        if hasPomodoro { return .pomodoro }
        return hasActivity ? .activity : .idle
    }

    /// Today and Focus have their own full session surface; account/profile,
    /// calendar, progress and settings use the compact dock instead.
    func showsDock(fullSessionPage: Bool, conflictingActivity: Bool = false) -> Bool {
        guard self != .idle else { return false }
        return !fullSessionPage || (self == .pomodoro && conflictingActivity)
    }
}

struct ActivityCountdown: Equatable {
    let seconds: Int

    init(end: Date, now: Date) {
        seconds=FocusTimer.displaySeconds(end.timeIntervalSince(now))
    }

    var timeUp: Bool { seconds == 0 }
    var digits: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }
    var statusKey: String { timeUp ? "activityTimeUp" : "activityRunning" }
}
