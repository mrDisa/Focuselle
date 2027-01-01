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

    @discardableResult
    func link(_ item: Pastime, to goalID: String?, replacing oldGoalID: String?, workspace: UUID) -> Bool {
        guard workspace == proWorkspaceGeneration, !dayError,
              pastimes.filter({ $0.id == item.id }) == [item],
              goalID.map({ id in goals.contains { $0.id == id } }) ?? true,
              let next = day.assigningGoal(to: item.id, goalID: goalID, replacing: oldGoalID) else { return false }
        return commitCalendarEdit(next, workspace: workspace)
    }

    @discardableResult
    func setHabitMembership(_ id: String, enabled: Bool, workspace: UUID) -> Bool {
        guard workspace == proWorkspaceGeneration, !dayError,
              !enabled || pastimes.contains(where: { $0.id == id }) else { return false }
        if (day.habitIDs?.contains(id) ?? false) == enabled { return true }
        var next = day
        next.setHabit(id, enabled: enabled)
        return commitCalendarEdit(next, workspace: workspace)
    }

    @discardableResult
    func setTodayHabitMark(_ id: String, checked: Bool, displayedDay: String,
                           workspace: UUID, now: Date = .now) -> Bool {
        guard workspace == proWorkspaceGeneration, !dayError,
              let next = day.settingTodayHabitMark(id, checked: checked, displayedDay: displayedDay, now: now)
        else { return false }
        return commitCalendarEdit(next, workspace: workspace)
    }

    /// Today may toggle only an elapsed, still-current occurrence. The review
    /// transaction rechecks the full snapshot, history, focus links and workspace.
    @discardableResult
    func setTodaySkipped(_ plan: ActivityPlan, skipped: Bool, workspace: UUID, now: Date = .now) -> Bool {
        guard plan.day == LocalDay.string(now), day.reviewable(plan,now:now),
              skipped ? plan.isOpen : plan.review?.outcome == .skipped else { return false }
        let change = ReviewChange(plan: plan, outcome: skipped ? .skipped : nil, minutes: nil)
        return reviewActivities([change], workspace: workspace, now: now)
    }

    @discardableResult
    func setShelfPreference(_ item: Pastime, favorite: Bool? = nil, hidden: Bool? = nil, workspace: UUID) -> Bool {
        guard workspace == proWorkspaceGeneration, !dayError,
              pastimes.filter({ $0.id == item.id }) == [item] else { return false }
        var next = day
        if let favorite {
            if favorite { next.favorites.insert(item.id) } else { next.favorites.remove(item.id) }
        }
        if let hidden {
            if hidden { next.hidden.insert(item.id) } else { next.hidden.remove(item.id) }
        }
        return commitCalendarEdit(next, workspace: workspace)
    }

    @discardableResult
    func removeShelfItem(_ item: Pastime, workspace: UUID) -> Bool {
        guard workspace == proWorkspaceGeneration, !dayError,
              let next = day.removingCatalogItem(item) else { return false }
        return commitCalendarEdit(next, workspace: workspace)
    }

    private func activityLaunchDraft(_ item:Pastime,from plan:ActivityPlan?,until:Int?,now:Date)
    -> (item:Pastime,aligned:Bool)? {
        guard !dayError,!hasOpenInterval,day.active==nil else{return nil}
        let currentItems = pastimes.filter { $0.id == item.id }
        // A planned item's embedded data remains valid after removal from
        // the shelf. An unplanned start, however, requires the current item
        // the user actually saw, not a stale/deleted custom draft.
        guard plan != nil || currentItems == [item] else { return nil }
        var playable=currentItems.first ?? item
        let agenda=DayAgenda(day,date:now,now:now)
        if let plan {
            guard let live=agenda.pending.first(where:{$0.id==plan.id}),live==plan,
                  playable.id==live.item.id else{return nil}
            playable.minutes=live.item.minutes
        }
        var aligned=false
        if let plan,let due=agenda.current,due.id==plan.id,let start=due.startMinute {
            let end=min(agenda.end,start+due.item.minutes)
            // Do not silently use the old slot if it was changed while a sheet
            // was open. A menu action without a supplied end uses the live end.
            guard (until==nil || until==end),end>agenda.start else{return nil}
            playable.minutes=end-agenda.start
            aligned=true
        } else if until != nil {return nil}
        guard day.canBeginTodayChoice(playable,now:now,planID:plan?.id,alignToMinute:aligned) else{return nil}
        return (playable,aligned)
    }

    func canLaunch(_ item:Pastime,from plan:ActivityPlan?=nil,now:Date = .now)->Bool {
        activityLaunchDraft(item,from:plan,until:nil,now:now) != nil
    }

    func launch(_ item: Pastime, from plan: ActivityPlan? = nil, until: Int? = nil) {
        let now=Date()
        guard let draft=activityLaunchDraft(item,from:plan,until:until,now:now) else {
            activityLaunchNotice = .init(key:dayError ? "failed" :
                (hasOpenInterval || day.active != nil ? "desktopTodayActivityBusy":"activityLaunchUnavailable"))
            return
        }
        if beginActivity(draft.item,now:now,goalID:goal(for:draft.item)?.id,
                         planID:plan?.id,alignToMinute:draft.aligned) {
            activityLaunchNotice=nil
            lastActivityResult=nil
            screen = .home
        } else if activityLaunchNotice?.key != "failed" {
            activityLaunchNotice = .init(key:"activityLaunchUnavailable")
        }
    }

    func addToPlanner(_ item: Pastime) {
        guard !dayError else { return }
        let existing = day.plans(on: plannerDate).first { $0.item.id == item.id && $0.isOpen }
        let plan = existing ?? ActivityPlan(item: item, day: LocalDay.string(plannerDate), startMinute: nil)
        guard existing != nil || saveCalendarPlan(plan,workspace:proWorkspaceGeneration) else { return }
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
        palette.isClassic ? palette.ink : palette.accent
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
            .foregroundStyle(plain ? palette.secondary : palette.style == .midnight ? palette.buttonInk : color)
            .frame(width: plain ? 24 : size, height: size)
            .background {
                if !palette.isClassic {
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(palette.style == .midnight ? color : color.opacity(0.12))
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

// A plan-only indicator. Wall-clock time lives in the date header, not a
// progress bar: the passing of a day is not an accomplishment.
private struct TodayIndicator: View {
    let palette: FocusPalette
    let label: String
    let heading: String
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
                    ThemeProgressBar(value: fraction, palette: palette, height: 4)
                        .frame(width: 42)
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(palette.ink.opacity(0.06), in: Capsule())
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Label(heading, systemImage: "checklist")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.secondary)
                        Spacer(minLength: 4)
                        Text(label).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.secondary)
                            .lineLimit(1)
                        Text(value).font(.system(size: 15, weight: .semibold))
                            .monospacedDigit().foregroundStyle(palette.ink)
                            .fixedSize()
                    }
                    ThemeProgressBar(value: fraction, palette: palette, height: 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value)
        .accessibilityIdentifier("today.planProgress")
        .help(label + " · " + value)
    }
}

/// A compact slice of the same contribution calendar shown in Profile.
/// Its cells represent recorded visits/goal work, never fabricated progress.
private struct TodayContributions: View, Equatable {
    let state: AppState
    let visits: Set<String>
    let plans: [DailyGoalPlan]
    let dayID: String
    let now: Date
    let language: String
    let palette: FocusPalette
    @DayState private var selectedID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let size: CGFloat = 17
    private let gap: CGFloat = 4
    private var ru: Bool { language == "ru" }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.visits == rhs.visits && lhs.plans == rhs.plans && lhs.dayID == rhs.dayID &&
        lhs.language == rhs.language && lhs.palette.dark == rhs.palette.dark && lhs.palette.style == rhs.palette.style
    }

    var body: some View {
        let calendar = ProfileActivityCalendar(visits: visits, plans: plans, now: now)
        let weeks = Array(calendar.weeks.suffix(10))
        let days = weeks.flatMap { $0.compactMap { $0 } }
        let selected = days.first { $0.id == selectedID } ?? days.last
        let active = days.filter { $0.strength > 0 }.count
        let complete = days.filter { $0.strength == 3 }.count
        VStack(alignment: .leading, spacing: 9) {
            Button {
                if let selectedID, let selected = days.first(where: { $0.id == selectedID }) {
                    state.selectReportRange(start: selected.date, end: selected.date)
                } else if let first = days.first, let last = days.last {
                    state.selectReportRange(start: first.date, end: last.date)
                }
                state.progressSection = .goals
                state.highlightedGoalID = nil
                state.screen = .activity
            } label: {
                HStack {
                    Text(ru ? "Активность" : "Contributions").font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(ru ? "Открыть прогресс" : "Open progress")
                .accessibilityIdentifier("today.contributions.open")
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(active)").font(.system(size: 23, weight: .semibold)).monospacedDigit()
                Text(ru ? "активных дней" : "active days").font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
                Spacer(minLength: 0)
                Text(ru ? "10 нед." : "10 weeks").font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            HStack(alignment: .top, spacing: 7) {
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(0..<7) { row in
                        Text(row == 0 ? state.text("profileMon") : row == 2 ? state.text("profileWed") : row == 4 ? state.text("profileFri") : "")
                            .font(.system(size: 9)).foregroundStyle(palette.secondary)
                            .frame(height: size)
                    }
                }.frame(width: 23, alignment: .leading).accessibilityHidden(true)
                HStack(spacing: gap) {
                    ForEach(weeks.indices, id: \.self) { week in
                        VStack(spacing: gap) {
                            ForEach(0..<7) { row in
                                if let day = weeks[week][row] {
                                    Button {
                                        withAnimation(reduceMotion ? nil : .focuselle(0.15)) { selectedID = day.id }
                                    } label: {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(tone(day.strength))
                                            .overlay {
                                                if day.id == selected?.id {
                                                    RoundedRectangle(cornerRadius: 3).strokeBorder(palette.secondary, lineWidth: 1.5)
                                                }
                                            }.frame(width: size, height: size)
                                    }.buttonStyle(.plain)
                                     .help(detail(day)).accessibilityLabel(detail(day))
                                     .accessibilityAddTraits(day.id == selected?.id ? .isSelected : [])
                                     .accessibilityIdentifier("today.contributions.day." + day.id)
                                } else {
                                    Color.clear.frame(width: size, height: size).accessibilityHidden(true)
                                }
                            }
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .center)
            HStack(spacing: 4) {
                Text(ru ? "Нет" : "None")
                ForEach(0..<4) { level in
                    RoundedRectangle(cornerRadius: 2).fill(tone(level)).frame(width: 10, height: 10)
                        .help(state.text(levelKey(level))).accessibilityLabel(state.text(levelKey(level)))
                }
                Text(ru ? "Все цели" : "All goals")
                Spacer(minLength: 0)
                Text(ru ? "\(complete) дн." : "\(complete) days")
                    .monospacedDigit()
            }.font(.system(size: 10)).foregroundStyle(palette.secondary)
            Divider().overlay(palette.border)
            if let selected {
                Text(detail(selected)).font(.system(size: 11)).foregroundStyle(palette.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8).help(detail(selected))
            }
        }.foregroundStyle(palette.ink)
    }

    private func tone(_ level: Int) -> Color {
        if palette.style == .midnight { return palette.midnightContribution(level == 3 ? 4 : level) }
        switch level {
        case 1: return palette.chartTone(palette.dark ? 0.30 : 0.27)
        case 2: return palette.chartTone(0.61)
        case 3: return palette.chartInk
        default: return palette.ink.opacity(palette.dark ? 0.09 : 0.08)
        }
    }

    private func levelKey(_ level: Int) -> String {
        switch level {
        case 1: return "profileActivityRecorded"
        case 2: return "profileSomeGoals"
        case 3: return "profileAllGoals"
        default: return "profileNoRecord"
        }
    }

    private func detail(_ day: ProfileActivityCalendar.Day) -> String {
        let date = day.date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))
        if day.planned > 0 { return date + " · " + (ru ? "Цели" : "Goals") + " \(day.completed)/\(day.planned)" }
        return date + " · " + state.text(levelKey(day.strength))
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
        .focuselleSheet(isPresented: $choosing,width:440,height:540,confirmOnBackdrop:false) { HabitPicker(state: state, palette: palette) }
        .focuselleSheet(isPresented: $creatingGoal) { GoalEditorView(state: state, goal: PersonalGoal(title: "")) }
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
                    ThemeProgressBar(value:score,palette:palette)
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
        let today = LocalDay.string(now)
        let workspace = state.proWorkspaceGeneration
        let checked = days.contains(today)
        let recorded = checked && state.day.hasHabitRecord(item.id, on: now)
        let title = state.title(item)
        let action = state.text(recorded ? "dayDone" : checked ? "desktopHabitUndo" : "desktopHabitCheck")
        let week = state.text("desktopHabitWeek") + " · \(keys.filter(days.contains).count)/7"
        return HStack(spacing: 8) {
            Button {
                if !state.setTodayHabitMark(item.id, checked: !checked, displayedDay: today, workspace: workspace),
                   workspace == state.proWorkspaceGeneration {
                    state.activityLaunchNotice = .init(key: "editSnapshotChanged")
                }
            } label: {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19)).foregroundStyle(checked ? palette.accentLabel : palette.secondary)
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
                    guard workspace == state.proWorkspaceGeneration else { return }
                    state.launch(item, from: plan, until: end)
                }.disabled(duration <= 0 || !state.canLaunch(item, from: plan))
                Button(state.text("desktopHabitRemove")) {
                    if !state.setHabitMembership(item.id, enabled: false, workspace: workspace),
                       workspace == state.proWorkspaceGeneration { state.activityLaunchNotice = .init(key: "editSnapshotChanged") }
                }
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
    @FocuselleDismiss private var dismiss
    @DayState private var query = ""
    @DayState private var creating = false
    @DayState private var issue = false
    @DayState private var openedWorkspace: UUID
    init(state: AppState, palette: FocusPalette) {
        self.state = state; self.palette = palette
        _openedWorkspace = DayState(initialValue: state.proWorkspaceGeneration)
    }

    var body: some View {
        let selected = Set(state.day.habitIDs ?? [])
        let options = state.pastimes.filter {
            (!state.day.hidden.contains($0.id) || selected.contains($0.id)) &&
            (query.isEmpty || state.title($0).localizedStandardContains(query))
        }
        VStack(alignment:.leading,spacing:16) {
            WorkspaceModalHeader(title:state.text("desktopHabits"),closeLabel:state.text("cancel"),palette:palette,close:dismiss)
            Text(state.text("desktopHabitNote")).font(.system(size:13)).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            WorkspaceSearchField(title:state.text("search"),query:$query,palette:palette)
            ScrollView {
                LazyVStack(spacing:4) {
                    if options.isEmpty {
                        Text(state.text("desktopTodayNoActivity")).font(.callout).foregroundStyle(palette.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(10)
                    }
                    ForEach(options) { item in
                        WorkspaceSelectionRow(selected:selected.contains(item.id),palette:palette,action:{
                            issue = !state.setHabitMembership(item.id,enabled:!selected.contains(item.id),workspace:openedWorkspace)
                        }) {
                            ActivityIcon(item:item,palette:palette,size:28)
                            Text(state.title(item)).font(.system(size:14,weight:.medium)).foregroundStyle(palette.ink).lineLimit(2)
                            Spacer(minLength:4)
                            Text(state.minutes(item.minutes)).font(.system(size:12)).monospacedDigit().foregroundStyle(palette.secondary)
                        }.disabled(state.dayError || openedWorkspace != state.proWorkspaceGeneration)
                    }
                }
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(height: min(250,max(80,CGFloat(options.count)*46)))
            if issue || openedWorkspace != state.proWorkspaceGeneration {
                Text(state.text("editSnapshotChanged")).font(.callout).foregroundStyle(palette.secondary)
            }
            HStack {
                Button {creating=true} label:{Label(state.text("desktopCatalogNew"),systemImage:"plus")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette)).disabled(state.dayError || openedWorkspace != state.proWorkspaceGeneration)
                Spacer()
                Button(state.text("doneAction")) {dismiss()}.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(minWidth:300,idealWidth:440,maxWidth:440).tint(palette.accent)
        .focuselleSheet(isPresented: $creating) {
            PastimeEditor(state: state, draft: Pastime(id: UUID().uuidString, category: "work", minutes: 15,
                                                       energy: 1, resource: "none")) { item in
                issue = !state.setHabitMembership(item.id, enabled: true, workspace: openedWorkspace)
                query = ""
            }
        }
        .onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
    }
}

private struct MorningGoal: View {
    let state: AppState
    let goal: PersonalGoal
    let palette: FocusPalette

    var body: some View {
        Label(state.text("todayMainGoal") + " · " + goal.title, systemImage: "target")
            .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(goal.title)
    }
}

private struct MorningStrip: View {
    let state: AppState
    let overview: TodayOverview
    let palette: FocusPalette
    @DayState private var expanded = false

    private func interval(_ gap: Range<Int>) -> String {
        plannedTime(gap.lowerBound) + "–" + plannedTime(gap.upperBound)
    }

    @ViewBuilder private var details: some View {
        Label(state.text("desktopMVPPlannedTime") + " · " + state.actualActivityTime(Double(overview.plannedMinutes * 60)),
              systemImage: "calendar").fixedSize()
        if let goal = overview.goal {
            MorningGoal(state: state, goal: goal, palette: palette)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { details }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { details }
            }
            if overview.openings.isEmpty {
                Label(state.text("todayNoGaps"), systemImage: "clock")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Label(state.text("todayFreeTime"), systemImage: "clock")
                        slots(limit: 3)
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) {
                        Label(state.text("todayFreeTime"), systemImage: "clock")
                        slots(limit: 1)
                    }
                }
            }
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
    }

    private func slots(limit: Int) -> some View {
        let gaps = overview.openings
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(gaps.prefix(limit), id: \.lowerBound) { chip($0) }
                if gaps.count > limit {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            if !expanded { Text("+\(gaps.count - limit)") }
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        }.frame(minWidth: 30, minHeight: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(state.text("todayFreeTime"))
                    .accessibilityIdentifier("today.openings")
                }
            }
            if expanded {
                ForEach(gaps.dropFirst(limit), id: \.lowerBound) { chip($0) }
            }
        }
    }

    private func chip(_ gap: Range<Int>) -> some View {
        Text(interval(gap)).monospacedDigit().foregroundStyle(palette.ink)
            .padding(.horizontal, 9).frame(height: 24)
            .background(palette.ink.opacity(0.06), in: Capsule())
    }
}

