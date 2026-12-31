import SwiftUI

private typealias InsightState<T> = SwiftUI.State<T>

/// Embed in ReviewView. The insight window deliberately ignores the Free chart's range.
struct AdvancedPlanningInsightsCard: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    @InsightState private var result: AdvancedPlanningInsights?
    @InsightState private var generation: UUID?
    @InsightState private var refresh = 0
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
                    Text("PRO").font(.system(size:10,weight:.semibold)).padding(.horizontal,7).padding(.vertical,4)
                        .background(palette.selected,in:Capsule())
                }
                if let result, generation == state.proWorkspaceGeneration {
                    if let estimate = result.estimate { estimateRow(estimate) }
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
                            state.openPro(.plan)
                        } label: {
                            HStack {
                                Text(t("Открыть умный план","Open smart plan"))
                                Spacer(minLength:4)
                                Image(systemName:"arrow.right")
                            }
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:38))
                            .accessibilityIdentifier("insights.openSmartPlan")
                    }
                } else {
                    Text(t("Проверяем записи…","Checking records…")).font(.callout).foregroundStyle(palette.secondary)
                }
            }
            .fixedSize(horizontal:false,vertical:true)
            .foregroundStyle(palette.ink).padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .workspacePanel(palette,radius:18)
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
            Text(t("Медианы за 28 дней · замеры в \(value.days) дн.","28-day medians · \(value.days) measured days"))
                .font(.caption).foregroundStyle(palette.secondary)
            HStack(spacing:10) {
                metric(t("План","Plan"),minutes(value.planned))
                metric(t("Факт","Actual"),minutes(value.actual))
                metric(t("Заложить","Allow"),minutes(Double(value.suggested)))
            }.padding(.vertical,4)
            let difference = minutes(abs(value.error))
            Text(value.error > 0 ? t("Обычно нужно на \(difference) больше, чем в плане.","Typically takes \(difference) longer than planned.") :
                 value.error < 0 ? t("Обычно хватает на \(difference) меньше, чем в плане.","Typically takes \(difference) less than planned.") :
                 t("Обычно время совпадает с планом.","Usually matches the plan."))
                .font(.callout)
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
