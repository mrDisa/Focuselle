import Foundation

struct ActivitySample {
    let date: Date
    let uptime: Double
    let status: String
    let bundleID: String?
    var domain: String? = nil
    var domainExpires: Date? = nil
}

struct ActivityAccrual {
    var bundleID: String
    var start: Date
    var end: Date
    var domain: String? = nil
    var domainEnd: Date? = nil
}

struct ActivityDay: Codable {
    var applications: [String: Double] = [:]
    var idle: Double = 0
    var unknown: Double = 0
    var switches: Int = 0
}

struct AppAllowedWindow: Codable, Equatable {
    var startMinute: Int
    var endMinute: Int
    var valid: Bool { (0..<1440).contains(startMinute) && (0..<1440).contains(endMinute) && startMinute != endMinute }
    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return startMinute < endMinute ? minute >= startMinute && minute < endMinute : minute >= startMinute || minute < endMinute
    }
    var label: String { String(format: "%02d:%02d – %02d:%02d", startMinute / 60, startMinute % 60, endMinute / 60, endMinute % 60) }
}

struct ActivityLedger: Codable {
    static let ignoredAppIDs: Set<String> = ["dev.focuselle.local", "com.apple.finder"]
    static func ignoringSelf(_ sample: ActivitySample) -> ActivitySample {
        guard let id = sample.bundleID, ignoredAppIDs.contains(id) else { return sample }
        return ActivitySample(date: sample.date, uptime: sample.uptime, status: id == "com.apple.finder" ? "finder" : "self", bundleID: nil)
    }
    var version = 3
    var days: [String: ActivityDay] = [:]
    var excluded: Set<String> = []
    var dailyLimits: [String: Int] = [:]
    var allowedWindows: [String: AppAllowedWindow] = [:]
    var restrictionsPausedUntil: Date?
    var limitNotified: [String: Set<String>] = [:]
    var categories: [String: ActivityCategory] = [:]
    var reminderSettings = DistractionSettings()
    var reminderHistory = ReminderHistory()
    // Never restore an open interval from disk: time without the process is not usage.
    private var previous: ActivitySample?
    private enum CodingKeys: String, CodingKey { case version, days, allowedWindows, restrictionsPausedUntil, excluded, categories, reminderSettings, reminderHistory, dailyLimits, limitNotified }

    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try values.decode(Int.self, forKey: .version)
        guard (1...3).contains(storedVersion) else { throw CocoaError(.fileReadUnknown) }
        restrictionsPausedUntil = try values.decodeIfPresent(Date.self, forKey: .restrictionsPausedUntil)
        allowedWindows = try values.decodeIfPresent([String: AppAllowedWindow].self, forKey: .allowedWindows)?.filter { $0.value.valid } ?? [:]
        dailyLimits = try values.decodeIfPresent([String: Int].self, forKey: .dailyLimits) ?? [:]
        dailyLimits = dailyLimits.filter { (1...1440).contains($0.value) }
        limitNotified = try values.decodeIfPresent([String: Set<String>].self, forKey: .limitNotified) ?? [:]
        days = try values.decode([String: ActivityDay].self, forKey: .days)
        excluded = try values.decode(Set<String>.self, forKey: .excluded)
        categories = try values.decodeIfPresent([String: ActivityCategory].self, forKey: .categories) ?? [:]
        reminderSettings = try values.decodeIfPresent(DistractionSettings.self, forKey: .reminderSettings) ?? DistractionSettings()
        reminderHistory = try values.decodeIfPresent(ReminderHistory.self, forKey: .reminderHistory) ?? ReminderHistory()
    }

    @discardableResult
    mutating func advance(_ sample: ActivitySample, calendar: Calendar = .current) -> [ActivityAccrual] {
        var accruals: [ActivityAccrual] = []
        let sample = Self.ignoringSelf(sample)
        defer { previous = sample }
        guard let previous else { return [] }
        let elapsed = sample.uptime - previous.uptime
        guard elapsed > 0, elapsed.isFinite else { return [] }
        let wallElapsed = sample.date.timeIntervalSince(previous.date)
        // Delayed/missing notifications, clock changes and long stalls are never app time.
        let uncertain = elapsed > 30 || abs(wallElapsed - elapsed) > 2
        if uncertain {
            let key = Self.key(previous.date, calendar: calendar)
            days[key, default: ActivityDay()].unknown += elapsed
            return []
        }
        var start = previous.date
        while start < sample.date {
            let end = min(calendar.dateInterval(of: .day, for: start)?.end ?? sample.date, sample.date)
            let seconds = end.timeIntervalSince(start) * elapsed / wallElapsed
            guard seconds > 0 else { break }
            let key = Self.key(start, calendar: calendar)
            if previous.status == "active", let id = previous.bundleID, !excluded.contains(id) {
                days[key, default: ActivityDay()].applications[id, default: 0] += seconds
                let domainEnd = previous.domainExpires.map { min(end, $0) }
                accruals.append(ActivityAccrual(bundleID: id, start: start, end: end,
                    domain: domainEnd.map { $0 > start } == true ? previous.domain : nil, domainEnd: domainEnd))
            } else if previous.status == "idle" {
                days[key, default: ActivityDay()].idle += seconds
            } else if previous.status == "unknown" {
                days[key, default: ActivityDay()].unknown += seconds
            }
            start = end
        }
        if previous.status == "active", sample.status == "active",
           let before = previous.bundleID, let after = sample.bundleID, before != after,
           !excluded.contains(before), !excluded.contains(after) {
            days[Self.key(sample.date, calendar: calendar), default: ActivityDay()].switches += 1
        }
        return accruals
    }

    func week(ending date: Date, calendar: Calendar = .current) -> ActivityWeek {
        let end = calendar.startOfDay(for: date)
        let dates = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: end) }
        return summary(dates: dates, calendar: calendar)
    }

    func summary(dates: [Date], calendar: Calendar = .current) -> ActivityWeek {
        var week = ActivityWeek()
        for date in dates {
            let day = days[Self.key(date, calendar: calendar)]
            week.entries.append(.init(date: date, day: day))
            guard let day else { continue }
            week.total.idle += day.idle
            week.total.unknown += day.unknown
            week.total.switches += day.switches
            for (id, seconds) in day.applications {
                week.total.applications[id, default: 0] += seconds
            }
        }
        return week
    }

    mutating func stop() { previous = nil }
    @discardableResult mutating func removeSelfFromHistory() -> Bool {
        var changed = false
        for id in Self.ignoredAppIDs {
            if allowedWindows.removeValue(forKey: id) != nil { changed = true }
            if dailyLimits.removeValue(forKey: id) != nil { changed = true }
            for day in Array(limitNotified.keys) {
                if limitNotified[day]?.remove(id) != nil { changed = true }
            }
            for day in Array(days.keys) {
                if days[day]?.applications.removeValue(forKey: id) != nil { changed = true }
            }
            if categories.removeValue(forKey: id) != nil { changed = true }
            if excluded.remove(id) != nil { changed = true }
            if reminderSettings.muted.remove(id) != nil { changed = true }
        }
        return changed
    }
    mutating func exclude(_ id: String) {
        excluded.insert(id)
        for day in Array(limitNotified.keys) { limitNotified[day]?.remove(id) }
        dailyLimits.removeValue(forKey: id)
        allowedWindows.removeValue(forKey: id)
        categories.removeValue(forKey: id)
        reminderSettings.muted.remove(id)
        for key in days.keys { days[key]?.applications.removeValue(forKey: id) }
        if previous?.bundleID == id { previous = nil }
    }
    mutating func retainRecentDays(now: Date, calendar: Calendar = .current) {
        let cutoff = Self.key(calendar.date(byAdding: .day, value: -29, to: now) ?? now, calendar: calendar)
        days = days.filter { $0.key >= cutoff }
        limitNotified = limitNotified.filter { $0.key >= cutoff }
    }
    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}

struct ActivityWeek {
    struct Entry: Identifiable {
        let date: Date
        let day: ActivityDay?
        var id: Date { date }
        var active: Double { day?.applications.values.reduce(0, +) ?? 0 }
    }
    var entries: [Entry] = []
    var total = ActivityDay()
}
