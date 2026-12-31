import Foundation
import Combine
import CryptoKit
import UserNotifications

/// Device-local preference, scoped to the current guest/account calendar.
enum CalendarReminderLead: Int, CaseIterable, Codable, Hashable {
    case off = -1, atStart = 0, fiveMinutes = 5, tenMinutes = 10, fifteenMinutes = 15, thirtyMinutes = 30

    func title(russian: Bool) -> String {
        switch self {
        case .off: return russian ? "Выключены" : "Off"
        case .atStart: return russian ? "В момент начала" : "At activity start"
        default: return russian ? "За \(rawValue) мин" : "\(rawValue) min before"
        }
    }
}

struct CalendarReminderPreferences: Codable, Equatable {
    struct Snooze: Codable, Equatable { let start: Date; let fire: Date }
    var lead: CalendarReminderLead = .off
    var revealNames = true
    var overrides: [String: CalendarReminderLead] = [:]
    var snoozes: [String: Snooze] = [:]
}

/// The scheduler needs no account credentials, raw activity log, or user profile.
struct CalendarReminderEvent: Equatable {
    let id: String
    let day: String
    let startMinute: Int
    let duration: Int
    let name: String
}

struct CalendarReminderRoute: Equatable, Sendable {
    let scope: String
    let planID: String
    let startsAt: Double

    init(scope: String, planID: String, startsAt: Double) {
        self.scope = scope; self.planID = planID; self.startsAt = startsAt
    }
    init?(_ info: [AnyHashable: Any]) {
        guard let scope = info["scope"] as? String, let planID = info["planID"] as? String,
              let startsAt = (info["start"] as? NSNumber)?.doubleValue, startsAt.isFinite else { return nil }
        self.init(scope: scope, planID: planID, startsAt: startsAt)
    }
}

struct CalendarReminderSpec: Equatable {
    let id: String
    let route: CalendarReminderRoute
    let fire: Date
    let end: Date
    let title: String
    let body: String
    var fingerprint: String { CalendarReminderPlanner.hash([id, title, body].joined(separator: "\u{0}")) }
}

enum CalendarReminderPlanner {
    static let category = "focuselle.calendar.reminder"
    static let prefix = category + "."
    static let snooze = category + ".snooze5"
    static let maxPending = 48 // leave room for other notification categories

