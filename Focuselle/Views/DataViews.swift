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
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        } else if state.dayError {
            VStack(alignment:.leading,spacing:6) {
                Label(state.text("dayStorageUnavailableTitle"),systemImage:"exclamationmark.triangle")
                    .font(.callout.weight(.medium))
                Text(state.text("dayStorageUnavailableDetail")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
        } else if state.restoredSession && state.screen == .focus {
            Label(state.text("restoredSession"), systemImage: "pause.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Quiet native empty state: one relevant explanation and the actual action
/// which fills this section. No mock records, zero charts or placeholder metrics.
struct WorkspaceEmptyState<Actions: View>: View {
    let title: String
    let detail: String
    let symbol: String
    let palette: FocusPalette
    var boxed = true
    var compact = false
    @ViewBuilder let actions: Actions

    var body: some View {
        let content = VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 15 : 19, weight: .medium))
                    .foregroundStyle(palette.secondary)
                    .frame(width: compact ? 32 : 40, height: compact ? 32 : 40)
                    .background(palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: compact ? 9 : 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: compact ? 14 : 19, weight: .medium))
                        .foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail).font(.system(size: compact ? 12 : 13))
                        .foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if boxed {
            content.padding(compact ? 14 : 20).workspacePanel(palette, radius: 16)
        } else {
            content
        }
    }
}

struct TaskRows: View {
    @ObservedObject var state: AppState
    var day: Date? = nil
    @PlannerState<FocusTask?> private var pendingDeletion = nil
    @PlannerState<FocusTask?> private var timeTask = nil
    @PlannerState<FocusTask?> private var selectedTask = nil
    @PlannerState<Bool> private var showsAllTodayTasks = false
    @Environment(\.colorScheme) private var scheme

    private var palette: FocusPalette {
        FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
    }

    private var tasks: [FocusTask] {
        if let day {
            let key = LocalDay.string(day)
            return state.tasks.filter { $0.plannedDay == key }
        }
        return state.periodTasks
    }

    var body: some View {
        let visibleTasks = tasks
        let open = visibleTasks.filter { !$0.isCompleted }
        let completed = visibleTasks.filter(\.isCompleted)
        VStack(alignment: .leading, spacing: 16) {
            if visibleTasks.isEmpty {
                WorkspaceEmptyState(title: state.text(day != nil ? "taskNoneToday" : "taskNonePeriod"),
                                    detail: state.text("emptyTasksDetail"), symbol: "checklist", palette: palette, compact: true) {
                    Button { state.newTask(on: day) } label: {
                        Label(state.text("taskNewAction"), systemImage: "plus")
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(!state.storageReady)
                }
            } else {
                if day != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        let ordered = open + completed
                        ForEach(showsAllTodayTasks ? ordered : Array(ordered.prefix(4))) { task in row(task) }
                    }
                    if tasks.count > 4 {
                        Button(state.text(showsAllTodayTasks ? "desktopTaskShowFewer" : "desktopTaskShowAllToday")) {
                            showsAllTodayTasks.toggle()
                        }.buttonStyle(WorkspaceActionStyle(palette: palette))
                    }
                } else {
                    taskGroup(open, title: "taskOpen")
                    taskGroup(completed, title: "taskDoneGroup")
                }
            }
        }
        .focuselleSheet(item: $timeTask,width:380,height:440,confirmOnBackdrop:false) { task in TaskTimeEditor(state: state, task: task) }
        .focuselleSheet(item: $selectedTask) { task in TaskDetailsView(state: state, task: task) }
        .alert(state.text("deleteTask"), isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { task in
            Button(state.text("deleteTask"), role: .destructive) { state.deleteTask(task) }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { task in
            Text(task.title + "\n\n" + state.text("deleteTaskDetail"))
        }
    }

    @ViewBuilder private func taskGroup(_ group: [FocusTask], title: String) -> some View {
        if !group.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(state.text(title)).font(.system(size: 14, weight: .medium)).accessibilityAddTraits(.isHeader)
                    Text(group.count.formatted(.number.locale(state.locale)))
                        .font(.system(size: 13)).monospacedDigit().foregroundStyle(palette.secondary)
                }.padding(.bottom, 8)
                ForEach(group) { task in row(task) }
            }
        }
    }

    private func row(_ task: FocusTask) -> some View {
        let elapsed = state.taskFocusSeconds(task)
        return HStack(spacing: 4) {
            completion(task)
            Button { selectedTask = task } label: {
                HStack(spacing: 12) {
                    taskTitle(task, elapsed: elapsed)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                        .accessibilityHidden(true)
                }.padding(.horizontal, 8).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette: palette))
                .accessibilityHint(state.text("showDetails"))
        }.padding(.vertical, 4)
            .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
            .contextMenu { moreActions(task) }
    }

    private func completion(_ task: FocusTask) -> some View {
        Button {
            if task.isCompleted { state.toggleTask(task) }
            else { _ = state.recordTaskTime(task, totalMinutes: nil, complete: true) }
        } label: {
            Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(task.isCompleted ? palette.accentLabel : palette.secondary)
                .frame(width: 32, height: 36).contentShape(Rectangle())
        }.buttonStyle(FocusPressStyle()).disabled(!state.storageReady)
            .help(state.text(task.isCompleted ? "restoreTask" : "markTaskDone"))
            .accessibilityLabel(state.text(task.isCompleted ? "restoreTask" : "markTaskDone") + " · " + task.title)
    }

    private func taskTitle(_ task: FocusTask, elapsed: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.title).font(.system(size: 15, weight: .medium))
                .foregroundStyle(task.isCompleted ? palette.secondary : palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            let goals = state.goals.filter { $0.taskIDs.contains(task.id) }.map(\.title)
            let meta: [String] = [
                day == nil && state.reportRange.count > 1 ? LocalDay.date(task.plannedDay)?.formatted(.dateTime.locale(state.locale).day().month(.abbreviated)) ?? task.plannedDay : nil,
                goals.isEmpty ? nil : goals.formatted(.list(type: .and).locale(state.locale)),
                elapsed > 0 ? state.elapsed(elapsed) : nil
            ].compactMap { $0 }
            if !meta.isEmpty {
                Text(meta.joined(separator: " · ")).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(palette.secondary).lineLimit(2)
            }
            if day == nil && !task.details.isEmpty {
                Text(task.details).font(.system(size: 13)).foregroundStyle(palette.secondary).lineLimit(1)
            }
        }.padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
    }

    @ViewBuilder private func moreActions(_ task: FocusTask) -> some View {
        Button(state.text("taskEditAction")) { state.editingTask = task }
        Button(state.text(state.taskFocusSeconds(task) > 0 ? "taskTimeEdit" : "taskTimeEntry")) { timeTask = task }
            .disabled(state.hasOpenInterval && state.currentTaskID == task.id)
        if !task.isCompleted && !state.hasOpenInterval {
            let linked = state.goals.filter { $0.taskIDs.contains(task.id) }
            if linked.count > 1 && state.inferredGoal(for: task) == nil {
                Menu(state.text("focusNow")) {
                    ForEach(linked) { goal in Button(goal.title) { state.startTask(task, goal: goal) } }
                }
            } else {
                Button(state.text("focusNow")) { state.startTask(task) }
            }
        }
        Divider()
        Button(state.text("deleteTask"), role: .destructive) { pendingDeletion = task }
    }
}

private struct TaskDetailsView: View {
    @ObservedObject var state: AppState
    let task: FocusTask
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    @PlannerState<Bool> private var editing = false
    @PlannerState<Bool> private var recording = false
    @PlannerState<Bool> private var confirmingDeletion = false

    private var palette: FocusPalette {
        FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
    }

    private var isCurrent: Bool {
        state.hasOpenInterval && state.currentTaskID == task.id && state.timer.phase == .focus
    }

    var body: some View {
        if editing {
            TaskEditorView(state: state, task: task)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Text(task.title).font(.system(size: 24, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let date = LocalDay.date(task.plannedDay) {
                    Text(date.formatted(.dateTime.locale(state.locale).day().month(.wide)))
                        .foregroundStyle(palette.secondary)
                }
                let goals = state.goals.filter { $0.taskIDs.contains(task.id) }.map(\.title)
                if !goals.isEmpty {
                    LabeledContent(state.text("goals"), value: goals.formatted(.list(type: .and).locale(state.locale)))
                }
                let elapsed = state.taskFocusSeconds(task)
                if elapsed > 0 {
                    LabeledContent(state.text("desktopTaskTrackedTime"), value: state.elapsed(elapsed))
                }
                if !task.details.isEmpty {
                    ScrollView {
                        Text(task.details).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }.frame(maxHeight: 140)
                }
                Divider()
                if isCurrent || (!task.isCompleted && !state.hasOpenInterval) {
                    Button(state.text(isCurrent ? "openFocusSession" : "desktopTaskOpenTimer")) {
                        state.chooseTask(task, forFocus: true)
                        dismiss()
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!state.storageReady)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { detailActions }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { detailActions }
                }
            }.padding(24).frame(idealWidth: 440, maxWidth: 440, alignment: .leading)
                .workspaceDraftDirty(false)
                .tint(palette.accent)
                .focuselleSheet(isPresented: $recording,width:380,height:440,confirmOnBackdrop:false) { TaskTimeEditor(state: state, task: task) }
                .alert(state.text("deleteTask"), isPresented: $confirmingDeletion) {
                    Button(state.text("deleteTask"), role: .destructive) {
                        state.deleteTask(task)
                        if state.storageError == nil { dismiss() }
                    }
                    Button(state.text("cancel"), role: .cancel) {}
                } message: { Text(state.text("deleteTaskDetail")) }
        }
    }

    @ViewBuilder private var detailActions: some View {
        Button(state.text("editItem")) { editing = true }
            .buttonStyle(.bordered).disabled(!state.storageReady)
        Menu(state.text("actionsLabel")) {
            Button(state.text(state.taskFocusSeconds(task) > 0 ? "taskTimeEdit" : "taskTimeEntry")) { recording = true }
                .disabled(state.hasOpenInterval && state.currentTaskID == task.id)
            Divider()
            Button(state.text("deleteTask"), role: .destructive) { confirmingDeletion = true }
        }.disabled(!state.storageReady)
        Button(state.text("doneAction")) { dismiss() }
            .buttonStyle(.bordered).keyboardShortcut(.cancelAction)
    }
}

struct TaskEditorView: View {
    @ObservedObject var state: AppState
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    @PlannerState<FocusTask> private var draft: FocusTask
    @PlannerState<Set<String>> private var goalIDs: Set<String>
    @PlannerState<Set<String>> private var originalGoalIDs:Set<String>
    @PlannerState<WorkspaceEditStamp<FocusTask>> private var stamp:WorkspaceEditStamp<FocusTask>
    @PlannerState<Bool> private var stale=false
    private var initialTask: FocusTask
    private var validDraft:Bool {
        stamp.matches(workspace:state.proWorkspaceGeneration,records:state.tasks.filter{$0.id==draft.id}) &&
            originalGoalIDs==Set(state.goals.filter{$0.taskIDs.contains(draft.id)}.map(\.id)) &&
            goalIDs.isSubset(of:Set(state.goals.map(\.id)))
    }
    @FocusState private var titleFocused: Bool
    init(state: AppState, task: FocusTask) {
        self.state = state
        self.initialTask=task
        _draft = PlannerState(initialValue: task)
        let existing = state.goals.filter { $0.taskIDs.contains(task.id) }.map(\.id)
        _goalIDs = PlannerState(initialValue: Set(existing))
        _originalGoalIDs=PlannerState(initialValue:Set(existing))
        _stamp=PlannerState(initialValue:WorkspaceEditStamp(workspace:state.proWorkspaceGeneration,original:state.tasks.contains{ $0.id==task.id } ? task:nil))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text(state.tasks.contains { $0.id == draft.id } ? "editTask" : "newTask"))
                .font(.system(size: 24, weight: .medium)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                Text(state.text("taskTitle")).font(.system(size: 13, weight: .medium))
                TextField(state.text("taskTitle"), text: $draft.title, prompt: Text(state.text("taskExample")))
                    .proField(palette)
                    .focused($titleFocused)
            }
            DatePicker(state.text("taskDay"), selection: Binding(
                get: { LocalDay.date(draft.plannedDay) ?? state.selectedDate },
                set: { draft.plannedDay = LocalDay.string($0) }
            ), displayedComponents: .date).datePickerStyle(.field)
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
                        .accessibilityLabel(state.text("goals"))
                        .accessibilityValue(state.goals.filter { goalIDs.contains($0.id) }.map(\.title).joined(separator: ", "))
                }
            }
            Text(state.text("taskNotes")).font(.system(size: 13, weight: .medium))
            TextEditor(text: $draft.details).font(.body).scrollContentBackground(.hidden)
                .padding(12).frame(height: 112)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: palette.radius(12)))
                .overlay(RoundedRectangle(cornerRadius: palette.radius(12)).strokeBorder(Color.primary.opacity(0.08)))
                .accessibilityLabel(state.text("taskNotes"))
            if stale || !validDraft { Text(state.text("editSnapshotChanged")).font(.callout).foregroundStyle(.secondary) }
            if let error = state.storageError {
                Text(error).font(.caption).foregroundStyle(.red)
                Button(state.text("retryStorage")) { state.retryStorage() }
            }
            HStack {
                Spacer()
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(state.text("saveTask")) {
                    guard validDraft else{stale=true;return}
                    if state.saveTask(draft, goalIDs: goalIDs) { dismiss() }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
                    .disabled(!validDraft || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.storageReady)
            }
        }.padding(24).frame(idealWidth: 440, maxWidth: 440)
            .workspaceDraftDirty(draft != initialTask || goalIDs != originalGoalIDs)
            .onAppear { titleFocused = draft.title.isEmpty }
            .background(palette.panel)
            .tint(palette.accent)
            .preferredColorScheme(state.resolvedColorScheme).environment(\.locale, state.locale)
    }
}

