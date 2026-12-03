import SwiftUI
import Charts

struct StorageStatusView: View {
    @ObservedObject var state: AppState
    var body: some View {
        if let error = state.storageError {
            VStack(alignment: .leading, spacing: 8) {
                Label(state.text("storageErrorTitle"), systemImage: "exclamationmark.triangle")
                Text(error).font(.caption).textSelection(.enabled)
                Button(state.text("retryStorage")) { state.retryStorage() }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        } else if state.restoredSession {
            Label(state.text("restoredSession"), systemImage: "pause.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct TaskRows: View {
    @ObservedObject var state: AppState
    var inline = false
    @PlannerState<FocusTask?> private var pendingDeletion = nil
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.periodTasks.isEmpty {
                Label(state.text(state.reportRange.count == 1 ? "noTasks" : "rangeNoTasks"), systemImage: "checklist")
                    .font(.system(size: 13)).foregroundStyle(.secondary).padding(.vertical, 18)
            }
            ForEach(inline ? state.periodTasks.filter { !$0.isCompleted } + state.periodTasks.filter(\.isCompleted) : state.periodTasks) { task in
                VStack(alignment: .leading, spacing: 10) {
                    Button { state.editingTask = task } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(task.title).strikethrough(task.isCompleted)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                .fixedSize(horizontal: false, vertical: true)
                            let names = state.goals.filter { $0.taskIDs.contains(task.id) }.map(\.title)
                            if !names.isEmpty { Text(names.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                            if !task.details.isEmpty { Text(task.details).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(state.text("editTask"))
                    HStack(spacing: 10) {
                        if !task.isCompleted {
                            let linked = state.goals.filter { $0.taskIDs.contains(task.id) }
                            if linked.count > 1 && state.inferredGoal(for: task) == nil {
                                Menu {
                                    ForEach(linked) { goal in Button(goal.title) { state.startTask(task, goal: goal) } }
                                } label: { Label(state.text("focus"), systemImage: "play.fill").font(.caption) }
                                    .menuStyle(.borderlessButton).fixedSize().disabled(!state.storageReady)
                            } else {
                                Button { state.startTask(task) } label: {
                                    Label(state.text(state.currentTaskID == task.id && state.timer.isRunning ? "pause" : "focus"),
                                          systemImage: state.currentTaskID == task.id && state.timer.isRunning ? "pause.fill" : "play.fill")
                                        .font(.system(size: 11, weight: .medium))
                                }.buttonStyle(.bordered).disabled(!state.storageReady)
                            }
                        }
                        Spacer(minLength: 4)
                        TaskTimeCompletionControl(state: state, task: task)
                    }
                }
                .padding(.horizontal, inline ? 0 : 12).padding(.vertical, 10)
                .background(inline ? Color.clear : state.visualStyle == .focuselle ? palette.background : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: palette.radius(12)))
                .contentShape(RoundedRectangle(cornerRadius: palette.radius(12)))
                .contextMenu {
                    Button(state.text("focusOnTask")) { state.chooseTask(task) }
                        .disabled(task.isCompleted || state.timer.isRunning || state.hasProgress || !state.storageReady)
                    Button(state.text("editTask")) { state.editingTask = task }
                    Divider()
                    Button(state.text("deleteTask"), role: .destructive) { pendingDeletion = task }
                }
            }
        }
        .confirmationDialog(state.text("deleteTask"), isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible) {
            if let task = pendingDeletion {
                Button(state.text("deleteTask"), role: .destructive) { state.deleteTask(task); pendingDeletion = nil }
            }
            Button(state.text("cancel"), role: .cancel) { pendingDeletion = nil }
        } message: { Text(state.text("deleteTaskDetail")) }
    }
}

struct TaskEditorView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    @PlannerState<FocusTask> private var draft: FocusTask
    @PlannerState<Set<String>> private var goalIDs: Set<String>
    init(state: AppState, task: FocusTask) {
        self.state = state
        _draft = PlannerState(initialValue: task)
        let existing = state.goals.filter { $0.taskIDs.contains(task.id) }.map(\.id)
        let proposed = state.tasks.contains { $0.id == task.id } ? [] : state.suggestedTaskGoal.map { [$0.id] } ?? []
        _goalIDs = PlannerState(initialValue: Set(existing + proposed))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(state.text(state.tasks.contains { $0.id == draft.id } ? "editTask" : "newTask"))
                .font(.system(size: 24, weight: .semibold, design: .rounded))
            Text(state.text("taskTitle")).font(.caption).foregroundStyle(.secondary)
            TextField(state.text("taskTitle"), text: $draft.title).textFieldStyle(.roundedBorder)
            if !state.goals.isEmpty {
                HStack {
                    Text(state.text("goals")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        ForEach(state.goals) { goal in
                            Toggle(goal.title, isOn: Binding(get: { goalIDs.contains(goal.id) }, set: { selected in
                                if selected { goalIDs.insert(goal.id) } else { goalIDs.remove(goal.id) }
                            }))
                        }
                    } label: {
                        Text(goalIDs.isEmpty ? state.text("workspaceNoGoal") : state.goals.filter { goalIDs.contains($0.id) }.map(\.title).joined(separator: ", "))
                            .lineLimit(1)
                    }.menuStyle(.borderlessButton).frame(maxWidth: 280)
                }
            }
            Text(state.text("taskDescription")).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $draft.details).font(.body).scrollContentBackground(.hidden)
                .padding(10).frame(height: 140)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: palette.radius(12)))
                .overlay(RoundedRectangle(cornerRadius: palette.radius(12)).strokeBorder(Color.primary.opacity(0.08)))
                .accessibilityLabel(state.text("taskDescription"))
            if let error = state.storageError {
                Text(error).font(.caption).foregroundStyle(.red)
                Button(state.text("retryStorage")) { state.retryStorage() }
            }
            HStack {
                Spacer()
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(state.text("saveTask")) {
                    if state.saveTask(draft, goalIDs: goalIDs) { dismiss() }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.storageReady)
            }
        }.padding(28).frame(width: 440)
            .background(palette.background)
            .tint(palette.accent)
            .preferredColorScheme(state.theme.scheme).environment(\.locale, state.locale)
    }
}

