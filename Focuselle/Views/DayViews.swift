import SwiftUI
import AppKit

private typealias DayState<Value> = SwiftUI.State<Value>

private let levels = ["low", "medium", "high"]
let activityDurations = [5, 15, 30, 45, 60, 90, 120, 180, 240, 360, 480]
private let resources = ["paper", "phone", "book", "outside", "screen", "kitchen"]
let activityCategories = ["rest", "move", "art", "learn", "social", "work", "home", "new", "fun"]

extension AppState {
    var pastimes: [Pastime] { day.own + catalog.items }
    func title(_ item: Pastime) -> String { item.name ?? text(item.id) }
    func minutes(_ value: Int) -> String { "\(value) " + text("minute") }
    func elapsed(_ seconds: TimeInterval) -> String {
        seconds > 0 && seconds < 60 ? "< " + minutes(1) : minutes(Int(seconds / 60))
    }

    func actualActivityTime(_ seconds: TimeInterval) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds == 0 || seconds >= 60 ? [.hours, .minutes] : [.seconds]
        return Duration.seconds(max(0, seconds))
            .formatted(.units(allowed: units, width: .abbreviated).locale(locale))
    }

    func openActivityResult(_ entry: DayEntry, section: ProgressSection = .activities) {
        if Calendar.current.isDateInToday(entry.start) { selectReportPeriod(.today) }
        else { selectReportRange(start: entry.start, end: entry.start) }
        progressSection = section
        highlightedGoalID = section == .goals ? entry.goalID : nil
        screen = .activity
    }
    func describe(_ item: Pastime) -> String {
        [text(item.category), minutes(item.minutes), text(levels[item.energy]), text(item.resource)].joined(separator: "  ·  ")
    }
    func goal(for item: Pastime) -> PersonalGoal? {
        goals.first { $0.id == day.goalAssignments?[item.id] }
    }

    func link(_ item: Pastime, to goalID: String?) {
        guard !dayError else { return }
        var assignments = day.goalAssignments ?? [:]
        assignments[item.id] = goalID
        day.goalAssignments = assignments
    }

    func launch(_ item: Pastime, from plan: ActivityPlan? = nil, until: Int? = nil) {
        guard !dayError, !hasOpenInterval, day.active == nil else { return }
        var playable = pastimes.first { $0.id == item.id } ?? item
        if let plan { playable.minutes = plan.item.minutes }
        let now = Date()
        if let until {
            let agenda = DayAgenda(day, date: now, now: now)
            guard agenda.current?.id == plan?.id, until > agenda.start else { return }
            playable.minutes = until - agenda.start
        }
        if day.beginTodayChoice(playable, now: now, goalID: goal(for: playable)?.id,
                                planID: plan?.id, alignToMinute: until != nil) {
            lastActivityResult = nil
            screen = .home
        }
    }

    func addToPlanner(_ item: Pastime) {
        guard !dayError else { return }
        let existing = day.plans(on: plannerDate).first { $0.item.id == item.id && $0.completedAt == nil }
        let plan = existing ?? ActivityPlan(item: item, day: LocalDay.string(plannerDate), startMinute: nil)
        guard existing != nil || day.savePlan(plan) else { return }
        highlightedPlanID = plan.id
    }

    func openTodayPlan() {
        plannerDate = .now
        highlightedPlanID = nil
        openPlanner(catalog: day.plans(on: plannerDate).isEmpty)
    }
}

func categorySymbol(_ key: String) -> String {
    switch key {
    case "rest": "moon"
    case "move": "figure.walk"
    case "art": "paintpalette"
    case "learn": "graduationcap"
    case "social": "bubble.left.and.bubble.right"
    case "work": "briefcase"
    case "home": "house"
    case "new": "safari"
    case "fun": "gamecontroller"
    case "paper": "pencil.and.outline"
    case "phone": "iphone"
    case "book": "book"
    case "outside": "tree"
    case "screen": "display"
    case "kitchen": "fork.knife"
    default: "circle"
    }
}

extension Pastime {
    var symbolName: String {
        switch id {
        case "rest1": "wind"
        case "rest2": "bed.double"
        case "rest3": "eye"
        case "rest4": "music.note.list"
        case "rest5": "headphones"
        case "move1": "figure.walk"
        case "move2": "tree"
        case "move3": "figure.flexibility"
        case "move4": "figure.run"
        case "move5": "map"
        case "art1": "paintbrush"
        case "art2": "pencil.line"
        case "art3": "photo.stack"
        case "art4": "doc.text"
        case "art5": "music.note"
        case "learn1": "book"
        case "learn2": "character.book.closed"
        case "learn3": "play.rectangle"
        case "learn4": "waveform"
        case "learn5": "note.text"
        case "social1": "bubble.left"
        case "social2": "phone"
        case "social3": "mic"
        case "social4": "video"
        case "work1": "checklist"
        case "work2": "list.bullet.indent"
        case "work3": "envelope"
        case "work4": "graduationcap"
        case "home1": "desktopcomputer"
        case "home2": "books.vertical"
        case "home3": "fork.knife"
        case "home4": "cup.and.saucer"
        case "home5": "tshirt"
        case "new1": "paperplane"
        case "new2": "bird"
        case "new3": "globe"
        case "new4": "leaf"
        case "new5": "video.badge.plus"
        case "fun1": "film"
        case "fun2": "tv"
        case "fun3": "theatermasks"
        case "fun4": "photo"
        case "fun5": "music.mic"
        case "fun6": "puzzlepiece"
        default: categorySymbol(category)
        }
    }

    func tint(_ palette: FocusPalette) -> Color {
        if palette.isClassic { return palette.ink }
        return switch category {
        case "rest", "fun": Color(hex: palette.dark ? 0xC0B4FF : 0x6445AA)
        case "move", "home": Color(hex: palette.dark ? 0x84D7BD : 0x166649)
        case "art", "social", "new": Color(hex: palette.dark ? 0xF5BD85 : 0x91460E)
        default: Color(hex: palette.dark ? 0x90C4FF : 0x205FA5)
        }
    }
}

struct ActivityIcon: View {
    let item: Pastime
    let palette: FocusPalette
    var size: CGFloat = 32

    var body: some View {
        let plain = palette.isClassic && size <= 32
        let color = item.tint(palette)
        Image(systemName: item.symbolName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: plain ? 16 : size * 0.49, weight: plain ? .regular : .medium))
            .foregroundStyle(plain ? palette.secondary : color)
            .frame(width: plain ? 24 : size, height: size)
            .background {
                if !palette.isClassic {
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(color.opacity(0.12))
                } else if !plain {
                    Circle().fill(palette.ink.opacity(0.08))
                }
            }
            .accessibilityHidden(true)
    }
}

struct ProfileView: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette

    var body: some View {
        Button { state.showsOnboarding = true } label: {
            Label(state.text("welcomeSetup"), systemImage: "sparkles")
        }.buttonStyle(WorkspaceActionStyle(palette: palette))
            .disabled(state.dayError || !state.storageReady)
        SettingsSection(title: state.text("dayPreferences"), palette: palette) {
            HStack {
                Text(state.text("desktopDayEnd"))
                Spacer(minLength: 8)
                DatePicker(state.text("desktopDayEnd"), selection: dayEndTime, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.stepperField)
                    .environment(\.locale, Locale(identifier: "en_GB"))
            }.frame(minHeight: 44)
            Divider()
            SettingsPicker(title: state.text("recommendationTime"), selection: $state.day.window) {
                ForEach(activityDurations, id: \.self) { minutes in Text(state.minutes(minutes)).tag(minutes) }
            }
        }
        Text(state.text("desktopRoutineHint")).font(.callout).foregroundStyle(palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
        options("interests", keys: activityCategories, selected: $state.day.interests)
        options("resources", keys: resources, selected: $state.day.resources)
        if !state.day.hidden.isEmpty {
            Button(state.text("resetHidden")) { state.day.hidden.removeAll() }
        }
    }

    // Keep the native field and its accessibility value in the same local time zone.
    // Use a fixed reference day so today's DST changes cannot shift the preference.
    private var dayEndTime: Binding<Date> {
        let calendar = Calendar(identifier: .gregorian)
        let reference = Date(timeIntervalSinceReferenceDate: 0)
        return Binding(get: {
            let minutes = state.day.dayEndMinutes % 1440
            return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: reference) ?? reference
        }, set: { value in
            state.day.dayEndMinutes = calendar.component(.hour, from: value) * 60 + calendar.component(.minute, from: value)
        })
    }

    private func options(_ title: String, keys: [String], selected: Binding<Set<String>>) -> some View {
        SettingsSection(title: state.text(title), palette: palette) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 24)], spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    let checked = selected.wrappedValue.contains(key)
                    Button {
                        if checked { selected.wrappedValue.remove(key) }
                        else { selected.wrappedValue.insert(key) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: categorySymbol(key)).frame(width: 20).foregroundStyle(palette.secondary)
                            Text(state.text(key)).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16)).foregroundStyle(checked ? palette.daySelection : palette.secondary)
                        }.padding(.horizontal, 4).frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceRowStyle(palette: palette))
                    .accessibilityLabel(state.text(key))
                    .accessibilityAddTraits(checked ? .isSelected : [])
                }
            }.padding(.vertical, 4)
        }
    }
}

private struct ContextBar: View {
    @ObservedObject var state: AppState
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { fields }.fixedSize()
            VStack(alignment: .leading, spacing: 12) { fields }
        }
    }
    @ViewBuilder private var fields: some View {
        Picker(state.text("energy"), selection: $state.day.energy) {
            ForEach(levels.indices, id: \.self) { Text(state.text(levels[$0])) }
        }.controlSize(.large)
        Picker(state.text("available"), selection: Binding(get: { state.day.window }, set: {
            state.day.setWindow($0, now: Date())
        })) {
            ForEach(activityDurations, id: \.self) { Text(state.minutes($0)) }
        }.fixedSize()
    }
}

// A quiet, readable indicator for the current time or completed plan.
private struct TodayIndicator: View {
    let palette: FocusPalette
    let label: String
    let value: String
    let fraction: Double
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 8) {
                    Text(value)
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit().foregroundStyle(palette.ink)
                        .fixedSize()
                    progressTrack.frame(width: 42, height: 4)
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(palette.ink.opacity(0.06), in: Capsule())
            } else {
                VStack(alignment: .trailing, spacing: 10) {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.secondary)
                    Text(value)
                        .font(.system(size: 43, weight: .light, design: .default))
                        .monospacedDigit().foregroundStyle(palette.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    progressTrack.frame(width: 112, height: 3)
                }.frame(width: 132, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value)
        .help(label + " · " + value)
    }

    private var progressTrack: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.ink.opacity(0.14))
                Capsule().fill(palette.accent)
                    .frame(width: proxy.size.width * min(1, max(0, fraction)))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: fraction)
            }
        }.accessibilityHidden(true)
    }
}

