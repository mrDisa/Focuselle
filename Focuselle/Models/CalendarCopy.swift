import Foundation

struct CalendarCopy: Equatable {
    let source: Date
    let dates: [Date]
    let zone: String
    let workspace: UUID
    let originals: [ActivityPlan]
    let previews: [ProTemplates.Preview]
    var additions: [ActivityPlan] { previews.flatMap(\.additions) }

    static func targets(_ starts: Set<Date>, weeks: Int) throws -> [Date] {
        guard (1...24).contains(starts.count), (1...8).contains(weeks) else { throw ProWorkspaceFailure.invalid }
        var result = Set<Date>()
        for start in starts {
            for week in 0..<weeks {
                guard let date = Calendar.current.date(byAdding:.day,value:7*week,to:start) else { throw ProWorkspaceFailure.invalid }
                result.insert(Calendar.current.startOfDay(for:date))
            }
        }
        guard result.count <= 24 else { throw ProWorkspaceFailure.invalid }
        return result.sorted()
    }
}

@MainActor extension AppState {
    func previewCalendarCopy(from source: Date, to dates: [Date], now: Date = .now) throws -> CalendarCopy {
        guard hasPro, !dayError, !hasOpenInterval, day.active == nil,
              accountSyncStatus != .conflict, accountSyncStatus != .localFailure else { throw ProWorkspaceFailure.access }
        let targets = try CalendarCopy.targets(Set(dates),weeks:1)
        let key = LocalDay.string(source)
        let originals = day.plans(on:source)
        // Capture the schedule only. Never transfer an outcome, session or review.
        let rows = originals.map { ActivityPlan(id:$0.id,item:$0.item,day:$0.day,startMinute:$0.startMinute) }
        let template = try ProTemplates.capture(id:"copy-"+key,name:"Copy",day:key,plans:rows,
                                                goalAssignments:day.goalAssignments ?? [:])
        let recorded = Set(day.history.compactMap(\.planID)).union((day.focusLinks ?? [:]).values.compactMap(\.planID))
        let previews = try targets.map { date -> ProTemplates.Preview in
            let target = LocalDay.string(date)
            guard target != key, target >= LocalDay.string(now) else { throw ProWorkspaceFailure.invalid }
            var input = ProTemplates.Input(template:template,startDay:target,plans:day.activityPlans ?? [],
                goalAssignments:day.goalAssignments ?? [:],goalIDs:Set(goals.map(\.id)),endMinute:day.dayEndMinutes)
            input.workspaceGeneration = proWorkspaceGeneration
            input.recordedPlanIDs = recorded
            if Calendar.current.isDate(date,inSameDayAs:now) {
                input.earliestStartMinute = PlannerCalendarGeometry.earliestManualMinute(date:date,now:now) ?? 1440
            }
            return try ProTemplates.preview(input)
        }
        return CalendarCopy(source:source,dates:targets,zone:TimeZone.current.identifier,workspace:proWorkspaceGeneration,
                            originals:originals,previews:previews)
    }

    func applyCalendarCopy(_ value: CalendarCopy, now: Date = .now) throws {
        guard !value.additions.isEmpty, value.workspace == proWorkspaceGeneration,
              try previewCalendarCopy(from:value.source,to:value.dates,now:now) == value else { throw ProWorkspaceFailure.stale }
        var next = day
        for plan in value.additions {
            guard let updated = next.editingFuturePlan(plan,replacing:nil,dayLimit:next.dayEndMinutes,now:now)
            else { throw ProWorkspaceFailure.overlap }
            next = updated
        }
        guard commitCalendarEdit(next,workspace:value.workspace) else { throw ProWorkspaceFailure.invalid }
        if let first = value.additions.first, let date = LocalDay.date(first.day) { plannerDate = date }
    }
}