    static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Use the event's local wall-clock time, not an absolute duration from midnight:
    /// on a DST spring-forward day, an invalid 02:30 must not become 03:30.
    static func start(_ event: CalendarReminderEvent, calendar: Calendar) -> Date? {
        guard (0..<1440).contains(event.startMinute), (1...1440).contains(event.duration),
              event.day.utf8.count == 10 else { return nil }
        let fields = event.day.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3, let year = Int(fields[0]), let month = Int(fields[1]), let day = Int(fields[2]) else { return nil }
        let components = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: year, month: month, day: day,
                                        hour: event.startMinute / 60, minute: event.startMinute % 60, second: 0)
        guard let date = calendar.date(from: components) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard actual.year == year, actual.month == month, actual.day == day,
              actual.hour == components.hour, actual.minute == components.minute else { return nil }
        return date
    }

    // A calendar block ends at a local minute. Advancing by seconds would
    // allow snoozes an hour late in spring or drop a live route in autumn.
    static func end(_ event: CalendarReminderEvent, start: Date, calendar: Calendar) -> Date {
        let minute = event.startMinute + event.duration
        let nominal = start.addingTimeInterval(Double(event.duration) * 60)
        guard minute <= 1440 else { return nominal }
        if minute == 1440 { return calendar.dateInterval(of:.day, for:start)?.end ?? nominal }
        let offset = calendar.timeZone.secondsFromGMT(for:start) - calendar.timeZone.secondsFromGMT(for:nominal)
        if offset == 0 { return nominal }
        return calendar.date(bySettingHour:minute / 60, minute:minute % 60, second:0, of:start,
                             matchingPolicy:.nextTime, repeatedTimePolicy:.first) ?? nominal
    }

    static func lead(for event: CalendarReminderEvent, prefs: CalendarReminderPreferences) -> CalendarReminderLead {
        // Turning the global switch off also disables every per-event override.
        guard prefs.lead != .off else { return .off }
        return prefs.overrides[event.id] ?? prefs.lead
    }

    static func specs(events: [CalendarReminderEvent], prefs: CalendarReminderPreferences,
                      scope: String, language: String, now: Date, calendar: Calendar, pendingOnly: Bool = false) -> [CalendarReminderSpec] {
        guard prefs.lead != .off else { return [] }
        let ru = language == "ru"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language)
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("jm")
        var seen = Set<String>()
        // Avoid formatting and hashing the entire future calendar on the main
        // actor. Delivered notifications still need the full set of valid IDs.
        let cutoff = now.addingTimeInterval(1)
        let candidates = events.compactMap { event -> (CalendarReminderEvent, Date, Date, Date)? in
            guard seen.insert(event.id).inserted, let start = start(event, calendar: calendar) else { return nil }
            let end = end(event, start:start, calendar:calendar)
            guard end > now else { return nil }
            let lead = lead(for: event, prefs: prefs)
            guard lead != .off else { return nil }
            var fire = start.addingTimeInterval(-Double(lead.rawValue) * 60)
            if let snooze = prefs.snoozes[event.id], snooze.start == start,
               snooze.fire.timeIntervalSince1970.isFinite, snooze.fire < end { fire = snooze.fire }
            guard !pendingOnly || fire > cutoff else { return nil }
            return (event,start,end,fire)
        }.sorted { $0.3 < $1.3 }
        // Keep all equal fire times at the boundary for the ID tie-break below.
        let last = pendingOnly && candidates.count >= maxPending ? candidates[maxPending-1].3 : Date.distantFuture
        return candidates.prefix { $0.3 <= last }.map { event, start, end, fire in
            let clock = formatter.string(from: start)
            let title = prefs.revealNames ? String(event.name.prefix(180)) : (ru ? "Запланированное занятие" : "Scheduled activity")
            let body = ru ? "Начало по плану: \(clock)" : "Scheduled for \(clock)"
            let route = CalendarReminderRoute(scope: scope, planID: event.id, startsAt: start.timeIntervalSince1970)
            let identity = [scope, event.id, String(start.timeIntervalSince1970), String(fire.timeIntervalSince1970)].joined(separator: "\u{0}")
            return CalendarReminderSpec(id: prefix + hash(identity), route: route, fire: fire, end: end, title: title, body: body)
        }.sorted { if $0.fire != $1.fire { return $0.fire < $1.fire }; return $0.id < $1.id }
    }

    static func pending(_ specs: [CalendarReminderSpec], now: Date) -> [CalendarReminderSpec] {
        Array(specs.filter { $0.fire > now.addingTimeInterval(1) }.prefix(maxPending))
    }
}

enum CalendarReminderPermission: Equatable {
    case preview, checking, needsPermission, denied, allowed, centerOnly, unavailable
    var authorized: Bool { self == .allowed || self == .centerOnly }
}

@MainActor
protocol CalendarReminderClient {
    func permission() async -> CalendarReminderPermission
    func requestPermission() async throws
    func pending() async -> [String: String]
    func delivered() async -> Set<String>
    func removePending(_ ids: [String])
    func removeDelivered(_ ids: [String])
    func add(_ spec: CalendarReminderSpec) async throws
}

