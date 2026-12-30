import Foundation

struct FocusTask: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String
    var plannedDay: String
    var estimate = 1
    var isCompleted = false
    var completedAt: Date?
    var sortOrder = 0
    var details = ""
}

/// Immutable snapshot captured when a native editor opens. A changed account
/// generation or remote record cannot be edited or deleted by the old sheet.
struct WorkspaceEditStamp<Record:Equatable> {
    let workspace:UUID
    let original:Record?
    func matches(workspace currentWorkspace:UUID,records:[Record])->Bool {
        guard currentWorkspace==workspace else{return false}
        return records == (original.map{[$0]} ?? [])
    }
}

struct Subtask: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var taskID: String
    var title: String
    var isCompleted = false
    var sortOrder = 0
}

struct TimeBlock: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var taskID: String?
    var plannedDay: String
    var startsAt: Date
    var endsAt: Date
}

struct TimerPreset: Codable, Identifiable, Equatable {
    var id: String
    var focusMinutes: Int
    var shortBreakMinutes: Int
    var longBreakMinutes = 15
    var longBreakFrequency = 4
    var isPinned = true
}

struct FocusSession: Codable, Identifiable, Equatable {
    var id: String
    var taskID: String?
    var taskTitle: String?
    var startedAt: Date
    var endedAt: Date
    var focusSeconds: Double
    var status: String
    var localDay: String
    var timeZoneID: String
    var goalID: String? = nil
    var goalTitle: String? = nil
    var focusSpans: [FocusSpan]? = nil
    var legacyFocusSeconds: Double? = nil
    static func manualID(taskID: String) -> String { "manual-task-" + taskID }
    static func newGoalTimeID() -> String { "manual-goal-" + UUID().uuidString }
    var isManualGoalTime: Bool { id.hasPrefix("manual-goal-") && taskID == nil }
    var isRecordedActivityTime: Bool { id.hasPrefix("manual-activity-") }
    var isManual: Bool { id.hasPrefix("manual-task-") || isManualGoalTime || isRecordedActivityTime }

}

/// Wall-clock instants are UTC epoch seconds in SQLite. A local day is deliberately
/// stored separately so a timezone change doesn't move a task or historical session.
enum LocalDay {
    static func string(_ date: Date, timeZone: TimeZone = .current) -> String {
        formatter(timeZone).string(from: date)
    }

    static func date(_ day: String, timeZone: TimeZone = .current) -> Date? {
        formatter(timeZone).date(from: day)
    }

    // Calendar and history views format many dates while a timer is running.
    // Avoid repeatedly building expensive ICU formatters. One bounded cache
    // per thread keeps decoding/background work independent, and the actual
    // zone identifier (not a single global "current" zone) handles travel/DST.
    private final class FormatterCache:NSObject {
        var values:[String:DateFormatter]=[:]
    }
    private static let formatterCacheKey="Focuselle.LocalDay.POSIXGregorian.v1"
    private static func formatter(_ timeZone: TimeZone) -> DateFormatter {
        let dictionary=Thread.current.threadDictionary
        let cache:FormatterCache
        if let existing=dictionary[formatterCacheKey] as? FormatterCache {cache=existing}
        else {cache=FormatterCache();dictionary[formatterCacheKey]=cache}
        let zone = timeZone == .autoupdatingCurrent ? TimeZone.current : timeZone
        // Fixed zones can share a rounded identifier despite different second
        // offsets. Include a stable reference offset and preserve the object.
        let key=zone.identifier+"/"+String(zone.secondsFromGMT(for:Date(timeIntervalSince1970:0)))
        if let existing=cache.values[key] {return existing}
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        // Bound memory even if imported records refer to many different zones.
        if cache.values.count>=8 {cache.values.removeAll(keepingCapacity:true)}
        cache.values[key]=formatter
        return formatter
    }
}

struct ActiveInterval: Codable, Equatable {
    var id: String
    var phase: FocusTimer.Phase
    var duration: Double
    var remaining: Double
    var startedAt: Date?
    var taskID: String?
    var taskTitle: String?
    var localDay: String
    var timeZoneID: String
    var workMinutes: Int
    var restMinutes: Int
    var goalID: String? = nil
    var goalTitle: String? = nil
    var focusSpans: [FocusSpan]? = nil
    var legacyFocusSeconds: Double? = nil
}

