import Foundation

enum ProPage: String, CaseIterable, Identifiable {
    case overview, plan, adapt, report, protect, templates
    var id: String { rawValue }
    var belongsToCalendar: Bool { self == .plan || self == .adapt || self == .templates }
    func title(_ ru: Bool) -> String {
        switch self {
        case .overview: return "Focuselle Pro"
        case .plan: return ru ? "Умный план дня" : "Smart day plan"
        case .adapt: return ru ? "Адаптивное расписание" : "Adaptive schedule"
        case .report: return ru ? "Расширенная аналитика" : "Advanced insights"
        case .protect: return ru ? "Защита фокуса" : "Focus protection"
        case .templates: return ru ? "Шаблоны распорядка" : "Day templates"
        }
    }
    func detail(_ ru: Bool) -> String {
        switch self {
        case .overview: return ru ? "Меньше планирования, больше результата." : "Plan less, achieve more."
        case .plan: return ru ? "Цели, сроки, свободное время и приоритеты." : "Goals, deadlines, free time and priorities."
        case .adapt: return ru ? "Пересчёт дня без удаления существующих занятий." : "Replan without deleting existing activities."
        case .report: return ru ? "План и факт, недельный отчёт, динамика." : "Plan vs. actual, weekly report and trends."
        case .protect: return ru ? "Профили ограничений для фокус-сессий." : "Restriction profiles for focus sessions."
        case .templates: return ru ? "Повторяемые планы без ручного ввода." : "Reusable plans without re-entering tasks."
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "sparkles"
        case .plan: return "calendar"
        case .adapt: return "arrow.triangle.2.circlepath"
        case .report: return "chart.bar.xaxis"
        case .protect: return "shield"
        case .templates: return "rectangle.split.3x1"
        }
    }
}

/// Local evidence only. Plan intent and actual time are deliberately distinct.
/// An unmarked past appointment is not a failed/unfinished activity.
struct ProPlanEvidence: Equatable {
    let durations: [Int]
    let days: Int
    let habitDays: Int
    let done: Int
    let partial: Int
    let partialCredit: Double
    let skipped: Int
    var median: Int? {
        guard durations.count >= 3 else { return nil }
        let sorted = durations.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2] + 1) / 2
    }
    var completionRate: Int? {
        let marked = done + partial + skipped
        guard marked >= 3 else { return nil }
        // A partial mark is neither a failure nor a complete result.
        return Int((100.0 * (Double(done) + partialCredit) / Double(marked)).rounded())
    }
}

struct ProWorkspacePlan: Equatable {
    struct Source: Equatable {
        let previousStart: Int?
        let item: Pastime
        let planID: String?
        let goalID: String?
        let original: ActivityPlan?
        let evidence: ProPlanEvidence?
    }
    let date: Date
    let budget: Int
    let requestedBudget: Int?
    let requestedStart: Int?
    let calendarMinutes: Int
    let windowStart: Int
    let windowEnd: Int
    let startFromHistory: Bool
    let observedStartDays: Int?
    let energy: Int?
    let adaptive: Bool
    let includeHabits: Bool
    let moveIDs: Set<String>
    let input: ProPlanner.Input
    let proposal: ProPlanner.Proposal
    let sources: [String: Source]
    let calendarSnapshot: [ActivityPlan]
}
enum ProWorkspaceFailure: Error { case access, invalid, stale, overlap, startRequired }

