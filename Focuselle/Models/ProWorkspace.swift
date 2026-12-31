import Foundation

enum ProPage: String, CaseIterable, Identifiable {
    case overview, plan, adapt, report, protect, templates
    var id: String { rawValue }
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

struct ProWorkspacePlan {
    struct Source: Equatable {
        let previousStart: Int?
        let item: Pastime
        let planID: String?
        let goalID: String?
    }
    let date: Date
    let budget: Int
    let energy: Int?
    let adaptive: Bool
    let input: ProPlanner.Input
    let proposal: ProPlanner.Proposal
    let sources: [String: Source]
}
enum ProWorkspaceFailure: Error { case access, invalid, stale, overlap }

@MainActor extension AppState {
    func proCompletionRate(itemID: String, before date: Date) -> Int? {
        let calendar=Calendar.current
        let lower=calendar.date(byAdding:.day,value:-28,to:calendar.startOfDay(for:date)) ?? date
        let key=LocalDay.string(date), first=LocalDay.string(lower)
        let history=(day.activityPlans ?? []).filter { $0.item.id==itemID && $0.day>=first && $0.day<key && !$0.isOpen }
        guard history.count>=3 else { return nil }
        return Int((100.0*Double(history.filter { $0.completedAt != nil }.count)/Double(history.count)).rounded())
    }
    func buildProPlan(date: Date, budget: Int, energy: Int?, adaptive: Bool, now: Date = Date()) throws -> ProWorkspacePlan {
        guard hasPro, !dayError, !hasOpenInterval, day.active==nil else { throw ProWorkspaceFailure.access }
        let calendar=Calendar.current
        guard calendar.startOfDay(for:date)>=calendar.startOfDay(for:now), (5...1440).contains(budget) else { throw ProWorkspaceFailure.invalid }
        let target=LocalDay.string(date), current=LocalDay.string(now), end=day.dayEndMinutes
        let parts=calendar.dateComponents([.hour,.minute],from:now)
        let rawMinute=(parts.hour ?? 0)*60+(parts.minute ?? 0)
        let start=min(end, target==current ? (rawMinute+4)/5*5 : 9*60)
        let weekday=(calendar.component(.weekday,from:date)+5)%7
        // Real locally stored sessions and activity rows only: no passive
        // device telemetry is needed or uploaded to make a recommendation.
        let daily=ProAnalytics.report(dayBook:day,goals:goals,sessions:sessions,goalActivity:goalActivity,tasks:tasks,endingAt:date,dayCount:1)
        let weekly=ProAnalytics.report(dayBook:day,goals:goals,sessions:sessions,goalActivity:goalActivity,tasks:tasks,endingAt:date,dayCount:weekday+1)
        let preferences=day.proGoalPreferences ?? []
        var inputGoals=[ProPlanner.Goal](), fixed=[ProPlanner.Fixed](), candidates=[ProPlanner.Candidate]()
        var sources=[String:ProWorkspacePlan.Source]()
        for goal in goals {
            let preference=preferences.first { $0.id==goal.id }
            let week=goal.period == .week
            let report=week ? weekly:daily
            let done=Int(max(0,min(100000,(report.goals.first { $0.id==goal.id }?.actualMinutes ?? 0).rounded())))
            let deadline=preference?.deadlineDay.flatMap { LocalDay.date($0) }.flatMap { calendar.dateComponents([.day],from:calendar.startOfDay(for:date),to:calendar.startOfDay(for:$0)).day }
            inputGoals.append(.init(id:goal.id,title:goal.title,targetMinutes:goal.targetMinutes,completedMinutes:done,
                daysRemaining:week ? 7-weekday:1,priority:preference?.priority,deadlineDays:deadline))
        }
        for plan in day.plans(on:date) where plan.review == nil || plan.completedAt != nil {
            let goalID=day.goalAssignments?[plan.item.id]
            let startMinute=plan.startMinute
            let endMinute=startMinute.map { min(1440,$0+plan.item.minutes) }
            // Rounding up to the next slot must not turn a still-running
            // appointment or a future morning into a missed activity.
            let past = adaptive && target == current && plan.completedAt == nil &&
                (endMinute ?? 1441) <= rawMinute && !plan.item.id.hasPrefix("pro-rest-")
            if let a=startMinute, let b=endMinute, b>a, !past {
                fixed.append(.init(id:plan.id,startMinute:a,endMinute:b,goalID:goalID,status:plan.completedAt != nil ? "completed":"pending"))
            } else if plan.completedAt==nil {
                let id="0-plan-"+plan.id
                candidates.append(.init(id:id,title:title(plan.item),minutes:min(1440,plan.item.minutes),goalID:goalID,energy:plan.item.energy,completionRate:proCompletionRate(itemID:plan.item.id,before:date),splittable:false,intent:past ? "missed":"planned"))
                sources[id] = .init(previousStart:startMinute,item:plan.item,planID:plan.id,goalID:goalID)
            }
        }
        // Rescheduling only offers existing activities. Never replace an
        // unscheduled activity with a second, generated copy of its goal.
        let queuedGoals = Set(candidates.compactMap { $0.goalID })
        for goal in inputGoals where !adaptive && !queuedGoals.contains(goal.id) && goal.completedMinutes < goal.targetMinutes {
            let linked=pastimes.first { day.goalAssignments?[$0.id]==goal.id }
            let item=linked ?? Pastime(id:"pro-goal-"+goal.id,category:"work",minutes:50,energy:1,resource:"none",name:goal.title)
            let id="1-goal-"+goal.id
            candidates.append(.init(id:id,title:title(item),minutes:min(1440,max(5,goal.targetMinutes-goal.completedMinutes)),goalID:goal.id,energy:item.energy,completionRate:proCompletionRate(itemID:item.id,before:date),splittable:true))
            sources[id] = .init(previousStart:nil,item:item,planID:nil,goalID:goal.id)
        }
        var input=ProPlanner.Input(nowMinute:start,endMinute:max(start,end),budgetMinutes:budget,fixed:fixed,goals:inputGoals,candidates:candidates,energy:energy,breakMinutes:10,focusBlockMinutes:50)
        input.workspaceGeneration = proWorkspaceGeneration
        return .init(date:date,budget:budget,energy:energy,adaptive:adaptive,input:input,proposal:ProPlanner.make(input),sources:sources)
    }