/// A stable Monday-first, six-week grid, including dates in neighbouring months.
enum CalendarMonth {
    static func days(containing date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> [Date] {
        guard let start = calendar.dateInterval(of: .month, for: date)?.start else { return [] }
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - offset, to: start) }
    }
}

struct FocusDayMetric: Identifiable {
    var date: Date
    var day: String
    var completedSeconds: Double
    var interruptedSeconds: Double
    var id: String { day }
    var totalSeconds: Double { completedSeconds + interruptedSeconds }
}

struct FocusTaskMetric: Identifiable {
    var id: String
    var title: String?
    var seconds: Double
}

struct FocusInsights {
    var days: [FocusDayMetric]
    var sessions: [FocusSession]
    var totalSeconds: Double { days.reduce(0) { $0 + $1.totalSeconds } }
    var completedCount: Int { sessions.filter { $0.status == "completed" && !$0.isManual }.count }
    var activeDays: Int { days.filter { $0.totalSeconds > 0 }.count }
    var tasks: [FocusTaskMetric] {
        Dictionary(grouping: sessions) { $0.taskID.map { "id:" + $0 } ?? $0.goalID.map { "goal:" + $0 } ?? "title:" + ($0.taskTitle ?? "") }
            .map { key, values in FocusTaskMetric(id: key, title: values.last?.taskTitle ?? values.last?.goalTitle, seconds: values.reduce(0) { $0 + $1.focusSeconds }) }
            .sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
    }

    init(sessions: [FocusSession], endingAt date: Date, count: Int, calendar: Calendar = .current) {
        let end = calendar.startOfDay(for: date)
        let dates = (0..<max(1, count)).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: end) }
        let datedKeys = dates.map { (date: $0, key: LocalDay.string($0, timeZone: calendar.timeZone)) }
        let keys = Set(datedKeys.map(\.key))
        self.sessions = sessions.filter { keys.contains($0.localDay) }
        let grouped = Dictionary(grouping: self.sessions, by: \.localDay)
        days = datedKeys.map { pair in
            let date = pair.date, key = pair.key
            let entries = grouped[key] ?? []
            return FocusDayMetric(date: date, day: key,
                                  completedSeconds: entries.filter { $0.status == "completed" }.reduce(0) { $0 + $1.focusSeconds },
                                  interruptedSeconds: entries.filter { $0.status == "interrupted" }.reduce(0) { $0 + $1.focusSeconds })
        }
    }
}


struct PersonalGoal: Identifiable, Equatable {
    enum Period: String, CaseIterable { case day, week }
    var id = UUID().uuidString
    var title: String
    var period: Period = .day
    var targetMinutes = 60
    var taskIDs: Set<String> = []
    var applicationIDs: Set<String> = []
    var siteHosts: Set<String> = []
}

/// Exact working intervals exclude pauses; old checkpoints keep their old totals.
struct FocusSpan: Codable, Equatable {
    var start: Date
    var end: Date

    static func subtract(_ spans: [FocusSpan], excluding cuts: [FocusSpan]) -> [FocusSpan] {
        let cuts = cuts.sorted { $0.start < $1.start }
        return spans.flatMap { span -> [FocusSpan] in
            var cursor = span.start
            var result: [FocusSpan] = []
            for cut in cuts where cut.end > cursor && cut.start < span.end {
                if cut.start > cursor { result.append(FocusSpan(start: cursor, end: min(cut.start, span.end))) }
                cursor = max(cursor, cut.end)
                if cursor >= span.end { break }
            }
            if cursor < span.end { result.append(FocusSpan(start: cursor, end: span.end)) }
            return result
        }
    }

    static func unionSeconds(_ spans: [FocusSpan], within range: DateInterval) -> Double {
        let sorted = spans.compactMap { span -> FocusSpan? in
            let start = max(span.start, range.start), end = min(span.end, range.end)
            return end > start ? FocusSpan(start: start, end: end) : nil
        }.sorted { $0.start < $1.start }
        var total = 0.0
        var current: FocusSpan?
        for span in sorted {
            if var value = current, span.start <= value.end {
                value.end = max(value.end, span.end); current = value
            } else {
                if let value = current { total += value.end.timeIntervalSince(value.start) }
                current = span
            }
        }
        if let value = current { total += value.end.timeIntervalSince(value.start) }
        return total
    }
}

