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
        if let loggedMinutes {
            guard (0...10080).contains(loggedMinutes) else{return 0}
            return Double(loggedMinutes*60)
        }
        return max(0, end.timeIntervalSince(start))
    }
}

struct ActivityPlan: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var item: Pastime
    var day: String
    var startMinute: Int?
    var completedAt: Date? = nil
    // Absent on older plans. A skipped/partial plan is closed, but never
    // contributes a completed plan to statistics.
    var review: PlanReview? = nil
    // The existing sync format requires a positive duration. This signature
    // also recognizes date-only records imported before marker support.
    // A real midnight-to-midnight interval has a non-nil startMinute.
    var isCalendarMarker: Bool {
        id.hasPrefix("ics-") && item.id.hasPrefix("icsitem-") &&
            startMinute == nil && item.minutes == 1440 && completedAt == nil && review == nil
    }
    var isOpen: Bool { completedAt == nil && review == nil }
    var isDone: Bool { review.map { $0.outcome == .done } ?? (completedAt != nil) }

    func elapsed(at now: Date, calendar: Calendar = .current) -> Bool {
        guard !isCalendarMarker else { return false }
        let today = LocalDay.string(now,timeZone:calendar.timeZone)
        if day != today { return day < today }
        guard let startMinute, (0..<1440).contains(startMinute), (1...1440).contains(item.minutes),
              item.minutes <= 1440-startMinute else { return false }
        return startMinute + item.minutes <= calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
    }
}

struct PlanReview: Codable, Equatable {
    enum Outcome: String, Codable { case done, partial, skipped }
    let outcome: Outcome
    let entryID: String?
    let minutes: Int?
    var valid: Bool {
        if outcome == .skipped { return entryID == nil && minutes == nil }
        return entryID?.isEmpty == false && (1...1440).contains(minutes ?? 0)
    }
}

struct ReviewChange {
    let plan: ActivityPlan
    let outcome: PlanReview.Outcome?
    let minutes: Int?
}

struct PendingReviewDay: Equatable, Identifiable {
    let day: String
    let date: Date
    let count: Int
    var id: String { day }
}

extension DayBook {
    private var recordedPlanIDs: Set<String> {
        var recorded = Set(history.compactMap(\.planID))
        for link in focusLinks?.values ?? [:].values {
            if let id = link.planID { recorded.insert(id) }
        }
        return recorded
    }

    /// A time slot is assumed to have gone according to plan once it ends.
    /// A flexible activity is only reviewable after the day's cutoff. No
    /// history row, completion timestamp, goal credit or sync write is invented.
    func reviewable(_ plan:ActivityPlan, now:Date, calendar:Calendar = .current)->Bool {
        guard !plan.isCalendarMarker, DayBook.safeItem(plan.item) else{return false}
        if plan.elapsed(at:now,calendar:calendar){return true}
        let today=LocalDay.string(now,timeZone:calendar.timeZone)
        let minute=calendar.component(.hour,from:now)*60+calendar.component(.minute,from:now)
        return plan.day==today && plan.startMinute==nil && minute>=dayEndMinutes
    }

    func assumedCompletions(firstDay:String,lastDay:String,now:Date,calendar:Calendar = .current)->[ActivityPlan] {
        var validDays:[String:Bool]=[:]
        func validDay(_ key:String)->Bool {
            if let cached=validDays[key]{return cached}
            let valid=LocalDay.date(key,timeZone:calendar.timeZone).map{LocalDay.string($0,timeZone:calendar.timeZone)==key} ?? false
            validDays[key]=valid
            return valid
        }
        let candidates=scheduledPlans.filter{$0.day>=firstDay && $0.day<=lastDay && $0.isOpen &&
            $0.id != active?.planID && validDay($0.day) && reviewable($0,now:now,calendar:calendar)}
        guard !candidates.isEmpty else{return []}
        let recorded=recordedPlanIDs
        return candidates.filter{!recorded.contains($0.id)}
    }
    func assumedCompletions(on date:Date,now:Date,calendar:Calendar = .current)->[ActivityPlan] {
        let key=LocalDay.string(date,timeZone:calendar.timeZone)
        return assumedCompletions(firstDay:key,lastDay:key,now:now,calendar:calendar)
            .sorted{($0.startMinute ?? 1440,$0.id)<($1.startMinute ?? 1440,$1.id)}
    }

    func pendingReview(on date: Date, now: Date) -> [ActivityPlan] {
        assumedCompletions(on:date,now:now)
    }

    // Returning after a few days should not hide unmarked activities or
    // silently classify them as skipped. Count the same eligible records
    // as the review itself, with one scan of history, newest date first.
    func pendingReviewDays(now: Date) -> [PendingReviewDay] {
        let today = LocalDay.string(now)
        let candidates = scheduledPlans.filter {
            $0.day <= today && $0.isOpen && $0.id != active?.planID &&
                reviewable($0,now:now)
        }
        guard !candidates.isEmpty else { return [] }
        let recorded = recordedPlanIDs
        var counts: [String:Int] = [:]
        for plan in candidates where !recorded.contains(plan.id) {
            counts[plan.day, default: 0] += 1
        }
        return counts.keys.sorted(by: >).compactMap { day in
            guard let date = LocalDay.date(day),
                  LocalDay.string(date) == day, let count = counts[day] else { return nil }
            return PendingReviewDay(day: day, date: date, count: count)
        }
    }

    /// Apply exactly the displayed snapshot. A concurrent edit rejects the
    /// entire batch. Only a review's own manual row may be replaced or removed.
    func reviewing(_ changes: [ReviewChange], now: Date) -> DayBook? {
        guard let first = changes.first, var plans = activityPlans,
              let date = LocalDay.date(first.plan.day), LocalDay.string(date) == first.plan.day else { return nil }
        let ids = Set(changes.map { $0.plan.id })
        guard ids.count == changes.count else { return nil }
        var indices: [String: Int] = [:]
        for (i, plan) in plans.enumerated() where ids.contains(plan.id) {
            guard indices.updateValue(i, forKey: plan.id) == nil else { return nil }
        }
        let linked = Dictionary(grouping: history.filter { ids.contains($0.planID ?? "") }, by: \.planID)
        let focus = Set(focusLinks?.values.compactMap(\.planID) ?? [])
        var occupied = Set(history.map(\.id))
        var removed = Set<String>(), additions = [DayEntry]()
        for change in changes {
            let plan = change.plan
            guard let index = indices[plan.id], plans[index] == plan, plan.day == first.plan.day,
                  reviewable(plan,now:now), active?.planID != plan.id, !focus.contains(plan.id),
                  plan.isOpen || plan.review != nil else { return nil }
            let rows = linked[plan.id] ?? []
            let previous = rows.first
            if let owner = plan.review?.entryID {
                guard rows.count == 1, previous?.id == owner, previous?.loggedMinutes != nil,
                      previous?.loggedMinutes == plan.review?.minutes else { return nil }
            } else if !rows.isEmpty { return nil }
            if change.outcome == nil || change.outcome == .skipped {
                guard change.minutes == nil else { return nil }
            } else if !(1...1440).contains(change.minutes ?? 0) { return nil }
            if change.outcome == plan.review?.outcome && change.minutes == plan.review?.minutes { continue }
            if let previous { removed.insert(previous.id) }
            plans[index].completedAt = nil
            plans[index].review = nil
            guard let outcome = change.outcome else { continue }
            var entryID: String?
            if let minutes = change.minutes {
                let id = previous?.id ?? (occupied.contains(plan.id) ? UUID().uuidString : plan.id)
                occupied.insert(id)
                let stamp = previous?.start ?? (Calendar.current.isDate(now, inSameDayAs: date) ? now : date)
                let goal = previous == nil ? goalAssignments?[plan.item.id] : previous?.goalID
                additions.append(DayEntry(id: id, item: plan.item, start: stamp, end: stamp,
                                          goalID: goal, planID: plan.id, loggedMinutes: minutes))
                entryID = id
                if outcome == .done { plans[index].completedAt = stamp }
            }
            plans[index].review = PlanReview(outcome: outcome, entryID: entryID, minutes: change.minutes)
        }
        var copy = self
        copy.activityPlans = plans
        copy.history = history.filter { !removed.contains($0.id) } + additions
        return copy
    }
}