/// Native planning adapter, Foundation-only so the exact production data
/// transformation and atomic candidate mutation can run on Linux as well.
enum NativeProPlanning {
    static func evidence(book: DayBook, sessions: [FocusSession], date: Date, now: Date) -> [String: ProPlanEvidence] {
        let calendar = Calendar.current
        let cutoff = min(calendar.startOfDay(for: date), calendar.startOfDay(for: now))
        let from = calendar.date(byAdding: .day, value: -28, to: cutoff) ?? cutoff
        let lower = LocalDay.string(from), upper = LocalDay.string(cutoff)
        struct Sample {
            var spans: [FocusSpan] = []
            var scalar:Double = 0
        }
        struct Bucket {
            var samples: [String:Sample] = [:]
            var days: Set<String> = []
            var habitDays: Set<String> = []
            var done = 0, partial = 0, skipped = 0
            var partialCredit:Double = 0
        }
        var values: [String:Bucket] = [:]
        var seen = Set<String>()
        func observe(_ item: String, key: String, day: String, seconds: Double, spans: [FocusSpan] = []) {
            guard seconds.isFinite, seconds >= 60, seconds <= 1440 * 60, day >= lower, day < upper else { return }
            var b = values[item, default: Bucket()]
            b.days.insert(day)
            // Duplicate/synced records of the same plan can't inflate the
            // typical duration. Merge measured spans; duration-only records
            // lack exact placement, so use the largest value (not their sum).
            var sample=b.samples[key,default:Sample()]
            let measured=spans.filter{$0.start<$0.end && $0.start>=from && $0.end<=now}
            sample.scalar=max(sample.scalar,seconds)
            if !measured.isEmpty {sample.spans += measured}
            b.samples[key]=sample
            values[item] = b
        }
        for record in book.history where record.start>=from && record.start<cutoff && record.end<=now && seen.insert(record.id).inserted {
            observe(record.item.id,key:record.planID.map{"plan:"+$0} ?? "entry:"+record.id,
                    day:LocalDay.string(record.start),seconds:record.duration,
                    spans:record.loggedMinutes == nil ? [FocusSpan(start:record.start,end:record.end)]:[])
        }
        seen.removeAll()
        for session in sessions where session.localDay>=lower && session.localDay<upper && session.endedAt<=now && seen.insert(session.id).inserted {
            guard let link = book.focusLinks?[session.id],
                  !session.id.hasPrefix("activity-"), !session.isRecordedActivityTime else { continue }
            observe(link.item.id,key:link.planID.map{"plan:"+$0} ?? link.groupID.map{"group:"+$0} ?? "focus:"+session.id,
                    day:session.localDay,seconds:session.focusSeconds,spans:session.focusSpans ?? [])
        }
        seen.removeAll()
        for plan in (book.activityPlans ?? []).filter({$0.day>=lower && $0.day<upper}).sorted(by:{$0.id<$1.id}) where seen.insert(plan.id).inserted {
            // Closed or explicit marks only; elapsed open plans never enter the denominator.
            if let review=plan.review,review.outcome != .skipped,
               let minutes=review.minutes,(1...1440).contains(minutes) {
                // A valid explicit duration is itself evidence, even if an
                // independent sync has not yet supplied the linked entry.
                observe(plan.item.id,key:"plan:"+plan.id,day:plan.day,seconds:Double(minutes*60))
            }
            switch plan.review?.outcome {
            case .done: values[plan.item.id,default:Bucket()].done += 1
            case .partial:
                values[plan.item.id,default:Bucket()].partial += 1
                let credit=min(1,max(0,Double(plan.review?.minutes ?? 0)/Double(max(1,plan.item.minutes))))
                values[plan.item.id,default:Bucket()].partialCredit += credit
            case .skipped: values[plan.item.id,default:Bucket()].skipped += 1
            case nil:
                if plan.completedAt != nil { values[plan.item.id,default:Bucket()].done += 1 }
            }
        }
        // DayBook and SyncCodec store habit ID -> set of local day keys.
        // Do not mistake the item ID for a date or a check-in for logged time.
        for (id, days) in book.habitChecks ?? [:] {
            for day in days where day >= lower && day < upper {
                values[id,default:Bucket()].habitDays.insert(day)
            }
        }
        let range=DateInterval(start:from,end:now)
        return values.mapValues { b in
            let durations=b.samples.values.map { sample in
                Int(min(1440,max(sample.scalar,FocusSpan.unionSeconds(sample.spans,within:range))/60).rounded())
            }.filter{$0>0}.sorted()
            return .init(durations:durations,days:b.days.count,habitDays:b.habitDays.count,
                  done:b.done,partial:b.partial,partialCredit:b.partialCredit,skipped:b.skipped)
        }
    }

    /// An actual start-time pattern may seed a future day's window. Three
    /// distinct recorded days are required; manual duration-only records
    /// are excluded because they don't have a real beginning.
    struct BudgetSuggestion: Equatable {
        let minutes: Int
        let observedDays: Int
        let typicalMinutes: Int
    }

    /// The user's actual recorded day lengths are an optional starting point,
    /// never a claim about their energy or a required daily quota. Exclude the
    /// current incomplete day from the reference sample and require three days.
    static func observedBudget(book: DayBook, sessions: [FocusSession], date: Date, now: Date) -> BudgetSuggestion? {
        let cal=Calendar.current
        let today=cal.startOfDay(for:now)
        guard let yesterday=cal.date(byAdding:.day,value:-1,to:today) else{return nil}
        let report=ProAnalytics.report(dayBook:book,goals:[],sessions:sessions,endingAt:yesterday,dayCount:14,currentDate:now)
        let samples=report.days.filter{$0.hasRecords && $0.actualMinutes>0}.map{$0.actualMinutes}.sorted()
        guard samples.count>=3 else{return nil}
        let median=(samples[(samples.count-1)/2]+samples[samples.count/2])/2
        let typical=Int(min(1440,max(0,median)).rounded())
        var remaining=typical
        if cal.isDate(date,inSameDayAs:now) {
            let actual=ProAnalytics.report(dayBook:book,goals:[],sessions:sessions,endingAt:now,dayCount:1,currentDate:now).current.actualMinutes
            remaining=max(0,typical-Int(min(1440,max(0,actual)).rounded()))
        }
        let rounded=(remaining/5)*5
        guard rounded>=5 else{return nil}
        return .init(minutes:rounded,observedDays:samples.count,typicalMinutes:typical)
    }

