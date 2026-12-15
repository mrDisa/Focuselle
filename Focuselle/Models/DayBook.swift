import Foundation

struct Pastime: Codable, Identifiable, Equatable {
    var id: String
    var category: String
    var minutes: Int
    var energy: Int
    var resource: String
    var name: String?
    var detail: String?
}

struct DayCatalog: Decodable {
    let labels: [String: [String: String]]
    let items: [Pastime]

    func text(_ key: String, _ language: String) -> String {
        labels[key]?[language] ?? labels[key]?["en"] ?? key
    }
}

struct DayEntry: Codable, Identifiable {
    var id = UUID().uuidString
    var item: Pastime
    var start: Date
    var end: Date
    var goalID: String? = nil
    var planID: String? = nil
    var loggedMinutes: Int? = nil

    var duration: TimeInterval {
        if let loggedMinutes { return Double(loggedMinutes * 60) }
        return max(0, end.timeIntervalSince(start))
    }
}

struct ActivityPlan: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var item: Pastime
    var day: String
    var startMinute: Int?
    var completedAt: Date? = nil
}

struct DayBook: Codable {
    var scenario = "life"
    var configured = false
    var interests: Set<String> = []
    var resources: Set<String> = []
    var energy = 1
    var endHour = 23
    // Older day books stored only the hour and used 24 for the next midnight.
    var endMinute: Int?
    var dayEndMinutes: Int {
        get {
            let minutes = endHour * 60 + (endMinute ?? 0)
            return (1...1440).contains(minutes) ? minutes : 1440
        }
        set {
            let minutes = (1...1440).contains(newValue) ? newValue : 1440
            endHour = minutes / 60
            endMinute = minutes % 60
        }
    }
    var window = 60
    var flexible = true
    var favorites: Set<String> = []
    var hidden: Set<String> = []
    var own: [Pastime] = []
    var steps: [String: String] = [:]
    var queue: [Pastime] = []
    var active: DayEntry?
    var history: [DayEntry] = []
    var deadline: Date?
    var last: Pastime?
    var anchor: Date?
    var activityPlans: [ActivityPlan]?
    var goalAssignments: [String: String]?
    var migratedActivityPlanner: Bool?
    // Optional for day books saved before habits were introduced.
    var habitIDs: [String]?
    var habitChecks: [String: Set<String>]?

    mutating func setHabit(_ id: String, enabled: Bool) {
        var ids = habitIDs ?? []
        if enabled {
            if !ids.contains(id) { ids.append(id) }
        } else {
            ids.removeAll { $0 == id }
        }
        habitIDs = ids
    }

    mutating func toggleHabitCheck(_ id: String, on date: Date) {
        guard habitIDs?.contains(id) == true else { return }
        let key = LocalDay.string(date)
        var checks = habitChecks ?? [:]
        if checks[id]?.remove(key) == nil { checks[id, default: []].insert(key) }
        habitChecks = checks
    }

    // A check records consistency only. Activity time still comes from history.
    func habitDays(since start: Date) -> [String: Set<String>] {
        let ids = Set(habitIDs ?? [])
        guard !ids.isEmpty else { return [:] }
        var days = habitChecks ?? [:]
        for entry in history where entry.start >= start && ids.contains(entry.item.id) {
            days[entry.item.id, default: []].insert(LocalDay.string(entry.start))
        }
        return days
    }

    func plans(on date: Date) -> [ActivityPlan] {
        let day = LocalDay.string(date)
        return (activityPlans ?? []).filter { $0.day == day }.sorted { left, right in
            let leftMinute = left.startMinute ?? 1440
            let rightMinute = right.startMinute ?? 1440
            return leftMinute < rightMinute
        }
    }

    func canSchedule(_ plan: ActivityPlan) -> Bool {
        guard (1...1440).contains(plan.item.minutes) else { return false }
        guard let start = plan.startMinute else { return true }
        guard (0..<1440).contains(start) else { return false }
        let end = start + plan.item.minutes
        guard end <= dayEndMinutes else { return false }
        return !(activityPlans ?? []).contains {
            guard $0.id != plan.id, $0.day == plan.day, $0.completedAt == nil, let other = $0.startMinute else { return false }
            return start < other + $0.item.minutes && other < end
        }
    }