// Optional references from day books that associate a focus interval with a plan.
struct DayFocusLink: Codable {
    let id: String
    let item: Pastime
    let start: Date
    let planID: String?
    let groupID: String?
    let finished: Bool
}

struct ProGoalPreference: Codable, Equatable, Identifiable {
    var id: String
    var priority: Int = 2
    var deadlineDay: String?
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
            // Decoded legacy settings need bounds before integer arithmetic.
            guard (0...24).contains(endHour),(0...59).contains(endMinute ?? 0) else{return 1440}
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
    var scheduledPlans: [ActivityPlan] { (activityPlans ?? []).filter { !$0.isCalendarMarker } }
    func calendarMarkers(on dates: [Date]) -> [ActivityPlan] {
        let keys = Set(dates.map { LocalDay.string($0) })
        return (activityPlans ?? []).filter { keys.contains($0.day) && $0.isCalendarMarker }
            .sorted { ($0.day,$0.id) < ($1.day,$1.id) }
    }
    var goalAssignments: [String: String]?
    var migratedActivityPlanner: Bool?
    // Optional for day books saved before habits were introduced.
    var habitIDs: [String]?
    var habitChecks: [String: Set<String>]?
    var focusLinks: [String: DayFocusLink]?
    var proGoalPreferences: [ProGoalPreference]?
    var proTemplates: [ProTemplates.Template]?

    // JSONDecoder can accept valid JSON containing unsafe numeric values.
    // Validate before exposing a decoded workspace to date math, array indexing,
    // or scheduling. This intentionally allows legacy names/resources and
    // optional fields, and never rewrites or resets the user's stored data.
    static func safeItem(_ item:Pastime)->Bool {
        (1...1440).contains(item.minutes) && (0...2).contains(item.energy)
    }

    var hasSafeLocalValues:Bool {
        func safeDate(_ date:Date)->Bool {
            let time=date.timeIntervalSince1970
            return time.isFinite && (-62_135_596_800...253_402_300_799).contains(time)
        }
        func safeEntry(_ entry:DayEntry)->Bool {
            Self.safeItem(entry.item) && safeDate(entry.start) && safeDate(entry.end) &&
                entry.end>=entry.start && (entry.loggedMinutes.map{(0...10080).contains($0)} ?? true)
        }
        guard (0...2).contains(energy),(0...24).contains(endHour),
              (0...59).contains(endMinute ?? 0),(endHour != 24 || (endMinute ?? 0)==0),
              (0...1440).contains(window),
              own.allSatisfy(Self.safeItem),queue.allSatisfy(Self.safeItem),
              last.map(Self.safeItem) ?? true,active.map(safeEntry) ?? true,
              history.allSatisfy(safeEntry),
              deadline.map(safeDate) ?? true,anchor.map(safeDate) ?? true
        else{return false}
        return (activityPlans ?? []).allSatisfy {plan in
            guard Self.safeItem(plan.item),plan.completedAt.map(safeDate) ?? true else{return false}
            guard let start=plan.startMinute else{return true}
            return (0..<1440).contains(start) && plan.item.minutes<=1440-start
        }
    }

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

    func hasHabitRecord(_ id: String, on date: Date) -> Bool {
        let calendar = Calendar.current
        return history.contains { $0.item.id == id && calendar.isDate($0.start, inSameDayAs: date) } ||
            (focusLinks ?? [:]).values.contains { $0.finished && $0.item.id == id && calendar.isDate($0.start, inSameDayAs: date) }
    }

    /// The displayed date and explicit intended value travel with a click.
    /// A delayed click cannot toggle a newly synchronized mark or mark the
    /// next day after midnight, and real recorded time cannot be unchecked.
    func settingTodayHabitMark(_ id: String, checked: Bool, displayedDay: String, now: Date) -> DayBook? {
        guard habitIDs?.contains(id) == true, displayedDay == LocalDay.string(now),
              !hasHabitRecord(id, on: now) else { return nil }
        var copy = self
        var checks = copy.habitChecks ?? [:]
        if checked { checks[id, default: []].insert(displayedDay) }
        else { checks[id]?.remove(displayedDay) }
        copy.habitChecks = checks
        return copy
    }

    /// Removing a custom shelf item is not deleting the user's calendar or
    /// time history. The embedded item in every existing plan/entry stays
    /// intact, as do goal attribution and past habit marks.
    func removingCatalogItem(_ expected: Pastime) -> DayBook? {
        guard own.filter({ $0.id == expected.id }) == [expected],
              active?.item.id != expected.id else { return nil }
        var copy = self
        copy.own.removeAll { $0.id == expected.id }
        copy.queue.removeAll { $0.id == expected.id }
        copy.hidden.remove(expected.id)
        copy.favorites.remove(expected.id)
        copy.setHabit(expected.id, enabled: false)
        return copy
    }

    func assigningGoal(to itemID: String, goalID: String?, replacing oldGoalID: String?) -> DayBook? {
        guard goalAssignments?[itemID] == oldGoalID else { return nil }
        var copy = self
        var links = goalAssignments ?? [:]
        links[itemID] = goalID
        copy.goalAssignments = links
        return copy
    }

    // A check records consistency only. Activity time still comes from history.
    func habitDays(since start: Date) -> [String: Set<String>] {
        let ids = Set(habitIDs ?? [])
        guard !ids.isEmpty else { return [:] }
        var days = habitChecks ?? [:]
        for entry in history where entry.start >= start && ids.contains(entry.item.id) {
            days[entry.item.id, default: []].insert(LocalDay.string(entry.start))
        }
        for link in (focusLinks ?? [:]).values where link.finished && link.start >= start && ids.contains(link.item.id) {
            days[link.item.id, default: []].insert(LocalDay.string(link.start))
        }
        return days
    }

    func plans(on date: Date) -> [ActivityPlan] {
        let day = LocalDay.string(date)
        return Self.orderedPlans((activityPlans ?? []).filter { $0.day == day && !$0.isCalendarMarker })
    }

    fileprivate static func orderedPlans(_ plans:[ActivityPlan])->[ActivityPlan] {
        plans.sorted { left, right in
            let leftMinute = left.startMinute ?? 1440
            let rightMinute = right.startMinute ?? 1440
            return leftMinute < rightMinute
        }
    }

    func canSchedule(_ plan: ActivityPlan, dayLimit: Int? = nil) -> Bool {
        guard (1...1440).contains(plan.item.minutes) else { return false }
        guard let start = plan.startMinute else { return true }
        guard (0..<1440).contains(start) else { return false }
        let end = start + plan.item.minutes
        guard end <= min(1440, dayLimit ?? dayEndMinutes) else { return false }
        return !(activityPlans ?? []).contains {
            guard $0.id != plan.id, $0.day == plan.day, $0.isOpen, let other = $0.startMinute else { return false }
            guard (0..<1440).contains(other),Self.safeItem($0.item),$0.item.minutes<=1440-other else{return true}
            return start < other + $0.item.minutes && other < end
        }
    }

