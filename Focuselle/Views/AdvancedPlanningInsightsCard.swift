import SwiftUI
import AppKit
import UniformTypeIdentifiers

private typealias InsightState<T> = SwiftUI.State<T>

/// Embed in ReviewView. The insight window deliberately ignores the Free chart's range.
struct AdvancedPlanningInsightsCard: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    @InsightState private var result: AdvancedPlanningInsights?
    @InsightState private var generation: UUID?
    @InsightState private var refresh = 0
    @InsightState private var durationNotice = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func t(_ ru:String,_ en:String) -> String { state.language == "ru" ? ru : en }
    private func minutes(_ value:Double) -> String {
        if value > 0 && value < 1 { return t("<1 мин","<1 min") }
        let number = value.formatted(.number.locale(state.locale).precision(.fractionLength(0...1)))
        return number + t(" мин"," min")
    }

    var body: some View {
        if state.hasPro && !state.dayError && state.storageReady {
            VStack(alignment:.leading,spacing:14) {
                HStack(spacing:8) {
                    Image(systemName:"scope")
                    Text(t("Точнее планировать","Plan more accurately")).font(.headline)
                    Spacer(minLength:0)
                    ProBadge(palette:palette)
                }
                if let result, generation == state.proWorkspaceGeneration {
                    ForEach(Array(result.estimates.prefix(3)),id:\.item.id) { estimate in
                        estimateRow(estimate)
                        if estimate.item.id != result.estimates.prefix(3).last?.item.id { Divider() }
                    }
                    if result.estimates.count>3 {
                        ProDisclosure(title:t("Ещё \(result.estimates.count-3) занятий","\(result.estimates.count-3) more activities"),palette:palette) {
                            ForEach(Array(result.estimates.dropFirst(3)),id:\.item.id) { estimate in
                                Divider();estimateRow(estimate)
                            }
                        }
                    }
                    if let pace = result.pace {
                        if result.estimate != nil { Divider() }
                        paceRow(pace)
                    }
                    if result.pace == nil && result.estimate == nil {
                        Text(t("Пока мало данных. Для оценки нужны замеры одного занятия по плану в три разных дня. Для цели — записи хотя бы за три дня в каждом из двух последних периодов по 7 дней.",
                               "Not enough data. Estimates need the same completed activity timed on three days. Goals need three recorded days in each of the last two seven-day periods."))
                            .font(.callout).foregroundStyle(palette.secondary)
                    } else {
                        Button {
                            guard state.hasPro, generation == state.proWorkspaceGeneration else { return }
                            state.plannerDate = .now
                            state.openPlanner()
                        } label: {
                            HStack {
                                Text(t("Открыть календарь","Open calendar"))
                                Spacer(minLength:4)
                                Image(systemName:"arrow.right")
                            }
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:38))
                            .accessibilityIdentifier("insights.openSmartPlan")
                    }
                } else {
                    Text(t("Проверяем записи…","Checking records…")).font(.callout).foregroundStyle(palette.secondary)
                }
                if !durationNotice.isEmpty {
                    Text(durationNotice).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            .fixedSize(horizontal:false,vertical:true)
            .foregroundStyle(palette.ink).padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .workspacePanel(palette,radius:18)
            .onChange(of:state.proWorkspaceGeneration) { _,_ in durationNotice="" }
            .onReceive(state.$day.dropFirst()) { _ in refresh += 1 }
            .onReceive(state.$sessions.dropFirst()) { _ in refresh += 1 }
            .onReceive(state.$goals.dropFirst()) { _ in refresh += 1 }
            .onReceive(state.$goalActivity.dropFirst()) { _ in refresh += 1 }
            .task(id:state.proWorkspaceGeneration.uuidString + LocalDay.string(Date()) + "-\(refresh)") {
                let owner = state.proWorkspaceGeneration, book = state.day, sessions = state.sessions
                let goals = state.goals, activity = state.goalActivity, now = Date()
                let next = await Task.detached(priority:.utility) {
                    AdvancedPlanningInsights.make(book:book,sessions:sessions,goals:goals,activity:activity,now:now)
                }.value
                guard !Task.isCancelled, state.hasPro, state.proWorkspaceGeneration == owner else { return }
                withAnimation(reduceMotion ? nil : .focuselle(0.16)) {
                    generation = owner
                    result = next
                }
            }
        }
    }

    private func estimateRow(_ value:AdvancedPlanningInsights.Estimate) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(state.title(value.item)).font(.system(size:16,weight:.semibold))
            Text(t("За последние 28 дней · замеры в \(value.days) дн.","Last 28 days · \(value.days) measured days"))
                .font(.caption).foregroundStyle(palette.secondary)
            HStack(spacing:10) {
                metric(t("План","Plan"),minutes(value.planned))
                metric(t("Обычно","Typical"),minutes(value.actual))
                metric(t("Совет","Suggested"),minutes(Double(value.suggested)))
            }.padding(.vertical,4)
            let difference = minutes(abs(value.error))
            Text(value.error > 0 ? t("Обычно нужно на \(difference) больше, чем в плане.","Typically takes \(difference) longer than planned.") :
                 value.error < 0 ? t("Обычно хватает на \(difference) меньше, чем в плане.","Typically takes \(difference) less than planned.") :
                 t("Обычно время совпадает с планом.","Usually matches the plan."))
                .font(.callout)
            if let current=state.durationCandidate(for:value) {
                Button(t("Использовать \(value.suggested) мин для новых занятий","Use \(value.suggested) min for new activities")) {
                    guard let owner=generation else{return}
                    durationNotice=state.acceptDurationEstimate(value,expected:current,workspace:owner) ?
                        t("Длительность в полке обновлена. Существующие планы не изменены.","Shelf duration updated. Existing plans are unchanged.") :
                        t("Данные изменились. Проверь рекомендацию ещё раз.","Data changed. Check the recommendation again.")
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                 .accessibilityIdentifier("insights.applyDuration")
                Text(t("Изменится только длительность новых занятий из полки.","Only the default duration of future activities from the shelf changes."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private func metric(_ label:String,_ amount:String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary)
            Text(amount).font(.system(size:16,weight:.semibold)).monospacedDigit().minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func paceRow(_ value:AdvancedPlanningInsights.Pace) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(value.title).font(.system(size:16,weight:.semibold))
            let gap = minutes(value.target-value.recent)
            switch value.status {
            case .behind:
                Text(t("За 7 завершённых дней записано на \(gap) меньше текущей нормы.","Logged \(gap) below the current target in the last 7 complete days."))
            case .steady:
                Text(t("Текущая норма достигнута два периода подряд.","Current target met in both periods."))
            case .variable:
                Text(t("Норма достигнута за последние 7 дней. В предыдущие 7 дней было меньше нормы.","Only the latest seven-day period met the current target."))
            }
            let target = minutes(value.target)
            Text(t("Норма на 7 дней · \(target)","7-day target · \(target)")).foregroundStyle(palette.secondary)
            paceLine(t("Последние 7 дней","Last 7 full days"),value.recent,value.days)
            paceLine(t("Предыдущие 7","Previous 7"),value.previous,value.previousDays)
        }.font(.callout)
    }

    private func paceLine(_ title:String,_ amount:Double,_ days:Int) -> some View {
        HStack(spacing:8) {
            Text(title).foregroundStyle(palette.secondary)
            Spacer(minLength:0)
            Text(minutes(amount) + t(" · \(days) дн."," · \(days) d")).monospacedDigit()
        }.font(.caption)
    }
}

/// Explicitly adopt a measured estimate for a custom shelf item; never
/// rewrite existing calendar snapshots, records, goals, or a built-in item.
@MainActor extension AppState {
    func durationCandidate(for estimate:AdvancedPlanningInsights.Estimate)->Pastime? {
        guard hasPro, !dayError, let item=day.own.first(where:{$0.id==estimate.item.id}),
              abs(Double(item.minutes)-estimate.planned)<=estimate.planned*0.25,
              abs(item.minutes-estimate.suggested)>=5 else{return nil}
        return item
    }
    @discardableResult
    func acceptDurationEstimate(_ estimate:AdvancedPlanningInsights.Estimate,expected:Pastime,
                                workspace:UUID,now:Date = .now)->Bool {
        guard hasPro,!dayError,workspace==proWorkspaceGeneration,
              let fresh=AdvancedPlanningInsights.make(book:day,sessions:sessions,goals:goals,
                activity:goalActivity,now:now).estimates.first(where:{$0.item.id==estimate.item.id}),
              fresh.item.id==estimate.item.id,fresh.suggested==estimate.suggested,
              fresh.planned==estimate.planned,fresh.days==estimate.days,
              let current=durationCandidate(for:fresh),current==expected,
              (5...1440).contains(fresh.suggested) else{return false}
        var book=day
        guard let index=book.own.firstIndex(of:current) else{return false}
        book.own[index].minutes=fresh.suggested
        return commitCalendarEdit(book,workspace:workspace)
    }
}

/// Show the measurement exactly where the user picks a recurring activity.
struct ShelfDurationInsight: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let item: Pastime
    @InsightState private var estimate: AdvancedPlanningInsights.Estimate?
    @InsightState private var owner: UUID?
    @InsightState private var revision = 0
    @InsightState private var notice = ""
    private func t(_ ru:String,_ en:String)->String { state.language=="ru" ? ru:en }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if state.hasPro, owner == state.proWorkspaceGeneration, let estimate,
               estimate.item.id == item.id, let current=state.durationCandidate(for:estimate), current==item {
                VStack(alignment:.leading,spacing:8) {
                    Label(t("Подходит по твоей истории","Based on your history"),systemImage:"clock.arrow.circlepath")
                        .font(.system(size:13,weight:.medium))
                    Text(t("Обычно занимает \(state.minutes(Int(estimate.actual.rounded()))) · замеры в \(estimate.days) дн.",
                           "Usually takes \(state.minutes(Int(estimate.actual.rounded()))) · \(estimate.days) measured days"))
                        .font(.caption).foregroundStyle(palette.secondary)
                    Button(t("Заложить \(estimate.suggested) мин","Allow \(estimate.suggested) min")) {
                        guard let owner else{return}
                        notice=state.acceptDurationEstimate(estimate,expected:current,workspace:owner)
                            ? t("Для новых занятий. Старые не изменились.","For new activities. Existing plans unchanged.")
                            : t("Записи изменились. Проверь новый вариант.","Records changed. Review the new estimate.")
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                    .accessibilityIdentifier("shelf.pro.duration")
                }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                    .background(palette.panel,in:RoundedRectangle(cornerRadius:10))
            }
            if !notice.isEmpty && owner==state.proWorkspaceGeneration && state.hasPro {
                Text(notice).font(.caption).foregroundStyle(palette.secondary)
            }
        }
        .onReceive(state.$day.dropFirst()){ _ in revision += 1 }
        .onReceive(state.$sessions.dropFirst()){ _ in revision += 1 }
        .onChange(of:state.proWorkspaceGeneration){ _,_ in estimate=nil;notice="" }
        .task(id:state.proWorkspaceGeneration.uuidString+item.id+"-\(revision)") {
            guard state.hasPro,!state.dayError,state.storageReady else{estimate=nil;return}
            let scope=state.proWorkspaceGeneration, book=state.day, sessions=state.sessions, id=item.id, now=Date()
            let next=await Task.detached(priority:.utility) {
                AdvancedPlanningInsights.make(book:book,sessions:sessions,goals:[],activity:[],now:now)
                    .estimates.first(where:{$0.item.id==id})
            }.value
            guard !Task.isCancelled,state.hasPro,scope==state.proWorkspaceGeneration else{return}
            owner=scope;estimate=next
        }
    }
}