struct StatisticsView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }
    private var insights: FocusInsights { state.reportInsights }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                metric("timer", title: "focusTime", value: duration(insights.totalSeconds))
                metric("checkmark.circle", title: "completedSessions", value: "\(insights.completedCount)")
                metric("calendar", title: "activeDays", value: "\(insights.activeDays) / \(state.reportRange.count)")
            }
            VStack(alignment: .leading, spacing: 18) {
                Text(state.text("focusByDay")).font(.system(size: 17, weight: .semibold))
                Chart(insights.days) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value(state.text("minutes"), day.completedSeconds / 60))
                        .foregroundStyle(by: .value("Status", state.text("completedSessions")))
                        .cornerRadius(3)
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value(state.text("minutes"), day.interruptedSeconds / 60))
                        .foregroundStyle(by: .value("Status", state.text("interruptedSessions")))
                        .cornerRadius(3)
                }
                .chartForegroundStyleScale([state.text("completedSessions"): palette.accent,
                                            state.text("interruptedSessions"): palette.accent.opacity(0.30)])
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: state.reportRange.count <= 7 ? 1 : max(1, state.reportRange.count / 6))) {
                        AxisValueLabel(format: .dateTime.locale(state.locale).day().month(.abbreviated))
                    }
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .chartYScale(domain: 0...max(10, (insights.days.map(\.totalSeconds).max() ?? 0) / 60 * 1.15))
                .frame(height: 200)
                if insights.sessions.isEmpty {
                    Text(state.text("noInsights")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Text(state.text("insightsMethod")).font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(22).background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(20)))
                .overlay(RoundedRectangle(cornerRadius: palette.radius(20)).strokeBorder(palette.border))
            if !insights.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    Text(state.text("timeByTask")).font(.system(size: 17, weight: .semibold))
                    ForEach(Array(insights.tasks.prefix(5))) { task in
                        VStack(spacing: 8) {
                            HStack {
                                Text(task.title ?? state.text("withoutTask")).lineLimit(1)
                                Spacer()
                                Text(duration(task.seconds)).monospacedDigit().foregroundStyle(.secondary)
                            }.font(.system(size: 12))
                            GeometryReader { geometry in
                                Capsule().fill(palette.accent.opacity(0.08))
                                Capsule().fill(palette.accent.opacity(0.7))
                                    .frame(width: geometry.size.width * (insights.totalSeconds > 0 ? task.seconds / insights.totalSeconds : 0))
                            }.frame(height: 5)
                        }
                    }
                }.padding(22).background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(20)))
            }
            SessionHistoryView(state: state)
        }
    }
    private func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if seconds > 0 && minutes == 0 { return "< 1 " + state.text("minutes") }
        return minutes >= 60 ? "\(minutes / 60) \(state.text("hoursShort")) \(minutes % 60) \(state.text("minutes"))" : "\(minutes) \(state.text("minutes"))"
    }
    private func metric(_ icon: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(state.text(title), systemImage: icon).font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(2).frame(height: 28, alignment: .topLeading)
            Text(value).font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(14)))
    }
}

