import Foundation

// Deterministic, read-only analytics for persisted records. No estimated plan
// minutes are added to fact, and neither an app visit nor a habit check is time.
struct ProAnalyticsDay: Codable, Equatable, Identifiable {
    let day: String
    var id: String { day }
    let plannedMinutes: Double
    let actualMinutes: Double
    let plannedActualMinutes: Double
    let unplannedMinutes: Double
    let focusMinutes: Double
    let manualMinutes: Double
    let unplacedMinutes: Double
    let overlapMinutes: Double
    let ambiguousGoalMinutes: Double
    let ambiguousCalendarMinutes: Double
    let fallbackGoalMinutes: Double
    let completedPlans: Int
    let totalPlans: Int
    let hasRecords: Bool
    let recordCount: Int
}

struct ProAnalyticsAggregate: Codable, Equatable {
    let plannedMinutes: Double
    let actualMinutes: Double
    let plannedActualMinutes: Double
    let unplannedMinutes: Double
    let focusMinutes: Double
    let manualMinutes: Double
    let unplacedMinutes: Double
    let overlapMinutes: Double
    let ambiguousGoalMinutes: Double
    let ambiguousCalendarMinutes: Double
    let fallbackGoalMinutes: Double
    let completedPlans: Int
    let totalPlans: Int
    let activeDays: Int
    let recordCount: Int
    /// Percentage, nil when no plans exist.
    let completionRate: Double?
}

struct ProAnalyticsGoalDay: Codable, Equatable, Identifiable {
    let day: String
    let actualMinutes: Double
    var id: String { day }
}

struct ProAnalyticsGoal: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let period: String
    /// The configured goal rate scaled to the report interval, not a retroactively
    /// reconstructed historical target.
    let targetMinutes: Double
    let actualMinutes: Double
    let automaticMinutes: Double
    let previousActualMinutes: Double
    let activeDays: Int
    let days: [ProAnalyticsGoalDay]
    let configuredTargetMinutes: Double
    let targetBasis: String
    let progressPercent: Double
}

struct ProAnalyticsObservation: Codable, Equatable, Identifiable {
    let code: String
    let count: Int
    let minutes: Double
    var id: String { code }
}

struct ProAnalyticsReport: Codable, Equatable {
    let startDay: String
    let endDay: String
    let hasData: Bool
    let includesPartialDay: Bool
    let comparisonBasis: String
    let days: [ProAnalyticsDay]
    let current: ProAnalyticsAggregate
    let previous: ProAnalyticsAggregate
    let changePercent: Double?
    /// Days with most logged time. This is not a claim about productivity.
    let productiveDays: [ProAnalyticsDay]
    let goals: [ProAnalyticsGoal]
    let observations: [ProAnalyticsObservation]
}

/// Breakdown for the chosen report range. Direct records retain their exact
/// identity; passive app goal time is reported separately in the goal chart.
struct ProActivityAllocation: Equatable {
    struct Row: Identifiable,Equatable {
        let id:String
        let item:Pastime?
        let title:String?
        let plannedMinutes:Double
        let actualMinutes:Double
        let previousMinutes:Double
    }
    let rows:[Row]
    let totalMinutes:Double
    let ambiguousMinutes:Double
    let unplacedMinutes:Double
    var week:ProWeekDetail? = nil
}

/// Only built for seven-day activity allocations. Exact pieces come from
/// the same sweep as the totals, never from a planned start or a day average.
struct ProWeekDetail:Equatable {
    struct Key:Hashable { let day:String; let activity:String }
    struct Slice:Equatable {
        let key:Key
        let span:FocusSpan
        let planID:String?
    }
    struct Cell:Equatable {
        var planned=0.0, actual=0.0, unplaced=0.0, unplanned=0.0
        var comparisons=[Comparison]()
    }
    struct Comparison:Equatable {
        let planID:String
        let startMinute:Int?
        let planned:Double
        let actual:Double
        var extra:Double {max(0,actual-planned)}
    }
    struct Pattern:Equatable {
        let count:Int
        let overruns:Int
    }
    var cells=[Key:Cell]()
    var intervals=[Slice]()
    var ambiguous=[String:Double]()
    var patterns=[String:Pattern]()

