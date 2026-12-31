import Foundation

@MainActor
final class FakeCalendarReminderClient: CalendarReminderClient {
    var access = CalendarReminderPermission.needsPermission
    var promptCount = 0
    var queued: [String: CalendarReminderSpec] = [:]
    var shown = Set<String>()
    var additions = 0
    var delayAdd = false
    var startedAdd = false
    var resumeAdd: CheckedContinuation<Void, Never>?
    func permission() async -> CalendarReminderPermission { access }
    func requestPermission() async throws { promptCount += 1; access = .allowed }
    func pending() async -> [String: String] { queued.mapValues(\.fingerprint) }
    func delivered() async -> Set<String> { shown }
    func removePending(_ ids: [String]) { for id in ids { queued.removeValue(forKey: id) } }
    func removeDelivered(_ ids: [String]) { shown.subtract(ids) }
    func add(_ spec: CalendarReminderSpec) async throws {
        if delayAdd {
            startedAdd = true
            await withCheckedContinuation { resumeAdd = $0 }
            delayAdd = false
        }
        additions += 1; queued[spec.id] = spec
    }
}

@main
@MainActor
struct CalendarReminderTests {
    static func main() async {
        let suite = "Focuselle.calendarReminderTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let current = ISO8601DateFormatter().date(from: "2027-01-01T10:00:00Z")!
        var time = current
        let controller = CalendarReminderController(defaults: defaults, now: { time }, calendar: { cal })
        let client = FakeCalendarReminderClient()
        let first = CalendarReminderEvent(id: "a", day: "2027-01-01", startMinute: 630, duration: 30, name: "Research")
        let next = CalendarReminderEvent(id: "b", day: "2027-01-01", startMinute: 660, duration: 60, name: "Study")
        let past = CalendarReminderEvent(id: "p", day: "2026-12-31", startMinute: 630, duration: 30, name: "Past")
        controller.update(workspace: "guest", events: [first, next, past], language: "en")
        controller.configure(client)
        await controller.settle()
        precondition(client.promptCount == 0 && client.queued.isEmpty, "Opening app/settings must not prompt")
        controller.chooseLead(.fiveMinutes)
        await controller.settle()
        precondition(client.promptCount == 1 && client.queued.count == 2)
        let initial = client.queued.values.first { $0.route.planID == "a" }!
        precondition(initial.fire == current.addingTimeInterval(25 * 60) && initial.title == "Research")
        let count = client.additions
        controller.refresh(); await controller.settle()
        precondition(client.additions == count, "Do not repeatedly replace unchanged notifications")
        controller.chooseNameVisibility(false); await controller.settle()
        precondition(client.queued.values.allSatisfy { $0.title == "Scheduled activity" })
        controller.setOverride(.off, for: "b"); await controller.settle()
        precondition(client.queued.count == 1 && client.queued.values.first?.route.planID == "a")
        let moved = CalendarReminderEvent(id: "a", day: first.day, startMinute: 645, duration: 30, name: first.name)
        controller.update(workspace: "guest", events: [moved, next], language: "ru"); await controller.settle()
        let changed = client.queued.values.first!
        precondition(changed.id != initial.id && !controller.accepts(initial.route) && changed.title == "Запланированное занятие")
        time = changed.fire
        client.queued.removeValue(forKey: changed.id); client.shown.insert(changed.id)
        controller.refresh(); await controller.settle()
        precondition(client.queued.isEmpty && client.shown.contains(changed.id))
        controller.snooze(changed.route); await controller.settle()
        let snoozed = client.queued.values.first!
        precondition(snoozed.fire == time.addingTimeInterval(300) && snoozed.id != changed.id && client.shown.isEmpty)
        // Turning off cancels the queued snooze and all remaining activity alerts.
        controller.chooseLead(.off); await controller.settle()
        precondition(client.queued.isEmpty && !controller.accepts(snoozed.route))
        controller.chooseLead(.atStart); await controller.settle()
        precondition(client.promptCount == 1 && client.queued.count == 1)
        let prior = client.queued.values.first!
        controller.update(workspace: "account-one", events: [next], language: "en"); await controller.settle()
        precondition(controller.preferences.lead == .off && client.queued.isEmpty && !controller.accepts(prior.route))
        controller.chooseLead(.tenMinutes); await controller.settle()
        precondition(client.queued.count == 1)
        controller.update(workspace: "guest", events: [moved, next], language: "en"); await controller.settle()
        precondition(controller.preferences.lead == .atStart && controller.override(for: "b") == .off)
        controller.update(workspace: "guest", events: [], language: "en"); await controller.settle()
        precondition(client.queued.isEmpty, "Deletion, completion and starting an activity cancel its reminder")
        // A stale native add finishing after a scope switch is removed again.
        time = current
        client.delayAdd = true
        controller.update(workspace: "guest", events: [first], language: "en")
        while !client.startedAdd { await Task.yield() }
        controller.update(workspace: "account-two", events: [], language: "en")
        client.resumeAdd?.resume(); await controller.settle()
        precondition(client.queued.isEmpty && controller.preferences.lead == .off)
        // Changing timezone recalculates wall-clock event instants.
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let dst = CalendarReminderEvent(id: "dst", day: "2027-03-14", startMinute: 150, duration: 30, name: "DST")
        precondition(CalendarReminderPlanner.start(dst, calendar: cal) == nil)
        let valid = CalendarReminderEvent(id: "dst", day: dst.day, startMinute: 210, duration: 30, name: "DST")
        precondition(CalendarReminderPlanner.start(valid, calendar: cal) == ISO8601DateFormatter().date(from: "2027-03-14T07:30:00Z"))
        precondition(CalendarReminderPlanner.pending(CalendarReminderPlanner.specs(events: [past], prefs: .init(lead: .fiveMinutes), scope: "s", language: "en", now: current, calendar: cal), now: current).isEmpty)
        print("PASS calendar reminders: no implicit prompt, lead times, privacy, per-event off, deduplication, move, snooze, disable, scope isolation, stale add cleanup, deletion, DST")
    }
}