    // Import follows the same occupied slots as a manual calendar edit.
    fileprivate func overlapsRecordedSlot(_ plan: ActivityPlan) -> Bool {
        guard let start = plan.startMinute else { return false }
        let end = start + plan.item.minutes
        if (activityPlans ?? []).contains(where: { other in
            guard other.day == plan.day, !other.isOpen, let time = other.startMinute else { return false }
            return start < time + other.item.minutes && time < end
        }) { return true }
        let cal = Calendar.current
        guard let active, let date = LocalDay.date(plan.day), let day = cal.dateInterval(of: .day, for: date),
              active.start < day.end, active.end > day.start else { return false }
        func minute(_ t: Date) -> Int { cal.component(.hour, from: t) * 60 + cal.component(.minute, from: t) }
        let first = active.start <= day.start ? 0 : minute(active.start)
        let last = active.end >= day.end ? 1440 : minute(active.end) + (cal.dateInterval(of: .minute, for: active.end)?.start == active.end ? 0 : 1)
        return first < last && first < end && start < last
    }

    func availableStart(on date: Date, minutes: Int, after earliest: Int) -> Int? {
        guard (1...1440).contains(minutes) else { return nil }
        let stop = dayEndMinutes
        var cursor = max(0, earliest)
        guard cursor <= stop - minutes else { return nil }
        for plan in plans(on: date) where plan.isOpen {
            guard let start = plan.startMinute else { continue }
            if cursor + minutes <= start { break }
            cursor = max(cursor, start + plan.item.minutes)
        }
        return cursor <= stop - minutes ? cursor : nil
    }

    @discardableResult
    mutating func savePlan(_ plan: ActivityPlan, dayLimit: Int? = nil) -> Bool {
        guard activityPlans?.contains(where: { $0.id == plan.id && $0.review != nil }) != true,
              canSchedule(plan, dayLimit: dayLimit) else { return false }
        var plans = activityPlans ?? []
        if let index = plans.firstIndex(where: { $0.id == plan.id }) { plans[index] = plan }
        else { plans.append(plan) }
        activityPlans = plans
        return true
    }

    /// Interactive edits must compare the original snapshot, not just its ID.
    /// A remote completion, move or deletion while the editor is open is not
    /// permission to overwrite or recreate that plan.
    func canEditPlan(_ proposed:ActivityPlan,replacing expected:ActivityPlan?,dayLimit:Int?=nil)->Bool {
        let existing=(activityPlans ?? []).filter{$0.id==proposed.id}
        guard !proposed.isCalendarMarker, expected?.isCalendarMarker != true, proposed.isOpen,Self.safeItem(proposed.item),active?.planID != proposed.id,
              !hasRecordedPlan(proposed.id) else{return false}
        if let expected {
            guard expected.id==proposed.id,expected.isOpen,existing==[expected] else{return false}
        } else {guard existing.isEmpty else{return false}}
        return canSchedule(proposed,dayLimit:dayLimit)
    }

    func editingPlan(_ proposed: ActivityPlan, replacing expected: ActivityPlan?, dayLimit: Int? = nil) -> DayBook? {
        guard canEditPlan(proposed,replacing:expected,dayLimit:dayLimit) else{return nil}
        var copy=self
        return copy.savePlan(proposed,dayLimit:dayLimit) ? copy:nil
    }

    /// Interactive scheduling is different from restoring historical synced
    /// data. Every editor, including Today and a stale modal, must reject a
    /// destination that already elapsed or overlaps a recorded/active slot.
    func canEditFuturePlan(_ proposed: ActivityPlan, replacing expected: ActivityPlan?,
                           dayLimit: Int? = nil, now: Date) -> Bool {
        guard let date = LocalDay.date(proposed.day), LocalDay.string(date) == proposed.day,
              PlannerCalendarGeometry.earliestManualMinute(date: date, now: now) != nil,
              canEditPlan(proposed, replacing: expected, dayLimit: dayLimit) else { return false }
        if proposed.startMinute != nil {
            return PlannerCalendarGeometry.slotAvailable(proposed, in: self, date: date, now: now)
        }
        // An undated time on today's day does not claim an elapsed slot.
        return true
    }

    func editingFuturePlan(_ proposed: ActivityPlan, replacing expected: ActivityPlan?,
                           dayLimit: Int? = nil, now: Date) -> DayBook? {
        guard canEditFuturePlan(proposed, replacing: expected, dayLimit: dayLimit, now: now) else { return nil }
        return editingPlan(proposed, replacing: expected, dayLimit: dayLimit)
    }

    func removingPlan(_ expected: ActivityPlan)->DayBook? {
        let matching=(activityPlans ?? []).filter{$0.id==expected.id}
        guard expected.isOpen,matching==[expected],active?.planID != expected.id else{return nil}
        var copy=self
        copy.activityPlans?.removeAll{$0.id==expected.id}
        return copy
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
        ranked(items, minutes: remaining(now), energy: energy)
    }

    private func ranked(_ items: [Pastime], minutes: Int, energy: Int) -> [Pastime] {
        let recent = Set(history.suffix(4).map { $0.item.id })
        func score(_ item: Pastime) -> Int {
            let preference = (interests.contains(item.category) ? 4 : 0) + (favorites.contains(item.id) ? 2 : 0)
            let fit = (item.energy == energy ? 3 : 0) + (item.minutes >= minutes / 3 ? 1 : 0)
            return preference + fit - (recent.contains(item.id) ? 10 : 0)
        }
        return items.filter {
            $0.energy <= energy && $0.minutes <= minutes && !hidden.contains($0.id)
                && ($0.resource == "none" || resources.contains($0.resource))
        }.sorted { score($0) > score($1) }
    }

    // Only the picker uses this short list. Its time and energy choices never reset the saved day.
    func suggestions(from choices: [Pastime], minutes: Int, energy: Int, excluding skipped: Set<String>) -> [Pastime] {
        let available = choices.filter { !skipped.contains($0.id) }
        let matches = ranked(available, minutes: minutes, energy: energy)
        var categories = Set<String>()
        var first = [Pastime](), rest = [Pastime]()
        for item in matches {
            if first.count < 3 && categories.insert(item.category).inserted {
                first.append(item)
            } else {
                rest.append(item)
            }
        }
        return first + rest
    }