struct StatisticsView: View {
    @ObservedObject var state: AppState
    @PlannerState private var selectedFocusDate:Date?
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }
    var body: some View {
        let range = state.reportRange
        let insights = state.reportInsights(in: range)
        let total = insights.totalSeconds
        let chosen=selectedFocusDate.flatMap { date in insights.days.first(where:{range.calendar.isDate($0.date,inSameDayAs:date)}) }
        let detailed=chosen.map { FocusInsights(sessions:insights.sessions,endingAt:$0.date,count:1,calendar:range.calendar) } ?? insights
        let taskMetrics = detailed.tasks
        VStack(alignment: .leading, spacing: 24) {
            if insights.sessions.isEmpty {
                let first = !state.sessions.contains { !$0.isManualGoalTime }
                WorkspaceEmptyState(title: state.text(first ? "emptyFocusTitle" : "focusNoSessions"),
                                    detail: state.text(first ? "emptyFocusDetail" : "emptyPeriodFocusDetail"),
                                    symbol: "timer", palette: palette) {
                    Button { state.screen = .focus } label: {
                        Label(state.text("openFocusSession"), systemImage: "play.fill")
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(!state.storageReady)
                }
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.center,spacing:28) {
                        focusMetric(total,activeDays:insights.activeDays,days:range.count).frame(minWidth:140)
                        Spacer(minLength:0)
                        completionRing(completed:insights.completedCount,total:insights.sessions.filter{!$0.isManual}.count)
                    }
                    VStack(alignment:.leading,spacing:12) {
                        focusMetric(total,activeDays:insights.activeDays,days:range.count)
                        completionRing(completed:insights.completedCount,total:insights.sessions.filter{!$0.isManual}.count)
                    }
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:18)
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(state.text("focusByDay")).font(.system(size: 17, weight: .semibold))
                        Spacer(minLength: 0)
                        Text(state.text("minutes")).font(.caption).foregroundStyle(palette.secondary)
                    }
                    HStack(spacing:14) {
                        ReviewChartLegend(palette:palette,label:state.text("completedSessions"),strength:0.94)
                        ReviewChartLegend(palette:palette,label:state.text("interruptedSessions"),strength:0.30)
                    }
                    Chart(insights.days) { day in
                        BarMark(x: .value("Day", day.date, unit: .day), y: .value(state.text("minutes"), day.completedSeconds / 60))
                            .foregroundStyle(by: .value("Status", state.text("completedSessions")))
                            .cornerRadius(3)
                        BarMark(x: .value("Day", day.date, unit: .day), y: .value(state.text("minutes"), day.interruptedSeconds / 60))
                            .foregroundStyle(by: .value("Status", state.text("interruptedSessions")))
                            .cornerRadius(3)
                        if let chosen, chosen.day == day.day {
                            RuleMark(x:.value("Selected day",day.date,unit:.day))
                                .foregroundStyle(palette.secondary.opacity(0.65))
                                .lineStyle(StrokeStyle(lineWidth:1,dash:[3,3]))
                        }
                    }
                    .chartForegroundStyleScale([state.text("completedSessions"): palette.chartInk,
                                                state.text("interruptedSessions"): palette.chartTone(0.30)])
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: range.count <= 7 ? 1 : max(1, range.count / 6))) {
                            if range.count<=7 {AxisValueLabel(format:.dateTime.locale(state.locale).weekday(.abbreviated))}
                            else {AxisValueLabel(format:.dateTime.locale(state.locale).day().month(.abbreviated))}
                        }
                    }
                    .chartLegend(.hidden)
                    .chartYAxis { AxisMarks(position: .leading) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(palette.border)
                        AxisValueLabel().foregroundStyle(palette.secondary)
                    } }
                    .chartYScale(domain: 0...reviewTimeCeiling(insights.days.map(\.totalSeconds).max() ?? 0)/60)
                    .frame(height: 180)
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance:0).onChanged { value in
                                    guard let anchor=proxy.plotFrame else{return}
                                    let plot=geo[anchor]
                                    guard plot.contains(value.location),let date:Date=proxy.value(atX:value.location.x-plot.minX) else{return}
                                    selectedFocusDate=range.calendar.startOfDay(for:date)
                                })
                        }
                    }
                    .accessibilityLabel(state.language=="ru" ? "Фокус по дням, выбери день":"Focus by day, select a day")
                    if let chosen {
                        HStack(spacing:8) {
                            VStack(alignment:.leading,spacing:4) {
                                Text(chosen.date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.abbreviated))).font(.callout.weight(.medium))
                                Text(state.actualActivityTime(chosen.totalSeconds))
                                    .font(.system(size:24,weight:.semibold)).monospacedDigit()
                                HStack(spacing:12) {
                                    Label(state.actualActivityTime(chosen.completedSeconds),systemImage:"checkmark.circle")
                                    Label(state.actualActivityTime(chosen.interruptedSeconds),systemImage:"pause.circle")
                                }.font(.caption).foregroundStyle(palette.secondary)
                                .accessibilityLabel(state.text("completedSessions")+" "+state.actualActivityTime(chosen.completedSeconds)+" · "+state.text("interruptedSessions")+" "+state.actualActivityTime(chosen.interruptedSeconds))
                            }
                            Spacer(minLength:4)
                            Button {selectedFocusDate=nil} label:{Image(systemName:"xmark").frame(width:24,height:24)}
                                .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.language=="ru" ? "Показать весь период":"Show whole period")
                        }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
                        .accessibilityIdentifier("progress.focus.selection")
                    } else {
                        Text(state.language=="ru" ? "Выбери день на графике":"Select a day on the chart").font(.caption).foregroundStyle(palette.secondary)
                    }
                    Label(state.language=="ru" ? "Как считаем":"How it is counted",systemImage:"info.circle")
                        .font(.caption).foregroundStyle(palette.secondary).help(state.text("insightsMethod"))
                }.padding(20).background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(20)))
                    .overlay(RoundedRectangle(cornerRadius: palette.radius(20)).strokeBorder(palette.border))
                if !taskMetrics.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(state.text("desktopPlannerFocusBreakdown")).font(.system(size: 17, weight: .semibold))
                        ForEach(Array(taskMetrics.prefix(5))) { task in
                            VStack(spacing: 8) {
                                HStack {
                                    Text(task.title ?? state.text("workspaceFreeFocus")).lineLimit(1)
                                    Spacer()
                                    if detailed.totalSeconds > 0 {
                                        Text((task.seconds/detailed.totalSeconds).formatted(.percent.precision(.fractionLength(0)).locale(state.locale)))
                                            .foregroundStyle(palette.secondary).monospacedDigit()
                                    }
                                    Text(duration(task.seconds)).monospacedDigit().fontWeight(.medium)
                                }.font(.system(size: 12))
                                GeometryReader { geometry in
                                    Capsule().fill(palette.accent.opacity(0.08))
                                    Capsule().fill(palette.chartTone(0.86))
                                        .frame(width: geometry.size.width * (detailed.totalSeconds > 0 ? min(1,task.seconds / detailed.totalSeconds) : 0))
                                }.frame(height: 8)
                            }
                        }
                    }.padding(20).workspacePanel(palette,radius:20)
                }
                if chosen != nil && detailed.sessions.isEmpty {
                    Text(state.language=="ru" ? "В этот день фокус-сессий нет":"No focus sessions on this day")
                        .font(.callout).foregroundStyle(palette.secondary)
                } else { SessionHistoryView(state: state, sessions: Array(detailed.sessions.reversed())) }
            }
        }.onChange(of:range){_,_ in selectedFocusDate=nil}
         .onChange(of:state.proWorkspaceGeneration){_,_ in selectedFocusDate=nil}
    }
    private func focusMetric(_ seconds:Double,activeDays:Int,days:Int)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(state.text("focusTime")).font(.caption).foregroundStyle(palette.secondary)
            Text(state.actualActivityTime(seconds)).font(.system(size:32,weight:.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(state.text("activeDays")+" · "+String(activeDays)+" / "+String(days))
                .font(.caption).foregroundStyle(palette.secondary)
        }
    }
    private func completionRing(completed:Int,total:Int)->some View {
        Group {
            if total>0 {
                HStack(spacing:12) {
                    ZStack {
                        Circle().strokeBorder(palette.elevated,lineWidth:7)
                        Circle().trim(from:0,to:CGFloat(Double(completed)/Double(total)))
                            .stroke(palette.chartInk,style:StrokeStyle(lineWidth:7,lineCap:.round)).rotationEffect(.degrees(-90)).padding(3.5)
                        Text(String(completed)+"/"+String(total)).font(.system(size:17,weight:.semibold)).monospacedDigit()
                    }.frame(width:76,height:76)
                    VStack(alignment:.leading,spacing:4) {
                        Text(state.language=="ru" ? "Завершено":"Completed").font(.callout.weight(.medium))
                        Text(state.language=="ru" ? "Фокус-сессии":"Focus sessions").font(.caption).foregroundStyle(palette.secondary)
                    }
                }.accessibilityElement(children:.combine)
            } else {
                Text(state.language=="ru" ? "Только ручные записи":"Manual records only").font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    private func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if seconds > 0 && minutes == 0 { return "< 1 " + state.text("minutes") }
        return minutes >= 60 ? "\(minutes / 60) \(state.text("hoursShort")) \(minutes % 60) \(state.text("minutes"))" : "\(minutes) \(state.text("minutes"))"
    }
    private func metric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.text(title)).font(.system(size: 12)).foregroundStyle(.secondary)
                .lineLimit(2).frame(height: 28, alignment: .topLeading)
            Text(value).font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SessionHistoryView: View {
    @ObservedObject var state: AppState
    let sessions: [FocusSession]
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    var body: some View {
        let grouped=Dictionary(grouping:sessions,by:\.localDay)
        VStack(alignment:.leading,spacing:14) {
            Text(state.text("sessionHistory")).font(.system(size:18,weight:.semibold))
            if sessions.isEmpty { Text(state.text("noSessions")).foregroundStyle(palette.secondary) }
            ForEach(grouped.keys.sorted(by:>),id:\.self) { key in
                if let rows=grouped[key],let first=rows.first {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Text((LocalDay.date(key) ?? first.startedAt).formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.abbreviated)))
                                .font(.callout.weight(.semibold))
                            Spacer(minLength:4)
                            Text(state.actualActivityTime(rows.reduce(0){$0+$1.focusSeconds}))
                                .font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(palette.secondary)
                        }
                        Divider().overlay(palette.border)
                        ForEach(rows) {session in
                            HStack(spacing:10) {
                                Image(systemName:session.isManual ? "pencil.circle":session.status=="completed" ? "checkmark.circle":"pause.circle")
                                    .font(.system(size:20,weight:.regular)).foregroundStyle(palette.secondary).frame(width:26)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(session.taskTitle ?? session.goalTitle ?? state.text("workspaceFreeFocus")).font(.system(size:14,weight:.medium))
                                    Text(session.startedAt.formatted(.dateTime.locale(state.locale).hour().minute())+" · "+state.text(session.isManual ? "taskTimeManual":session.status=="completed" ? "completed":"interrupted"))
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                                Spacer(minLength:4)
                                Text(state.actualActivityTime(session.focusSeconds)).font(.callout.weight(.medium)).monospacedDigit().fixedSize()
                            }.padding(.vertical,4)
                            if session.id != rows.last?.id {Divider().overlay(palette.border)}
                        }
                    }.padding(14).workspacePanel(palette,radius:14)
                }
            }
        }
    }
}