    fileprivate final class Builder {
        private var detail=ProWeekDetail()
        private var plans=[String:ActivityPlan]()
        private var invalid=Set<String>()
        private var recorded=[String:Double]()
        private var untimed=Set<String>()
        private let start:String,end:String

        init(start:String,end:String,plans:[ActivityPlan],entries:[ProAnalytics.Entry]) {
            self.start=start;self.end=end
            var seen=Set<String>()
            for plan in plans where !plan.id.isEmpty {
                guard seen.insert(plan.id).inserted else {invalid.insert(plan.id);continue}
                guard plan.day>=start,plan.day<=end else{continue}
                self.plans[plan.id]=plan
                detail.cells[Key(day:plan.day,activity:plan.item.id),default:Cell()].planned+=Double(max(0,plan.item.minutes))
            }
            // Never compare a truncated part of a cross-day record to a whole
            // plan. An entry without a plan link is not inferred by name.
            for entry in entries {
                guard let id=entry.planID,let plan=self.plans[id] else{continue}
                if entry.activityKey != plan.item.id || entry.day != plan.day ||
                    entry.spans.contains(where:{$0.day != plan.day}) { invalid.insert(id) }
            }
        }

        func record(_ day:String,_ entries:[ProAnalytics.Entry],_ minutes:Double,_ span:FocusSpan?) {
            guard day>=start,day<=end,let first=entries.first else{return}
            let ids=Set(entries.compactMap(\.planID))
            guard let activity=first.activityKey,entries.allSatisfy({$0.activityKey==activity}) else {
                detail.ambiguous[day,default:0]+=minutes
                invalid.formUnion(ids)
                return
            }
            let key=Key(day:day,activity:activity)
            detail.cells[key,default:Cell()].actual+=minutes
            if ids.isEmpty {detail.cells[key,default:Cell()].unplanned+=minutes}
            let linked=entries.allSatisfy({$0.planID==first.planID}) ? first.planID:nil
            if let span {detail.intervals.append(Slice(key:key,span:span,planID:linked))}
            else {detail.cells[key,default:Cell()].unplaced+=minutes}
            guard let id=linked,
                  let plan=plans[id],plan.day==day,plan.item.id==activity else {
                invalid.formUnion(ids)
                return
            }
            // Multiple scalar logs or scalar + exact cannot be deduplicated.
            if untimed.contains(id) || (span==nil && recorded[id] != nil) {invalid.insert(id)}
            if span==nil {untimed.insert(id)}
            recorded[id,default:0]+=minutes
        }

        func finish()->ProWeekDetail {
            var samples=[String:[Comparison]](),days=[String:Set<String>]()
            let ordered=recorded.keys.sorted { a,b in
                let x=plans[a]?.startMinute ?? 1440,y=plans[b]?.startMinute ?? 1440
                return x==y ? a<b:x<y
            }
            for id in ordered where !invalid.contains(id) {
                guard let plan=plans[id],plan.isDone,plan.item.minutes>0,
                      let actual=recorded[id],actual>0 else{continue}
                let comparison=Comparison(planID:id,startMinute:plan.startMinute,planned:Double(plan.item.minutes),actual:actual)
                let key=Key(day:plan.day,activity:plan.item.id)
                detail.cells[key,default:Cell()].comparisons.append(comparison)
                samples[key.activity,default:[]].append(comparison)
                if comparison.extra>0 {days[key.activity,default:[]].insert(key.day)}
            }
            // A majority of comparable completions and at least two distinct
            // days. A single long day never becomes a recurring pattern.
            for (id,values) in samples where (days[id]?.count ?? 0)>=2 {
                let longer=values.filter{$0.extra>0}
                if longer.count*2>values.count {
                    detail.patterns[id]=Pattern(count:values.count,overruns:longer.count)
                }
            }
            return detail
        }
    }
}

enum ProAnalytics {
    struct Plan {
        let id: String
        let day: String
        let minutes: Double
        let completed: Bool
        var outcome: PlanReview.Outcome? = nil
    }

    struct Span {
        /// Local calendar day as recorded at source.
        let day: String
        let start: Date
        let end: Date
    }

    struct Entry {
        let id: String
        let day: String
        var planID: String? = nil
        var goalID: String? = nil
        var goalSource: String? = nil // explicit | linked
        var focus = false
        var manual = false
        var passive = false
        var scalarMinutes: Double = 0
        var spans: [Span] = []
        var activityKey:String? = nil
        var activityItem:Pastime? = nil
        var activityTitle:String? = nil
    }

    struct Goal {
        let id: String
        let title: String
        let targetMinutes: Double
        let period: String
    }

    private final class Bucket {
        let day: String
        var plannedMinutes = 0.0
        var actualMinutes = 0.0
        var plannedActualMinutes = 0.0
        var unplannedMinutes = 0.0
        var focusMinutes = 0.0
        var manualMinutes = 0.0
        var unplacedMinutes = 0.0
        var overlapMinutes = 0.0
        var ambiguousGoalMinutes = 0.0
        var ambiguousCalendarMinutes = 0.0
        var fallbackGoalMinutes = 0.0
        var completedPlans = 0
        var totalPlans = 0
        var records = Set<String>()
        var unplanned = Set<String>()
        var orphans = Set<String>()
        var goalMinutes: [String: Double] = [:]
        var automaticGoalMinutes: [String: Double] = [:]

        init(day: String) { self.day = day }

        var published: ProAnalyticsDay {
            ProAnalyticsDay(day: day,
                plannedMinutes: plannedMinutes, actualMinutes: actualMinutes,
                plannedActualMinutes: plannedActualMinutes, unplannedMinutes: unplannedMinutes,
                focusMinutes: focusMinutes, manualMinutes: manualMinutes,
                unplacedMinutes: unplacedMinutes, overlapMinutes: overlapMinutes,
                ambiguousGoalMinutes: ambiguousGoalMinutes,
                ambiguousCalendarMinutes: ambiguousCalendarMinutes, fallbackGoalMinutes: fallbackGoalMinutes,
                completedPlans: completedPlans, totalPlans: totalPlans,
                hasRecords: !records.isEmpty, recordCount: records.count)
        }
    }

    private struct Piece {
        let entry: Entry
        let day: String
        let index: Int
    }

    private struct Event {
        let date: Date
        let piece: Piece
        let starts: Bool
    }

    private struct Attribution {
        var id: String? = nil
        var ambiguous = false
        var automatic = false
        var fallback = false
    }

    private static func positive(_ n: Double) -> Double { n.isFinite && n > 0 ? n : 0 }

    private static func value(_ id: String?) -> String? {
        guard let id = id, !id.isEmpty else { return nil }
        return id
    }