private struct TodayGoalsAndHabits: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let now: Date
    let agenda: DayAgenda
    let wide: Bool
    @DayState private var choosing = false
    @DayState private var creatingGoal = false
    @DayState private var expanded = false

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        layout {
            goals
            habits
        }
        .sheet(isPresented: $choosing) { HabitPicker(state: state, palette: palette) }
        .sheet(isPresented: $creatingGoal) { GoalEditorView(state: state, goal: PersonalGoal(title: "")) }
    }

    @ViewBuilder private var goals: some View {
        let key = LocalDay.string(now)
        let saved = state.dailyGoalPlans.filter { $0.day == key }
        let plans = saved.isEmpty && !state.goals.isEmpty ? state.goalPlansForToday(now: now) : saved
        let day = GoalPlanDay(date: now, plans: plans)
        if state.goals.isEmpty {
            WorkspaceEmptyState(title: state.text("desktopDailyGoals"), detail: state.text("emptyTodayGoals"),
                                symbol: "target", palette: palette, boxed: false, compact: true) {
                Button { creatingGoal = true } label: {
                    Label(state.text("newGoal"), systemImage: "plus")
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32)).disabled(!state.storageReady)
            }
        } else {
        Button {
            state.selectReportPeriod(.today)
            state.progressSection = .goals
            state.highlightedGoalID = nil
            state.screen = .activity
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(state.text("desktopDailyGoals")).font(.system(size: 17, weight: .semibold))
                    Spacer()
                    if let score = day.score {
                        Text(planPercent(score)).font(.system(size: 21, weight: .medium, design: .rounded)).monospacedDigit()
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
                }.frame(minHeight: 32)
                if let score = day.score {
                    ProgressView(value: score).progressViewStyle(.linear).tint(palette.accent)
                    HStack {
                        Text(state.text("desktopPlanGoals"))
                        Spacer()
                        Text("\(day.completed)/\(plans.count)").monospacedDigit()
                    }.foregroundStyle(palette.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .help(state.text("desktopPlanNote"))
        }
    }

    @ViewBuilder private var habits: some View {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))!
        let keys = (0..<7).map { LocalDay.string(calendar.date(byAdding: .day, value: $0, to: start)!) }
        let days = state.day.habitDays(since: start)
        let items = state.pastimes
        let habits = (state.day.habitIDs ?? []).compactMap { id in items.first { $0.id == id } }
        let today = LocalDay.string(now)
        let done = habits.filter { days[$0.id]?.contains(today) == true }.count
        if habits.isEmpty {
            WorkspaceEmptyState(title: state.text("desktopHabits"), detail: state.text("emptyTodayHabits"),
                                symbol: "checkmark.circle", palette: palette, boxed: false, compact: true) {
                Button { choosing = true } label: {
                    Label(state.text("desktopHabitAdd"), systemImage: "plus")
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32)).disabled(state.dayError)
            }
        } else {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(state.text("desktopHabits")).font(.system(size: 17, weight: .semibold))
                if !habits.isEmpty {
                    Text("\(done)/\(habits.count)").monospacedDigit().foregroundStyle(palette.secondary)
                }
                Spacer()
                Button { choosing = true } label: {
                    Image(systemName: "plus").frame(width: 32, height: 32)
                        .background(palette.panel, in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).help(state.text("desktopHabitAdd"))
                    .accessibilityLabel(state.text("desktopHabitAdd")).disabled(state.dayError)
            }
            ForEach(Array(habits.prefix(expanded ? habits.count : 3))) { item in
                habitRow(item, keys: keys, days: days[item.id] ?? [])
            }
            if habits.count > 3 {
                Button(expanded ? state.text("desktopActivityShowLess") : state.text("desktopMoreCount") + " \(habits.count - 3)") {
                    expanded.toggle()
                }.buttonStyle(.plain).foregroundStyle(palette.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func habitRow(_ item: Pastime, keys: [String], days: Set<String>) -> some View {
        let checked = days.contains(LocalDay.string(now))
        let recorded = checked && state.day.history.contains {
            $0.item.id == item.id && Calendar.current.isDate($0.start, inSameDayAs: now)
        }
        let title = state.title(item)
        let action = state.text(recorded ? "dayDone" : checked ? "desktopHabitUndo" : "desktopHabitCheck")
        let week = state.text("desktopHabitWeek") + " · \(keys.filter(days.contains).count)/7"
        return HStack(spacing: 8) {
            Button { state.day.toggleHabitCheck(item.id, on: Date()) } label: {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19)).foregroundStyle(checked ? palette.accent : palette.secondary)
                    .frame(width: 28, height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(recorded || state.dayError)
                .help(action).accessibilityLabel(title + " · " + action)
            Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(title)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    Circle().fill(days.contains(key) ? palette.accent : palette.ink.opacity(0.13))
                        .frame(width: 6, height: 6)
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel(week).help(week)
            Menu {
                let current = agenda.current.flatMap { $0.item.id == item.id ? $0 : nil }
                let plan = current ?? agenda.flexible.first { $0.item.id == item.id }
                let end = current.flatMap { due in due.startMinute.map { min(agenda.end, $0 + due.item.minutes) } }
                let duration = end.map { $0 - agenda.start } ?? plan?.item.minutes ?? item.minutes
                Button(state.text("activityStartAction") + " · " + state.minutes(duration)) {
                    state.launch(item, from: plan, until: end)
                }.disabled(state.day.active != nil || state.hasOpenInterval || (current == nil && duration > agenda.freeNow))
                Button(state.text("desktopHabitRemove")) { state.day.setHabit(item.id, enabled: false) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 28)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(title).disabled(state.dayError)
        }
    }
}

private struct HabitPicker: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    @Environment(\.dismiss) private var dismiss
    @DayState private var query = ""
    @DayState private var creating = false

    var body: some View {
        let selected = Set(state.day.habitIDs ?? [])
        let options = state.pastimes.filter {
            (!state.day.hidden.contains($0.id) || selected.contains($0.id)) &&
            (query.isEmpty || state.title($0).localizedStandardContains(query))
        }
        VStack(alignment: .leading, spacing: 12) {
            Text(state.text("desktopHabits")).font(.title2.bold())
            Text(state.text("desktopHabitNote")).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            TextField(state.text("search"), text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if options.isEmpty {
                        Text(state.text("desktopTodayNoActivity")).foregroundStyle(palette.secondary)
                    }
                    ForEach(options) { item in
                        Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: {
                            state.day.setHabit(item.id, enabled: $0)
                        })) {
                            HStack {
                                ActivityIcon(item: item, palette: palette, size: 28)
                                Text(state.title(item)).lineLimit(2)
                                Spacer()
                                Text(state.minutes(item.minutes)).foregroundStyle(palette.secondary)
                            }
                        }.toggleStyle(.checkbox)
                    }
                }.padding(4)
            }.frame(minHeight: 96, idealHeight: 240, maxHeight: 280)
            HStack {
                Button(state.text("desktopCatalogNew")) { creating = true }
                Spacer()
                Button(state.text("doneAction")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(minWidth: 300, idealWidth: 440, maxWidth: 440).tint(palette.accent)
        .sheet(isPresented: $creating) {
            PastimeEditor(state: state, draft: Pastime(id: UUID().uuidString, category: "work", minutes: 15,
                                                       energy: 1, resource: "none")) { item in
                state.day.setHabit(item.id, enabled: true)
                query = ""
            }
        }
    }
}

struct TodayView: View {
    @ObservedObject var state: AppState
    let wide: Bool
    let contentHeight: CGFloat
    @DayState private var showingRecords = false
    @DayState private var selectedPlan: String?
    @DayState private var showsActivityPicker = false
    @DayState private var loggingUnplanned = false
    @DayState private var moving: ActivityPlan?
    @DayState private var recording: ActivityPlan?
    @DayState private var confirmsDiscard = false
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: .now), by: 30)) { tick in
            let now = Date()
            let agenda = DayAgenda(state.day, date: now, now: now)
            let busy = state.day.active != nil || state.hasOpenInterval
            let records = state.day.history.filter { Calendar.current.isDate($0.start, inSameDayAs: now) }
            let focus = state.focusTimelineSessions.filter { $0.localDay == LocalDay.string(now) }.reduce(0.0) { $0 + $1.focusSeconds }
            let choice = busy ? nil : agenda.suggested
            let later = agenda.flexible.filter { $0.id != choice?.id }
            let timed = agenda.pending.filter { $0.startMinute != nil && $0.id != choice?.id }
            VStack(alignment: .leading, spacing: 24) {
                todayHeader(now, showPlan: !agenda.plans.isEmpty || busy)
                HStack(spacing: 20) {
                    nextAction(agenda, choice: choice)
                    if wide { dayIndicator(agenda, now: now) }
                }.padding(wide ? 24 : 16).workspacePanel(palette, radius: 20)
                if let entry = state.lastActivityResult, !busy { activityReceipt(entry) }
                if (!wide && !agenda.plans.isEmpty) || agenda.remaining < 0 || focus > 0 || !records.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        summaryLine(agenda, records: records, focus: focus, now: now)
                        if showingRecords && !records.isEmpty {
                            TodayRecords(state: state, records: records, now: now)
                        }
                    }
                }
                TodayGoalsAndHabits(state: state, palette: palette, now: now, agenda: agenda, wide: wide)
                let layout = wide && !timed.isEmpty && !later.isEmpty
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                layout {
                    if !timed.isEmpty {
                        VStack(alignment: .leading, spacing: 20) {
                            queueGroup(agenda.upcoming, "desktopPlannerTimed", agenda)
                            if busy, let current = agenda.current { queueGroup([current], "dayDue", agenda) }
                            queueGroup(agenda.missed, "dayMissed", agenda)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    queueGroup(later, "desktopPlannerNoTime", agenda)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $moving) { plan in
            ActivityPlanEditor(state: state, date: LocalDay.date(plan.day) ?? .now, existing: plan, moving: true)
        }
        .sheet(isPresented: $showsActivityPicker) {
            TodayActivityPicker(state: state, listHeight: max(172, min(188, contentHeight - 200)))
        }
        .sheet(isPresented: $loggingUnplanned) { PlanLogEditor(state: state, plan: nil) }
        .sheet(item: $recording) { PlanLogEditor(state: state, plan: $0) }
        .alert(state.text("desktopMVPDiscardTitle"), isPresented: $confirmsDiscard) {
            Button(state.text("desktopMVPDiscard"), role: .destructive) { state.day.active = nil }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { Text(state.text("desktopMVPDiscardDetail")) }
    }

    private func todayHeader(_ now: Date, showPlan: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if wide {
                    Text(now.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                        .font(.system(size: 13)).foregroundStyle(palette.secondary)
                } else {
                    HStack(spacing: 6) {
                        Text(now.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.abbreviated)))
                            .foregroundStyle(palette.secondary).lineLimit(1)
                        Circle().fill(palette.secondary.opacity(0.65)).frame(width: 3, height: 3)
                            .accessibilityHidden(true)
                        Text(now.formatted(.dateTime.locale(state.locale).hour().minute()))
                            .fontWeight(.medium).monospacedDigit().foregroundStyle(palette.ink)
                            .lineLimit(1).fixedSize()
                    }.font(.system(size: 12))
                        .accessibilityElement(children: .combine)
                }
                Text(state.text("todayTitle")).font(.system(size: 34, weight: .medium))
                    .foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            Button { loggingUnplanned = true } label: {
                if wide {
                    Label(state.text("taskTimeEntry"), systemImage: "square.and.pencil")
                } else {
                    Image(systemName: "square.and.pencil").font(.system(size: 16))
                }
            }.buttonStyle(WorkspaceActionStyle(palette: palette))
                .accessibilityLabel(state.text("offPlanLog")).help(state.text("offPlanLog"))
                .disabled(state.dayError)
            if showPlan {
                Button { state.openTodayPlan() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(state.text("desktopTodayEditPlan"), systemImage: "calendar").fixedSize()
                        Image(systemName: "calendar").font(.system(size: 16))
                    }
                }.buttonStyle(WorkspaceActionStyle(palette: palette))
                    .accessibilityLabel(state.text("desktopTodayEditPlan")).help(state.text("desktopTodayEditPlan"))
            }
        }
    }

    private func nextAction(_ agenda: DayAgenda, choice: ActivityPlan?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let active = state.day.active {
                activeActivity(active)
            } else if state.hasOpenInterval {
                todayFocusSession
            } else if agenda.plans.isEmpty {
                if !wide && agenda.freeNow > 0 {
                    Label(state.actualActivityTime(Double(agenda.freeNow * 60)) + " " + state.text("dayFree"), systemImage: "clock")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
                }
                WorkspaceEmptyState(title: state.text("emptyTodayTitle"), detail: state.text("emptyTodayDetail"),
                                    symbol: "calendar.badge.plus", palette: palette, boxed: false) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { freeActions(agenda, nil) }.fixedSize()
                        VStack(alignment: .leading, spacing: 8) { freeActions(agenda, nil) }
                    }
                }
            } else {
                if let due = agenda.current, let time = due.startMinute {
                    let end = min(agenda.end, time + due.item.minutes)
                    Label(state.text("dayDue") + " · " + plannedTime(time) + " – " + plannedTime(end), systemImage: "clock")
                        .foregroundStyle(palette.secondary)
                    Text(state.title(due.item)).font(.system(size: 28, weight: .semibold))
                    if let goal = state.goal(for: due.item) { Text(goal.title).foregroundStyle(palette.secondary) }
                    ViewThatFits(in: .horizontal) {
                        HStack { dueActions(due, end: end, start: agenda.start) }.fixedSize()
                        VStack(alignment: .leading) { dueActions(due, end: end, start: agenda.start) }
                    }
                } else {
                    let next = agenda.upcoming.first
                    let until = min(next?.startMinute ?? agenda.end, agenda.end)
                    let complete = !agenda.plans.isEmpty && agenda.pending.isEmpty
                    if agenda.freeNow > 0 {
                        Label(state.text("dayFreeUntil") + " " + plannedTime(until), systemImage: "clock")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(palette.secondary)
                    }
                    Text(complete ? state.text("desktopMVPDayComplete") : agenda.start >= agenda.end ? state.text("dayOver") :
                         state.actualActivityTime(Double((until - agenda.start) * 60)) + " " + state.text("dayFree"))
                        .font(.system(size: wide ? 34 : 26, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    if let next, let minute = next.startMinute {
                        Text(plannedTime(minute) + " · " + state.title(next.item)).foregroundStyle(palette.secondary)
                    }
                    if let choice { suggestedRow(choice) }
                    else if !agenda.flexible.isEmpty && agenda.freeNow > 0 {
                        Text(state.text("dayNoFit")).foregroundStyle(palette.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { freeActions(agenda, choice) }.fixedSize()
                        VStack(alignment: .leading, spacing: 8) { freeActions(agenda, choice) }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func suggestedRow(_ plan: ActivityPlan) -> some View {
        let item = state.pastimes.first { $0.id == plan.item.id } ?? plan.item
        return HStack(spacing: 12) {
            ActivityIcon(item: item, palette: palette, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.title(item)).font(.system(size: 18, weight: .medium))
                Text([state.text("dayFits"), state.minutes(plan.item.minutes), state.goal(for: item)?.title]
                    .compactMap { $0 }.joined(separator: " · ")).foregroundStyle(palette.secondary)
            }
        }
    }

    @ViewBuilder private func freeActions(_ agenda: DayAgenda, _ choice: ActivityPlan?) -> some View {
        if let choice {
            primaryAction("activityStartAction", symbol: "play.fill") { state.launch(choice.item, from: choice) }
            Button(state.text("desktopMVPLog")) { recording = choice }.buttonStyle(WorkspaceActionStyle(palette: palette))
        } else if agenda.plans.isEmpty {
            primaryAction("desktopTodayMakePlan", symbol: "calendar") { state.openTodayPlan() }.disabled(state.dayError)
        }
        if agenda.freeNow > 0 {
            Button(state.text(agenda.plans.isEmpty ? "emptyChooseActivity" : "desktopHistorySpontaneous")) { showsActivityPicker = true }
                .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: choice == nil && !agenda.plans.isEmpty)).disabled(state.dayError)
        }
        if agenda.plans.isEmpty || agenda.pending.isEmpty {
            Button(state.text("desktopMVPGoFocus")) { state.screen = .focus }
                .buttonStyle(WorkspaceActionStyle(palette: palette))
        }
    }

    @ViewBuilder private func dueActions(_ plan: ActivityPlan, end: Int, start: Int) -> some View {
        if end > start {
            Button {
                state.launch(plan.item, from: plan, until: end)
            } label: {
                Label(state.text("dayStartUntil") + " " + plannedTime(end), systemImage: "play.fill")
            }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, minimumHeight: 40))
        }
        Button(state.text("desktopMVPLog")) { recording = plan }.buttonStyle(WorkspaceActionStyle(palette: palette))
        Button(state.text("desktopJourneyMove")) { moving = plan }.buttonStyle(WorkspaceActionStyle(palette: palette))
    }

    private func activityReceipt(_ entry: DayEntry) -> some View {
        let goal = state.goals.first { $0.id == entry.goalID }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18))
                    .foregroundStyle(palette.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.text("desktopJourneyRecorded")).font(.system(size: 16, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(state.title(entry.item) + " · " + state.actualActivityTime(entry.duration))
                        .font(.callout).foregroundStyle(palette.secondary)
                    if let goal, entry.duration > 0 {
                        Text(state.text("desktopJourneyCredited") + " «" + goal.title + "»")
                            .font(.callout).foregroundStyle(palette.secondary)
                    }
                }
                Spacer(minLength: 4)
                Button { state.lastActivityResult = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityLabel(state.text("doneAction"))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { receiptActions(entry, hasGoal: goal != nil && entry.duration > 0) }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { receiptActions(entry, hasGoal: goal != nil && entry.duration > 0) }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).workspacePanel(palette, radius: 12)
    }

    @ViewBuilder private func receiptActions(_ entry: DayEntry, hasGoal: Bool) -> some View {
        Button(state.text("openActivityHistory")) { state.openActivityResult(entry) }
            .buttonStyle(WorkspaceActionStyle(palette: palette))
        if hasGoal {
            Button(state.text("desktopJourneyOpenGoal")) { state.openActivityResult(entry, section: .goals) }
                .buttonStyle(WorkspaceActionStyle(palette: palette))
        }
    }

    @ViewBuilder private func queueGroup(_ plans: [ActivityPlan], _ title: String, _ agenda: DayAgenda) -> some View {
        if !plans.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(state.text(title)).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                ForEach(plans) { plan in
                    let item = state.pastimes.first { $0.id == plan.item.id } ?? plan.item
                    let expanded = selectedPlan == plan.id
                    Button { selectedPlan = expanded ? nil : plan.id } label: {
                        HStack(spacing: 10) {
                            if let minute = plan.startMinute {
                                Text(plannedTime(minute)).monospacedDigit().foregroundStyle(palette.secondary)
                            }
                            ActivityIcon(item: item, palette: palette, size: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(state.title(item)).font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                Text(state.minutes(plan.item.minutes)).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 12)).foregroundStyle(palette.secondary).frame(width: 28, height: 32)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(WorkspaceRowStyle(palette: palette))
                    if expanded {
                        ViewThatFits(in: .horizontal) {
                            HStack { queueActions(plan, agenda) }.fixedSize()
                            VStack(alignment: .leading) { queueActions(plan, agenda) }
                        }.padding(.bottom, 8)
                    }
                    if plan.id != plans.last?.id { Divider() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func queueActions(_ plan: ActivityPlan, _ agenda: DayAgenda) -> some View {
        if state.day.active == nil && !state.hasOpenInterval && plan.item.minutes <= agenda.freeNow {
            Button(state.text("desktopCatalogStart")) { state.launch(plan.item, from: plan) }
                .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
        }
        Button(state.text("desktopCatalogLog")) { recording = plan }
            .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32)).help(state.text("desktopMVPLog"))
        Button(state.text(plan.startMinute == nil ? "desktopCatalogSchedule" : "desktopJourneyMove")) { moving = plan }
            .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
    }

    private func dayIndicator(_ agenda: DayAgenda, now: Date) -> some View {
        let count = agenda.plans.count
        let done = agenda.plans.filter { $0.completedAt != nil }.count
        let minute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        return TodayIndicator(palette: palette,
                              label: state.text(count == 0 ? "now" : "dayDone"),
                              value: count == 0 ? plannedTime(minute) : "\(done)/\(count)",
                              fraction: count == 0 ? Double(minute) / 1440 : Double(done) / Double(count),
                              compact: !wide)
    }

    private func summaryLine(_ agenda: DayAgenda, records: [DayEntry], focus: Double, now: Date) -> some View {
        let actual = records.reduce(0.0) { $0 + $1.duration }
        let items = Group {
            if !wide && !agenda.plans.isEmpty {
                HStack(spacing: 8) {
                    dayIndicator(agenda, now: now)
                    Text(state.text("dayDone")).accessibilityHidden(true)
                }
            }
            if !records.isEmpty {
                Button { showingRecords.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(state.text("library") + " · " + state.actualActivityTime(actual))
                        Image(systemName: showingRecords ? "chevron.up" : "chevron.down").font(.caption)
                    }
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                    .help(state.text("desktopActivityAllRecords"))
            }
            if focus > 0 { Text(state.text("focus") + " · " + state.actualActivityTime(focus)) }
            if agenda.remaining < 0 {
                Text(state.text("dayShort") + " " + state.actualActivityTime(Double(-agenda.remaining * 60)))
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { items }.fixedSize()
            VStack(alignment: .leading, spacing: 8) { items }
        }.font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(palette.secondary)
    }

    private var todayFocusSession: some View {
        let subject = state.timer.phase == .focus
            ? state.currentTaskTitle ?? state.currentGoalTitle ?? state.text("workspaceFreeFocus")
            : state.text(state.phaseTitle)
        return VStack(alignment: .leading, spacing: 12) {
            activityHeading(subject, status: state.intervalStatus)
            Text(state.digits).font(.system(size: 44, weight: .medium)).monospacedDigit()
            TimerTransport(state: state)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func activeActivity(_ entry: DayEntry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ActivityIcon(item: entry.item, palette: palette, size: 44)
                activityHeading(state.title(entry.item), status: "activityRunning")
            }
            if let goal = state.goals.first(where: { $0.id == entry.goalID }) {
                Text(state.text("focusGoal") + " · " + goal.title).font(.callout).foregroundStyle(palette.secondary)
            }
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let remaining = max(0, Int(ceil(entry.end.timeIntervalSince(tick.date))))
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: "%d:%02d", remaining / 60, remaining % 60))
                        .font(.system(size: 48, weight: .medium)).monospacedDigit()
                        .accessibilityLabel(state.text("timerRemaining"))
                        .accessibilityValue(Text(Duration.seconds(remaining).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(state.locale))))
                    Text(state.text(remaining == 0 ? "activityTimeUp" : "timerRemaining"))
                        .font(.system(size: 13)).foregroundStyle(palette.secondary)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { activeActions }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { activeActions }
            }
            Text(state.text("activityFinishHint")).font(.system(size: 13)).foregroundStyle(palette.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var activeActions: some View {
        primaryAction("activityFinishAction", symbol: "checkmark") { state.finishActivity() }
        Button(state.text("desktopMVPDiscard")) { confirmsDiscard = true }
            .buttonStyle(WorkspaceActionStyle(palette: palette))
    }

    private func activityHeading(_ title: String, status: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(state.text(status), systemImage: status == "activityStored" ? "checkmark.circle" : "clock")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.accent)
            Text(title).font(.system(size: palette.isClassic ? 30 : 24, weight: palette.isClassic ? .semibold : .medium))
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        }
    }

    private func primaryAction(_ key: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(state.text(key), systemImage: symbol)
        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, minimumHeight: palette.isClassic ? 40 : 36))
    }

}