struct TodayView: View {
    @ObservedObject var state: AppState
    let wide: Bool
    let contentHeight: CGFloat
    @DayState private var showingRecords = false
    @DayState private var selectedPlan: String?
    @DayState private var showPastPlans=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @DayState private var showsActivityPicker = false
    @DayState private var loggingUnplanned = false
    @DayState private var moving: ActivityPlan?
    @DayState private var recording: ActivityPlan?
    @DayState private var activityToDiscard:String?
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: .now), by: 30)) { tick in
            let now = Date()
            let agenda = DayAgenda(state.day, date: now, now: now)
            let busy = state.day.active != nil || state.hasOpenInterval
            let calendar = Calendar.current
            let today = LocalDay.string(now)
            let records = state.day.history.filter { calendar.isDate($0.start, inSameDayAs: now) }
            let focus = state.focusTimelineSessions.reduce(0.0) { $0 + ($1.localDay == today ? $1.focusSeconds : 0) }
            let choice = busy ? nil : agenda.suggested
            let assumed=state.day.assumedCompletions(on:now,now:now)
            let assumedIDs=Set(assumed.map(\.id))
            let later = agenda.flexible.filter { $0.id != choice?.id && !assumedIDs.contains($0.id) }
            let skipped = agenda.plans.filter { $0.review?.outcome == .skipped && state.day.reviewable($0,now:now) }
            let past = (assumed + skipped).sorted{($0.startMinute ?? 1440,$0.id)<($1.startMinute ?? 1440,$1.id)}
            let showTimed = !past.isEmpty || !agenda.upcoming.isEmpty || (busy && agenda.current != nil)
            VStack(alignment: .leading, spacing: 24) {
                todayHeader(now, showPlan: !agenda.plans.isEmpty || busy)
                let overview = TodayOverview(agenda: agenda, goals: state.goals,
                                             activeID: state.currentGoalID, assignments: state.day.goalAssignments ?? [:])
                let schedulePanel = VStack(alignment: .leading, spacing: 14) {
                    nextAction(agenda, choice: choice, mainGoal: overview.goal)
                    if !busy && (agenda.current != nil || !agenda.upcoming.isEmpty || !later.isEmpty || choice != nil) {
                        MorningStrip(state: state, overview: overview, palette: palette)
                    } else if !busy, let goal = overview.goal {
                        MorningGoal(state: state, goal: goal, palette: palette)
                    }
                    if wide && !agenda.plans.isEmpty {
                        Spacer(minLength: 0)
                        dayIndicator(agenda, now: now)
                    }
                }
                if wide {
                    HStack(alignment: .top, spacing: 14) {
                        schedulePanel.padding(20)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .workspacePanel(palette, radius: 20)
                        TodayContributions(state: state, visits: state.profileVisitDays, plans: state.dailyGoalPlans,
                            dayID: today, now: now, language: state.language, palette: palette)
                            .equatable().id(state.proWorkspaceGeneration)
                            .padding(16).frame(width: 286)
                            .frame(maxHeight: .infinity, alignment: .topLeading)
                            .workspacePanel(palette, radius: 20)
                    }.fixedSize(horizontal: false, vertical: true)
                } else {
                    schedulePanel.padding(16).workspacePanel(palette, radius: 20)
                }
                if let entry = state.lastActivityResult, !busy { activityReceipt(entry) }
                if state.hasPro && !busy {
                    ProTimeTodayCard(state:state,palette:palette,now:now)
                }
                if (!wide && !agenda.plans.isEmpty) || agenda.remaining < 0 || focus > 0 || !records.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        summaryLine(agenda, records: records, focus: focus, now: now)
                        if showingRecords && !records.isEmpty {
                            TodayRecords(state: state, records: records, now: now)
                        }
                    }
                }
                TodayGoalsAndHabits(state: state, palette: palette, now: now, agenda: agenda, wide: wide)
                let layout = wide && showTimed && !later.isEmpty
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                layout {
                    if showTimed {
                        VStack(alignment: .leading, spacing: 20) {
                            queueGroup(agenda.upcoming, "desktopPlannerTimed")
                            if busy, let current = agenda.current { queueGroup([current], "dayDue") }
                            if !past.isEmpty {
                                pastPlanGroup(past, counted: assumed.count)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    queueGroup(later, "desktopPlannerNoTime")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: state.proWorkspaceGeneration) { _, _ in showPastPlans = false; selectedPlan = nil }
        .focuselleSheet(item: $moving) { plan in
            ActivityPlanEditor(state: state, date: LocalDay.date(plan.day) ?? .now, existing: plan, moving: true)
        }
        .focuselleSheet(isPresented: $showsActivityPicker,confirmOnBackdrop:false) {
            TodayActivityPicker(state: state, listHeight: max(172, min(188, contentHeight - 200)))
        }
        .focuselleSheet(isPresented: $loggingUnplanned,width:400,height:460,confirmOnBackdrop:false) { PlanLogEditor(state: state, plan: nil) }
        .focuselleSheet(item: $recording,width:400,height:460,confirmOnBackdrop:false) { PlanLogEditor(state: state, plan: $0) }
        .alert(state.text("desktopMVPDiscardTitle"),isPresented:Binding(
            get:{activityToDiscard != nil},set:{if !$0 {activityToDiscard=nil}}),presenting:activityToDiscard) { id in
            Button(state.text("desktopMVPDiscard"),role:.destructive) {
                state.discardActivity(expectedID:id)
                activityToDiscard=nil
            }
            Button(state.text("cancel"),role:.cancel){activityToDiscard=nil}
        } message:{_ in Text(state.text("desktopMVPDiscardDetail"))}
    }

    private func todayHeader(_ now: Date, showPlan: Bool) -> some View {
        let components = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        if wide {
                            Text(now.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide))).fixedSize()
                        }
                        Text(now.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.abbreviated))).fixedSize()
                        Text(now.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))).fixedSize()
                        Text(now.formatted(.dateTime.locale(state.locale).day().month(.twoDigits))).lineLimit(1)
                    }.foregroundStyle(palette.secondary)
                    Circle().fill(palette.secondary.opacity(0.65)).frame(width: 3, height: 3)
                        .accessibilityHidden(true)
                    Text(plannedTime(minute))
                        .fontWeight(.medium).monospacedDigit().foregroundStyle(palette.secondary)
                        .lineLimit(1).fixedSize()
                        .accessibilityIdentifier("today.localTime")
                }.font(.system(size: wide ? 13 : 12))
                    .accessibilityElement(children: .combine)
                Text(state.text("todayTitle")).font(.system(size: 34, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            Button {state.workspaceModal = .daySummary} label:{
                if wide {
                    Label(state.language=="ru" ? "Итоги дня":"Day summary",systemImage:"chart.bar.xaxis")
                } else {Image(systemName:"chart.bar.xaxis").font(.system(size:16))}
            }.buttonStyle(WorkspaceActionStyle(palette: palette, compact: !wide))
             .accessibilityLabel(state.language=="ru" ? "Итоги дня":"Day summary")
             .help(state.language=="ru" ? "Итоги дня":"Day summary")
             .disabled(state.dayError || !state.storageReady)
            Button { loggingUnplanned = true } label: {
                if wide {
                    Label(state.text("taskTimeEntry"), systemImage: "square.and.pencil")
                } else {
                    Image(systemName: "square.and.pencil").font(.system(size: 16))
                }
            }.buttonStyle(WorkspaceActionStyle(palette: palette, compact: !wide))
                .accessibilityLabel(state.text("offPlanLog")).help(state.text("offPlanLog"))
                .disabled(state.dayError)
            if showPlan {
                Button { state.openTodayPlan() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(state.text("desktopTodayEditPlan"), systemImage: "calendar").fixedSize()
                        Image(systemName: "calendar").font(.system(size: 16))
                    }
                }.buttonStyle(WorkspaceActionStyle(palette: palette, compact: !wide))
                    .accessibilityLabel(state.text("desktopTodayEditPlan")).help(state.text("desktopTodayEditPlan"))
            }
        }
    }

    private func nextAction(_ agenda: DayAgenda, choice: ActivityPlan?, mainGoal: PersonalGoal?) -> some View {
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
                    if let goal = state.goal(for: due.item), goal.id != mainGoal?.id { Text(goal.title).foregroundStyle(palette.secondary) }
                    let canStart = state.canLaunch(due.item, from: due)
                    if !canStart && !state.dayError {
                        Text(state.text("activityLaunchUnavailable")).font(.callout)
                            .foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { dueActions(due, end: end, start: agenda.start, canStart: canStart) }.fixedSize()
                        VStack(alignment: .leading) { dueActions(due, end: end, start: agenda.start, canStart: canStart) }
                    }
                } else {
                    let next = agenda.upcoming.first
                    let until = min(next?.startMinute ?? agenda.end, agenda.end)
                    let assumedIDs=Set(state.day.assumedCompletions(on:.now,now:.now).map(\.id))
                    let complete = !agenda.plans.isEmpty && agenda.pending.allSatisfy{assumedIDs.contains($0.id)}
                    if let next, let minute = next.startMinute {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(state.text("nextUp") + " · " + plannedTime(minute) + "–" + plannedTime(minute + next.item.minutes),
                                  systemImage: "clock")
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(palette.secondary)
                            Text(state.title(next.item)).font(.system(size: wide ? 28 : 23, weight: .semibold))
                                .lineLimit(2).help(state.title(next.item)).accessibilityAddTraits(.isHeader)
                        }
                    } else {
                        if agenda.freeNow > 0 {
                            Label(state.text("dayFreeUntil") + " " + plannedTime(until), systemImage: "clock")
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(palette.secondary)
                        }
                        let result = agenda.plans.allSatisfy{ $0.isDone || assumedIDs.contains($0.id) }
                            ? state.text("desktopMVPDayComplete") : state.text("todayNoOpenActivities")
                        Text(complete ? result : agenda.start >= agenda.end ? state.text("dayOver") :
                             state.actualActivityTime(Double(agenda.freeNow * 60)) + " " + state.text("dayFree"))
                            .font(.system(size: wide ? 34 : 26, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    }
                    if let choice { suggestedRow(choice, mainGoal: mainGoal) }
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

    private func suggestedRow(_ plan: ActivityPlan, mainGoal: PersonalGoal?) -> some View {
        let item = state.pastimes.first { $0.id == plan.item.id } ?? plan.item
        return HStack(spacing: 12) {
            ActivityIcon(item: item, palette: palette, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.title(item)).font(.system(size: 18, weight: .medium))
                Text([state.text("dayFits"), state.minutes(plan.item.minutes), state.goal(for: item).flatMap { $0.id == mainGoal?.id ? nil : $0.title }]
                    .compactMap { $0 }.joined(separator: " · ")).foregroundStyle(palette.secondary)
            }
            Button { moving = plan } label: {
                Image(systemName: "calendar.badge.clock").font(.system(size: 16)).frame(width: 32, height: 32)
            }.buttonStyle(WorkspaceRowStyle(palette: palette))
                .accessibilityLabel(state.text("desktopCatalogSchedule") + " · " + state.title(item))
                .accessibilityIdentifier("today.suggested.schedule")
                .help(state.text("desktopCatalogSchedule")).disabled(state.dayError)
        }
    }

    @ViewBuilder private func freeActions(_ agenda: DayAgenda, _ choice: ActivityPlan?) -> some View {
        let early = choice == nil ? agenda.upcoming.first.flatMap { plan in
            plan.item.minutes <= agenda.freeNow && state.canLaunch(plan.item, from: plan) ? plan : nil
        } : nil
        if let choice {
            primaryAction("activityStartAction", symbol: "play.fill") { state.launch(choice.item, from: choice) }
                .disabled(!state.canLaunch(choice.item, from: choice))
            Button(state.text("desktopMVPLog")) { recording = choice }.buttonStyle(WorkspaceActionStyle(palette: palette))
        } else if let early {
            primaryAction("desktopCatalogStart", symbol: "play.fill") { state.launch(early.item, from: early) }
                .accessibilityIdentifier("today.startNext")
        } else if agenda.plans.isEmpty {
            primaryAction("desktopTodayMakePlan", symbol: "calendar") { state.openTodayPlan() }.disabled(state.dayError)
        }
        if agenda.freeNow > 0 {
            Button(state.text(agenda.plans.isEmpty ? "emptyChooseActivity" : "desktopHistorySpontaneous")) { showsActivityPicker = true }
                .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: choice == nil && early == nil && !agenda.plans.isEmpty)).disabled(state.dayError)
        }
        if agenda.plans.isEmpty || agenda.pending.isEmpty {
            Button(state.text("desktopMVPGoFocus")) { state.screen = .focus }
                .buttonStyle(WorkspaceActionStyle(palette: palette))
        }
    }

    @ViewBuilder private func dueActions(_ plan: ActivityPlan, end: Int, start: Int, canStart: Bool) -> some View {
        if end > start {
            Button {
                state.launch(plan.item, from: plan, until: end)
            } label: {
                Label(state.text("dayStartUntil") + " " + plannedTime(end), systemImage: "play.fill")
            }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, minimumHeight: 40))
                .disabled(!canStart).help(canStart ? "" : state.text("activityLaunchUnavailable"))
        }
        Button(state.text("desktopMVPLog")) { recording = plan }.buttonStyle(WorkspaceActionStyle(palette: palette))
        Button(state.text("desktopJourneyMove")) { moving = plan }.buttonStyle(WorkspaceActionStyle(palette: palette))
    }

    private func activityReceipt(_ entry: DayEntry) -> some View {
        let goal = state.goals.first { $0.id == entry.goalID }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18))
                    .foregroundStyle(palette.accentLabel).accessibilityHidden(true)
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

    /// One disclosure for the whole archive. Each elapsed activity remains
    /// in place when marked as an exception; no second accordion or action bar.
    private func pastPlanGroup(_ plans:[ActivityPlan],counted:Int) -> some View {
        let ru=state.language=="ru"
        return VStack(alignment:.leading,spacing:0) {
            Button {
                withAnimation(reduceMotion ? nil : .focuselle(0.18)){showPastPlans.toggle()}
            } label:{
                HStack(spacing:8) {
                    Text(ru ? "Прошедшие занятия":"Past activities")
                        .font(.system(size:14,weight:.medium)).lineLimit(1)
                    Spacer(minLength:4)
                    Text("\(counted)/\(plans.count)").font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundStyle(palette.secondary)
                        .accessibilityLabel(ru ? "\(counted) из \(plans.count) по плану":"\(counted) of \(plans.count) as planned")
                    Image(systemName:showPastPlans ? "chevron.up":"chevron.down")
                        .font(.system(size:11,weight:.medium)).foregroundStyle(palette.secondary)
                }.padding(.horizontal,12).frame(minHeight:40).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityIdentifier("today.assumed.expand")
            if showPastPlans {
                Divider().overlay(palette.border).padding(.horizontal,12)
                VStack(spacing:0) {
                    ForEach(plans){ plan in
                        pastPlanRow(plan)
                        if plan.id != plans.last?.id { Divider().overlay(palette.border).padding(.leading,44) }
                    }
                }.padding(.horizontal,4).padding(.bottom,4)
                    .transition(.opacity.combined(with:.offset(y:-4)))
            }
        }.workspacePanel(palette,radius:12)
    }

    private func pastPlanRow(_ plan:ActivityPlan)->some View {
        let ru=state.language=="ru"
        let missed=plan.review?.outcome == .skipped
        let workspace=state.proWorkspaceGeneration
        let item=state.pastimes.first{$0.id==plan.item.id} ?? plan.item
        let title=state.title(item)
        let toggleLabel=missed ? (ru ? "Восстановить отметку":"Mark as planned") : (ru ? "Не выполнено":"Mark not done")
        let canEdit = !missed && !state.dayError && state.storageReady
        return HStack(spacing:6) {
            Button {
                changeSkip(plan,skipped:!missed,workspace:workspace)
            } label:{
                Image(systemName:missed ? "circle" : "checkmark.circle.fill")
                    .font(.system(size:20,weight:.regular))
                    .foregroundStyle(missed ? palette.secondary : palette.accentLabel)
                    .frame(width:32,height:36).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette:palette))
                .accessibilityLabel(toggleLabel + " · " + title).help(toggleLabel)
                .accessibilityIdentifier(missed ? "today.queue.undoSkip":"today.queue.skip")
                .disabled(state.dayError || !state.storageReady)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                    .foregroundStyle(missed ? palette.secondary:palette.ink)
                Text([plan.startMinute.map(plannedTime),state.minutes(plan.item.minutes),missed ? (ru ? "Не выполнено":"Not done") : nil]
                    .compactMap{$0}.joined(separator:" · "))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
            HStack(spacing:2) {
                if state.canLaunch(plan.item,from:plan) {
                    pastAction("play.fill",label:state.text("desktopCatalogStart"),id:"today.queue.start") {state.launch(plan.item,from:plan)}
                }
                pastAction("square.and.pencil",label:state.text("desktopCatalogLog"),id:"today.queue.record") {recording=plan}
                    .disabled(!canEdit || !state.day.canRecordPlan(plan,now:.now)).opacity(canEdit ? 1:0.35)
                pastAction("calendar.badge.clock",label:state.text("desktopJourneyMove"),id:"today.queue.move") {moving=plan}
                    .disabled(!canEdit).opacity(canEdit ? 1:0.35)
            }.fixedSize(horizontal:true,vertical:false)
        }.padding(.vertical,6).padding(.horizontal,4).frame(minHeight:48)
    }

    private func pastAction(_ symbol:String,label:String,id:String,action:@escaping()->Void)->some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:14,weight:.medium))
                .foregroundStyle(palette.secondary).frame(width:32,height:34).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette:palette)).help(label).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    @ViewBuilder private func queueGroup(_ plans: [ActivityPlan], _ title: String) -> some View {
        if !plans.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !title.isEmpty {Text(state.text(title)).font(.system(size:18,weight:.semibold)).accessibilityAddTraits(.isHeader)}
                ForEach(plans) { plan in
                    queueRow(plan)
                    if plan.id != plans.last?.id { Divider() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func queueRow(_ plan: ActivityPlan) -> some View {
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
            .accessibilityIdentifier("today.queue." + plan.id)
        if expanded {
            ViewThatFits(in: .horizontal) {
                HStack { queueActions(plan); scheduleActions(plan) }.fixedSize()
                VStack(alignment: .leading, spacing: 8) {
                    HStack { queueActions(plan) }
                    HStack { scheduleActions(plan) }
                }
            }.padding(.bottom, 8)
        }
    }

    @ViewBuilder private func queueActions(_ plan: ActivityPlan) -> some View {
        if state.canLaunch(plan.item, from: plan) {
            Button(state.text("desktopCatalogStart")) { state.launch(plan.item, from: plan) }
                .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
        }
        Button(state.text("desktopCatalogLog")) { recording = plan }
            .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32)).help(state.text("desktopMVPLog"))
    }

    @ViewBuilder private func scheduleActions(_ plan: ActivityPlan) -> some View {
        let now = Date()
        let workspace = state.proWorkspaceGeneration
        Button(state.text(plan.startMinute == nil ? "desktopCatalogSchedule" : "desktopJourneyMove")) { moving = plan }
            .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
            .accessibilityIdentifier("today.queue.move")
        if plan.elapsed(at: now), state.day.canRecordPlan(plan, now: now) {
            Button(state.text("todaySkipActivity")) { changeSkip(plan, skipped: true, workspace: workspace) }
                .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                .accessibilityIdentifier("today.queue.skip")
                .disabled(state.dayError || !state.storageReady)
        }
    }

    private func changeSkip(_ plan: ActivityPlan, skipped: Bool, workspace: UUID) {
        withAnimation(reduceMotion ? nil : .focuselle(0.18)) {
            guard state.setTodaySkipped(plan, skipped: skipped, workspace: workspace) else {
                if workspace == state.proWorkspaceGeneration { state.activityLaunchNotice = .init(key: "editSnapshotChanged") }
                return
            }
            selectedPlan = nil
            showPastPlans = true
        }
    }

    private func dayIndicator(_ agenda: DayAgenda, now: Date) -> some View {
        let count = agenda.plans.count
        let confirmed = agenda.plans.filter(\.isDone).count
        let assumed = state.day.assumedCompletions(on:now,now:now).count
        let done = confirmed+assumed
        return TodayIndicator(palette: palette,
                              label: assumed > 0 ? (state.language=="ru" ? "По плану" : "As planned") : state.text("dayDone"),
                              heading: state.language == "ru" ? "План дня" : "Daily plan",
                              value: "\(done)/\(count)",
                              fraction: count > 0 ? Double(done) / Double(count) : 0,
                              compact: !wide)
    }

    private func summaryLine(_ agenda: DayAgenda, records: [DayEntry], focus: Double, now: Date) -> some View {
        let items = Group {
            if !wide && !agenda.plans.isEmpty {
                HStack(spacing: 8) {
                    dayIndicator(agenda, now: now)
                    Text(state.day.assumedCompletions(on:now,now:now).isEmpty ? state.text("dayDone") : (state.language=="ru" ? "По плану":"As planned")).accessibilityHidden(true)
                }
            }
            if !records.isEmpty {
                Button { showingRecords.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(state.text("todayRecordsLabel") + " · \(records.count)")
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
        let subject=state.intervalSubject
        return VStack(alignment: .leading, spacing: 12) {
            activityHeading(subject, status: state.intervalStatus)
            Text(state.digits).font(.system(size: 44, weight: .medium)).monospacedDigit()
            TimerTransport(state: state)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func activeActivity(_ entry: DayEntry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let countdown = ActivityCountdown(end:entry.end,now:tick.date)
                let remaining = countdown.seconds
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        ActivityIcon(item: entry.item, palette: palette, size: 44)
                        activityHeading(state.title(entry.item), status: countdown.statusKey)
                    }
                    if let goal = state.goals.first(where: { $0.id == entry.goalID }) {
                        Text(state.text("focusGoal") + " · " + goal.title).font(.callout).foregroundStyle(palette.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(countdown.digits)
                            .font(.system(size: 48, weight: .medium)).monospacedDigit()
                            .accessibilityLabel(state.text("timerRemaining"))
                            .accessibilityValue(Text(Duration.seconds(remaining).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(state.locale))))
                        if !countdown.timeUp {
                            Text(state.text("timerRemaining")).font(.system(size: 13)).foregroundStyle(palette.secondary)
                        }
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { activeActions(entry) }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { activeActions(entry) }
            }
            Text(state.text("activityFinishHint")).font(.system(size: 13)).foregroundStyle(palette.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func activeActions(_ entry: DayEntry) -> some View {
        primaryAction("activityFinishAction", symbol: "checkmark") { state.finishActivity(expectedID: entry.id) }
            .disabled(state.dayError)
        Button(state.text("desktopMVPDiscard")) { activityToDiscard = entry.id }
            .buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(state.dayError)
    }

    private func activityHeading(_ title: String, status: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(state.text(status), systemImage: status == "activityStored" ? "checkmark.circle" : "clock")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.accentLabel)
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

struct PlannerCalendar: View {
    @ObservedObject var state: AppState
    let selected: Date
    let palette: FocusPalette
    let onSelect: (Date) -> Void
    let earliestDate: Date?
    @DayState private var displayed: Date
    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = state.locale
        return calendar
    }

    init(state: AppState, selected: Date, palette: FocusPalette, earliestDate: Date? = nil, onSelect: @escaping (Date) -> Void) {
        self.state = state
        self.selected = selected
        self.palette = palette
        self.onSelect = onSelect
        self.earliestDate = earliestDate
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
                        let allowed = earliestDate.map { day >= calendar.startOfDay(for: $0) } ?? true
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
                            .disabled(!allowed).opacity(allowed ? 1 : 0.4)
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
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    @DayState private var query = ""
    @DayState private var failed = false
    @DayState private var openedWorkspace:UUID
    init(state:AppState,day:String,range:Range<Int>,listHeight:CGFloat,onSave:@escaping(String)->Void) {
        self.state=state;self.day=day;self.range=range;self.listHeight=listHeight;self.onSave=onSave
        _openedWorkspace=DayState(initialValue:state.proWorkspaceGeneration)
    }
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
            WorkspaceModalHeader(title:state.text("dayFill"),closeLabel:state.text("cancel"),palette:palette,close:dismiss)
            Text(plannedTime(range.lowerBound) + " – " + plannedTime(range.upperBound) + " · " + state.minutes(range.count))
                .monospacedDigit().foregroundStyle(palette.secondary)
            WorkspaceSearchField(title:state.text("desktopCatalogSearch"),query:$query,palette:palette)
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
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(height: max(100, listHeight - 48))
            if failed { Text(state.text("daySlotChanged")).foregroundStyle(palette.secondary) }
            Button(state.text("cancel")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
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
            if state.saveCalendarPlan(assigned,replacing:agenda.flexible.first(where:{$0.id==plan.id}),workspace:openedWorkspace) { onSave(assigned.id) }
            else { failed = true }
        } label: {
            activityChoiceLabel(state, item: plan.item, palette: palette, indicator: "plus")
        }.buttonStyle(WorkspaceRowStyle(palette: palette)).disabled(state.dayError || failed || openedWorkspace != state.proWorkspaceGeneration)
    }
}

private struct CalendarRepeatFields: View {
    let state:AppState
    let palette:FocusPalette
    @Binding var count:Int
    @Binding var cadre:CalendarRecurrence.Cadence
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func local(_ ru:String,_ en:String)->String{state.language=="ru" ? ru:en}
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            HStack(spacing:8) {
                Text(local("Повтор","Repeat")).font(.system(size:14,weight:.medium))
                Spacer(minLength:4)
                ProChoiceMenu(title:local("Повтор","Repeat"),selection:Binding<CalendarRecurrence.Cadence?>(
                    get:{count>1 ? cadre:nil},set:{value in
                        if let value {cadre=value;count=max(count,2)} else {count=1}
                    }),options:[(nil,local("Без повтора","No repeat")),
                                (.daily,local("Каждый день","Every day")),
                                (.weekly,local("Раз в неделю","Every week"))],palette:palette)
                    .accessibilityIdentifier("calendar.repeat.cadence")
            }
            if count>1 {
                HStack(spacing:8) {
                    Text(local("Всего занятий","Total activities")).font(.caption).foregroundStyle(palette.secondary)
                    Spacer(minLength:4)
                    ProChoiceMenu(title:local("Количество занятий","Number of activities"),selection:$count,
                                  options:(2...12).map{($0,String($0))},palette:palette)
                        .accessibilityIdentifier("calendar.repeat.count")
                }
                Text(local("Занятые даты и дубли покажем перед добавлением.","Review conflicts and duplicates before adding."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.animation(reduceMotion ? nil:.focuselle(0.18),value:count>1)
    }
}

struct CalendarRepeatPreview:View {
    let state:AppState
    let palette:FocusPalette
    let pending:CalendarRecurrence.Pending
    let back:()->Void
    let apply:()->Void
    private var ru:Bool{state.language=="ru"}
    private func readableDate(_ key:String)->String {
        LocalDay.date(key)?.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.wide)) ?? key
    }
    private struct ResultRow:Identifiable {
        let day:String
        let skipped:Bool
        let detail:String
        var id:String {day}
    }
    private var rows:[ResultRow] {
        let added=pending.preview.added.map{plan in
            ResultRow(day:plan.day,skipped:false,detail:plan.startMinute.map{plannedTime($0)+"–"+plannedTime($0+plan.item.minutes)} ??
                      (ru ? "Без времени":"Unscheduled"))
        }
        let skipped=pending.preview.skipped.map{row in
            ResultRow(day:row.day,skipped:true,detail:row.duplicate ? (ru ? "Уже есть":"Already scheduled"):(ru ? "Занято":"Unavailable"))
        }
        return (added+skipped).sorted{$0.day<$1.day}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(ru ? "Проверка повтора":"Review repeat").font(.system(size:22,weight:.medium)).accessibilityAddTraits(.isHeader)
            Text(state.title(pending.base.item)).font(.callout.weight(.medium)).lineLimit(2)
            HStack(spacing:10) {
                Label((ru ? "Добавим: ":"Will add: ")+String(pending.preview.added.count),systemImage:"checkmark.circle")
                Spacer(minLength:0)
                if !pending.preview.skipped.isEmpty {
                    Label((ru ? "Пропустим: ":"Skip: ")+String(pending.preview.skipped.count),systemImage:"minus.circle")
                        .foregroundStyle(palette.secondary)
                }
            }.font(.caption.weight(.medium))
            ScrollView {
                VStack(alignment:.leading,spacing:6) {
                    ForEach(rows){row in
                        HStack(spacing:8) {
                            Image(systemName:row.skipped ? "minus.circle":"checkmark.circle")
                                .font(.system(size:15,weight:.medium))
                                .foregroundStyle(row.skipped ? palette.secondary:palette.ink)
                            Text(readableDate(row.day)).font(.system(size:13,weight:.medium)).lineLimit(1)
                            Spacer(minLength:4)
                            Text(row.detail).font(.caption).monospacedDigit().foregroundStyle(palette.secondary)
                        }.padding(.horizontal,9).frame(minHeight:33)
                            .background(palette.elevated,in:RoundedRectangle(cornerRadius:8))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(maxHeight:200).scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            HStack {
                Button(state.text("back"),action:back).buttonStyle(WorkspaceActionStyle(palette:palette))
                Spacer()
                Button(ru ? "Добавить":"Add",action:apply)
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                    .accessibilityIdentifier("calendar.repeat.apply")
            }
        }.foregroundStyle(palette.ink)
        .accessibilityIdentifier("calendar.repeat.preview")
    }
}

/// A short honest preview of the schedule rule when creating or editing a timed event.
private struct CalendarProtectionHint:View {
    @ObservedObject var state:AppState
    let category:String
    let palette:FocusPalette
    var body:some View {
        if state.hasPro,let settings=state.activity.proProtectionSettings,
           let mode=settings.calendarProtectionMode(for:category),
           !settings[mode].applications.subtracting(state.activity.ledger.excluded).isEmpty || !settings[mode].websites.isEmpty {
            let ru=state.language=="ru"
            let detail=state.activity.enabled ? "" : (ru ? " · включи учёт":" · enable tracking")
            Label((ru ? "Защита: ":"Protection: ") + mode.title(russian:ru) + detail,systemImage:"shield")
                .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct CalendarQuickEditor: View {
    @ObservedObject var state:AppState
    let date:Date
    let initialMinute:Int
    let untimed:Bool
    let palette:FocusPalette
    let onSave:(ActivityPlan)->Void
    @FocuselleDismiss private var dismiss
    @FocusState private var nameFocused:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @DayState private var title:String
    @DayState private var selectedID:String?
    @DayState private var newCategory="work"
    @DayState private var startText:String
    @DayState private var endText:String
    @DayState private var timeChanged=false
    @DayState private var failed=false
    @DayState private var saving=false
    @DayState private var untimedMinutes="25"
    @DayState private var openedWorkspace:UUID
    @DayState private var repeatCount=1
    @DayState private var repeatCadence=CalendarRecurrence.Cadence.weekly
    @DayState private var repeatPending:CalendarRecurrence.Pending?

    init(state:AppState,date:Date,initialMinute:Int,palette:FocusPalette,initialTitle:String="",untimed:Bool=false,onSave:@escaping(ActivityPlan)->Void) {
        self.state=state;self.date=date;self.initialMinute=initialMinute;self.untimed=untimed;self.palette=palette;self.onSave=onSave
        _openedWorkspace=DayState(initialValue:state.proWorkspaceGeneration)
        _title=DayState(initialValue:initialTitle)
        _startText=DayState(initialValue:plannedTime(initialMinute))
        let last=PlannerCalendarGeometry.manualGaps(state.day,date:date,now:Date()).first{$0.contains(initialMinute)}?.upperBound ?? 1440
        _endText=DayState(initialValue:CalendarQuickPlan.displayTime(max(initialMinute+1,min(initialMinute+30,last,1440))))
    }

    private var start:Int?{planMinute(startText)}
    private var end:Int?{CalendarQuickPlan.endMinute(endText)}
    private var duration:Int{if untimed{return Int(untimedMinutes) ?? 0};if let a=start,let b=end,b>a{return b-a};return 0}
    private var suggestions:[Pastime]{CalendarQuickPlan.suggestions(query:title,items:state.pastimes,book:state.day,date:date,now:Date(),title:state.title)}
    private var exactItem:Pastime? {
        if let selectedID,let item=state.pastimes.first(where:{$0.id==selectedID}) {return item}
        return suggestions.first{CalendarQuickPlan.canonical(state.title($0))==CalendarQuickPlan.canonical(title)}
    }
    private var matchesExisting:Bool {exactItem != nil}
    private var validTitle:Bool{!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    private var pastTime:Bool {
        guard let earliest=PlannerCalendarGeometry.earliestManualMinute(date:date,now:Date()) else{return true}
        return !untimed && (start.map{$0<earliest} ?? false)
    }
    private var canSave:Bool {
        guard !saving,openedWorkspace==state.proWorkspaceGeneration,!state.dayError,validTitle,!pastTime else{return false}
        if untimed {
            return CalendarQuickPlan.canMakeUntimed(name:title,selectedID:selectedID,duration:duration,date:date,book:state.day,items:state.pastimes,now:Date(),newCategory:newCategory,title:state.title)
        }
        guard let a=start,let b=end else{return false}
        return CalendarQuickPlan.canMake(name:title,selectedID:selectedID,start:a,end:b,date:date,book:state.day,items:state.pastimes,now:Date(),newCategory:newCategory,title:state.title)
    }
    var body:some View {
        Group {
            if let pending=repeatPending {
                CalendarRepeatPreview(state:state,palette:palette,pending:pending,back:{repeatPending=nil},apply:{applyRepeat(pending)})
            } else {
                VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Image(systemName:"calendar.badge.plus").font(.system(size:16,weight:.medium)).foregroundStyle(palette.secondary)
                Text(date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                    .font(.system(size:14,weight:.medium)).lineLimit(1)
                Spacer(minLength:0)
                Button {dismiss()} label:{Image(systemName:"xmark").font(.system(size:12,weight:.semibold)).frame(width:24,height:24)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.text("cancel"))
            }
            if untimed {
                Text(state.text("calendarAddUntimed")).font(.system(size:16,weight:.semibold))
                Text(state.text("calendarUntimedHint")).font(.callout).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            TextField(state.text("plannerQuickTitle"),text:Binding(get:{title},set:{ value in
                title=value;failed=false
                if let id=selectedID,let item=state.pastimes.first(where:{$0.id==id}),CalendarQuickPlan.canonical(state.title(item)) != CalendarQuickPlan.canonical(value){selectedID=nil}
            })).font(.system(size:20,weight:.semibold)).textFieldStyle(.plain)
                .focused($nameFocused)
                .padding(.vertical,8)
                .overlay(alignment:.bottom){Rectangle().fill(palette.border).frame(height:1)}
                .onSubmit {if canSave{save()}}
                .accessibilityLabel(state.text("plannerQuickTitle"))
            if !suggestions.isEmpty && selectedID==nil {
                VStack(alignment:.leading,spacing:3) {
                    Text(state.text("plannerQuickSuggestions")).font(.system(size:11,weight:.medium)).foregroundStyle(palette.secondary).padding(.bottom,3)
                    ForEach(suggestions) { item in
                        Button {choose(item)} label:{
                            HStack(spacing:8) {
                                Image(systemName:categorySymbol(item.category)).font(.system(size:13)).foregroundStyle(palette.secondary).frame(width:22)
                                Text(state.title(item)).font(.system(size:13,weight:.medium)).lineLimit(1)
                                Spacer(minLength:3)
                                Text(state.day.plans(on:date).contains{$0.item.id==item.id && $0.startMinute==nil && $0.isOpen} ?
                                     state.text("desktopPlannerNoTime"):state.minutes(item.minutes))
                                    .font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                            }.padding(.horizontal,7).frame(minHeight:32).contentShape(Rectangle())
                        }.buttonStyle(WorkspaceRowStyle(palette:palette)).help(state.title(item))
                    }
                }
            }
            if validTitle {
                HStack(spacing:6) {
                    Image(systemName:categorySymbol(exactItem?.category ?? newCategory)).foregroundStyle(palette.secondary)
                    Text(state.text("category")).font(.caption).foregroundStyle(palette.secondary)
                    Spacer(minLength:3)
                    if let item=exactItem {
                        Text(state.text(item.category)).font(.callout.weight(.medium))
                    } else {
                        ProChoiceMenu(title:state.text("category"),selection:$newCategory,
                                      options:activityCategories.map{($0,state.text($0))},palette:palette)
                            .accessibilityIdentifier("calendar.quick.category")
                    }
                }
                if !untimed {CalendarProtectionHint(state:state,category:exactItem?.category ?? newCategory,palette:palette)}
            }
            if untimed {
                HStack {
                    Text(state.text("desktopMVPPlannedMinutes")).font(.callout.weight(.medium))
                    Spacer()
                    TextField(state.text("minute"),text:$untimedMinutes).proField(palette)
                        .multilineTextAlignment(.trailing).monospacedDigit().frame(width:74)
                        .onChange(of:untimedMinutes) {_,_ in failed=false}
                    Text(state.text("minute")).foregroundStyle(palette.secondary)
                }
            } else {
                HStack(alignment:.center,spacing:8) {
                    timeField(state.text("desktopPlannerStart"),value:$startText,isEnd:false)
                    Image(systemName:"arrow.right").font(.caption.weight(.medium)).foregroundStyle(palette.secondary).padding(.top,18)
                    timeField(state.text("plannerQuickEnd"),value:$endText,isEnd:true)
                }
            }
            HStack(spacing:5) {
                ForEach([15,30,45,60],id:\.self) { mins in
                    Button {setDuration(mins);timeChanged=true} label:{
                        Text(state.minutes(mins)).font(.system(size:11,weight:duration==mins ? .semibold:.medium))
                            .lineLimit(1).padding(.horizontal,8).frame(height:27)
                            .foregroundStyle(duration==mins ? palette.buttonInk:palette.secondary)
                            .background(duration==mins ? palette.accent:palette.elevated,in:Capsule()).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .disabled(!untimed && (start.map{$0+mins>1440} ?? true))
                }
                Spacer(minLength:0)
            }
            CalendarRepeatFields(state:state,palette:palette,count:$repeatCount,cadre:$repeatCadence)
            if saving {
                EmptyView()
            } else if openedWorkspace != state.proWorkspaceGeneration {
                Text(state.text("daySlotChanged")).font(.caption).foregroundStyle(palette.secondary)
            } else if pastTime {
                Text(state.text("plannerCalendarPastTime")).font(.caption).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            } else if validTitle && !canSave {
                Text(!(1...1440).contains(duration) ? state.text(untimed ? "desktopGoalTimeInvalid":"plannerQuickInvalidRange"):state.text("plannerCalendarMoveConflict"))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            } else if failed {
                Text(state.text("plannerCalendarMoveConflict")).font(.caption).foregroundStyle(palette.secondary)
            }
            if selectedID != nil || matchesExisting {
                Label(state.text("plannerQuickReuse"),systemImage:"checkmark.circle").font(.caption).foregroundStyle(palette.secondary)
            }
            Divider()
            HStack(spacing:8) {
                Text(duration>0 ? state.actualActivityTime(Double(duration*60)):"").font(.callout).foregroundStyle(palette.secondary)
                Spacer(minLength:4)
                Button(state.text("cancel")){dismiss()}.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32)).keyboardShortcut(.cancelAction)
                Button(state.text(untimed ? "desktopPlannerConfirmAdd":"saveItem"),action:save).buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:32))
                    .keyboardShortcut(.defaultAction).disabled(!canSave)
            }
                        }
            }
        }.padding(16).frame(width:342).foregroundStyle(palette.ink).tint(palette.accent)
            .workspaceDraftDirty(validTitle || timeChanged || repeatCount>1 || untimedMinutes != "25")
            .animation(reduceMotion ? nil:.focuselle(0.18),value:repeatPending != nil)
            .focusellePanelEntrance()
            .onAppear {DispatchQueue.main.async{nameFocused=true}}

    }

    private func timeField(_ label:String,value:Binding<String>,isEnd:Bool)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.system(size:11,weight:.medium)).foregroundStyle(palette.secondary)
            HStack(spacing:3) {
                CalendarTimeInput(text:Binding(get:{value.wrappedValue},set:{value.wrappedValue=$0;timeChanged=true;failed=false}),
                                  label:label,palette:palette,isEnd:isEnd,rounded:false)
                    .frame(height:25)
                Menu {
                    ForEach(Array(stride(from:isEnd ? 15:0,through:isEnd ? 1440:1439,by:15)),id:\.self){minute in
                        Button(CalendarQuickPlan.displayTime(minute)){value.wrappedValue=CalendarQuickPlan.displayTime(minute);timeChanged=true;failed=false}
                            .disabled(isEnd ? (start.map{minute<=$0} ?? false) : minute<(PlannerCalendarGeometry.earliestManualMinute(date:date,now:Date()) ?? 1440))
                    }
                } label:{Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(palette.secondary).frame(width:16,height:25)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(label)
            }.padding(.horizontal,9).frame(height:35)
                .background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func setDuration(_ mins:Int) {
        if untimed {untimedMinutes=String(mins)}
        else if let start,start+mins<=1440 {endText=CalendarQuickPlan.displayTime(start+mins)}
        failed=false
    }
    private func choose(_ item:Pastime) {
        title=state.title(item);selectedID=item.id;failed=false
        if untimed && !timeChanged {untimedMinutes=String(item.minutes)}
        else if !timeChanged,let a=start {
            let last=PlannerCalendarGeometry.manualGaps(state.day,date:date,now:Date()).first{$0.contains(a)}?.upperBound ?? a
            let suggested=min(item.minutes,last-a)
            if suggested>0 {endText=CalendarQuickPlan.displayTime(a+suggested)}
        }
        nameFocused=false
    }
    private func applyRepeat(_ pending:CalendarRecurrence.Pending) {
        guard !saving, openedWorkspace==state.proWorkspaceGeneration,!state.dayError,
              let next=CalendarRecurrence.apply(pending,book:state.day,now:Date()),
              state.commitCalendarEdit(next,workspace:openedWorkspace) else {repeatPending=nil;failed=true;return}
        saving=true;repeatPending=nil
        onSave(pending.base);dismiss()
    }
    private func save() {
        guard !saving,openedWorkspace==state.proWorkspaceGeneration,!state.dayError else {return}
        let result:CalendarQuickPlan.Result?
        if untimed {
            result=CalendarQuickPlan.makeUntimed(name:title,selectedID:selectedID,duration:duration,date:date,book:state.day,items:state.pastimes,now:Date(),newCategory:newCategory,title:state.title)
        } else if let a=start,let b=end {
            result=CalendarQuickPlan.make(name:title,selectedID:selectedID,start:a,end:b,date:date,book:state.day,items:state.pastimes,now:Date(),newCategory:newCategory,title:state.title)
        } else {result=nil}
        guard let result else{failed=true;return}
        if repeatCount>1 {
            let expected=state.day.scheduledPlans.first{$0.id==result.plan.id}
            let own=result.book.own.first{candidate in candidate.id==result.plan.item.id && !state.day.own.contains(where:{item in item.id==candidate.id})}
            repeatPending=CalendarRecurrence.prepare(base:result.plan,expected:expected,own:own,cadence:repeatCadence,count:repeatCount,limit:1440,book:state.day,now:Date())
            if repeatPending==nil {failed=true}
            return
        }
        saving=true;failed=false
        guard state.commitCalendarEdit(result.book,workspace:openedWorkspace) else{saving=false;failed=true;return}
        onSave(result.plan);dismiss()
    }
}

private struct PlannerCalendarDaySurface:View {
    let state:AppState
    let date:Date
    let width:CGFloat
    let hourHeight:CGFloat
    let palette:FocusPalette
    let gaps:[Range<Int>]
    let onSaved:(ActivityPlan)->Void
    @DayState private var hovered:Int?
    @DayState private var editorMinute:Int?
    private var quarterHeight:CGFloat {hourHeight/4}
    private func minute(at y:CGFloat)->Int? {
        guard y.isFinite,y>=0,y<hourHeight*24 else{return nil}
        let begin=min(1425,Int(y/quarterHeight)*15)
        return PlannerCalendarGeometry.availableMinute(in:begin..<begin+15,gaps:gaps)
    }
    private func open(_ minute:Int) {editorMinute=minute}
    var body:some View {
        ZStack(alignment:.topLeading) {
            Canvas {context,size in
                var major=Path(),minor=Path()
                for half in 0..<48 {
                    let y=CGFloat(half)*hourHeight/2
                    if half%2==0 {major.move(to:CGPoint(x:0,y:y));major.addLine(to:CGPoint(x:size.width,y:y))}
                    else {minor.move(to:CGPoint(x:0,y:y));minor.addLine(to:CGPoint(x:size.width,y:y))}
                }
                context.stroke(major,with:.color(palette.border.opacity(0.9)),lineWidth:0.6)
                context.stroke(minor,with:.color(palette.border.opacity(0.35)),lineWidth:0.6)
            }.allowsHitTesting(false)
            Rectangle().fill(.clear).contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded{value in
                    if !state.dayError,let minute=minute(at:value.location.y){open(minute)}
                })
                .onContinuousHover{phase in
                    switch phase {
                    case .active(let point):
                        let next=state.dayError ? nil:minute(at:point.y)
                        if hovered != next {hovered=next}
                    case .ended:hovered=nil
                    }
                }
                .accessibilityLabel(state.text("desktopPlannerAdd")+" · "+date.formatted(date:.long,time:.omitted))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction{
                    if !state.dayError,let first=gaps.first?.lowerBound{open(first)}
                }
            if let hovered {
                Rectangle().fill(palette.hover).overlay {
                    Image(systemName:"plus").font(.system(size:10,weight:.medium)).foregroundStyle(palette.secondary)
                }.frame(width:width,height:quarterHeight)
                    .offset(y:CGFloat(hovered/15*15)/60*hourHeight)
                    .allowsHitTesting(false)
            }
            if let minute=editorMinute {
                Color.clear.frame(width:width,height:quarterHeight).allowsHitTesting(false)
                    .popover(isPresented:Binding(get:{editorMinute != nil},set:{if !$0{editorMinute=nil}}),arrowEdge:.trailing){
                        CalendarQuickEditor(state:state,date:date,initialMinute:minute,palette:palette){plan in
                            editorMinute=nil;onSaved(plan)
                        }
                    }
                    .position(x:width/2,y:CGFloat(minute/15*15)/60*hourHeight+quarterHeight/2)
            }
        }.frame(width:width,height:hourHeight*24,alignment:.topLeading)
    }
}

// SwiftUI's initial scrollTo can run before a lazy calendar document is
// laid out, leaving an empty week at midnight. Use the actual AppKit clip view
// after layout, once per date/selection request. User scrolling never resets
// just because the clock ticks or data changes.
struct PlannerCalendarScrollBridge:NSViewRepresentable {
    let request:String
    let hour:Int?
    let hourHeight:CGFloat
    func makeNSView(context:Context)->Probe {Probe()}
    func updateNSView(_ view:Probe,context:Context) {
        view.request=request;view.hour=hour;view.hourHeight=hourHeight;view.schedule()
    }
    final class Probe:NSView {
        var request=""
        var hour:Int?
        var hourHeight:CGFloat=64
        private(set) var appliedRequest:String?
        private var scheduled=false
        private var retryRequest=""
        private var retries=0
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();schedule()}
        override func layout(){super.layout();schedule()}
        override func hitTest(_ point:NSPoint)->NSView? {nil}
        func schedule() {
            guard !scheduled else{return}
            scheduled=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.scheduled=false;self.apply()
            }
        }
        private func apply() {
            if retryRequest != request {retryRequest=request;retries=0}
            guard let scroll=enclosingScrollView,let document=scroll.documentView else{retryLayout();return}
            // SwiftUI/macOS may restore a scroller according to the system
            // preference. Supply our own quiet 3-pt thumb with no thick track.
            if !(scroll.verticalScroller is QuietScroller) {scroll.verticalScroller=QuietScroller()}
            if scroll.scrollerStyle != .overlay {scroll.scrollerStyle = .overlay}
            scroll.autohidesScrollers=true
            scroll.verticalScroller?.controlSize = .small
            guard let hour,appliedRequest != request else{return}
            let clip=scroll.contentView
            let viewport=clip.bounds.height,extent=document.bounds.height
            guard viewport>0,extent>viewport+1 else{retryLayout();return}
            // Pinned day heading occupies the top of the calendar. The clip
            // scrolls underneath it, preserving the selected hour's context.
            let maximum=max(0,extent-viewport)
            let offset=min(maximum,max(0,CGFloat(hour)*hourHeight))
            let y=document.isFlipped ? document.bounds.minY+offset :
                document.bounds.maxY-viewport-offset
            clip.scroll(to:NSPoint(x:clip.bounds.minX,y:y))
            scroll.reflectScrolledClipView(clip)
            appliedRequest=request
            let applied=request
            DispatchQueue.main.asyncAfter(deadline:.now()+0.28){[weak self,weak scroll] in
                guard let self,let scroll,self.request==applied,self.appliedRequest==applied,
                      let document=scroll.documentView else{return}
                let clip=scroll.contentView,viewport=clip.bounds.height,extent=document.bounds.height
                guard viewport>0,extent>viewport+1,offset>1 else{return}
                let observed=document.isFlipped ? clip.bounds.minY-document.bounds.minY :
                    document.bounds.maxY-clip.bounds.maxY
                // The transition can restore the top. Do not disturb a
                // nonzero user scroll position.
                guard abs(observed)<1 else{return}
                let corrected=min(max(0,extent-viewport),max(0,CGFloat(hour)*self.hourHeight))
                let y=document.isFlipped ? document.bounds.minY+corrected :
                    document.bounds.maxY-viewport-corrected
                clip.scroll(to:NSPoint(x:clip.bounds.minX,y:y))
                scroll.reflectScrolledClipView(clip)
            }
        }
        private func retryLayout() {
            guard hour != nil,appliedRequest != request,retries<5 else{return}
            retries+=1
            DispatchQueue.main.asyncAfter(deadline:.now()+0.08){[weak self] in self?.schedule()}
        }
    }
}

private struct PlannerCalendarTimeline: View {
    @ObservedObject var state: AppState
    let dates:[Date]
    let now:Date
    let palette:FocusPalette
    let selected:Date
    let onDate:(Date)->Void
    let onAdded:(ActivityPlan,Date)->Void
    let onOpen:(ActivityPlan,Date)->Void
    let onMove:(ActivityPlan,Date)->Void
    let onRecord:(ActivityPlan,Date)->Void
    let onRemove:(ActivityPlan,Date)->Void
    let onDropPlan:(ActivityPlan,Date,Int)->Bool
    var proPreview:ProWorkspacePlan? = nil
    var previewPage:ProPage? = nil
    var locateMinute:Int? = nil
    var locateRevision:Int = 0
    var previewVisible:Bool = false
    private struct DragPreview:Equatable {
        let planID:String
        let dayIndex:Int
        let minute:Int
        let duration:Int
        let title:String
        let valid:Bool
    }
    @DayState private var dragPreview:DragPreview?
    private let hourHeight:CGFloat=64
    private let gutter:CGFloat=68
    private let timeLabelInset:CGFloat=9
    private let timePillInset:CGFloat=4
    private var currentMinute:Int {Calendar.current.component(.hour,from:now)*60+Calendar.current.component(.minute,from:now)}

    var body: some View {
        GeometryReader { geo in
            let minimum=dates.count == 1 ? CGFloat(180) : CGFloat(105*dates.count)
            // The native bridge hides the vertical scroller; the calendar
            // occupies the whole panel without the old legacy scrollbar gutter.
            let total=max(geo.size.width,gutter+minimum)
            let gridWidth=total
            let column=(gridWidth-gutter)/CGFloat(max(1,dates.count))
            let snapshot=CalendarVisiblePlans(state.day,dates:dates+[selected])
            ScrollView(.horizontal) {
                ScrollView(.vertical,showsIndicators:false) {
                        LazyVStack(spacing:0,pinnedViews:[.sectionHeaders]) {
                            Section {
                                ZStack(alignment:.topLeading) {
                                    VStack(spacing:0) {
                                        ForEach(0..<24,id:\.self) { hour in
                                            HStack(alignment:.top,spacing:0) {
                                                Text(plannedTime(hour*60)).font(.system(size:13,weight:.medium).monospacedDigit())
                                                    .foregroundStyle(palette.secondary).padding(.trailing,timeLabelInset).frame(width:gutter,alignment:.trailing)
                                                Spacer(minLength:0)
                                            }.frame(height:hourHeight,alignment:.top).id("calendar-hour-\(hour)")
                                        }
                                    }.frame(width:gutter,alignment:.leading).padding(.top,3)
                                    HStack(alignment:.top,spacing:0) {
                                        ForEach(dates,id:\.self) { date in
                                            dayColumn(date,width:column,plans:snapshot.plans(on:date)).frame(width:column,height:hourHeight*24)
                                        }
                                    }.padding(.leading,gutter)
                                    if let preview=dragPreview {
                                        let height=max(12,CGFloat(preview.duration)/60*hourHeight-2)
                                        RoundedRectangle(cornerRadius:5).fill(palette.accent.opacity(preview.valid ? 0.18:0.055))
                                            .overlay(alignment:.leading){
                                                Text(preview.title+" · "+plannedTime(preview.minute)).font(.system(size:10,weight:.semibold))
                                                    .foregroundStyle(palette.ink).lineLimit(1).padding(.horizontal,5)
                                            }
                                            .overlay{RoundedRectangle(cornerRadius:5).strokeBorder(palette.accent.opacity(preview.valid ? 0.9:0.4),style:StrokeStyle(lineWidth:1,dash:preview.valid ? []:[3,3]))}
                                            .frame(width:max(8,column-6),height:height)
                                            .offset(x:gutter+CGFloat(preview.dayIndex)*column+3,y:CGFloat(preview.minute)/60*hourHeight+1)
                                            .allowsHitTesting(false).accessibilityHidden(true)
                                    }
                                    if dates.contains(where:{Calendar.current.isDate($0,inSameDayAs:now)}) {
                                        Text(plannedTime(currentMinute))
                                            .font(.system(size:13,weight:.semibold).monospacedDigit())
                                            .padding(.horizontal,timePillInset).frame(height:20)
                                            .foregroundStyle(palette.buttonInk).background(palette.accent,in:Capsule())
                                            .padding(.trailing,timeLabelInset-timePillInset).frame(width:gutter,alignment:.trailing)
                                            .offset(y:CGFloat(currentMinute)/60*hourHeight-10)
                                            .allowsHitTesting(false)
                                    }
                                }.frame(width:gridWidth,height:hourHeight*24,alignment:.topLeading)
                                    .coordinateSpace(name:"plannerTimelineGrid")
                            } header: {
                                HStack(spacing:0) {
                                    Text(state.text("plannerCalendarClock")).font(.system(size:12,weight:.medium)).foregroundStyle(palette.secondary)
                                        .padding(.trailing,timeLabelInset).frame(width:gutter,height:52,alignment:.trailing)
                                    ForEach(dates,id:\.self) { date in dayHead(date,plans:snapshot.plans(on:date)).frame(width:column,height:52) }
                                }.frame(width:gridWidth).background(palette.panel)
                                    .overlay(alignment:.bottom){Rectangle().fill(palette.border).frame(height:1)}
                            }
                        }.frame(width:gridWidth,alignment:.leading)
                            .background(PlannerCalendarScrollBridge(request:scrollRequest,hour:scrollHour(plans:snapshot.plans(on:selected)),hourHeight:hourHeight))
                    }.scrollIndicators(.hidden).frame(width:total,height:geo.size.height)
            }.defaultScrollAnchor(.leading)
              .background(palette.panel)
              .clipShape(RoundedRectangle(cornerRadius:16))
              .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(palette.border,lineWidth:1).allowsHitTesting(false))
        }.frame(minHeight:120,maxHeight:.infinity)
    }

    private var previewTarget:Int? {
        guard let draft=proPreview,LocalDay.string(draft.date)==LocalDay.string(selected),
              draft.proposal.errors.isEmpty else{return nil}
        return draft.proposal.blocks.first(where:{block in
            guard block.kind=="activity" else{return false}
            let prior=block.candidateID.flatMap{draft.sources[$0]?.previousStart}
            return prior != block.startMinute
        })?.startMinute ?? draft.proposal.blocks.first?.startMinute
    }
    private var scrollRequest:String {
        let base=dates.map{LocalDay.string($0)}.joined(separator:"|")+"|"+LocalDay.string(selected)+"|"+(state.highlightedPlanID ?? "")
        // Refresh on panel/target/explicit selection, not timer ticks.
        return base+"|"+(previewPage?.rawValue ?? "")+"|"+String(previewTarget ?? -1)+"|"+String(locateRevision)+"|"+String(previewVisible)
    }
    private func scrollHour(plans:[ActivityPlan])->Int {
        if let locateMinute {return PlannerCalendarGeometry.previewHour(minute:locateMinute)}
        if let previewTarget {return PlannerCalendarGeometry.previewHour(minute:previewTarget)}
        if let id=state.highlightedPlanID,let start=plans.first(where:{$0.id==id})?.startMinute {
            return PlannerCalendarGeometry.previewHour(minute:start)
        }
        let starts=plans.compactMap(\.startMinute)
        return PlannerCalendarGeometry.initialHour(selected:selected,now:now,starts:starts)
    }

    private func dayHead(_ date:Date,plans:[ActivityPlan])->some View {
        let same=Calendar.current.isDate(date,inSameDayAs:selected)
        let today=Calendar.current.isDate(date,inSameDayAs:now)
        let loose=plans.filter{$0.startMinute==nil && $0.isOpen}.count
        return Button {onDate(date)} label: {
            VStack(spacing:2) {
                    Text(date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated))).font(.system(size:10,weight:.medium)).foregroundStyle(palette.secondary)
                    Text(date.formatted(.dateTime.locale(state.locale).day())).font(.system(size:16,weight:.semibold).monospacedDigit())
                        .frame(width:28,height:26)
                        .foregroundStyle(today ? palette.buttonInk:palette.ink)
                        .background(today ? palette.accent:.clear,in:Circle())
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(same ? palette.selected:.clear)
                .overlay(alignment:.leading){Rectangle().fill(palette.border).frame(width:1)}
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
            .accessibilityAddTraits(same ? .isSelected:[])
            .help(loose>0 ? state.text("desktopPlannerNoTime")+" · \(loose)":date.formatted(date:.long,time:.omitted))
    }

    private func dayColumn(_ date:Date,width:CGFloat,plans:[ActivityPlan])->some View {
        let agenda=DayAgenda(state.day,date:date,now:now,displayPlans:plans)
        let today=Calendar.current.isDate(date,inSameDayAs:now)
        let chosen=Calendar.current.isDate(date,inSameDayAs:selected)
        let placements=PlannerCalendarGeometry.placements(plans)
        let manualGaps=PlannerCalendarGeometry.manualGaps(state.day,date:date,now:now,displayPlans:plans)
        let missedIDs=Set(state.day.assumedCompletions(on:date,now:now).map(\.id))
        let preview=proPreview.flatMap { draft in
            !draft.proposal.errors.isEmpty || LocalDay.string(draft.date) != LocalDay.string(date) ? nil : draft
        }
        let moved=Set(preview?.proposal.blocks.compactMap { block in
            block.candidateID.flatMap{preview?.sources[$0]?.planID}
        } ?? [])
        return ZStack(alignment:.topLeading) {
            (chosen ? palette.ink.opacity(0.022):Color.clear)
            PlannerCalendarDaySurface(state:state,date:date,width:width,hourHeight:hourHeight,
                palette:palette,gaps:manualGaps,onSaved:{onAdded($0,date)})
            if agenda.end<1440 {
                Rectangle().fill(palette.ink.opacity(0.035)).frame(height:CGFloat(1440-agenda.end)/60*hourHeight)
                    .offset(y:CGFloat(agenda.end)/60*hourHeight).allowsHitTesting(false)
            }
            ForEach(placements) { placement in
                let laneWidth=(width-5)/CGFloat(placement.lanes)
                let h=max(3,CGFloat(placement.end-placement.start)/60*hourHeight-2)
                let missed=missedIDs.contains(placement.id)
                event(placement.plan,date:date,height:h,width:max(8,laneWidth-3),columnWidth:width,missed:missed)
                    .opacity(dragPreview?.planID==placement.id || moved.contains(placement.id) ? 0.30:1)
                    .frame(width:max(8,laneWidth-3),height:h,alignment:.topLeading)
                    .offset(x:3+CGFloat(placement.lane)*laneWidth,y:CGFloat(placement.start)/60*hourHeight+1)
            }
            if let preview {
                ForEach(Array(preview.proposal.blocks.enumerated()),id:\.offset) { _,block in
                    let label = block.candidateID.flatMap{preview.sources[$0]}.map{state.title($0.item)} ??
                        block.title ?? (state.language=="ru" ? "Отдых" : "Break")
                    let h=max(3,CGFloat(block.minutes)/60*hourHeight-2)
                    RoundedRectangle(cornerRadius:5)
                        .fill(palette.accent.opacity(0.08))
                        .overlay(alignment:.leading) {
                            HStack(spacing:5) {
                                Image(systemName:block.candidateID.flatMap{preview.sources[$0]?.previousStart} != nil ? "arrow.right" : "plus").font(.system(size:10,weight:.semibold))
                                Text(label).font(.system(size:11,weight:.medium)).lineLimit(1)
                                Spacer(minLength:0)
                                if h>=24 {Text(state.language=="ru" ? "Предложение" : "Proposed").font(.system(size:10)).foregroundStyle(palette.secondary)}
                            }.foregroundStyle(palette.ink).padding(.horizontal,6)
                        }
                        .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(palette.secondary,style:StrokeStyle(lineWidth:1,dash:[4,3])))
                        .frame(width:max(8,width-6),height:h)
                        .offset(x:3,y:CGFloat(block.startMinute)/60*hourHeight+1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            if today {
                HStack(spacing:0) {
                    Circle().fill(palette.accent).frame(width:6,height:6)
                    Rectangle().fill(palette.accent).frame(height:1)
                }.offset(y:CGFloat(currentMinute)/60*hourHeight-3)
                 .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.frame(width:width,height:hourHeight*24,alignment:.topLeading)
         .overlay(alignment:.leading){Rectangle().fill(palette.border).frame(width:0.7).allowsHitTesting(false)}
         .clipped()
    }

    private func candidate(_ plan:ActivityPlan,value:DragGesture.Value,columnWidth:CGFloat)->DragPreview? {
        guard let start=plan.startMinute,
              let target=PlannerCalendarGeometry.dragTarget(pointerX:value.location.x,translationY:value.translation.height,
                  originalStart:start,gutter:gutter,columnWidth:columnWidth,dayCount:dates.count,hourHeight:hourHeight) else{return nil}
        if let prior=dragPreview,prior.planID==plan.id,prior.dayIndex==target.dayIndex,prior.minute==target.minute {return prior}
        let date=dates[target.dayIndex]
        let valid=PlannerCalendarGeometry.moved(plan,in:state.day,to:date,minute:target.minute,now:Date()) != nil
        return DragPreview(planID:plan.id,dayIndex:target.dayIndex,minute:target.minute,duration:plan.item.minutes,title:state.title(plan.item),valid:valid)
    }
    @ViewBuilder private func event(_ plan:ActivityPlan,date:Date,height:CGFloat,width:CGFloat,columnWidth:CGFloat,missed:Bool)->some View {
        let button=eventButton(plan,date:date,height:height,width:width,missed:missed)
        if plan.isOpen && state.day.active?.planID != plan.id && !state.dayError {
            button.highPriorityGesture(DragGesture(minimumDistance:3,coordinateSpace:.named("plannerTimelineGrid"))
                .onChanged{value in
                    let next=candidate(plan,value:value,columnWidth:columnWidth)
                    // Update only on a new snapped cell, not every pointer pixel.
                    if dragPreview != next {dragPreview=next}
                }
                .onEnded{value in
                    let final=candidate(plan,value:value,columnWidth:columnWidth)
                    dragPreview=nil
                    guard let final else{return}
                    let date=dates[final.dayIndex]
                    if LocalDay.string(date)==plan.day && final.minute==plan.startMinute{return}
                    _=onDropPlan(plan,date,final.minute)
                })
        }else{button}
    }

    private func eventButton(_ plan:ActivityPlan,date:Date,height:CGFloat,width:CGFloat,missed:Bool)->some View {
        let active=state.day.active?.planID==plan.id, complete=plan.completedAt != nil
        let title=state.title(plan.item)
        let stamp=plannedTime(plan.startMinute ?? 0)
        let end=(plan.startMinute ?? 0)+plan.item.minutes
        let subtitle=stamp+"–"+plannedTime(end)
        let status = plan.review?.outcome.label(state.language == "ru") ?? (missed ? (state.language=="ru" ? "По плану":"As planned") : nil)
        let highlighted=state.highlightedPlanID==plan.id
        let protectedMode:ProProtectionMode? = {
            guard state.hasPro,plan.isOpen,plan.startMinute != nil,let settings=state.activity.proProtectionSettings,
                  let mode=settings.calendarProtectionMode(for:plan.item.category),
                  !settings[mode].applications.subtracting(state.activity.ledger.excluded).isEmpty || !settings[mode].websites.isEmpty else{return nil}
            return mode
        }()
        let protectionLabel=protectedMode.map{(state.language=="ru" ? " · Защита: ":" · Protection: ")+$0.title(russian:state.language=="ru")} ?? ""
        return Button { onOpen(plan,date) } label: {
            HStack(alignment:.top,spacing:6) {
                Rectangle().fill(complete ? palette.secondary.opacity(0.55):palette.accent.opacity(missed ? 0.44:0.9)).frame(width:2)
                if height>=12 && height<26 {
                    Text(title).font(.system(size:10,weight:.semibold))
                        .fixedSize(horizontal:true,vertical:false)
                        .frame(width:max(1,width-11),height:height,alignment:.leading)
                        .clipped()
                        .mask(HStack(spacing:0){Rectangle();LinearGradient(colors:[.black,.clear],startPoint:.leading,endPoint:.trailing).frame(width:10)})
                        .padding(.trailing,3)
                } else if height>=26 {
                    let hasTime=height>=42
                    let showsMissed=height>=57 && status != nil
                    let textHeight=max(14,min(height>=84 ? 39:26,height-4-(hasTime ? 14:0)-(showsMissed ? 14:0)))
                    VStack(alignment:.leading,spacing:1) {
                        HStack(alignment:.top,spacing:3) {
                            if (!plan.isOpen || missed) && width>38 {Image(systemName:missed ? "checkmark.circle" : plan.review?.outcome.symbol ?? "checkmark").font(.system(size:8,weight:.semibold)).padding(.top,2)}
                            if protectedMode != nil && width>90 && height>=42 {
                                Image(systemName:"shield.fill").font(.system(size:9,weight:.medium)).foregroundStyle(palette.secondary).padding(.top,2)
                            }
                            Text(title).font(.system(size:height<42 ? 10.5:11,weight:.semibold))
                                .fixedSize(horizontal:false,vertical:true)
                                .frame(width:max(1,width-13-((complete || missed) && width>38 ? 12:0)-(protectedMode != nil && width>90 && height>=42 ? 12:0)),alignment:.leading)
                                .frame(maxHeight:textHeight,alignment:.topLeading)
                                .fixedSize(horizontal:false,vertical:true).clipped()
                                .mask(VStack(spacing:0){Rectangle();LinearGradient(colors:[.black,.clear],startPoint:.top,endPoint:.bottom).frame(height:3)})
                        }
                        if hasTime {Text(subtitle).font(.system(size:10).monospacedDigit()).foregroundStyle(palette.secondary).lineLimit(1)}
                        if showsMissed {Text(status ?? "").font(.system(size:10)).foregroundStyle(palette.secondary).lineLimit(1)}
                    }.padding(.vertical,2).padding(.trailing,5).frame(maxWidth:.infinity,alignment:.leading)
                }
            }.foregroundStyle(palette.ink)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .background(active ? palette.selected:palette.ink.opacity(complete ? 0.045 : missed ? 0.065 : (palette.dark ? 0.13:0.085)))
                .background(palette.panel)
                .clipShape(RoundedRectangle(cornerRadius:5))
                .overlay {RoundedRectangle(cornerRadius:5).strokeBorder(highlighted || active ? palette.accent:palette.border.opacity(0.85),lineWidth:1)}
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
         .accessibilityLabel(title+" · "+subtitle+(status.map { " · "+$0 } ?? (complete ? " · "+state.text("dayDone") : "")))
         .help(title+" · "+subtitle+protectionLabel)
         .accessibilityHint(protectionLabel)
         .contextMenu {
             if state.hasPro && plan.isOpen && plan.startMinute != nil {
                 Button {state.openProtection(on:date,plan:plan)} label:{
                     Label(state.language=="ru" ? "Настроить защиту":"Configure protection",systemImage:"shield")
                 }
                 Divider()
             }
             if !complete && !active {
                 Button(state.text("editItem")){onOpen(plan,date)}
                 Button(state.text("desktopJourneyMove")){onMove(plan,date)}
                 if plan.day<=LocalDay.string(now){Button(state.text("desktopMVPLog")){onRecord(plan,date)}}
                 if Calendar.current.isDate(date,inSameDayAs:now) && state.canLaunch(plan.item,from:plan,now:now) {
                     Button(state.text("desktopCatalogStart")) {state.launch(plan.item,from:plan)}
                 }
                 Divider()
                 Button(state.text("desktopPlannerRemove"),role:.destructive){onRemove(plan,date)}
             }
         }
    }
}

private struct PlannerCalendarMonthBlank: View {
    let state:AppState
    let date:Date
    let palette:FocusPalette
    @DayState private var hovering=false
    @DayState private var showingEditor=false
    private var start:Int? {
        guard !state.dayError else{return nil}
        let gaps=PlannerCalendarGeometry.manualGaps(state.day,date:date,now:Date()).filter{$0.count>=5}
        for gap in gaps {
            let proposed=max(gap.lowerBound,9*60)
            if gap.upperBound-proposed>=5{return proposed}
        }
        return gaps.first?.lowerBound
    }
    var body:some View {
        Button {showingEditor=true} label:{
            ZStack {
                Rectangle().fill(hovering && start != nil ? palette.hover:.clear)
                if hovering && start != nil {Image(systemName:"plus").font(.caption.weight(.medium)).foregroundStyle(palette.secondary)}
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(start==nil).onHover{hovering=$0}
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .accessibilityLabel(state.text("desktopPlannerAdd")+" · "+date.formatted(date:.long,time:.omitted))
        .popover(isPresented:$showingEditor,arrowEdge:.trailing){
            if let minute=start {
                CalendarQuickEditor(state:state,date:date,initialMinute:minute,palette:palette){plan in
                    state.plannerDate=date;state.highlightedPlanID=plan.id;showingEditor=false
                }
            }
        }
    }
}

private struct PlannerCalendarMonthGrid: View {
    @ObservedObject var state:AppState
    let dates:[Date]
    let selected:Date
    let palette:FocusPalette
    let onDate:(Date)->Void
    let onOpen:(ActivityPlan,Date)->Void
    var body:some View {
        GeometryReader { geo in
            let total=max(geo.size.width,7*98)
            let width=total/7
            let cellHeight=max(82,(geo.size.height-30)/CGFloat(max(1,dates.count/7)))
            let snapshot=CalendarVisiblePlans(state.day,dates:dates)
            ScrollView([.horizontal,.vertical]) {
                VStack(spacing:0) {
                    HStack(spacing:0) {
                        ForEach(Array(dates.prefix(7)),id:\.self){d in
                            Text(d.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)))
                                .font(.system(size:11,weight:.medium)).foregroundStyle(palette.secondary).frame(width:width,height:30)
                        }
                    }
                    ForEach(0..<(dates.count/7),id:\.self){row in
                        HStack(spacing:0) {
                            ForEach(Array(dates[(row*7)..<(row*7+7)]),id:\.self){d in
                                cell(d,plans:snapshot.plans(on:d),width:width,height:cellHeight)
                            }
                        }
                    }
                }.frame(width:total,alignment:.topLeading)
                 .background(PlannerCalendarScrollBridge(request:"month",hour:nil,hourHeight:64))
            }.scrollIndicators(.hidden).background(palette.panel).clipShape(RoundedRectangle(cornerRadius:16))
             .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(palette.border,lineWidth:1).allowsHitTesting(false))
        }
    }
    private func cell(_ date:Date,plans:[ActivityPlan],width:CGFloat,height:CGFloat)->some View {
        let today=Calendar.current.isDateInToday(date)
        let chosen=Calendar.current.isDate(date,inSameDayAs:selected)
        let sameMonth=Calendar.current.isDate(date,equalTo:selected,toGranularity:.month)
        let cap=max(1,min(3,Int((height-32)/19)))
        let sorted=plans // already ordered in the visible snapshot
        return VStack(alignment:.leading,spacing:3) {
            Button {onDate(date)} label: {
                HStack {
                    Text(date.formatted(.dateTime.locale(state.locale).day())).font(.system(size:12,weight:.semibold).monospacedDigit())
                        .frame(width:23,height:23).foregroundStyle(today ? palette.buttonInk:sameMonth ? palette.ink:palette.secondary)
                        .background(today ? palette.accent:chosen ? palette.selected:.clear,in:Circle())
                        .overlay {if chosen && !today {Circle().strokeBorder(palette.accent,lineWidth:1)}}
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(date.formatted(date:.long,time:.omitted))
            ForEach(Array(sorted.prefix(cap))) { plan in
                Button {onOpen(plan,date)} label: {
                    HStack(spacing:3) {
                        if !plan.isOpen {Image(systemName:plan.review?.outcome.symbol ?? "checkmark").font(.system(size:8,weight:.semibold))}
                        else {Circle().fill(palette.accent.opacity(0.8)).frame(width:4,height:4)}
                        if let minute=plan.startMinute {Text(plannedTime(minute)).font(.system(size:9).monospacedDigit()).foregroundStyle(palette.secondary)}
                        GeometryReader { available in
                            Text(state.title(plan.item)).font(.system(size:10,weight:.medium))
                                .fixedSize(horizontal:true,vertical:false)
                                .frame(width:available.size.width,height:available.size.height,alignment:.leading).clipped()
                                .mask(HStack(spacing:0){Rectangle();LinearGradient(colors:[.black,.clear],startPoint:.leading,endPoint:.trailing).frame(width:8)})
                        }.frame(height:16)
                    }.padding(.horizontal,4).frame(maxWidth:.infinity,minHeight:16,alignment:.leading)
                     .background(palette.elevated,in:RoundedRectangle(cornerRadius:4)).contentShape(Rectangle())
                }.buttonStyle(.plain).help(state.title(plan.item))
            }
            if sorted.count>cap {
                Button {onDate(date)} label: {Text("+\(sorted.count-cap) "+state.text("plannerCalendarMore")).font(.system(size:10)).foregroundStyle(palette.secondary)}
                    .buttonStyle(.plain)
            }
            PlannerCalendarMonthBlank(state:state,date:date,palette:palette)
        }.padding(5).frame(width:width,height:height,alignment:.topLeading)
            .background(chosen ? palette.ink.opacity(0.045):sameMonth ? Color.clear:palette.ink.opacity(0.025))
            .overlay(alignment:.top){Rectangle().fill(palette.border).frame(height:0.7)}
            .overlay(alignment:.leading){Rectangle().fill(palette.border).frame(width:0.7)}
            .clipped()
    }
}

struct ActivityPlannerView: View {
    @ObservedObject var state: AppState
    let contentHeight: CGFloat
    let wide: Bool
    let catalogWidth: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    @DayState private var removalWorkspace:UUID?
    @DayState private var showsCalendar = false
    @DayState private var addingPlan = false
    @DayState private var addingWithoutTime=false
    @DayState private var calendarMode: PlannerCalendarMode
    @DayState private var showUnscheduled = false
    @DayState private var proDraft:ProWorkspacePlan?
    @DayState private var compactPreviewGrid=false
    @DayState private var locateMinute:Int?
    @DayState private var locateRevision=0
    @DayState private var reviewRoute: EveningReviewRoute?
    private struct CalendarNotice:Identifiable,Equatable {
        let id=UUID();let text:String
        var undo:CalendarMoveUndo?=nil
        var workspace:UUID?=nil
    }
    @DayState private var calendarNotice:CalendarNotice?
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    init(state:AppState,contentHeight:CGFloat,wide:Bool,catalogWidth:CGFloat,initialMode:PlannerCalendarMode?=nil) {
        self.state=state;self.contentHeight=contentHeight;self.wide=wide;self.catalogWidth=catalogWidth
        _calendarMode=DayState(initialValue:initialMode ?? (state.proSheet?.belongsToCalendar == true ? .day : wide ? .week:.day))
    }
    @DayState private var markerMenuID:String?
    var body: some View { plannerBody }
    private var plannerBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            StorageStatusView(state: state)
            // The calendar always retains identical bounds and identity.
            // Only the shelf animates; the segmented control and grid do not
            // get reparented by ViewThatFits during an animated resize.
            TimelineView(.periodic(from: .now, by: 30)) { tick in
                calendarSchedule(DayAgenda(state.day, date: state.plannerDate, now: tick.date),now:tick.date)
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .accessibilityHidden(!wide && state.plannerCatalogOpen)
                .allowsHitTesting(wide || !state.plannerCatalogOpen)
                .overlay(alignment:.trailing) {
                    ZStack(alignment:.trailing) {
                        if state.plannerCatalogOpen {
                            LibraryView(state:state,embedded:true)
                                .frame(width:wide ? min(376,max(304,catalogWidth)):nil)
                                .frame(maxWidth:wide ? nil:.infinity,maxHeight:.infinity)
                                .overlay(RoundedRectangle(cornerRadius:20).strokeBorder(palette.border,lineWidth:1).allowsHitTesting(false))
                                .shadow(color:.black.opacity(0.18),radius:12,x:-3,y:0)
                                .transition(.opacity.combined(with:.offset(x:reduceMotion ? 0:18)))
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing)
                        .animation(reduceMotion ? nil:.focuselle(0.24),value:state.plannerCatalogOpen)
                }
        }
        .overlay(alignment:.top) {
            if let notice=calendarNotice {
                HStack(spacing:8) {
                    Image(systemName:notice.undo == nil ? "exclamationmark.circle":"checkmark.circle")
                        .font(.system(size:14,weight:.medium)).accessibilityHidden(true)
                    Text(notice.text).font(.system(size:12,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                    if let reversal=notice.undo,let workspace=notice.workspace {
                        Divider().frame(height:18)
                        Button(state.text("calendarUndoMove")) {
                            reverseCalendarMove(reversal,workspace:workspace)
                        }.buttonStyle(WorkspaceRowStyle(palette:palette)).font(.system(size:12,weight:.semibold))
                            .accessibilityLabel(state.text("calendarUndoMoveAccessibility"))
                    }
                }.foregroundStyle(palette.ink).padding(.horizontal,14).padding(.vertical,10)
                    .background(palette.elevated,in:RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(palette.border,lineWidth:1))
                    .shadow(color:.black.opacity(0.18),radius:8,y:4)
                    .padding(.top,8)
                    .transition(.opacity.combined(with:.offset(y:reduceMotion ? 0:-6)))
                    .allowsHitTesting(notice.undo != nil)
                    .accessibilityElement(children:.contain)
            }
        }.animation(reduceMotion ? nil:.focuselle(0.18),value:calendarNotice?.id)
        .task(id:calendarNotice?.id) {
            guard let notice=calendarNotice else{return}
            do {try await Task.sleep(for:.seconds(notice.undo == nil ? 2.8 : 4.7))} catch{return}
            if calendarNotice?.id==notice.id {calendarNotice=nil}
        }
        .onAppear {consumeCreateRequest()}
        .onChange(of:state.proSheet) { _,page in
            proDraft=nil;compactPreviewGrid=false;locateMinute=nil;locateRevision += 1
            if page?.belongsToCalendar == true { calendarMode = .day }
        }
        .onChange(of:state.plannerDate) { _,date in
            proDraft=nil;locateMinute=nil;locateRevision += 1
            if LocalDay.string(date) < LocalDay.string(.now), state.proSheet?.belongsToCalendar == true {state.proSheet=nil}
        }
        .onChange(of:state.plannerCreateRequested){_, requested in
            if requested {consumeCreateRequest()}
        }
        .focuselleSheet(item: $reviewRoute) { EveningReviewView(state: state, route: $0) }
        .focuselleSheet(isPresented:$addingPlan,onDismiss:{addingWithoutTime=false}) {
            if addingWithoutTime {
                CalendarQuickEditor(state:state,date:state.plannerDate,initialMinute:0,palette:palette,untimed:true) {plan in
                    state.highlightedPlanID=plan.id
                    addingPlan=false
                }
            } else {
                ActivityPlanEditor(state:state,date:state.plannerDate,listHeight:listHeight,scheduleFirst:true)
            }
        }
        .focuselleSheet(item: $slot,confirmOnBackdrop:false) { choice in
            GapPicker(state: state, day: choice.day, range: choice.range, listHeight: listHeight) {
                state.highlightedPlanID = $0
                slot = nil
            }
        }
        .focuselleSheet(item: $draft) {
            ActivityPlanEditor(state: state, date: state.plannerDate, existing: $0, listHeight: listHeight)
        }
        .focuselleSheet(item: $moving) {
            ActivityPlanEditor(state: state, date: state.plannerDate, existing: $0, moving: true, listHeight: listHeight)
        }
        .focuselleSheet(item: $recording,width:400,height:460,confirmOnBackdrop:false) { PlanLogEditor(state: state, plan: $0) }
        .alert(state.text("desktopPlannerRemove"), isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { plan in
            Button(state.text("desktopPlannerRemove"), role: .destructive) {
                guard let workspace=removalWorkspace,state.removeCalendarPlan(plan,workspace:workspace) else {
                    calendarNotice=CalendarNotice(text:state.text("daySlotChanged"));return
                }
            }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { plan in Text(state.title(plan.item)) }
    }

    private func consumeCreateRequest() {
        guard state.consumePlannerCreateRequest() else{return}
        // A shortcut must never stack another editor over an open modal.
        guard !addingPlan,draft==nil,moving==nil,recording==nil,slot==nil,
              reviewRoute==nil,pendingRemoval==nil else{return}
        showUnscheduled=false
        addingWithoutTime=false
        addingPlan=true
    }

    private func openWithoutTime() {
        guard state.canRequestNewActivity,!addingPlan else{return}
        if LocalDay.string(state.plannerDate)<LocalDay.string(.now){state.plannerDate = .now}
        showUnscheduled=false
        addingWithoutTime=true
        addingPlan=true
    }

    private var plannerCalendar:Calendar {
        var c=Calendar.current;c.locale=state.locale;return c
    }
    @ViewBuilder private func calendarMarkerStrip(_ dates: [Date]) -> some View {
        let markers = state.day.calendarMarkers(on:dates)
        if !markers.isEmpty {
            HStack(spacing:10) {
                Text(state.language == "ru" ? "Весь день" : "All day")
                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:6) {
                        ForEach(markers) { marker in
                            if let date = LocalDay.date(marker.day) {
                                let name = state.title(marker.item)
                                let prefix = dates.count == 1 ? "" : date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))+" · "
                                Button {markerMenuID=marker.id} label: {
                                    Text(prefix+name).lineLimit(1).font(.callout.weight(.medium))
                                        .padding(.horizontal,10).padding(.vertical,5)
                                        .background(palette.selected,in:Capsule())
                                }.buttonStyle(.plain)
                                    .help(prefix+name)
                                    .popover(isPresented:Binding(get:{markerMenuID==marker.id},set:{if !$0 && markerMenuID==marker.id{markerMenuID=nil}})) {
                                        VStack(alignment:.leading,spacing:9) {
                                            Text(name).font(.headline)
                                            Text(date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide))+" · "+(state.language=="ru" ? "Весь день":"All day"))
                                                .font(.caption).foregroundStyle(palette.secondary)
                                            Text(state.language=="ru" ? "Не входит в учёт времени.":"Does not count toward tracked time.").font(.caption).foregroundStyle(palette.secondary)
                                            Button(state.language=="ru" ? "Открыть день":"Open day") {
                                                markerMenuID=nil;state.plannerDate=date;calendarMode = .day
                                            }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                                            Button(state.text("desktopPlannerRemove"),role:.destructive) {
                                                markerMenuID=nil;removalWorkspace=state.proWorkspaceGeneration;pendingRemoval=marker
                                            }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                                        }.padding(14).frame(width:225,alignment:.leading).background(palette.panel)
                                    }
                                    .contextMenu {
                                        Button(state.text("desktopPlannerRemove"),role:.destructive) {
                                            removalWorkspace=state.proWorkspaceGeneration
                                            pendingRemoval=marker
                                        }
                                    }
                            }
                        }
                    }
                }.frame(height:30)
            }.accessibilityIdentifier("calendar.allDay")
        }
    }

    private func calendarSchedule(_ agenda:DayAgenda,now:Date)->some View {
        let dates=PlannerCalendarGeometry.days(state.plannerDate,mode:calendarMode,calendar:plannerCalendar)
        let flexible=agenda.plans.filter{$0.startMinute==nil}
        let loose=flexible.filter{$0.isOpen}
        let total=agenda.plans.filter{$0.isOpen}.reduce(0){$0+$1.item.minutes}
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                plannerTitle.lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength:0)
                if LocalDay.string(state.plannerDate) <= LocalDay.string(now) {
                    ReviewEntryButton(state: state, date: state.plannerDate, palette: palette, compact: !wide, route: $reviewRoute)
                }
                calendarTools(past:agenda.past)
                Button {state.requestNewActivity()} label:{
                    Image(systemName:"plus").font(.system(size:15,weight:.semibold)).frame(width:18,height:18)
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:34,compact:true))
                 .accessibilityLabel(state.text("desktopPlannerAdd"))
                 .help(state.text("desktopPlannerAdd")+" · ⌘N").disabled(!state.canRequestNewActivity)
            }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:8) {calendarDateNavigation;Spacer(minLength:2);calendarModes}.fixedSize(horizontal:false,vertical:true)
                VStack(alignment:.leading,spacing:8) {calendarDateNavigation;calendarModes}
            }
            HStack(spacing:8) {
                Text(state.plannerDate.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(size:12,weight:.medium)).foregroundStyle(palette.secondary).lineLimit(1)
                if total>0 {Text(state.text("desktopMVPPlanShort")+" · "+state.actualActivityTime(Double(total*60))).font(.system(size:12,weight:.medium).monospacedDigit()).foregroundStyle(palette.secondary).lineLimit(1)}
                if !agenda.past && agenda.remaining<0 {Image(systemName:"exclamationmark.circle").foregroundStyle(palette.secondary).help(state.text("dayOverloadHelp"))}
                Spacer(minLength:0)
                if state.hasPro && !agenda.plans.isEmpty {
                    Button { state.workspaceModal = .calendarCopy } label: {
                        if wide {Label(state.language=="ru" ? "Повторить день":"Repeat day",systemImage:"doc.on.doc").fixedSize()}
                        else {Image(systemName:"doc.on.doc").frame(width:18,height:18)}
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                        .help(state.language == "ru" ? "Скопировать день" : "Copy day")
                        .accessibilityLabel(state.language == "ru" ? "Скопировать день" : "Copy day")
                        .accessibilityIdentifier("calendar.copy")
                }
                Button { state.workspaceModal = .calendarImport } label: {
                    if wide {Label(state.language=="ru" ? "Импорт":"Import",systemImage:"square.and.arrow.down").fixedSize()}
                    else {Image(systemName:"square.and.arrow.down").frame(width:18,height:18)}
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                    .help(state.language == "ru" ? "Импорт календаря .ics" : "Import .ics calendar")
                    .accessibilityLabel(state.language == "ru" ? "Импорт календаря" : "Import calendar")
                    .accessibilityIdentifier("calendar.import")
                Button {showUnscheduled=true} label:{
                    HStack(spacing:6) {
                        Image(systemName:"tray")
                        Text(state.text("desktopPlannerNoTime")).lineLimit(1)
                        if !loose.isEmpty {
                            Text(String(loose.count)).font(.caption.weight(.semibold)).monospacedDigit()
                                .padding(.horizontal,6).padding(.vertical,2).background(palette.selected,in:Capsule())
                        }
                        Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold)).foregroundStyle(palette.secondary)
                    }
                        .font(.system(size:12,weight:.medium))
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28))
                 .popover(isPresented:$showUnscheduled){
                     ScrollView {
                         VStack(alignment:.leading,spacing:12) {
                             Text(state.text("desktopPlannerNoTime")).font(.system(size:19,weight:.semibold)).accessibilityAddTraits(.isHeader)
                             Text(state.text("calendarUntimedHint")).font(.callout).foregroundStyle(palette.secondary)
                                 .fixedSize(horizontal:false,vertical:true)
                             if !loose.isEmpty {
                                 VStack(spacing:4) {
                                     ForEach(loose) {plan in
                                         planRow(plan)
                                         if plan.id != loose.last?.id {Divider()}
                                     }
                                 }
                             }
                             planGroup(flexible.filter{!$0.isOpen},title:"reviewed")
                             Button(action:openWithoutTime) {
                                 Label(state.text("calendarAddUntimed"),systemImage:"plus")
                             }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                                 .disabled(!state.canRequestNewActivity)
                         }.padding(16).frame(width:340,alignment:.leading)
                     }.frame(maxHeight:380).focusellePanelEntrance()
                 }
            }
            calendarMarkerStrip(dates)
            if agenda.plans.contains(where:{$0.isOpen && $0.startMinute != nil && !state.day.canSchedule($0,dayLimit:1440)}) {
                Label(state.text("profileSyncScheduleOverlap"),systemImage:"calendar.badge.exclamationmark")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            let gridKey=calendarMode.rawValue+"|"+(dates.first.map{LocalDay.string($0)} ?? "")
            GeometryReader { available in
                let page = state.hasPro && !agenda.past && state.proSheet?.belongsToCalendar == true ? state.proSheet : nil
                let split = page != nil && available.size.width >= 880
                VStack(spacing:8) {
                    if let page,!split,page != .templates {
                        HStack(spacing:6) {
                            Text(state.language=="ru" ? "Предпросмотр":"Preview").font(.caption).foregroundStyle(palette.secondary)
                            Spacer()
                            Button {
                                compactPreviewGrid=false
                            } label:{Label(state.language=="ru" ? "Список":"List",systemImage:"list.bullet")}
                                .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:!compactPreviewGrid,minimumHeight:30,compact:true))
                            Button {
                                compactPreviewGrid=true;locateRevision += 1
                            } label:{Label(state.language=="ru" ? "Календарь":"Calendar",systemImage:"calendar")}
                                .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:compactPreviewGrid,minimumHeight:30,compact:true))
                        }
                    }
                    if let page,split {
                        HStack(alignment:.top,spacing:12) {
                            calendarGrid(dates:dates,now:now,gridKey:gridKey)
                            proTools(page:page,compact:false).frame(width:min(420,available.size.width*0.43))
                        }
                    } else if let page {
                        ZStack {
                            if page != .templates {
                                calendarGrid(dates:dates,now:now,gridKey:gridKey)
                                    .opacity(compactPreviewGrid ? 1:0).allowsHitTesting(compactPreviewGrid)
                                    .accessibilityHidden(!compactPreviewGrid)
                            }
                            proTools(page:page,compact:true)
                                .opacity(compactPreviewGrid && page != .templates ? 0:1)
                                .allowsHitTesting(!compactPreviewGrid || page == .templates)
                                .accessibilityHidden(compactPreviewGrid && page != .templates)
                        }
                    } else {
                        calendarGrid(dates:dates,now:now,gridKey:gridKey)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                 .animation(reduceMotion ? nil:.focuselle(0.20),value:state.proSheet)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    private func proTools(page:ProPage,compact:Bool)->some View {
        CalendarProTools(state:state,palette:palette,page:page,compact:compact,onPreview:{ draft in
            if let draft,state.proSheet==page,
               draft.input.workspaceGeneration==state.proWorkspaceGeneration,
               LocalDay.string(draft.date)==LocalDay.string(state.plannerDate) {
                if proDraft?.proposal.blocks != draft.proposal.blocks {locateMinute=nil}
                proDraft=draft
            } else if state.proSheet==page {proDraft=nil;locateMinute=nil}
        },onLocate:{minute in
            locateMinute=minute;locateRevision += 1
            if compact {compactPreviewGrid=true}
        })
    }

    // Keep creation, intelligent tools and shelf in the same toolbar. The
    // calendar does not lose a row of vertical space when Pro is enabled.
    private func calendarTools(past:Bool)->some View {
        HStack(spacing:4) {
            if !past && state.hasPro {
                Button {state.openProtection(on:state.plannerDate)} label:{
                    if wide {
                        Label(state.language=="ru" ? "Защита" : "Protection",systemImage:"shield").fixedSize()
                    } else {
                        Image(systemName:"shield").font(.system(size:15,weight:.medium)).frame(width:18,height:18)
                    }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:34,compact:true))
                    .help(state.language=="ru" ? "Защита по расписанию":"Calendar protection")
                    .accessibilityLabel(state.language=="ru" ? "Защита по расписанию":"Calendar protection")
                    .accessibilityIdentifier("calendar.toolbar.protection")
                Menu {
                    Button {state.openPro(.templates)}label:{Label(state.language=="ru" ? "Шаблоны распорядка":"Day templates",systemImage:"square.stack")}
                    Divider()
                    Button {state.openPro(.plan)}label:{Label(state.language=="ru" ? "Подобрать время для целей":"Find time for goals",systemImage:"calendar.badge.clock")}
                    Button {state.openPro(.adapt)}label:{Label(state.language=="ru" ? "Предложить переносы":"Suggest rescheduling",systemImage:"arrow.triangle.2.circlepath")}
                }label:{
                    if wide {
                        Label(state.language=="ru" ? "Планирование" : "Planning",systemImage:"calendar.badge.clock")
                            .font(.callout.weight(.medium)).foregroundStyle(palette.ink)
                            .padding(.horizontal,10).frame(height:34).background(palette.elevated,in:Capsule())
                    } else {
                        Image(systemName:"ellipsis").font(.system(size:16,weight:.semibold)).frame(width:34,height:34)
                            .background(palette.elevated,in:Circle())
                    }
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(state.language=="ru" ? "Планирование и шаблоны":"Planning and templates")
                    .accessibilityLabel(state.language=="ru" ? "Планирование и шаблоны":"Planning and templates")
                    .accessibilityIdentifier("calendar.toolbar.additional")
            }
            Button {state.proSheet=nil;state.plannerCatalogOpen.toggle()} label:{
                Image(systemName:"books.vertical").font(.system(size:15,weight:.medium))
                    .frame(width:18,height:18)
            }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:state.plannerCatalogOpen,minimumHeight:34,compact:true))
                .help(state.text("library")).accessibilityLabel(state.text("library"))
                .accessibilityIdentifier("calendar.toolbar.shelf")
        }.fixedSize()
    }

    private func calendarTool(_ page:ProPage,symbol:String,key:String)->some View {
        Button {state.openPro(page)} label:{
            Image(systemName:symbol).symbolRenderingMode(.monochrome).font(.system(size:15,weight:.medium))
                .foregroundStyle(state.proSheet==page ? palette.buttonInk:palette.ink).frame(width:18,height:18)
        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:state.proSheet==page,minimumHeight:34,compact:true))
            .help(state.text(key)).accessibilityLabel(state.text(key))
            .accessibilityAddTraits(state.proSheet==page ? .isSelected:[])
            .accessibilityIdentifier("calendar.toolbar."+page.rawValue)
    }

    private func calendarGrid(dates:[Date],now:Date,gridKey:String)->some View {
        Group {
            if calendarMode == .month {
                PlannerCalendarMonthGrid(state:state,dates:dates,selected:state.plannerDate,palette:palette,onDate:{ date in
                    state.plannerDate=date;calendarMode = .day
                },onOpen:openCalendarEvent)
            } else {
                PlannerCalendarTimeline(state:state,dates:dates,now:now,palette:palette,selected:state.plannerDate,
                    onDate:{state.plannerDate=$0},onAdded:{plan,date in state.plannerDate=date;state.highlightedPlanID=plan.id},
                    onOpen:openCalendarEvent,onMove:{p,d in state.plannerDate=d;moving=p},
                    onRecord:{p,d in state.plannerDate=d;recording=p},
                    onRemove:{p,d in state.plannerDate=d;removalWorkspace=state.proWorkspaceGeneration;pendingRemoval=p},onDropPlan:dropCalendarPlan,
                    proPreview:state.hasPro && state.proSheet?.belongsToCalendar == true ? proDraft : nil,
                    previewPage:state.proSheet,locateMinute:locateMinute,locateRevision:locateRevision,previewVisible:compactPreviewGrid)
            }
        }.id(gridKey).transition(.opacity)
            .animation(reduceMotion ? nil:.focuselle(0.18),value:gridKey)
    }
    private var calendarModes:some View {
        HStack(spacing:2) {
            ForEach(PlannerCalendarMode.allCases) { mode in
                Button {calendarMode=mode} label:{
                    Text(state.text(mode.key)).font(.system(size:12,weight:calendarMode==mode ? .semibold:.medium))
                        .lineLimit(1).padding(.horizontal,10).frame(height:30)
                        .foregroundStyle(calendarMode==mode ? palette.buttonInk:palette.secondary)
                        .background(calendarMode==mode ? palette.accent:.clear,in:Capsule()).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(calendarMode==mode ? .isSelected:[])
            }
        }.padding(3).background(palette.panel,in:Capsule()).overlay(Capsule().strokeBorder(palette.border,lineWidth:0.7))
            .animation(reduceMotion ? nil:.focuselle(0.20),value:calendarMode)
    }
    private var calendarDateNavigation:some View {
        HStack(spacing:4) {
            Button { shiftCalendar(-1) } label:{Image(systemName:"chevron.left").font(.system(size:12,weight:.semibold)).frame(width:28,height:30)}
                .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.text("desktopPlannerPreviousDay"))
            Button {shiftCalendar(1)} label:{Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).frame(width:28,height:30)}
                .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.text("desktopPlannerNextDay"))
            Button(state.text("todayTitle")) {state.highlightedPlanID=nil;state.plannerDate = .now}.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30))
            Button {showsCalendar=true} label:{
                HStack(spacing:6) {
                    Text(calendarDateTitle).font(.system(size:16,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.72)
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(palette.secondary)
                }.frame(minHeight:30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(state.text("desktopOpenCalendar"))
             .popover(isPresented:$showsCalendar) {
                 PlannerCalendar(state:state,selected:state.plannerDate,palette:palette){date in state.plannerDate=date;showsCalendar=false}.padding(16).focusellePanelEntrance()
             }
        }
    }
    private var calendarDateTitle:String {
        let date=state.plannerDate
        if calendarMode == .month {return date.formatted(.dateTime.locale(state.locale).month(.wide).year())}
        if calendarMode == .week {
            let days=PlannerCalendarGeometry.days(date,mode:.week,calendar:plannerCalendar)
            if let first=days.first,let last=days.last {
                let start=plannerCalendar.isDate(first,equalTo:last,toGranularity:.year) ?
                    first.formatted(.dateTime.locale(state.locale).day().month(.abbreviated)) :
                    first.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).year())
                return start+" – "+last.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).year())
            }
        }
        return date.formatted(.dateTime.locale(state.locale).day().month(.wide).year())
    }
    private func shiftCalendar(_ delta:Int) {
        let period:Calendar.Component=calendarMode == .week ? .weekOfYear:calendarMode == .month ? .month:.day
        if let date=plannerCalendar.date(byAdding:period,value:delta,to:state.plannerDate){state.plannerDate=date}
    }
    private func openCalendarEvent(_ plan:ActivityPlan,_ date:Date) {
        state.plannerDate=date
        if state.day.active?.planID==plan.id {state.screen = .home}
        else if plan.review != nil || (plan.isOpen && plan.elapsed(at: .now)) {
            reviewRoute = EveningReviewRoute(state, date: date, selected: plan.id)
        } else if plan.completedAt != nil {
            if let entry=state.day.history.last(where:{$0.planID==plan.id}){state.openActivityResult(entry)}
        } else {draft=plan}
    }
    private func dropCalendarPlan(_ plan:ActivityPlan,_ date:Date,_ minute:Int)->Bool {
        guard !state.dayError,let updated=PlannerCalendarGeometry.moved(plan,in:state.day,to:date,minute:minute,now:Date()) else {
            calendarNotice=CalendarNotice(text:state.text("plannerCalendarMoveConflict"));return false
        }
        if updated==plan {return true}
        let workspace=state.proWorkspaceGeneration
        guard state.saveCalendarPlan(updated,replacing:plan,dayLimit:1440,workspace:workspace) else {
            calendarNotice=CalendarNotice(text:state.text("daySlotChanged"));return false
        }
        // Keep the viewport stationary after a direct drag; a highlighted
        // selection would trigger an unrelated scroll-to-hour request.
        // Neither the selected day nor the scroll-anchor token changes.
        calendarNotice=CalendarNotice(text:state.text("calendarMoved"),
            undo:CalendarMoveUndo(original:plan,moved:updated),workspace:workspace)
        return true
    }

    private func reverseCalendarMove(_ reversal:CalendarMoveUndo,workspace:UUID) {
        guard workspace==state.proWorkspaceGeneration,
              let restored=reversal.restoring(in:state.day,now:.now),
              state.commitCalendarEdit(restored,workspace:workspace) else {
            calendarNotice=CalendarNotice(text:state.text("daySlotChanged"));return
        }
        calendarNotice=nil
    }

    private struct PlanRowAnchor: Hashable { let id: String }

    private func schedule(_ agenda: DayAgenda) -> some View {
        let flexible = agenda.plans.filter { $0.startMinute == nil && $0.isOpen }
        let split = wide && !state.plannerCatalogOpen && !flexible.isEmpty && contentHeight >= 560 &&
            (!agenda.gaps.isEmpty || agenda.plans.contains { $0.startMinute != nil })
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                plannerTitle.lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if !state.plannerCatalogOpen && (!agenda.plans.isEmpty || agenda.past) {
                    Button { state.requestNewActivity() } label: {
                        ViewThatFits(in: .horizontal) {
                            Label(state.text("desktopPlannerAdd"), systemImage: "plus").fixedSize()
                            Image(systemName: "plus").frame(width: 14)
                        }
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
                        .accessibilityLabel(state.text("desktopPlannerAdd")).help(state.text("desktopPlannerAdd"))
                        .disabled(state.dayError)
                }
            }
            if !agenda.past {
                HStack(spacing:10) {
                    Button { state.openPro(.plan) } label: {
                        HStack(spacing:7) {
                            Image(systemName:"sparkles").font(.system(size:14,weight:.medium))
                            Text(state.text("proSmartPlanTitle")).font(.system(size:13,weight:.semibold))
                            ProBadge(palette:palette)
                        }
                    }.buttonStyle(WorkspaceActionStyle(palette:palette))
                    Button { state.openPro(.adapt) } label: {
                        Image(systemName:"arrow.triangle.2.circlepath").frame(width:18,height:18)
                    }.buttonStyle(WorkspaceActionStyle(palette:palette)).help(state.text("proAdaptiveTitle")).accessibilityLabel(state.text("proAdaptiveTitle"))
                    Spacer()
                    Button { state.openPro(.templates) } label: {
                        Image(systemName:"square.stack").frame(width:18,height:18)
                    }.buttonStyle(WorkspaceActionStyle(palette:palette)).help(state.text("proTemplatesTitle")).accessibilityLabel(state.text("proTemplatesTitle"))
                }
            }
            if contentHeight >= 560 { dateHeader }
            if agenda.plans.contains(where: { $0.isOpen && $0.startMinute != nil && !state.day.canSchedule($0) }) {
                Label(state.text("profileSyncScheduleOverlap"), systemImage: "calendar.badge.exclamationmark")
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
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
                        planGroup(agenda.plans.filter { !$0.isOpen }, title: "reviewed")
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
        Button { state.requestNewActivity() } label: {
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
        let timed = agenda.plans.filter { $0.startMinute != nil && $0.isOpen }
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
        Text(state.text(Screen.planner.titleKey))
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
        let plannedDays = Dictionary(grouping: state.day.scheduledPlans, by: \.day)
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
                let status = plan.review?.outcome.label(state.language == "ru") ?? (active ? state.text("activityRunning") : missed ? (state.language=="ru" ? "По плану":"As planned") : nil)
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
                if plan.isOpen || plan.review != nil { controls }
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state.highlightedPlanID == plan.id ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
    }

    private func plannerActions(_ plan: ActivityPlan, item: Pastime, active: Bool) -> some View {
        let today = Calendar.current.isDateInToday(state.plannerDate)
        let isFuture = plan.day > LocalDay.string(.now)
        let canStart = today && state.canLaunch(item,from:plan)
        return HStack(spacing: 4) {
            if let outcome = plan.review?.outcome {
                Button {
                    showUnscheduled = false
                    reviewRoute = EveningReviewRoute(state, date: state.plannerDate, selected: plan.id)
                } label: { Image(systemName: outcome.symbol) }
                .help(outcome.label(state.language == "ru"))
            } else if plan.completedAt != nil {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 17))
                    .foregroundStyle(palette.success).frame(width: 32, height: 32).accessibilityHidden(true)
            } else if active {
                Button(state.text("desktopMVPOpenActivity")) { state.screen = .home }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            } else {
                Button {
                    showUnscheduled=false
                    moving = plan
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Text(state.text(plan.startMinute == nil ? "desktopPlannerSetTime" : "desktopJourneyMove")).fixedSize()
                        Image(systemName: "calendar.badge.clock")
                    }
                }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                Menu {
                    if canStart {
                        Button(state.text("desktopCatalogStart")) { showUnscheduled=false;state.launch(plan.item, from: plan) }
                    }
                    if !isFuture {
                        Button(state.text("desktopMVPLog")) { showUnscheduled=false; recording = plan }
                    }
                    Button(state.text("editItem")) { showUnscheduled=false; draft = plan }
                    Button(state.text("desktopPlannerRemove"), role: .destructive) { showUnscheduled=false; removalWorkspace=state.proWorkspaceGeneration; pendingRemoval = plan }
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
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }
    @DayState private var minutes = ""
    @DayState private var selectedID = ""
    @DayState private var entryID = UUID().uuidString
    @DayState private var failed = false
    @DayState private var openedWorkspace:UUID
    init(state:AppState,plan:ActivityPlan?) {
        self.state=state;self.plan=plan
        _openedWorkspace=DayState(initialValue:state.proWorkspaceGeneration)
    }
    @FocusState private var inputFocused: Bool

    var body: some View {
        let value = Int(minutes.trimmingCharacters(in: .whitespacesAndNewlines))
        let valid = value.map { ((plan == nil ? 1 : 0)...1440).contains($0) } ?? false
        let item = plan?.item ?? state.pastimes.first { $0.id == selectedID }
        let recordable = plan.map { state.day.canRecordPlan($0, now: Date()) } ?? true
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
                Text(state.language=="ru" ? "Сегодня · "+Date().formatted(.dateTime.locale(state.locale).day().month(.wide)):
                     "Today · "+Date().formatted(.dateTime.locale(state.locale).day().month(.wide)))
                    .font(.caption).foregroundStyle(palette.secondary)
                activityPicker
                if let item, let goal = state.goal(for: item) {
                    Label(goal.title, systemImage: "target").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(state.text("desktopMVPActualMinutes")).font(.system(size: 13, weight: .medium))
                TextField(state.language=="ru" ? "Введите минуты":"Enter minutes",text:$minutes)
                    .proField(palette).focused($inputFocused)
                    .onChange(of:minutes){old,value in
                        if value.count>4 || !value.allSatisfy({$0.isASCII && $0.isNumber}) {minutes=old}
                        failed=false
                    }
                HStack(spacing:6) {
                    ForEach([15,30,45,60],id:\.self) {amount in
                        Button(String(amount)){minutes=String(amount);failed=false}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                    }
                }
                if let plan {
                    Button(state.language=="ru" ? "Как в плане: "+state.minutes(plan.item.minutes):"As planned: "+state.minutes(plan.item.minutes)){
                        minutes=String(plan.item.minutes);failed=false
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                }
            }
            Text(state.text(plan == nil ? "offPlanLogDetail" : "desktopMVPLogDetail"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if failed || !recordable || openedWorkspace != state.proWorkspaceGeneration || (!minutes.isEmpty && !valid) {
                let key = openedWorkspace != state.proWorkspaceGeneration ? "daySlotChanged" : (failed || !recordable) ? (plan == nil ? "failed" : "desktopMVPLogFailed") :
                    (plan == nil ? "desktopGoalTimeInvalid" : "desktopMVPLogInvalid")
                Label(state.text(key), systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(palette.isClassic ? palette.ink : palette.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(state.text("cancel")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:34)).keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveItem")) {
                    guard openedWorkspace==state.proWorkspaceGeneration,recordable,let value,let item else {failed=true;return}
                    let saved = plan.map { state.recordPlannedActivity($0, minutes: value) }
                        ?? state.recordUnplannedActivity(item, minutes: value, entryID: entryID)
                    if saved { dismiss() } else { failed = true }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:34)).keyboardShortcut(.defaultAction)
                    .disabled(!valid || item == nil || !recordable || state.dayError || openedWorkspace != state.proWorkspaceGeneration)
            }
        }.padding(20).frame(minWidth:300,idealWidth:400,maxWidth:400)
            .background(palette.panel).foregroundStyle(palette.ink).tint(palette.accent)
            .workspaceDraftDirty(!minutes.isEmpty || !selectedID.isEmpty)
            .onAppear { inputFocused = plan != nil }
            .onChange(of: selectedID) { inputFocused = true; failed = false }
            .onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
    }

    private var activityPicker: some View {
        let items = state.pastimes.sorted { state.title($0).localizedStandardCompare(state.title($1)) == .orderedAscending }
        let recent = Array(state.day.recentActivities(items, now: .now).prefix(5))
        let ordered=recent+items.filter{!recent.contains($0)}
        return ProChoiceMenu(title:state.text("desktopPlannerSelect"),selection:$selectedID,
            options:ordered.map{($0.id,state.title($0))},palette:palette,
            searchPlaceholder:state.language=="ru" ? "Найти занятие":"Find activity")
    }
}

struct ActivityPlanEditor: View {
    @ObservedObject var state: AppState
    let existing: ActivityPlan?
    let moving: Bool
    let listHeight: CGFloat
    let scheduleFirst: Bool
    let fromCalendarGrid: Bool
    let startsUnscheduled:Bool
    private var manualCalendar:Bool {state.screen == .planner || fromCalendarGrid || scheduleFirst}
    @DayState private var schedulePrimed = false
    @DayState private var openedWorkspace:UUID
    @DayState private var commitFailed=false
    @DayState private var saving=false
    @DayState private var reminderLead: CalendarReminderLead?
    @DayState private var repeatCount=1
    @DayState private var repeatCadence=CalendarRecurrence.Cadence.weekly
    @DayState private var repeatPending:CalendarRecurrence.Pending?
    @DayState private var newPlanID=UUID().uuidString
    @DayState private var date: Date
    @DayState private var hasTime: Bool
    @DayState private var time: String
    @DayState private var showsCalendar = false
    @DayState private var selected: Pastime?
    @DayState private var query: String
    @DayState private var minutes: String
    @DayState private var creatingActivity = false
    @DayState private var draftChanged=false
    @FocusState private var searchFocused: Bool
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: FocusPalette {
        FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
    }

    init(state: AppState, date: Date, existing: ActivityPlan? = nil, item: Pastime? = nil, moving: Bool = false, listHeight: CGFloat = 240, search: String = "", scheduleFirst: Bool = false, initialMinute: Int? = nil,startsUnscheduled:Bool=false) {
        self.state = state
        _openedWorkspace=DayState(initialValue:state.proWorkspaceGeneration)
        _reminderLead=DayState(initialValue:existing.flatMap { state.calendarReminders.override(for: $0.id) })
        self.existing = existing
        self.moving = moving
        self.listHeight = listHeight
        self.scheduleFirst = scheduleFirst
        self.fromCalendarGrid = initialMinute != nil
        self.startsUnscheduled=startsUnscheduled
        _schedulePrimed = DayState(initialValue: initialMinute != nil)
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
        let initialTime = scheduleFirst ? (Self.startSuggestion(state: state, date: date, minutes: item?.minutes ?? 25) ?? PlannerCalendarGeometry.manualGaps(state.day,date:date,now:Date()).first{$0.count>=(item?.minutes ?? 25)}?.lowerBound) : nil
        _hasTime = DayState(initialValue:!startsUnscheduled && (initialMinute != nil || scheduleFirst || existing?.startMinute != nil || proposed != nil))
        _time = DayState(initialValue: plannedTime(existing?.startMinute ?? initialMinute ?? proposed ?? initialTime ?? 9 * 60))
    }

    var body: some View {
        Group {
            if let pending=repeatPending {
                CalendarRepeatPreview(state:state,palette:palette,pending:pending,back:{repeatPending=nil},apply:{applyRepeat(pending)})
            } else {
                VStack(alignment: .leading, spacing: 16) {
            if showsCalendar {
                VStack(alignment:.leading,spacing:16) {
                    heading(state.text("desktopPlannerDate"))
                    PlannerCalendar(state: state, selected: date, palette: palette, earliestDate: Date()) { day in
                        date = day;showsCalendar=false
                    }
                    Button(state.text("back")) { showsCalendar = false }.keyboardShortcut(.cancelAction)
                        .buttonStyle(WorkspaceActionStyle(palette: palette))
                }.transition(.opacity)
            } else if scheduleFirst && !schedulePrimed && selected == nil {
                chooseSchedule.transition(.opacity)
            } else if let selected {
                schedule(selected).transition(.opacity)
            } else {
                chooseActivity.transition(.opacity)
            }
            if !saving && (commitFailed || openedWorkspace != state.proWorkspaceGeneration) {
                Label(state.text("daySlotChanged"),systemImage:"exclamationmark.circle").font(.callout)
                    .foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
                        }
            }
        }.padding(20).frame(minWidth: 300, idealWidth: 500, maxWidth: 500)
            .workspaceDraftDirty(draftChanged)
            .onChange(of:date){_,_ in draftChanged=true}
            .onChange(of:time){_,_ in draftChanged=true}
            .onChange(of:minutes){_,_ in draftChanged=true}
            .onChange(of:hasTime){_,_ in draftChanged=true}
            .onChange(of:selected?.id){_,_ in draftChanged=true}
            .onChange(of:reminderLead){_,_ in draftChanged=true}
            .onChange(of:repeatCount){_,_ in draftChanged=true}
            .onChange(of:repeatCadence){_,_ in draftChanged=true}

            .animation(reduceMotion ? nil:.focuselle(0.22),value:showsCalendar)
            .animation(reduceMotion ? nil:.focuselle(0.18),value:repeatPending != nil)
            .animation(reduceMotion ? nil:.focuselle(0.22),value:schedulePrimed)
            .animation(reduceMotion ? nil:.focuselle(0.22),value:selected?.id)
            .focusellePanelEntrance()
            .onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
            .focuselleSheet(isPresented: $creatingActivity) {
                PastimeEditor(state: state, draft: Pastime(id: UUID().uuidString, category: "work", minutes: 25,
                                                          energy: 1, resource: "none", name: nil)) { pick($0) }
            }
    }

    // The main planner + starts with the time and date, not the catalogue.
    private var chooseSchedule: some View {
        let earliest = PlannerCalendarGeometry.earliestManualMinute(date: date, now: Date())
        let minute = planMinute(time)
        let past = earliest == nil || (hasTime && (minute ?? 0) < (earliest ?? 1440))
        return VStack(alignment: .leading, spacing: 14) {
            heading(state.text("desktopPlannerWhen"))
            dateField
            startField
            if hasTime && planMinute(time) == nil {
                Text(state.text("desktopTimeInvalid")).font(.callout).foregroundStyle(palette.error)
            } else if past {
                Text(state.text("plannerCalendarPastTime")).font(.callout).foregroundStyle(palette.error)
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
                    .disabled(state.dayError || (hasTime && minute == nil) || past)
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
        let assignable = scheduleFirst && schedulePrimed && hasTime ? state.day.plans(on:date).filter { plan in
            plan.startMinute==nil && plan.isOpen && state.day.active?.planID != plan.id &&
            (term.isEmpty || state.title(plan.item).localizedStandardContains(term))
        } : []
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
                if options.isEmpty && assignable.isEmpty {
                    Text(state.text("desktopPlannerNoMatches")).font(.callout).foregroundStyle(palette.secondary)
                        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            if !assignable.isEmpty {
                                Text(state.text("desktopPlannerNoTime")).font(.system(size:12,weight:.semibold)).foregroundStyle(palette.secondary)
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,8).padding(.top,6)
                                ForEach(assignable) { plan in
                                    let minute=planMinute(time)
                                    let candidate=minute.map{ start -> ActivityPlan in var copy=plan;copy.startMinute=start;return copy }
                                    Button {
                                        guard let candidate, !state.dayError, state.day.plans(on:date).contains(plan),PlannerCalendarGeometry.slotAvailable(candidate,in:state.day,date:date,now:Date()) else{return}
                                        if state.saveCalendarPlan(candidate,replacing:plan,dayLimit:1440,workspace:openedWorkspace) {state.plannerDate=date;state.highlightedPlanID=plan.id;dismiss()} else {commitFailed=true}
                                    } label:{
                                        HStack {
                                            activityChoiceLabel(state,item:plan.item,palette:palette,indicator:"calendar.badge.clock")
                                            Text(state.text("dayAssign")).font(.caption).foregroundStyle(palette.secondary)
                                        }
                                    }.buttonStyle(WorkspaceRowStyle(palette:palette))
                                    .disabled(candidate.map{!PlannerCalendarGeometry.slotAvailable($0,in:state.day,date:date,now:Date())} ?? true)
                                }
                            }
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
                Button { if openedWorkspace==state.proWorkspaceGeneration {creatingActivity = true} else {commitFailed=true} } label: { Label(state.text("create"), systemImage: "plus") }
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
        let now = Date()
        let earliest=PlannerCalendarGeometry.earliestManualMinute(date:date,now:now)
        let pastTime=earliest==nil || (hasTime && (plan.startMinute ?? 1440)<(earliest ?? 1440))
        let conflicts = pastTime || !state.day.canEditFuturePlan(plan,replacing:existing,dayLimit:manualCalendar ? 1440:nil,now:now)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(state.text(moving && existing?.startMinute != nil ? "desktopJourneyMoveTitle" : existing == nil || moving ? "desktopPlannerWhen" : "desktopPlannerEdit"))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
                heading(state.title(item))
            }
            if moving {
                HStack(spacing: 8) {
                    dateField
                    let tomorrow = !Calendar.current.isDateInTomorrow(date)
                    Button(state.text(tomorrow ? "todayTomorrow" : "today")) {
                        let calendar = Calendar.current
                        let today = calendar.startOfDay(for: .now)
                        guard let target = calendar.date(byAdding: .day, value: tomorrow ? 1 : 0, to: today) else { return }
                        withAnimation(reduceMotion ? nil : .focuselle(0.18)) { date = target }
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32, compact: true))
                        .fixedSize().accessibilityIdentifier("calendar.move.quickDate")
                }
            } else {
                dateField
                durationField
            }
            startField
            if hasTime {CalendarProtectionHint(state:state,category:item.category,palette:palette)}
            if state.hasPro,let existing,existing==plan,existing.startMinute != nil,!moving {
                Button {
                    let owner=openedWorkspace
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for:.milliseconds(220))
                        guard state.hasPro,state.proWorkspaceGeneration==owner,
                              state.day.scheduledPlans.contains(existing) else{return}
                        state.openProtection(on:date,plan:existing)
                    }
                } label:{Label(state.language=="ru" ? "Защита занятия":"Activity protection",systemImage:"shield")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                    .accessibilityIdentifier("calendar.event.protection")
            }
            if existing==nil && !moving { CalendarRepeatFields(state:state,palette:palette,count:$repeatCount,cadre:$repeatCadence) }
            if hasTime { CalendarReminderOverridePicker(state: state, palette: palette, lead: $reminderLead) }
            if !saving && existing != plan && (conflicts || !validTime) {
                Text(state.text(!validMinutes ? "desktopGoalTimeInvalid" : !validTime ? "desktopTimeInvalid" : pastTime ? "plannerCalendarPastTime":"desktopPlannerOverlap"))
                    .foregroundStyle(palette.error).fixedSize(horizontal: false, vertical: true)
            }
            if !moving, let existing, existing == plan, state.canLaunch(existing.item,from:existing), !saving {
                Button {
                    guard openedWorkspace==state.proWorkspaceGeneration, state.canLaunch(existing.item,from:existing) else {commitFailed=true;return}
                    saving=true
                    state.launch(existing.item,from:existing)
                    if state.day.active?.planID==existing.id {dismiss()} else {saving=false;commitFailed=true}
                } label: {Label(state.text("activityStartAction"),systemImage:"play.fill")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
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
                Image(systemName: "calendar").font(.system(size: 16)).foregroundStyle(palette.accentLabel).accessibilityHidden(true)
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
                .labelsHidden().proField(palette)
        }.frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
    }

    private var startField: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasTime {
                HStack {
                    Text(state.text("desktopPlannerStart")).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 4)
                    Button { hasTime = false } label: {
                        Text(state.text("desktopPlannerNoTime")).font(.system(size:12,weight:.medium))
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:24,compact:true))
                        .accessibilityLabel(state.text("desktopPlannerNoTime"))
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
            guard !saving else{return}
            let now = Date()
            guard state.day.canEditFuturePlan(plan,replacing:existing,dayLimit:manualCalendar ? 1440:nil,now:now) else {commitFailed=true;return}
            if existing==nil && repeatCount>1 {
                repeatPending=CalendarRecurrence.prepare(base:plan,expected:nil,cadence:repeatCadence,count:repeatCount,limit:manualCalendar ? 1440:nil,book:state.day,now:now)
                if repeatPending==nil {commitFailed=true}
                return
            }
            saving=true;commitFailed=false
            if state.saveCalendarPlan(plan,replacing:existing,dayLimit:manualCalendar ? 1440:nil,workspace:openedWorkspace,now:now) {
                state.calendarReminders.setOverride(reminderLead, for: plan.id)
                state.plannerDate = date
                state.highlightedPlanID = plan.id
                dismiss()
                if state.screen != .planner && !Calendar.current.isDateInToday(date) { state.openPlanner() }
            } else {saving=false;commitFailed=true}
        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).keyboardShortcut(.defaultAction).disabled(saving || conflicts || state.dayError || openedWorkspace != state.proWorkspaceGeneration)
            .accessibilityIdentifier("calendar.plan.save")
    }

    private func applyRepeat(_ pending:CalendarRecurrence.Pending) {
        guard !saving,openedWorkspace==state.proWorkspaceGeneration,!state.dayError,
              let next=CalendarRecurrence.apply(pending,book:state.day,now:Date()),
              state.commitCalendarEdit(next,workspace:openedWorkspace) else {repeatPending=nil;commitFailed=true;return}
        saving=true;repeatPending=nil
        for plan in pending.preview.added where plan.startMinute != nil {state.calendarReminders.setOverride(reminderLead,for:plan.id)}
        state.plannerDate=date;state.highlightedPlanID=pending.base.id;dismiss()
        if state.screen != .planner && !Calendar.current.isDateInToday(date) {state.openPlanner()}
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 22, weight: .medium)).accessibilityAddTraits(.isHeader)
    }

    private func pick(_ item: Pastime) {
        var chosen = item
        if let existing, existing.item.id == item.id { chosen.minutes = existing.item.minutes }
        selected = chosen
        minutes = String(chosen.minutes)
        guard existing == nil, !scheduleFirst, !schedulePrimed,!startsUnscheduled else { return }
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
        if let preferred=state.day.availableStart(on:date,minutes:minutes,after:baseline) {return preferred}
        guard state.screen == .planner else{return nil}
        let gaps=PlannerCalendarGeometry.manualGaps(state.day,date:date,now:now)
        for gap in gaps {
            let start=max(baseline,gap.lowerBound)
            if gap.upperBound-start>=minutes {return start}
        }
        return gaps.first{$0.count>=minutes}?.lowerBound
    }

    private func makePlan(_ item: Pastime) -> ActivityPlan {
        let minute = planMinute(time)
        var scheduled = item
        scheduled.minutes = Int(minutes.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return ActivityPlan(id: existing?.id ?? newPlanID, item: scheduled, day: LocalDay.string(date),
                            startMinute: hasTime ? minute : nil)
    }
}