    func availableStart(on date: Date, minutes: Int, after earliest: Int) -> Int? {
        guard (1...1440).contains(minutes) else { return nil }
        let stop = dayEndMinutes
        var cursor = max(0, earliest)
        guard cursor <= stop - minutes else { return nil }
        for plan in plans(on: date) where plan.completedAt == nil {
            guard let start = plan.startMinute else { continue }
            if cursor + minutes <= start { break }
            cursor = max(cursor, start + plan.item.minutes)
        }
        return cursor <= stop - minutes ? cursor : nil
    }

    @discardableResult
    mutating func savePlan(_ plan: ActivityPlan) -> Bool {
        guard canSchedule(plan) else { return false }
        var plans = activityPlans ?? []
        if let index = plans.firstIndex(where: { $0.id == plan.id }) { plans[index] = plan }
        else { plans.append(plan) }
        activityPlans = plans
        return true
    }

    mutating func migratePlanner(tasks: [FocusTask], goals: [PersonalGoal]) {
        guard migratedActivityPlanner != true else { return }
        for task in tasks {
            let item = Pastime(id: "legacy-task-" + task.id, category: "work",
                               minutes: min(max(task.estimate, 1), 19) * 25, energy: 1,
                               resource: "none", name: task.title, detail: task.details)
            if !own.contains(where: { $0.id == item.id }) { own.append(item) }
            let linked = goals.filter { $0.taskIDs.contains(task.id) }
            if linked.count == 1 { goalAssignments = (goalAssignments ?? [:]).merging([item.id: linked[0].id]) { current, _ in current } }
            savePlan(ActivityPlan(id: item.id, item: item, day: task.plannedDay, startMinute: nil,
                                  completedAt: task.isCompleted ? (task.completedAt ?? LocalDay.date(task.plannedDay) ?? .distantPast) : nil))
        }
        if let anchor {
            for item in queue {
                savePlan(ActivityPlan(id: "legacy-queue-" + item.id, item: item, day: LocalDay.string(anchor), startMinute: nil))
            }
        }
        migratedActivityPlanner = true
    }

    func dayEnd(_ now: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        if dayEndMinutes == 1440 { return calendar.date(byAdding: .day, value: 1, to: start) ?? start }
        return calendar.date(bySettingHour: dayEndMinutes / 60, minute: dayEndMinutes % 60, second: 0, of: start) ?? start
    }

    func limit(_ now: Date) -> Date {
        let expiry = anchor.map { Calendar.current.isDate($0, inSameDayAs: now) } == true ? deadline : nil
        return min(dayEnd(now), expiry ?? now.addingTimeInterval(Double(window * 60)))
    }

    func remaining(_ now: Date) -> Int {
        max(0, Int(ceil(limit(now).timeIntervalSince(max(now, active?.end ?? now)) / 60)))
    }

    func candidates(_ items: [Pastime], now: Date) -> [Pastime] {
        let minutes = remaining(now)
        let recent = Set(history.suffix(4).map { $0.item.id })
        func score(_ item: Pastime) -> Int {
            (interests.contains(item.category) ? 4 : 0) + (favorites.contains(item.id) ? 2 : 0)
                + (item.energy == energy ? 3 : 0)
                + (item.minutes >= minutes / 3 ? 1 : 0) - (recent.contains(item.id) ? 10 : 0)
        }
        return items.filter {
            $0.energy <= energy && $0.minutes <= minutes && !hidden.contains($0.id)
                && ($0.resource == "none" || resources.contains($0.resource))
        }.sorted { score($0) > score($1) }
    }

    func todayChoices(_ items: [Pastime], upTo: Int? = nil, now: Date) -> [Pastime] {
        let available = max(0, Int(dayEnd(now).timeIntervalSince(now) / 60))
        let minutes = min(upTo ?? available, available)
        // Quick starts are unplanned. A pending activity must be launched with its plan ID.
        let pending = Set(plans(on: now).filter { $0.completedAt == nil }.map { $0.item.id })
        return items.filter { $0.minutes <= minutes && !hidden.contains($0.id) && !pending.contains($0.id) }
    }