    func applyProPlan(_ draft: ProWorkspacePlan, now: Date = Date()) throws {
        guard hasPro, !dayError, !hasOpenInterval, day.active==nil else {throw ProWorkspaceFailure.access}
        let fresh=try buildProPlan(date:draft.date,budget:draft.budget,energy:draft.energy,adaptive:draft.adaptive,now:now)
        guard draft.sources == fresh.sources, draft.proposal == fresh.proposal, !draft.proposal.blocks.isEmpty, draft.proposal.errors.isEmpty else {throw ProWorkspaceFailure.stale}
        var book=day
        var changed=Set<String>()
        let target=LocalDay.string(draft.date)
        for block in draft.proposal.blocks {
            let minutes=block.minutes
            if block.kind=="break" {
                let item=Pastime(id:"pro-rest-\(minutes)",category:"rest",minutes:minutes,energy:0,resource:"none",name:language=="ru" ? "Перерыв":"Break")
                guard book.savePlan(ActivityPlan(item:item,day:target,startMinute:block.startMinute)) else {throw ProWorkspaceFailure.overlap}
                if !pastimes.contains(where:{$0.id==item.id}) && !book.own.contains(where:{$0.id==item.id}) {book.own.append(item)}
                continue
            }
            guard let id=block.candidateID,let source=fresh.sources[id] else {throw ProWorkspaceFailure.invalid}
            if let existing=source.planID {
                guard changed.insert(existing).inserted,
                      var plan=book.activityPlans?.first(where:{$0.id==existing}),plan.isOpen,
                      plan.item.minutes==minutes else {throw ProWorkspaceFailure.stale}
                plan.startMinute=block.startMinute
                guard book.savePlan(plan) else {throw ProWorkspaceFailure.overlap}
            } else {
                var item=source.item
                item.minutes=minutes
                if let goalID=source.goalID {
                    if let prior=book.goalAssignments?[item.id],prior != goalID {throw ProWorkspaceFailure.stale}
                    if book.goalAssignments==nil {book.goalAssignments=[:]}
                    book.goalAssignments?[item.id]=goalID
                }
                guard book.savePlan(ActivityPlan(item:item,day:target,startMinute:block.startMinute)) else {throw ProWorkspaceFailure.overlap}
                if !pastimes.contains(where:{$0.id==item.id}) && !book.own.contains(where:{$0.id==item.id}) {book.own.append(source.item)}
            }
        }
        guard hasPro else {throw ProWorkspaceFailure.access}
        day=book
        plannerDate=draft.date
    }
    func updateProGoalPreference(_ preference: ProGoalPreference) {
        guard hasPro, !dayError, goals.contains(where:{$0.id==preference.id}), (1...3).contains(preference.priority), preference.deadlineDay.map(DayCloudCodec.validDay) ?? true else {return}
        var book=day
        var values=book.proGoalPreferences ?? []
        values.removeAll { $0.id==preference.id };values.append(preference)
        book.proGoalPreferences=values;day=book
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