// Explicit wrapper alias keeps the Command Line Tools build independent of SDK macros.
private typealias PlannerState<Value> = SwiftUI.State<Value>

struct GoalsView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var tracker: ActivityTracker
    private let summary: GoalPlanSummary?
    init(state: AppState, summary: GoalPlanSummary? = nil) {
        self.state = state
        self.tracker = state.activity
        self.summary = summary
    }
    @PlannerState<PersonalGoal?> private var editing = nil
    @PlannerState<PersonalGoal?> private var deleting = nil
    @PlannerState<PersonalGoal?> private var recordingTime = nil
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text(state.text("goals")).font(.system(size: 18, weight: .semibold))
                Spacer()
                if !state.goals.isEmpty {
                    Button { editing = PersonalGoal(title: "") } label: {
                        Label(state.text("newGoal"), systemImage: "plus")
                    }.buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(!state.storageReady)
                }
            }
            if state.goals.isEmpty {
                WorkspaceEmptyState(title: state.text("emptyGoalTitle"), detail: state.text("emptyGoalDetail"),
                                    symbol: "target", palette: palette) {
                    Button { editing = PersonalGoal(title: "") } label: {
                        Label(state.text("newGoal"), systemImage: "plus")
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(!state.storageReady)
                }
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 16) {
                    let highlighted = state.goals.first { $0.id == state.highlightedGoalID }
                    if let highlighted {
                        goalRow(highlighted, now: context.date)
                    }
                    ForEach(state.goals.filter { $0.id != highlighted?.id }) { goal in goalRow(goal, now: context.date) }
                }
            }
        }
        .focuselleSheet(item: $editing) { GoalEditorView(state: state, goal: $0) }
        .focuselleSheet(item: $recordingTime,width:440,height:540,confirmOnBackdrop:false) { GoalTimeEditor(state: state, goal: $0) }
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
        let progress = GoalProgress(goal: goal, tasks: state.tasks, sessions: state.goalProgressSessions, activity: state.goalActivity, now: now, reporting: state.reportRange)
        let saved = summary?.byGoal[goal.id] ?? []
        let week = state.reportRange.count == 7 ? summary?.week(for: goal.id) : nil
        let historical = !saved.isEmpty && state.reportPeriod != .today
        let actual = historical ? saved.reduce(0) { $0 + $1.seconds } : progress.seconds
        let savedDay = historical && state.reportRange.count == 1 ? saved.first : nil
        let running = state.currentGoalID == goal.id && state.timer.phase == .focus && state.timer.isRunning
        let target:Double? = historical ? saved.reduce(0){$0+$1.targetSeconds} :
            (state.reportPeriod == .today && goal.period == .day ? Double(goal.targetMinutes)*60:nil)
        return VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.center,spacing:8) {
                Text(goal.title).font(.system(size:18,weight:.semibold)).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:8)
                Button {editing=goal} label:{
                    Image(systemName:"pencil").font(.system(size:15,weight:.medium))
                        .frame(width:32,height:32).background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
                }.buttonStyle(WorkspaceRowStyle(palette:palette))
                 .help(state.text("editItem")).accessibilityLabel(state.text("editItem")).disabled(!state.storageReady)
            }
            if let week {
                GoalWeekView(state:state,week:week,palette:palette,fallbackActual:actual)
            } else {
                GoalActualMeter(state:state,palette:palette,actual:actual,target:savedDay?.targetSeconds ?? target)
                if target == nil {period(goal)}
            }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:8){goalActions(goal,running:running)}.fixedSize()
                VStack(alignment:.leading,spacing:8){goalActions(goal,running:running)}
            }
            if state.hasPro {
                ProGoalPlanningControl(state:state,palette:palette,goal:goal)
            }
            let linked = state.pastimes.filter { state.day.goalAssignments?[$0.id] == goal.id }
            if !linked.isEmpty {
                let names=linked.map{state.title($0)}.formatted(.list(type:.and).locale(state.locale))
                Label(names,systemImage:"link").font(.caption).foregroundStyle(palette.secondary)
                    .lineLimit(2).help(state.text("desktopPlannerLinkedActivities")+" · "+names)
            }
            if !historical && progress.manualGoalSeconds > 0 {
                Label(state.text("desktopGoalTimeManual") + " · " + state.actualActivityTime(progress.manualGoalSeconds), systemImage: "pencil")
                    .font(.system(size: 13)).foregroundStyle(palette.secondary)
            }
            if !goal.applicationIDs.isEmpty {
                Text(state.text(tracker.enabled && !tracker.error && !goal.applicationIDs.subtracting(tracker.ledger.excluded).isEmpty ? "goalAutoOn" : "goalAutoPaused"))
                    .font(.system(size: 13)).foregroundStyle(palette.secondary)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .workspacePanel(palette, radius: 16)
            .overlay {
                if goal.id == state.highlightedGoalID {
                    RoundedRectangle(cornerRadius: palette.isClassic ? 20 : 16, style: .continuous)
                        .strokeBorder(palette.daySelection, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .contextMenu {
                Button(state.text("editItem")) { editing = goal }.disabled(!state.storageReady)
                Button(state.text("deleteGoal"), role: .destructive) { deleting = goal }.disabled(!state.storageReady)
            }
    }

    @ViewBuilder private func goalActions(_ goal: PersonalGoal, running: Bool) -> some View {
        Button { recordingTime = goal } label: { Label(state.text("desktopGoalTimeAdd"), systemImage: "clock.badge.plus") }
            .buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(!state.storageReady)
        if state.hasOpenInterval {
            if state.currentGoalID == goal.id {
                Button(state.text("openFocusSession")) { state.screen = .focus }
                    .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: running))
            }
        } else {
            Button {state.startGoal(goal)} label:{Label(state.text("goalFocusAction"),systemImage:"play.fill")}
                .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).disabled(!state.storageReady)
        }
    }

    private func period(_ goal: PersonalGoal) -> some View {
        Text(String(format: state.text(goal.period == .day ? "rangeGoalDailyRate" : "rangeGoalWeeklyRate"), locale: state.locale, goal.targetMinutes))
            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
    }
    private func time(_ seconds: Double, goal: PersonalGoal) -> some View {
        let actual = state.actualActivityTime(seconds)
        let display = state.reportPeriod == .today && goal.period == .day
            ? actual + " / " + state.minutes(goal.targetMinutes) : actual
        return Text(display).font(.system(size: 17, weight: .semibold)).monospacedDigit().fixedSize()
    }
}

/// Consistent time chart vocabulary used across the native Review tabs.
struct ReviewChartLegend: View {
    let palette: FocusPalette
    let label: String
    let strength: Double
    var outlined = false
    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3)
                .fill(outlined ? Color.clear : palette.chartTone(strength))
                .overlay {
                    if outlined {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(palette.secondary.opacity(0.65),
                            style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                }.frame(width: 11, height: 9)
            Text(label).font(.system(size: 12)).foregroundStyle(palette.secondary)
        }
    }
}

struct ReviewChartGrid: View {
    let palette: FocusPalette
    let height: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                Rectangle().fill(palette.border).frame(height: 1)
                if index < 2 { Spacer(minLength: 0) }
            }
        }.frame(height: height).accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// Choose a readable upper time bound instead of scaling each day separately.
func reviewTimeCeiling(_ seconds: Double) -> Double {
    let minutes = max(1, seconds / 60)
    let step = minutes <= 30 ? 10.0 : minutes <= 120 ? 30.0 : minutes <= 480 ? 60.0 : 120.0
    return max(step, ceil(minutes / step) * step) * 60
}