private func plannedTime(_ minute: Int) -> String {
    String(format: "%02d:%02d", minute / 60 % 24, minute % 60)
}

private struct PlannerCalendar: View {
    @ObservedObject var state: AppState
    let selected: Date
    let palette: FocusPalette
    let onSelect: (Date) -> Void
    @DayState private var displayed: Date
    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = state.locale
        return calendar
    }

    init(state: AppState, selected: Date, palette: FocusPalette, onSelect: @escaping (Date) -> Void) {
        self.state = state
        self.selected = selected
        self.palette = palette
        self.onSelect = onSelect
        _displayed = DayState(initialValue: selected)
    }

    var body: some View {
        let start = calendar.dateInterval(of: .month, for: displayed)?.start ?? displayed
        let first = calendar.component(.weekday, from: start)
        let offset = (first - calendar.firstWeekday + 7) % 7
        let symbols = weekdaySymbols(state.locale)
        let columns = Array(repeating: GridItem(.flexible(minimum: 28), spacing: 4), count: 7)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(displayed.formatted(.dateTime.locale(state.locale).month(.wide).year()))
                    .font(.system(size: 17, weight: .medium)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                monthButton(-1)
                monthButton(1)
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(calendar.firstWeekday - 1 + index) % 7])
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(palette.secondary)
                        .accessibilityHidden(true)
                }
                ForEach(0..<42, id: \.self) { index in
                    if let day = calendar.date(byAdding: .day, value: index - offset, to: start) {
                        let inMonth = calendar.isDate(day, equalTo: start, toGranularity: .month)
                        let chosen = calendar.isDate(day, inSameDayAs: selected)
                        Button { onSelect(day) } label: {
                            Text(day.formatted(.dateTime.locale(state.locale).day()))
                                .font(.system(size: 13, weight: chosen ? .semibold : .regular)).monospacedDigit()
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(chosen ? palette.buttonInk : inMonth ? palette.ink : palette.secondary)
                                .background(chosen ? palette.accent : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    if calendar.isDateInToday(day) && !chosen {
                                        RoundedRectangle(cornerRadius: 8).strokeBorder(palette.accent)
                                    }
                                }.contentShape(Rectangle())
                        }.buttonStyle(WorkspaceRowStyle(palette: palette))
                            .accessibilityLabel(day.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide).year()))
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
        }.frame(minWidth: 232, maxWidth: 320)
    }

    private func weekdaySymbols(_ locale: Locale) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        return formatter.shortStandaloneWeekdaySymbols
    }

    private func monthButton(_ offset: Int) -> some View {
        Button {
            if let date = calendar.date(byAdding: .month, value: offset, to: displayed) { displayed = date }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
        }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
            .accessibilityLabel(state.text(offset < 0 ? "desktopPreviousMonth" : "desktopNextMonth"))
    }
}

struct GapPicker: View {
    @ObservedObject var state: AppState
    let day: String
    let range: Range<Int>
    let listHeight: CGFloat
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @DayState private var query = ""
    @DayState private var failed = false
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        let date = LocalDay.date(day) ?? Date()
        let agenda = DayAgenda(state.day, date: date, now: Date())
        let ids = Set(agenda.pending.map { $0.item.id })
        let flexible = agenda.flexible.filter { matches($0.item) }
        let catalog = state.pastimes.filter {
            !ids.contains($0.id) && !state.day.hidden.contains($0.id) && matches($0)
        }.sorted { state.title($0).localizedStandardCompare(state.title($1)) == .orderedAscending }
        VStack(alignment: .leading, spacing: 12) {
            Text(state.text("dayFill")).font(.title2)
            Text(plannedTime(range.lowerBound) + " – " + plannedTime(range.upperBound) + " · " + state.minutes(range.count))
                .monospacedDigit().foregroundStyle(palette.secondary)
            TextField(state.text("desktopCatalogSearch"), text: $query).textFieldStyle(.roundedBorder).controlSize(.large)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !flexible.isEmpty {
                        Text(state.text("desktopPlannerNoTime")).font(.headline)
                        ForEach(flexible) { plan in row(plan) }
                    }
                    if !catalog.isEmpty {
                        Text(state.text("library")).font(.headline)
                        ForEach(catalog) { item in
                            row(ActivityPlan(item: item, day: day, startMinute: nil))
                        }
                    }
                    if flexible.isEmpty && catalog.isEmpty {
                        Text(state.text("desktopTodayNoActivity")).foregroundStyle(palette.secondary)
                    }
                }
            }.frame(height: max(100, listHeight - 48))
            if failed { Text(state.text("daySlotChanged")).foregroundStyle(palette.secondary) }
            Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(20).frame(minWidth: 300, idealWidth: 420, maxWidth: 420)
    }

    private func matches(_ item: Pastime) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return item.minutes <= range.count && (term.isEmpty || state.title(item).localizedStandardContains(term))
    }

    private func row(_ plan: ActivityPlan) -> some View {
        Button {
            guard let date = LocalDay.date(day) else { failed = true; return }
            let agenda = DayAgenda(state.day, date: date, now: Date())
            let start = range.lowerBound
            let end = start + plan.item.minutes
            guard agenda.gaps.contains(where: { agenda.schedulable($0).contains(start) && end <= $0.upperBound }),
                  !agenda.plans.contains(where: { $0.id == plan.id }) || agenda.flexible.contains(plan)
            else { failed = true; return }
            var assigned = plan
            assigned.startMinute = start
            if state.day.savePlan(assigned) { onSave(assigned.id) }
            else { failed = true }
        } label: {
            activityChoiceLabel(state, item: plan.item, palette: palette, indicator: "plus")
        }.buttonStyle(WorkspaceRowStyle(palette: palette)).disabled(state.dayError || failed)
    }
}