struct SessionHistoryView: View {
    @ObservedObject var state: AppState
    private var sessions: [FocusSession] { state.periodSessions.reversed() }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(state.text("sessionHistory")).font(.title2)
            if sessions.isEmpty { Text(state.text("noSessions")).foregroundStyle(.secondary) }
            ForEach(sessions) { session in
                VStack(alignment: .leading, spacing: 7) {
                    Text(session.taskTitle ?? session.goalTitle ?? state.text("withoutTask")).font(.headline)
                    Text(session.startedAt.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).hour().minute()))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(state.text(session.isManual ? "taskTimeManual" : (session.status == "completed" ? "completed" : "interrupted")))
                        Spacer()
                        Text(String(format: "%.1f", session.focusSeconds / 60) + " " + state.text("minutes"))
                            .monospacedDigit()
                    }.font(.callout).foregroundStyle(.secondary)
                }
                Divider()
            }
        }
    }
}

// Explicit wrapper alias keeps the Command Line Tools build independent of SDK macros.
private typealias PlannerState<Value> = SwiftUI.State<Value>

struct GoalsView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var tracker: ActivityTracker
    init(state: AppState) { self.state = state; self.tracker = state.activity }
    @PlannerState<PersonalGoal?> private var editing = nil
    @PlannerState<PersonalGoal?> private var deleting = nil
    @PlannerState<Bool> private var explaining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Text(state.text("goals")).font(.system(size: 18, weight: .semibold))
                Button { explaining = true } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel(state.text("goalTimeSource"))
                    .popover(isPresented: $explaining) { Text(state.text("goalTimeSource")).font(.callout).padding(18).frame(width: 280) }
                Spacer()
                Button { editing = PersonalGoal(title: "") } label: {
                    Label(state.text("newGoal"), systemImage: "plus")
                }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).disabled(!state.storageReady)
            }
            if state.goals.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(state.text("workspaceGoalPrompt")).font(.system(size: 15, weight: .medium))
                    Text(state.text("workspaceGoalDetail")).font(.callout).foregroundStyle(.secondary)
                    Button(state.text("newGoal")) { editing = PersonalGoal(title: "") }
                        .buttonStyle(.borderedProminent).disabled(!state.storageReady)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 20) {
                    ForEach(state.goals) { goal in goalRow(goal, now: context.date) }
                }
            }
        }
        .sheet(item: $editing) { GoalEditorView(state: state, goal: $0) }
        .confirmationDialog(state.text("deleteGoal"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible) {
            if let goal = deleting {
                Button(state.text("deleteGoal"), role: .destructive) { state.deleteGoal(goal); deleting = nil }
            }
            Button(state.text("cancel"), role: .cancel) { deleting = nil }
        } message: { Text(state.text("deleteGoalDetail")) }
    }

    private func goalRow(_ goal: PersonalGoal, now: Date) -> some View {
        let progress = GoalProgress(goal: goal, tasks: state.tasks, sessions: state.goalSessions, activity: state.goalActivity, now: now, reporting: state.reportRange)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: state.reportPeriod == .today && goal.period == .day && progress.seconds >= Double(goal.targetMinutes) * 60 ? "checkmark.circle.fill" : "target")
                .font(.system(size: 20)).foregroundStyle(.secondary).padding(.top, 1)
            VStack(alignment: .leading, spacing: 9) {
                Button { editing = goal } label: {
                    Text(goal.title).font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(state.text("editGoal")).disabled(!state.storageReady)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        period(goal)
                        Spacer(minLength: 8)
                        time(progress, goal: goal)
                    }
                    VStack(alignment: .leading, spacing: 5) { period(goal); time(progress, goal: goal) }
                }
                if state.reportPeriod == .today && goal.period == .day {
                    ProgressView(value: min(progress.seconds, Double(goal.targetMinutes) * 60), total: Double(goal.targetMinutes) * 60)
                        .accessibilityLabel(goal.title)
                }
                Text(String(format: state.text("goalCompletedTasks"), locale: state.locale, progress.completedTasks, progress.totalTasks))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                if !goal.applicationIDs.isEmpty {
                    Button { editing = goal } label: {
                        Label(state.text(tracker.enabled && !tracker.error && !goal.applicationIDs.subtracting(tracker.ledger.excluded).isEmpty ? "goalAutoOn" : "goalAutoPaused"), systemImage: "bolt.fill")
                    }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    Button { state.startGoal(goal) } label: {
                        Label(state.text(state.currentGoalID == goal.id && state.timer.phase == .focus && state.timer.isRunning ? "pause" : "goalFocusAction"),
                              systemImage: state.currentGoalID == goal.id && state.timer.phase == .focus && state.timer.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .medium))
                    }.buttonStyle(.bordered).fixedSize().disabled(!state.storageReady)
                    Menu {
                        Button(state.text("editGoal")) { editing = goal }
                        Button(state.text("deleteGoal"), role: .destructive) { deleting = goal }
                    } label: { Text(state.text("editGoal")).font(.system(size: 11)) }
                        .menuStyle(.borderlessButton).fixedSize().disabled(!state.storageReady)
                    Spacer(minLength: 0)
                }.padding(.top, 3)
            }
        }
    }

    private func period(_ goal: PersonalGoal) -> some View {
        Text(String(format: state.text(goal.period == .day ? "rangeGoalDailyRate" : "rangeGoalWeeklyRate"), locale: state.locale, goal.targetMinutes))
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
    }
    private func time(_ progress: GoalProgress, goal: PersonalGoal) -> some View {
        Text(state.reportPeriod == .today && goal.period == .day ? "\(Int(progress.seconds / 60)) / \(goal.targetMinutes) \(state.text("minutes"))" : "\(Int(progress.seconds / 60)) \(state.text("minutes"))")
            .font(.system(size: 12, weight: .medium)).monospacedDigit().fixedSize()
    }
}