/// The history is never backfilled. A missing day is a quiet outline,
/// while a recorded zero is a baseline point and real plan/actual bars.
private struct GoalWeekView: View {
    let state:AppState
    let week:GoalWeek
    let palette:FocusPalette
    let fallbackActual:Double
    @PlannerState private var selected:Date?
    private func t(_ ru:String,_ en:String)->String{state.language=="ru" ? ru:en}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let chartHeight: CGFloat = 114
    private var scale: Double { reviewTimeCeiling(week.peak) }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            summary
            HStack(spacing:14) {
                ReviewChartLegend(palette:palette,label:t("План","Plan"),strength:0.28)
                ReviewChartLegend(palette:palette,label:t("Факт","Actual"),strength:0.94)
                Spacer(minLength:0)
                Text(t("По дням","By day")).font(.caption).foregroundStyle(palette.secondary)
            }
            chart
            if let picked=week.days.first(where:{$0.date==selected}) {
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text(picked.date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.abbreviated)))
                            .font(.callout.weight(.medium))
                        Spacer()
                        Button(t("За день","Day details")) {
                            state.selectReportRange(start:picked.date,end:picked.date)
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                        Button {withAnimation(reduceMotion ? nil : .focuselle(0.15)){selected=nil}} label:{
                            Image(systemName:"xmark").frame(width:24,height:24)
                        }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(t("Снять выбор","Clear selection"))
                    }
                    if let plan=picked.plan {
                        HStack(alignment:.top,spacing:16) {
                            value(t("План","Plan"),state.actualActivityTime(plan.targetSeconds))
                            value(t("Факт","Actual"),state.actualActivityTime(plan.seconds))
                            value(plan.seconds>=plan.targetSeconds ? t("Сверх плана","Over plan"):t("Осталось","Remaining"),
                                  state.actualActivityTime(abs(plan.seconds-plan.targetSeconds)))
                        }
                    } else {Text(t("Нет сохранённого плана за этот день.","No saved plan for this day.")).font(.caption).foregroundStyle(palette.secondary)}
                }.padding(12).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
                .accessibilityIdentifier("progress.goal.selectedDay")
            }
            if week.recorded<7 {
                HStack(spacing:6) {
                    ReviewChartLegend(palette:palette,label:t("Нет записи плана","No plan record"),strength:0,outlined:true)
                    Spacer(minLength:0)
                    Text(String(week.recorded)+"/7").monospacedDigit()
                }.font(.caption).foregroundStyle(palette.secondary)
            }
        }
        .onChange(of:week.days.map(\.date)){_,_ in selected=nil}
        .accessibilityIdentifier("progress.goal.week.chart")
    }
    private func value(_ label:String,_ time:String)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary)
            Text(time).font(.system(size:17,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var summary:some View {
        Group {
            if week.target>0 {
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.center,spacing:18) {
                        fraction
                        Divider().frame(height:42)
                        value(t("План","Plan"),state.actualActivityTime(week.target))
                        value(t("Факт","Actual"),state.actualActivityTime(week.actual))
                    }
                    VStack(alignment:.leading,spacing:12) {
                        fraction
                        HStack(spacing:12) {
                            value(t("План","Plan"),state.actualActivityTime(week.target))
                            value(t("Факт","Actual"),state.actualActivityTime(week.actual))
                        }
                    }
                }
            } else {
                value(t("Учтено времени","Logged time"),state.actualActivityTime(max(week.actual,fallbackActual)))
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var fraction:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(planPercent(week.actual/week.target))
                .font(.system(size:32,weight:.semibold)).monospacedDigit()
            Text(t("Факт к плану","Actual vs plan")).font(.caption).foregroundStyle(palette.secondary)
        }.fixedSize()
    }
    private var chart:some View {
        HStack(alignment:.top,spacing:10) {
            VStack(alignment:.trailing,spacing:0) {
                Text(state.actualActivityTime(scale))
                Spacer(minLength:0)
                Text(state.actualActivityTime(scale/2))
                Spacer(minLength:0)
                Text("0")
            }.font(.system(size:10)).monospacedDigit().foregroundStyle(palette.secondary)
                .frame(height:chartHeight).fixedSize(horizontal:true,vertical:false).accessibilityHidden(true)
            ZStack(alignment:.top) {
                ReviewChartGrid(palette:palette,height:chartHeight)
                HStack(alignment:.bottom,spacing:4) {
                    ForEach(week.days) {day in
                        Button {withAnimation(reduceMotion ? nil : .focuselle(0.15)){selected=selected==day.date ? nil:day.date}} label:{
                            VStack(spacing:7) {
                                GeometryReader { geo in
                                    let w=min(17,max(7,(geo.size.width-10)/2))
                                    HStack(alignment:.bottom,spacing:4) {
                                        if let plan=day.plan {
                                            bar(plan.targetSeconds,planned:true).frame(width:w)
                                            bar(plan.seconds,planned:false).frame(width:w)
                                        } else {
                                            RoundedRectangle(cornerRadius:3)
                                                .strokeBorder(palette.secondary.opacity(0.55),style:StrokeStyle(lineWidth:1,dash:[2,2]))
                                                .frame(width:w*1.6,height:8)
                                        }
                                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
                                }.frame(height:chartHeight)
                                Text(day.date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)))
                                    .font(.caption).foregroundStyle(selected==day.date ? palette.ink:palette.secondary).lineLimit(1)
                            }.frame(maxWidth:.infinity)
                             .background(selected==day.date ? palette.selected:.clear,in:RoundedRectangle(cornerRadius:8))
                             .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(description(day)).accessibilityLabel(description(day))
                         .accessibilityAddTraits(selected==day.date ? .isSelected:[])
                         .accessibilityIdentifier("progress.goal.day."+LocalDay.string(day.date))
                    }
                }
            }
        }
    }
    private func bar(_ seconds:Double,planned:Bool)->some View {
        RoundedRectangle(cornerRadius:4).fill(palette.chartTone(planned ? 0.28:0.94))
            .frame(height:seconds>0 ? max(3,chartHeight*seconds/scale):1)
    }
    private func description(_ day:GoalWeek.Day)->String {
        let date=day.date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))
        guard let plan=day.plan else{return date+" · "+state.text("desktopPlanNoData")}
        return date+" · "+t("План ","Plan ")+state.actualActivityTime(plan.targetSeconds)+" · "+t("Факт ","Actual ")+state.actualActivityTime(plan.seconds)
    }
}

private struct GoalActualMeter:View {
    let state:AppState
    let palette:FocusPalette
    let actual:Double
    let target:Double?
    private func t(_ ru:String,_ en:String)->String{state.language=="ru" ? ru:en}
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(state.actualActivityTime(actual)).font(.system(size:28,weight:.semibold)).monospacedDigit()
                Text(t("Факт","Actual")).font(.caption).foregroundStyle(palette.secondary)
                Spacer(minLength:4)
                if let target,target>0 {
                    Text(t("План ","Plan ")+state.actualActivityTime(target)).font(.caption).foregroundStyle(palette.secondary).monospacedDigit()
                }
            }
            if let target,target>0 {
                let scale=max(1,target,actual)
                VStack(spacing:7) {
                    meterRow(t("План","Plan"),seconds:target,scale:scale,strength:0.28)
                    meterRow(t("Факт","Actual"),seconds:actual,scale:scale,strength:0.94)
                }
                HStack {
                    Text(planPercent(actual/target))
                        .font(.callout.weight(.semibold)).monospacedDigit()
                    Spacer()
                    Text(t(actual>=target ? "Сверх плана":"Осталось",actual>=target ? "Over plan":"Remaining")+" · "+state.actualActivityTime(abs(target-actual)))
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                .accessibilityLabel(t("Факт относительно плана","Actual versus plan"))
                .accessibilityValue((actual/target).formatted(.percent.precision(.fractionLength(0))))
            } else {
                Text(t("Нет плана за выбранный период","No plan for this period")).font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    private func meterRow(_ label:String,seconds:Double,scale:Double,strength:Double)->some View {
        HStack(spacing:10) {
            Text(label).font(.caption).foregroundStyle(palette.secondary).frame(width:42,alignment:.leading)
            GeometryReader {proxy in
                Capsule().fill(palette.elevated).overlay(alignment:.leading) {
                    Capsule().fill(palette.chartTone(strength)).frame(width:proxy.size.width*max(0,seconds)/scale)
                }
            }.frame(height:10)
        }
    }

}

struct GoalTimeEditor: View {
    @ObservedObject var state: AppState
    let goal: PersonalGoal
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    @PlannerState<String> private var entryID = FocusSession.newGoalTimeID()
    @PlannerState<Date> private var date: Date
    @PlannerState<UUID> private var openedWorkspace:UUID
    @PlannerState<FocusSession?> private var originalEntry:FocusSession?
    private var validWorkspace:Bool {
        openedWorkspace==state.proWorkspaceGeneration && state.goals.contains{$0.id==goal.id}
    }
    init(state: AppState, goal: PersonalGoal) {
        self.state = state
        self.goal = goal
        _openedWorkspace=PlannerState(initialValue:state.proWorkspaceGeneration)
        _originalEntry=PlannerState(initialValue:nil)
        let range = state.reportRange
        _date = PlannerState(initialValue: range.count == 1 ? min(range.start, .now) : .now)
    }
    @PlannerState<String> private var minutes = ""
    @PlannerState<String?> private var error: String?
    @PlannerState<FocusSession?> private var pendingRemoval: FocusSession?
    @FocusState private var inputFocused: Bool

    private var entries: [FocusSession] {
        guard validWorkspace else{return []}
        return state.goalSessions.filter { $0.isManualGoalTime && $0.goalID == goal.id }.reversed()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.text(entries.contains(where: { $0.id == entryID }) ? "desktopGoalTimeEdit" : "desktopGoalTimeAdd"))
                    .font(.system(size: 22, weight: .medium)).accessibilityAddTraits(.isHeader)
                Text(goal.title).foregroundStyle(.secondary)
            }
            DatePicker(state.text("desktopGoalTimeDate"), selection: $date, in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.field)
            VStack(alignment: .leading, spacing: 6) {
                Text(state.text("desktopGoalTimeMinutes")).font(.system(size: 13, weight: .medium))
                TextField(state.text("desktopGoalTimeMinutes"), text: $minutes, prompt: Text("30"))
                    .proField(palette).focused($inputFocused)
            }
            if !validWorkspace { Text(state.text("editSnapshotChanged")).font(.callout).foregroundStyle(.secondary) }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            if !entries.isEmpty {
                Divider()
                Text(state.text("desktopGoalTimeHistory")).font(.headline).accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(entries) { entry in
                            HStack {
                                Text((LocalDay.date(entry.localDay) ?? entry.startedAt).formatted(.dateTime.locale(state.locale).day().month(.abbreviated).year()))
                                Spacer(minLength: 4)
                                Text(state.elapsed(entry.focusSeconds)).monospacedDigit()
                                Menu {
                                    Button(state.text("editItem")) { select(entry) }
                                    Button(state.text("desktopGoalTimeDelete"), role: .destructive) { pendingRemoval = entry }
                                } label: { Image(systemName: "ellipsis").frame(width: 26, height: 28) }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                                    .accessibilityLabel(state.text("actionsLabel") + " · " + entry.startedAt.formatted(date: .abbreviated, time: .omitted))
                            }.font(.callout).padding(.vertical, 2)
                        }
                    }
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 140)
            }
            HStack {
                Button(state.text("cancel")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveTask"), action: save)
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
                    .disabled(!validWorkspace || minutes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.storageReady)
            }
        }.padding(20).frame(minWidth: 300, idealWidth: 440, maxWidth: 440)
            .workspaceDraftDirty(!minutes.isEmpty || originalEntry != nil)
            .onAppear { inputFocused = true }
            .alert(state.text("desktopGoalTimeDelete"), isPresented: Binding(
                get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { entry in
                Button(state.text("desktopGoalTimeDelete"), role: .destructive) {
                    guard validWorkspace,entries.contains(entry) else{error=state.text("editSnapshotChanged");return}
                    error = state.deleteGoalTime(entry, for: goal)
                    if error == nil && entry.id == entryID {
                        entryID = FocusSession.newGoalTimeID()
                        originalEntry=nil
                        date = .now
                        minutes = ""
                    }
                }
                Button(state.text("cancel"), role: .cancel) {}
            } message: { _ in
                Text(state.text("desktopGoalTimeDeleteDetail"))
            }
    }

    private func select(_ entry: FocusSession) {
        guard validWorkspace,entries.contains(entry) else{error=state.text("editSnapshotChanged");return}
        entryID = entry.id
        originalEntry=entry
        date = LocalDay.date(entry.localDay) ?? entry.startedAt
        minutes = Int(entry.focusSeconds / 60).formatted(.number.grouping(.never).locale(state.locale))
        error = nil
        inputFocused = true
    }

    private func save() {
        guard validWorkspace,entries.filter({$0.id==entryID})==(originalEntry.map{[$0]} ?? []) else {
            error=state.text("editSnapshotChanged");return
        }
        let value = minutes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let count = Int(value), (1...1440).contains(count) else {
            error = state.text("desktopGoalTimeInvalid")
            return
        }
        error = state.recordGoalTime(id: entryID, goal: goal, minutes: count, date: date)
        if error == nil { dismiss() }
    }
}