struct GoalActivitySegment: Equatable {
    var goalID: String
    var bundleID: String
    var start: Date
    var end: Date
}

struct GoalProgress {
    var seconds: Double
    var automaticSeconds: Double
    var focusSeconds: Double
    var manualGoalSeconds: Double
    var completedTasks: Int
    var totalTasks: Int

    init(goal: PersonalGoal, tasks: [FocusTask], sessions: [FocusSession],
         activity: [GoalActivitySegment] = [], now: Date = Date(), calendar: Calendar = .current, reporting: ReportRange? = nil) {
        let start = calendar.startOfDay(for: now)
        let offset = goal.period == .day ? 0 : (calendar.component(.weekday, from: start) + 5) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: start)!
        let last = calendar.date(byAdding: .day, value: goal.period == .day ? 1 : 7, to: first)!
        let range = reporting?.interval ?? DateInterval(start: first, end: last)
        let firstKey = LocalDay.string(range.start, timeZone: calendar.timeZone)
        let lastKey = LocalDay.string(range.end, timeZone: calendar.timeZone)
        var seen = Set<String>()
        var spans: [FocusSpan] = []
        var scalarSeconds = 0.0
        manualGoalSeconds = 0
        for session in sessions where seen.insert(session.id).inserted {
            if session.isManual {
                if session.goalID == goal.id && session.localDay >= firstKey && session.localDay < lastKey {
                    if session.isManualGoalTime || session.isRecordedActivityTime { manualGoalSeconds += session.focusSeconds }
                    else { scalarSeconds += session.focusSeconds }
                }
            } else if let exact = session.focusSpans {
                // New sessions have one explicit goal; editing a task cannot move history.
                if session.goalID == goal.id { spans += exact }
                if (session.goalID == goal.id || (session.goalID == nil && goal.taskIDs.contains(session.taskID ?? ""))),
                   session.localDay >= firstKey && session.localDay < lastKey {
                    scalarSeconds += session.legacyFocusSeconds ?? 0
                }
            } else if (session.goalID == goal.id || (session.goalID == nil && goal.taskIDs.contains(session.taskID ?? ""))),
                      session.localDay >= firstKey && session.localDay < lastKey {
                scalarSeconds += session.focusSeconds
            }
        }
        let foreignFocus = sessions.filter { $0.goalID != nil && $0.goalID != goal.id }.flatMap { $0.focusSpans ?? [] }
        // An explicitly chosen timer goal takes priority over another app's rule.
        let passive = FocusSpan.subtract(activity.filter { $0.goalID == goal.id }.map { FocusSpan(start: $0.start, end: $0.end) }, excluding: foreignFocus)
        focusSeconds = FocusSpan.unionSeconds(spans, within: range) + scalarSeconds
        automaticSeconds = FocusSpan.unionSeconds(passive, within: range)
        seconds = FocusSpan.unionSeconds(spans + passive, within: range) + scalarSeconds + manualGoalSeconds
        let linked = tasks.filter { goal.taskIDs.contains($0.id) }
        totalTasks = linked.count
        completedTasks = linked.filter {
            $0.isCompleted && $0.completedAt.map { $0 >= range.start && $0 < range.end } == true
        }.count
    }
}


enum ReportPeriod: String, CaseIterable {
    case today, sevenDays, thirtyDays, custom
    var textKey: String { self == .custom ? "rangeCustom" : rawValue }
}

struct ReportRange: Equatable {
    var start: Date
    var end: Date // Inclusive calendar day.
    var calendar: Calendar = .current
    var interval: DateInterval {
        DateInterval(start: calendar.startOfDay(for: start), end: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))!)
    }
    var count: Int { (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0) + 1 }
    var days: [Date] { (0..<max(0, count)).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: start)) } }
    struct DayKeys: Equatable {
        let first: String
        let last: String
        func contains(_ day: String) -> Bool { day >= first && day <= last }
    }
    // A snapshot of the local dates is enough to filter thousands of history
    // records. Capture it once rather than formatting the two ends per row
    // or deriving a new "today" in the middle of a midnight redraw.
    var dayKeys: DayKeys {
        .init(first: LocalDay.string(start, timeZone: calendar.timeZone),
              last: LocalDay.string(end, timeZone: calendar.timeZone))
    }
    func contains(day: String) -> Bool { dayKeys.contains(day) }
    static func make(period: ReportPeriod, now: Date, customStart: Date, customEnd: Date, calendar: Calendar = .current) -> ReportRange {
        let today = calendar.startOfDay(for: now)
        switch period {
        case .today: return ReportRange(start: today, end: today, calendar: calendar)
        case .sevenDays, .thirtyDays:
            let count = period == .sevenDays ? 7 : 30
            return ReportRange(start: calendar.date(byAdding: .day, value: 1 - count, to: today)!, end: today, calendar: calendar)
        case .custom:
            return ReportRange(start: calendar.startOfDay(for: min(customStart, customEnd)), end: calendar.startOfDay(for: max(customStart, customEnd)), calendar: calendar)
        }
    }
}