struct HomeView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            GoalPlanView(state: state)
            Divider()
            GoalsView(state: state)
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(state.text("workspaceTasks")).font(.system(size: 18, weight: .semibold))
                    Text("\(state.periodTasks.filter(\.isCompleted).count)/\(state.periodTasks.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button { state.newTask() } label: { Label(state.text("addTask"), systemImage: "plus").font(.system(size: 12)) }
                        .buttonStyle(.plain).help(state.text("newTask"))
                        .accessibilityLabel(state.text("newTask")).disabled(!state.storageReady)
                }
                Text(state.text("taskTimeHint")).font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Image(systemName: "plus").foregroundStyle(.secondary)
                    TextField(state.suggestedTaskGoal.map { String(format: state.text("goalAddTaskContext"), locale: state.locale, $0.title) } ?? state.text("workspaceAddTask"), text: $state.taskDraft).textFieldStyle(.plain)
                        .onSubmit(addTask).disabled(!state.storageReady)
                    if !state.taskDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(action: addTask) { Image(systemName: "arrow.up.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel(state.text("addTask")).disabled(!state.storageReady)
                    }
                }.padding(12).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                TaskRows(state: state, inline: true)
            }
        }
    }

    private func addTask() {
        state.addTask(title: state.taskDraft)
        if state.storageError == nil { state.taskDraft = "" }
    }
}