struct HomeView: View {
    private enum Area: String, CaseIterable {
        case tasks = "workspaceTasks"
        case goals = "goals"
    }

    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    @PlannerState<Area> private var area = .tasks

    var body: some View {
        let palette = FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
        VStack(alignment: .leading, spacing: 20) {
            SectionTabs(selection: $area, options: Area.allCases.map { ($0, state.text($0.rawValue)) }, palette: palette)
                .frame(maxWidth: 280)
            if area == .goals {
                SharedRangePicker(state: state)
                GoalsView(state: state)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { SharedRangePicker(state: state).fixedSize(); Spacer(minLength: 12); addButton(palette).fixedSize() }
                    VStack(alignment: .leading, spacing: 8) { SharedRangePicker(state: state); addButton(palette) }
                }
                TaskRows(state: state)
            }
        }
    }

    private func addButton(_ palette: FocusPalette) -> some View {
        Button { state.newTask() } label: {
            Label(state.text("taskNewAction"), systemImage: "plus")
        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(!state.storageReady)
    }
}

struct ReviewView: View {
    @ObservedObject var state: AppState
    let contentWidth: CGFloat
    private var compact: Bool { contentWidth < 440 }
    private var available: CGFloat { contentWidth - (compact ? 32 : 64) }
    @Environment(\.colorScheme) private var scheme

    private var current: ProgressSection {
        let selected=state.progressSection ?? .goals
        return selected == .analysis && !state.hasPro ? .activities:selected
    }

    var body: some View {
        let selection = Binding(get: { current }, set: { state.progressSection = $0 })
        let sections:[ProgressSection] = [.goals,.activities,.focus,.apps] + (state.hasPro ? [.analysis]:[])
        let options = sections.map { section in
            (section, section == .analysis ? (state.language=="ru" ? "Разбор":"Review") : state.text(section.rawValue))
        }
        let palette = FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
        VStack(alignment: .leading, spacing: 20) {
            if compact {
                Picker(state.text("progressTitle"), selection: selection) {
                    ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
                }.labelsHidden().controlSize(.large).accessibilityLabel(state.text("progressTitle"))
                SharedRangePicker(state: state)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) {
                        SectionTabs(selection: selection, options: options, palette: palette).fixedSize()
                        Spacer(minLength: 0)
                        SharedRangePicker(state: state).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTabs(selection: selection, options: options, palette: palette)
                        SharedRangePicker(state: state)
                    }
                }
            }
            switch current {
            case .focus:
                StatisticsView(state: state)
            case .activities:
                if !state.dayError && state.storageReady {
                    recordedTime(palette:palette,expanded:false)
                }
                DayHistory(state: state)
            case .apps:
                ActivityView(state: state, tracker: state.activity)
            case .goals:
                let summary = GoalPlanSummary(plans: state.dailyGoalPlans, range: state.reportRange)
                if !state.goals.isEmpty || !state.dailyGoalPlans.isEmpty {
                    GoalPlanView(state: state, palette: palette, width: available, summary: summary)
                }
                GoalsView(state: state, summary: summary)
            case .analysis:
                if state.hasPro && !state.dayError && state.storageReady {
                    recordedTime(palette:palette,expanded:true)
                }
            }
        }.onChange(of:state.hasPro){_,paid in
            if !paid && state.progressSection == .analysis {state.progressSection = .activities}
        }
    }

    private func recordedTime(palette:FocusPalette,expanded:Bool)->some View {
        let range=state.reportRange
        return RecordedTimeCard(state:state,palette:palette,range:range,expanded:expanded)
            .id(state.proWorkspaceGeneration.uuidString + range.dayKeys.first + range.dayKeys.last + (expanded ? "-analysis":"-basic"))
    }
}

struct GoalEditorView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var tracker: ActivityTracker
    @PlannerState<Bool> private var choosingApps = false
    @PlannerState<String> private var siteDraft = ""
    @PlannerState<Bool> private var confirmingDeletion = false
    @PlannerState<String?> private var siteError = nil
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    @PlannerState<PersonalGoal> private var draft: PersonalGoal
    @PlannerState<WorkspaceEditStamp<PersonalGoal>> private var stamp:WorkspaceEditStamp<PersonalGoal>
    @PlannerState<Bool> private var stale=false
    private let initialGoal: PersonalGoal
    private var validDraft:Bool {
        stamp.matches(workspace:state.proWorkspaceGeneration,records:state.goals.filter{$0.id==draft.id})
    }

    init(state: AppState, goal: PersonalGoal) {
        self.state = state
        self.tracker = state.activity
        self.initialGoal=goal
        _draft = PlannerState(initialValue: goal)
        let original = state.goals.contains{$0.id==goal.id} || !goal.title.isEmpty ? goal:nil
        _stamp=PlannerState(initialValue:WorkspaceEditStamp(workspace:state.proWorkspaceGeneration,original:original))
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text(state.goals.contains { $0.id == draft.id } ? "editGoal" : "newGoal"))
                .font(.system(size: 24, weight: .medium)).accessibilityAddTraits(.isHeader)
            Text(state.text("goalTitle")).font(.caption).foregroundStyle(.secondary)
            TextField(state.text("goalTitle"), text: $draft.title).proField(palette)
                .accessibilityLabel(state.text("goalTitle"))
            Picker(state.text("goalPeriod"), selection: $draft.period) {
                Text(state.text("goalDaily")).tag(PersonalGoal.Period.day)
                Text(state.text("goalWeekly")).tag(PersonalGoal.Period.week)
            }.pickerStyle(.segmented)
            HStack {
                Text(state.text("goalTarget"))
                TextField("", value: $draft.targetMinutes, format: .number.grouping(.never))
                    .proField(palette).frame(width: 80)
                    .accessibilityLabel(state.text("goalTarget"))
                Text(state.text("minutes")).foregroundStyle(.secondary)
            }
            Text(state.text("goalTargetRange")).font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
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
            VStack(alignment: .leading, spacing: 12) {
                Text(state.text("goalSites")).font(.headline)
                HStack {
                    TextField(state.text("goalSites"), text: $siteDraft, prompt: Text("example.com"))
                        .proField(palette).onSubmit(addSite)
                    Button(state.text("addTask"), action: addSite).disabled(siteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(draft.siteHosts.sorted(), id: \.self) { host in
                    HStack {
                        Text(host).font(.callout)
                        Spacer()
                        Button { draft.siteHosts.remove(host) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                            .accessibilityLabel(state.text("remove") + " · " + host)
                    }
                }
                if let siteError { Text(siteError).font(.caption).foregroundStyle(.red) }
                Text(state.text("goalSitesDetail")).font(.caption).foregroundStyle(.secondary)
                if !draft.siteHosts.isEmpty {
                    BrowserSetupView(browser: state.browser, state: state, compact: true)
                }
            }
            if stale || !validDraft {
                Text(state.text("editSnapshotChanged")).font(.callout).foregroundStyle(.secondary)
            }
            if let error = state.storageError { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("saveTask")) {
                    guard validDraft else{stale=true;return}
                    if state.saveGoal(draft) { dismiss() }
                }
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
                    .disabled(!validDraft || !state.storageReady || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || !(1...10080).contains(draft.targetMinutes))
            }
            if state.goals.contains(where: { $0.id == draft.id }) {
                Divider()
                Button(state.text("deleteGoal"), role: .destructive) { confirmingDeletion = true }
                    .disabled(!validDraft || !state.storageReady)
            }
        }.padding(24)
        }.frame(minWidth:300,idealWidth:440,maxWidth:440).frame(maxHeight:740)
            .workspaceDraftDirty(draft != initialGoal || !siteDraft.isEmpty)
            .background(FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle).background)
            .tint(FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle).accent)
            .preferredColorScheme(state.resolvedColorScheme).environment(\.locale, state.locale)
            .confirmationDialog(state.text("deleteGoal"), isPresented: $confirmingDeletion, titleVisibility: .visible) {
                Button(state.text("deleteGoal"), role: .destructive) {
                    guard validDraft,let original=stamp.original else{stale=true;return}
                    state.deleteGoal(original)
                    if state.storageError == nil { dismiss() }
                }
                Button(state.text("cancel"), role: .cancel) {}
            } message: { Text(state.text("deleteGoalDetail")) }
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
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            WorkspaceModalHeader(title:state.text("goalSelectApps"),closeLabel:state.text("done"),palette:palette,close:{dismiss()})
            WorkspaceSearchField(title:state.text("goalSearchApps"),query:$search,palette:palette)
            Text(state.text("goalOneAppOneGoal")).font(.caption).foregroundStyle(palette.secondary)
            ScrollView {
                LazyVStack(spacing:4) {
                    ForEach(apps.filter{search.isEmpty || ActivityView.name($0).localizedCaseInsensitiveContains(search)},id:\.self) {id in
                        let owner=state.goals.first{$0.id != goalID && $0.applicationIDs.contains(id)}
                        let excluded=state.activity.ledger.excluded.contains(id)
                        WorkspaceSelectionRow(selected:selection.contains(id),palette:palette,action:{
                            if selection.contains(id) {selection.remove(id)} else {selection.insert(id)}
                        }) {
                            VStack(alignment:.leading,spacing:3) {
                                Text(ActivityView.name(id)).font(.system(size:13,weight:.medium))
                                if let owner {Text(owner.title).font(.caption).foregroundStyle(palette.secondary)}
                                if excluded {Text(state.text("goalAppExcluded")).font(.caption).foregroundStyle(palette.secondary)}
                            }
                            Spacer(minLength:4)
                        }.disabled(owner != nil || (excluded && !selection.contains(id)))
                    }
                }
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            Button(state.text("done")){dismiss()}.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).frame(maxWidth:.infinity,alignment:.trailing)
        }.padding(18).frame(width:340,height:420).foregroundStyle(palette.ink).background(palette.panel)
            .onAppear {apps=installedApps()}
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                rangeMenu.fixedSize()
                rangeDetail
            }.fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                rangeMenu
                rangeDetail
            }
        }
        .popover(isPresented: $customOpen) {
            VStack(alignment: .leading, spacing: 16) {
                Text(state.text("rangeCustomTitle")).font(.headline).accessibilityAddTraits(.isHeader)
                DatePicker(state.text("rangeFrom"), selection: $start, displayedComponents: .date)
                DatePicker(state.text("rangeTo"), selection: $end, displayedComponents: .date)
                if end < start { Text(state.text("rangeInvalid")).font(.caption).foregroundStyle(.red) }
                HStack {
                    Button(state.text("cancel")) { customOpen = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(state.text("rangeApply")) {
                        state.selectReportRange(start: start, end: end); customOpen = false
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(end < start)
                }
            }.datePickerStyle(.field).padding(20).frame(width: 300).environment(\.locale, state.locale)
        }
    }

    @ViewBuilder private var rangeDetail: some View {
        if state.reportPeriod == .custom && state.reportRange.count == 1 {
            Button(state.text("todayTitle")) { state.selectReportPeriod(.today) }
                .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
        } else {
            Text(rangeTitle).font(.system(size: 13)).foregroundStyle(palette.secondary)
        }
    }

    private var rangeMenu: some View {
        Menu {
            ForEach(ReportPeriod.allCases, id: \.self) { period in
                Button {
                    if period == .custom {
                        start = state.reportRange.start
                        end = state.reportRange.end
                        customOpen = true
                    } else { state.selectReportPeriod(period) }
                } label: {
                    if state.reportPeriod == period {
                        Label(state.text(period.textKey), systemImage: "checkmark")
                    } else {
                        Text(state.text(period.textKey))
                    }
                }
            }
        } label: {
            Text(state.reportPeriod == .custom && state.reportRange.count == 1
                 ? rangeTitle : state.text(state.reportPeriod.textKey)).font(.system(size: 14, weight: .medium))
        }.controlSize(.large).accessibilityLabel(state.text("periodLabel"))
            .accessibilityValue(state.text(state.reportPeriod.textKey))
    }

    private var rangeTitle: String {
        let format = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(state.locale)
        let range = state.reportRange
        if range.count == 1 { return range.start.formatted(format) }
        return range.start.formatted(format) + " – " + range.end.formatted(format)
    }
}


