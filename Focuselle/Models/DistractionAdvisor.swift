import Foundation

enum ActivityCategory: String, Codable, CaseIterable {
    case helpful, distracting, neutral, unknown
    var textKey: String { "activityCategory_" + rawValue }
}

enum AppCategorySuggestion {
    static func category(bundleID: String, declaredType: String?) -> ActivityCategory {
        // A browser's purpose depends on its current content, which we do not inspect.
        let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
                                    "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera",
                                    "company.thebrowser.Browser", "company.thebrowser.dia"]
        guard !browsers.contains(bundleID) else { return .neutral }
        let workTypes: Set<String> = ["public.app-category.productivity", "public.app-category.developer-tools",
                                     "public.app-category.education", "public.app-category.business",
                                     "public.app-category.graphics-design"]
        return declaredType.map { workTypes.contains($0) } == true ? .helpful : .neutral
    }
}

struct DistractionSettings: Codable {
    var enabled = false
    var thresholdMinutes = 10
    var cooldownMinutes = 30
    var dailyMaximum = 3
    var quietHours = true
    var quietStart = 22
    var quietEnd = 8
    var snoozedUntil: Date?
    var muted: Set<String> = []
}

struct ReminderHistory: Codable {
    var lastSent: Date?
    var dailyCounts: [String: Int] = [:]
}

struct ActivityReminder: Identifiable {
    let id = UUID()
    let bundleID: String
    let seconds: Double
    var isDailyLimit = false
    var bodyKey: String { isDailyLimit ? "activityLimitBody" : "activityReminderBody" }
}

struct DistractionAdvisor {
    private var previous: ActivitySample?
    private var accumulated: Double = 0
    private var deliveredForVisit = false

    mutating func reset() { previous = nil; accumulated = 0; deliveredForVisit = false }

    mutating func evaluate(_ sample: ActivitySample, categories: [String: ActivityCategory],
                           settings: DistractionSettings, history: inout ReminderHistory,
                           calendar: Calendar = .current, dailyLimitSeconds: Double? = nil) -> ActivityReminder? {
        guard settings.enabled, sample.status == "active", let id = sample.bundleID,
              (categories[id] == .distracting || dailyLimitSeconds != nil), !settings.muted.contains(id) else { reset(); return nil }
        let previous = self.previous
        self.previous = sample
        if let previous, previous.bundleID == id {
            let elapsed = sample.uptime - previous.uptime
            if elapsed >= 0, elapsed <= 30, abs(sample.date.timeIntervalSince(previous.date) - elapsed) <= 2 {
                accumulated += elapsed
            } else { accumulated = 0; deliveredForVisit = false }
        } else { accumulated = 0; deliveredForVisit = false }
        let continuousReached = categories[id] == .distracting && !deliveredForVisit
            && accumulated >= Double(max(1, settings.thresholdMinutes)) * 60
        guard dailyLimitSeconds != nil || continuousReached,
              settings.snoozedUntil.map({ sample.date >= $0 }) ?? true else { return nil }
        let hour = calendar.component(.hour, from: sample.date)
        if settings.quietHours {
            let start = settings.quietStart, end = settings.quietEnd
            let quiet = start == end || (start < end ? (hour >= start && hour < end) : (hour >= start || hour < end))
            guard !quiet else { return nil }
        }
        if let last = history.lastSent, sample.date.timeIntervalSince(last) < Double(max(1, settings.cooldownMinutes)) * 60 {
            return nil
        }
        let today = ActivityLedger.key(sample.date, calendar: calendar)
        guard history.dailyCounts[today, default: 0] < max(1, settings.dailyMaximum) else { return nil }
        let cutoff = ActivityLedger.key(calendar.date(byAdding: .day, value: -29, to: sample.date) ?? sample.date, calendar: calendar)
        history.dailyCounts = history.dailyCounts.filter { $0.key >= cutoff }
        history.lastSent = sample.date
        history.dailyCounts[today, default: 0] += 1
        deliveredForVisit = true
        return ActivityReminder(bundleID: id, seconds: dailyLimitSeconds ?? accumulated, isDailyLimit: dailyLimitSeconds != nil)
    }
}