struct ReviewView: View {
    @ObservedObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Label(state.text("workspaceFocusHistory"), systemImage: "timer")
                .font(.system(size: 18, weight: .semibold))
            StatisticsView(state: state)
            Divider()
            Text(state.text("activity")).font(.system(size: 18, weight: .semibold))
            ActivityView(state: state, tracker: state.activity)
        }
    }
}

struct GoalEditorView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var tracker: ActivityTracker
    @PlannerState<Bool> private var choosingApps = false
    @PlannerState<String> private var siteDraft = ""
    @PlannerState<String?> private var siteError = nil
    @Environment(\.dismiss) private var dismiss
    @PlannerState<PersonalGoal> private var draft: PersonalGoal

    init(state: AppState, goal: PersonalGoal) {
        self.state = state
        self.tracker = state.activity
        _draft = PlannerState(initialValue: goal)
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            Text(state.text(state.goals.contains { $0.id == draft.id } ? "editGoal" : "newGoal"))
                .font(.title2.weight(.semibold))
            TextField(state.text("goalTitle"), text: $draft.title).textFieldStyle(.roundedBorder)
                .accessibilityLabel(state.text("goalTitle"))
            Picker(state.text("goalPeriod"), selection: $draft.period) {
                Text(state.text("goalDaily")).tag(PersonalGoal.Period.day)
                Text(state.text("goalWeekly")).tag(PersonalGoal.Period.week)
            }.pickerStyle(.segmented)
            HStack {
                Text(state.text("goalTarget"))
                TextField("", value: $draft.targetMinutes, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 80)
                    .accessibilityLabel(state.text("goalTarget"))
                Text(state.text("minutes")).foregroundStyle(.secondary)
            }
            Text(state.text("goalTargetRange")).font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(state.text("goalAutomatic")).font(.headline)
                    Spacer()
                    Button(state.text("goalSelectApps")) { choosingApps = true }
                        .popover(isPresented: $choosingApps) {
                            GoalApplicationPicker(state: state, goalID: draft.id, selection: $draft.applicationIDs)
                        }
                }
                Text(state.text("goalAutomaticDetail")).font(.caption).foregroundStyle(.secondary)
                if !draft.applicationIDs.isEmpty {
                    Text(draft.applicationIDs.sorted().map(ActivityView.name).joined(separator: ", "))
                        .font(.callout).lineLimit(2)
                    if !tracker.enabled {
                        Button(state.text("goalEnableTracking")) { tracker.setTrackingEnabled(true) }
                        Text(state.text("goalTrackingConsent")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(state.text("goalSites")).font(.headline)
                HStack {
                    TextField("example.com", text: $siteDraft).textFieldStyle(.roundedBorder).onSubmit(addSite)
                    Button(state.text("addTask"), action: addSite).disabled(siteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(draft.siteHosts.sorted(), id: \.self) { host in
                    HStack {
                        Text(host).font(.callout)
                        Spacer()
                        Button { draft.siteHosts.remove(host) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                            .accessibilityLabel(state.text("deleteTask") + " " + host)
                    }
                }
                if let siteError { Text(siteError).font(.caption).foregroundStyle(.red) }
                Text(state.text("goalSitesDetail")).font(.caption).foregroundStyle(.secondary)
                if !draft.siteHosts.isEmpty {
                    BrowserSetupView(browser: state.browser, state: state, compact: true)
                }
            }
            DisclosureGroup(state.text("goalOptionalTasks")) {
            VStack(alignment: .leading, spacing: 10) {
            if state.tasks.isEmpty {
                Text(state.text("goalCreateTasksFirst")).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(state.tasks) { task in
                            Toggle(isOn: Binding(get: { draft.taskIDs.contains(task.id) }, set: { selected in
                                if selected { draft.taskIDs.insert(task.id) } else { draft.taskIDs.remove(task.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(task.title)
                                    Text(task.plannedDay).font(.caption).foregroundStyle(.secondary)
                                }
                            }.toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }.frame(maxHeight: 220)
            }
            Text(state.text("goalRelinkDetail")).font(.caption).foregroundStyle(.secondary)
            }
            }.font(.callout)
            if let error = state.storageError { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveTask")) { if state.saveGoal(draft) { dismiss() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!state.storageReady || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || !(1...10080).contains(draft.targetMinutes))
            }
        }.padding(24)
        }.frame(width: 440).frame(maxHeight: 740)
            .preferredColorScheme(state.theme.scheme).environment(\.locale, state.locale)
    }
    private func addSite() {
        guard let host = WebsiteHost.normalize(siteDraft) else { siteError = state.text("goalSiteInvalid"); return }
        if let owner = state.goals.first(where: { $0.id != draft.id && $0.siteHosts.contains(host) }) {
            siteError = String(format: state.text("goalSiteOwned"), locale: state.locale, owner.title); return
        }
        draft.siteHosts.insert(host); siteDraft = ""; siteError = nil
    }

}


struct GoalApplicationPicker: View {
    @ObservedObject var state: AppState
    var goalID: String
    @Binding var selection: Set<String>
    @PlannerState<String> private var search = ""
    @PlannerState<[String]> private var apps: [String] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(state.text("goalSelectApps")).font(.headline)
                Spacer()
                Button(state.text("done")) { dismiss() }
            }
            TextField(state.text("goalSearchApps"), text: $search).textFieldStyle(.roundedBorder)
            Text(state.text("goalOneAppOneGoal")).font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(apps.filter { search.isEmpty || ActivityView.name($0).localizedCaseInsensitiveContains(search) }, id: \.self) { id in
                        let owner = state.goals.first { $0.id != goalID && $0.applicationIDs.contains(id) }
                        let excluded = state.activity.ledger.excluded.contains(id)
                        Toggle(isOn: Binding(get: { selection.contains(id) }, set: { value in
                            if value { selection.insert(id) } else { selection.remove(id) }
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ActivityView.name(id))
                                if let owner { Text(owner.title).font(.caption).foregroundStyle(.secondary) }
                                if excluded { Text(state.text("goalAppExcluded")).font(.caption).foregroundStyle(.secondary) }
                            }
                        }.toggleStyle(.checkbox).disabled(owner != nil || (excluded && !selection.contains(id)))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
        }.padding(18).frame(width: 340, height: 420)
            .onAppear { apps = installedApps() }
    }

    private func installedApps() -> [String] {
        var ids = selection.union(state.activity.ledger.days.values.flatMap { $0.applications.keys })
        for path in ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for url in urls where url.pathExtension == "app" {
                if let id = Bundle(url: url)?.bundleIdentifier { ids.insert(id) }
            }
        }
        return ids.subtracting(ActivityLedger.ignoredAppIDs).sorted { ActivityView.name($0).localizedCaseInsensitiveCompare(ActivityView.name($1)) == .orderedAscending }
    }
}

struct SharedRangePicker: View {
    @ObservedObject var state: AppState
    @PlannerState<Bool> private var customOpen = false
    @PlannerState<Date> private var start = Date()
    @PlannerState<Date> private var end = Date()
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                ForEach(ReportPeriod.allCases, id: \.self) { period in
                    Button {
                        if period == .custom {
                            start = state.reportRange.start; end = state.reportRange.end
                            customOpen = true
                        } else { state.selectReportPeriod(period) }
                    } label: {
                        Text(state.text(period.textKey)).font(.system(size: 12, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .foregroundStyle(state.reportPeriod == period ? palette.buttonInk : palette.ink)
                            .background(state.reportPeriod == period ? palette.accent : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(state.reportPeriod == period ? .isSelected : [])
                }
            }.padding(4).background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
                .frame(maxWidth: 420)
            Label(rangeTitle, systemImage: "calendar").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .popover(isPresented: $customOpen) {
            VStack(alignment: .leading, spacing: 18) {
                Text(state.text("rangeCustomTitle")).font(.headline)
                DatePicker(state.text("rangeFrom"), selection: $start, displayedComponents: .date)
                DatePicker(state.text("rangeTo"), selection: $end, displayedComponents: .date)
                if end < start { Text(state.text("rangeInvalid")).font(.caption).foregroundStyle(.red) }
                HStack {
                    Button(state.text("cancel")) { customOpen = false }
                    Spacer()
                    Button(state.text("rangeApply")) {
                        state.selectReportRange(start: start, end: end); customOpen = false
                    }.buttonStyle(.borderedProminent).disabled(end < start)
                }
            }.datePickerStyle(.field).padding(22).frame(width: 300).environment(\.locale, state.locale)
        }
    }

    private var rangeTitle: String {
        let format = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(state.locale)
        let range = state.reportRange
        if range.count == 1 { return range.start.formatted(format) }
        return range.start.formatted(format) + " – " + range.end.formatted(format)
    }
}


struct TaskTimeCompletionControl: View {
    @ObservedObject var state: AppState
    var task: FocusTask
    @PlannerState<String> private var minutes = ""
    @PlannerState<String?> private var error = nil

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 6) {
                TextField(String(Int(ceil(state.taskFocusSeconds(task) / 60))), text: $minutes)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.center).frame(width: 50)
                    .accessibilityLabel(state.text("taskTimeTotal"))
                    .help(state.text("taskTimeHelp")).onSubmit { save(complete: false) }
                Text(state.text("minutes")).font(.caption).foregroundStyle(.secondary)
                Button {
                    if task.isCompleted { state.toggleTask(task) }
                    else { save(complete: true) }
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19)).frame(width: 30, height: 30)
                }.buttonStyle(.plain).help(state.text(task.isCompleted ? "markIncomplete" : "taskTimeComplete"))
                    .accessibilityLabel(state.text(task.isCompleted ? "markIncomplete" : "taskTimeComplete"))
            }.disabled(!state.storageReady)
            if let error { Text(error).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 180, alignment: .trailing) }
        }
    }

    private func save(complete: Bool) {
        let input = minutes.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: Double?
        if input.isEmpty { value = nil }
        else if let parsed = Double(input.replacingOccurrences(of: ",", with: ".")) { value = parsed }
        else { error = state.text("taskTimeInvalid"); return }
        if !complete && value == nil { return }
        error = state.recordTaskTime(task, totalMinutes: value, complete: complete)
        if error == nil { minutes = "" }
    }
}