struct TaskTimeEditor: View {
    @ObservedObject var state: AppState
    let task: FocusTask
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    @PlannerState<String> private var minutes = ""
    @PlannerState<String?> private var error = nil
    @FocusState private var inputFocused: Bool
    @PlannerState<UUID> private var openedWorkspace:UUID
    @PlannerState<[FocusSession]> private var originalManual:[FocusSession]
    private var currentManual:[FocusSession] {
        state.goalSessions.filter{$0.taskID==task.id && $0.isManual}.sorted{$0.id<$1.id}
    }
    private var validWorkspace:Bool {
        openedWorkspace==state.proWorkspaceGeneration && state.tasks.contains{$0.id==task.id} && originalManual==currentManual
    }
    init(state:AppState,task:FocusTask) {
        self.state=state;self.task=task
        _openedWorkspace=PlannerState(initialValue:state.proWorkspaceGeneration)
        _originalManual=PlannerState(initialValue:state.goalSessions.filter{$0.taskID==task.id && $0.isManual}.sorted{$0.id<$1.id})
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text("taskTimeDialog")).font(.system(size: 22, weight: .medium)).accessibilityAddTraits(.isHeader)
            Text(task.title).font(.system(size: 15)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                Text(state.text("taskTimeTotalLabel")).font(.system(size: 13, weight: .medium))
                TextField(state.text("taskTimeTotalLabel"), text: $minutes)
                    .proField(palette).monospacedDigit().focused($inputFocused)
                Text(state.text("taskTimeHintShort")).font(.system(size: 13)).foregroundStyle(.secondary)
                if !validWorkspace { Text(state.text("editSnapshotChanged")).font(.callout).foregroundStyle(.secondary) }
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(.red) }
            }
            HStack {
                Spacer()
                Button(state.text("cancel")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
                Button(state.text("saveTask")) { save() }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!validWorkspace || minutes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.storageReady)
            }
        }.padding(24).frame(idealWidth: 360, maxWidth: 380)
            .workspaceDraftDirty(!minutes.isEmpty && Int(minutes) != Int(ceil(state.taskFocusSeconds(task) / 60)))
            .onAppear {
                let elapsed = state.taskFocusSeconds(task)
                if elapsed > 0 { minutes = Int(ceil(elapsed / 60)).formatted(.number.grouping(.never).locale(state.locale)) }
                inputFocused = true
            }
    }

    private func save() {
        guard validWorkspace else{error=state.text("editSnapshotChanged");return}
        let value = minutes.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = try? FloatingPointFormatStyle<Double>.number.locale(state.locale).parseStrategy.parse(value)
        guard let total = parsed ?? Double(value.replacingOccurrences(of: ",", with: ".")) else {
            error = state.text("taskTimeInvalid")
            return
        }
        error = state.recordTaskTime(task, totalMinutes: total, complete: false)
        if error == nil { dismiss() }
    }
}