struct PlanTimePicker: View {
    @Binding var time: String
    let palette: FocusPalette
    let hourLabel: String
    let minuteLabel: String
    let inputLabel: String
    @DayState private var lastValidMinute=9 * 60
    private var value: Int { planMinute(time) ?? lastValidMinute }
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
            CalendarTimeInput(text:$time,label:inputLabel,palette:palette,isEnd:false,rounded:true)
                .frame(width:92,height:32)
                .help(inputLabel)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onAppear {if let minute=planMinute(time){lastValidMinute=minute}}
            .onChange(of:time){_,value in if let minute=planMinute(value){lastValidMinute=minute}}
    }
}

// A native field editor updates the actual visible text during typing,
// rather than waiting for SwiftUI's TextField to resign focus.
struct CalendarTimeInput:NSViewRepresentable {
    @Binding var text:String
    let label:String
    let palette:FocusPalette
    let isEnd:Bool
    let rounded:Bool
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSTextField {
        let field=NSTextField(string:text)
        field.delegate=context.coordinator
        field.target=context.coordinator
        field.action=#selector(Coordinator.submit(_:))
        field.isBordered=rounded;field.isBezeled=rounded
        if rounded {field.bezelStyle = .roundedBezel}
        field.drawsBackground=rounded
        field.font=NSFont.monospacedDigitSystemFont(ofSize:15,weight:.medium)
        field.placeholderString="09:00"
        field.setAccessibilityLabel(label)
        field.lineBreakMode = .byClipping
        return field
    }
    func updateNSView(_ field:NSTextField,context:Context) {
        context.coordinator.parent=self
        field.textColor=NSColor(palette.ink)
        if let editor=field.currentEditor() {
            if editor.string != text {
                let position=min(editor.selectedRange.location,text.utf16.count)
                editor.string=text
                editor.selectedRange=NSRange(location:position,length:0)
            }
        } else if field.stringValue != text {field.stringValue=text}
    }
    final class Coordinator:NSObject,NSTextFieldDelegate {
        var parent:CalendarTimeInput
        init(_ parent:CalendarTimeInput){self.parent=parent}
        func controlTextDidChange(_ notification:Notification) {
            guard let field=notification.object as? NSTextField else{return}
            let editor=field.currentEditor()
            let raw=editor?.string ?? field.stringValue
            let formatted=CalendarQuickPlan.formatTyping(raw,previous:parent.text)
            if raw != formatted {
                if let editor {
                    let old=editor.selectedRange.location
                    let cursor=min(formatted.utf16.count,old+max(0,formatted.utf16.count-raw.utf16.count))
                    editor.string=formatted
                    editor.selectedRange=NSRange(location:cursor,length:0)
                } else {field.stringValue=formatted}
            }
            if parent.text != formatted {parent.text=formatted}
        }
        func controlTextDidEndEditing(_ notification:Notification) {
            if let field=notification.object as? NSTextField {commit(field)}
        }
        @objc func submit(_ field:NSTextField){commit(field)}
        private func commit(_ field:NSTextField) {
            let raw=field.currentEditor()?.string ?? field.stringValue
            if let minute=parent.isEnd ? CalendarQuickPlan.endMinute(raw):planMinute(raw) {
                let formatted=CalendarQuickPlan.displayTime(minute)
                if parent.text != formatted {parent.text=formatted}
                if field.stringValue != formatted {field.stringValue=formatted}
            }
        }
    }
}

