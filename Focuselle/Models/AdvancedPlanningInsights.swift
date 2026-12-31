import Foundation

/// A retrospective, never a projection of today's progress. All windows end at
/// the last local midnight, including on 23/25-hour days.
struct AdvancedPlanningInsights {
    struct Estimate {
        let item: Pastime
        let days: Int
        let planned: Double
        let actual: Double
        let error: Double
        let suggested: Int
    }
    struct Pace {
        enum Status { case behind, steady, variable }
        let title: String
        let previous: Double
        let recent: Double
        let target: Double
        let days: Int
        let previousDays: Int
        let status: Status
    }
    let estimates: [Estimate]
    var estimate: Estimate? { estimates.first }
    let pace: Pace?

    private struct Sample {
        let item: Pastime
        let day: String
        let minutes: Double
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count-1)/2] + sorted[sorted.count/2]) / 2
    }

    private static func estimate(_ samples: [Sample]) -> Estimate? {
        // Compare only similar budgets for the same stable activity ID. A
        // repeated activity on one busy day must not dominate the estimate.
        guard let latest = samples.sorted(by: {
            $0.day == $1.day ? $0.item.minutes < $1.item.minutes : $0.day > $1.day
        }).first else { return nil }
        let similar = samples.filter {
            abs(Double($0.item.minutes - latest.item.minutes)) <= Double(latest.item.minutes)*0.25
        }
        let days = Dictionary(grouping:similar,by:\.day)
        guard days.count >= 3 else { return nil }
        let planned = median(days.values.map { median($0.map { Double($0.item.minutes) }) })
        let actual = median(days.values.map { median($0.map(\.minutes)) })
        let error = median(days.values.map { median($0.map { $0.minutes - Double($0.item.minutes) }) })
        let suggested = min(1440,max(5,Int(ceil(actual/5))*5))
        return Estimate(item:latest.item,days:days.count,planned:planned,actual:actual,error:error,suggested:suggested)
    }

    private static func duplicateIDs<T:Identifiable>(_ rows:[T]) -> Set<T.ID> {
        var seen = Set<T.ID>(), duplicates = Set<T.ID>()
        for row in rows where !seen.insert(row.id).inserted { duplicates.insert(row.id) }
        return duplicates
    }

    private static func conflicts(_ spans:[(String,FocusSpan)]) -> Set<String> {
        // A running high-water mark detects every member of an overlap
        // without expanding the intervals into minutes.
        var longest: (String,FocusSpan)?
        var rejected = Set<String>()
        for (id,span) in spans.sorted(by:{ $0.1.start < $1.1.start }) {
            if let previous = longest, previous.1.end > span.start {
                rejected.insert(previous.0)
                rejected.insert(id)
            }
            if span.end > (longest?.1.end ?? .distantPast) { longest = (id,span) }
        }
        return rejected
    }

    static func make(book:DayBook, sessions:[FocusSession], goals:[PersonalGoal],
                     activity:[GoalActivitySegment], now:Date, calendar:Calendar = .current) -> Self {
        let cutoff = calendar.startOfDay(for:now)
        guard let first = calendar.date(byAdding:.day,value:-28,to:cutoff),
              let yesterday = calendar.date(byAdding:.day,value:-1,to:cutoff) else {
            return Self(estimates:[],pace:nil)
        }
        func day(_ date:Date) -> String { LocalDay.string(date,timeZone:calendar.timeZone) }
        let firstDay = day(first), today = day(cutoff)
        let plans = book.activityPlans ?? []
        let duplicates = duplicateIDs(plans), duplicateRows = duplicateIDs(book.history)
        let realSessions = sessions.filter { !$0.isRecordedActivityTime && !$0.id.hasPrefix("activity-") }
        let duplicateSessions = duplicateIDs(realSessions)
        let grouped = Dictionary(grouping:book.history,by:\.planID)
        let linked = Dictionary(grouping:(book.focusLinks ?? [:]).values,by:\.planID)
        let timed = Dictionary(grouping:realSessions,by:\.id)
        let groups = Dictionary(grouping:(book.focusLinks ?? [:]).values,by:\.groupID)
        var intervals = [(String,FocusSpan)]()
        for row in book.history where row.loggedMinutes == nil && row.end > first && row.start < cutoff && row.end > row.start {
            intervals.append(("a:"+row.id,FocusSpan(start:row.start,end:row.end)))
        }
        for session in realSessions where !session.isManual {
            for span in session.focusSpans ?? [] where span.end > first && span.start < cutoff && span.end > span.start {
                intervals.append(("s:"+session.id,span))
            }
        }
        let overlap = conflicts(intervals)
        var samples = [Sample]()
        for plan in plans {
            guard !plan.id.isEmpty, !duplicates.contains(plan.id), plan.id != book.active?.planID,
                  plan.isDone, let closed = plan.completedAt, closed < cutoff,
                  plan.day >= firstDay, plan.day < today, !plan.item.id.isEmpty,
                  (1...1440).contains(plan.item.minutes) else { continue }
            let rows = grouped[plan.id] ?? [], links = linked[plan.id] ?? []
            let minutes: Double
            if rows.count == 1, links.isEmpty, let row = rows.first {
                guard !row.id.isEmpty, !duplicateRows.contains(row.id), row.item.id == plan.item.id,
                      day(row.start) == plan.day, row.start < cutoff, row.end <= cutoff,
                      !overlap.contains("a:"+row.id) else { continue }
                if let review = plan.review {
                    guard review.valid, review.entryID == row.id, review.minutes == row.loggedMinutes else { continue }
                }
                minutes = row.duration / 60
            } else if rows.isEmpty, links.count == 1, let link = links.first, plan.review == nil {
                if let group = link.groupID, groups[group]?.count != 1 { continue }
                guard link.finished, !link.id.isEmpty, link.item.id == plan.item.id, book.focusLinks?[link.id]?.id == link.id,
                      !duplicateSessions.contains(link.id), let session = timed[link.id]?.first,
                      session.status == "completed", session.localDay == plan.day, session.endedAt <= cutoff,
                      !overlap.contains("s:"+session.id), !session.isManual,
                      (session.legacyFocusSeconds ?? 0) == 0, let spans = session.focusSpans, !spans.isEmpty,
                      spans.allSatisfy({ $0.start >= session.startedAt && $0.end <= session.endedAt && $0.end > $0.start })
                else { continue }
                let seconds = spans.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
                guard abs(seconds-session.focusSeconds) <= 1 else { continue }
                minutes = seconds / 60
            } else { continue }
            guard (1...1440).contains(minutes) else { continue }
            samples.append(Sample(item:plan.item,day:plan.day,minutes:minutes))
        }
        let estimates = Dictionary(grouping:samples,by: { $0.item.id }).values.compactMap(estimate)
        let ranked = estimates.sorted {
            if abs($0.error) != abs($1.error) { return abs($0.error) > abs($1.error) }
            if $0.days != $1.days { return $0.days > $1.days }
            return $0.item.id < $1.item.id
        }

        // Reuse the product's exact overlap/automatic-time attribution. Never
        // apply a newly assigned item or task to an old, unlabelled record.
        guard !goals.isEmpty else { return Self(estimates:ranked,pace:nil) }
        var snapshot = book
        snapshot.goalAssignments = nil
        snapshot.history = book.history.filter {
            !duplicateRows.contains($0.id) && $0.start < cutoff && $0.end <= cutoff &&
            $0.planID.map { id in
                !duplicates.contains(id) && grouped[id]?.count == 1 && linked[id] == nil
            } != false
        }
        let duplicateGoals = duplicateIDs(goals)
        let explicit = goals.filter { !duplicateGoals.contains($0.id) }.map { goal -> PersonalGoal in
            var g = goal
            g.taskIDs = []
            return g
        }
        let report = ProAnalytics.report(dayBook:snapshot,goals:explicit,
            sessions:realSessions.filter { !duplicateSessions.contains($0.id) && $0.endedAt <= cutoff },
            goalActivity:activity.filter { $0.end <= cutoff },endingAt:yesterday,dayCount:14,
            calendar:calendar,currentDate:now)
        let paces = report.goals.compactMap { goal -> Pace? in
            let previous = goal.days.prefix(7), recent = goal.days.suffix(7)
            let a = previous.filter { $0.actualMinutes > 0 }.count
            let b = recent.filter { $0.actualMinutes > 0 }.count
            guard a >= 3, b >= 3 else { return nil }
            let prior = previous.reduce(0.0) { $0 + $1.actualMinutes }
            let total = recent.reduce(0.0) { $0 + $1.actualMinutes }
            let target = goal.configuredTargetMinutes * (goal.period == "day" ? 7 : 1)
            guard total.isFinite, prior.isFinite, target > 0 else { return nil }
            let status: Pace.Status = total < target ? .behind : prior >= target ? .steady : .variable
            return Pace(title:goal.title,previous:prior,recent:total,target:target,days:b,previousDays:a,status:status)
        }
        let pace = paces.sorted {
            let lhs = ($0.target-$0.recent)/$0.target, rhs = ($1.target-$1.recent)/$1.target
            if lhs != rhs { return lhs > rhs }
            return $0.title < $1.title
        }.first
        return Self(estimates:ranked,pace:pace)
    }
}