/// The same selected range as the free chart; no passive app time in activity rows.
struct ProPeriodAllocationCard:View {
    @ObservedObject var state:AppState
    let palette:FocusPalette
    let insight:ProgressInsight
    @InsightState private var byGoal=false
    @InsightState private var exportFailed=false
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    private func time(_ value:Double)->String {state.actualActivityTime(max(0,value)*60)}
    private var scale:Double {
        if byGoal {return max(1,insight.report.goals.map{max($0.actualMinutes,$0.targetMinutes)}.max() ?? 1)}
        return max(1,insight.allocation?.rows.map{max($0.actualMinutes,$0.plannedMinutes)}.max() ?? 1)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(t("Куда ушло время","Where your time went")).font(.headline)
                Spacer()
                ProBadge(palette:palette)
                Button(action:export) {
                    Label("CSV",systemImage:"square.and.arrow.down").font(.system(size:12,weight:.medium))
                        .padding(.horizontal,8).frame(height:30)
                        .background(palette.elevated,in:RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain)
                 .help(t("Сохранить отчёт CSV","Save CSV report"))
                 .accessibilityLabel(t("Сохранить отчёт CSV","Save CSV report"))
                 .accessibilityIdentifier("progress.pro.export")
                 .disabled(!state.hasPro || (byGoal ? insight.report.goals.isEmpty : insight.allocation?.rows.isEmpty != false))
            }
            HStack(spacing:6) {
                segment(t("Занятия","Activities"),false)
                segment(t("Цели","Goals"),true)
            }
            if byGoal {
                let goals=insight.report.goals.filter{$0.actualMinutes>0 || $0.targetMinutes>0}.sorted{$0.actualMinutes>$1.actualMinutes}
                Text(t("Факт и текущая норма · автоучёт входит в факт","Actual and current target · automatic time included"))
                    .font(.caption).foregroundStyle(palette.secondary)
                if goals.isEmpty { Text(t("Нет целей с учтённым временем.","No goals with logged time.")).foregroundStyle(palette.secondary).font(.callout) }
                ForEach(Array(goals.prefix(5))) {goal in goalRow(goal)}
                if goals.count>5 {
                    ProDisclosure(title:t("Ещё \(goals.count-5) целей","\(goals.count-5) more goals"),palette:palette) {
                        ForEach(Array(goals.dropFirst(5))) {goal in goalRow(goal)}
                    }
                }
            } else if let allocation=insight.allocation {
                HStack(spacing:12) {
                    Label(t("Факт","Actual"),systemImage:"minus").foregroundStyle(palette.chartInk)
                    Label(t("План","Plan"),systemImage:"minus").foregroundStyle(palette.chartSecondary)
                }.font(.caption)
                if allocation.rows.isEmpty {Text(t("Пока нет записей по занятиям.","No activity records yet.")).font(.callout).foregroundStyle(palette.secondary)}
                ForEach(Array(allocation.rows.prefix(5))) {row in activityRow(row)}
                if allocation.rows.count>5 {
                    ProDisclosure(title:t("Ещё \(allocation.rows.count-5) занятий","\(allocation.rows.count-5) more activities"),palette:palette) {
                        ForEach(Array(allocation.rows.dropFirst(5))) { row in activityRow(row) }
                    }
                }
                if allocation.ambiguousMinutes>0 {Text(t("\(time(allocation.ambiguousMinutes)) пересекаются: не отнесены к отдельному занятию.","\(time(allocation.ambiguousMinutes)) overlap: not assigned to a single activity.")).font(.caption).foregroundStyle(palette.secondary)}
                if allocation.unplacedMinutes>0 {Text(t("Ручные записи без точного интервала: \(time(allocation.unplacedMinutes)).","Records without exact intervals: \(time(allocation.unplacedMinutes)).")).font(.caption).foregroundStyle(palette.secondary)}
            }
            if insight.report.includesPartialDay {Text(t("Текущий день ещё не завершён.","Today is not complete yet.")).font(.caption).foregroundStyle(palette.secondary)}
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:18)
          .accessibilityIdentifier("progress.pro.allocation")
          .alert(t("Не удалось сохранить отчёт","Could not save report"),isPresented:$exportFailed) {
              Button("OK",role:.cancel){}
          }
    }

    private func export() {
        guard state.hasPro else{return}
        let generation=state.proWorkspaceGeneration
        // Capture the exact report being read, not current live state after
        // the user has spent time in a file picker.
        let russian=state.language=="ru"
        let snapshot=ProPeriodCSV.make(insight:insight,byGoal:byGoal,russian:russian) { row in
            row.item.map{state.title($0)} ?? row.title ?? t("Фокус без занятия","Unassigned focus")
        }
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.commaSeparatedText]
        panel.nameFieldStringValue="Focuselle-"+(byGoal ? "goals-":"activities-")+insight.report.startDay+"-"+insight.report.endDay+".csv"
        guard panel.runModal() == .OK,let url=panel.url,
              state.hasPro,state.proWorkspaceGeneration==generation else{return}
        do {try snapshot.write(to:url,options:.atomic)}
        catch {exportFailed=true}
    }
    private func segment(_ title:String,_ goal:Bool)->some View {
        Button {withAnimation(.focuselle(0.16)){byGoal=goal}} label:{
            Text(title).font(.system(size:13,weight:.medium)).frame(maxWidth:.infinity).padding(.vertical,8)
                .foregroundStyle(byGoal==goal ? palette.ink:palette.secondary)
                .background(byGoal==goal ? palette.elevated:Color.clear,in:RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain)
    }
    private func activityRow(_ row:ProActivityAllocation.Row)->some View {
        let title=row.item.map{state.title($0)} ?? row.title ?? t("Фокус без занятия","Unassigned focus")
        return rowBody(title,actual:row.actualMinutes,planned:row.plannedMinutes,previous:row.previousMinutes,detail:nil)
    }
    private func goalRow(_ goal:ProAnalyticsGoal)->some View {
        rowBody(goal.title,actual:goal.actualMinutes,planned:goal.targetMinutes,previous:goal.previousActualMinutes,
                detail:goal.automaticMinutes>0 ? t("Автоучёт: ","Automatic: ")+time(goal.automaticMinutes):nil)
    }
    private func rowBody(_ title:String,actual:Double,planned:Double,previous:Double,detail:String?)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline) {
                Text(title).font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:12)
                Text(time(actual)).font(.system(size:14,weight:.semibold)).monospacedDigit()
            }
            GeometryReader { proxy in
                VStack(alignment:.leading,spacing:3) {
                    ZStack(alignment:.leading) {
                        Capsule().fill(palette.elevated)
                        Capsule().fill(palette.chartInk.opacity(0.82)).frame(width:proxy.size.width*actual/scale)
                    }.frame(height:5)
                    ZStack(alignment:.leading) {
                        Capsule().fill(palette.elevated)
                        Capsule().fill(palette.isClassic ? palette.secondary.opacity(0.55) : palette.chartSecondary.opacity(0.85)).frame(width:proxy.size.width*planned/scale)
                    }.frame(height:3)
                }
            }.frame(height:11)
            HStack(alignment:.top,spacing:5) {
                Text(planned>0 ? t(byGoal ? "Норма: ":"План: ",byGoal ? "Target: ":"Plan: ")+time(planned):t("Вне плана","Not planned"))
                Spacer(minLength:4)
                if previous>0 && !insight.report.includesPartialDay {
                    Text((actual>=previous ? "+":"−")+time(abs(actual-previous))+t(" к пред. периоду"," vs previous"))
                }
            }.font(.caption).foregroundStyle(palette.secondary)
            if let detail {Text(detail).font(.caption).foregroundStyle(palette.secondary)}
        }.padding(.vertical,4)
    }
}