    static func observedStartPattern(book: DayBook, sessions: [FocusSession], before now: Date) -> (minute:Int,days:Int)? {
        let cal = Calendar.current, end = cal.startOfDay(for:now)
        let lower = cal.date(byAdding:.day,value:-28,to:end) ?? end
        var starts: [String:Int] = [:]
        func observe(_ start:Date) {
            guard start >= lower, start < end else{return}
            let key=LocalDay.string(start), parts=cal.dateComponents([.hour,.minute],from:start)
            let minute=(parts.hour ?? 0)*60+(parts.minute ?? 0)
            starts[key]=min(starts[key] ?? minute,minute)
        }
        for entry in book.history where entry.loggedMinutes == nil && entry.start>=lower && entry.start<end && entry.duration>=60 && entry.end<=now {observe(entry.start)}
        for session in sessions where !session.isManual && session.endedAt<=now {
            if let first=session.focusSpans?.map(\.start).min() {observe(first)}
        }
        guard starts.count>=3 else{return nil}
        let values=starts.values.sorted()
        return ((values[(values.count-1)/2]+values[values.count/2])/2,values.count)
    }

    static func observedStart(book:DayBook,sessions:[FocusSession],before now:Date)->Int? {
        observedStartPattern(book:book,sessions:sessions,before:now)?.minute
    }

    /// Only the selected goal-days are used here, not the general report's
    /// previous period or explanatory observations. Cull irrelevant local
    /// activity intervals before the expensive exact interval sweep, while
    /// preserving source-local focus session anchors and duplicate suppression.
    static func goalFacts(book:DayBook,goals:[PersonalGoal],sessions:[FocusSession],
                          goalActivity:[GoalActivitySegment],date:Date,now:Date,dayCount:Int)->[String:[ProAnalyticsGoalDay]] {
        guard !goals.isEmpty else{return [:]}
        let calendar=Calendar.current
        let last=calendar.startOfDay(for:date)
        guard let first=calendar.date(byAdding:.day,value:1-dayCount,to:last),
              let after=calendar.date(byAdding:.day,value:1,to:last),
              first<=now else{return [:]}
        // Preserve the full report sweep's surrounding interval context:
        // an anchored focus session can overlap actual records on a different
        // civil day. The report admits spans from previous-period start - 2
        // days through selected end + 2 days. Keeping that exact horizon
        // preserves conflicting interval attribution, not merely selected facts.
        let sweepStart=calendar.date(byAdding:.day,value:-(dayCount+2),to:first) ?? first
        let sweepEnd=calendar.date(byAdding:.day,value:2,to:after) ?? after
        let firstKey=LocalDay.string(sweepStart),lastKey=LocalDay.string(sweepEnd)
        func intersects(_ start:Date,_ end:Date)->Bool {start<sweepEnd && max(start,end)>=sweepStart}
        var local=book
        var seenHistory=Set<String>()
        local.history=book.history.filter{seenHistory.insert($0.id).inserted && intersects($0.start,$0.loggedMinutes==nil ? $0.end:$0.start)}
        let historyIDs=Set(book.history.map(\.id))
        let directSessions=sessions.filter { record in
            // Match the exact duplicate rule in the full analytics adapter
            // even if the original DayEntry is outside the chosen interval.
            let prefix=record.id.hasPrefix("manual-activity-") ? "manual-activity-" :
                record.id.hasPrefix("activity-") ? "activity-" : nil
            if let prefix,historyIDs.contains(String(record.id.dropFirst(prefix.count))) {return false}
            return true
        }
        let referenced=Set(local.history.compactMap(\.planID))
            .union((book.focusLinks ?? [:]).values.compactMap(\.planID))
            .union(directSessions.compactMap{$0.taskID.map{"legacy-task-"+$0}})
        local.activityPlans=(book.activityPlans ?? []).filter{
            ($0.day>=firstKey && $0.day<=lastKey) || referenced.contains($0.id)
        }
        // Explicitly configured automatic goal progress still counts toward
        // the goal fact. It never becomes habit or motivation evidence.
        let automatic=goalActivity.filter{intersects($0.start,$0.end)}
        let report=ProAnalytics.report(dayBook:local,goals:goals,sessions:directSessions,
            goalActivity:automatic,endingAt:date,dayCount:dayCount,currentDate:now)
        return Dictionary(uniqueKeysWithValues:report.goals.map{($0.id,$0.days)})
    }

    /// Replanning is explicit: a not-yet-started scheduled block or an
    /// elapsed unmarked one may be selected. Recorded/current/closed blocks
    /// and generated breaks are never assumed unfinished or movable.
    static func movablePlans(book:DayBook,date:Date,now:Date)->[ActivityPlan] {
        let target=LocalDay.string(date),today=LocalDay.string(now)
        guard target>=today else{return []}
        let recorded=Set(book.history.compactMap(\.planID)).union((book.focusLinks ?? [:]).values.compactMap(\.planID))
        let earliest=PlannerCalendarGeometry.earliestManualMinute(date:date,now:now) ?? 1440
        return book.plans(on:date).filter { plan in
            guard let start=plan.startMinute,plan.isOpen,book.active?.planID != plan.id,
                  !recorded.contains(plan.id),!plan.item.id.hasPrefix("pro-rest-") else{return false}
            return target>today || start>=earliest || plan.elapsed(at:now)
        }
    }

