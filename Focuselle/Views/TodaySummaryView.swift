import SwiftUI

private typealias SummaryReviewState<T> = SwiftUI.State<T>
struct TodaySummaryView: View {
    @SummaryReviewState private var reviewRoute: EveningReviewRoute?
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
                                Text(ru ? "Выполнено занятий" : "Activities completed").font(.system(size: 13)).foregroundStyle(palette.secondary)
                                Spacer()
                                Text("\(time.completed) / \(time.count)").font(.system(size: 14, weight: .medium)).monospacedDigit()
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.elevated)
                                    Capsule().fill(palette.accent).frame(width: geo.size.width * min(1, max(0, CGFloat(time.completed) / CGFloat(time.count))))
                                }
                            }.frame(height: 4).accessibilityHidden(true)
                        }
                    }
                } else {
                    HStack {
                        Text(ru ? "Итоги дня" : "Day summary").font(.headline)
                        Spacer()
                        if time.count > 0 {
                            Text(ru ? "Готово \(time.completed) из \(time.count)" : "\(time.completed) of \(time.count) done")
                                .font(.subheadline).foregroundStyle(palette.secondary)
                        }
                    }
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
                let reviewDays = state.day.pendingReviewDays(now: now)
                if let latest = reviewDays.first {
                    HStack {
                        ReviewEntryButton(state: state, date: latest.date,
                                          palette: palette, compact: false, route: $reviewRoute)
                        VStack(alignment: .leading, spacing: 3) {
                            let calendar = Calendar.current
                            let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
                            let dayLabel = calendar.isDate(latest.date, inSameDayAs: now)
                                ? (ru ? "Сегодня" : "Today")
                                : yesterday.map { calendar.isDate(latest.date, inSameDayAs: $0) } == true
                                    ? (ru ? "Вчера" : "Yesterday")
                                    : latest.date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).year())
                            Text(dayLabel + " · " + state.text("dayMissed") + " · \(latest.count)")
                            if reviewDays.count > 1 {
                                Text(ru ? "Ещё дней: \(reviewDays.count - 1)" : "Earlier days: \(reviewDays.count - 1)")
                            }
                        }.font(.caption).foregroundStyle(palette.secondary)
                    }.accessibilityElement(children: .contain)
                }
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
                    Divider().overlay(palette.border)
                }
                Button {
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
                }.buttonStyle(.plain)
            }.foregroundStyle(palette.ink).padding(embedded ? 0 : 18)
                .background(embedded ? Color.clear : palette.panel, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(embedded || palette.isClassic ? .clear : palette.border).allowsHitTesting(false))
                .focuselleSheet(item: $reviewRoute) { EveningReviewView(state: state, route: $0) }
        }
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
                WorkspaceModalHeader(title:state.language=="ru" ? "Итоги дня":"Day summary",closeLabel:state.language=="ru" ? "Закрыть":"Close",palette:palette,close:close)
                ScrollView {
                    TodaySummaryView(state:state,palette:palette,now:now,agenda:DayAgenda(state.day,date:now,now:now),onOpenCalendar:{close()},embedded:true)
                }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .foregroundStyle(palette.ink)
        }
    }
}