    private static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = timeZone
        return result
    }

    // Calendar components are much cheaper here than constructing a date
    // formatter for every historical record and interval endpoint.
    private static func dayKey(_ date: Date, zone: TimeZone) -> String {
        let c = gregorian(zone).dateComponents([.year,.month,.day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day,
              (1...9999).contains(year) else { return "" }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func utcDate(_ key: String) -> Date? {
        guard key.count == 10 else { return nil }
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), (1...9999).contains(year),
              let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day) else { return nil }
        let utc = TimeZone(secondsFromGMT: 0)!
        guard let date = gregorian(utc).date(from: DateComponents(year: year, month: month, day: day)),
              dayKey(date, zone: utc) == key else { return nil }
        return date
    }

    private static func validDay(_ day: String) -> Bool { utcDate(day) != nil }

    private static func shiftDay(_ day: String, by delta: Int) -> String {
        if delta==0 {return day}
        let zone = TimeZone(secondsFromGMT: 0)!
        guard let date = utcDate(day),
              let next = gregorian(zone).date(byAdding: .day, value: delta, to: date) else { return day }
        return dayKey(next, zone: zone)
    }

    /// Split actual spans across source-local midnights. Stored session localDay
    /// remains an anchor, so changing a device's timezone does not move history.
    private static func split(start: Date, end: Date, zone: TimeZone,
                              anchorDay: String?, anchorTime: Date?) -> [Span] {
        guard start.timeIntervalSince1970.isFinite, end.timeIntervalSince1970.isFinite,
              end > start, end.timeIntervalSince(start) <= 366 * 86_400 else { return [] }
        let calendar = gregorian(zone)
        let ownDay = dayKey(anchorTime ?? start, zone: zone)
        let utc = TimeZone(secondsFromGMT: 0)!
        var delta = 0
        if let anchor = anchorDay, anchor != ownDay, validDay(anchor),
           let recorded = utcDate(anchor),
           let observed = utcDate(ownDay) {
            delta = gregorian(utc).dateComponents([.day], from: observed, to: recorded).day ?? 0
        }
        var result: [Span] = [], cursor = start
        while cursor < end && result.count < 368 {
            let day = dayKey(cursor, zone: zone)
            guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)) else { break }
            let stop = min(end, calendar.startOfDay(for: next))
            guard stop > cursor else { break }
            result.append(Span(day: shiftDay(day, by: delta), start: cursor, end: stop))
            cursor = stop
        }
        return result
    }

    private static func aggregate(_ days: [Bucket]) -> ProAnalyticsAggregate {
        func sum(_ keyPath: KeyPath<Bucket, Double>) -> Double { days.reduce(0) { $0 + $1[keyPath: keyPath] } }
        var records = Set<String>()
        for day in days { records.formUnion(day.records) }
        let total = days.reduce(0) { $0 + $1.totalPlans }
        let completed = days.reduce(0) { $0 + $1.completedPlans }
        return ProAnalyticsAggregate(
            plannedMinutes: sum(\.plannedMinutes), actualMinutes: sum(\.actualMinutes),
            plannedActualMinutes: sum(\.plannedActualMinutes), unplannedMinutes: sum(\.unplannedMinutes),
            focusMinutes: sum(\.focusMinutes), manualMinutes: sum(\.manualMinutes),
            unplacedMinutes: sum(\.unplacedMinutes), overlapMinutes: sum(\.overlapMinutes),
            ambiguousGoalMinutes: sum(\.ambiguousGoalMinutes), ambiguousCalendarMinutes: sum(\.ambiguousCalendarMinutes),
            fallbackGoalMinutes: sum(\.fallbackGoalMinutes),
            completedPlans: completed, totalPlans: total,
            activeDays: days.filter { $0.actualMinutes > 0 }.count, recordCount: records.count,
            completionRate: total > 0 ? Double(completed) * 100 / Double(total) : nil
        )
    }

    private static func attribution(_ entries: [Entry]) -> Attribution {
        let direct = entries.filter { !$0.passive }
        // An explicit recorded choice wins over current-link inference and passive
        // app tracking. If two explicit goals disagree, do not pick one arbitrarily.
        let tiers = [
            direct.filter { $0.goalSource == "explicit" }.compactMap(\.goalID),
            direct.filter { $0.goalSource == "linked" }.compactMap(\.goalID),
            entries.filter(\.passive).compactMap(\.goalID)
        ]
        for (index, values) in tiers.enumerated() {
            let ids = Set(values.filter { !$0.isEmpty })
            if !ids.isEmpty {
                return Attribution(id: ids.count == 1 ? ids.first : nil,
                                   ambiguous: ids.count > 1, automatic: index == 2, fallback: index == 1)
            }
        }
        return Attribution()
    }

    private static func unique(_ entries: [Entry]) -> [Entry] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.id).inserted }
    }

    /// The lower-level normalized entry point is also used by the parity tests.
    /// A contiguous trailing local-calendar date range and the preceding equally
    /// sized range are compared, using only recorded time.
    static func report(plans: [Plan], entries: [Entry], goals: [Goal],
                       endingDay: String, dayCount: Int = 7, calendar: Calendar = .current,
                       currentDate: Date = Date(),
                       visit: ((String,[Entry],Double,FocusSpan?)->Void)? = nil) -> ProAnalyticsReport {
        let zone = calendar.timeZone, count = min(366, max(1, dayCount))
        let today = dayKey(currentDate, zone: zone)
        let end = validDay(endingDay) ? endingDay : today
        let start = shiftDay(end, by: 1 - count)
        let earlier = shiftDay(start, by: -count)
        let allDays = (0..<(2 * count)).map { Bucket(day: shiftDay(earlier, by: $0)) }
        let byDay = Dictionary(uniqueKeysWithValues: allDays.map { ($0.day, $0) })
        var validity:[String:Bool]=[:]
        func knownDay(_ day:String)->Bool {
            if let value=validity[day]{return value}
            let valid=validDay(day);validity[day]=valid;return valid
        }
        var planByID: [String: Plan] = [:]
        for plan in plans where !plan.id.isEmpty && knownDay(plan.day) && planByID[plan.id] == nil {
            planByID[plan.id] = plan
            if let bucket = byDay[plan.day] {
                bucket.plannedMinutes += positive(plan.minutes)
                bucket.totalPlans += 1
                if plan.completed { bucket.completedPlans += 1 }
            }
        }

        var seen = Set<String>(), planRecorded = Set<String>(), events: [Event] = []
        let spanFirst = shiftDay(earlier, by: -2), spanLast = shiftDay(end, by: 2)
        for source in entries where !source.id.isEmpty && knownDay(source.day) && seen.insert(source.id).inserted {
            var entry = source
            entry.planID = value(entry.planID)
            entry.goalID = value(entry.goalID)
            let scalar = positive(entry.scalarMinutes)
            if !entry.passive, let bucket = byDay[entry.day] {
                bucket.records.insert(entry.id)
                if let planID = entry.planID {
                    if planByID[planID] == nil { bucket.orphans.insert(entry.id) }
                } else if scalar > 0 { bucket.unplanned.insert(entry.id) }
                if scalar > 0 {
                    visit?(entry.day,[entry],scalar,nil)
                    bucket.actualMinutes += scalar
                    if entry.planID != nil { bucket.plannedActualMinutes += scalar }
                    else { bucket.unplannedMinutes += scalar }
                    if entry.focus { bucket.focusMinutes += scalar }
                    if entry.manual { bucket.manualMinutes += scalar }
                    bucket.unplacedMinutes += scalar
                    if let goalID = entry.goalID {
                        bucket.goalMinutes[goalID, default: 0] += scalar
                        if entry.goalSource == "linked" { bucket.fallbackGoalMinutes += scalar }
                    }
                }
            }
            if !entry.passive, scalar > 0, let planID = entry.planID { planRecorded.insert(planID) }
            for span in entry.spans where knownDay(span.day) && span.start.timeIntervalSince1970.isFinite
                && span.end.timeIntervalSince1970.isFinite && span.end > span.start {
                if !entry.passive, let planID = entry.planID { planRecorded.insert(planID) }
                guard span.day >= spanFirst, span.day <= spanLast else { continue }
                let piece = Piece(entry: entry, day: span.day, index: events.count)
                events.append(Event(date: span.start, piece: piece, starts: true))
                events.append(Event(date: span.end, piece: piece, starts: false))
            }
        }

        // Sweep all exact intervals together. Concurrent devices cannot double
        // count wall-clock time, even when they use different local calendar keys.
        events.sort {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.starts != $1.starts { return !$0.starts }
            return $0.piece.index < $1.piece.index
        }
        var active: [Int: Piece] = [:], index = 0
        var previousDate = events.first?.date ?? currentDate
        while index < events.count {
            let date = events[index].date
            if date > previousDate && !active.isEmpty {
                let members = Array(active.values), direct = members.filter { !$0.entry.passive }
                let labels = Set((direct.isEmpty ? members : direct).map(\.day))
                let label = labels.count == 1 ? labels.first! :
                    dayKey(previousDate.addingTimeInterval(date.timeIntervalSince(previousDate) / 2), zone: zone)
                if let bucket = byDay[label] {
                    let minutes = date.timeIntervalSince(previousDate) / 60
                    let directEntries = unique(direct.map(\.entry))
                    if !directEntries.isEmpty {
                        visit?(label,directEntries,minutes,FocusSpan(start:previousDate,end:date))
                        bucket.actualMinutes += minutes
                        if directEntries.contains(where: { $0.planID != nil }) { bucket.plannedActualMinutes += minutes }
                        else { bucket.unplannedMinutes += minutes }
                        if directEntries.contains(where: { $0.focus }) { bucket.focusMinutes += minutes }
                        bucket.overlapMinutes += minutes * Double(directEntries.count - 1)
                        if labels.count > 1 { bucket.ambiguousCalendarMinutes += minutes }
                        for entry in directEntries {
                            bucket.records.insert(entry.id)
                            if let planID = entry.planID {
                                if planByID[planID] == nil { bucket.orphans.insert(entry.id) }
                            } else { bucket.unplanned.insert(entry.id) }
                        }
                    }
                    let choice = attribution(unique(members.map(\.entry)))
                    if let id = choice.id {
                        bucket.goalMinutes[id, default: 0] += minutes
                        if choice.automatic { bucket.automaticGoalMinutes[id, default: 0] += minutes }
                        if choice.fallback { bucket.fallbackGoalMinutes += minutes }
                    } else if choice.ambiguous {
                        bucket.ambiguousGoalMinutes += minutes
                    }
                }
            }
            while index < events.count && events[index].date == date {
                let event = events[index]
                if event.starts { active[event.piece.index] = event.piece }
                else { active.removeValue(forKey: event.piece.index) }
                index += 1
            }
            previousDate = date
        }

        let selected = Array(allDays.suffix(count)), prior = Array(allDays.prefix(count))
        let current = aggregate(selected), previous = aggregate(prior)
        var goalReports: [ProAnalyticsGoal] = [], goalIDs = Set<String>()
        for goal in goals where !goal.id.isEmpty && goal.targetMinutes.isFinite && goal.targetMinutes > 0 && goalIDs.insert(goal.id).inserted {
            let period = goal.period == "week" ? "week" : "day"
            let target = goal.targetMinutes * Double(count) / (period == "week" ? 7 : 1)
            let total = selected.reduce(0.0) { $0 + ($1.goalMinutes[goal.id] ?? 0) }
            let automatic = selected.reduce(0.0) { $0 + ($1.automaticGoalMinutes[goal.id] ?? 0) }
            let previousTotal = prior.reduce(0.0) { $0 + ($1.goalMinutes[goal.id] ?? 0) }
            let goalDays = selected.map { ProAnalyticsGoalDay(day: $0.day, actualMinutes: $0.goalMinutes[goal.id] ?? 0) }
            goalReports.append(ProAnalyticsGoal(id: goal.id, title: goal.title, period: period, targetMinutes: target,
                actualMinutes: total, automaticMinutes: automatic, previousActualMinutes: previousTotal,
                activeDays: goalDays.filter { $0.actualMinutes > 0 }.count, days: goalDays,
                configuredTargetMinutes: goal.targetMinutes, targetBasis: "currentRate", progressPercent: 100 * total / target))
        }

        var observations: [ProAnalyticsObservation] = []
        func observe(_ code: String, _ n: Int, _ minutes: Double) {
            if n > 0 || minutes > 0 { observations.append(ProAnalyticsObservation(code: code, count: n, minutes: minutes)) }
        }
        let rangePlans = planByID.values.filter { $0.day >= start && $0.day <= end }
        let unfinished = rangePlans.filter { $0.day < today && !$0.completed && $0.outcome == nil }
        observe("reviewSkipped", rangePlans.filter { $0.outcome == .skipped }.count, 0)
        observe("reviewPartial", rangePlans.filter { $0.outcome == .partial }.count, 0)
        observe("uncompletedPastPlans", unfinished.count, unfinished.reduce(0.0) { $0 + positive($1.minutes) })
        let unlogged = rangePlans.filter { $0.completed && !planRecorded.contains($0.id) }
        observe("completedWithoutTime", unlogged.count, unlogged.reduce(0.0) { $0 + positive($1.minutes) })
        observe("unplannedTime", Set(selected.flatMap { Array($0.unplanned) }).count, current.unplannedMinutes)
        observe("missingPlanReference", Set(selected.flatMap { Array($0.orphans) }).count, 0)
        observe("overlapRemoved", selected.filter { $0.overlapMinutes > 0 }.count, current.overlapMinutes)
        observe("unplacedTime", selected.filter { $0.unplacedMinutes > 0 }.count, current.unplacedMinutes)
        observe("ambiguousGoalTime", selected.filter { $0.ambiguousGoalMinutes > 0 }.count, current.ambiguousGoalMinutes)
        observe("ambiguousCalendarTime", selected.filter { $0.ambiguousCalendarMinutes > 0 }.count, current.ambiguousCalendarMinutes)
        observe("currentGoalLinks", selected.filter { $0.fallbackGoalMinutes > 0 }.count, current.fallbackGoalMinutes)
        let top = selected.filter { $0.actualMinutes > 0 }.sorted {
            $0.actualMinutes == $1.actualMinutes ? $0.day > $1.day : $0.actualMinutes > $1.actualMinutes
        }.prefix(3).map(\.published)
        return ProAnalyticsReport(startDay: start, endDay: end,
            hasData: current.recordCount > 0 || current.totalPlans > 0 || goalReports.contains(where: { $0.actualMinutes > 0 }),
            includesPartialDay: end == today, comparisonBasis: "recordedTime",
            days: selected.map(\.published), current: current, previous: previous,
            changePercent: previous.actualMinutes > 0 && current.recordCount > 0 ?
                (current.actualMinutes - previous.actualMinutes) * 100 / previous.actualMinutes : nil,
            productiveDays: top, goals: goalReports, observations: observations)
    }

    /// Current native workspace adapter. Pass persisted AppState.sessions rather
    /// than the live timer projection. The tasks parameter is accepted for UI
    /// convenience; legacy task attribution uses stable goal/task identifiers.
    static func report(dayBook: DayBook, goals: [PersonalGoal], sessions: [FocusSession],
                       goalActivity: [GoalActivitySegment] = [], tasks: [FocusTask] = [],
                       endingAt: Date = Date(), dayCount: Int = 7, calendar: Calendar = .current,
                       currentDate: Date = Date()) -> ProAnalyticsReport {
        let input=nativeInput(dayBook:dayBook,goals:goals,sessions:sessions,goalActivity:goalActivity,calendar:calendar)
        return report(plans:input.plans,entries:input.entries,goals:input.goals,
                      endingDay:dayKey(endingAt,zone:calendar.timeZone),dayCount:dayCount,
                      calendar:calendar,currentDate:currentDate)
    }

    private typealias NativeInput = (plans:[Plan],entries:[Entry],goals:[Goal])
    private static func nativeInput(dayBook:DayBook,goals:[PersonalGoal],sessions:[FocusSession],
                                    goalActivity:[GoalActivitySegment],calendar:Calendar)
      -> NativeInput {
        let zone = calendar.timeZone
        let plans = dayBook.scheduledPlans.map {
            Plan(id: $0.id, day: $0.day, minutes: Double($0.item.minutes), completed: $0.completedAt != nil, outcome: $0.review?.outcome)
        }
        let knownPlans = Set(plans.map(\.id))
        let activityIDs = Set(dayBook.history.map(\.id))
        let currentGoals = Set(goals.map(\.id))
        var taskGoals:[String:Set<String>]=[:]
        for goal in goals {for task in goal.taskIDs {taskGoals[task,default:[]].insert(goal.id)}}
        var activityItems:[String:Pastime]=[:]
        for plan in dayBook.scheduledPlans where activityItems[plan.id]==nil {activityItems[plan.id]=plan.item}
        var validDays:[String:Bool]=[:]
        func cachedValidDay(_ key:String)->Bool {
            if let valid=validDays[key]{return valid}
            let valid=validDay(key);validDays[key]=valid;return valid
        }

        func goalFor(explicit: String?, itemID: String?, taskID: String?) -> (String?, String?) {
            if let id = value(explicit) { return (id, "explicit") }
            if let item = itemID, let id = dayBook.goalAssignments?[item], currentGoals.contains(id) { return (id, "linked") }
            if let task = taskID {
                let ids = taskGoals[task] ?? []
                if ids.count == 1 { return (ids.first, "linked") }
            }
            return (nil, nil)
        }

        var entries: [Entry] = dayBook.history.map { record in
            let day = dayKey(record.start, zone: zone)
            let goal = goalFor(explicit: record.goalID, itemID: record.item.id, taskID: nil)
            let manual = record.loggedMinutes != nil
            let spans = manual ? [] : split(start: record.start, end: record.end, zone: zone, anchorDay: day, anchorTime: record.start)
            let scalar = manual || spans.isEmpty ? positive(record.duration) / 60 : 0
            return Entry(id: "activity:" + record.id, day: day, planID: record.planID, goalID: goal.0,
                goalSource: goal.1, manual: manual, scalarMinutes: scalar, spans: spans,
                activityKey:record.item.id,activityItem:record.item,activityTitle:record.item.name)
        }

        for record in sessions {
            // AppState.goalProgressSessions may contain mirrors of DayEntry;
            // never count both representations even if the caller passes them.
            let prefix = record.id.hasPrefix("manual-activity-") ? "manual-activity-" :
                record.id.hasPrefix("activity-") ? "activity-" : nil
            if let prefix = prefix, activityIDs.contains(String(record.id.dropFirst(prefix.count))) { continue }
            let sourceZone = TimeZone(identifier: record.timeZoneID) ?? zone
            let day = cachedValidDay(record.localDay) ? record.localDay : dayKey(record.startedAt, zone: sourceZone)
            let link = dayBook.focusLinks?[record.id]
            let goal = goalFor(explicit: record.goalID, itemID: link?.item.id, taskID: record.taskID)
            let legacyPlanID = record.taskID.flatMap { id in knownPlans.contains("legacy-task-" + id) ? "legacy-task-" + id : nil }
            let manual = record.isManual
            var spans: [Span] = [], scalar = 0.0
            if manual {
                scalar = positive(record.focusSeconds) / 60
            } else if let exact = record.focusSpans, !exact.isEmpty {
                spans = exact.flatMap { split(start: $0.start, end: $0.end, zone: sourceZone, anchorDay: day, anchorTime: record.startedAt) }
                scalar = positive(record.legacyFocusSeconds ?? 0) / 60
            } else {
                // Deliberate manual/legacy records lack an exact active timeline.
                // Their persisted scalar duration is kept and disclosed as such.
                scalar = positive(record.focusSeconds) / 60
            }
            if spans.isEmpty && scalar == 0 { scalar = positive(record.focusSeconds) / 60 }
            let activityItem=link?.item ?? legacyPlanID.flatMap{activityItems[$0]}
            let activityKey=activityItem?.id ?? record.taskID.map{"focus-task:"+$0} ?? record.goalID.map{"focus-goal:"+$0} ?? "focus-unassigned"
            let activityTitle=activityItem?.name ?? record.taskTitle ?? record.goalTitle
            entries.append(Entry(id: "focus:" + record.id, day: day, planID: link?.planID ?? legacyPlanID,
                goalID: goal.0, goalSource: goal.1, focus: true, manual: manual, scalarMinutes: scalar, spans: spans,
                activityKey:activityKey,activityItem:activityItem,activityTitle:activityTitle))
        }

        // Passive application tracking affects explicitly configured goal progress
        // only. It is never added to general recorded time (or uploaded).
        for (index, activity) in goalActivity.enumerated() {
            let day = dayKey(activity.start, zone: zone)
            let spans = split(start: activity.start, end: activity.end, zone: zone, anchorDay: day, anchorTime: activity.start)
            entries.append(Entry(id: "automatic:" + String(index), day: day, goalID: activity.goalID,
                goalSource: "explicit", passive: true, spans: spans))
        }

        let normalizedGoals = goals.map {
            Goal(id: $0.id, title: $0.title, targetMinutes: Double($0.targetMinutes), period: $0.period.rawValue)
        }
        return (plans,entries,normalizedGoals)
    }

    static func reportAndAllocation(dayBook:DayBook,goals:[PersonalGoal],sessions:[FocusSession],
                                    goalActivity:[GoalActivitySegment],endingAt:Date,dayCount:Int,
                                    calendar:Calendar = .current,currentDate:Date = .now)
      -> (ProAnalyticsReport,ProActivityAllocation) {
        let normalized=nativeInput(dayBook:dayBook,goals:goals,sessions:sessions,goalActivity:goalActivity,calendar:calendar)
        let report=report(plans:normalized.plans,entries:normalized.entries,goals:normalized.goals,
            endingDay:dayKey(endingAt,zone:calendar.timeZone),dayCount:dayCount,calendar:calendar,currentDate:currentDate)
        return (report,allocation(dayBook:dayBook,native:normalized,endingAt:endingAt,dayCount:dayCount,
                                  calendar:calendar,currentDate:currentDate))
    }

    /// Reuse the same overlap sweep and date anchoring as the general report:
    /// each activity is a synthetic attribution bucket, never a new goal or
    /// persisted record. Conflicting simultaneous activities remain separate.
    static func activityAllocation(dayBook:DayBook,goals:[PersonalGoal],sessions:[FocusSession],
                                   endingAt:Date,dayCount:Int,calendar:Calendar = .current,
                                   currentDate:Date = .now)->ProActivityAllocation {
        let native=nativeInput(dayBook:dayBook,goals:goals,sessions:sessions,goalActivity:[],calendar:calendar)
        return allocation(dayBook:dayBook,native:native,endingAt:endingAt,dayCount:dayCount,calendar:calendar,currentDate:currentDate)
    }

    private static func allocation(dayBook:DayBook,native:NativeInput,endingAt:Date,dayCount:Int,
                                   calendar:Calendar,currentDate:Date)->ProActivityAllocation {
        let count=min(366,max(1,dayCount))
        let end=dayKey(endingAt,zone:calendar.timeZone),start=shiftDay(end,by:1-count)
        var metadata:[String:(Pastime?,String?)]=[:],planned:[String:Double]=[:],seen=Set<String>()
        for plan in dayBook.scheduledPlans where seen.insert(plan.id).inserted && plan.day>=start && plan.day<=end {
            metadata[plan.item.id]=(plan.item,plan.item.name)
            planned[plan.item.id,default:0] += Double(plan.item.minutes)
        }
        let entries=native.entries.filter{!$0.passive}.map{ source -> Entry in
            var value=source
            let key=source.activityKey ?? "focus-unassigned"
            if metadata[key]==nil {metadata[key]=(source.activityItem,source.activityTitle)}
            value.goalID=key;value.goalSource="explicit"
            return value
        }
        let buckets=metadata.keys.sorted().map{Goal(id:$0,title:$0,targetMinutes:1,period:"day")}
        let detail=count==7 ? ProWeekDetail.Builder(start:start,end:end,plans:dayBook.scheduledPlans,entries:entries):nil
        let report=report(plans:native.plans,entries:entries,goals:buckets,endingDay:end,
                          dayCount:count,calendar:calendar,currentDate:currentDate,visit:detail.map{$0.record})
        let rows=report.goals.compactMap{ goal -> ProActivityAllocation.Row? in
            let plan=planned[goal.id] ?? 0
            guard goal.actualMinutes>0 || goal.previousActualMinutes>0 || plan>0 else{return nil}
            let detail=metadata[goal.id]
            return .init(id:goal.id,item:detail?.0,title:detail?.1,plannedMinutes:plan,actualMinutes:goal.actualMinutes,previousMinutes:goal.previousActualMinutes)
        }.sorted{$0.actualMinutes == $1.actualMinutes ? ($0.plannedMinutes == $1.plannedMinutes ? $0.id<$1.id : $0.plannedMinutes>$1.plannedMinutes) : $0.actualMinutes>$1.actualMinutes}
        return .init(rows:rows,totalMinutes:report.current.actualMinutes,
                     ambiguousMinutes:report.current.ambiguousGoalMinutes,unplacedMinutes:report.current.unplacedMinutes,week:detail?.finish())
    }

}