struct ActivityPlannerView: View {
    @ObservedObject var state: AppState
    let contentHeight: CGFloat
    let wide: Bool
    let catalogWidth: CGFloat
    @Environment(\.colorScheme) private var scheme
    private struct Slot: Identifiable {
        let range: Range<Int>
        let day: String
        var id: Int { range.lowerBound }
    }
    @DayState private var slot: Slot?
    @DayState private var draft: ActivityPlan?
    @DayState private var moving: ActivityPlan?
    @DayState private var recording: ActivityPlan?
    @DayState private var pendingRemoval: ActivityPlan?
    @DayState private var showsCalendar = false
    @DayState private var addingPlan = false
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.dayError { Text(state.text("failed")).foregroundStyle(palette.error) }
            StorageStatusView(state: state)
            HStack(alignment: .top, spacing: 24) {
                if wide || !state.plannerCatalogOpen {
                    TimelineView(.periodic(from: .now, by: 30)) { tick in
                        schedule(DayAgenda(state.day, date: state.plannerDate, now: tick.date))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if state.plannerCatalogOpen {
                    LibraryView(state: state, embedded: wide)
                        .frame(width: wide ? min(376, max(304, catalogWidth)) : nil)
                }
            }
        }
        .sheet(isPresented: $addingPlan) {
            ActivityPlanEditor(state: state, date: state.plannerDate, listHeight: listHeight, scheduleFirst: true)
        }
        .sheet(item: $slot) { choice in
            GapPicker(state: state, day: choice.day, range: choice.range, listHeight: listHeight) {
                state.highlightedPlanID = $0
                slot = nil
            }
        }
        .sheet(item: $draft) {
            ActivityPlanEditor(state: state, date: state.plannerDate, existing: $0, listHeight: listHeight)
        }
        .sheet(item: $moving) {
            ActivityPlanEditor(state: state, date: state.plannerDate, existing: $0, moving: true, listHeight: listHeight)
        }
        .sheet(item: $recording) { PlanLogEditor(state: state, plan: $0) }
        .alert(state.text("desktopPlannerRemove"), isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { plan in
            Button(state.text("desktopPlannerRemove"), role: .destructive) {
                guard state.day.active?.planID != plan.id else { return }
                state.day.activityPlans?.removeAll { $0.id == plan.id }
            }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { plan in Text(state.title(plan.item)) }
    }

    private struct PlanRowAnchor: Hashable { let id: String }

    private func schedule(_ agenda: DayAgenda) -> some View {
        let flexible = agenda.plans.filter { $0.startMinute == nil && $0.completedAt == nil }
        let split = wide && !state.plannerCatalogOpen && !flexible.isEmpty && contentHeight >= 560 &&
            (!agenda.gaps.isEmpty || agenda.plans.contains { $0.startMinute != nil })
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                plannerTitle.lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if !state.plannerCatalogOpen && (!agenda.plans.isEmpty || agenda.past) {
                    Button { addingPlan = true } label: {
                        ViewThatFits(in: .horizontal) {
                            Label(state.text("desktopPlannerAdd"), systemImage: "plus").fixedSize()
                            Image(systemName: "plus").frame(width: 14)
                        }
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
                        .accessibilityLabel(state.text("desktopPlannerAdd")).help(state.text("desktopPlannerAdd"))
                        .disabled(state.dayError)
                }
            }
            if contentHeight >= 560 { dateHeader }
            if split && !agenda.past { loadSummary(agenda) }
            HStack(alignment: .top, spacing: 24) {
                scrollingPlans {
                    if contentHeight < 560 { dateHeader }
                    if agenda.plans.isEmpty {
                        plannerEmpty(agenda)
                        // A real open time slot is still useful on an empty day.
                        if !agenda.past && !agenda.gaps.isEmpty { scheduleColumn(agenda) }
                    } else {
                        if !split && !agenda.past { loadSummary(agenda) }
                        scheduleColumn(agenda)
                        if !split { planGroup(flexible, title: "desktopPlannerNoTime") }
                        planGroup(agenda.plans.filter { $0.completedAt != nil }, title: "dayDone")
                    }
                }
                if split {
                    scrollingPlans { planGroup(flexible, title: "desktopPlannerNoTime") }
                }
            }
        }
    }

    private func plannerEmpty(_ agenda: DayAgenda) -> some View {
        WorkspaceEmptyState(title: state.text(agenda.past ? "emptyPlannerPastTitle" : "emptyPlannerTitle"),
                            detail: state.text(agenda.past ? "emptyPlannerPastDetail" : "emptyPlannerDetail"),
                            symbol: agenda.past ? "calendar" : "calendar.badge.plus", palette: palette) {
            if agenda.past {
                Button(state.text("todayTitle")) { state.plannerDate = Date() }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { plannerEmptyActions }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { plannerEmptyActions }
                }
            }
        }
    }

    @ViewBuilder private var plannerEmptyActions: some View {
        Button { addingPlan = true } label: {
            Label(state.text("desktopPlannerAdd"), systemImage: "plus")
        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(state.dayError)
        if !state.plannerCatalogOpen {
            Button(state.text("library")) { state.plannerCatalogOpen = true }
                .buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(state.dayError)
        }
    }

    private func scrollingPlans<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let column = content()
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { column }
                    .frame(maxWidth: .infinity, alignment: .leading).id("planner-top")
                    .background(QuietScrollStyle())
            }.onChange(of: state.plannerDate) { _, _ in
                reader.scrollTo("planner-top", anchor: .top)
            }.onReceive(state.$highlightedPlanID) { id in
                if let id { DispatchQueue.main.async { reader.scrollTo(PlanRowAnchor(id: id), anchor: .center) } }
            }
        }
    }

    private func loadSummary(_ agenda: DayAgenda) -> some View {
        let planned = state.text(agenda.today ? "dayLeft" : "desktopMVPPlannedTime") + " · " +
            state.actualActivityTime(Double(agenda.needed * 60))
        let balance = state.text(agenda.remaining < 0 ? "dayShort" : "dayReserve") + " " +
            state.actualActivityTime(Double(abs(agenda.remaining) * 60))
        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { Text(planned).fixedSize(); Spacer(); Text(balance).fixedSize() }
                VStack(alignment: .leading, spacing: 4) { Text(planned); Text(balance) }
            }.font(.system(size: 15, weight: .medium)).monospacedDigit()
            GeometryReader { bounds in
                Capsule().fill(palette.ink.opacity(0.14))
                Capsule().fill(palette.accent)
                    .frame(width: bounds.size.width * min(1, CGFloat(agenda.needed) / CGFloat(max(1, agenda.capacity))))
            }.frame(height: 6).accessibilityHidden(true)
            if agenda.remaining < 0 {
                Label(state.text("dayOverloadHelp"), systemImage: "clock.badge.exclamationmark")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
        }.padding(16).workspacePanel(palette, radius: 16)
    }

    @ViewBuilder private func scheduleColumn(_ agenda: DayAgenda) -> some View {
        let timed = agenda.plans.filter { $0.startMinute != nil && $0.completedAt == nil }
        if !timed.isEmpty || !agenda.gaps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(state.text("daySchedule")).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                ForEach(timed) { plan in
                    if let gap = agenda.gaps.first(where: { $0.upperBound == plan.startMinute }) {
                        gapRow(gap, agenda)
                    }
                    planRow(plan, missed: agenda.today && agenda.missed.contains(where: { $0.id == plan.id }))
                        .id(PlanRowAnchor(id: plan.id))
                    if plan.id != timed.last?.id { Divider() }
                }
                if let gap = agenda.gaps.last, gap.upperBound == agenda.end {
                    gapRow(gap, agenda)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func gapRow(_ interval: Range<Int>, _ agenda: DayAgenda) -> some View {
        let gap = agenda.schedulable(interval)
        if !gap.isEmpty { gapContent(gap, agenda) }
    }

    private func gapContent(_ gap: Range<Int>, _ agenda: DayAgenda) -> some View {
        let pendingIDs = Set(agenda.pending.map { $0.item.id })
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(plannedTime(gap.lowerBound) + " – " + plannedTime(gap.upperBound))
                    .font(.system(size: 14, weight: .medium)).monospacedDigit()
                Text(state.actualActivityTime(Double(gap.count * 60)) + " " + state.text("dayFree"))
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 4)
            if state.pastimes.contains(where: { !pendingIDs.contains($0.id) && !state.day.hidden.contains($0.id) && $0.minutes <= gap.count }) ||
                agenda.flexible.contains(where: { $0.item.minutes <= gap.count }) {
                Button { slot = Slot(range: gap, day: LocalDay.string(state.plannerDate)) } label: {
                    Image(systemName: "plus").frame(width: 32, height: 32)
                        .background(palette.elevated, in: Circle())
                }.buttonStyle(WorkspaceRowStyle(palette: palette))
                    .accessibilityLabel(state.text("dayFill") + " · " + plannedTime(gap.lowerBound))
                    .help(state.text("dayFill") + " · " + plannedTime(gap.lowerBound))
                    .disabled(state.dayError)
            }
        }.padding(12).workspacePanel(palette, radius: 12)
    }

    private var dateHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                dateControls
                Spacer(minLength: 0)
                returnToday
                dayArrow(-1)
                dayArrow(1)
            }
            weekStrip
        }
    }

    private var plannerTitle: some View {
        Text(state.text("desktopPlanner"))
            .font(.system(size: contentHeight < 500 ? 24 : 32, weight: .semibold))
            .foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var returnToday: some View {
        if !Calendar.current.isDateInToday(state.plannerDate) {
            Button(state.text("todayTitle")) { state.plannerDate = .now }
                .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
        }
    }

    private var listHeight: CGFloat { max(140, min(300, contentHeight - 170)) }

    private func dayArrow(_ step: Int) -> some View {
        Button { moveDay(step) } label: {
            Image(systemName: step < 0 ? "chevron.backward" : "chevron.forward")
                .font(.system(size: 13, weight: .medium)).frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .delayedIconLabel(state.text(step < 0 ? "desktopPlannerPreviousDay" : "desktopPlannerNextDay"),
                              palette: palette, before: true)
    }

    private var dateControls: some View {
        Button { showsCalendar = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar").font(.system(size: 16)).foregroundStyle(palette.secondary)
                Text(state.plannerDate.formatted(.dateTime.locale(state.locale).day().month(.wide)))
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(palette.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .accessibilityHint(state.text("desktopOpenCalendar"))
            .popover(isPresented: $showsCalendar) {
                PlannerCalendar(state: state, selected: state.plannerDate, palette: palette) { date in
                    state.plannerDate = date
                    showsCalendar = false
                }.padding(16)
            }
    }

    private var weekStrip: some View {
        var calendar = Calendar.current
        calendar.locale = state.locale
        let first = calendar.dateInterval(of: .weekOfYear, for: state.plannerDate)?.start ?? state.plannerDate
        let plannedDays = Dictionary(grouping: state.day.activityPlans ?? [], by: \.day)
        return HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { index in
                if let day = calendar.date(byAdding: .day, value: index, to: first) {
                    let chosen = calendar.isDate(day, inSameDayAs: state.plannerDate)
                    let dayPlans = plannedDays[LocalDay.string(day)] ?? []
                    let minutes = dayPlans.reduce(0) { $0 + $1.item.minutes }
                    Button { state.plannerDate = day } label: {
                        VStack(spacing: 2) {
                            Text(day.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)))
                                .font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(chosen ? palette.buttonInk : palette.secondary)
                            Text(day.formatted(.dateTime.locale(state.locale).day()))
                                .font(.system(size: 15, weight: .medium)).monospacedDigit()
                            HStack(spacing: 2) {
                                ForEach(dayPlans.prefix(3)) { plan in
                                    Circle().fill(chosen ? palette.buttonInk : plan.item.tint(palette))
                                        .frame(width: 3, height: 3)
                                }
                            }.frame(height: 3)
                        }.frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(chosen ? palette.buttonInk : palette.ink)
                            .background(chosen ? palette.accent : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                    }.buttonStyle(WorkspaceRowStyle(palette: palette))
                        .accessibilityLabel(day.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                        .help(minutes > 0 ? state.text("desktopMVPPlannedTime") + " · " + state.minutes(minutes) : state.text("desktopPlannerEmpty"))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }.padding(3).workspacePanel(palette, radius: 12)
    }

    private func moveDay(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: offset, to: state.plannerDate) { state.plannerDate = date }
    }

    @ViewBuilder private func planGroup(_ plans: [ActivityPlan], title: String) -> some View {
        if !plans.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(state.text(title)).font(.system(size: 18, weight: .medium)).accessibilityAddTraits(.isHeader)
                ForEach(plans) { plan in
                    planRow(plan).id(PlanRowAnchor(id: plan.id))
                    if plan.id != plans.last?.id { Divider() }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).workspacePanel(palette)
        }
    }

    private func planRow(_ plan: ActivityPlan, missed: Bool = false) -> some View {
        let active = state.day.active?.planID == plan.id
        let item = state.pastimes.first { $0.id == plan.item.id } ?? plan.item
        let result = state.day.history.last { $0.planID == plan.id }
        let details = HStack(spacing: 8) {
            if let minute = plan.startMinute {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plannedTime(minute)).foregroundStyle(palette.ink)
                    Text(plannedTime(minute + plan.item.minutes)).foregroundStyle(palette.secondary)
                }.font(.callout.monospacedDigit()).frame(width: 44, alignment: .leading)
            }
            ActivityIcon(item: item, palette: palette)
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title(item)).font(.system(size: 15, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                let planned = state.minutes(plan.item.minutes)
                let actual = result.map {
                    [state.text("desktopMVPPlanShort") + " " + planned,
                     state.text("desktopMVPActualShort") + " " + state.actualActivityTime($0.duration)].joined(separator: " · ")
                } ?? planned
                let status = active ? state.text("activityRunning") : missed ? state.text("dayMissed") : nil
                let goalTitle = result.map { saved in state.goals.first { $0.id == saved.goalID }?.title } ?? state.goal(for: item)?.title
                Text([actual, goalTitle, status].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(palette.secondary)
            }
        }
        let controls = plannerActions(plan, item: item, active: active)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                details.frame(minWidth: 140, idealWidth: plan.startMinute == nil ? 160 : 200,
                              maxWidth: .infinity, alignment: .leading)
                controls.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                details
                if plan.completedAt == nil { controls }
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state.highlightedPlanID == plan.id ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
    }

    private func plannerActions(_ plan: ActivityPlan, item: Pastime, active: Bool) -> some View {
        let today = Calendar.current.isDateInToday(state.plannerDate)
        let isFuture = plan.day > LocalDay.string(.now)
        let canStart = today && !state.hasOpenInterval && state.day.active == nil &&
            state.day.dayEnd(.now).timeIntervalSinceNow >= Double(plan.item.minutes * 60)
        return HStack(spacing: 4) {
            if plan.completedAt != nil {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 17))
                    .foregroundStyle(palette.success).frame(width: 32, height: 32).accessibilityHidden(true)
            } else if active {
                Button(state.text("desktopMVPOpenActivity")) { state.screen = .home }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            } else {
                Button {
                    moving = plan
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Text(state.text(plan.startMinute == nil ? "dayAssign" : "desktopJourneyMove")).fixedSize()
                        Image(systemName: "calendar.badge.clock")
                    }
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                Menu {
                    if canStart {
                        Button(state.text("desktopCatalogStart")) { state.launch(plan.item, from: plan) }
                    }
                    if !isFuture {
                        Button(state.text("desktopMVPLog")) { recording = plan }
                    }
                    Button(state.text("editItem")) { draft = plan }
                    Button(state.text("desktopPlannerRemove"), role: .destructive) { pendingRemoval = plan }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(state.text("actionsLabel") + " · " + state.title(item))
                    .help(state.text("actionsLabel"))
            }
        }
    }
}