@MainActor
struct SystemCalendarReminderClient: CalendarReminderClient {
    private var center: UNUserNotificationCenter { .current() }
    func permission() async -> CalendarReminderPermission {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .needsPermission
        case .denied: return .denied
        case .authorized, .provisional:
            if settings.alertSetting == .enabled && settings.alertStyle != .none { return .allowed }
            return settings.notificationCenterSetting == .enabled ? .centerOnly : .unavailable
        default: return .unavailable
        }
    }
    func requestPermission() async throws { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
    func pending() async -> [String: String] {
        var result: [String: String] = [:]
        for request in await center.pendingNotificationRequests() where request.identifier.hasPrefix(CalendarReminderPlanner.prefix) {
            result[request.identifier] = request.content.userInfo["fingerprint"] as? String ?? ""
        }
        return result
    }
    func delivered() async -> Set<String> {
        Set((await center.deliveredNotifications()).map { $0.request.identifier }.filter { $0.hasPrefix(CalendarReminderPlanner.prefix) })
    }
    func removePending(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids.filter { $0.hasPrefix(CalendarReminderPlanner.prefix) })
    }
    func removeDelivered(_ ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids.filter { $0.hasPrefix(CalendarReminderPlanner.prefix) })
    }
    func add(_ spec: CalendarReminderSpec) async throws {
        guard spec.fire > Date().addingTimeInterval(1) else { return }
        let content = UNMutableNotificationContent()
        content.title = spec.title
        content.body = spec.body
        content.sound = .default
        content.categoryIdentifier = CalendarReminderPlanner.category
        content.userInfo = ["scope": spec.route.scope, "planID": spec.route.planID, "start": spec.route.startsAt, "fingerprint": spec.fingerprint]
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var parts = utc.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: spec.fire)
        parts.calendar = utc; parts.timeZone = utc.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try await center.add(UNNotificationRequest(identifier: spec.id, content: content, trigger: trigger))
    }
}