struct FocusTodaySummary: View {
    @ObservedObject var state: AppState
    private var sessions: [FocusSession] { state.goalSessions.filter { $0.localDay == LocalDay.string(Date()) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(state.text("focusToday")).font(.headline)
                Spacer()
                Text("\(Int(sessions.reduce(0) { $0 + $1.focusSeconds } / 60)) \(state.text("minutes"))")
                    .font(.headline).monospacedDigit()
            }
            ForEach(Array(sessions.reversed().prefix(4))) { session in
                HStack(spacing: 10) {
                    Image(systemName: session.isManual ? "pencil" : "timer").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.taskTitle ?? session.goalTitle ?? state.text("workspaceFreeFocus")).font(.callout).lineLimit(1)
                        Text(state.text(session.isManual ? "taskTimeManual" : "focus")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text("\(Int(ceil(session.focusSeconds / 60))) \(state.text("minutes"))").font(.caption).monospacedDigit()
                }
            }
            if sessions.isEmpty { Text(state.text("focusTodayEmpty")).font(.caption).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GoalPlanView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    @PlannerState<Bool> private var explaining = false
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }
    private var days: [GoalPlanDay] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        let first = calendar.date(byAdding: .day, value: -84 - weekday, to: today)!
        let grouped = Dictionary(grouping: state.dailyGoalPlans, by: \.day)
        return (0..<91).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            return GoalPlanDay(date: date, plans: grouped[LocalDay.string(date)] ?? [])
        }
    }
    var body: some View {
        let cells = days
        let today = cells.first { Calendar.current.isDateInToday($0.date) }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(state.text("planToday")).font(.headline)
                    Text(state.text(today?.score.map { $0 >= 1 ? "planDone" : "planInProgress" } ?? "planNotSet"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let score = today?.score { Text("\(Int(score * 100))%").font(.title2.monospacedDigit()) }
                Button { explaining = true } label: { Image(systemName: "info.circle") }.buttonStyle(.plain)
                    .accessibilityLabel(state.text("planMethod"))
                    .popover(isPresented: $explaining) { Text(state.text("planMethod")).font(.callout).padding(18).frame(width: 300) }
            }
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<13, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let day = cells[week * 7 + weekday]
                            let future = day.date > Calendar.current.startOfDay(for: Date())
                            Button { state.selectReportRange(start: day.date, end: day.date) } label: {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(day.score.map { palette.accent.opacity($0 == 0 ? 0.10 : 0.25 + 0.75 * $0) } ?? Color.secondary.opacity(future ? 0.03 : 0.08))
                                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(palette.border.opacity(future ? 0 : 1)))
                                    .frame(maxWidth: 15).frame(height: 12)
                            }.buttonStyle(.plain).disabled(future).help(label(day))
                                .accessibilityLabel(label(day))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 5) {
                Text(state.text("planLess")).font(.caption2).foregroundStyle(.secondary)
                ForEach([0.1, 0.25, 0.5, 0.75, 1.0], id: \.self) { value in
                    RoundedRectangle(cornerRadius: 2).fill(palette.accent.opacity(value)).frame(width: 10, height: 10)
                }
                Text(state.text("planMore")).font(.caption2).foregroundStyle(.secondary)
                Spacer()
            }
        }.padding(.vertical, 4)
    }
    private func label(_ day: GoalPlanDay) -> String {
        let date = day.date.formatted(.dateTime.locale(state.locale).day().month(.wide))
        return date + " · " + (day.score.map { "\(Int($0 * 100))% · \(day.completed)/\(day.plans.count)" } ?? state.text("planUnknown"))
    }
}

struct BrowserSetupView: View {
    @ObservedObject var browser: BrowserActivity
    @ObservedObject var state: AppState
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(state.text("browserDefault") + ": " + browser.browserName).font(.callout)
            if !compact {
                Picker(state.text("browserChoice"), selection: $browser.selectedID) {
                    Text(state.text("browserSystemDefault")).tag(String?.none)
                    ForEach(BrowserActivity.browsers) { item in Text(item.name).tag(Optional(item.id)) }
                }
            }
            if browser.browser != nil {
                Toggle(state.text("browserTracking"), isOn: $browser.enabled)
                Text(state.text("browserStatus_" + browser.status)).font(.caption).foregroundStyle(.secondary)
                Button(state.text("browserInstallConnection")) { browser.installConnection() }
                Text(state.text("browserSetupSteps")).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(state.text("browserShowFiles")) { browser.showExtensionFiles() }
                    Button(state.text("browserOpenExtensions")) { browser.openExtensions() }
                }
            } else {
                Text(state.text("browserUnsupported")).font(.caption).foregroundStyle(.secondary)
            }
            if let error = browser.setupError { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
}