private struct PlanTimeWheel: View {
    @Binding var selection: Int
    let count:Int
    let label:String
    let palette:FocusPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @DayState private var position:CGFloat
    private let rowHeight:CGFloat=28
    init(selection:Binding<Int>,count:Int,label:String,palette:FocusPalette) {
        _selection=selection;self.count=count;self.label=label;self.palette=palette
        _position=DayState(initialValue:CGFloat(selection.wrappedValue))
    }
    var body:some View {
        PlanWheelFace(position:position,count:count,palette:palette,rowHeight:rowHeight)
            .frame(width:58,height:rowHeight*3)
            .background {
                RoundedRectangle(cornerRadius:7).fill(palette.ink.opacity(0.07)).frame(height:rowHeight)
            }
            .overlay {
                PlanWheelInput(onDelta:shift,onStep:step,onFinish:settle).accessibilityHidden(true)
            }
            .onChange(of:selection){_,value in
                guard PlanWheelMotion.number(position,count:count) != value else{return}
                animate(to:PlanWheelMotion.nearest(value,to:position,count:count))
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(label)
            .accessibilityValue(String(format:"%02d",selection))
            .accessibilityAdjustableAction {direction in
                switch direction {
                case .increment:step(1)
                case .decrement:step(-1)
                @unknown default:break
                }
            }
    }
    private func shift(_ delta:CGFloat) {
        guard delta.isFinite else{return}
        position+=delta
        let value=PlanWheelMotion.number(position,count:count)
        if selection != value {selection=value}
    }
    private func step(_ delta:Int) {
        let target=position.rounded()+CGFloat(delta)
        animate(to:target)
    }
    private func settle(){animate(to:position.rounded())}
    private func animate(to target:CGFloat) {
        withAnimation(reduceMotion ? nil:.spring(response:0.27,dampingFraction:0.86)) {
            position=target
            let value=PlanWheelMotion.number(target,count:count)
            if selection != value {selection=value}
        }
    }
}

// One animatable position represents the whole drum, not three replaced
// labels. The incoming and outgoing digits really travel through the
// center while their size and opacity change continuously.
private struct PlanWheelFace:View,Animatable {
    var position:CGFloat
    let count:Int
    let palette:FocusPalette
    let rowHeight:CGFloat
    var animatableData:CGFloat {get{position}set{position=newValue}}
    var body:some View {
        let base=Int(floor(position))
        ZStack {
            ForEach(-2...2,id:\.self) {offset in
                let index=base+offset
                let distance=CGFloat(index)-position
                let proximity=max(0,1-abs(distance))
                Text(String(format:"%02d",PlanWheelMotion.number(CGFloat(index),count:count)))
                    .font(.system(size:15+6*proximity,weight:proximity>0.72 ? .semibold:.regular,design:.monospaced))
                    .foregroundStyle(palette.ink.opacity(0.42+0.58*proximity))
                    .frame(width:58,height:rowHeight)
                    .offset(y:distance*rowHeight)
                    .opacity(max(0,min(1,1.85-abs(distance))))
            }
        }.frame(width:58,height:rowHeight*3).clipped().allowsHitTesting(false)
    }
}

private struct PlanWheelInput:NSViewRepresentable {
    let onDelta:(CGFloat)->Void
    let onStep:(Int)->Void
    let onFinish:()->Void
    func makeNSView(context:Context)->InputView {let v=InputView();updateNSView(v,context:context);return v}
    func updateNSView(_ view:InputView,context:Context) {
        view.onDelta=onDelta;view.onStep=onStep;view.onFinish=onFinish
    }
    final class InputView:NSView {
        var onDelta:(CGFloat)->Void={_ in}
        var onStep:(Int)->Void={_ in}
        var onFinish:()->Void={}
        private var pending:DispatchWorkItem?
        private var previousY:CGFloat?
        private var didDrag=false
        override var isFlipped:Bool {true}
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func mouseDown(with event:NSEvent) {
            pending?.cancel()
            previousY=convert(event.locationInWindow,from:nil).y
            didDrag=false
        }
        override func mouseDragged(with event:NSEvent) {
            let y=convert(event.locationInWindow,from:nil).y
            if let previousY {
                let delta=y-previousY
                if delta != 0 {didDrag=true;onDelta(-delta/28)}
            }
            previousY=y
        }
        override func mouseUp(with event:NSEvent) {
            let y=convert(event.locationInWindow,from:nil).y
            previousY=nil
            if didDrag {onFinish()}
            else if y<bounds.height/3 {onStep(-1)}
            else if y>bounds.height*2/3 {onStep(1)}
        }
        override func scrollWheel(with event:NSEvent) {
            let delta=event.scrollingDeltaY
            pending?.cancel()
            if event.hasPreciseScrollingDeltas {
                if delta != 0 {onDelta(-delta/28)}
                // AppKit sends natural momentum events after finger-up;
                // snap only once they stop, rather than resetting mid-glide.
                let task=DispatchWorkItem{[weak self] in self?.onFinish()}
                pending=task;DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:task)
            } else if delta != 0 {onStep(delta>0 ? -1:1)}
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
        Image(systemName: indicator).foregroundStyle(selected ? palette.accentLabel : palette.secondary)
            .accessibilityHidden(true)
    }.padding(8).frame(minHeight: 44).contentShape(Rectangle())
        .background(selected ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
}

struct TodayActivityPicker: View {
    @ObservedObject var state: AppState
    var listHeight: CGFloat = 188
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searching: Bool
    @DayState private var showAll = false
    @DayState private var energy: Int?
    @DayState private var maximum: Int?
    @DayState private var skipped: Set<String> = []
    @DayState private var query = ""
    @DayState private var selectedID: String?
    @DayState private var startFailed = false
    @DayState private var openedWorkspace: UUID
    init(state: AppState, listHeight: CGFloat = 188) {
        self.state = state; self.listHeight = listHeight
        _openedWorkspace = DayState(initialValue: state.proWorkspaceGeneration)
    }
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
        }.onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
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
            TextField(state.text("search"), text: $query).proField(palette)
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
        }.id(showAll).scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(height: listHeight).workspacePanel(palette)
    }

    private func actions(_ selected: Pastime?) -> some View {
        HStack(spacing: 8) {
            Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                .buttonStyle(WorkspaceActionStyle(palette: palette, compact: true))
            Button(state.text("activityStartAction")) {
                guard openedWorkspace == state.proWorkspaceGeneration, let selected,
                      state.pastimes.filter({ $0.id == selected.id }) == [selected] else { startFailed = true; return }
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
                .disabled(selected == nil || state.hasOpenInterval || state.day.active != nil || state.dayError ||
                          openedWorkspace != state.proWorkspaceGeneration)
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
                        .disabled(!state.canLaunch(item,now:now))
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
    private struct ShelfDeletion { let item: Pastime; let workspace: UUID }
    @DayState private var deleting: ShelfDeletion?
    @DayState private var linking: Pastime?
    @DayState private var planning: Pastime?
    @DayState private var planningExisting: ActivityPlan?
    @DayState private var showsFilters = false
    @DayState private var selected: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                                let planned = plans.contains { $0.item.id == item.id && $0.isOpen }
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
        .focuselleSheet(item: $editing) { draft in
            PastimeEditor(state: state, draft: draft) { item in
                resetSearch()
                selected = item.id
            }
        }
        .focuselleSheet(item: $linking) { ActivityGoalEditor(state: state, item: $0) }
        .focuselleSheet(item: $planning) { ActivityPlanEditor(state: state, date: state.plannerDate, item: $0, scheduleFirst: true) }
        .focuselleSheet(item: $planningExisting) { plan in
            let now=Date(),day=state.plannerDate
            let gaps=PlannerCalendarGeometry.manualGaps(state.day,date:day,now:now,excludingID:plan.id)
            let minute=gaps.first{$0.count>=plan.item.minutes}?.lowerBound
            ActivityPlanEditor(state:state,date:day,existing:plan,moving:true,initialMinute:minute)
        }
        .alert(state.text("askDelete"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { request in
            Button(state.text("deleteItem"), role: .destructive) {
                if !state.removeShelfItem(request.item, workspace: request.workspace),
                   request.workspace == state.proWorkspaceGeneration {
                    state.activityLaunchNotice = .init(key: "editSnapshotChanged")
                }
            }
            Button(state.text("cancelItem"), role: .cancel) {}
        } message: { request in
            Text(state.title(request.item) + "\n" + state.text("shelfRemoveDetail"))
        }
        .onChange(of: state.proWorkspaceGeneration) { _, _ in
            editing = nil; deleting = nil; linking = nil; planning = nil; planningExisting = nil
            resetSearch()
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
            if expanded { activityDetails(item, planned: planned).transition(.opacity.combined(with:.offset(y:reduceMotion ? 0:-4))) }
        }.animation(reduceMotion ? nil:.focuselle(0.20),value:expanded).padding(.vertical, 4).padding(.horizontal, 8)
            .background(expanded ? palette.elevated : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contextMenu { actions(item) }
    }

    private func addToPlanButton(_ item: Pastime, planned: Bool) -> some View {
        let workspace = state.proWorkspaceGeneration
        let shownDay = LocalDay.string(state.plannerDate)
        let existing=state.day.plans(on:state.plannerDate).first{$0.item.id==item.id && $0.isOpen}
        let action = state.text(existing?.startMinute != nil ? "desktopCatalogAdded" : "desktopCatalogSchedule")
        let addedInk: Color = palette.isClassic || palette.style == .midnight ? palette.buttonInk : palette.success
        let addedFill: Color = palette.isClassic || palette.style == .midnight ? palette.accent : palette.success.opacity(0.12)
        let label = [action, state.title(item), dateLabel].joined(separator: " · ")
        return Button {
            guard workspace == state.proWorkspaceGeneration, shownDay == LocalDay.string(state.plannerDate),
                  state.pastimes.filter({ $0.id == item.id }) == [item] else { return }
            if let existing {
                guard state.day.plans(on: state.plannerDate).contains(existing) else {
                    state.activityLaunchNotice = .init(key: "editSnapshotChanged"); return
                }
                if existing.startMinute != nil {
                    state.highlightedPlanID=existing.id;state.plannerCatalogOpen=false
                } else {planningExisting=existing}
            } else {planning=item}
        } label: {
            Image(systemName: existing?.startMinute != nil ? "checkmark" : "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(existing?.startMinute != nil ? addedInk : palette.ink)
                .frame(width: 32, height: 32)
                .background(existing?.startMinute != nil ? addedFill : palette.elevated, in: Circle())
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
        let workspace = state.proWorkspaceGeneration
        return VStack(alignment: .leading, spacing: 8) {
            if let detail = item.detail, !detail.isEmpty {
                Text(detail).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            if item.resource != "none" || state.goal(for: item) != nil {
                Text([item.resource == "none" ? nil : state.text(item.resource),
                      state.goal(for: item)?.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if state.hasPro && item.name != nil {
                ShelfDurationInsight(state:state,palette:palette,item:item)
            }
            HStack(spacing: 8) {
                Button { if workspace == state.proWorkspaceGeneration { planning = item } } label: {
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
                    Button { if workspace == state.proWorkspaceGeneration { start(item) } } label: { Label(state.text("desktopCatalogStart"), systemImage: "play.fill") }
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
        return state.day.plans(on: state.plannerDate).first { $0.item.id == item.id && $0.isOpen }
    }

    private func start(_ item: Pastime) {
        state.launch(item, from: pendingToday(item))
    }

    private func canStart(_ item: Pastime) -> Bool {
        state.canLaunch(item,from:pendingToday(item))
    }

    private var blockedReason: String {
        state.day.active != nil || state.hasOpenInterval ? "activityInProgress" : "activityLaunchUnavailable"
    }

    private var filterButton: some View {
        let active = filter != "all" || category != "all"
        return Button { showsFilters = true } label: {
            Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .font(.system(size: 15)).foregroundStyle(active ? palette.accentLabel : palette.secondary)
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
                }.padding(16).frame(width: 270).focusellePanelEntrance()
            }
    }

    @ViewBuilder private func actions(_ item: Pastime, includeStart: Bool = true) -> some View {
        let workspace = state.proWorkspaceGeneration
        let favorite = state.day.favorites.contains(item.id)
        if includeStart && Calendar.current.isDateInToday(state.plannerDate) {
            Button(state.text("desktopCatalogStart")) { if workspace == state.proWorkspaceGeneration { start(item) } }.disabled(!canStart(item))
        }
        Button(state.text(favorite ? "removeFavorite" : "addFavorite")) {
            if !state.setShelfPreference(item, favorite: !favorite, workspace: workspace),
               workspace == state.proWorkspaceGeneration { state.activityLaunchNotice = .init(key: "editSnapshotChanged") }
        }.disabled(state.dayError)
        if includeStart {
            Button(state.text("desktopPlannerConfirmAdd")) { if workspace == state.proWorkspaceGeneration { planning = item } }.disabled(state.dayError)
        }
        Button(state.text("desktopPlannerLinkGoal")) { if workspace == state.proWorkspaceGeneration { linking = item } }
            .disabled(state.dayError || state.goals.isEmpty)
        Button(state.text("hide")) {
            if !state.setShelfPreference(item, hidden: true, workspace: workspace),
               workspace == state.proWorkspaceGeneration { state.activityLaunchNotice = .init(key: "editSnapshotChanged") }
        }.disabled(state.dayError || state.day.hidden.contains(item.id))
        if item.name != nil {
            Button(state.text("editItem")) { if workspace == state.proWorkspaceGeneration { editing = item } }.disabled(state.dayError)
            Button(state.text("deleteItem"), role: .destructive) {
                if workspace == state.proWorkspaceGeneration { deleting = .init(item: item, workspace: workspace) }
            }.disabled(state.dayError || state.day.active?.item.id == item.id)
        }
    }
}

private struct ActivityGoalEditor: View {
    @ObservedObject var state: AppState
    let item: Pastime
    @DayState private var goalID: String?
    @DayState private var failed = false
    @DayState private var openedWorkspace: UUID
    @DayState private var originalGoalID: String?
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}

    init(state: AppState, item: Pastime) {
        self.state = state
        self.item = item
        _openedWorkspace = DayState(initialValue: state.proWorkspaceGeneration)
        _originalGoalID = DayState(initialValue: state.day.goalAssignments?[item.id])
        _goalID = DayState(initialValue: state.goal(for: item)?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceModalHeader(title:state.title(item),closeLabel:state.text("cancel"),palette:palette,close:dismiss)
            HStack {Text(state.text("focusGoal")).foregroundStyle(palette.secondary);Spacer();ProChoiceMenu(title:state.text("focusGoal"),selection:$goalID,options:[(String?.none,state.text("goalNoSelection"))]+state.goals.map{(Optional($0.id),$0.title)},palette:palette)}
            if failed || openedWorkspace != state.proWorkspaceGeneration {
                Text(state.text("editSnapshotChanged")).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button(state.text("cancel")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveItem")) {
                    if state.link(item, to: goalID, replacing: originalGoalID, workspace: openedWorkspace) { dismiss() }
                    else { failed = true }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
                    .disabled(state.dayError || openedWorkspace != state.proWorkspaceGeneration)
            }
        }.padding(20).frame(minWidth:300,idealWidth:380,maxWidth:380)
        .workspaceDraftDirty(goalID != originalGoalID)
        .onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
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
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    @DayState var draft: Pastime
    private let initialDraft: Pastime
    @DayState private var goalID: String?
    @DayState private var original:Pastime?
    @DayState private var originalGoalID:String?
    @DayState private var openedWorkspace:UUID
    @DayState private var failed=false
    @FocuselleDismiss var dismiss
    let onSave: (Pastime) -> Void

    init(state: AppState, draft: Pastime, onSave: @escaping (Pastime) -> Void = { _ in }) {
        self.state = state
        self.onSave = onSave
        self.initialDraft=draft
        _draft = DayState(initialValue: draft)
        _goalID = DayState(initialValue: state.goal(for: draft)?.id)
        _original=DayState(initialValue:state.day.own.first{$0.id==draft.id})
        _originalGoalID=DayState(initialValue:state.day.goalAssignments?[draft.id])
        _openedWorkspace=DayState(initialValue:state.proWorkspaceGeneration)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            WorkspaceModalHeader(title:state.text(state.day.own.contains{$0.id==draft.id} ? "editItem":"create"),closeLabel:state.text("cancel"),palette:palette,close:dismiss)
            VStack(alignment:.leading,spacing:6) {
                Text(state.text("name")).font(.system(size:13,weight:.medium))
                TextField(state.text("name"),text:Binding(get:{draft.name ?? ""},set:{draft.name=$0})).proField(palette)
                Text(state.text("details")).font(.system(size:13,weight:.medium))
                TextField(state.text("details"),text:Binding(get:{draft.detail ?? ""},set:{draft.detail=$0})).proField(palette)
            }
            VStack(spacing:8) {
                HStack {
                    Text(state.text("category")).foregroundStyle(palette.secondary);Spacer()
                    ProChoiceMenu(title:state.text("category"),selection:$draft.category,options:activityCategories.map{($0,state.text($0))},palette:palette)
                }
                HStack {
                    Text(state.text("duration")).foregroundStyle(palette.secondary);Spacer()
                    ProChoiceMenu(title:state.text("duration"),selection:$draft.minutes,options:activityDurations.map{($0,state.minutes($0))},palette:palette)
                }
                if !state.goals.isEmpty {
                    HStack {
                        Text(state.text("focusGoal")).foregroundStyle(palette.secondary);Spacer()
                        ProChoiceMenu(title:state.text("focusGoal"),selection:$goalID,options:[(String?.none,state.text("goalNoSelection"))]+state.goals.map{(Optional($0.id),$0.title)},palette:palette)
                    }
                }
            }
            ProDisclosure(title:state.text("desktopMVPActivityDetails"),palette:palette) {
                HStack {
                    Text(state.text("energy")).foregroundStyle(palette.secondary);Spacer()
                    ProChoiceMenu(title:state.text("energy"),selection:$draft.energy,options:levels.indices.map{($0,state.text(levels[$0]))},palette:palette)
                }
                HStack {
                    Text(state.text("resources")).foregroundStyle(palette.secondary);Spacer()
                    ProChoiceMenu(title:state.text("resources"),selection:$draft.resource,options:(["none"]+resources).map{($0,state.text($0))},palette:palette)
                }
            }
            if failed || openedWorkspace != state.proWorkspaceGeneration {
                Text(state.text("daySlotChanged")).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button(state.text("cancelItem")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveItem")) {
                    var item = draft
                    item.name = draft.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let current=state.day.own.filter{$0.id==item.id}
                    guard openedWorkspace==state.proWorkspaceGeneration,
                          current==(original.map{[$0]} ?? []),
                          state.day.goalAssignments?[item.id]==originalGoalID,
                          goalID.map({ id in state.goals.contains{$0.id==id} }) ?? true else {failed=true;return}
                    var next=state.day
                    next.own.removeAll{$0.id==item.id}
                    next.own.insert(item,at:0)
                    var assignments=next.goalAssignments ?? [:]
                    assignments[item.id]=goalID;next.goalAssignments=assignments
                    guard state.commitCalendarEdit(next,workspace:openedWorkspace) else {failed=true;return}
                    onSave(item)
                    dismiss()
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
                    .disabled(state.dayError || openedWorkspace != state.proWorkspaceGeneration || (draft.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(minWidth:300,idealWidth:440,maxWidth:440)
        .workspaceDraftDirty(draft != initialDraft || goalID != originalGoalID)
        .onChange(of: state.proWorkspaceGeneration) { _, _ in dismiss() }
    }
}

struct DayHistory: View {
    @ObservedObject var state: AppState
    @DayState private var category: String?
    @DayState private var loggingUnplanned = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let range = state.reportRange
        let interval = range.interval
        let records = state.day.history.filter { $0.start >= interval.start && $0.start < interval.end }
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
                let todayIncluded = range.contains(day: LocalDay.string(Date(), timeZone: range.calendar.timeZone))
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
                    if total>0 {
                        GeometryReader {proxy in
                            ZStack(alignment:.leading) {
                                Capsule().fill(palette.chartTone(0.24))
                                Capsule().fill(palette.chartTone(0.92)).frame(width:proxy.size.width*plannedTime/total)
                            }
                        }.frame(height:12).accessibilityHidden(true)
                    }
                    HStack(alignment:.top,spacing:16) {
                        originMetric("desktopHistoryPlanned",count:planned.count,seconds:plannedTime,palette:palette,strong:true)
                        originMetric("desktopHistorySpontaneous",count:records.count-planned.count,seconds:max(0,total-plannedTime),palette:palette,strong:false)
                    }
                }.padding(16).workspacePanel(palette, radius: 16)
                if groups.count > 1 {
                    categoryBreakdown(groups, total: total, palette: palette, selected: selected)
                }
                let groupsByDay=Dictionary(grouping:visible){LocalDay.string($0.start,timeZone:range.calendar.timeZone)}
                ForEach(groupsByDay.keys.sorted(by:>),id:\.self) { key in
                    if let entries=groupsByDay[key],let first=entries.first {
                        VStack(alignment:.leading,spacing:10) {
                            HStack {
                                Text(first.start.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.abbreviated)))
                                    .font(.callout.weight(.semibold))
                                Spacer(minLength:4)
                                Text(state.actualActivityTime(entries.reduce(0){$0+$1.duration}))
                                    .font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(palette.secondary)
                            }
                            Divider().overlay(palette.border)
                            ForEach(entries) { entry in
                                HStack(spacing:10) {
                                    ActivityIcon(item: entry.item, palette: palette)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(state.title(entry.item)).font(.system(size:14,weight:.medium))
                                            .fixedSize(horizontal:false,vertical:true)
                                        let date = entry.loggedMinutes == nil
                                            ? entry.start.formatted(.dateTime.locale(state.locale).hour().minute())
                                            : state.text("desktopGoalTimeManual")
                                        let source=state.text(entry.planID == nil ? "desktopHistorySpontaneous":"desktopHistoryPlanned")
                                        Text(date+" · "+source).font(.caption).foregroundStyle(palette.secondary)
                                        if let goal=state.goals.first(where:{$0.id==entry.goalID}) {
                                            Label(goal.title,systemImage:"target").font(.caption).foregroundStyle(palette.secondary)
                                        }
                                    }
                                    Spacer(minLength:4)
                                    Text(state.actualActivityTime(entry.duration)).font(.system(size:14,weight:.medium)).monospacedDigit().fixedSize()
                                }.padding(.vertical,3)
                                if entry.id != entries.last?.id {Divider().overlay(palette.border)}
                            }
                        }.padding(14).workspacePanel(palette,radius:14)
                    }
                }
            }
        }
        .focuselleSheet(isPresented: $loggingUnplanned,width:400,height:460,confirmOnBackdrop:false) { PlanLogEditor(state: state, plan: nil) }
        .onChange(of: range.start) { _, _ in category = nil }
        .onChange(of: range.end) { _, _ in category = nil }
        .onChange(of: state.proWorkspaceGeneration) { _, _ in category = nil }
    }

    private func originMetric(_ key:String,count:Int,seconds:Double,palette:FocusPalette,strong:Bool)->some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:6) {
                Circle().fill(palette.chartTone(strong ? 0.92:0.24)).frame(width:8,height:8)
                Text(state.text(key)).foregroundStyle(palette.secondary)
                Text(String(count)).foregroundStyle(palette.muted).monospacedDigit()
            }.font(.caption)
            Text(state.actualActivityTime(seconds)).font(.system(size:18,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,alignment:.leading)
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

/// Flat proportional bars have the same quantitative meaning as the legend.
private struct DurationBar: View {
    let share:Double
    let palette:FocusPalette
    var body:some View {
        GeometryReader { proxy in
            ZStack(alignment:.leading) {
                Capsule().fill(palette.elevated)
                Capsule().fill(palette.chartTone(0.86)).frame(width:proxy.size.width*min(1,max(0,share)))
            }
        }.frame(height:9).accessibilityHidden(true)
    }
}