/// Serial reconciliation avoids a late asynchronous add resurrecting an old
/// scope's notification after logout, deletion, or switching reminders off.
@MainActor
final class CalendarReminderController: ObservableObject {
    @Published private(set) var preferences = CalendarReminderPreferences()
    @Published private(set) var permission: CalendarReminderPermission = .preview
    @Published private(set) var pendingCount = 0
    @Published private(set) var scheduleError = false
    private let defaults: UserDefaults
    private var client: CalendarReminderClient?
    private var scope = ""
    private var events: [CalendarReminderEvent] = []
    private var language = "en"
    private var revision = 0
    private var worker: Task<Void, Never>?
    private var asksPermission = false
    private var clearDeliveredNames = false
    private let now: () -> Date
    private let calendar: () -> Calendar
    private var preferenceKey: String { "calendarReminders.v1." + scope }

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init,
         calendar: @escaping () -> Calendar = { var value = Calendar(identifier: .gregorian); value.timeZone = .current; return value }) {
        self.defaults = defaults; self.now = now; self.calendar = calendar
        scope = CalendarReminderPlanner.hash("guest")
        loadPreferences()
    }

    private func loadPreferences() {
        preferences = defaults.data(forKey: preferenceKey).flatMap { try? JSONDecoder().decode(CalendarReminderPreferences.self, from: $0) } ?? .init()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: preferenceKey) }
    }
    func configure(_ client: CalendarReminderClient) {
        guard self.client == nil else { return }
        self.client = client; permission = .checking; refresh()
    }
    func update(workspace: String, events: [CalendarReminderEvent], language: String) {
        let tag = CalendarReminderPlanner.hash(workspace)
        if tag != scope {
            scope = tag; loadPreferences(); pendingCount = 0; asksPermission = false
        }
        self.events = events; self.language = language
        refresh()
    }
    func chooseLead(_ lead: CalendarReminderLead) {
        guard preferences.lead != lead else { return }
        preferences.lead = lead; preferences.snoozes.removeAll(); persist()
        asksPermission = lead != .off // only the explicit user action can request OS access
        refresh()
    }
    func requestPermission() {
        guard preferences.lead != .off, client != nil else { return }
        asksPermission = true; refresh()
    }
    func chooseNameVisibility(_ reveal: Bool) {
        preferences.revealNames = reveal
        // When the user hides activity names, clear calendar banners already
        // delivered to Notification Center as well as replacing pending ones.
        if !reveal { clearDeliveredNames = true }
        persist(); refresh()
    }
    func override(for id: String) -> CalendarReminderLead? { preferences.overrides[id] }
    func setOverride(_ lead: CalendarReminderLead?, for id: String) {
        guard events.contains(where: { $0.id == id }) else { return }
        preferences.overrides[id] = lead; preferences.snoozes.removeValue(forKey: id); persist(); refresh()
    }
    private func currentEvent(_ route: CalendarReminderRoute) -> (CalendarReminderEvent, Date)? {
        guard route.scope == scope, preferences.lead != .off,
              let event = events.first(where: { $0.id == route.planID }),
              CalendarReminderPlanner.lead(for: event, prefs: preferences) != .off,
              let start = CalendarReminderPlanner.start(event, calendar: calendar()),
              start.timeIntervalSince1970 == route.startsAt,
              CalendarReminderPlanner.end(event,start:start,calendar:calendar()) > now() else { return nil }
        return (event, start)
    }
    func accepts(_ route: CalendarReminderRoute) -> Bool { currentEvent(route) != nil }
    /// Snooze is explicit and bounded by the event ending, never a new activity.
    func snooze(_ route: CalendarReminderRoute) {
        guard let (event, start) = currentEvent(route) else { return }
        let fire = now().addingTimeInterval(300)
        guard fire < CalendarReminderPlanner.end(event,start:start,calendar:calendar()) else { return }
        preferences.snoozes[event.id] = .init(start: start, fire: fire); persist(); refresh()
    }
    func refresh() {
        revision += 1
        guard client != nil, worker == nil else { return }
        worker = Task { [weak self] in await self?.drain() }
    }

    /// Used by isolated fixture tests; production callers need not wait.
    func settle() async {
        while let active = worker { await active.value }
    }

    private func drain() async {
        guard let client else { worker = nil; return }
        while true {
            let token = revision
            let optIn = asksPermission
            let requestScope = scope
            asksPermission = false
            var access = await client.permission()
            if token != revision {
                if optIn && requestScope == scope && preferences.lead != .off { asksPermission = true }
                continue
            }
            if optIn, preferences.lead != .off, access == .needsPermission {
                permission = .checking
                do { try await client.requestPermission(); access = await client.permission() }
                catch { access = .unavailable }
            }
            guard token == revision else { continue }
            if permission != access { permission = access }
            let existing = await client.pending()
            let delivered = await client.delivered()
            guard token == revision else { continue }
            let instant = now()
            let all = access.authorized ? CalendarReminderPlanner.specs(events: events, prefs: preferences, scope: scope,
                language: language, now: instant, calendar: calendar(), pendingOnly: delivered.isEmpty) : []
            let validIDs = Set(all.map(\.id))
            let desired = CalendarReminderPlanner.pending(all, now: instant).filter { !delivered.contains($0.id) }
            let desiredIDs = Set(desired.map(\.id))
            client.removePending(Array(existing.keys.filter { !desiredIDs.contains($0) }))
            client.removeDelivered(Array(clearDeliveredNames ? delivered : delivered.subtracting(validIDs)))
            clearDeliveredNames = false
            var count = 0, failed = false
            for spec in desired {
                guard token == revision else { break }
                if existing[spec.id] == spec.fingerprint { count += 1; continue }
                do {
                    try await client.add(spec)
                    // A request accepted after a change must not survive it.
                    if token != revision { client.removePending([spec.id]); client.removeDelivered([spec.id]); break }
                    count += 1
                } catch { failed = true }
            }
            guard token == revision else { continue }
            if pendingCount != count { pendingCount = count }
            if scheduleError != failed { scheduleError = failed }
            worker = nil
            return
        }
    }
}
