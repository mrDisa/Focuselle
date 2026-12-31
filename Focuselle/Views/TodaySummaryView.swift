import SwiftUI

private typealias SummaryReviewState<T> = SwiftUI.State<T>
struct TodaySummaryView: View {
    @SummaryReviewState private var reviewRoute: EveningReviewRoute?
    @SummaryReviewState private var correctionDate:Date?
    @SummaryReviewState private var correctionError=false
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let now: Date
    let agenda: DayAgenda
    var onOpenCalendar:(()->Void)? = nil
    var embedded = false

    private var ru: Bool { state.language == "ru" }
    private func duration(_ seconds: TimeInterval) -> String {
        let value = Int(seconds)
        if value % 60 != 0 { return ActivityView.duration(seconds) }
        let h = value / 3600, m = value / 60 % 60
        let hours = ru ? "\(h) ч" : "\(h) h"
        let minutes = ru ? "\(m) мин" : "\(m) min"
        return h == 0 ? minutes : (m == 0 ? hours : hours + " " + minutes)
    }

    var body: some View {
        if !state.dayError && state.storageReady {
            let time = TodayTimeSummary(book: state.day, sessions: state.goalSessions,
                                        activity: state.goalActivity, now: now)
            let next = agenda.current ?? agenda.upcoming.first ?? agenda.flexible.first
            VStack(alignment: .leading, spacing: 14) {
                if embedded {
                    if time.count > 0 {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(time.assumed>0 ? (ru ? "Выполнено по плану" : "As planned") : (ru ? "Выполнено занятий" : "Activities completed")).font(.system(size: 13)).foregroundStyle(palette.secondary)
                                Spacer()
                                Text("\(time.counted) / \(time.count)").font(.system(size: 14, weight: .medium)).monospacedDigit()
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.elevated)
                                    Capsule().fill(palette.accent).frame(width: geo.size.width * min(1, max(0, CGFloat(time.counted) / CGFloat(time.count))))
                                }
                            }.frame(height: 4).accessibilityHidden(true)
                        }
                    }
                } else {
                    HStack {
                        Text(ru ? "Итоги дня" : "Day summary").font(.headline)
                        Spacer()
                        if time.count > 0 {
                            Text(ru ? "По плану \(time.counted) из \(time.count)" : "\(time.counted) of \(time.count) as planned")
                                .font(.subheadline).foregroundStyle(palette.secondary)
                        }
                    }
                }
                if time.assumed>0 {
                    Text(ru ? "\(time.assumed) по плану, без записанного времени" : "\(time.assumed) as planned, without logged time")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if time.partial > 0 || time.skipped > 0 {
                    HStack(spacing: 12) {
                        if time.partial > 0 {
                            Label(ru ? "Частично · \(time.partial)" : "Partial · \(time.partial)", systemImage: "circle.lefthalf.filled")
                        }
                        if time.skipped > 0 {
                            Label(ru ? "Пропущено · \(time.skipped)" : "Skipped · \(time.skipped)", systemImage: "minus.circle")
                        }
                    }.font(.caption).foregroundStyle(palette.secondary)
                }
                if embedded { corrections }
                if time.count > 0 || time.measured + time.manual + time.legacy > 0 {
                    LazyVGrid(columns: embedded ? Array(repeating:GridItem(.flexible(minimum:100),spacing:16,alignment:.leading),count:2) : [GridItem(.adaptive(minimum:107),spacing:12,alignment:.leading)],
                              alignment: .leading, spacing: 12) {
                        if time.count > 0 { metric(ru ? "План" : "Planned", Double(time.planned) * 60) }
                        metric(ru ? "По интервалам" : "Timed", time.measured)
                        if time.manual > 0 { metric(ru ? "Вручную" : "Manual", time.manual) }
                        if time.legacy > 0 { metric(ru ? "Без интервалов" : "Unspecified", time.legacy) }
                    }
                    if time.overlap >= 1 {
                        Text(ru ? "Пересечения учтены один раз · \(duration(time.overlap))"
                                : "Overlap counted once · \(duration(time.overlap))")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    DisclosureGroup(ru ? "Как считается время" : "How time is counted") {
                        Text(ru ? "План включает все занятия на сегодня. Интервалы фокуса, занятий и автоматического учёта по целям объединяются. Паузы таймера в фокус не входят. Ручные и старые записи без интервалов показаны отдельно."
                                : "The plan includes all scheduled activities today. Focus, activity and automatic goal intervals are merged. Focus pauses are excluded. Manual and older entries without intervals are separate.")
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    }.font(.caption).foregroundStyle(palette.secondary)
                    if !embedded { Divider().overlay(palette.border) }
                }
                if !embedded { Button {
                    state.openTodayPlan()
                    state.highlightedPlanID = next?.id
                    onOpenCalendar?()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar").foregroundStyle(palette.secondary)
                        if let next {
                            VStack(alignment: .leading, spacing: 4) {
                                let label = next.id == agenda.current?.id ? (ru ? "Сейчас" : "Now") : (ru ? "Дальше" : "Next")
                                Text(label + (next.startMinute.map { " · " + plannedTime($0) } ?? ""))
                                    .font(.caption).foregroundStyle(palette.secondary)
                                Text(state.title(next.item)).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text(time.count == 0 ? (ru ? "Запланировать занятие" : "Plan an activity")
                                 : (ru ? "Открыть календарь" : "Open calendar"))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain) }
            }.foregroundStyle(palette.ink).padding(embedded ? 0 : 18)
                .background(embedded ? Color.clear : palette.panel, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(embedded || palette.isClassic ? .clear : palette.border).allowsHitTesting(false))
                .focuselleSheet(item: $reviewRoute) { EveningReviewView(state: state, route: $0) }
        }
    }

    private var corrections:some View {
        let calendar=Calendar.current
        let day=correctionDate ?? now
        let yesterday=calendar.date(byAdding:.day,value:-1,to:now) ?? now
        let assumed=state.day.assumedCompletions(on:day,now:now)
        let skipped=state.day.plans(on:day).filter{$0.review?.outcome == .skipped && state.day.reviewable($0,now:now)}
        let rows=(assumed+skipped).sorted{($0.startMinute ?? 1440,$0.id)<($1.startMinute ?? 1440,$1.id)}
        let workspace=state.proWorkspaceGeneration
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(ru ? "Уточнить занятия":"Adjust activities").font(.callout.weight(.semibold))
                Spacer(minLength:4)
                Button {
                    correctionDate=calendar.isDate(day,inSameDayAs:now) ? yesterday : nil
                    correctionError=false
                } label:{Text(calendar.isDate(day,inSameDayAs:now) ? (ru ? "Вчера":"Yesterday") : (ru ? "Сегодня":"Today"))}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
            }
            if !calendar.isDate(day,inSameDayAs:now) {
                Text(day.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            Text(ru ? "Сними отметку только с того, что не получилось. Время по плану не добавляется в факт." : "Uncheck only what didn't happen. Planned time is not added to actual time.")
                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            if rows.isEmpty {
                Text(ru ? "Нет занятий, которые нужно уточнить." : "No activities to adjust.")
                    .font(.callout).foregroundStyle(palette.secondary).padding(.vertical,4)
            } else {
                VStack(spacing:4) {
                    ForEach(rows) { plan in
                        let missed=plan.review?.outcome == .skipped
                        Button {
                            correctionError = !state.reviewActivities([ReviewChange(plan:plan,outcome:missed ? nil:.skipped,minutes:nil)],workspace:workspace,now:now)
                        } label:{
                            HStack(spacing:10) {
                                Image(systemName:missed ? "circle":"checkmark.circle.fill")
                                    .font(.system(size:20)).foregroundStyle(missed ? palette.secondary : palette.accentLabel)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(state.title(plan.item)).font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                                    Text((plan.startMinute.map(plannedTime) ?? (ru ? "Без времени":"Anytime"))+" · "+state.minutes(plan.item.minutes))
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                                Spacer(minLength:4)
                                Text(missed ? (ru ? "Не выполнено":"Not done") : (ru ? "По плану":"As planned"))
                                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                            }.padding(9).contentShape(Rectangle())
                                .background(palette.elevated.opacity(missed ? 0.6:0.35),in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(WorkspaceRowStyle(palette:palette))
                            .accessibilityLabel(state.title(plan.item)+" · "+(missed ? (ru ? "Не выполнено":"Not done") : (ru ? "По плану":"As planned")))
                            .accessibilityIdentifier("today.summary.exception."+plan.id)
                    }
                }
            }
            if correctionError {Text(ru ? "Не удалось сохранить. Обнови данные и попробуй снова." : "Could not save. Refresh and try again.").font(.caption).foregroundStyle(palette.error)}
            if !rows.isEmpty || state.day.plans(on:day).contains(where:{$0.review != nil}) {
                Button(ru ? "Уточнить время и частичное выполнение":"Adjust time and partial completion") {
                    reviewRoute=EveningReviewRoute(state,date:day)
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
            }
        }.padding(12).background(palette.elevated.opacity(0.35),in:RoundedRectangle(cornerRadius:14))
    }

    private func metric(_ label: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary)
            Text(duration(seconds)).font(embedded ? .system(size:26,weight:.medium) : .title3.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}


/// One focused destination for daily review rather than repeating the metrics on Today.
struct TodaySummarySheet: View {
    @ObservedObject var state:AppState
    let palette:FocusPalette
    let close: () -> Void
    var body:some View {
        TimelineView(.periodic(from:Date(),by:30)) { _ in
            let now=Date()
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Spacer()
                    Button(action:close){Image(systemName:"xmark").font(.system(size:12,weight:.medium)).foregroundStyle(palette.secondary).frame(width:30,height:30)}
                        .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.language=="ru" ? "Закрыть":"Close")
                }
                Text(state.language=="ru" ? "Итоги дня":"Day summary").font(.system(size:24,weight:.semibold)).accessibilityAddTraits(.isHeader)
                ScrollView {
                    TodaySummaryView(state:state,palette:palette,now:now,agenda:DayAgenda(state.day,date:now,now:now),onOpenCalendar:{close()},embedded:true)
                }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
                HStack {Spacer();Button(state.language=="ru" ? "Готово":"Done",action:close)
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:36))}
            }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .foregroundStyle(palette.ink)
        }
    }
}