    /// Only actual recorded intervals (never duration-only manual entries)
    /// can identify an overlap. An overlap is evidence to review a plan, not
    /// proof that the activity was missed or permission to move it.
    static func scheduleConflicts(book:DayBook,sessions:[FocusSession],date:Date,now:Date)->Set<String> {
        let calendar=Calendar.current
        guard LocalDay.string(date)==LocalDay.string(now) else{return []}
        let start=calendar.startOfDay(for:date)
        let actual=book.history.filter{$0.loggedMinutes==nil && $0.start<$0.end && $0.end<=now}
            .map{($0.start,$0.end)} +
            sessions.filter{!$0.isManual}.flatMap{session in
                (session.focusSpans ?? []).filter{$0.start<$0.end && $0.end<=now}.map{($0.start,$0.end)}
            }
        return Set(movablePlans(book:book,date:date,now:now).compactMap{plan in
            guard let minute=plan.startMinute,
                  let a=calendar.date(byAdding:.minute,value:minute,to:start),
                  let b=calendar.date(byAdding:.minute,value:minute+plan.item.minutes,to:start) else{return nil}
            let enough=actual.contains { recorded in
                min(b,recorded.1).timeIntervalSince(max(a,recorded.0)) >= Double(min(5,plan.item.minutes)*60)
            }
            return enough ? plan.id:nil
        })
    }