struct DailyGoalPlan: Identifiable, Equatable, Codable {
    var day: String
    var goalID: String
    var title: String
    var targetSeconds: Double
    var seconds: Double
    var id: String { day + ":" + goalID }
    var ratio: Double { min(1, max(0, seconds / max(1, targetSeconds))) }
}

/// Device-local activity, based solely on recorded app visits and daily goal targets.
struct ProfileActivitySummary {
    struct Day: Identifiable {
        let date: Date
        let id: String
        let visited: Bool
    }

    let days: [Day]
    let streak: Int
    let completed: Int
    let planned: Int

    init(visits: Set<String>, plans: [DailyGoalPlan], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let key = { (date: Date) in formatter.string(from: date) }
        days = (0..<7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let id = key(date)
            return Day(date: date, id: id, visited: visits.contains(id))
        }
        var count = 0
        var cursor = today
        if !visits.contains(key(cursor)), let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }
        while visits.contains(key(cursor)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor), previous < cursor else { break }
            cursor = previous
        }
        streak = count
        let todaysPlans = plans.filter { $0.day == key(today) }
        planned = todaysPlans.count
        completed = todaysPlans.filter { $0.ratio >= 1 }.count
    }

    var visitedThisWeek: Int { days.filter(\.visited).count }
}

/// Rolling year ending today (365 real local calendar dates).
/// Empty cells before/after the visible range are padding, not activity.
struct ProfileActivityCalendar: Equatable {
    struct Day: Identifiable, Equatable {
        let date: Date
        let id: String
        let visited: Bool
        let planned: Int
        let completed: Int
        let worked: Bool
        var strength: Int {
            if planned > 0 && completed == planned { return 3 }
            if completed > 0 { return 2 }
            return visited || worked ? 1 : 0
        }
    }

    let weeks: [[Day?]]
    let monthStarts: [Int: Date]
    let days: [Day]
    let visitCount: Int
    let completedCount: Int
    let todayID: String
    var currentWeek: Int {
        weeks.firstIndex { $0.contains { $0?.id == todayID } } ?? 0
    }

    init(visits: Set<String>, plans: [DailyGoalPlan], now: Date, calendar inputCalendar: Calendar = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = inputCalendar.timeZone
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -364, to: today) ?? today
        let leading = (calendar.component(.weekday, from: first) + 5) % 7
        let grouped = Dictionary(grouping: plans, by: \.day)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        todayID = formatter.string(from: today)
        let records = (0..<365).compactMap { offset -> Day? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let key = formatter.string(from: date)
            let daily = grouped[key] ?? []
            return Day(date: date, id: key, visited: visits.contains(key), planned: daily.count,
                       completed: daily.filter { $0.ratio >= 1 }.count,
                       worked: daily.contains { $0.seconds > 0 })
        }
        days = records
        visitCount = records.filter(\.visited).count
        completedCount = records.reduce(0) { $0 + $1.completed }
        var cells = Array<Day?>(repeating: nil, count: leading) + records.map(Optional.some)
        while cells.count % 7 != 0 { cells.append(nil) }
        weeks = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
        var starts: [Int: Date] = [:]
        for (index, record) in records.enumerated() where calendar.component(.day, from: record.date) == 1 {
            starts[(index + leading) / 7] = record.date
        }
        if (starts.keys.min() ?? 53) >= 3, let firstRecord = records.first { starts[0] = firstRecord.date }
        monthStarts = starts
    }
}