/// Uses persisted activity and focus records. Calendar minutes are only a target.
struct ProgressInsight {
    enum Step: Equatable {
        case review(String, Int)
        case reserve(Int)
        case adjust(Int,Int)
        case repeatGoal(String, Int)
        case checkOverlap
        case record
        case none
    }
    let report: ProAnalyticsReport
    let allocation:ProActivityAllocation?
    let step: Step
    var delta: Double? {
        guard report.current.actualMinutes > 0, report.previous.actualMinutes > 0 else { return nil }
        return report.current.actualMinutes - report.previous.actualMinutes
    }
    init(report:ProAnalyticsReport,pending:[String:Int],allocation:ProActivityAllocation?=nil) {
        self.report = report;self.allocation=allocation
        let actual = report.current
        let overruns = report.days.filter { $0.plannedMinutes > 0 && $0.plannedActualMinutes - $0.plannedMinutes >= 5 }
        if let latest = report.days.last(where:{ (pending[$0.day] ?? 0) > 0 }) {
            step = .review(latest.day,pending[latest.day] ?? 0)
        } else if actual.actualMinutes <= 0 {
            step = .record
        } else if actual.overlapMinutes >= 1 {
            step = .checkOverlap
        } else if overruns.count >= 2, actual.ambiguousCalendarMinutes == 0,
                  !report.observations.contains(where:{ $0.code == "missingPlanReference" }) {
            let excess = overruns.reduce(0.0) { $0 + $1.plannedActualMinutes - $1.plannedMinutes }
            let average = excess / Double(overruns.count)
            step = .adjust(overruns.count, Int(min(30,average)/5)*5)
        } else if actual.unplannedMinutes >= 10 && actual.activeDays > 0 && actual.ambiguousCalendarMinutes == 0 &&
                  !report.observations.contains(where:{ $0.code == "missingPlanReference" }) {
            // Reserve at most a half-hour, rounded down to a five-minute slot.
            let mean = actual.unplannedMinutes / Double(max(1,report.days.filter { $0.unplannedMinutes > 0 }.count))
            let slot = Int(min(30,mean) / 5) * 5
            step = slot >= 5 ? .reserve(slot) : .none
        } else if let goal = report.goals.filter({ $0.actualMinutes > 0 && $0.actualMinutes < $0.targetMinutes })
            .sorted(by:{ $0.actualMinutes > $1.actualMinutes }).first, actual.ambiguousGoalMinutes == 0 {
            let next = Int(min(25,ceil(goal.targetMinutes-goal.actualMinutes)))
            step = .repeatGoal(goal.title,next)
        } else {
            step = .none
        }
    }
}