struct FocusTodaySummary: View {
    @ObservedObject var state: AppState
    @PlannerState<Bool> private var expanded = false
    private var sessions: [FocusSession] {
        let today = LocalDay.string(Date())
        return state.focusTimelineSessions.filter { $0.localDay == today }
    }
    var body: some View {
        let entries = sessions
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(state.text("focusToday")).font(.headline)
                Spacer()
                Text(state.actualActivityTime(entries.reduce(0) { $0 + $1.focusSeconds }))
                    .font(.headline).monospacedDigit()
            }
            ForEach(Array(entries.reversed().prefix(expanded ? entries.count : 4))) { session in
                HStack(spacing: 12) {
                    Image(systemName: session.isManual ? "pencil" : "timer").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.taskTitle ?? session.goalTitle ?? state.text("workspaceFreeFocus")).font(.callout).lineLimit(1)
                        Text(state.text(session.isManual ? "taskTimeManual" : "focus")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(state.elapsed(session.focusSeconds)).font(.caption).monospacedDigit()
                }
            }
            if entries.count > 4 {
                Button(expanded ? state.text("desktopActivityShowLess") :
                        state.text("desktopMoreCount") + " " + String(entries.count - 4)) {
                    expanded.toggle()
                }.controlSize(.large)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GoalPlanView: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let width: CGFloat
    let summary: GoalPlanSummary
    @PlannerState<Bool> private var explaining = false
    @PlannerState<Date?> private var historyAnchor:Date?
    private var calendar: Calendar { .current }

    var body: some View {
        let range = state.reportRange
        let history=GoalPlanHistoryWindow(plans:state.dailyGoalPlans,range:range,now:.now,retainedAnchor:historyAnchor)
        let split = width >= 540
        let layout = split ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        layout {
            overview(summary, range: range)
                .frame(width: split ? min(300, width * 0.37) : nil, alignment: .leading)
            GoalPlanHistory(cells:history.cells,visibleEnd:history.visibleEnd,range:range,state:state,palette:palette)
        }
        .padding(width < 400 ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .workspacePanel(palette, radius: 20)
        .onAppear {historyAnchor=history.anchor}
        .onChange(of:range){_,_ in historyAnchor=history.anchor}
    }

    private func overview(_ summary: GoalPlanSummary, range: ReportRange) -> some View {
        let single = range.count == 1
        let today = single && calendar.isDateInToday(range.start)
        return VStack(alignment: .leading, spacing: 12) {
            Text(state.text(single ? today ? "planToday" : "desktopPlanDay" : "desktopPlanRange"))
                .font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if let score = summary.score {
                Text(planPercent(score)).font(.system(size: width < 400 ? 44 : 52, weight: .semibold))
                    .monospacedDigit().foregroundStyle(palette.ink)
                VStack(spacing: 8) {
                    metric(single ? "desktopPlanGoals" : "desktopPlanDays", "\(summary.completed) / \(summary.count)")
                    metric("desktopPlanTime", state.actualActivityTime(summary.seconds))
                    if today && summary.remaining > 0 {
                        metric("desktopPlanLeft", state.actualActivityTime(ceil(summary.remaining)))
                    }
                }
            } else {
                Text(state.text("planUnknown")).font(.system(size: 14)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { explaining = true } label: {
                Text(state.text("desktopPlanHow"))
            }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32))
                .popover(isPresented: $explaining, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(state.text("planMethodLink")).font(.headline)
                        Text(state.text("desktopPlanNote"))
                        Text(state.text("goalTimeHow")).font(.headline)
                        Text(state.text("desktopPlanSources"))
                    }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        .padding(20).frame(width: 336)
                }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(state.text(key)).foregroundStyle(palette.secondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().fontWeight(.medium).fixedSize()
        }.font(.system(size: 14))
    }

}

func planPercent(_ score: Double) -> String {
    if score > 0 && score < 0.01 { return "<1%" }
    return "\(Int(score * 100))%"
}

private struct GoalPlanHistory: View {
    let cells: [GoalPlanDay]
    let visibleEnd:Date
    let range: ReportRange
    let state: AppState
    let palette: FocusPalette
    @PlannerState<Date?> private var hovered = nil
    private var calendar: Calendar { .current }

    var body: some View {
        let today = calendar.startOfDay(for: Date())
        let inspected = cells.first { $0.date == hovered }
        let format = Date.FormatStyle.dateTime.locale(state.locale).day().month(.abbreviated)
        let firstFormat=calendar.isDate(cells[0].date,equalTo:visibleEnd,toGranularity:.year) ? format:format.year()
        let endFormat=calendar.isDate(visibleEnd,equalTo:today,toGranularity:.year) ? format:format.year()
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(state.text("desktopPlanHistory")).fontWeight(.medium)
                Spacer(minLength: 0)
                Text(cells[0].date.formatted(firstFormat) + " – " + visibleEnd.formatted(endFormat))
                    .foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }.font(.system(size: 13))
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(i.isMultiple(of: 2) ? cells[i].date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)) : "")
                            .font(.system(size: 12)).foregroundStyle(palette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                    }
                }.frame(width: 32).accessibilityHidden(true)
                GeometryReader { bounds in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(0..<13, id: \.self) { week in
                                VStack(spacing: 0) {
                                    ForEach(0..<7, id: \.self) { weekday in
                                        let day = cells[week * 7 + weekday]
                                        cell(day, future: day.date > today,
                                             selected: day.date<=today && range.contains(day:day.id))
                                    }
                                }
                            }
                        }.frame(width: max(bounds.size.width, 13 * 17))
                    }.defaultScrollAnchor(.trailing).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                }.frame(height: 168)
            }
            ZStack(alignment: .trailing) {
                HStack(spacing: 6) {
                    Text("0%")
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { value in
                        Capsule().fill(fill(value)).frame(width: 16, height: 10)
                    }
                    Text("100%")
                }.opacity(inspected == nil ? 1 : 0)
                if let inspected {
                    Text(label(inspected)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                }
            }.font(.system(size: 12)).foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 16, alignment: .trailing)
        }
    }

    private func cell(_ day: GoalPlanDay, future: Bool, selected: Bool) -> some View {
        let active = (selected && range.count==1) || hovered == day.date
        let caption = label(day)
        return Button {
            if calendar.isDateInToday(day.date) { state.selectReportPeriod(.today) }
            else { state.selectReportRange(start: day.date, end: day.date) }
        } label: {
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            shape.fill(future ? Color.clear : fill(day.score))
                .overlay {
                    if (active || selected) && palette.isClassic {
                        shape.strokeBorder(palette.panel, lineWidth: active ? 4:3)
                    }
                    shape.strokeBorder(active ? palette.daySelection : selected ? palette.daySelection.opacity(0.65):palette.ink.opacity(day.score == nil ? 0.09 : 0.16),
                                       style: StrokeStyle(lineWidth: active ? 2 : selected ? 1.5:1,
                                                          dash: future ? [3, 3] : []))
                }
                .padding(2).frame(maxWidth: .infinity).frame(height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(future)
            .onHover { inside in
                if inside && !future { hovered = day.date }
                else if hovered == day.date { hovered = nil }
            }
            .help(caption).accessibilityLabel(caption).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func fill(_ score: Double?) -> Color {
        guard let score else { return palette.ink.opacity(0.025) }
        if palette.style == .midnight {
            return palette.midnightContribution(Int(ceil(min(1,max(0,score))*4)))
        }
        return palette.accent.opacity(score == 0 ? 0.09 : 0.24 + 0.76 * score)
    }

    private func label(_ day: GoalPlanDay) -> String {
        let date = day.date.formatted(.dateTime.locale(state.locale).day().month(.wide))
        return date + " · " + (day.score.map { planPercent($0) + " · \(day.completed)/\(day.plans.count)" }
                               ?? state.text("desktopPlanNoData"))
    }
}

struct BrowserSetupView: View {
    @ObservedObject var browser: BrowserActivity
    @ObservedObject var state: AppState
    var compact = false
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    @ViewBuilder private var connectionLinks: some View {
        if compact {
            Button(state.text("browserShowFiles")) { browser.showExtensionFiles() }
                .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
            Button(state.text("browserOpenExtensions")) { browser.openExtensions() }
                .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
        } else {
            Button(state.text("browserShowFiles")) { browser.showExtensionFiles() }
            Button(state.text("browserOpenExtensions")) { browser.openExtensions() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.text("browserDefault") + ": " + browser.browserName).font(.callout)
            if !compact {
                SettingsPicker(title: state.text("browserChoice"), selection: $browser.selectedID) {
                    Text(state.text("browserSystemDefault")).tag(String?.none)
                    ForEach(BrowserActivity.browsers) { item in Text(item.name).tag(Optional(item.id)) }
                }
            }
            if browser.browser != nil {
                if compact {
                    Toggle(state.text("browserTracking"), isOn: $browser.enabled).toggleStyle(ProToggleStyle(palette:palette))
                } else {
                    SettingsSwitch(title: state.text("browserTracking"), isOn: $browser.enabled, palette:palette)
                }
                Text(state.text("browserStatus_" + browser.status)).font(.caption).foregroundStyle(.secondary)
                if compact {
                    Button(state.text("browserInstallConnection")) { browser.installConnection() }
                        .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:34))
                } else {
                    Button(state.text("browserInstallConnection")) { browser.installConnection() }
                }
                Text(state.text("browserSetupSteps")).font(.caption).foregroundStyle(compact ? palette.secondary : Color.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { connectionLinks }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { connectionLinks }
                }
            } else {
                Text(state.text("browserUnsupported")).font(.caption).foregroundStyle(.secondary)
            }
            if let error = browser.setupError { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
}

private struct RecordedTimeCard: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let range: ReportRange
    let expanded:Bool
    @PlannerState private var insight: ProgressInsight?
    @PlannerState private var weekly:ProWeeklyReport?
    @PlannerState private var weekDetails=false
    @PlannerState private var selectedDay: String?
    @PlannerState private var review: EveningReviewRoute?
    @PlannerState private var refresh = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func text(_ ru:String,_ en:String) -> String { state.language == "ru" ? ru : en }
    private func minutes(_ value:Double) -> String {
        if value > 0 && value < 1 { return text("<1 мин","<1 min") }
        let m = Int(min(1_000_000,max(0,value.rounded())))
        let hours = m/60, rest = m%60
        return (hours > 0 ? "\(hours)" + text(" ч"," h") : "") +
            (rest > 0 || hours == 0 ? (hours > 0 ? " " : "") + "\(rest)" + text(" мин"," min") : "")
    }
    private func dateLabel(_ key:String,weekday:Bool = false) -> String {
        guard let date = LocalDay.date(key,timeZone:range.calendar.timeZone) else { return key }
        if weekday { return date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)) }
        return date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))
    }

    var body: some View {
        Group {
            if let insight {
                VStack(alignment:.leading,spacing:14) {
                    if expanded && state.hasPro,let weekly {
                        ProWeeklyReviewCard(state:state,tracker:state.activity,palette:palette,range:range,weekly:weekly)
                    } else {
                    VStack(alignment:.leading,spacing:12) {
                        HStack {
                            Text(text("Учтённое время","Time logged")).font(.headline)
                            Spacer()
                            if expanded && state.hasPro {
                                Button {
                                    if let week=ProWeeklyPeriod.range(calendar:range.calendar) {
                                        state.selectReportRange(start:week.start,end:week.end)
                                    }
                                } label:{
                                    Label(text("Итоги недели","Weekly review"),systemImage:"calendar")
                                        .font(.caption.weight(.medium))
                                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                                    .accessibilityIdentifier("progress.pro.weekly.open")
                                    .help(text("Последние 7 завершённых дней","Last 7 completed days"))
                            } else if insight.report.includesPartialDay {
                                Text(text("День ещё идёт","Day in progress")).font(.caption).foregroundStyle(palette.secondary)
                            }
                        }
                        if range.count > 366 {
                            Text(text("Последние 366 дней выбранного периода.","Last 366 days of the selected period."))
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                        basicSummary(insight.report)
                        if insight.report.days.count > 1 { chart(insight.report) }
                        else if let day=insight.report.days.first {
                            if day.actualMinutes>0 || day.plannedMinutes>0 {dayDetail(day)}
                            if range.calendar.isDateInToday(range.start) {
                                Button {state.workspaceModal = .daySummary} label:{Label(text("Итоги дня","Day summary"),systemImage:"chart.bar.xaxis")}
                                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                            }
                        }
                        if insight.report.current.actualMinutes <= 0 {
                            Text(text("За этот период нет записанного времени.","No time recorded in this period."))
                                .font(.callout).foregroundStyle(palette.secondary)
                        }
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:18)
                    .accessibilityIdentifier("progress.recordedTime")
                    if expanded && state.hasPro && range.count <= 366 {
                        VStack(alignment:.leading,spacing:12) {
                            HStack {
                                Text(text("План и фактическое время","Plan and actual time")).font(.headline)
                                Spacer()
                                ProBadge(palette:palette)
                            }
                            if insight.report.current.actualMinutes>0 { comparison(insight) }
                            step(insight)
                        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:18)
                            .accessibilityIdentifier("progress.pro.comparison")
                    }
                    }
                    if expanded && state.hasPro {
                        if weekly != nil {
                            Button {
                                withAnimation(reduceMotion ? nil:.focuselle(0.18)){weekDetails.toggle()}
                            } label:{
                                HStack(spacing:8) {
                                    Text(text("Подробный разбор и экспорт","Detailed breakdown and export")).font(.headline)
                                    Spacer(minLength:4)
                                    Image(systemName:"chevron.down").rotationEffect(.degrees(weekDetails ? 180:0))
                                        .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                                }.padding(14).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:14)
                            }.buttonStyle(WorkspaceRowStyle(palette:palette))
                                .accessibilityIdentifier("progress.pro.weekly.details")
                        }
                        if weekly == nil || weekDetails {
                            ProPeriodAllocationCard(state:state,palette:palette,insight:insight)
                            AdvancedPlanningInsightsCard(state:state,palette:palette)
                        }
                    }
                }
            } else { Color.clear.frame(height:1) }
        }
        .onReceive(state.$day.dropFirst()) { _ in refresh += 1 }
        .onReceive(state.$sessions.dropFirst()) { _ in refresh += 1 }
        .onReceive(state.$goals.dropFirst()) { _ in refresh += 1 }
        .onReceive(state.$tasks.dropFirst()) { _ in refresh += 1 }
        .onReceive(state.$goalActivity.dropFirst()) { _ in refresh += 1 }
        .onReceive(state.$dailyGoalPlans.dropFirst()) { _ in if expanded {refresh += 1} }
        .task(id:"\(refresh)-\(state.hasPro)-\(state.proWorkspaceGeneration)") {
            try? await Task.sleep(for:.milliseconds(90))
            guard !Task.isCancelled else{return}
            let paid=state.hasPro && expanded, owner=state.proWorkspaceGeneration
            let book = state.day, sessions = state.sessions, goals = state.goals, now = Date()
            let range = self.range, activity = state.goalActivity, tasks=state.tasks
            let snapshots=paid && range.count==7 ? state.dailyGoalPlans:[]
            let result = await Task.detached(priority:.userInitiated) {
                let report:ProAnalyticsReport
                let allocation:ProActivityAllocation?
                if paid {
                    let result=ProAnalytics.reportAndAllocation(dayBook:book,goals:goals,sessions:sessions,goalActivity:activity,
                        endingAt:range.end,dayCount:range.count,calendar:range.calendar,currentDate:now)
                    report=result.0;allocation=result.1
                } else {
                    report=ProAnalytics.report(dayBook:book,goals:goals,sessions:sessions,goalActivity:activity,tasks:tasks,
                        endingAt:range.end,dayCount:range.count,calendar:range.calendar,currentDate:now)
                    allocation=nil
                }
                var pending:[String:Int] = [:]
                for day in report.days {
                    if let date=LocalDay.date(day.day,timeZone:range.calendar.timeZone) {
                        pending[day.day] = book.pendingReview(on:date,now:now).count
                    }
                }
                let weekly=paid && range.count==7 ? ProWeeklyReport.make(report:report,allocation:allocation,
                    snapshots:snapshots,pending:pending,now:now,calendar:range.calendar):nil
                return (ProgressInsight(report:report,pending:pending,allocation:allocation),weekly)
            }.value
            guard !Task.isCancelled, (state.hasPro && expanded)==paid, state.proWorkspaceGeneration==owner else { return }
            insight = result.0;weekly = result.1
        }
        .focuselleSheet(item:$review) { EveningReviewView(state:state,route:$0) }
    }

    private func dayDetail(_ day:ProAnalyticsDay)->some View {
        let focus=min(day.actualMinutes,max(0,day.focusMinutes))
        let other=max(0,day.actualMinutes-focus)
        return VStack(alignment:.leading,spacing:8) {
            if day.actualMinutes>0 {
                GeometryReader {geo in
                    HStack(spacing:0) {
                        Rectangle().fill(palette.chartInk).frame(width:geo.size.width*focus/max(0.000001,day.actualMinutes))
                        Rectangle().fill(palette.chartTone(0.30)).frame(width:geo.size.width*other/max(0.000001,day.actualMinutes))
                    }.clipShape(Capsule())
                }.frame(height:10)
            }
            HStack(alignment:.top,spacing:12) {
                comparisonMetric(text("План","Plan"),day.plannedMinutes)
                comparisonMetric(text("Фокус","Focus"),focus)
                comparisonMetric(text("Остальное","Other"),other)
            }
        }
    }

    private func basicSummary(_ report:ProAnalyticsReport) -> some View {
        let totals=report.current
        return VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline,spacing:9) {
                Text(minutes(totals.actualMinutes)).font(.system(size:25,weight:.semibold)).monospacedDigit()
                Text(text("Занятия и фокус","Activities and focus")).font(.caption).foregroundStyle(palette.secondary)
            }
            if totals.unplacedMinutes > 0 && totals.unplacedMinutes == totals.manualMinutes {
                Text(text("Внесено вручную · ","Logged manually · ")+minutes(totals.manualMinutes))
                    .font(.caption).foregroundStyle(palette.secondary)
            } else if totals.unplacedMinutes > 0 {
                Text(text("Без точных интервалов · ","Without exact intervals · ")+minutes(totals.unplacedMinutes))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private func comparison(_ insight:ProgressInsight) -> some View {
        let totals=insight.report.current
        return VStack(alignment:.leading,spacing:6) {
            if insight.report.includesPartialDay && insight.report.previous.actualMinutes>0 {
                Button(text("Сравнить завершённые дни","Compare complete days")) {
                    let end=range.calendar.date(byAdding:.day,value:-1,to:range.calendar.startOfDay(for:.now)) ?? .now
                    let start=range.calendar.date(byAdding:.day,value:1-min(366,range.count),to:end) ?? end
                    state.selectReportRange(start:start,end:end)
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                 .help(text("Сегодня ещё идёт. Сравнение полных периодов точнее.","Today is in progress. Complete periods make a fairer comparison."))
            } else if let change=insight.delta {
                let label=text("к предыдущему периоду","vs previous period")
                Text((change>0 ? "+" : change<0 ? "−" : "")+minutes(abs(change))+" "+label)
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            if totals.totalPlans>0 {
                HStack(alignment:.top,spacing:18) {
                    comparisonMetric(text("План","Plan"),totals.plannedMinutes)
                    comparisonMetric(text("По плану","Against plan"),totals.plannedActualMinutes)
                    if totals.unplannedMinutes>0 { comparisonMetric(text("Вне плана","Unplanned"),totals.unplannedMinutes) }
                }
                GeometryReader {proxy in
                    let planned=max(0,totals.plannedActualMinutes)
                    let scale=max(1,totals.plannedMinutes,totals.actualMinutes,planned+max(0,totals.unplannedMinutes))
                    VStack(alignment:.leading,spacing:4) {
                        Capsule().fill(palette.chartTone(0.28)).frame(width:proxy.size.width*totals.plannedMinutes/scale,height:7)
                        HStack(spacing:0) {
                            Capsule().fill(palette.chartTone(0.9)).frame(width:proxy.size.width*planned/scale,height:9)
                            if totals.unplannedMinutes>0 {Capsule().fill(palette.chartTone(0.43)).frame(width:proxy.size.width*totals.unplannedMinutes/scale,height:9)}
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.frame(height:20)
            } else if totals.unplannedMinutes>0 {
                comparisonMetric(text("Вне плана","Unplanned"),totals.unplannedMinutes)
            }
        }
    }

    private func comparisonMetric(_ label:String,_ value:Double)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundStyle(palette.secondary)
            Text(minutes(value)).font(.system(size:20,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func bar(_ day:ProAnalyticsDay,peak:Double,dense:Bool)->some View {
        Button {
            withAnimation(reduceMotion ? nil : .focuselle(0.16)) {
                selectedDay = selectedDay == day.day ? nil : day.day
            }
        } label:{
            VStack(spacing:6) {
                GeometryReader {geo in
                    let w=min(18,max(6,(geo.size.width-9)/2))
                    HStack(alignment:.bottom,spacing:3) {
                        RoundedRectangle(cornerRadius:4).fill(palette.chartTone(0.27))
                            .frame(width:w,height:day.plannedMinutes>0 ? max(3,104*day.plannedMinutes/peak):1)
                        RoundedRectangle(cornerRadius:4).fill(palette.chartTone(selectedDay==nil || selectedDay==day.day ? 0.94:0.55))
                            .frame(width:w,height:day.actualMinutes>0 ? max(3,104*day.actualMinutes/peak):1)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
                }.frame(height:104)
                Text(dense ? String(day.day.suffix(2)):dateLabel(day.day,weekday:true)).font(.caption).lineLimit(1)
                    .foregroundStyle(selectedDay==day.day ? palette.ink:palette.secondary)
            }.padding(.vertical,4).frame(maxWidth:.infinity)
                .background(selectedDay==day.day ? palette.selected:.clear,in:RoundedRectangle(cornerRadius:9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(dateLabel(day.day)+" · "+text("План ","Plan ")+minutes(day.plannedMinutes)+" · "+text("Факт ","Actual ")+minutes(day.actualMinutes))
            .accessibilityLabel(dateLabel(day.day)+" · "+text("План ","Plan ")+minutes(day.plannedMinutes)+" · "+text("Факт ","Actual ")+minutes(day.actualMinutes))
            .accessibilityAddTraits(selectedDay==day.day ? .isSelected:[])
            .accessibilityIdentifier("progress.day."+day.day)
    }

    private func chart(_ report:ProAnalyticsReport) -> some View {
        let peak=reviewTimeCeiling((report.days.map{max($0.actualMinutes,$0.plannedMinutes)}.max() ?? 0)*60)/60
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:14) {
                ReviewChartLegend(palette:palette,label:text("План","Plan"),strength:0.27)
                ReviewChartLegend(palette:palette,label:text("Факт (занятия и фокус)","Actual (activities + focus)"),strength:0.94)
            }
            HStack(alignment:.top,spacing:10) {
                VStack(alignment:.trailing,spacing:0) {
                    Text(minutes(peak));Spacer(minLength:0);Text(minutes(peak/2));Spacer(minLength:0);Text("0")
                }.font(.system(size:10)).monospacedDigit().foregroundStyle(palette.secondary)
                    .frame(height:104).padding(.top,4).accessibilityHidden(true)
                ZStack(alignment:.top) {
                    ReviewChartGrid(palette:palette,height:104).padding(.top,4)
                    if report.days.count>7 {
                        ScrollView(.horizontal,showsIndicators:false) {
                            LazyHStack(alignment:.bottom,spacing:3) {
                                ForEach(report.days) { day in bar(day,peak:peak,dense:true).frame(width:33) }
                            }
                        }.frame(height:132).defaultScrollAnchor(.trailing)
                    } else {
                        HStack(alignment:.bottom,spacing:5) {
                            ForEach(report.days) { day in bar(day,peak:peak,dense:false) }
                        }
                    }
                }
            }
            if let day=report.days.first(where:{$0.day==selectedDay}) {
                dayDetail(day)
                HStack {
                    Text(dateLabel(day.day)).font(.callout).foregroundStyle(palette.secondary)
                    Spacer()
                    Text(day.actualMinutes>0 ? minutes(day.actualMinutes):text("Нет записей","No records"))
                        .font(.callout.weight(.medium)).monospacedDigit()
                    Button {
                        if let date=LocalDay.date(day.day,timeZone:range.calendar.timeZone) {
                            state.selectReportRange(start:date,end:date)
                            state.progressSection = .activities
                        }
                    } label:{
                        Label(text("Записи за день","Day records"),systemImage:"chevron.right")
                            .font(.caption.weight(.medium)).frame(minHeight:24)
                    }.buttonStyle(WorkspaceRowStyle(palette:palette))
                    .accessibilityLabel(text("Открыть записи за выбранный день","Open selected day's records"))
                }
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack {
                        Text(text("Дней с записями · ","Days with time · ")+String(report.current.activeDays)+text(" из "," of ")+String(report.days.count))
                        Spacer()
                        Text(text("Нажми на день, чтобы посмотреть время","Select a day to see time"))
                    }
                    VStack(alignment:.leading,spacing:4) {
                        Text(text("Дней с записями · ","Days with time · ")+String(report.current.activeDays)+text(" из "," of ")+String(report.days.count))
                        Text(text("Нажми на день, чтобы посмотреть время","Select a day to see time"))
                    }
                }.font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    @ViewBuilder private func step(_ insight:ProgressInsight) -> some View {
        let totals = insight.report.current
        switch insight.step {
        case .review(let day,let count):
            Button {
                if let date = LocalDay.date(day) { review = EveningReviewRoute(state,date:date) }
            } label: {
                Label(dateLabel(day)+text(" · Отметить занятия ("," · Review activities (")+String(count)+")",systemImage:"checklist")
            }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
        case .adjust(let count,let n):
            Text(text("Дней с превышением плана · ","Days over plan · ") + String(count) +
                 text(". В похожий день добавь к плану ещё ",". On similar days, allow an extra ") + minutes(Double(n)) + ".")
                .font(.callout).fixedSize(horizontal:false,vertical:true)
            planAction
        case .reserve(let n):
            Text(text("Оставь запас на дела вне расписания · ","Leave room for unscheduled work · ") + minutes(Double(n))).font(.callout)
            planAction
        case .repeatGoal(let title,let n):
            Text(text("Следующий шаг для «","Next step for “")+title+text("» · ","” · ")+minutes(Double(n))).font(.callout)
            planAction
        case .checkOverlap:
            Text(text("Пересечения учтены один раз. Проверь совпадающие интервалы · ","Overlaps counted once. Check overlapping entries · ") + minutes(totals.overlapMinutes)).font(.callout)
        case .record:
            Text(text("Заверши занятие или укажи фактическое время.","Finish an activity or log the time spent.")).font(.caption).foregroundStyle(palette.secondary)
        case .none: EmptyView()
        }
    }
    private var planAction:some View {
        Button {
            state.plannerDate = .now
            state.openPlanner()
        } label: {
            Label(text("Открыть календарь","Open calendar"),systemImage:"calendar")
        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
    }

}