    static func build(book: DayBook, goals: [PersonalGoal], sessions: [FocusSession],
                      goalActivity: [GoalActivitySegment], items: [Pastime],
                      title: (Pastime)->String, workspace: UUID,
                      date: Date, budget: Int?, energy: Int?, adaptive: Bool, includeHabits: Bool = true,
                      moveIDs: Set<String> = [], earliest: Int? = nil, now: Date) throws -> ProWorkspacePlan {
        let calendar=Calendar.current
        guard book.active==nil, calendar.startOfDay(for:date)>=calendar.startOfDay(for:now),
              budget.map({(5...1440).contains($0)}) ?? true,
              earliest.map({(0...1440).contains($0)}) ?? true,
              energy.map({(0...2).contains($0)}) ?? true else {throw ProWorkspaceFailure.invalid}
        let target=LocalDay.string(date), current=LocalDay.string(now), end=book.dayEndMinutes
        let isToday = target==current
        let observed = isToday ? nil : observedStartPattern(book:book,sessions:sessions,before:now)
        // Without any reliable future-day start preference, require an
        // explicit choice rather than quietly scheduling from midnight.
        if !isToday && earliest==nil && observed==nil {throw ProWorkspaceFailure.startRequired}
        // The current partial minute is never eligible. Future days have no
        // fabricated 09:00 boundary; a genuine observed pattern or explicit
        // control defines the starting window.
        let exactEarliest = PlannerCalendarGeometry.earliestManualMinute(date:date,now:now) ?? 1440
        let start = max(exactEarliest,earliest ?? observed?.minute ?? 0)
        let weekday=(calendar.component(.weekday,from:date)+5)%7
        // One report across the selected week's elapsed portion (no double
        // calculation); use the matching target-day fact for daily goals.
        let facts=goalFacts(book:book,goals:goals,sessions:sessions,goalActivity:goalActivity,
                            date:date,now:now,dayCount:weekday+1)
        let evidenceByItem=evidence(book:book,sessions:sessions,date:date,now:now)
        let preferences=book.proGoalPreferences ?? []
        var inputGoals=[ProPlanner.Goal](), fixed=[ProPlanner.Fixed](), candidates=[ProPlanner.Candidate]()
        var sources=[String:ProWorkspacePlan.Source]()
        for goal in goals {
            let preference=preferences.first { $0.id==goal.id }
            let week=goal.period == .week
            let rows=facts[goal.id] ?? []
            let actual=rows.filter{$0.day<=current && (week || $0.day==target)}.reduce(0.0){$0+$1.actualMinutes}
            let done=Int(max(0,min(100000,actual.rounded(.down))))
            let deadline=preference?.deadlineDay.flatMap { LocalDay.date($0) }.flatMap { calendar.dateComponents([.day],from:calendar.startOfDay(for:date),to:calendar.startOfDay(for:$0)).day }
            inputGoals.append(.init(id:goal.id,title:goal.title,targetMinutes:goal.targetMinutes,completedMinutes:done,
                daysRemaining:week ? 7-weekday:1,priority:preference?.priority,deadlineDays:deadline))
        }
        let plans=book.plans(on:date).sorted{$0.id<$1.id}
        let validMoves = adaptive ? Set(movablePlans(book:book,date:date,now:now).map(\.id)) : []
        guard moveIDs.isSubset(of:validMoves) else{throw ProWorkspaceFailure.stale}
        let recorded=Set(book.history.compactMap(\.planID)).union((book.focusLinks ?? [:]).values.compactMap(\.planID))
        for plan in plans {
            guard DayBook.safeItem(plan.item) else{throw ProWorkspaceFailure.invalid}
            let goalID=book.goalAssignments?[plan.item.id]
            let reviewed = !plan.isOpen || recorded.contains(plan.id)
            let selected=moveIDs.contains(plan.id)
            if let a=plan.startMinute, !selected {
                guard (0..<1440).contains(a), plan.item.minutes<=1440-a else{throw ProWorkspaceFailure.invalid}
                fixed.append(.init(id:plan.id,startMinute:a,endMinute:a+plan.item.minutes,
                    goalID:goalID,status:reviewed ? "completed":"pending"))
            } else if !reviewed {
                let id="0-plan-"+plan.id, observed=evidenceByItem[plan.item.id]
                candidates.append(.init(id:id,title:title(plan.item),minutes:plan.item.minutes,goalID:goalID,
                    energy:plan.item.energy,completionRate:observed?.completionRate,splittable:false,intent:selected ? "reschedule":"planned"))
                sources[id] = .init(previousStart:plan.startMinute,item:plan.item,planID:plan.id,goalID:goalID,
                                    original:plan,evidence:observed)
            }
        }
        // The entire unelapsed civil day is the goal-credit range. Explicit
        // fixed plans outside the chosen recommendation window still count
        // as planned contributions to the target, but new work may ONLY be
        // placed inside the chosen start and configured day end.
        let windows:[ProPlanner.Window]=start<end ? [.init(startMinute:start,endMinute:end)]:[]
        var input=ProPlanner.Input(nowMinute:exactEarliest,endMinute:1440,budgetMinutes:budget,windows:windows,
            fixed:fixed,goals:inputGoals,candidates:candidates,energy:energy,breakMinutes:10,focusBlockMinutes:50)
        input.workspaceGeneration=workspace
        let existingItems=Set(plans.map{$0.item.id})
        let checkedHabits=Set((book.habitChecks ?? [:]).compactMap{ $0.value.contains(target) ? $0.key:nil })
        let recordedItems=Set(book.history.filter{LocalDay.string($0.start)==target}.map{$0.item.id})
            .union((book.focusLinks ?? [:]).values.filter{$0.finished && LocalDay.string($0.start)==target}.map{$0.item.id})
        let habitIDs=Set(book.habitIDs ?? [])
        // A saved daily habit is an explicit user intention. Pro can place it
        // in free time without requiring another calendar entry every morning.
        // De-duplicate actual records, manual marks and every existing plan.
        var newHabitIDs=Set<String>()
        if includeHabits && !adaptive {
            let grouped=Dictionary(grouping:items.filter{habitIDs.contains($0.id)},by:{$0.id})
            for id in habitIDs.sorted() {
                guard let matches=grouped[id],matches.count==1,let item=matches.first,
                      DayBook.safeItem(item),!book.hidden.contains(id),!existingItems.contains(id),
                      !checkedHabits.contains(id),!recordedItems.contains(id) else{continue}
                let candidateID="0-habit-"+id
                let observed=evidenceByItem[id]
                let goalID=book.goalAssignments?[id].flatMap{ linked in goals.contains{$0.id==linked} ? linked:nil }
                let length=observed?.median ?? item.minutes
                candidates.append(.init(id:candidateID,title:title(item),minutes:length,goalID:goalID,
                    energy:item.energy,completionRate:observed?.completionRate,splittable:false,intent:"habit"))
                sources[candidateID] = .init(previousStart:nil,item:item,planID:nil,goalID:goalID,original:nil,evidence:observed)
                newHabitIDs.insert(id)
            }
        }
        let queuedMinutes=Dictionary(grouping:candidates.compactMap{ c in c.goalID.map{($0,c.minutes)} },by:{$0.0})
            .mapValues{values in values.reduce(0){min(100_000,$0+$1.1)}}
        var windowContext=input
        windowContext.candidates=[]
        let deficits=ProPlanner.goalDeficits(windowContext)
        let availableWindows=ProPlanner.availableWindows(windowContext)
        let maxWindow=availableWindows.map{$0.endMinute-$0.startMinute}.max() ?? 0
        let singleWindowCapacity=min(maxWindow,budget ?? maxWindow)
        let linkedItems=Dictionary(grouping:items.filter{!book.hidden.contains($0.id) && DayBook.safeItem($0)}){book.goalAssignments?[$0.id] ?? ""}
        for goal in inputGoals where !adaptive {
            let queued=queuedMinutes[goal.id] ?? 0
            let deficit=max(0,(deficits[goal.id] ?? 0)-queued)
            guard deficit>0 else{continue}
            // Rank by observed distinct days, confirmed habit checks, sample
            // support, then a stable ID. A user-authored plan is never cloned.
            let genericID="pro-goal-"+goal.id
            let choices=(queued>0 ? [] : (linkedItems[goal.id] ?? [])).filter{item in
                // A checked habit is not known recorded time, but it does not
                // need to be proposed again today. Nor do we arbitrarily
                // shorten a concrete (not confirmed divisible) activity to
                // force it into the goal's remaining target.
                item.id != genericID && !existingItems.contains(item.id) && !checkedHabits.contains(item.id)
                    && !newHabitIDs.contains(item.id) && (!habitIDs.contains(item.id) || !recordedItems.contains(item.id))
                    && (includeHabits || !habitIDs.contains(item.id))
                    && (evidenceByItem[item.id]?.median ?? item.minutes)<=deficit
            }.sorted {
                let a=evidenceByItem[$0.id],b=evidenceByItem[$1.id]
                let fitsA=min(deficit,a?.median ?? $0.minutes)<=singleWindowCapacity ? 1:0
                let fitsB=min(deficit,b?.median ?? $1.minutes)<=singleWindowCapacity ? 1:0
                let ar=[fitsA,a?.days ?? 0,a?.habitDays ?? 0,a?.durations.count ?? 0,a?.completionRate ?? 50]
                let br=[fitsB,b?.days ?? 0,b?.habitDays ?? 0,b?.durations.count ?? 0,b?.completionRate ?? 50]
                return ar != br ? br.lexicographicallyPrecedes(ar) : $0.id<$1.id
            }
            // Only a genuinely new concrete activity can be proposed as
            // an indivisible block. The independent "time for goal" fallback
            // is divisible and limited to the remaining target, never a copy
            // of a user-authored activity already present on this date.
            let linked=choices.first
            var linkedLength=0
            if let item=linked {
                let observed=evidenceByItem[item.id], id="1-goal-"+goal.id
                linkedLength=observed?.median ?? item.minutes
                candidates.append(.init(id:id,title:title(item),minutes:linkedLength,goalID:goal.id,
                    energy:item.energy,completionRate:observed?.completionRate,splittable:false,goalAction:true))
                sources[id] = .init(previousStart:nil,item:item,planID:nil,goalID:goal.id,original:nil,evidence:observed)
            }
            let remaining=max(0,deficit-linkedLength)
            guard remaining>0,!existingItems.contains(genericID) else{continue}
            // If a sibling workspace has assigned the reserved ID to another
            // goal, don't generate anything that would overwrite that link.
            if let prior=book.goalAssignments?[genericID],prior != goal.id {continue}
            let item=Pastime(id:genericID,category:"work",minutes:50,energy:1,resource:"none",name:goal.title)
            let id=(linked==nil ? "1-goal-":"2-goal-")+goal.id
            candidates.append(.init(id:id,title:title(item),minutes:min(1440,remaining),goalID:goal.id,
                energy:item.energy,splittable:true))
            sources[id] = .init(previousStart:nil,item:item,planID:nil,goalID:goal.id,original:nil,evidence:nil)
        }
        input.candidates=candidates
        var proposal=ProPlanner.make(input)
        // If a selected future activity cannot be relocated, make its old
        // slot fixed again and recalculate. No other work may consume that
        // space. Each pass removes at least one candidate, so it terminates.
        var retained=[ProPlanner.Deferred]()
        while proposal.errors.isEmpty {
            let placed=Set(proposal.blocks.compactMap(\.candidateID))
            let cannotMove=input.candidates.filter { candidate in
                guard candidate.intent=="reschedule",!placed.contains(candidate.id),
                      let source=sources[candidate.id],let original=source.original,
                      let minute=original.startMinute else{return false}
                return minute>=exactEarliest
            }
            if cannotMove.isEmpty {break}
            let ids=Set(cannotMove.map(\.id))
            for candidate in cannotMove {
                guard let original=sources[candidate.id]?.original,let minute=original.startMinute else{continue}
                var fixed=input.fixed ?? []
                fixed.append(.init(id:original.id,startMinute:minute,endMinute:minute+original.item.minutes,
                    goalID:sources[candidate.id]?.goalID,status:"pending"))
                input.fixed=fixed
                retained.append(.init(candidateID:candidate.id,reason:"no-time",remainingMinutes:original.item.minutes))
            }
            input.candidates.removeAll{ids.contains($0.id)}
            proposal=ProPlanner.make(input)
        }
        proposal.deferred += retained.sorted{$0.candidateID<$1.candidateID}
        let available=ProPlanner.availableWindows(input).reduce(0){$0+$1.endMinute-$1.startMinute}
        return .init(date:date,budget:budget ?? available,requestedBudget:budget,requestedStart:earliest,
            calendarMinutes:available,windowStart:start,windowEnd:end,startFromHistory:earliest==nil && observed != nil,
            observedStartDays:earliest==nil ? observed?.days:nil,
            energy:energy,adaptive:adaptive,includeHabits:includeHabits,moveIDs:moveIDs,input:input,proposal:proposal,sources:sources,calendarSnapshot:plans)
    }