struct PlanLogEditor: View {
    @ObservedObject var state: AppState
    let plan: ActivityPlan?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }
    @DayState private var minutes = ""
    @DayState private var selectedID = ""
    @DayState private var entryID = UUID().uuidString
    @DayState private var failed = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        let value = Int(minutes.trimmingCharacters(in: .whitespacesAndNewlines))
        let valid = value.map { ((plan == nil ? 1 : 0)...1440).contains($0) } ?? false
        let item = plan?.item ?? state.pastimes.first { $0.id == selectedID }
        VStack(alignment: .leading, spacing: 12) {
            Text(state.text(plan == nil ? "offPlanLog" : "desktopMVPLog"))
                .font(.system(size: 22, weight: .medium)).accessibilityAddTraits(.isHeader)
            if let plan {
                Text(state.title(plan.item)).font(.headline)
                if let date = LocalDay.date(plan.day) {
                    Text(date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                        .foregroundStyle(.secondary)
                }
            } else {
                activityPicker
                if let item, let goal = state.goal(for: item) {
                    Label(goal.title, systemImage: "target").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(state.text("desktopMVPActualMinutes")).font(.system(size: 13, weight: .medium))
                TextField(state.text("desktopMVPActualMinutes"), text: $minutes, prompt: Text(item.map { String($0.minutes) } ?? ""))
                    .textFieldStyle(.roundedBorder).focused($inputFocused)
            }
            Text(state.text(plan == nil ? "offPlanLogDetail" : "desktopMVPLogDetail"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if failed || (!minutes.isEmpty && !valid) {
                let key = failed ? (plan == nil ? "failed" : "desktopMVPLogFailed") :
                    (plan == nil ? "desktopGoalTimeInvalid" : "desktopMVPLogInvalid")
                Label(state.text(key), systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(palette.isClassic ? palette.ink : palette.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveItem")) {
                    guard let value, let item else { return }
                    let saved = plan.map { state.recordPlannedActivity($0, minutes: value) }
                        ?? state.recordUnplannedActivity(item, minutes: value, entryID: entryID)
                    if saved { dismiss() } else { failed = true }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!valid || item == nil || state.dayError)
            }
        }.padding(20).frame(minWidth: 300, idealWidth: 400, maxWidth: 400).tint(palette.accent)
            .onAppear { inputFocused = plan != nil }
            .onChange(of: selectedID) { inputFocused = true; failed = false }
    }

    private var activityPicker: some View {
        let items = state.pastimes.sorted { state.title($0).localizedStandardCompare(state.title($1)) == .orderedAscending }
        let recent = Array(state.day.recentActivities(items, now: .now).prefix(5))
        return Picker(state.text("desktopPlannerActivity"), selection: $selectedID) {
            Text(state.text("desktopPlannerSelect")).tag("")
            if !recent.isEmpty {
                Section(state.text("desktopActivityRecent")) {
                    ForEach(recent) { item in Text(state.title(item)).tag(item.id) }
                }
            }
            Section(state.text("allActivities")) {
                ForEach(items.filter { !recent.contains($0) }) { item in Text(state.title(item)).tag(item.id) }
            }
        }.labelsHidden().controlSize(.large).lineLimit(1)
    }
}

struct ActivityPlanEditor: View {
    @ObservedObject var state: AppState
    let existing: ActivityPlan?
    let moving: Bool
    let listHeight: CGFloat
    let scheduleFirst: Bool
    @DayState private var schedulePrimed = false
    @DayState private var date: Date
    @DayState private var hasTime: Bool
    @DayState private var time: String
    @DayState private var showsCalendar = false
    @DayState private var selected: Pastime?
    @DayState private var query: String
    @DayState private var minutes: String
    @DayState private var creatingActivity = false
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var palette: FocusPalette {
        FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
    }

    init(state: AppState, date: Date, existing: ActivityPlan? = nil, item: Pastime? = nil, moving: Bool = false, listHeight: CGFloat = 240, search: String = "", scheduleFirst: Bool = false) {
        self.state = state
        self.existing = existing
        self.moving = moving
        self.listHeight = listHeight
        self.scheduleFirst = scheduleFirst
        _date = DayState(initialValue: date)
        _query = DayState(initialValue: search)
        _minutes = DayState(initialValue: String(existing?.item.minutes ?? item?.minutes ?? 25))
        _selected = DayState(initialValue: existing.map { plan in
            var item = state.pastimes.first { $0.id == plan.item.id } ?? plan.item
            item.minutes = plan.item.minutes
            return item
        } ?? item)
        let proposed = (item ?? (moving && existing?.startMinute == nil ? existing?.item : nil)).flatMap {
            Self.startSuggestion(state: state, date: date, minutes: $0.minutes)
        }
        let initialTime = scheduleFirst ? Self.startSuggestion(state: state, date: date, minutes: item?.minutes ?? 25) : nil
        _hasTime = DayState(initialValue: scheduleFirst || existing?.startMinute != nil || proposed != nil)
        _time = DayState(initialValue: plannedTime(existing?.startMinute ?? proposed ?? initialTime ?? 9 * 60))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsCalendar {
                heading(state.text("desktopPlannerDate"))
                PlannerCalendar(state: state, selected: date, palette: palette) { day in
                    date = day
                    showsCalendar = false
                }
                Button(state.text("back")) { showsCalendar = false }.keyboardShortcut(.cancelAction)
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            } else if scheduleFirst && !schedulePrimed && selected == nil {
                chooseSchedule
            } else if let selected {
                schedule(selected)
            } else {
                chooseActivity
            }
        }.padding(20).frame(minWidth: 300, idealWidth: 500, maxWidth: 500)
            .sheet(isPresented: $creatingActivity) {
                PastimeEditor(state: state, draft: Pastime(id: UUID().uuidString, category: "work", minutes: 25,
                                                          energy: 1, resource: "none", name: nil)) { pick($0) }
            }
    }

    // The main planner + starts with the time and date, not the catalogue.
    private var chooseSchedule: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(state.text("desktopPlannerWhen"))
            dateField
            startField
            if hasTime && planMinute(time) == nil {
                Text(state.text("desktopTimeInvalid")).font(.callout).foregroundStyle(palette.error)
            }
            Divider()
            HStack(spacing: 8) {
                Button(state.text("cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction).buttonStyle(WorkspaceActionStyle(palette: palette))
                Spacer(minLength: 4)
                Button { schedulePrimed = true } label: {
                    HStack(spacing: 6) {
                        Text(state.text("desktopPlannerSelect"))
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    }.fixedSize()
                }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.dayError || (hasTime && planMinute(time) == nil))
            }
        }
    }

    private var chooseActivity: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = state.pastimes.filter {
            !state.day.hidden.contains($0.id) && (term.isEmpty || state.title($0).localizedStandardContains(term))
        }.sorted { state.title($0).localizedStandardCompare(state.title($1)) == .orderedAscending }
        let recent = term.isEmpty ? Array(state.day.recentActivities(options, now: .now).prefix(3)) : []
        let recentIDs = Set(recent.map(\.id))
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                heading(state.text("desktopPlannerSelect"))
                Spacer(minLength: 4)
                if scheduleFirst {
                    Button { schedulePrimed = false } label: {
                        Label(state.text("back"), systemImage: "chevron.backward")
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 28))
                }
            }
            if scheduleFirst {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").accessibilityHidden(true)
                    Text(date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated)))
                    Text(hasTime ? time : state.text("desktopPlannerNoTime")).monospacedDigit()
                }.font(.callout).foregroundStyle(palette.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary).accessibilityHidden(true)
                TextField(state.text("desktopPlannerSearchActivity"), text: $query).textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { if options.count == 1, let item = options.first { pick(item) } }
                if !query.isEmpty {
                    Button { query = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary)
                    }.buttonStyle(.plain).accessibilityLabel(state.text("clearSearch"))
                }
            }.padding(.horizontal, 12).frame(minHeight: 40)
                .workspacePanel(palette, radius: 8)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.accent, lineWidth: searchFocused ? 2 : 0).allowsHitTesting(false))
            Group {
                if options.isEmpty {
                    Text(state.text("desktopPlannerNoMatches")).font(.callout).foregroundStyle(palette.secondary)
                        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            if !recent.isEmpty {
                                choiceSection(state.text("desktopActivityRecent"), items: recent)
                            }
                            choiceSection(state.text(term.isEmpty ? "library" : "desktopActivityResults"),
                                          items: options.filter { !recentIDs.contains($0.id) })
                        }.padding(4)
                    }.id(term)
                }
            }.frame(height: listHeight).workspacePanel(palette, radius: 8)
            HStack {
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
                Spacer(minLength: 4)
                Button { creatingActivity = true } label: { Label(state.text("create"), systemImage: "plus") }
                    .buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(state.dayError)
            }
        }.onAppear { searchFocused = true }
    }

    @ViewBuilder private func choiceSection(_ title: String, items: [Pastime]) -> some View {
        if !items.isEmpty {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { item in
                Button { pick(item) } label: {
                    activityChoiceLabel(state, item: item, palette: palette, indicator: "chevron.forward")
                }.buttonStyle(WorkspaceRowStyle(palette: palette))
            }
        }
    }

    private func schedule(_ item: Pastime) -> some View {
        let plan = makePlan(item)
        let validMinutes = (1...1440).contains(plan.item.minutes)
        let validTime = !hasTime || plan.startMinute != nil
        let conflicts = !state.day.canSchedule(plan)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(state.text(moving && existing?.startMinute != nil ? "desktopJourneyMoveTitle" : existing == nil || moving ? "desktopPlannerWhen" : "desktopPlannerEdit"))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
                heading(state.title(item))
            }
            dateField
            if !moving { durationField }
            startField
            if conflicts || !validTime {
                Text(state.text(!validMinutes ? "desktopGoalTimeInvalid" : !validTime ? "desktopTimeInvalid" : "desktopPlannerOverlap"))
                    .foregroundStyle(palette.error).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions(plan, conflicts: conflicts || !validTime) }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { actions(plan, conflicts: conflicts || !validTime) }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var dateField: some View {
        Button { showsCalendar = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "calendar").font(.system(size: 16)).foregroundStyle(palette.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.text("desktopPlannerDate")).font(.system(size: 12)).foregroundStyle(palette.secondary)
                    Text(date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(palette.ink)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.system(size: 12)).foregroundStyle(palette.secondary).accessibilityHidden(true)
            }.padding(12).contentShape(Rectangle()).workspacePanel(palette, radius: 8)
        }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityHint(state.text("desktopOpenCalendar"))
    }

    private var durationField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(state.text("desktopMVPPlannedMinutes")).font(.system(size: 13, weight: .medium))
            TextField(state.text("desktopMVPPlannedMinutes"), text: $minutes)
                .labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large)
        }.frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
    }

    private var startField: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasTime {
                HStack {
                    Text(state.text("desktopPlannerStart")).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 4)
                    Button { hasTime = false } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).accessibilityLabel(state.text("desktopPlannerNoTime"))
                        .help(state.text("desktopPlannerNoTime"))
                }
                PlanTimePicker(time: $time, palette: palette,
                               hourLabel: state.text("hoursShort"), minuteLabel: state.text("minute"),
                               inputLabel: state.text("desktopPlannerStart"))
            } else {
                Text(state.text("desktopPlannerStart")).font(.system(size: 13, weight: .medium))
                Button(state.text("desktopSpecifyTime")) { hasTime = true }
                    .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 28))
                    .accessibilityHint(state.text("desktopPlannerSetTime"))
            }
        }.frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func actions(_ plan: ActivityPlan, conflicts: Bool) -> some View {
        Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            .buttonStyle(WorkspaceActionStyle(palette: palette))
        if !moving {
            Button(state.text("desktopPlannerChangeActivity")) { selected = nil }
                .buttonStyle(WorkspaceActionStyle(palette: palette))
        }
        Button(state.text(moving && existing?.startMinute != nil ? "desktopJourneyMove" : existing == nil ? "desktopPlannerConfirmAdd" : "saveItem")) {
            if state.day.savePlan(plan) {
                state.plannerDate = date
                state.highlightedPlanID = plan.id
                dismiss()
                if state.screen != .planner && !Calendar.current.isDateInToday(date) { state.openPlanner() }
            }
        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).keyboardShortcut(.defaultAction).disabled(conflicts || state.dayError)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 22, weight: .medium)).accessibilityAddTraits(.isHeader)
    }

    private func pick(_ item: Pastime) {
        var chosen = item
        if let existing, existing.item.id == item.id { chosen.minutes = existing.item.minutes }
        selected = chosen
        minutes = String(chosen.minutes)
        guard existing == nil, !scheduleFirst, !schedulePrimed else { return }
        let proposed = Self.startSuggestion(state: state, date: date, minutes: chosen.minutes)
        time = plannedTime(proposed ?? 9 * 60)
        hasTime = proposed != nil
    }

    private static func startSuggestion(state: AppState, date: Date, minutes: Int) -> Int? {
        let calendar = Calendar.current
        let now = Date()
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let rounded = (((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) / 15 + 1) * 15
        let baseline = calendar.isDate(date, inSameDayAs: now) ? rounded : 9 * 60
        return state.day.availableStart(on: date, minutes: minutes, after: baseline)
    }

    private func makePlan(_ item: Pastime) -> ActivityPlan {
        let minute = planMinute(time)
        var scheduled = item
        scheduled.minutes = Int(minutes.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return ActivityPlan(id: existing?.id ?? UUID().uuidString, item: scheduled, day: LocalDay.string(date),
                            startMinute: hasTime ? minute : nil)
    }
}

// Keep keyboard entry as a first-class option, including 9:05, 0905 and 905.
private func planMinute(_ raw: String) -> Int? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let fields = value.split(separator: ":", omittingEmptySubsequences: false)
    let hour: Int?
    let minute: Int?
    if fields.count == 2 {
        hour = Int(fields[0]); minute = Int(fields[1])
    } else if (3...4).contains(value.count), value.allSatisfy(\.isNumber) {
        hour = Int(value.dropLast(2)); minute = Int(value.suffix(2))
    } else { return nil }
    guard let hour, let minute, (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    return hour * 60 + minute
}

private struct PlanTimePicker: View {
    @Binding var time: String
    let palette: FocusPalette
    let hourLabel: String
    let minuteLabel: String
    let inputLabel: String
    private var value: Int { planMinute(time) ?? 9 * 60 }
    private var hour: Binding<Int> {
        Binding(get: { value / 60 }, set: { time = plannedTime($0 * 60 + value % 60) })
    }
    private var minute: Binding<Int> {
        Binding(get: { value % 60 }, set: { time = plannedTime(value / 60 * 60 + $0) })
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 3) {
                PlanTimeWheel(selection: hour, count: 24, label: hourLabel, palette: palette)
                Text(":").font(.system(size: 24, weight: .semibold)).foregroundStyle(palette.ink)
                    .accessibilityHidden(true)
                PlanTimeWheel(selection: minute, count: 60, label: minuteLabel, palette: palette)
            }.padding(.horizontal, 8)
                .background(palette.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            TextField(inputLabel, text: $time, prompt: Text("09:00"))
                .labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large).monospacedDigit()
                .frame(width: 92)
                .onSubmit { if let value = planMinute(time) { time = plannedTime(value) } }
                .help(inputLabel)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlanTimeWheel: View {
    @Binding var selection: Int
    let count: Int
    let label: String
    let palette: FocusPalette
    private let rowHeight: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            ForEach(-1...1, id: \.self) { offset in
                let number = (selection + offset + count) % count
                Button { move(offset) } label: {
                    Text(String(format: "%02d", number))
                        .font(.system(size: offset == 0 ? 21 : 15, weight: offset == 0 ? .semibold : .regular,
                                      design: .monospaced))
                        .foregroundStyle(offset == 0 ? palette.ink : palette.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: rowHeight)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(String(number))
                    .accessibilityAddTraits(offset == 0 ? .isSelected : [])
            }
        }
        .frame(width: 58, height: rowHeight * 3)
        .background {
            RoundedRectangle(cornerRadius: 7).fill(palette.ink.opacity(0.07))
                .frame(height: rowHeight)
        }
        .overlay {
            PlanWheelInput(onStep: move).accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%02d", selection))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1)
            case .decrement: move(-1)
            @unknown default: break
            }
        }
    }

    private func move(_ step: Int) {
        selection = (selection + step % count + count) % count
    }
}

