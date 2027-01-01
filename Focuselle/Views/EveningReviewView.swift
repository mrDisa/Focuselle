import SwiftUI

private typealias ReviewState<T> = SwiftUI.State<T>

extension PlanReview.Outcome {
    var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .skipped: "minus.circle"
        }
    }
    func label(_ ru: Bool) -> String {
        switch self {
        case .done: ru ? "Выполнено" : "Done"
        case .partial: ru ? "Частично" : "Partial"
        case .skipped: ru ? "Пропущено" : "Skipped"
        }
    }
}

struct EveningReviewRoute: Identifiable {
    let id = UUID()
    let date: Date
    let workspace: UUID
    let selected: String?
    let showsOverview: Bool
    @MainActor init(_ state: AppState, date: Date, selected: String? = nil, showsOverview: Bool = true) {
        self.date = date
        self.workspace = state.proWorkspaceGeneration
        self.selected = selected
        self.showsOverview = showsOverview && selected == nil
    }
}

struct ReviewEntryButton: View {
    @ObservedObject var state: AppState
    let date: Date
    let palette: FocusPalette
    let compact: Bool
    @Binding var route: EveningReviewRoute?
    var body: some View {
        let title = state.language == "ru" ? "Подвести итоги" : "Review day"
        Button { route = EveningReviewRoute(state, date: date) } label: {
            HStack(spacing: 5) {
                Image(systemName: "checklist")
                if !compact { Text(title).fixedSize() }
            }
        }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 30))
            .accessibilityLabel(title).help(title).disabled(state.dayError || !state.storageReady)
    }
}

