import SwiftUI

/// Elapsed time is the union of recorded intervals. Duration-only records
/// have no reliable position on the timeline and are shown separately.
struct TodayTimeSummary {
    let measured: TimeInterval
    let manual: TimeInterval
    let legacy: TimeInterval
    let overlap: TimeInterval
    let planned: Int
    let completed: Int
    let count: Int

    init(book: DayBook, sessions: [FocusSession], activity: [GoalActivitySegment],
         now: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let range = DateInterval(start: start, end: now)
        let key = LocalDay.string(now, timeZone: calendar.timeZone)
        let plans = (book.activityPlans ?? []).filter { $0.day == key }
        planned = plans.reduce(0) { $0 + $1.item.minutes }
        completed = plans.filter { $0.completedAt != nil }.count
        count = plans.count
        var spans = [FocusSpan]()
        var logged = 0.0, historical = 0.0
        var entries = Set<String>(), seen = Set<String>()
        func add(_ from: Date, _ to: Date) {
            guard from < now, to > start, to > from else { return }
            spans.append(FocusSpan(start: max(from, start), end: min(to, now)))
        }
        for entry in book.history where entries.insert(entry.id).inserted {
            if entry.loggedMinutes != nil {
                if entry.start >= start && entry.start <= now { logged += entry.duration }
            } else { add(entry.start, entry.end) }
        }
        if let active = book.active, !entries.contains(active.id) { add(active.start, active.end) }
        for session in sessions where seen.insert(session.id).inserted {
            // goalProgressSessions can contain synthetic mirrors of DayEntry.
            if session.isRecordedActivityTime || session.id.hasPrefix("activity-") { continue }
            if session.isManual {
                if session.localDay == key { logged += session.focusSeconds }
                continue
            }
            if let exact = session.focusSpans {
                for span in exact { add(span.start, span.end) }
                if session.localDay == key { historical += session.legacyFocusSeconds ?? 0 }
            } else if session.localDay == key { historical += session.focusSeconds }
        }
        for segment in activity { add(segment.start, segment.end) }
        measured = FocusSpan.unionSeconds(spans, within: range)
        overlap = max(0, spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } - measured)
        manual = logged
        legacy = historical
    }
}

private typealias SummaryReviewState<T> = SwiftUI.State<T>
struct TodaySummaryView: View {
    @SummaryReviewState private var reviewRoute: EveningReviewRoute?
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let now: Date
    let agenda: DayAgenda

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
                HStack {
                    Text(ru ? "Итоги дня" : "Day summary").font(.headline)
                    Spacer()
                    if time.count > 0 {
                        Text(ru ? "Готово \(time.completed) из \(time.count)" : "\(time.completed) of \(time.count) done")
                            .font(.subheadline).foregroundStyle(palette.secondary)
                    }
                }
                let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
                let todayCount = state.day.pendingReview(on: now, now: now).count
                let previousCount = state.day.pendingReview(on: yesterday, now: now).count
                if todayCount + previousCount > 0 {
                    HStack {
                        ReviewEntryButton(state: state, date: todayCount > 0 ? now : yesterday,
                                          palette: palette, compact: false, route: $reviewRoute)
                        Text(todayCount > 0 ? state.text("dayMissed") + " · \(todayCount)"
                             : (ru ? "Вчера" : "Yesterday") + " · \(previousCount)")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                if time.count > 0 || time.measured + time.manual + time.legacy > 0 {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 107), spacing: 12, alignment: .leading)],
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
            }.foregroundStyle(palette.ink).padding(18).workspacePanel(palette, radius: 18)
                .sheet(item: $reviewRoute) { EveningReviewView(state: state, route: $0) }
        }
    }

    private func metric(_ label: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary)
            Text(duration(seconds)).font(.title3.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}
