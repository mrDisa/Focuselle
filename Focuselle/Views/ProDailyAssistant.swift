import SwiftUI

private typealias AssistantState<Value> = SwiftUI.State<Value>

/// The daily entry point is a read-only proposal, not a second calendar.
struct ProDailyAssistant: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let now: Date
    @AssistantState<ProWorkspacePlan?> private var draft = nil

    private struct Revision: Equatable {
        let day: String
        let minute: Int
        let scope: UUID
        let plans: [ActivityPlan]
        let goals: [PersonalGoal]
        let preferences: [ProGoalPreference]
        let habits: [String]
        let checked: [String: Set<String>]
        let historyCount: Int
        let sessionCount: Int
        let goalSegments: Int
        let end: Int
    }

    private var revision: Revision {
        let cal=Calendar.current
        return .init(day:LocalDay.string(now),minute:cal.component(.hour,from:now)*60+cal.component(.minute,from:now),
            scope:state.proWorkspaceGeneration,plans:state.day.plans(on:now),goals:state.goals,
            preferences:state.day.proGoalPreferences ?? [],habits:state.day.habitIDs ?? [],
            checked:state.day.habitChecks ?? [:],historyCount:state.day.history.count,
            sessionCount:state.sessions.count,goalSegments:state.goalActivity.count,end:state.day.dayEndMinutes)
    }

    private var ru: Bool { state.language == "ru" }
    private func text(_ r:String,_ e:String)->String {ru ? r:e}
    private func open(_ page:ProPage) {
        guard state.hasPro,!state.hasOpenInterval,state.day.active==nil else{return}
        state.plannerDate=now
        state.openPro(page)
    }

    var body: some View {
        let pending=state.day.plans(on:now).filter{$0.review?.outcome == .skipped && !$0.item.id.hasPrefix("pro-rest-")}
        let conflicts=NativeProPlanning.scheduleConflicts(book:state.day,sessions:state.sessions,date:now,now:now)
        let blocks=draft?.proposal.blocks.filter{$0.kind=="activity"} ?? []
        let deferred=draft?.proposal.deferred.filter{$0.reason=="no-time"}.count ?? 0
        Group {
            if state.hasPro && (!blocks.isEmpty || !pending.isEmpty || deferred>0) {
                VStack(alignment:.leading,spacing:12) {
                HStack(spacing:8) {
                    Image(systemName:"calendar.badge.clock").font(.system(size:16,weight:.medium)).foregroundStyle(palette.secondary)
                    Text(text("Что успеть сегодня","What fits today")).font(.system(size:16,weight:.medium))
                    ProBadge(palette:palette)
                    Spacer(minLength:4)
                }
                if let draft,!blocks.isEmpty {
                    Text(state.actualActivityTime(Double(draft.proposal.plannedMinutes*60))+" "+text("на предложенные занятия","for suggested activities"))
                        .font(.system(size:21,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                    ForEach(Array(blocks.prefix(2).enumerated()),id:\.offset) { _, block in
                        HStack(spacing:8) {
                            Text(plannedTime(block.startMinute)).font(.system(size:13,weight:.medium)).monospacedDigit()
                                .foregroundStyle(palette.secondary).frame(width:42,alignment:.leading)
                            Text(block.candidateID.flatMap{draft.sources[$0]}.map{state.title($0.item)} ?? block.title ?? "")
                                .font(.callout).lineLimit(1)
                            Spacer(minLength:4)
                            Text(state.actualActivityTime(Double(block.minutes*60))).font(.caption).foregroundStyle(palette.secondary)
                        }
                    }
                    if blocks.count>2 {Text(text("И ещё ","Plus ")+String(blocks.count-2)+text(" блока"," blocks")).font(.caption).foregroundStyle(palette.secondary)}
                } else if deferred>0 {
                    Label(text("Не всё помещается в доступное время","Not everything fits today"),systemImage:"clock")
                        .font(.callout).foregroundStyle(palette.secondary)
                }
                if !conflicts.isEmpty {
                    Label(text("Проверь занятия, пересёкшиеся с учтённым временем: ","Review activities that overlap recorded time: ")+String(conflicts.count),systemImage:"clock.badge.exclamationmark")
                        .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                } else if !pending.isEmpty {
                    Text(text("Есть пропущенные занятия: ","Skipped activities: ")+String(pending.count) +
                         text(". Если не успел, предложим новый срок."," . If unfinished, choose a new time."))
                        .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8){actions(hasPlan:!blocks.isEmpty || deferred>0,hasMissed:!pending.isEmpty)}
                    VStack(alignment:.leading,spacing:8){actions(hasPlan:!blocks.isEmpty || deferred>0,hasMissed:!pending.isEmpty)}
                }
                }.padding(16).workspacePanel(palette,radius:16)
            }
        }.task(id:revision) {
                guard state.hasPro,!state.hasOpenInterval,state.day.active==nil,!state.dayError else{draft=nil;return}
                await Task.yield()
                guard !Task.isCancelled else{return}
                draft=try? state.buildProPlan(date:now,budget:nil,energy:nil,adaptive:false,now:now)
            }
    }

    @ViewBuilder private func actions(hasPlan:Bool,hasMissed:Bool)->some View {
        if hasPlan {
            Button(text("Распределить по календарю","Arrange in calendar")){open(.plan)}
                .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
        }
        if hasMissed {
            Button(text("Перенести незавершённое","Reschedule unfinished")){open(.adapt)}
                .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:!hasPlan))
        }
    }
}
