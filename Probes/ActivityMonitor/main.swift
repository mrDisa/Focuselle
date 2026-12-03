import AppKit
import CoreGraphics
import Darwin

let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String, fallback: String) -> String {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return fallback }
    return arguments[index + 1]
}
guard arguments.contains("--consent"),
      let duration = Double(option("--seconds", fallback: "60")), duration.isFinite, duration > 0, duration <= 7200,
      let threshold = Double(option("--idle-threshold", fallback: "300")), threshold.isFinite, threshold >= 10 else {
    fputs("Usage: probe-activity.sh --consent [--seconds 60] [--idle-threshold 300] [--exclude bundle.id,...]\nLocal JSONL on stdout: bundle IDs, UTC boundaries, monotonic duration, state. No database.\nSIGUSR1 pauses, SIGUSR2 resumes, SIGINT/SIGTERM stops. Maximum run: 7200 seconds.\n", stderr)
    exit(2)
}
let excluded = Set(option("--exclude", fallback: "").split(separator: ",").map(String.init))
let workspace = NSWorkspace.shared
let center = workspace.notificationCenter
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601
encoder.outputFormatting = [.sortedKeys]
var timeline = ProbeTimeline()
var paused = false
var sleeping = false
// Starting off-console must not be reported as active work.
let session = CGSessionCopyCurrentDictionary() as? [String: Any]
var sessionOnConsole = session?[kCGSessionOnConsoleKey as String] as? Bool
var idle: Double?
var timer: Timer?
var activationObserver: NSObjectProtocol?
var lifecycleObservers: [NSObjectProtocol] = []
var signals: [DispatchSourceSignal] = []
var idleReads = 0
var activations = 0
var finished = false

func transition(_ state: ProbeState?) {
    if let interval = timeline.transition(to: state, wall: Date(), monotonic: ProcessInfo.processInfo.systemUptime) {
        do {
            let data = try encoder.encode(interval)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([10]))
        } catch {
            fputs("Could not encode probe interval.\n", stderr)
            exit(1)
        }
    }
}
func snapshot() {
    transition(.application(workspace.frontmostApplication?.bundleIdentifier, idle: idle,
                            threshold: threshold, excluded: excluded))
}
func sampleIdle() {
    idleReads += 1
    // CGEventTypes.h: kCGAnyInputEventType == (CGEventType)(~0).
    // .null only queries null events, not keyboard/mouse/tablet activity.
    let anyInput = CGEventType(rawValue: UInt32.max)!
    idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    snapshot()
}
func suspendSources() {
    timer?.invalidate()
    timer = nil
    if let observer = activationObserver { center.removeObserver(observer) }
    activationObserver = nil
    idle = nil
}
func reconcile() {
    suspendSources()
    if paused { transition(ProbeState(status: "paused", bundleID: nil)); return }
    if sleeping { transition(ProbeState(status: "sleep", bundleID: nil)); return }
    guard let onConsole = sessionOnConsole else {
        transition(ProbeState(status: "sessionUnknown", bundleID: nil)); return
    }
    if !onConsole { transition(ProbeState(status: "sessionInactive", bundleID: nil)); return }
    // Resume starts as unknown. No extra idle read on every app switch/resume.
    snapshot()
    activationObserver = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                           object: nil, queue: .main) { _ in
        activations += 1
        // Cached idle can be up to ten seconds old; this is a measured sample,
        // not evidence of productivity or input in the newly active application.
        snapshot()
    }
    let next = Timer(timeInterval: 10, repeats: true) { _ in sampleIdle() }
    next.tolerance = 1
    RunLoop.main.add(next, forMode: .common)
    timer = next
}
func finish() {
    guard !finished else { return }
    finished = true
    suspendSources()
    transition(nil)
    lifecycleObservers.forEach { center.removeObserver($0) }
    signals.forEach { $0.cancel() }
    fputs("Stopped. idle_reads=\(idleReads), activation_events=\(activations). No rules installed.\n", stderr)
    exit(0)
}
func observe(_ name: Notification.Name, action: @escaping () -> Void) {
    lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
        action()
        reconcile()
    })
}
observe(NSWorkspace.willSleepNotification) { sleeping = true }
observe(NSWorkspace.didWakeNotification) { sleeping = false }
observe(NSWorkspace.sessionDidResignActiveNotification) { sessionOnConsole = false }
observe(NSWorkspace.sessionDidBecomeActiveNotification) { sessionOnConsole = true }
for number in [SIGUSR1, SIGUSR2, SIGINT, SIGTERM] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        switch number {
        case SIGUSR1: paused = true; reconcile()
        case SIGUSR2: paused = false; reconcile()
        default: finish()
        }
    }
    signals.append(source)
    source.resume()
}
fputs("Consented local activity probe; PID=\(getpid()). Screen lock is NOT separately detected.\n", stderr)
reconcile()
DispatchQueue.main.asyncAfter(deadline: .now() + duration) { finish() }
RunLoop.main.run()