// MARK: - Weekly review of seven completed local calendar days

/// A rolling week deliberately ends yesterday (or an earlier selected day).
/// It is independent of locale week-start conventions and handles DST using
/// calendar arithmetic rather than 24-hour durations.
enum ProWeeklyPeriod {
    static func range(endingAt requested:Date?=nil,now:Date = .now,calendar:Calendar = .current)->ReportRange? {
        let today=calendar.startOfDay(for:now)
        guard let last=calendar.date(byAdding:.day,value:-1,to:today) else{return nil}
        let end=min(last,calendar.startOfDay(for:requested ?? last))
        guard let start=calendar.date(byAdding:.day,value:-6,to:end) else{return nil}
        return .init(start:start,end:end,calendar:calendar)
    }
}

/// A read-only synopsis, derived from the same time/accounting model as
/// Progress. Goals are not additive with logged time: passive app-to-goal
/// accrual can overlap direct activity. Historical targets are taken only
/// from saved daily snapshots; a missing target is never a recorded zero.
struct ProWeeklyReport:Equatable {
    struct Goal:Equatable,Identifiable {
        let id:String
        let title:String
        let actualMinutes:Double
        let comparedMinutes:Double
        let targetMinutes:Double
        let savedDays:Int
        var fraction:Double {targetMinutes>0 ? min(1,max(0,comparedMinutes/targetMinutes)):0}
        var usesCurrentTarget:Bool {savedDays==0}
    }
    let report:ProAnalyticsReport
    let allocation:ProActivityAllocation?
    let goals:[Goal]
    let pendingCount:Int
    let reviewDay:String?
    let reviewDayCount:Int
    var delta:Double? {
        guard report.current.recordCount>0,report.previous.recordCount>0 else{return nil}
        return report.current.actualMinutes-report.previous.actualMinutes
    }
    var topActivities:[ProActivityAllocation.Row] {
        Array((allocation?.rows ?? []).filter{$0.actualMinutes>0}.prefix(3))
    }
    var hasData:Bool { report.hasData || goals.contains{$0.actualMinutes>0} }
    static func make(report:ProAnalyticsReport,allocation:ProActivityAllocation?,snapshots:[DailyGoalPlan],
                     pending:[String:Int],now:Date,calendar:Calendar = .current)->Self? {
        // A custom future or partial interval must not masquerade as a
        // completed-week comparison. The date keys must match all seven days.
        guard let end=LocalDay.date(report.endDay,timeZone:calendar.timeZone),
              let period=ProWeeklyPeriod.range(endingAt:end,now:now,calendar:calendar),
              period.dayKeys.last==report.endDay,period.dayKeys.first==report.startDay,
              report.days.count==7,!report.includesPartialDay,
              report.days.map(\.day)==period.days.map({LocalDay.string($0,timeZone:calendar.timeZone)}) else{return nil}
        let byGoal=Dictionary(grouping:snapshots.filter{
            period.dayKeys.contains($0.day) && $0.targetSeconds.isFinite && $0.targetSeconds>0
        },by:\.goalID)
        var goals:[ProWeeklyReport.Goal]=[]
        for goal in report.goals {
            var actualByDay:[String:Double]=[:]
            for day in goal.days {actualByDay[day.day]=day.actualMinutes}
            let byDay=Dictionary(grouping:byGoal[goal.id] ?? [],by:\.day)
            var historicalTarget=0.0,historicalActual=0.0,knownDays=0
            // Treat contradictory duplicate target snapshots as unknown.
            for key in byDay.keys.sorted() {
                let targets=Set((byDay[key] ?? []).map(\.targetSeconds))
                guard targets.count==1,let target=targets.first else{continue}
                historicalTarget += target/60
                historicalActual += actualByDay[key] ?? 0
                knownDays += 1
            }
            let compared=knownDays==0 ? goal.actualMinutes:historicalActual
            let target=knownDays==0 ? goal.targetMinutes:historicalTarget
            let row=ProWeeklyReport.Goal(id:goal.id,title:goal.title,actualMinutes:goal.actualMinutes,
                comparedMinutes:compared,targetMinutes:target,savedDays:knownDays)
            goals.append(row)
        }
        goals.sort {
            if $0.actualMinutes == $1.actualMinutes {return $0.id<$1.id}
            return $0.actualMinutes>$1.actualMinutes
        }
        let reviews=report.days.compactMap{day -> (String,Int)? in
            let count=max(0,pending[day.day] ?? 0)
            return count>0 ? (day.day,count):nil
        }.sorted{$0.1==$1.1 ? $0.0>$1.0 : $0.1>$1.1}
        return Self(report:report,allocation:allocation,goals:goals,
                    pendingCount:reviews.reduce(0){$0+$1.1},reviewDay:reviews.first?.0,
                    reviewDayCount:reviews.first?.1 ?? 0)
    }
}