    func recentActivities(_ items: [Pastime], now: Date) -> [Pastime] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let recent = Dictionary(grouping: history.filter { $0.end >= cutoff && $0.end <= now }, by: \.item.id)
            .mapValues { (count: $0.count, latest: $0.map(\.end).max() ?? .distantPast) }
        return items.filter { recent[$0.id] != nil && !hidden.contains($0.id) }.sorted { left, right in
            let leftActivity = recent[left.id] ?? (0, .distantPast)
            let rightActivity = recent[right.id] ?? (0, .distantPast)
            if leftActivity.count != rightActivity.count { return leftActivity.count > rightActivity.count }
            return leftActivity.latest == rightActivity.latest ? left.id < right.id : leftActivity.latest > rightActivity.latest
        }
    }

    func queuedToday(_ now: Date) -> [Pastime] {
        guard let anchor, Calendar.current.isDate(anchor, inSameDayAs: now) else { return [] }
        return queue
    }

    @discardableResult
    mutating func addToTodayQueue(_ item: Pastime, now: Date) -> Bool {
        guard !queuedToday(now).contains(where: { $0.id == item.id }), active?.item.id != item.id,
              dayEnd(now).timeIntervalSince(now) >= Double(item.minutes * 60) else { return false }
        if anchor.map({ Calendar.current.isDate($0, inSameDayAs: now) }) != true {
            setWindow(window, now: now)
        }
        queue.append(item)
        return true
    }

    @discardableResult
    mutating func beginTodayChoice(_ item: Pastime, now: Date, goalID: String? = nil, planID: String? = nil,
                                   alignToMinute: Bool = false) -> Bool {
        let start = alignToMinute ? Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now : now
        let finish = start.addingTimeInterval(Double(item.minutes * 60))
        guard active == nil, finish > now, dayEnd(now) >= finish else { return false }
        if limit(now).timeIntervalSince(now) < Double(item.minutes * 60) {
            let previousWindow = window
            setWindow(max(window, item.minutes), now: now)
            window = previousWindow
        }
        begin(item, now: now)
        if alignToMinute { active?.end = finish }
        active?.goalID = goalID
        active?.planID = planID
        return active?.item.id == item.id
    }

    func suggestedPlan(_ options: [Pastime], now: Date) -> [Pastime] {
        let available = remaining(now)
        var budget = available >= 90 ? available - available / 6 : available
        var used = Set<String>()
        return options.filter { item in
            guard item.minutes <= budget, used.insert(item.category).inserted else { return false }
            budget -= item.minutes + 5
            return true
        }
    }

    func schedule(_ now: Date) -> [DayEntry] {
        guard let anchor, Calendar.current.isDate(anchor, inSameDayAs: now) else { return [] }
        var cursor = max(now, active?.end ?? now)
        let stop = limit(now)
        var entries: [DayEntry] = []
        for item in queue {
            let end = cursor.addingTimeInterval(Double(item.minutes * 60))
            if end.timeIntervalSince(stop) >= 60 { continue }
            entries.append(DayEntry(id: item.id, item: item, start: cursor, end: min(end, stop)))
            cursor = end.addingTimeInterval(300)
        }
        return entries
    }

    mutating func setWindow(_ minutes: Int, now: Date) {
        window = minutes
        deadline = now.addingTimeInterval(Double(minutes * 60))
        if let anchor, !Calendar.current.isDate(anchor, inSameDayAs: now) { queue = [] }
        anchor = now
    }

    mutating func begin(_ item: Pastime, now: Date) {
        guard active == nil, item.minutes <= remaining(now) else { return }
        if anchor.map({ Calendar.current.isDate($0, inSameDayAs: now) }) != true { setWindow(window, now: now) }
        active = DayEntry(item: item, start: now, end: min(limit(now), now.addingTimeInterval(Double(item.minutes * 60))))
        queue.removeAll { $0.id == item.id }
        last = nil
    }

    mutating func finish(_ now: Date) {
        guard var entry = active else { return }
        entry.end = max(entry.start, min(now, entry.end))
        history.append(entry)
        if let id = entry.planID, let index = activityPlans?.firstIndex(where: { $0.id == id }) {
            activityPlans?[index].completedAt = entry.end
        }
        last = entry.item
        active = nil
    }

    @discardableResult
    mutating func recordPlan(_ planID: String, minutes: Int, goalID: String?, now: Date) -> Bool {
        guard (0...1440).contains(minutes), active?.planID != planID,
              var plans = activityPlans,
              let index = plans.firstIndex(where: { $0.id == planID }),
              plans[index].completedAt == nil, plans[index].day <= LocalDay.string(now),
              let date = LocalDay.date(plans[index].day) else { return false }
        let start = Calendar.current.isDate(date, inSameDayAs: now) ? now : date
        history.append(DayEntry(item: plans[index].item, start: start, end: start,
                                goalID: goalID, planID: planID, loggedMinutes: minutes))
        plans[index].completedAt = start
        activityPlans = plans
        return true
    }
}