    func todayChoices(_ items: [Pastime], upTo: Int? = nil, now: Date) -> [Pastime] {
        let available = max(0, Int(dayEnd(now).timeIntervalSince(now) / 60))
        let minutes = min(upTo ?? available, available)
        // Quick starts are unplanned. A pending activity must be launched with its plan ID.
        let pending = Set(plans(on: now).filter { $0.isOpen }.map { $0.item.id })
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

    /// One authoritative eligibility check for Today, history, catalog and
    /// calendar actions. Never allow an early or stale click to overrun a
    /// scheduled appointment. Only the current fixed slot can run after cutoff.
    func canBeginTodayChoice(_ item:Pastime,now:Date,planID:String?=nil,alignToMinute:Bool=false)->Bool {
        guard active==nil,(1...1440).contains(item.minutes) else{return false}
        let agenda=DayAgenda(self,date:now,now:now)
        if let planID {
            guard let plan=agenda.pending.first(where:{$0.id==planID}),plan.item.id==item.id,
                  !hasRecordedPlan(planID),
                  (activityPlans ?? []).filter({ $0.id == planID }).count == 1 else{return false}
        }
        if alignToMinute {
            guard let planID,let due=agenda.current,due.id==planID,
                  let start=due.startMinute,agenda.start>=start,
                  agenda.start+item.minutes<=min(1440,start+due.item.minutes),
                  let day=Calendar.current.dateInterval(of:.day,for:now),
                  let minute=Calendar.current.dateInterval(of:.minute,for:now)?.start
            else{return false}
            let plannedEnd = agenda.start + item.minutes
            // Two independently synced fixed events can overlap. A timer
            // for the selected event may never consume a different event's
            // time, even while the selected event itself still has time left.
            let conflict = agenda.plans.contains { other in
                guard other.id != due.id, other.isOpen, let otherStart = other.startMinute else { return false }
                guard (0..<1440).contains(otherStart), Self.safeItem(other.item),
                      other.item.minutes <= 1440 - otherStart else { return true }
                return agenda.start < otherStart + other.item.minutes && otherStart < plannedEnd
            }
            return !conflict && minute.addingTimeInterval(Double(item.minutes*60))<=day.end
        }
        return item.minutes<=agenda.freeNow
    }

    @discardableResult
    mutating func beginTodayChoice(_ item: Pastime, now: Date, goalID: String? = nil, planID: String? = nil,
                                   alignToMinute: Bool = false) -> Bool {
        guard canBeginTodayChoice(item,now:now,planID:planID,alignToMinute:alignToMinute) else{return false}
        let start = alignToMinute ? Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now : now
        let finish = start.addingTimeInterval(Double(item.minutes * 60))
        guard active == nil, finish > now else { return false }
        if let planID {
            guard let plan = plans(on: now).first(where: { $0.id == planID }),
                  plan.isOpen, plan.item.id == item.id else { return false }
            // Only a due fixed slot may run beyond the automatic cutoff.
            // Keep the user's recommendation window and deadline untouched.
            if let minute = plan.startMinute, alignToMinute, finish > dayEnd(now) {
                let cal = Calendar.current
                let current = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
                guard minute <= current, current + item.minutes <= min(1440, minute + plan.item.minutes),
                      let day = cal.dateInterval(of: .day, for: now), finish <= day.end else { return false }
                active = DayEntry(item: item, start: now, end: finish, goalID: goalID, planID: planID)
                queue.removeAll { $0.id == item.id }
                last = nil
                return true
            }
        }
        guard dayEnd(now) >= finish else { return false }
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

    /// A UI action is bound to the activity it displayed. A stale menu
    /// or button must never finish a different activity that just started.
    func finishing(expectedID: String, now: Date) -> DayBook? {
        guard active?.id == expectedID, !history.contains(where: { $0.id == expectedID }) else { return nil }
        var copy = self
        copy.finish(now)
        return copy
    }

    private func hasRecordedPlan(_ id: String) -> Bool {
        history.contains { $0.planID == id } ||
            (focusLinks?.values.contains { $0.planID == id } ?? false)
    }

    /// The older one-click time editor must agree with the review about
    /// already recorded activity. A legacy/synced open flag alone is not
    /// enough to permit adding a second completion for the same plan.
    func canRecordPlan(_ plan: ActivityPlan, now: Date) -> Bool {
        guard !plan.isCalendarMarker, plan.isOpen, plan.day <= LocalDay.string(now),
              let date = LocalDay.date(plan.day), LocalDay.string(date) == plan.day,
              active?.planID != plan.id, !hasRecordedPlan(plan.id),
              let matches = activityPlans?.filter({ $0.id == plan.id }),
              matches == [plan] else { return false }
        return true
    }

    @discardableResult
    mutating func recordPlan(_ planID: String, minutes: Int, goalID: String?, now: Date) -> Bool {
        guard (0...1440).contains(minutes), var plans = activityPlans,
              let index = plans.firstIndex(where: { $0.id == planID }),
              canRecordPlan(plans[index], now: now),
              let date = LocalDay.date(plans[index].day) else { return false }
        let start = Calendar.current.isDate(date, inSameDayAs: now) ? now : date
        // The sync key includes the record kind. Use one entry key per plan,
        // even when two devices both backfill the same day at midnight.
        // Never reuse an unrelated entry ID supplied by an imported file.
        let entryID = history.contains { $0.id == planID } ? UUID().uuidString : planID
        history.append(DayEntry(id: entryID, item: plans[index].item, start: start, end: start,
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

    // A render-only caller may supply the already sorted plans for this
    // date from its immutable visible-calendar snapshot. Mutating paths
    // still read the live book and validate their original records.
    init(_ book: DayBook, date: Date, now: Date, displayPlans:[ActivityPlan]?=nil) {
        let calendar = Calendar.current
        let same = calendar.isDate(date, inSameDayAs: now)
        let earlier = calendar.compare(date, to: now, toGranularity: .day) == .orderedAscending
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let stop = book.dayEndMinutes
        let first = earlier ? stop : same ? min(minute, stop) : 0
        partialMinute = calendar.dateInterval(of: .minute, for: now)?.start != now
        today = same
        past = earlier
        let all = displayPlans?.filter { !$0.isCalendarMarker } ?? book.plans(on: date)
        plans = all
        let open = all.filter { $0.isOpen && $0.id != book.active?.planID }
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
            guard let time = plan.startMinute,(0..<1440).contains(time),
                  DayBook.safeItem(plan.item),plan.item.minutes<=1440-time else { continue }
            let finish = time + plan.item.minutes
            if earlier || (same && finish <= minute) {
                // Calendar imports have no attendance evidence. Keep them available for review.
                if !plan.id.hasPrefix("ics-") { late.append(plan) }
                continue
            }
            if time <= minute && same { running = plan }
            else { future.append(plan) }
            if cursor < min(time, stop) { intervals.append(cursor..<min(time, stop)) }
            cursor = min(stop, max(cursor, finish))
        }
        if cursor < stop { intervals.append(cursor..<stop) }
        // The current manual block follows the wall clock. Gaps and capacity
        // above still stop at the recommendation cutoff.
        start = running == nil ? first : minute
        end = max(stop, running.map { min(1440, ($0.startMinute ?? 0) + $0.item.minutes) } ?? stop)
        missed = late
        current = running
        upcoming = future
        gaps = intervals
        capacity = stop - first
        // Elapsed but unmarked plans belong to the evening review. They
        // are not automatically unfinished work that must be repeated today.
        // Count only scheduled time still ahead and unscheduled open tasks.
        // If a user explicitly moves an old plan, it re-enters this budget.
        needed = stop - first - intervals.reduce(0) { $0 + $1.count }
            + loose.filter{!same || !book.reviewable($0,now:now)}.reduce(0) { $0 + $1.item.minutes }
    }
}

// Date-only keys and wall-clock minutes keep the schedule local on both devices.
struct SharedPlan: Codable {
    static let maxBytes = 4 * 1024 * 1024
    static let maxPlans = 2000
    var format = "focuselle-plan-1"
    let plans: [ActivityPlan]

    static func read(_ data: Data) throws -> SharedPlan {
        guard data.count <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let file = try JSONDecoder().decode(Self.self, from: data)
        guard file.format == "focuselle-plan-1" else { throw CocoaError(.fileReadCorruptFile) }
        guard file.plans.count <= maxPlans else { throw CocoaError(.fileReadTooLarge) }
        return file
    }

    static func export(from book: DayBook, today: String) throws -> Data {
        let plans = book.scheduledPlans.filter { $0.isOpen && $0.day >= today }
        guard plans.count <= maxPlans else { throw CocoaError(.fileReadTooLarge) }
        let data = try JSONEncoder().encode(Self(plans: plans))
        guard data.count <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        return data
    }

    struct Preview: Equatable {
        fileprivate(set) var additions: [ActivityPlan] = []
        fileprivate(set) var newItems: [Pastime] = []
        fileprivate(set) var duplicates = 0
        fileprivate(set) var conflicts = 0
        fileprivate(set) var inactive = 0

        func applying(to book: DayBook) -> DayBook {
            guard !additions.isEmpty else { return book }
            var result = book
            result.activityPlans = (book.activityPlans ?? []) + additions
            result.own.append(contentsOf: newItems)
            return result
        }
    }

    // A real import captures both the calendar day and the earliest available
    // minute; the date-only overload is kept for historical fixture replay.
    func preview(for book: DayBook, catalog: DayCatalog, now: Date) throws -> Preview {
        let today = LocalDay.string(now)
        let earliest = PlannerCalendarGeometry.earliestManualMinute(date: now, now: now)
        return try preview(for: book, catalog: catalog, today: today, earliestTodayMinute: earliest)
    }

    func preview(for book: DayBook, catalog: DayCatalog, today: String, earliestTodayMinute: Int? = nil) throws -> Preview {
        guard format == "focuselle-plan-1", plans.count <= Self.maxPlans else { throw CocoaError(.fileReadCorruptFile) }
        var preview = Preview()
        var schedule = book
        var ids = Set((book.activityPlans ?? []).map(\.id))
        let builtIns = Set(catalog.items.map(\.id))
        let categories = Set(catalog.items.map(\.category))
        let resources = Set(catalog.items.map(\.resource))
        var itemIDs = builtIns.union(book.own.map(\.id))
        var days = Set<String>()
        for plan in plans {
            let item = plan.item
            if days.insert(plan.day).inserted {
                guard plan.day.utf8.count == 10, let date = LocalDay.date(plan.day),
                      LocalDay.string(date) == plan.day else { throw CocoaError(.fileReadCorruptFile) }
            }
            // Invalid fields reject the whole file, even on a duplicate or an expired day.
            guard Self.validID(plan.id), Self.validID(item.id),
                  plan.startMinute.map({ (0..<1440).contains($0) }) ?? true,
                  (1...1440).contains(item.minutes), (0...2).contains(item.energy),
                  categories.contains(item.category), resources.contains(item.resource),
                  item.name.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? builtIns.contains(item.id)
            else { throw CocoaError(.fileReadCorruptFile) }
            let elapsedToday = plan.day == today && plan.startMinute.map { $0 < (earliestTodayMinute ?? 0) } == true
            if plan.isCalendarMarker || !plan.isOpen || plan.day < today || elapsedToday {
                preview.inactive += 1
            } else if ids.contains(plan.id) {
                preview.duplicates += 1
            } else if !schedule.canSchedule(plan, dayLimit: 1440) || book.overlapsRecordedSlot(plan) {
                preview.conflicts += 1
            } else {
                ids.insert(plan.id)
                if schedule.activityPlans == nil { schedule.activityPlans = [] }
                schedule.activityPlans?.append(plan)
                preview.additions.append(plan)
                if itemIDs.insert(item.id).inserted { preview.newItems.append(item) }
            }
        }
        return preview
    }

    private static func validID(_ value: String) -> Bool {
        value.utf8.count <= 128 && value.wholeMatch(of: #/[a-zA-Z0-9_-]+/#) != nil
    }
}

/// Wall-clock openings and the original plan budget are different quantities.
/// Untimed items add to the budget without reserving a specific interval.
struct TodayOverview {
    let plannedMinutes: Int
    let openings: [Range<Int>]
    let goal: PersonalGoal?

    init(agenda: DayAgenda, goals: [PersonalGoal], activeID: String?, assignments: [String: String]) {
        plannedMinutes = Self.minutes(in: agenda.plans)
        openings = agenda.gaps.map(agenda.schedulable).filter { !$0.isEmpty }
        if let active = goals.first(where: { $0.id == activeID }) {
            goal = active
        } else if goals.count <= 1 {
            goal = goals.first
        } else {
            let linked = Set(agenda.plans.compactMap { plan in
                plan.review?.outcome == .skipped ? nil : assignments[plan.item.id]
            })
            let candidates = goals.filter { linked.contains($0.id) }
            goal = candidates.count == 1 ? candidates.first : nil
        }
    }

    static func minutes(in plans: [ActivityPlan]) -> Int {
        plans.reduce(0) { $0 + ((1...1440).contains($1.item.minutes) ? $1.item.minutes : 0) }
    }
}

/// Elapsed time is the union of recorded intervals. Duration-only records
/// have no reliable position on the timeline and are shown separately.
struct TodayTimeSummary {
    let measured: TimeInterval
    let manual: TimeInterval
    let legacy: TimeInterval
    let overlap: TimeInterval
    let planned: Int
    let completed: Int
    let assumed: Int
    var counted:Int {completed+assumed}
    let count: Int
    let partial: Int
    let skipped: Int

    init(book: DayBook, sessions: [FocusSession], activity: [GoalActivitySegment],
         now: Date, calendar: Calendar = .current, date: Date? = nil) {
        let selected = date ?? now
        let start = calendar.startOfDay(for: selected)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let cutoff = max(start, min(dayEnd, now))
        let range = DateInterval(start: start, end: cutoff)
        let key = LocalDay.string(selected, timeZone: calendar.timeZone)
        let plans = book.scheduledPlans.filter { $0.day == key }
        planned = TodayOverview.minutes(in: plans)
        // Explicit reviews are authoritative. Legacy completions have only
        // completedAt. A skipped/partial review never counts as done.
        completed = plans.filter(\.isDone).count
        assumed = book.assumedCompletions(on:selected,now:now,calendar:calendar).count
        partial = plans.filter { $0.review?.outcome == .partial }.count
        skipped = plans.filter { $0.review?.outcome == .skipped }.count
        count = plans.count
        var spans = [FocusSpan]()
        var logged = 0.0, historical = 0.0
        var entries = Set<String>(), seen = Set<String>()
        func add(_ from: Date, _ to: Date) {
            guard from < cutoff, to > start, to > from else { return }
            spans.append(FocusSpan(start: max(from, start), end: min(to, cutoff)))
        }
        for entry in book.history where entries.insert(entry.id).inserted {
            if entry.loggedMinutes != nil {
                if entry.start >= start && entry.start < dayEnd && entry.start <= now { logged += entry.duration }
            } else { add(entry.start, entry.end) }
        }
        if let active = book.active, !entries.contains(active.id) { add(active.start, active.end) }
        for session in sessions where seen.insert(session.id).inserted {
            // goalProgressSessions can contain synthetic mirrors of DayEntry.
            if session.isRecordedActivityTime || session.id.hasPrefix("activity-") { continue }
            if session.isManual {
                if session.localDay == key { logged += session.focusSeconds }
                continue
            }
            if let exact = session.focusSpans {
                for span in exact { add(span.start, span.end) }
                if session.localDay == key { historical += session.legacyFocusSeconds ?? 0 }
            } else if session.localDay == key { historical += session.focusSeconds }
        }
        for segment in activity { add(segment.start, segment.end) }
        measured = FocusSpan.unionSeconds(spans, within: range)
        overlap = max(0, spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } - measured)
        manual = logged
        legacy = historical
    }
}


/// Quick menu actions reuse the same authoritative calendar validation as drag and editor.
enum DailyMenuPlan {
    static func next(in book: DayBook, now: Date) -> ActivityPlan? {
        let key = LocalDay.string(now)
        let minute = PlannerCalendarGeometry.earliestManualMinute(date: now, now: now) ?? 1440
        let recorded = Set(book.history.compactMap(\.planID)).union((book.focusLinks ?? [:]).values.filter(\.finished).compactMap(\.planID))
        let plans = book.scheduledPlans.filter {
            $0.isOpen && $0.id != book.active?.planID && !recorded.contains($0.id) && $0.day >= key && $0.startMinute != nil
        }
        // A running or elapsed slot is not the next event; do not offer to move it.
        return plans.filter { plan in
            guard let start = plan.startMinute else { return false }
            return plan.day > key || start >= minute
        }.sorted { ($0.day, $0.startMinute ?? 1440, $0.id) < ($1.day, $1.startMinute ?? 1440, $1.id) }.first
    }

    static func tomorrow(_ plan: ActivityPlan, in book: DayBook, now: Date) -> ActivityPlan? {
        guard plan.day == LocalDay.string(now), let minute = plan.startMinute,
              let date = Calendar.current.date(byAdding: .day, value: 1, to: now),
              next(in: book, now: now) == plan else { return nil }
        return PlannerCalendarGeometry.moved(plan, in: book, to: date, minute: minute, now: now)
    }
}

/// A real date-based review, not a fictional total of presumed completion.
struct DailyRecap {
    struct Point: Identifiable {
        let date: Date
        let measured: TimeInterval
        var id: Date { date }
    }
    let summary: TodayTimeSummary
    let recent: [Point]
    let sameDayLastWeek: TimeInterval?
    init(book: DayBook, sessions: [FocusSession], activity: [GoalActivitySegment],
         date: Date, now: Date, calendar: Calendar = .current) {
        func day(_ offset: Int) -> Date? { calendar.date(byAdding: .day, value: offset, to: date) }
        func summaryFor(_ value: Date) -> TodayTimeSummary {
            TodayTimeSummary(book: book, sessions: sessions, activity: activity,
                             now: now, calendar: calendar, date: value)
        }
        summary = summaryFor(date)
        recent = (-6...0).compactMap { offset in
            guard let value = day(offset) else { return nil }
            return .init(date: value, measured: summaryFor(value).measured)
        }
        if let previous = day(-7) {
            let time = summaryFor(previous)
            sameDayLastWeek = time.measured > 0 ? time.measured : nil
        } else { sameDayLastWeek = nil }
    }
}

// Calendar geometry and typed time input are Foundation-only so the exact
// native planner logic can be regression-tested without a display server.
func plannedTime(_ minute: Int) -> String {
    String(format: "%02d:%02d", minute / 60 % 24, minute % 60)
}

enum PlannerCalendarMode: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var key: String { "plannerCalendarMode"+rawValue.capitalized }
}

/// A single, immutable render snapshot of the visible dates. Grouping the
/// whole history separately in every timeline column and header used to
/// repeat even while dragging. Retain only the days currently on screen.
struct CalendarVisiblePlans {
    private let grouped:[String:[ActivityPlan]]

    init(_ book:DayBook,dates:[Date]) {
        let visible=Set(dates.map{LocalDay.string($0)})
        var result=[String:[ActivityPlan]]()
        for plan in book.activityPlans ?? [] where visible.contains(plan.day) && !plan.isCalendarMarker {
            result[plan.day,default:[]].append(plan)
        }
        grouped=result.mapValues(DayBook.orderedPlans)
    }

    func plans(on date:Date)->[ActivityPlan] {
        grouped[LocalDay.string(date)] ?? []
    }
}

enum PlannerCalendarGeometry {
    static func days(_ date: Date, mode: PlannerCalendarMode, calendar: Calendar) -> [Date] {
        switch mode {
        case .day: return [calendar.startOfDay(for: date)]
        case .week:
            let first=calendar.dateInterval(of:.weekOfYear,for:date)?.start ?? calendar.startOfDay(for:date)
            return (0..<7).compactMap { calendar.date(byAdding:.day,value:$0,to:first) }
        case .month:
            let first=calendar.dateInterval(of:.month,for:date)?.start ?? calendar.startOfDay(for:date)
            let offset=(calendar.component(.weekday,from:first)-calendar.firstWeekday+7)%7
            let count=calendar.range(of:.day,in:.month,for:first)?.count ?? 31
            let cells=((offset+count+6)/7)*7
            return (0..<cells).compactMap { calendar.date(byAdding:.day,value:$0-offset,to:first) }
        }
    }

    struct Placement: Identifiable {
        let plan: ActivityPlan
        let start: Int
        let end: Int
        var lane: Int
        var lanes: Int
        var id: String { plan.id }
    }
    // Connected overlapping groups get separate lanes, not hidden events.
    static func placements(_ plans: [ActivityPlan]) -> [Placement] {
        let items=plans.compactMap { p -> Placement? in
            guard let start=p.startMinute,(0..<1440).contains(start),p.item.minutes>0 else {return nil}
            return .init(plan:p,start:start,end:min(1440,start+min(1440,p.item.minutes)),lane:0,lanes:1)
        }.sorted { a,b in
            a.start == b.start ? (a.end == b.end ? a.id<b.id : a.end>b.end) : a.start<b.start
        }
        var result=[Placement](), cluster=[Placement](), ends=[Int](), maxEnd=0
        func flush() {
            let count=max(1,ends.count)
            result += cluster.map { var item=$0;item.lanes=count;return item }
            cluster=[];ends=[];maxEnd=0
        }
        for var item in items {
            if !cluster.isEmpty && item.start>=maxEnd {flush()}
            if let lane=ends.firstIndex(where:{$0<=item.start}) {item.lane=lane;ends[lane]=item.end}
            else {item.lane=ends.count;ends.append(item.end)}
            maxEnd=max(maxEnd,item.end);cluster.append(item)
        }
        flush()
        return result
    }

    static func initialHour(selected:Date,now:Date,starts:[Int],calendar:Calendar = .current)->Int {
        let minute=calendar.isDate(selected,inSameDayAs:now) ?
            calendar.component(.hour,from:now)*60+calendar.component(.minute,from:now) :
            (starts.min() ?? 9*60)
        return max(0,min(22,minute/60-1))
    }

    /// A preview has its own destination, even when the ordinary calendar
    /// opens on the current hour or the first event of the day.
    static func previewHour(minute:Int)->Int {
        max(0,min(22,max(0,min(1439,minute))/60-1))
    }

    static func destinationMinute(y: CGFloat, hourHeight: CGFloat) -> Int {
        guard y.isFinite,y>=0,hourHeight.isFinite,hourHeight>0 else {return -1}
        let minute=Int(floor(max(0,min(1440,y/hourHeight*60))/15))*15
        return minute<1440 ? minute : -1
    }
    struct DragTarget:Equatable {
        let dayIndex:Int
        let minute:Int
    }
    // Preserve the grab offset within the event. The drop is based on the
    // movement of the original start, not the mouse location inside it.
    static func dragTarget(pointerX:CGFloat,translationY:CGFloat,originalStart:Int,
                           gutter:CGFloat,columnWidth:CGFloat,dayCount:Int,hourHeight:CGFloat)->DragTarget? {
        guard pointerX.isFinite,translationY.isFinite,gutter.isFinite,hourHeight.isFinite,columnWidth.isFinite,
              hourHeight>0,columnWidth>0,(1...7).contains(dayCount),(0..<1440).contains(originalStart),
              pointerX>=gutter,pointerX<gutter+CGFloat(dayCount)*columnWidth else{return nil}
        let column=Int((pointerX-gutter)/columnWidth)
        let raw=CGFloat(originalStart)+translationY/hourHeight*60
        guard raw>=(-7.5),raw<1440 else{return nil}
        let minute=Int((raw/15).rounded())*15
        guard (0..<1440).contains(minute),column<dayCount else{return nil}
        return .init(dayIndex:column,minute:minute)
    }
    // Manual calendar entries may use remaining civil-day time after the
    // configured workday cutoff, but never retroactively create a plan.
    // Automatic recommendations still respect the preferred workday.
    static func earliestManualMinute(date:Date,now:Date)->Int? {
        let calendar=Calendar.current
        guard calendar.startOfDay(for:date)>=calendar.startOfDay(for:now) else{return nil}
        guard calendar.isDate(date,inSameDayAs:now) else{return 0}
        let minute=calendar.component(.hour,from:now)*60+calendar.component(.minute,from:now)
        return min(1440,minute+(calendar.dateInterval(of:.minute,for:now)?.start==now ? 0:1))
    }
    static func manualGaps(_ book:DayBook,date:Date,now:Date,excludingID:String?=nil,
                           displayPlans:[ActivityPlan]?=nil)->[Range<Int>] {
        let cal=Calendar.current
        guard let earliest=earliestManualMinute(date:date,now:now),earliest<1440 else{return []}
        var occupied=(displayPlans ?? book.plans(on:date)).compactMap { plan -> Range<Int>? in
            guard plan.id != excludingID,let start=plan.startMinute,(0..<1440).contains(start),plan.item.minutes>0 else{return nil}
            return start..<min(1440,start+min(1440,plan.item.minutes))
        }
        if let active=book.active,let day=cal.dateInterval(of:.day,for:date),
           active.start<day.end,active.end>day.start {
            func wallMinute(_ t:Date)->Int {
                cal.component(.hour,from:t)*60+cal.component(.minute,from:t)
            }
            let start=active.start<=day.start ? 0:wallMinute(active.start)
            let end=active.end>=day.end ? 1440:min(1440,wallMinute(active.end)+(cal.dateInterval(of:.minute,for:active.end)?.start==active.end ? 0:1))
            if start<end {occupied.append(start..<end)}
        }
        var result=[Range<Int>](),cursor=earliest
        for range in occupied.sorted(by:{$0.lowerBound<$1.lowerBound}) {
            if cursor<range.lowerBound {result.append(cursor..<range.lowerBound)}
            cursor=max(cursor,range.upperBound)
        }
        if cursor<1440 {result.append(cursor..<1440)}
        return result
    }
    static func availableMinute(in cell:Range<Int>,gaps:[Range<Int>])->Int? {
        for gap in gaps {
            let start=max(cell.lowerBound,gap.lowerBound),end=min(cell.upperBound,gap.upperBound)
            if start<end {return start}
        }
        return nil
    }
    static func slotAvailable(_ plan:ActivityPlan,in book:DayBook,date:Date,now:Date) -> Bool {
        guard let minute=plan.startMinute,plan.day==LocalDay.string(date),
              book.canSchedule(plan,dayLimit:1440),book.active?.planID != plan.id else{return false}
        return manualGaps(book,date:date,now:now,excludingID:plan.id).contains{ $0.contains(minute) && minute+plan.item.minutes<=$0.upperBound }
    }
    static func moved(_ original:ActivityPlan, in book:DayBook, to date:Date, minute:Int, now:Date) -> ActivityPlan? {
        guard let live=(book.activityPlans ?? []).first(where:{$0.id==original.id}),
              live==original,live.isOpen,book.active?.planID != live.id,
              (0..<1440).contains(minute),live.item.minutes<=1440-minute else {return nil}
        var result=live;result.day=LocalDay.string(date);result.startMinute=minute
        guard book.canEditFuturePlan(result,replacing:live,dayLimit:1440,now:now) else{return nil}
        return result
    }
}

/// Reversal of one explicit calendar drag. The snapshot is invalidated if
/// another device edits the event, it becomes active/completed, or the old
/// slot is no longer available. Undo never deletes or displaces another plan.
struct CalendarMoveUndo:Equatable {
    let original:ActivityPlan
    let moved:ActivityPlan

    func restoring(in book:DayBook,now:Date)->DayBook? {
        guard original.id==moved.id,original.isOpen,moved.isOpen,original != moved,
              let minute=original.startMinute,let date=LocalDay.date(original.day),
              let candidate=PlannerCalendarGeometry.moved(moved,in:book,to:date,minute:minute,now:now),
              candidate==original else{return nil}
        return book.editingPlan(original,replacing:moved,dayLimit:1440)
    }
}

enum CalendarQuickPlan {
    static func canonical(_ title:String)->String {
        title.trimmingCharacters(in:.whitespacesAndNewlines)
            .folding(options:[.caseInsensitive,.diacriticInsensitive],locale:.current)
    }
    static func endMinute(_ raw:String)->Int? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if value == "24:00" || planMinute(value)==0 { return 1440 }
        return planMinute(value)
    }
    static func displayTime(_ minute:Int)->String {plannedTime(minute)}
    static func formatTyping(_ raw:String,previous:String?=nil)->String {
        guard !raw.contains(":"),!raw.isEmpty,raw.allSatisfy({$0.isASCII && $0.isNumber}) else{return raw}
        if raw.count==4 {return String(raw.prefix(2))+":"+String(raw.suffix(2))}
        if raw.count==3 {
            if let hour=Int(raw.prefix(2)),hour<=24 {return String(raw.prefix(2))+":"+String(raw.suffix(1))}
            if let minute=planMinute(raw) {return displayTime(minute)}
        }
        // Add the separator as soon as both hour digits are entered. A
        // deliberate backspace over the colon must not reinsert it.
        if raw.count==2,let hour=Int(raw),hour<=24,previous.map({$0.count<raw.count}) ?? false {
            return raw+":"
        }
        return raw
    }

    static func suggestions(query:String,items:[Pastime],book:DayBook,date:Date,now:Date,title:(Pastime)->String)->[Pastime] {
        let term=canonical(query)
        guard !term.isEmpty else{return []}
        // Normalize each title only once per keystroke. Repeating locale
        // folding in every sort comparison becomes expensive for large shelves.
        let candidates=items.compactMap { item -> (item:Pastime,key:String)? in
            guard !book.hidden.contains(item.id) else{return nil}
            let key=canonical(title(item))
            return key.contains(term) ? (item,key):nil
        }
        // A unique or empty match needs no history scan or sorting.
        guard candidates.count>1 else{return candidates.map{$0.item}}
        let cutoff=Calendar.current.date(byAdding:.day,value:-30,to:now) ?? now
        let first=LocalDay.string(cutoff),last=LocalDay.string(now)
        let records=book.history.filter{$0.end>=cutoff && $0.end<=now}
        let loggedPlans=Set(records.compactMap(\.planID))
        var counts=[String:Int]()
        for record in records{counts[record.item.id,default:0]+=1}
        for plan in book.scheduledPlans where plan.day>=first && plan.day<=last && !loggedPlans.contains(plan.id) {
            counts[plan.item.id,default:0]+=1
        }
        let queued=Set(book.plans(on:date).filter{$0.startMinute==nil && $0.isOpen}.map{$0.item.id})
        var seen=Set<String>()
        return candidates.sorted{ a,b in
                let ta=a.key,tb=b.key
                let ea=ta==term,eb=tb==term
                if ea != eb{return ea}
                let pa=ta.hasPrefix(term),pb=tb.hasPrefix(term)
                if pa != pb{return pa}
                let qa=queued.contains(a.item.id),qb=queued.contains(b.item.id)
                if qa != qb{return qa}
                let ca=counts[a.item.id,default:0],cb=counts[b.item.id,default:0]
                if ca != cb{return ca>cb}
                return ta==tb ? a.item.id<b.item.id:ta<tb
            }.filter{seen.insert($0.key).inserted}.prefix(4).map{$0.item}
    }

    struct Result {let book:DayBook;let plan:ActivityPlan}
    private struct Proposal {let plan:ActivityPlan;let original:ActivityPlan?;let newItem:Pastime?}

    /// Called repeatedly by the editor's enabled state. Validate without
    /// cloning/mutating the entire day book or building a second history list.
    static func canMake(name:String,selectedID:String?,start:Int,end:Int,date:Date,book:DayBook,
                        items:[Pastime],now:Date,newCategory:String="work",title:(Pastime)->String)->Bool {
        guard (0..<1440).contains(start),end>start,end<=1440 else{return false}
        return proposal(name:name,selectedID:selectedID,start:start,duration:end-start,date:date,book:book,items:items,now:now,newCategory:newCategory,title:title) != nil
    }

    static func make(name:String,selectedID:String?,start:Int,end:Int,date:Date,book:DayBook,
                     items:[Pastime],now:Date,newCategory:String="work",title:(Pastime)->String)->Result? {
        guard (0..<1440).contains(start),end>start,end<=1440 else{return nil}
        guard let draft=proposal(name:name,selectedID:selectedID,start:start,duration:end-start,date:date,book:book,items:items,now:now,newCategory:newCategory,title:title),
              var result=book.editingPlan(draft.plan,replacing:draft.original,dayLimit:1440) else{return nil}
        if let item=draft.newItem {result.own.insert(item,at:0)}
        return .init(book:result,plan:draft.plan)
    }

    static func canMakeUntimed(name:String,selectedID:String?,duration:Int,date:Date,book:DayBook,
                               items:[Pastime],now:Date,newCategory:String="work",title:(Pastime)->String)->Bool {
        proposal(name:name,selectedID:selectedID,start:nil,duration:duration,date:date,book:book,items:items,now:now,newCategory:newCategory,title:title) != nil
    }

    static func makeUntimed(name:String,selectedID:String?,duration:Int,date:Date,book:DayBook,
                            items:[Pastime],now:Date,newCategory:String="work",title:(Pastime)->String)->Result? {
        guard let draft=proposal(name:name,selectedID:selectedID,start:nil,duration:duration,date:date,book:book,items:items,now:now,newCategory:newCategory,title:title),
              var result=book.editingFuturePlan(draft.plan,replacing:draft.original,dayLimit:1440,now:now) else{return nil}
        if let item=draft.newItem {result.own.insert(item,at:0)}
        return .init(book:result,plan:draft.plan)
    }

    private static func proposal(name:String,selectedID:String?,start:Int?,duration:Int,date:Date,book:DayBook,
                                items:[Pastime],now:Date,newCategory:String,title:(Pastime)->String)->Proposal? {
        let trimmed=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty,trimmed.utf8.count<=1024,(1...1440).contains(duration),
              start.map({ (0..<1440).contains($0) && duration<=1440-$0 }) ?? true else{return nil}
        let term=canonical(trimmed)
        let available=items.filter{!book.hidden.contains($0.id)}
        let match:Pastime?
        if let selected=available.first(where:{$0.id==selectedID && canonical(title($0))==term}) {match=selected}
        else {
            let exact=available.filter{canonical(title($0))==term}
            // Most typed names are new or uniquely match. Only a genuinely
            // ambiguous exact title needs the frequency/queue tie-breaker.
            match=exact.count<=1 ? exact.first:suggestions(query:trimmed,items:exact,book:book,date:date,now:now,title:title).first
        }
        let allowedCategories:Set<String>=["rest","move","art","learn","social","work","home","new","fun"]
        guard match != nil || allowedCategories.contains(newCategory) else{return nil}
        var item=match ?? Pastime(id:UUID().uuidString,category:newCategory,minutes:duration,energy:1,resource:"none",name:trimmed)
        item.minutes=duration
        let original=book.plans(on:date).filter{$0.item.id==item.id && $0.startMinute==nil && $0.isOpen && book.active?.planID != $0.id}
            .sorted{$0.id<$1.id}.first
        var plan=original ?? ActivityPlan(item:item,day:LocalDay.string(date))
        plan.item.minutes=duration;plan.item.category=item.category;plan.startMinute=start
        guard book.canEditFuturePlan(plan,replacing:original,dayLimit:1440,now:now) else{return nil}
        return .init(plan:plan,original:original,newItem:match==nil ? item:nil)
    }
}

// Keep keyboard entry as a first-class option, including 9:05, 0905 and 905.
func planMinute(_ raw: String) -> Int? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let fields = value.split(separator: ":", omittingEmptySubsequences: false)
    let hour: Int?
    let minute: Int?
    if fields.count == 2 {
        hour = Int(fields[0]); minute = Int(fields[1])
    } else if (3...4).contains(value.count), value.allSatisfy(\.isNumber) {
        hour = Int(value.dropLast(2)); minute = Int(value.suffix(2))
    } else { return nil }
    guard let hour, let minute, (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    return hour * 60 + minute
}

enum PlanWheelMotion {
    static func number(_ position:CGFloat,count:Int)->Int {
        guard (1...1440).contains(count),position.isFinite else{return 0}
        let n=Int(position.rounded().truncatingRemainder(dividingBy:CGFloat(count)))
        return n<0 ? n+count:n
    }
    static func nearest(_ selection:Int,to position:CGFloat,count:Int)->CGFloat {
        guard (1...1440).contains(count),position.isFinite,(0..<count).contains(selection) else{return 0}
        let base=position.rounded()
        let current=number(base,count:count)
        let difference=selection-current
        let delta=difference<0 ? difference+count:difference
        return base+CGFloat(delta>count/2 ? delta-count:delta)
    }
}

/// Bounded Free calendar recurrence. These are ordinary independent plans,
/// so older clients and account sync require no schema change.
enum CalendarRecurrence {
    enum Cadence:Int,CaseIterable { case daily=1, weekly=7 }
    struct Skipped:Equatable { let day:String; let duplicate:Bool }
    struct Preview:Equatable {
        let added:[ActivityPlan]
        let skipped:[Skipped]
    }
    struct Pending {
        let base:ActivityPlan
        let expected:ActivityPlan?
        let own:Pastime?
        let cadence:Cadence
        let count:Int
        let limit:Int?
        let preview:Preview
    }
    static func prepare(base:ActivityPlan,expected:ActivityPlan?,own:Pastime?=nil,cadence:Cadence,count:Int,
                        limit:Int?=nil,book:DayBook,now:Date)->Pending? {
        guard let result=build(base:base,expected:expected,own:own,cadence:cadence,count:count,limit:limit,book:book,now:now) else{return nil}
        return .init(base:base,expected:expected,own:own,cadence:cadence,count:count,limit:limit,preview:result.1)
    }
    static func apply(_ pending:Pending,book:DayBook,now:Date)->DayBook? {
        guard let (next,preview)=build(base:pending.base,expected:pending.expected,own:pending.own,cadence:pending.cadence,count:pending.count,limit:pending.limit,book:book,now:now),
              preview==pending.preview else{return nil}
        return next
    }
    private static func build(base:ActivityPlan,expected:ActivityPlan?,own:Pastime?,cadence:Cadence,count:Int,limit:Int?,book:DayBook,now:Date)->(DayBook,Preview)? {
        guard (2...12).contains(count),let first=LocalDay.date(base.day),
              var next=book.editingFuturePlan(base,replacing:expected,dayLimit:limit,now:now) else{return nil}
        if expected==nil && book.scheduledPlans.contains(where:{
            !$0.isCalendarMarker && $0.day==base.day && $0.item.id==base.item.id && $0.startMinute==base.startMinute
        }) {return nil}
        if let own {
            guard own.id==base.item.id,!next.own.contains(where:{$0.id==own.id}) else{return nil}
            next.own.insert(own,at:0)
        }
        var added=[base],skipped=[Skipped]()
        let cal=Calendar.current
        for offset in 1..<count {
            guard let date=cal.date(byAdding:.day,value:offset*cadence.rawValue,to:first) else{return nil}
            let day=LocalDay.string(date)
            // Existing copies, including completed plans, are not recreated.
            let suffix="-r-"+day
            // Legacy IDs may be up to 128 bytes; retain a bounded stable
            // prefix with a deterministic hash if the original won't fit.
            let prefix:String
            if base.id.utf8.count+suffix.utf8.count<=128 {prefix=base.id}
            else {
                let hash=base.id.utf8.reduce(UInt64(14695981039346656037)) {($0 ^ UInt64($1)) &* 1099511628211}
                prefix="repeat-"+String(hash,radix:16)
            }
            let id=prefix+suffix
            let candidate=ActivityPlan(id:id,item:base.item,day:day,startMinute:base.startMinute)
            let duplicate=next.scheduledPlans.contains{p in
                p.id==id || (!p.isCalendarMarker && p.day==day && p.item.id==base.item.id && p.startMinute==base.startMinute)
            }
            if duplicate { skipped.append(.init(day:day,duplicate:true));continue }
            if let edited=next.editingFuturePlan(candidate,replacing:nil,dayLimit:limit,now:now){
                next=edited;added.append(candidate)
            }else{skipped.append(.init(day:day,duplicate:false))}
        }
        return (next,.init(added:added,skipped:skipped))
    }
}