struct EveningReviewView: View {
    @ObservedObject var state: AppState
    let route: EveningReviewRoute
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ReviewState private var date: Date
    @ReviewState private var deferred = Set<String>()
    @ReviewState private var editing: ActivityPlan?
    @ReviewState private var minutes = ""
    @ReviewState private var preview: [ActivityPlan]?
    @ReviewState private var error = false
    @ReviewState private var removal: ReviewChange?
    private var ru: Bool { state.language == "ru" }
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    init(state: AppState, route: EveningReviewRoute) {
        self.state = state
        self.route = route
        _date = ReviewState(initialValue: route.date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(ru ? "Подвести итоги" : "Review day").font(.title2.weight(.semibold))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(palette.secondary)
                    .accessibilityLabel(ru ? "Закрыть" : "Close").keyboardShortcut(.cancelAction)
            }
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width:30,height:30) }
                    .buttonStyle(WorkspaceRowStyle(palette:palette))
                    .accessibilityLabel(ru ? "Предыдущий день" : "Previous day")
                Spacer()
                Text(date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.wide).year()))
                    .font(.headline)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width:30,height:30) }
                    .buttonStyle(WorkspaceRowStyle(palette:palette))
                    .accessibilityLabel(ru ? "Следующий день" : "Next day")
                    .disabled(Calendar.current.isDateInToday(date))
            }.disabled(preview != nil)
            if error {
                Text(ru ? "Не удалось сохранить. Проверьте изменения и синхронизацию." : "Could not save. Check for changes or sync conflicts.")
                    .foregroundStyle(palette.ink).font(.callout)
            }
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                content(now: Date())
            }
        }
        .padding(20).frame(minWidth: 340, idealWidth: 570, maxWidth: 740, minHeight: 390, idealHeight: 550, maxHeight: 790)
        .foregroundStyle(palette.ink).background(palette.panel)
        .workspaceDraftDirty(preview != nil || (editing != nil && !minutes.isEmpty))
        .onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
        .alert(ru ? "Удалить введённое время?" : "Remove the logged time?",
               isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { value in
            Button(ru ? "Удалить" : "Remove", role: .destructive) { save([value]) }
            Button(ru ? "Отмена" : "Cancel", role: .cancel) {}
        } message: { value in
            Text(ru ? "Будет удалена только эта ручная запись за \(value.plan.review?.minutes ?? 0) мин."
                    : "Only this manual entry of \(value.plan.review?.minutes ?? 0) min will be removed.")
        }
    }

    @ViewBuilder private func content(now: Date) -> some View {
        let pending = state.day.pendingReview(on: date, now: now)
        let remaining = pending.filter { !deferred.contains($0.id) }
        let later = pending.filter { deferred.contains($0.id) }
        let marked = state.day.plans(on: date).filter { $0.review != nil }
        let reviewDays = state.day.pendingReviewDays(now: now)
        let key = LocalDay.string(date)
        let earlier = reviewDays.first { $0.day < key }
        let laterDay = reviewDays.last { $0.day > key }
        VStack(alignment: .leading, spacing: 12) {
            if let preview {
                Text(ru ? "Проверьте время перед записью" : "Check the times before saving").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(preview) { plan in heading(plan) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                let total = preview.reduce(0) { $0 + $1.item.minutes }
                Text(ru ? "Будет записано вручную · \(total) мин" : "Will log manually · \(total) min")
                    .font(.callout.weight(.medium))
                HStack {
                    Button(ru ? "Назад" : "Back") { self.preview = nil }
                    Spacer()
                    Button(ru ? "Подтвердить (\(preview.count))" : "Confirm (\(preview.count))") {
                        save(preview.map { ReviewChange(plan: $0, outcome: .done, minutes: $0.item.minutes) })
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
                }
            } else {
                HStack {
                    Text(ru ? "По плану · \(pending.count)" : "As planned · \(pending.count)")
                        .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
                    Spacer(minLength: 4)
                    // Skip dates without reviewable work; ordinary day arrows
                    // remain available for intentional history browsing.
                    if let earlier {
                        pendingDayButton(earlier, previous: true)
                    }
                    if let laterDay {
                        pendingDayButton(laterDay, previous: false)
                    }
                }
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: route.showsOverview ? 12 : 10) {
                            if route.showsOverview {
                                DailyRecapPanel(state: state, date: date, now: now, palette: palette,
                                                onSelectDay: editing == nil ? { showDay($0) } : nil)
                                    .id("daily-recap")
                            }
                            if pending.isEmpty {
                                Text(ru ? "Нет занятий, которые нужно уточнить." : "No activities to adjust.")
                                    .foregroundStyle(palette.secondary).padding(.vertical, 12)
                            }
                            if route.showsOverview && !remaining.isEmpty {
                                section(ru ? "Уточнить только исключения" : "Adjust only exceptions")
                            }
                            ForEach(remaining) { plan in row(plan).id(plan.id) }
                            if !later.isEmpty {
                                section(ru ? "Отложены до следующего обзора" : "Deferred until the next review")
                                ForEach(later) { plan in
                                    Button { deferred.remove(plan.id) } label: {
                                        HStack { heading(plan); Spacer(); Image(systemName: "arrow.uturn.backward") }
                                    }.buttonStyle(.plain)
                                }
                            }
                            if !marked.isEmpty {
                                section(ru ? "Ваши отметки" : "Reviewed")
                                ForEach(marked) { plan in row(plan).id(plan.id) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.onAppear { if let id = route.selected { reader.scrollTo(id, anchor: .center) } }
                        .onChange(of: date) { _, _ in if route.showsOverview { reader.scrollTo("daily-recap", anchor: .top) } }
                }
                if !remaining.isEmpty && editing == nil {
                    Divider()
                    Button { preview = remaining } label: {
                        Text(ru ? "Записать плановое время вручную (\(remaining.count))…" : "Log planned time manually (\(remaining.count))…")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(WorkspaceActionStyle(palette: palette))
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.callout.weight(.medium)).foregroundStyle(palette.secondary).padding(.top, 6)
    }
    private func heading(_ plan: ActivityPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(state.title(plan.item)).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            let stamp = plan.startMinute.map(plannedTime) ?? (ru ? "Без времени" : "Anytime")
            Text(stamp + " · " + (ru ? "План \(plan.item.minutes) мин" : "Planned \(plan.item.minutes) min"))
                .font(.caption).foregroundStyle(palette.secondary).monospacedDigit()
        }
    }
    private func row(_ plan: ActivityPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(plan)
            if editing?.id == plan.id {
                HStack {
                    Text(ru ? "Факт, мин" : "Actual min")
                    TextField("1–1440", text: $minutes).frame(width: 65).monospacedDigit()
                    Spacer()
                    Button(ru ? "Отмена" : "Cancel") { editing = nil }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                let amount = Int(minutes.trimmingCharacters(in: .whitespaces))
                HStack {
                    Button(ru ? "Выполнено" : "Done") { commit(plan, .done, amount) }
                    Button(ru ? "Частично" : "Partial") { commit(plan, .partial, amount) }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                    .disabled(!(1...1440).contains(amount ?? 0) || editing != plan)
                if plan.review != nil {
                    HStack {
                        if plan.review?.outcome != .skipped { Button(ru ? "Пропуск" : "Skip") { commit(plan, .skipped, nil) } }
                        Button(ru ? "Снять отметку" : "Clear mark") { commit(plan, nil, nil) }
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true)).disabled(editing != plan)
                }
            } else if let result = plan.review {
                HStack {
                    Label(result.outcome.label(ru) + (result.minutes.map { " · \($0) " + (ru ? "мин" : "min") } ?? ""),
                          systemImage: result.outcome.symbol).font(.callout)
                    Spacer()
                    if result.outcome == .skipped {
                        Button(ru ? "По плану" : "As planned") { commit(plan,nil,nil) }
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                    }
                    Button(ru ? "Изменить" : "Edit") { edit(plan) }
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                }
            } else {
                Label(ru ? "По плану · без записи времени" : "As planned · no time logged",systemImage:"checkmark.circle")
                    .font(.caption).foregroundStyle(palette.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { primary(plan); secondary(plan) }.fixedSize()
                    VStack(alignment: .leading, spacing: 7) { HStack { primary(plan) }; HStack { secondary(plan) } }
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).workspacePanel(palette, radius: 14)
    }
    @ViewBuilder private func primary(_ plan: ActivityPlan) -> some View {
        Button(ru ? "Не выполнено" : "Not done") { commit(plan, .skipped, nil) }
            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
    }
    @ViewBuilder private func secondary(_ plan: ActivityPlan) -> some View {
        Button(ru ? "Уточнить время" : "Adjust time") { edit(plan) }
            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
    }
    private func pendingDayButton(_ day: PendingReviewDay, previous: Bool) -> some View {
        let title = previous
            ? (ru ? "Ранее по плану" : "Earlier as planned")
            : (ru ? "Позже по плану" : "Later as planned")
        let stamp = day.date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))
        return Button { showDay(day.date) } label: {
            HStack(spacing: 4) {
                if previous { Image(systemName: "chevron.left") }
                Text(stamp).lineLimit(1)
                if !previous { Image(systemName: "chevron.right") }
            }.font(.caption.weight(.medium))
        }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 28, compact: true))
            .accessibilityLabel(title + " · " + stamp)
            .help(title + " · " + stamp)
    }
    private func showDay(_ next: Date) {
        date = next; editing = nil; error = false
    }
    private func shift(_ days: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: days, to: date) {
            showDay(next)
        }
    }
    private func edit(_ plan: ActivityPlan) {
        editing = plan
        minutes = plan.review.map { String($0.minutes ?? plan.item.minutes) } ?? ""
    }
    private func commit(_ plan: ActivityPlan, _ outcome: PlanReview.Outcome?, _ amount: Int?) {
        let change = ReviewChange(plan: plan, outcome: outcome, minutes: amount)
        if plan.review?.entryID != nil && amount == nil { removal = change }
        else { save([change]) }
    }
    private func save(_ changes: [ReviewChange]) {
        error = !state.reviewActivities(changes, workspace: route.workspace)
        preview = nil
        editing = nil
    }
}


/// Free, read-only snapshot for an evening check-in. Assumed completions never
/// add minutes; the mini chart compares actual disjoint recorded intervals.
struct DailyRecapPanel: View {
    @ObservedObject var state: AppState
    let date: Date
    let now: Date
    let palette: FocusPalette
    var onSelectDay: ((Date) -> Void)? = nil
    private var ru: Bool { state.language == "ru" }
    private func duration(_ time: TimeInterval) -> String { state.actualActivityTime(time) }
    var body: some View {
        let data = DailyRecap(book: state.day, sessions: state.goalSessions, activity: state.goalActivity, date: date, now: now)
        let time = data.summary
        let actualGoals = state.goals.compactMap { goal -> (PersonalGoal, TimeInterval)? in
            let progress = GoalProgress(goal: goal, tasks: state.tasks, sessions: state.goalProgressSessions,
                                        activity: state.goalActivity, now: now,
                                        reporting: ReportRange(start: date, end: date))
            return progress.seconds > 0 ? (goal, progress.seconds) : nil
        }.sorted { ($0.1, $0.0.id) > ($1.1, $1.0.id) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Calendar.current.isDate(date, inSameDayAs: now) ? (ru ? "Твой день" : "Your day") : date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide))).font(.headline)
                Spacer(minLength: 3)
                if time.count > 0 {
                    Text(ru ? "\(time.counted) из \(time.count) по плану" : "\(time.counted) of \(time.count) as planned")
                        .font(.caption.weight(.medium)).foregroundStyle(palette.secondary).monospacedDigit()
                }
            }
            if time.count > 0 {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        let width = geo.size.width / CGFloat(max(1, time.count))
                        Rectangle().fill(palette.accent).frame(width: width * CGFloat(time.completed))
                        Rectangle().fill(palette.accent.opacity(0.45)).frame(width: width * CGFloat(time.assumed))
                        Rectangle().fill(palette.secondary.opacity(0.38)).frame(width: width * CGFloat(time.partial))
                        Rectangle().fill(palette.elevated)
                    }.clipShape(Capsule())
                }.frame(height: 5)
                    .accessibilityLabel(ru ? "Выполнено явно \(time.completed), по плану \(time.assumed), частично \(time.partial), пропущено \(time.skipped)" :
                        "Explicitly completed \(time.completed), as planned \(time.assumed), partial \(time.partial), skipped \(time.skipped)")
                HStack(spacing: 9) {
                    if time.assumed > 0 { legend(ru ? "По плану \(time.assumed)" : "As planned \(time.assumed)", palette.accent.opacity(0.45)) }
                    if time.completed > 0 { legend(ru ? "Отмечено \(time.completed)" : "Confirmed \(time.completed)", palette.accent) }
                    if time.partial > 0 { legend(ru ? "Частично \(time.partial)" : "Partial \(time.partial)", palette.secondary.opacity(0.38)) }
                    if time.skipped > 0 { Text((ru ? "Пропущено " : "Skipped ") + String(time.skipped)).font(.caption2).foregroundStyle(palette.secondary) }
                }.lineLimit(1)
            }
            if time.count > 0 || time.measured + time.manual + time.legacy > 0 {
                HStack(alignment: .top, spacing: 18) {
                    if time.count > 0 { metric(ru ? "Запланировано" : "Planned", Double(time.planned) * 60) }
                    metric(ru ? "По интервалам" : "Recorded intervals", time.measured)
                    if time.manual > 0 { metric(ru ? "Вручную" : "Manual", time.manual) }
                }
                if time.legacy > 0 {
                    Text((ru ? "Старые записи без интервалов: " : "Older entries without intervals: ") + duration(time.legacy))
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if time.assumed > 0 {
                    Text(ru ? "По плану — без записи времени." : "As planned — no time logged.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if time.overlap >= 1 {
                    Label(ru ? "Без двойного учёта" : "No double counting", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(palette.secondary)
                        .help((ru ? "Пересечения учтены один раз: " : "Overlap counted once: ") + duration(time.overlap))
                        .accessibilityHint((ru ? "Общее пересечение " : "Total overlap ") + duration(time.overlap))
                }
            } else {
                Text(ru ? "За этот день нет запланированных или записанных занятий." :
                    "No planned or logged activities for this day.")
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !actualGoals.isEmpty {
                Divider().overlay(palette.border)
                Text(ru ? "Время по целям" : "Time by goal").font(.callout.weight(.medium))
                ForEach(Array(actualGoals.prefix(3).enumerated()), id: \.offset) { _, row in
                    HStack {
                        Image(systemName: "target").font(.caption).foregroundStyle(palette.secondary)
                        Text(row.0.title).font(.callout).lineLimit(1)
                        Spacer(minLength: 3)
                        Text(duration(row.1)).font(.callout.weight(.medium)).monospacedDigit()
                    }
                }
                if actualGoals.count > 3 {
                    Text(ru ? "Ещё \(actualGoals.count - 3) в «Прогрессе»" : "\(actualGoals.count - 3) more in Progress")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            }
            if data.recent.contains(where: { $0.measured > 0 }) || data.sameDayLastWeek != nil {
                Divider().overlay(palette.border)
                HStack {
                    Text(ru ? "7 дней · по интервалам" : "7 days · recorded intervals").font(.callout.weight(.medium))
                    Spacer(minLength: 4)
                    if let previous = data.sameDayLastWeek {
                        Text((ru ? "7 дней назад: " : "7 days ago: ") + duration(previous))
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                let maximum = max(60, data.recent.map(\.measured).max() ?? 60)
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(data.recent) { point in
                        chartPoint(point, maximum: maximum)
                    }
                }
            }
        }.foregroundStyle(palette.ink).padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .workspacePanel(palette, radius: 14)
    }
    @ViewBuilder private func chartPoint(_ point: DailyRecap.Point, maximum: TimeInterval) -> some View {
        let selected = Calendar.current.isDate(point.date, inSameDayAs: date)
        let description = point.date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.abbreviated))
            + " · " + duration(point.measured)
        let bar = VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4).fill(palette.elevated)
                    if point.measured > 0 {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(selected ? palette.chartInk : palette.chartTone(0.40))
                            .frame(height: max(2, geo.size.height * CGFloat(point.measured / maximum)))
                    }
                }
            }.frame(height: 34)
            Text(point.date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)))
                .font(.caption2).foregroundStyle(palette.secondary)
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
        if let onSelectDay {
            Button { onSelectDay(point.date) } label: { bar }
                .buttonStyle(WorkspaceRowStyle(palette: palette))
                .accessibilityLabel(description).accessibilityAddTraits(selected ? .isSelected : [])
                .help(description)
        } else {
            bar.accessibilityElement(children: .ignore).accessibilityLabel(description).help(description)
        }
    }

    private func metric(_ label: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            Text(duration(seconds)).font(.system(size: 19, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.caption2).foregroundStyle(palette.secondary)
        }
    }
}