// Local calendar minutes, shared by Today and the planner. Never writes to the plan.
struct DayAgenda {
    let plans: [ActivityPlan]
    let pending: [ActivityPlan]
    let missed: [ActivityPlan]
    let current: ActivityPlan?
    let upcoming: [ActivityPlan]
    let flexible: [ActivityPlan]
    let gaps: [Range<Int>]
    let start: Int
    let end: Int
    let capacity: Int
    let needed: Int
    private let partialMinute: Bool
    let today: Bool
    let past: Bool

    var freeNow: Int {
        guard today, current == nil, let gap = gaps.first, gap.lowerBound == start else { return 0 }
        return gap.count - (partialMinute ? 1 : 0)
    }
    // A planner start is a whole minute. Never offer the elapsed part of this minute.
    func schedulable(_ gap: Range<Int>) -> Range<Int> {
        let earliest = start + (today && partialMinute ? 1 : 0)
        return min(gap.upperBound, max(earliest, gap.lowerBound))..<gap.upperBound
    }

    var suggested: ActivityPlan? {
        current ?? flexible.first { !$0.id.hasPrefix("legacy-queue-") && $0.item.minutes <= freeNow }
    }
    var remaining: Int { capacity - needed }

    init(_ book: DayBook, date: Date, now: Date) {
        let calendar = Calendar.current
        let same = calendar.isDate(date, inSameDayAs: now)
        let earlier = calendar.compare(date, to: now, toGranularity: .day) == .orderedAscending
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let stop = book.dayEndMinutes
        let first = earlier ? stop : same ? min(minute, stop) : 0
        partialMinute = calendar.dateInterval(of: .minute, for: now)?.start != now
        today = same
        past = earlier
        start = first
        end = stop
        let all = book.plans(on: date)
        plans = all
        let open = all.filter { $0.completedAt == nil && $0.id != book.active?.planID }
        pending = open
        let loose = open.filter { $0.startMinute == nil }
        flexible = loose
        var late = [ActivityPlan](), future = [ActivityPlan]()
        var running: ActivityPlan?
        var intervals = [Range<Int>]()
        var cursor = first
        if let active = book.active, same {
            cursor = min(stop, first + max(0, Int(ceil(active.end.timeIntervalSince(now) / 60))))
        }
        for plan in open {
            guard let time = plan.startMinute else { continue }
            let finish = time + plan.item.minutes
            if finish <= first || earlier || first == stop {
                late.append(plan)
                continue
            }
            if time <= first && same { running = plan }
            else { future.append(plan) }
            if cursor < min(time, stop) { intervals.append(cursor..<min(time, stop)) }
            cursor = min(stop, max(cursor, finish))
        }
        if cursor < stop { intervals.append(cursor..<stop) }
        missed = late
        current = running
        upcoming = future
        gaps = intervals
        capacity = stop - first
        needed = stop - first - intervals.reduce(0) { $0 + $1.count }
            + (late + loose).reduce(0) { $0 + $1.item.minutes }
    }
}