/// A short, actionable weekly report placed in the existing Review section.
/// One period controls the week and the detailed analytics below it.
struct ProWeeklyReviewCard:View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    let range:ReportRange
    let weekly:ProWeeklyReport
    @InsightState private var selectedDay:String?
    @InsightState private var attention:ProAttentionInsight?
    @InsightState private var attentionScope:UUID?
    @InsightState private var reviewRoute:EveningReviewRoute?
    @InsightState private var distractionSetup=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct AttentionRevision:Equatable {
        let scope:UUID
        let first:String
        let last:String
        let revision:Int
        let categories:[String:ActivityCategory]
        let excluded:Set<String>
        let focusMinutes:Double
    }
    private var revision:AttentionRevision {
        .init(scope:state.proWorkspaceGeneration,first:weekly.report.startDay,last:weekly.report.endDay,
              revision:state.proUsageRevision,categories:tracker.ledger.categories,excluded:tracker.ledger.excluded,
              focusMinutes:weekly.report.current.focusMinutes)
    }
    private var currentAttention:ProAttentionInsight? {attentionScope==state.proWorkspaceGeneration ? attention:nil}
    private var totals:ProAnalyticsAggregate {weekly.report.current}
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    private func time(_ minutes:Double)->String {state.actualActivityTime(max(0,minutes)*60)}
    private func dateLabel(_ key:String,weekday:Bool=false)->String {
        guard let date=LocalDay.date(key,timeZone:range.calendar.timeZone) else{return key}
        return weekday ? date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)) :
                         date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))
    }
    private var latestEnd:Date {ProWeeklyPeriod.range(calendar:range.calendar)?.end ?? range.end}
    private func changeWeek(_ amount:Int) {
        guard let date=range.calendar.date(byAdding:.day,value:amount*7,to:range.end),
              let period=ProWeeklyPeriod.range(endingAt:date,calendar:range.calendar) else{return}
        state.selectReportRange(start:period.start,end:period.end)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            header
            if !weekly.hasData {
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"calendar.badge.clock").font(.system(size:20,weight:.medium)).foregroundStyle(palette.secondary)
                    VStack(alignment:.leading,spacing:6) {
                        Text(t("Пока нет записей за неделю","No records this week")).font(.headline)
                        Text(t("Добавь фактическое время или отметь занятия в календаре. Отчёт заполнится по мере использования.",
                               "Log actual time or review activities in your calendar. Your report will fill in as you use Focuselle."))
                            .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        Button(t("Открыть календарь","Open calendar")){state.plannerDate = .now;state.openPlanner()}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                    }
                    Spacer(minLength:0)
                }
            } else {
                overview
                chart
                if weekly.pendingCount>0,let day=weekly.reviewDay {
                    Divider()
                    HStack(alignment:.center,spacing:8) {
                        Image(systemName:"checklist").font(.system(size:16,weight:.medium)).foregroundStyle(palette.secondary)
                        VStack(alignment:.leading,spacing:4) {
                            Text(t("Без отметки: ","Not reviewed: ")+String(weekly.pendingCount))
                                .font(.callout.weight(.medium))
                            Text(t("Не считаем их пропущенными автоматически.","These are not automatically counted as missed."))
                                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer(minLength:4)
                        Button {
                            if let date=LocalDay.date(day,timeZone:range.calendar.timeZone){reviewRoute=EveningReviewRoute(state,date:date)}
                        } label:{
                            Text(dateLabel(day)).lineLimit(1)
                            Image(systemName:"chevron.right").font(.caption)
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                        .help(t("Проверить занятия за этот день","Review activities on this day"))
                    }
                }
                Divider()
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.top,spacing:20) {
                        activityBreakdown.frame(minWidth:235,maxWidth:.infinity,alignment:.leading)
                        goalBreakdown.frame(minWidth:235,maxWidth:.infinity,alignment:.leading)
                    }
                    VStack(alignment:.leading,spacing:16){activityBreakdown;Divider();goalBreakdown}
                }
            }
            Divider()
            attentionView
        }.foregroundStyle(palette.ink).padding(16).frame(maxWidth:.infinity,alignment:.leading)
        .workspacePanel(palette,radius:18)
        .accessibilityIdentifier("progress.pro.weekly")
        .task(id:revision) {
            let requested=revision
            try? await Task.sleep(for:.milliseconds(250))
            guard !Task.isCancelled,state.hasPro,requested==revision else{return}
            let value=state.proAttentionInsight(range:range)
            guard !Task.isCancelled,requested==revision,state.hasPro else{return}
            attentionScope=requested.scope;attention=value
        }
        .onChange(of:state.proWorkspaceGeneration){_,_ in
            selectedDay=nil;attention=nil;attentionScope=nil;reviewRoute=nil;distractionSetup=false
        }
        .focuselleSheet(item:$reviewRoute){EveningReviewView(state:state,route:$0)}
        .focuselleSheet(isPresented:$distractionSetup){DistractionSetupSheet(state:state,tracker:tracker,palette:palette)}
    }
    private var header:some View {
        HStack(alignment:.top,spacing:8) {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:6) {
                    Text(t("Итоги недели","Weekly review")).font(.system(size:19,weight:.semibold))
                        .accessibilityAddTraits(.isHeader)
                    ProBadge(palette:palette)
                }
                Text(dateLabel(weekly.report.startDay)+" — "+dateLabel(weekly.report.endDay))
                    .font(.caption).foregroundStyle(palette.secondary)
                Text(t("7 завершённых дней","7 completed days")).font(.caption2).foregroundStyle(palette.secondary)
            }.layoutPriority(1)
            Spacer(minLength:0)
            HStack(spacing:2) {
                Button {changeWeek(-1)}label:{Image(systemName:"chevron.left").frame(width:28,height:30)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette))
                    .help(t("Предыдущие 7 дней","Previous 7 days"))
                    .accessibilityLabel(t("Предыдущая неделя","Previous week"))
                    .accessibilityIdentifier("progress.pro.weekly.previous")
                Button {changeWeek(1)}label:{Image(systemName:"chevron.right").frame(width:28,height:30)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette)).disabled(range.end>=latestEnd)
                    .help(t("Следующие 7 дней","Next 7 days"))
                    .accessibilityLabel(t("Следующая неделя","Next week"))
                    .accessibilityIdentifier("progress.pro.weekly.next")
            }.fixedSize()
        }
    }
    private var overview:some View {
        VStack(alignment:.leading,spacing:9) {
            Text(t("Учтено занятий и фокуса","Activities and focus logged")).font(.caption).foregroundStyle(palette.secondary)
            HStack(alignment:.firstTextBaseline,spacing:9) {
                Text(time(totals.actualMinutes)).font(.system(size:32,weight:.semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength:4)
                Text(String(totals.activeDays)+t(" из 7 дней с записями"," of 7 days with records"))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            if let delta=weekly.delta {
                Label((delta<0 ? "−":delta>0 ? "+":"")+time(abs(delta))+t(" к предыдущим 7 дням"," vs prior 7 days"),
                      systemImage:delta>0 ? "arrow.up.right":delta<0 ? "arrow.down.right":"minus")
                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
            } else {
                Text(t("Сравнение: нужны записи за оба периода.","Comparison needs records in both periods."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            HStack(alignment:.top,spacing:8) {
                metric(t("Выполнено","Completed"),totals.totalPlans>0 ? "\(totals.completedPlans)/\(totals.totalPlans)":"—")
                metric(t("План","Planned"),time(totals.plannedMinutes))
                metric(t("Фокус","Focus"),time(totals.focusMinutes))
            }
            if totals.plannedMinutes>0 && totals.actualMinutes>0 {
                Text(t("По плану: ","Against plan: ")+time(totals.plannedActualMinutes)+t(" · Вне плана: "," · Unplanned: ")+time(totals.unplannedMinutes))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if totals.unplacedMinutes>0 {
                Text(t("Без точных интервалов: ","Without exact intervals: ")+time(totals.unplacedMinutes))
                    .font(.caption2).foregroundStyle(palette.secondary)
            }
        }
    }
    private func metric(_ label:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size:16,weight:.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth:.infinity,alignment:.leading)
            .padding(8).background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
    }
    private var chart:some View {
        let peak=max(1,weekly.report.days.map{max($0.plannedMinutes,$0.actualMinutes)}.max() ?? 1)
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:12) {
                Label(t("Учтено","Recorded"),systemImage:"minus").foregroundStyle(palette.chartInk)
                Label(t("План","Plan"),systemImage:"minus").foregroundStyle(palette.chartSecondary)
                Spacer(minLength:0)
            }.font(.caption)
            GeometryReader {geo in
                let barWidth:CGFloat=min(23,max(9,geo.size.width/7*0.24))
                HStack(alignment:.bottom,spacing:3) {
                    ForEach(weekly.report.days){day in
                        weekBar(day,peak:peak,width:barWidth)
                    }
                }
            }.frame(height:106)
            if let day=weekly.report.days.first(where:{$0.day==selectedDay}) {
                HStack(spacing:6) {
                    VStack(alignment:.leading,spacing:3) {
                        Text(dateLabel(day.day)).font(.callout.weight(.medium))
                        Text(t("План: ","Plan: ") + time(day.plannedMinutes) + " · " +
                             (day.hasRecords ? t("Учтено: ","Recorded: ") + time(day.actualMinutes) : t("Нет записей","No records")))
                            .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                    Button(t("Записи","Records")){
                        if let date=LocalDay.date(day.day,timeZone:range.calendar.timeZone) {
                            state.selectReportRange(start:date,end:date);state.progressSection = .activities
                        }
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                }.padding(9).background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
                    .accessibilityIdentifier("progress.pro.weekly.selected")
            }
        }
    }
    private func weekBar(_ day:ProAnalyticsDay,peak:Double,width:CGFloat)->some View {
        let planned:CGFloat=day.plannedMinutes>0 ? max(3,CGFloat(72*day.plannedMinutes/peak)):2
        let actual:CGFloat=day.actualMinutes>0 ? max(3,CGFloat(72*day.actualMinutes/peak)):2
        return Button {
            withAnimation(reduceMotion ? nil:.focuselle(0.16)){selectedDay=selectedDay==day.day ? nil:day.day}
        }label:{
            VStack(spacing:5) {
                HStack(alignment:.bottom,spacing:2) {
                    RoundedRectangle(cornerRadius:3).fill(palette.chartSecondary.opacity(day.plannedMinutes>0 ? 0.8:0.23))
                        .frame(width:width,height:planned)
                    RoundedRectangle(cornerRadius:3).fill(palette.chartInk.opacity(day.hasRecords ? 1:0.22))
                        .frame(width:width,height:actual)
                }.frame(height:72,alignment:.bottom)
                Text(dateLabel(day.day,weekday:true)).font(.caption2).lineLimit(1)
            }.frame(maxWidth:.infinity).padding(.vertical,5)
            .background(selectedDay==day.day ? palette.selected:.clear,in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(dateLabel(day.day)+" · "+t("Учтено ","Recorded ")+time(day.actualMinutes))
        .accessibilityAddTraits(selectedDay==day.day ? .isSelected:[])
        .accessibilityIdentifier("progress.pro.weekly.day."+day.day)
    }
    private var activityBreakdown:some View {
        VStack(alignment:.leading,spacing:9) {
            Text(t("Куда ушло время","Where time went")).font(.headline)
            if weekly.topActivities.isEmpty {
                Text(t("Нет времени по занятиям.","No activity time recorded.")).font(.caption).foregroundStyle(palette.secondary)
            }
            ForEach(weekly.topActivities){row in
                let name=row.item.map{state.title($0)} ?? row.title ?? t("Фокус без занятия","Unassigned focus")
                VStack(alignment:.leading,spacing:4) {
                    HStack(alignment:.firstTextBaseline) {
                        Text(name).font(.callout.weight(.medium)).lineLimit(2)
                        Spacer(minLength:4);Text(time(row.actualMinutes)).font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    meter(row.actualMinutes/max(1,totals.actualMinutes))
                }
            }
            if (weekly.allocation?.ambiguousMinutes ?? 0)>0 {
                Text(t("Часть времени не распределена из-за пересечений.","Some time is unassigned because of overlapping records."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var goalBreakdown:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:6) {
                Text(t("Цели","Goals")).font(.headline)
                Spacer(minLength:0)
                Button{state.progressSection = .goals}label:{Image(systemName:"chevron.right").frame(width:26,height:24)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette)).help(t("Все цели","All goals"))
            }
            if weekly.goals.isEmpty {
                Text(t("Нет целей за этот период.","No goals for this period.")).font(.caption).foregroundStyle(palette.secondary)
            }
            ForEach(Array(weekly.goals.prefix(3))){goal in
                VStack(alignment:.leading,spacing:4) {
                    HStack(alignment:.firstTextBaseline) {
                        Text(goal.title).font(.callout.weight(.medium)).lineLimit(2)
                        Spacer(minLength:4);Text(time(goal.actualMinutes)).font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    meter(goal.fraction)
                    Text(goal.usesCurrentTarget ? t("Текущая норма: ","Current target: ")+time(goal.targetMinutes) :
                         t("Факт / норма (","Actual / target (")+String(goal.savedDays)+t(" из 7 дн.): "," of 7 days): ")+time(goal.comparedMinutes)+" / "+time(goal.targetMinutes))
                        .font(.caption2).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            if !weekly.goals.isEmpty {
                Text(t("Время целей может включать автоучёт.","Goal time can include automatic tracking.")).font(.caption2).foregroundStyle(palette.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func meter(_ ratio:Double)->some View {
        GeometryReader {geo in
            ZStack(alignment:.leading) {
                Capsule().fill(palette.elevated)
                Capsule().fill(palette.chartInk).frame(width:geo.size.width*min(1,max(0,ratio)))
            }
        }.frame(height:5)
    }
    private var attentionView:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(t("Что отвлекало","Distractions")).font(.headline)
                Spacer(minLength:0)
                if let data=currentAttention,data.observedSeconds>0,data.distractingSeconds>0 {
                    Button(t("Настроить","Configure")){distractionSetup=true}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                }
            }
            if let data=currentAttention,data.observedSeconds>0 {
                let fraction=min(1,data.observedSeconds/max(1,data.focusSeconds))
                let distracted=min(1,data.distractingSeconds/max(1,data.focusSeconds))
                HStack(alignment:.firstTextBaseline,spacing:6) {
                    Text(state.actualActivityTime(data.distractingSeconds)).font(.system(size:22,weight:.semibold)).monospacedDigit()
                    Text(t("в отмеченных отвлекающих приложениях","in apps marked distracting"))
                        .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
                GeometryReader {geo in
                    ZStack(alignment:.leading){
                        Capsule().fill(palette.elevated)
                        Capsule().fill(palette.chartSecondary.opacity(0.7)).frame(width:geo.size.width*fraction)
                        Capsule().fill(palette.chartInk).frame(width:geo.size.width*distracted)
                    }
                }.frame(height:6)
                Text(t("Наблюдалось ","Observed ")+state.actualActivityTime(data.observedSeconds)+t(" из "," of ")+state.actualActivityTime(data.focusSeconds)+t(" точного фокуса."," exact focus."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                ForEach(Array(data.rows.prefix(2))){row in
                    HStack {
                        Text(ActivityLimitShieldView.title(ActivityView.name(row.id),id:row.id,domain:nil,ru:state.language=="ru")).font(.callout).lineLimit(1)
                        Spacer();Text(state.actualActivityTime(row.seconds)).font(.caption.weight(.semibold)).monospacedDigit()
                    }
                }
            } else if attentionScope == nil {
                HStack(spacing:6){ProgressView().controlSize(.small);Text(t("Читаем подробный журнал…","Reading detailed journal…"))}
                    .font(.caption).foregroundStyle(palette.secondary)
            } else {
                Text(t("Нет наблюдений приложений во время фокуса за эту неделю. Это не означает, что отвлечений не было.",
                       "No app observations overlap focus in this week. This does not mean there were no distractions."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Text(t("Точный журнал хранится на этом Mac 14 дней.","The precise journal is stored on this Mac for 14 days."))
                .font(.caption2).foregroundStyle(palette.secondary)
        }
    }
}

/// A local report of precisely the selected analytics table. Goals and
/// activities are exported separately because goal totals can overlap activity
/// data and include passive app accrual. Never export account IDs or raw apps.
enum ProPeriodCSV {
    static func make(insight:ProgressInsight,byGoal:Bool,russian:Bool,title:(ProActivityAllocation.Row)->String)->Data {
        let report=insight.report
        func tr(_ ru:String,_ en:String)->String{russian ? ru:en}
        func minutes(_ n:Double)->String{String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),max(0,n))}
        var lines:[[String]]=[
            [tr("Начало","Start"),tr("Конец","End"),tr("День ещё идёт","Partial day"),tr("Занятие или цель","Activity or goal"),
             byGoal ? tr("Текущая норма, мин","Current target (min)"):tr("План, мин","Planned (min)"),
             tr("Учтено, мин","Recorded (min)"),tr("Предыдущий период, мин","Previous period (min)"),
             tr("Из них автоучёт, мин","Automatic (min)"),tr("Примечание","Note")]
        ]
        let partial=report.includesPartialDay ? tr("Да","Yes"):tr("Нет","No")
        let prefix=[report.startDay,report.endDay,partial]
        func prior(_ value:Double)->String{report.includesPartialDay || value<=0 ? "":minutes(value)}
        if byGoal {
            for goal in report.goals.sorted(by:{$0.actualMinutes>$1.actualMinutes}) where goal.actualMinutes>0 || goal.targetMinutes>0 {
                lines.append(prefix+[goal.title,minutes(goal.targetMinutes),minutes(goal.actualMinutes),prior(goal.previousActualMinutes),
                    minutes(goal.automaticMinutes),tr("Цели включают автоучёт; не складывать с занятиями","Goals include automatic time; do not sum with activities")])
            }
        } else if let allocation=insight.allocation {
            for row in allocation.rows {
                lines.append(prefix+[title(row),minutes(row.plannedMinutes),minutes(row.actualMinutes),prior(row.previousMinutes),"",""])
            }
            // Explicitly show unclear attribution, not imaginary activities.
            if allocation.ambiguousMinutes>0 {
                lines.append(prefix+[tr("Не распределено","Unassigned"),"",minutes(allocation.ambiguousMinutes),"","",
                    tr("Пересечение разных занятий","Overlapping activity attribution")])
            }
            if allocation.unplacedMinutes>0 {
                lines.append(prefix+[tr("Без точного интервала","Without exact interval"),"","","","",
                    minutes(allocation.unplacedMinutes)+tr(" мин уже входит в учтённое время; не складывать повторно"," min already included in recorded time; do not sum again")])
            }
        }
        let csv=lines.map{$0.map(quoted).joined(separator:",")}.joined(separator:"\r\n")+"\r\n"
        return Data([0xEF,0xBB,0xBF])+Data(csv.utf8)
    }

    private static func quoted(_ original:String)->String {
        // User-editable names may start with spreadsheet formula operators.
        let first=original.trimmingCharacters(in:.whitespacesAndNewlines).first
        let suspicious=first.map{"=+-@".contains($0)} ?? false
        let leadingControl=original.unicodeScalars.first.map{CharacterSet.controlCharacters.contains($0)} ?? false
        let value=(suspicious || leadingControl ? "'":"")+original
        return "\""+value.replacingOccurrences(of:"\"",with:"\"\"")+"\""
    }
}