// Native scroll input keeps the selected number in the middle even during
// fast trackpad gestures. Both neighbouring numbers also remain clickable.
private struct PlanWheelInput: NSViewRepresentable {
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.onStep = onStep
        return view
    }

    func updateNSView(_ nsView: InputView, context: Context) {
        nsView.onStep = onStep
    }

    final class InputView: NSView {
        var onStep: (Int) -> Void = { _ in }
        private var accumulated: CGFloat = 0
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            let y = convert(event.locationInWindow, from: nil).y
            if y < bounds.height / 3 { onStep(-1) }
            else if y > bounds.height * 2 / 3 { onStep(1) }
        }

        override func scrollWheel(with event: NSEvent) {
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return }
            if event.phase == .began { accumulated = 0 }
            if event.hasPreciseScrollingDeltas {
                if accumulated.sign != delta.sign { accumulated = 0 }
                accumulated += delta
                let steps = Int(accumulated / 16)
                if steps != 0 {
                    onStep(-steps)
                    accumulated -= CGFloat(steps) * 16
                }
                if event.phase == .ended || event.phase == .cancelled { accumulated = 0 }
            } else {
                onStep(delta > 0 ? -1 : 1)
            }
        }
    }
}

@MainActor private func activityChoiceLabel(_ state: AppState, item: Pastime, palette: FocusPalette,
                                            indicator: String, selected: Bool = false) -> some View {
    HStack(spacing: 8) {
        ActivityIcon(item: item, palette: palette)
        VStack(alignment: .leading, spacing: 3) {
            Text(state.title(item)).font(.system(size: 14, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            Text(item.resource == "none" ? state.text(item.category) : [state.text(item.category), state.text(item.resource)].joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(palette.secondary)
        }
        Spacer(minLength: 8)
        Text(state.minutes(item.minutes)).font(.system(size: 13)).monospacedDigit().foregroundStyle(palette.secondary)
        Image(systemName: indicator).foregroundStyle(selected ? palette.accent : palette.secondary)
            .accessibilityHidden(true)
    }.padding(8).frame(minHeight: 44).contentShape(Rectangle())
        .background(selected ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
}

struct TodayActivityPicker: View {
    @ObservedObject var state: AppState
    var listHeight: CGFloat = 188
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searching: Bool
    @DayState private var showAll = false
    @DayState private var energy: Int?
    @DayState private var maximum: Int?
    @DayState private var skipped: Set<String> = []
    @DayState private var query = ""
    @DayState private var selectedID: String?
    @DayState private var startFailed = false
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tick in
            let agenda = DayAgenda(state.day, date: tick.date, now: tick.date)
            let limit = min(agenda.freeNow, maximum ?? (showAll ? agenda.freeNow : state.day.window))
            let choices = state.day.todayChoices(state.pastimes, upTo: limit, now: tick.date)
            let options = showAll ? search(choices) : state.day.suggestions(from: choices, minutes: limit,
                                                                          energy: energy ?? state.day.energy, excluding: skipped)
            let visible = showAll ? options : Array(options.prefix(3))
            VStack(alignment: .leading, spacing: 12) {
                header(agenda)
                modes(visible, more: options.count > visible.count)
                filters(available: agenda.freeNow)
                activityList(visible, available: agenda.freeNow)
                if startFailed {
                    Label(state.text("desktopTodayActivityFailed"), systemImage: "exclamationmark.circle")
                        .foregroundStyle(palette.isClassic ? palette.ink : palette.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions(visible.first { $0.id == selectedID })
            }
            .padding(18).frame(minWidth: 300, idealWidth: 520, maxWidth: 520)
            .foregroundStyle(palette.ink).tint(palette.accent)
            .onChange(of: showAll) { resetSelection() }
            .onChange(of: limit) { resetSelection() }
            .onChange(of: energy) { resetSelection(); skipped.removeAll() }
            .onChange(of: maximum) { resetSelection(); skipped.removeAll() }
            .onChange(of: query) { resetSelection() }
        }
    }

    private func header(_ agenda: DayAgenda) -> some View {
        HStack {
            ViewThatFits(in: .horizontal) {
                Text(state.text("desktopTodayOffPlan")).fixedSize()
                Text(state.text("desktopHistorySpontaneous")).fixedSize()
            }.font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if agenda.freeNow > 0, let end = agenda.gaps.first?.upperBound {
                Label(state.text("dayFreeUntil") + " " + plannedTime(end), systemImage: "clock")
                    .foregroundStyle(palette.secondary).fixedSize()
            }
        }
    }

    private func modes(_ items: [Pastime], more: Bool) -> some View {
        HStack(spacing: 8) {
            Picker(state.text("library"), selection: $showAll) {
                Text(state.text("match")).tag(false)
                Text(state.text("allActivities")).tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            Spacer(minLength: 0)
            if !showAll && (more || !skipped.isEmpty) {
                let title = state.text(more ? "suggest" : "offPlanAgain")
                Button {
                    resetSelection()
                    if more { skipped.formUnion(items.map(\.id)) }
                    else { skipped.removeAll() }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(title, systemImage: "arrow.triangle.2.circlepath").fixedSize()
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 28, compact: true))
                    .accessibilityLabel(title).help(title)
            }
        }
    }

    private func filters(available: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { contextField.frame(minWidth: 145); Spacer(); duration(available).fixedSize() }.controlSize(.large)
            HStack { contextField; Spacer(minLength: 4); duration(available).labelsHidden().fixedSize() }
        }
    }

    @ViewBuilder private var contextField: some View {
        if showAll {
            TextField(state.text("search"), text: $query).textFieldStyle(.roundedBorder)
                .focused($searching).onAppear { searching = true }
        } else {
            Picker(state.text("energy"), selection: Binding(get: { energy ?? state.day.energy }, set: { energy = $0 })) {
                ForEach(levels.indices, id: \.self) { Text(state.text(levels[$0])).tag($0) }
            }
        }
    }

    private func duration(_ available: Int) -> some View {
        let usual = min(state.day.window, available)
        let automatic = showAll ? state.text("desktopTodayAnyDuration") : upTo(usual)
        let choices = activityDurations.filter { ($0 <= available || $0 == maximum) && (showAll || $0 != usual) }
        let selection = Binding<Int?>(get: { maximum.flatMap { choices.contains($0) ? $0 : nil } },
                                      set: { maximum = $0 })
        return Picker(state.text("duration"), selection: selection) {
            Text(automatic).tag(nil as Int?)
            ForEach(choices, id: \.self) {
                Text(upTo($0)).tag(Optional($0))
            }
        }
    }

    private func upTo(_ minutes: Int) -> String {
        state.text("desktopTodayUpTo") + " " + state.minutes(minutes)
    }

    private func search(_ items: [Pastime]) -> [Pastime] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { term.isEmpty || state.title($0).localizedStandardContains(term) }
            .sorted { state.title($0).localizedStandardCompare(state.title($1)) == .orderedAscending }
    }

    private func activityList(_ items: [Pastime], available: Int) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if items.isEmpty {
                    Text(state.text(available == 0 ? "daySlotChanged" : showAll ? "desktopTodayNoActivity" : "offPlanNoMatch"))
                        .foregroundStyle(palette.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true).padding(12)
                }
                ForEach(items) { item in activityRow(item) }
            }.padding(4)
        }.id(showAll).frame(height: listHeight).workspacePanel(palette)
    }

    private func actions(_ selected: Pastime?) -> some View {
        HStack(spacing: 8) {
            Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                .buttonStyle(WorkspaceActionStyle(palette: palette, compact: true))
            Button(state.text("activityStartAction")) {
                guard let selected else { return }
                let now = Date()
                let free = DayAgenda(state.day, date: now, now: now).freeNow
                guard state.day.todayChoices([selected], upTo: free, now: now).contains(selected) else {
                    startFailed = true
                    return
                }
                state.launch(selected)
                if state.day.active?.item.id == selected.id { dismiss() }
                else { startFailed = true }
            }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, compact: true))
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil || state.hasOpenInterval || state.day.active != nil || state.dayError)
        }.frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func resetSelection() {
        selectedID = nil
        startFailed = false
    }

    private func activityRow(_ item: Pastime) -> some View {
        let selected = selectedID == item.id
        return Button {
            selectedID = item.id
            startFailed = false
        } label: {
            activityChoiceLabel(state, item: item, palette: palette,
                                indicator: selected ? "checkmark.circle.fill" : "circle", selected: selected)
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TodayRecords: View {
    @ObservedObject var state: AppState
    let records: [DayEntry]
    let now: Date
    @DayState private var selectedEntryID: String?
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(records.sorted { $0.start > $1.start }.prefix(5)) { entry in
                entryRow(entry)
            }
            if let entry = records.last {
                Button(state.text("openActivityHistory")) { state.openActivityResult(entry) }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            }
        }
    }

    private func entryRow(_ entry: DayEntry) -> some View {
        let expanded = selectedEntryID == entry.id
        let duration = entry.duration
        return DisclosureGroup(isExpanded: Binding(
            get: { expanded },
            set: { selectedEntryID = $0 ? entry.id : nil }
        )) {
            VStack(alignment: .leading, spacing: 8) {
                if entry.loggedMinutes != nil {
                    Text(state.text("desktopGoalTimeManual")).foregroundStyle(palette.secondary)
                } else {
                    LabeledContent(state.text("desktopActivityStarted"), value: clock(entry.start))
                    LabeledContent(state.text("desktopActivityEnded"), value: clock(entry.end))
                }
                if let item = state.pastimes.first(where: { $0.id == entry.item.id }) {
                    Button(state.text("desktopActivityRepeat")) {
                        state.launch(item)
                    }.buttonStyle(WorkspaceActionStyle(palette: palette))
                        .disabled(state.day.active != nil || state.hasOpenInterval ||
                                  state.day.dayEnd(now).timeIntervalSince(now) < Double(item.minutes * 60))
                }
            }.font(.callout).padding(.vertical, 8).padding(.leading, 8)
        } label: {
            HStack(spacing: 10) {
                ActivityIcon(item: entry.item, palette: palette)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.title(entry.item)).font(.system(size: 14, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(entry.loggedMinutes == nil ? clock(entry.start) : state.text("desktopGoalTimeManual"))
                        .font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 4)
                Text(state.actualActivityTime(duration)).font(.system(size: 13)).monospacedDigit().foregroundStyle(palette.secondary)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }
    }

    private func clock(_ date: Date) -> String {
        date.formatted(.dateTime.locale(state.locale).hour().minute())
    }
}

struct LibraryView: View {
    @ObservedObject var state: AppState
    let embedded: Bool
    @FocusState private var searchFocused: Bool
    @DayState private var query = ""
    @DayState private var filter = "all"
    @DayState private var category = "all"
    @DayState private var editing: Pastime?
    @DayState private var deleting: Pastime?
    @DayState private var linking: Pastime?
    @DayState private var planning: Pastime?
    @DayState private var showsFilters = false
    @DayState private var selected: String?

    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    private var results: [Pastime] {
        let options = filter == "match" ? state.day.candidates(state.pastimes, now: Date()) : state.pastimes
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return options.filter {
            !state.day.hidden.contains($0.id)
                && (term.isEmpty || state.title($0).localizedStandardContains(term))
                && (category == "all" || category == $0.category)
                && (filter != "saved" || state.day.favorites.contains($0.id))
                && (filter != "mine" || $0.name != nil)
        }
    }

    var body: some View {
        let options = results
        let plans = state.day.plans(on: state.plannerDate)
        VStack(alignment: .leading, spacing: 12) {
            if !embedded {
                Button { state.plannerCatalogOpen = false } label: {
                    Label(state.text("desktopCatalogReturn"), systemImage: "chevron.backward")
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
            }
            HStack(spacing: 8) {
                Text(state.text("library")).font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("\(options.count)").font(.system(size: 14, weight: .medium)).monospacedDigit()
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                createButton
                if embedded {
                    Button { state.plannerCatalogOpen = false } label: {
                        Image(systemName: "xmark").frame(width: 28, height: 28)
                    }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityLabel(state.text("desktopCatalogReturn"))
                }
            }
            searchField
            if filter != "all" || category != "all" {
                Button {
                    filter = "all"
                    category = "all"
                } label: {
                    Label([filter, category].filter { $0 != "all" }.map { state.text($0) }.joined(separator: " · "),
                          systemImage: "xmark.circle")
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                    .help(state.text("desktopActivityReset"))
            }
            if !embedded || state.plannerCatalogOpen {
                Text(state.text("desktopCatalogPlan") + " · " + dateLabel)
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
            }
            ScrollViewReader { reader in
                ScrollView {
                    if options.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(state.text("desktopActivityEmpty")).font(.system(size: 15, weight: .medium))
                            Button(state.text("desktopActivityReset")) {
                                resetSearch()
                            }.buttonStyle(WorkspaceActionStyle(palette: palette))
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(options) { item in
                                let planned = plans.contains { $0.item.id == item.id && $0.completedAt == nil }
                                activityRow(item, planned: planned).id(item.id)
                            }
                        }.background(QuietScrollStyle())
                    }
                }
                .onChange(of: options.map(\.id)) { _, ids in
                    if let id = ids.first { reader.scrollTo(id, anchor: .top) }
                }
                .onChange(of: selected) { _, id in
                    if let id { reader.scrollTo(id, anchor: .center) }
                }
            }
        }
        .padding(embedded ? 16 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(embedded ? palette.panel : Color.clear, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onChange(of: state.plannerCatalogOpen) { _, open in
            if !open { searchFocused = false }
        }
        .sheet(item: $editing) { draft in
            PastimeEditor(state: state, draft: draft) { item in
                resetSearch()
                selected = item.id
            }
        }
        .sheet(item: $linking) { ActivityGoalEditor(state: state, item: $0) }
        .sheet(item: $planning) { ActivityPlanEditor(state: state, date: state.plannerDate, item: $0) }
        .alert(state.text("askDelete"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button(state.text("deleteItem"), role: .destructive) {
                state.day.own.removeAll { $0.id == item.id }
                state.day.queue.removeAll { $0.id == item.id }
                state.day.hidden.remove(item.id)
                state.day.favorites.remove(item.id)
            }
            Button(state.text("cancelItem"), role: .cancel) {}
        }
    }

    private var dateLabel: String {
        state.plannerDate.formatted(.dateTime.locale(state.locale).day().month(.wide))
    }

    private func resetSearch() {
        query = ""
        category = "all"
        filter = "all"
        selected = nil
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary).accessibilityHidden(true)
            TextField(state.text("desktopCatalogSearch"), text: $query).textFieldStyle(.plain)
                .font(.system(size: 14)).focused($searchFocused)
                .task(id: state.catalogFocusRequest) {
                    // Let the field join the window before requesting keyboard focus.
                    guard state.plannerCatalogOpen else { return }
                    await Task.yield()
                    guard !Task.isCancelled, state.plannerCatalogOpen else { return }
                    searchFocused = true
                }
                .onSubmit { if results.count == 1 { planning = results.first } }
            if !query.isEmpty {
                Button { query = ""; searchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary)
                }.buttonStyle(.plain).accessibilityLabel(state.text("clearSearch"))
            }
            filterButton
        }.padding(.leading, 12).padding(.trailing, 4).frame(height: 40)
            .background(palette.elevated, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(searchFocused ? palette.daySelection : .clear, lineWidth: 2).allowsHitTesting(false))
    }

    private var createButton: some View {
        Button {
            editing = Pastime(id: UUID().uuidString, category: "work", minutes: 25, energy: 1, resource: "none",
                              name: query.trimmingCharacters(in: .whitespacesAndNewlines))
        } label: {
            Image(systemName: "square.and.pencil").font(.system(size: 17, weight: .medium))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .delayedIconLabel(state.text("create"), palette: palette, before: true).disabled(state.dayError)
    }

    private func activityRow(_ item: Pastime, planned: Bool) -> some View {
        let expanded = selected == item.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { selected = expanded ? nil : item.id } label: {
                    HStack(spacing: 8) {
                        ActivityIcon(item: item, palette: palette, size: 28)
                        catalogTitle(item, expanded: expanded)
                    }.contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityHint(state.text("desktopActivityDetails"))
                addToPlanButton(item, planned: planned)
            }
            if expanded { activityDetails(item, planned: planned) }
        }.padding(.vertical, 4).padding(.horizontal, 8)
            .background(expanded ? palette.elevated : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contextMenu { actions(item) }
    }

    private func addToPlanButton(_ item: Pastime, planned: Bool) -> some View {
        let action = state.text(planned ? "desktopCatalogAdded" : "desktopCatalogAdd")
        let addedInk: Color = palette.isClassic ? palette.buttonInk : palette.success
        let addedFill: Color = palette.isClassic ? palette.accent : palette.success.opacity(0.12)
        let label = [action, state.title(item), dateLabel].joined(separator: " · ")
        return Button { state.addToPlanner(item) } label: {
            Image(systemName: planned ? "checkmark" : "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(planned ? addedInk : palette.ink)
                .frame(width: 32, height: 32)
                .background(planned ? addedFill : palette.elevated, in: Circle())
        }.buttonStyle(.plain).disabled(state.dayError)
            .accessibilityLabel(label)
            .help(action + " · " + dateLabel)
    }

    private func catalogTitle(_ item: Pastime, expanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if state.day.favorites.contains(item.id) {
                    Image(systemName: "bookmark.fill").font(.system(size: 11)).foregroundStyle(palette.secondary)
                }
                Text(state.title(item)).font(.system(size: 14, weight: .medium))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Text(state.minutes(item.minutes) + " · " + (expanded ? state.text(item.category) : state.goal(for: item)?.title ?? state.text(item.category)))
                .lineLimit(1).font(.system(size: 12)).foregroundStyle(palette.secondary)
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }

    private func activityDetails(_ item: Pastime, planned: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let detail = item.detail, !detail.isEmpty {
                Text(detail).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            if item.resource != "none" || state.goal(for: item) != nil {
                Text([item.resource == "none" ? nil : state.text(item.resource),
                      state.goal(for: item)?.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button { planning = item } label: {
                    Label(state.text(planned ? "desktopCatalogRepeat" : "desktopCatalogSchedule"), systemImage: "calendar")
                }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(state.dayError)
                Spacer(minLength: 0)
                Menu { actions(item, includeStart: false) } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 18)).frame(width: 32, height: 32)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(state.text("actionsLabel") + " · " + state.title(item))
            }
            if Calendar.current.isDateInToday(state.plannerDate) {
                if canStart(item) {
                    Button { start(item) } label: { Label(state.text("desktopCatalogStart"), systemImage: "play.fill") }
                        .buttonStyle(WorkspaceActionStyle(palette: palette))
                } else {
                    Text(state.text(blockedReason)).font(.callout).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.padding(.bottom, 8)
    }

    private func pendingToday(_ item: Pastime) -> ActivityPlan? {
        guard Calendar.current.isDateInToday(state.plannerDate) else { return nil }
        return state.day.plans(on: state.plannerDate).first { $0.item.id == item.id && $0.completedAt == nil }
    }

    private func start(_ item: Pastime) {
        state.launch(item, from: pendingToday(item))
    }

    private func toggleFavorite(_ item: Pastime) {
        if !state.day.favorites.insert(item.id).inserted { state.day.favorites.remove(item.id) }
    }

    private func canStart(_ item: Pastime) -> Bool {
        state.day.active == nil && !state.hasOpenInterval &&
            state.day.dayEnd(.now).timeIntervalSinceNow >= Double((pendingToday(item)?.item.minutes ?? item.minutes) * 60)
    }

    private var blockedReason: String {
        state.day.active != nil || state.hasOpenInterval ? "activityInProgress" : "activityDoesNotFit"
    }

    private var filterButton: some View {
        let active = filter != "all" || category != "all"
        return Button { showsFilters = true } label: {
            Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .font(.system(size: 15)).foregroundStyle(active ? palette.accent : palette.secondary)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .delayedIconLabel(state.text("desktopActivityFilters"), palette: palette, before: true)
            .popover(isPresented: $showsFilters) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(state.text("desktopActivityFilters")).font(.headline).accessibilityAddTraits(.isHeader)
                    Picker(state.text("library"), selection: $filter) {
                        ForEach(["all", "match", "saved", "mine"], id: \.self) { Text(state.text($0 == "all" ? "allActivities" : $0)) }
                    }
                    Picker(state.text("category"), selection: $category) {
                        ForEach(["all"] + activityCategories, id: \.self) { Text(state.text($0)) }
                    }
                    if filter == "match" { ContextBar(state: state) }
                    Button(state.text("doneAction")) { showsFilters = false }.keyboardShortcut(.defaultAction)
                }.padding(16).frame(width: 270)
            }
    }

    @ViewBuilder private func actions(_ item: Pastime, includeStart: Bool = true) -> some View {
        if includeStart && Calendar.current.isDateInToday(state.plannerDate) {
            Button(state.text("desktopCatalogStart")) { start(item) }.disabled(!canStart(item))
        }
        Button(state.text(state.day.favorites.contains(item.id) ? "removeFavorite" : "addFavorite")) {
            toggleFavorite(item)
        }
        if includeStart {
            Button(state.text("desktopPlannerConfirmAdd")) { planning = item }.disabled(state.dayError)
        }
        Button(state.text("desktopPlannerLinkGoal")) { linking = item }.disabled(state.goals.isEmpty)
        Button(state.text("hide")) { state.day.hidden.insert(item.id) }.disabled(state.day.hidden.contains(item.id))
        if item.name != nil {
            Button(state.text("editItem")) { editing = item }
            Button(state.text("deleteItem"), role: .destructive) { deleting = item }
        }
    }
}

private struct ActivityGoalEditor: View {
    @ObservedObject var state: AppState
    let item: Pastime
    @DayState private var goalID: String?
    @Environment(\.dismiss) private var dismiss

    init(state: AppState, item: Pastime) {
        self.state = state
        self.item = item
        _goalID = DayState(initialValue: state.goal(for: item)?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.title(item)).font(.title2).accessibilityAddTraits(.isHeader)
            activityGoalPicker(state, selection: $goalID)
            HStack {
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveItem")) {
                    state.link(item, to: goalID)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(minWidth: 300, idealWidth: 380)
    }
}

@MainActor private func activityGoalPicker(_ state: AppState, selection: Binding<String?>) -> some View {
    Picker(state.text("focusGoal"), selection: selection) {
        Text(state.text("goalNoSelection")).tag(String?.none)
        ForEach(state.goals) { goal in Text(goal.title).tag(Optional(goal.id)) }
    }
}

private struct PastimeEditor: View {
    @ObservedObject var state: AppState
    @DayState var draft: Pastime
    @DayState private var goalID: String?
    @Environment(\.dismiss) var dismiss
    let onSave: (Pastime) -> Void

    init(state: AppState, draft: Pastime, onSave: @escaping (Pastime) -> Void = { _ in }) {
        self.state = state
        self.onSave = onSave
        _draft = DayState(initialValue: draft)
        _goalID = DayState(initialValue: state.goal(for: draft)?.id)
    }

    var body: some View {
        Form {
            Text(state.text(state.day.own.contains { $0.id == draft.id } ? "editItem" : "create"))
                .font(.title2).accessibilityAddTraits(.isHeader)
            TextField(state.text("name"), text: Binding(get: { draft.name ?? "" }, set: { draft.name = $0 }))
            TextField(state.text("details"), text: Binding(get: { draft.detail ?? "" }, set: { draft.detail = $0 }))
            Picker(state.text("category"), selection: $draft.category) {
                ForEach(activityCategories, id: \.self) { Text(state.text($0)) }
            }
            Picker(state.text("duration"), selection: $draft.minutes) {
                ForEach(activityDurations, id: \.self) { Text(state.minutes($0)) }
            }
            DisclosureGroup(state.text("desktopMVPActivityDetails")) {
                Picker(state.text("energy"), selection: $draft.energy) {
                    ForEach(levels.indices, id: \.self) { Text(state.text(levels[$0])) }
                }
                Picker(state.text("resources"), selection: $draft.resource) {
                    ForEach(["none"] + resources, id: \.self) { Text(state.text($0)) }
                }
            }
            if !state.goals.isEmpty { activityGoalPicker(state, selection: $goalID) }
            HStack {
                Button(state.text("cancelItem")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(state.text("saveItem")) {
                    var item = draft
                    item.name = draft.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                    state.day.own.removeAll { $0.id == item.id }
                    state.day.own.insert(item, at: 0)
                    state.link(item, to: goalID)
                    onSave(item)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(state.dayError || (draft.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(minWidth: 300, idealWidth: 400)
    }
}

struct DayHistory: View {
    @ObservedObject var state: AppState
    @DayState private var category: String?
    @DayState private var loggingUnplanned = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let records = state.day.history.filter { state.reportRange.contains(day: LocalDay.string($0.start)) }
        let planned = records.filter { $0.planID != nil }
        let groups = Dictionary(grouping: records, by: { $0.item.category })
            .mapValues { $0.reduce(0.0) { $0 + $1.duration } }
        let total = groups.values.reduce(0, +)
        let selected = category.flatMap { groups[$0] == nil ? nil : $0 }
        let visible = records.filter { selected == nil || $0.item.category == selected }.sorted { $0.start > $1.start }
        let palette = FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)

        VStack(alignment: .leading, spacing: 16) {
            Text(state.text("history")).font(.system(size: 18, weight: .medium)).accessibilityAddTraits(.isHeader)
            if records.isEmpty {
                let todayIncluded = state.reportRange.contains(day: LocalDay.string(Date()))
                WorkspaceEmptyState(title: state.text("emptyHistoryTitle"), detail: state.text(todayIncluded ? "emptyHistoryDetail" : "emptyHistoryPeriod"),
                                    symbol: "clock.arrow.circlepath", palette: palette) {
                    if todayIncluded {
                        Button { loggingUnplanned = true } label: {
                            Label(state.text("offPlanLog"), systemImage: "square.and.pencil")
                        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(state.dayError)
                    } else {
                        Button(state.text("todayTitle")) { state.screen = .home }
                            .buttonStyle(WorkspaceActionStyle(palette: palette))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(state.actualActivityTime(total)).font(.system(size: 28, weight: .medium)).monospacedDigit()
                    let plannedTime = planned.reduce(0.0) { $0 + $1.duration }
                    originRow("desktopHistoryPlanned", count: planned.count, seconds: plannedTime, palette: palette)
                    originRow("desktopHistorySpontaneous", count: records.count - planned.count,
                              seconds: max(0, total - plannedTime), palette: palette)
                }.padding(16).workspacePanel(palette, radius: 16)
                if groups.count > 1 {
                    categoryBreakdown(groups, total: total, palette: palette, selected: selected)
                }
                ForEach(visible) { entry in
                    HStack(spacing: 12) {
                        ActivityIcon(item: entry.item, palette: palette)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(state.title(entry.item)).font(.system(size: 14))
                            let date = entry.loggedMinutes == nil
                                ? entry.start.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).hour().minute())
                                : entry.start.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))
                            let source = state.text(entry.planID == nil ? "desktopHistorySpontaneous" : "desktopHistoryPlanned")
                            Text(date + " · " + source + (entry.loggedMinutes == nil ? "" : " · " + state.text("desktopGoalTimeManual")))
                                .font(.system(size: 12)).foregroundStyle(palette.secondary)
                            if let goal = state.goals.first(where: { $0.id == entry.goalID }) {
                                Text(goal.title).font(.system(size: 12)).foregroundStyle(palette.secondary)
                            }
                        }
                        Spacer(minLength: 4)
                        Text(state.actualActivityTime(entry.duration))
                            .font(.system(size: 13)).monospacedDigit().foregroundStyle(palette.secondary).fixedSize()
                    }.padding(.vertical, 4)
                }
            }
        }
        .sheet(isPresented: $loggingUnplanned) { PlanLogEditor(state: state, plan: nil) }
        .onChange(of: state.reportRange.start) { _, _ in category = nil }
        .onChange(of: state.reportRange.end) { _, _ in category = nil }
    }

    private func originRow(_ key: String, count: Int, seconds: Double, palette: FocusPalette) -> some View {
        HStack(spacing: 8) {
            Text(state.text(key))
            Text(String(count)).foregroundStyle(palette.secondary)
            Spacer(minLength: 0)
            Text(state.actualActivityTime(seconds)).fixedSize()
        }.monospacedDigit().font(.system(size: 14))
    }

    private func categoryBreakdown(_ groups: [String: Double], total: Double, palette: FocusPalette, selected: String?) -> some View {
        let keys = groups.keys.sorted {
            let lhs = groups[$0, default: 0], rhs = groups[$1, default: 0]
            return lhs == rhs ? $0 < $1 : lhs > rhs
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(state.text("desktopActivityDurationByCategory")).font(.headline)
                Spacer()
                if selected != nil {
                    Button(state.text("desktopActivityClearCategory")) { category = nil }
                        .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                }
            }
            ForEach(keys, id: \.self) { key in
                let seconds = groups[key, default: 0]
                let share = total > 0 ? seconds / total : 0
                Button { category = selected == key ? nil : key } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(state.text(key))
                            if selected == key { Image(systemName: "checkmark") }
                            Spacer(minLength: 0)
                            Text(share.formatted(.percent.precision(.fractionLength(0)).locale(state.locale)))
                                .foregroundStyle(palette.secondary)
                            Text(state.actualActivityTime(seconds)).fixedSize()
                        }.font(.system(size: 14, weight: .medium)).monospacedDigit()
                        DurationBar(share: share, palette: palette)
                            .opacity(selected == nil || selected == key ? 1 : 0.4)
                    }.padding(.vertical, 6).padding(.horizontal, 8)
                        .background(selected == key ? palette.selected : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette: palette))
                    .help(state.text(selected == key ? "desktopActivityClearCategory" : "desktopActivityFilterByCategory"))
                    .accessibilityAddTraits(selected == key ? .isSelected : [])
            }
        }
    }
}

// Parallel projection keeps the front face proportional to the share of recorded time.
private struct DurationBar: View {
    let share: Double
    let palette: FocusPalette

    var body: some View {
        Canvas { context, size in
            let depth: CGFloat = 5
            let length = max(0, size.width - depth)
            let width = length * min(1, max(0, share))
            let height = size.height
            context.fill(Path(CGRect(x: 0, y: depth, width: length, height: height - depth)), with: .color(palette.border))
            guard width > 0 else { return }
            context.fill(Path(CGRect(x: 0, y: depth, width: width, height: height - depth)), with: .color(palette.ink))
            let top = Path { path in
                path.addLines([CGPoint(x: 0, y: depth), CGPoint(x: depth, y: 0),
                               CGPoint(x: width + depth, y: 0), CGPoint(x: width, y: depth)])
                path.closeSubpath()
            }
            let side = Path { path in
                path.addLines([CGPoint(x: width, y: depth), CGPoint(x: width + depth, y: 0),
                               CGPoint(x: width + depth, y: height - depth), CGPoint(x: width, y: height)])
                path.closeSubpath()
            }
            context.fill(top, with: .color(palette.ink.opacity(0.7)))
            context.fill(side, with: .color(palette.ink.opacity(0.45)))
        }.frame(height: 15).accessibilityHidden(true)
    }
}