    static func applying(_ draft:ProWorkspacePlan, fresh:ProWorkspacePlan, book:DayBook,
                         items:[Pastime], breakTitle:String, now:Date) throws -> DayBook {
        guard draft==fresh, !draft.proposal.blocks.isEmpty, draft.proposal.errors.isEmpty else{throw ProWorkspaceFailure.stale}
        var book=book, changed=Set<String>()
        let target=LocalDay.string(draft.date)
        let known=Set(items.map(\.id))
        let recorded=Set(book.history.compactMap(\.planID)).union((book.focusLinks ?? [:]).values.compactMap(\.planID))
        // Remove only the originals which will actually be moved, from the
        // temporary candidate book. This makes swaps/overlaps between selected
        // slots atomic, without losing any unplaced or unselected activity.
        for block in draft.proposal.blocks {
            guard let id=block.candidateID,let source=fresh.sources[id],let existing=source.planID else{continue}
            guard changed.insert(existing).inserted,let prior=source.original,prior.id==existing,
                  prior.isOpen,prior.item.minutes==block.minutes,!recorded.contains(existing),
                  let without=book.removingPlan(prior) else{throw ProWorkspaceFailure.stale}
            book=without
        }
        for block in draft.proposal.blocks {
            let minutes=block.minutes
            let proposed:ActivityPlan
            let original:ActivityPlan?
            if block.kind=="break" {
                let item=Pastime(id:"pro-rest-\(minutes)",category:"rest",minutes:minutes,energy:0,resource:"none",name:breakTitle)
                proposed=ActivityPlan(item:item,day:target,startMinute:block.startMinute)
                original=nil
                if !known.contains(item.id) && !book.own.contains(where:{$0.id==item.id}) {book.own.append(item)}
            } else {
                guard let id=block.candidateID,let source=fresh.sources[id] else{throw ProWorkspaceFailure.invalid}
                if let existing=source.planID {
                    guard changed.contains(existing),let prior=source.original,
                          prior.id==existing,prior.isOpen,prior.item.minutes==minutes else{throw ProWorkspaceFailure.stale}
                    var plan=prior;plan.startMinute=block.startMinute
                    proposed=plan;original=nil
                } else {
                    var item=source.item
                    item.minutes=minutes
                    if let goalID=source.goalID {
                        if let prior=book.goalAssignments?[item.id],prior != goalID {throw ProWorkspaceFailure.stale}
                        if book.goalAssignments==nil {book.goalAssignments=[:]}
                        book.goalAssignments?[item.id]=goalID
                    }
                    proposed=ActivityPlan(item:item,day:target,startMinute:block.startMinute)
                    original=nil
                    if !known.contains(item.id) && !book.own.contains(where:{$0.id==item.id}) {book.own.append(source.item)}
                }
            }
            guard let next=book.editingFuturePlan(proposed,replacing:original,dayLimit:book.dayEndMinutes,now:now) else{throw ProWorkspaceFailure.overlap}
            book=next
        }
        return book
    }
}