struct GoalPlanDay: Identifiable {
    var date: Date
    var plans: [DailyGoalPlan]
    var id: String { LocalDay.string(date) }
    var score: Double? { plans.isEmpty ? nil : plans.map(\.ratio).reduce(0, +) / Double(plans.count) }
    var completed: Int { plans.filter { $0.ratio >= 1 }.count }
}

/// The 13-week heatmap is context for the selected report, not a second
/// unrelated report. Preserve the visible quarter when selecting a day inside
/// it; if the report moves outside it, anchor the grid to the selected period.
struct GoalPlanHistoryWindow {
    let cells:[GoalPlanDay]
    let anchor:Date
    let visibleEnd:Date
    init(plans:[DailyGoalPlan],range:ReportRange,now:Date,retainedAnchor:Date?=nil,calendar:Calendar = .current) {
        let today=calendar.startOfDay(for:now)
        func bounds(_ value:Date)->(Date,Date) {
            let start=calendar.startOfDay(for:min(value,today))
            let weekday=(calendar.component(.weekday,from:start)+5)%7
            let first=calendar.date(byAdding:.day,value:-84-weekday,to:start) ?? start
            let last=calendar.date(byAdding:.day,value:90,to:first) ?? start
            return (first,last)
        }
        let end=calendar.startOfDay(for:min(range.end,today))
        let current=bounds(today)
        if let retainedAnchor, end>=bounds(retainedAnchor).0 && end<=bounds(retainedAnchor).1 {
            anchor=min(retainedAnchor,today)
        } else if end>=current.0 {anchor=today}
        else {anchor=end}
        let (first,last)=bounds(anchor)
        visibleEnd=min(last,today)
        let grouped=Dictionary(grouping:plans,by:\.day)
        cells=(0..<91).map { offset in
            let date=calendar.date(byAdding:.day,value:offset,to:first) ?? first
            return GoalPlanDay(date:date,plans:grouped[LocalDay.string(date,timeZone:calendar.timeZone)] ?? [])
        }
    }
}

/// Each recorded day has the same weight. Extra time on one goal cannot pay off another.
struct GoalPlanSummary {
    let score: Double?
    let seconds: Double
    let remaining: Double
    let byGoal: [String: [DailyGoalPlan]]
    let completed: Int
    let count: Int
    private let weekDates: [Date]
    private let timeZone: TimeZone

    init(plans: [DailyGoalPlan], range: ReportRange) {
        weekDates = range.count == 7 ? range.days : []
        timeZone = range.calendar.timeZone
        let start = LocalDay.string(range.start, timeZone: range.calendar.timeZone)
        let end = LocalDay.string(range.end, timeZone: range.calendar.timeZone)
        let records = plans.filter { $0.day >= start && $0.day <= end }
        byGoal = Dictionary(grouping: records, by: \.goalID)
        let days = Dictionary(grouping: records, by: \.day).values
        let scores = days.map { day in day.map(\.ratio).reduce(0, +) / Double(day.count) }
        score = scores.isEmpty ? nil : scores.reduce(0, +) / Double(scores.count)
        seconds = records.reduce(0) { $0 + $1.seconds }
        remaining = records.reduce(0) { $0 + max(0, $1.targetSeconds - $1.seconds) }
        if range.count == 1 {
            completed = records.filter { $0.ratio >= 1 }.count
            count = records.count
        } else {
            completed = scores.filter { $0 >= 1 }.count
            count = scores.count
        }
    }

    func week(for goalID: String) -> GoalWeek? {
        guard weekDates.count == 7 else { return nil }
        let saved = byGoal[goalID] ?? []
        return GoalWeek(days: weekDates.map { date in
            let key = LocalDay.string(date, timeZone: timeZone)
            return GoalWeek.Day(date: date, plan: saved.first { $0.day == key })
        })
    }
}

/// A missing snapshot is different from a saved plan with zero time.
struct GoalWeek {
    struct Day: Identifiable {
        let date: Date
        let plan: DailyGoalPlan?
        var id: Date { date }
    }
    let days: [Day]
    var recorded: Int { days.compactMap(\.plan).count }
    var hasTrend: Bool { recorded >= 2 }
    var target: Double { days.compactMap(\.plan).reduce(0) { $0 + $1.targetSeconds } }
    var actual: Double { days.compactMap(\.plan).reduce(0) { $0 + $1.seconds } }
    var peak: Double { days.compactMap(\.plan).reduce(1) { max($0, $1.seconds, $1.targetSeconds) } }
}