#if os(macOS) && !PRO_PLANNING_MODEL_TEST
@MainActor extension AppState {
    func buildProPlan(date: Date, budget: Int?, energy: Int?, adaptive: Bool, includeHabits: Bool = true, moveIDs: Set<String> = [],
                      earliest: Int? = nil, now: Date = Date()) throws -> ProWorkspacePlan {
        guard hasPro, !dayError, !hasOpenInterval, day.active==nil else { throw ProWorkspaceFailure.access }
        return try NativeProPlanning.build(book:day,goals:goals,sessions:sessions,goalActivity:goalActivity,
            items:pastimes,title:title,workspace:proWorkspaceGeneration,date:date,budget:budget,energy:energy,
            adaptive:adaptive,includeHabits:includeHabits,moveIDs:moveIDs,earliest:earliest,now:now)
    }

    func applyProPlan(_ draft: ProWorkspacePlan, now: Date = Date()) throws {
        guard hasPro, !dayError, !hasOpenInterval, day.active==nil else {throw ProWorkspaceFailure.access}
        guard let workspace=draft.input.workspaceGeneration, workspace==proWorkspaceGeneration else{throw ProWorkspaceFailure.stale}
        let fresh=try buildProPlan(date:draft.date,budget:draft.requestedBudget,energy:draft.energy,adaptive:draft.adaptive,includeHabits:draft.includeHabits,
            moveIDs:draft.moveIDs,earliest:draft.requestedStart,now:now)
        let book=try NativeProPlanning.applying(draft,fresh:fresh,book:day,items:pastimes,
            breakTitle:language=="ru" ? "Перерыв":"Break",now:now)
        guard hasPro,commitCalendarEdit(book,workspace:workspace) else{throw ProWorkspaceFailure.invalid}
        plannerDate=draft.date
    }
    @discardableResult
    func updateProGoalPreference(_ preference: ProGoalPreference, workspace: UUID? = nil,
                                 expected: ProGoalPreference? = nil) -> Bool {
        let scope=workspace ?? proWorkspaceGeneration
        guard hasPro, !dayError,scope==proWorkspaceGeneration,goals.contains(where:{$0.id==preference.id}),
            (1...3).contains(preference.priority), preference.deadlineDay.map(DayCloudCodec.validDay) ?? true else {return false}
        let current=day.proGoalPreferences?.first{$0.id==preference.id} ?? .init(id:preference.id)
        if let expected, current != expected {return false}
        var book=day
        var values=book.proGoalPreferences ?? []
        values.removeAll { $0.id==preference.id };values.append(preference)
        book.proGoalPreferences=values
        return commitCalendarEdit(book,workspace:scope)
    }

    func saveProTemplate(name: String, date: Date, workspace: UUID? = nil) throws {
        let scope = workspace ?? proWorkspaceGeneration
        guard hasPro,!dayError,scope == proWorkspaceGeneration else {throw ProWorkspaceFailure.access}
        let template=try ProTemplates.capture(id:UUID().uuidString,name:name,day:LocalDay.string(date),
            plans:day.activityPlans ?? [],activePlanID:day.active?.planID,goalAssignments:day.goalAssignments ?? [:])
        // A template too large for v3 must not disable sync for the account.
        _ = try SyncCodec.encode(template)
        var book=day;book.proTemplates=(book.proTemplates ?? [])+[template]
        guard commitCalendarEdit(book,workspace:scope) else {throw ProWorkspaceFailure.invalid}
    }
    func proTemplateInput(_ template: ProTemplates.Template, start: Date, weeks: Int, now: Date = .now) throws -> ProTemplates.Input {
        guard hasPro,!dayError,LocalDay.string(start)>=LocalDay.string(now) else {throw ProWorkspaceFailure.access}
        guard day.proTemplates?.contains(template) == true else { throw ProWorkspaceFailure.stale }
        var input = ProTemplates.Input(template:template,startDay:LocalDay.string(start),weeks:weeks,plans:day.activityPlans ?? [],
            activePlanID:day.active?.planID,goalAssignments:day.goalAssignments ?? [:],goalIDs:Set(goals.map(\.id)),endMinute:day.dayEndMinutes)
        input.workspaceGeneration = proWorkspaceGeneration
        if Calendar.current.isDate(start,inSameDayAs:now) {
            input.earliestStartMinute = PlannerCalendarGeometry.earliestManualMinute(date:start,now:now)
        }
        input.recordedPlanIDs = Set(day.history.compactMap(\.planID))
            .union((day.focusLinks ?? [:]).values.compactMap(\.planID))
        return input
    }
    func applyProTemplate(_ preview: ProTemplates.Preview, template: ProTemplates.Template, start: Date, weeks: Int,
                          now: Date = .now) throws {
        guard hasPro,!dayError,!hasOpenInterval,day.active==nil else {throw ProWorkspaceFailure.access}
        guard let workspace=preview.workspaceGeneration,workspace==proWorkspaceGeneration,
              !preview.additions.isEmpty, let current=day.proTemplates?.first(where:{$0.id==template.id}),current==template,
              ProTemplates.isFresh(preview,input:try proTemplateInput(current,start:start,weeks:weeks,now:now)) else {throw ProWorkspaceFailure.stale}
        var book=day
        for p in preview.additions {
            guard let next=book.editingFuturePlan(p,replacing:nil,dayLimit:book.dayEndMinutes,now:now) else {throw ProWorkspaceFailure.overlap}
            book=next
            if !pastimes.contains(where:{$0.id==p.item.id}) && !book.own.contains(where:{$0.id==p.item.id}) {book.own.append(p.item)}
        }
        for link in preview.assignments {
            if let other=book.goalAssignments?[link.itemID],other != link.goalID {continue}
            if book.goalAssignments==nil {book.goalAssignments=[:]}
            book.goalAssignments?[link.itemID]=link.goalID
        }
        guard hasPro else {throw ProWorkspaceFailure.access}
        guard commitCalendarEdit(book,workspace:workspace) else {throw ProWorkspaceFailure.invalid}
        plannerDate=start
    }
    @discardableResult
    func removeProTemplate(_ expected: ProTemplates.Template,workspace: UUID) -> Bool {
        guard hasPro,!dayError,workspace==proWorkspaceGeneration,
              day.proTemplates?.filter({$0.id==expected.id}) == [expected] else {return false}
        var book=day
        book.proTemplates?.removeAll { $0.id==expected.id }
        return commitCalendarEdit(book,workspace:workspace)
    }
}
#endif
