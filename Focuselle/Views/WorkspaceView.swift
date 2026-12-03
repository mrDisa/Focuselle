import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct WorkspaceView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var updates: UpdateController
    var showMini: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState<Bool> private var showCustom = false
    @ViewState<Int> private var customWork = 40
    @ViewState<Int> private var customRest = 8
    @ViewState<String?> private var editingPresetID = nil
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    private var locked: Bool { state.timer.isRunning || state.hasProgress || !state.storageReady }

    init(state: AppState, showMini: @escaping () -> Void) {
        self.state = state
        self.updates = state.updates
        self.showMini = showMini
    }

    var body: some View {
        GeometryReader { geometry in
            let minimal = state.screen == .focus && (geometry.size.width < 390 || geometry.size.height < 560)
            HStack(spacing: 0) {
                navigation
                VStack(spacing: 0) {
                    if minimal {
                        minimalFocus(size: CGSize(width: geometry.size.width - 56, height: geometry.size.height))
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                header
                                if state.screen == .home || state.screen == .activity { SharedRangePicker(state: state) }
                                StorageStatusView(state: state)
                                content(compact: geometry.size.height < 780)
                            }
                            .padding(.horizontal, geometry.size.width < 540 ? 18 : 32).padding(.vertical, 24)
                            .frame(maxWidth: 860).frame(maxWidth: .infinity)
                            .background(QuietScrollStyle())
                        }.id(state.screen)
                        if state.screen != .focus { timerDock }
                    }
                }
            }
            .background(palette.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: showMini) { Image(systemName: "pip").frame(width: 26, height: 24) }
                        .help(state.text("miniTimer"))
                }
            }
        }
        .sheet(item: $state.editingTask) { task in TaskEditorView(state: state, task: task) }
        .controlSize(.small).tint(palette.accent)
        .frame(minWidth: 340, minHeight: 400)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: state.screen)
        .toolbarBackground(.ultraThinMaterial, for: .windowToolbar)
    }

    private var navigation: some View {
        VStack(spacing: 8) {
            ForEach([Screen.home, .focus, .activity]) { item in navigationButton(item) }
            Spacer(minLength: 12)
            if updates.availableVersion != nil {
                Button { updates.checkForUpdates() } label: {
                    Image(systemName: "arrow.down.circle.fill").frame(width: 40, height: 40)
                }.buttonStyle(.plain).help(state.text("updateAvailable"))
            }
            navigationButton(.settings)
        }.padding(.vertical, 14).frame(width: 56).frame(maxHeight: .infinity)
            .background(palette.panel)
            .overlay(alignment: .trailing) { Rectangle().fill(palette.border).frame(width: 1) }
    }

    private func navigationButton(_ screen: Screen) -> some View {
        Button { state.screen = screen } label: {
            Image(systemName: screen.symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(state.screen == screen ? palette.buttonInk : Color.secondary)
                .frame(width: 40, height: 40)
                .background(state.screen == screen ? palette.accent : .clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
            .accessibilityLabel(state.text(screen.titleKey))
            .accessibilityAddTraits(state.screen == screen ? .isSelected : [])
            .help(state.text(screen.titleKey) + " · " + (screen == .settings ? "⌘," : "⌘\(screen.shortcutNumber)"))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            if state.screen != .focus {
                Text(Date.now.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            Text(state.text(state.screen.titleKey))
                .font(.system(size: 30, weight: .semibold, design: .rounded)).tracking(-1)
        }
    }

    private var timerDock: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Menu {
                    ForEach(state.goals) { goal in
                        Button(goal.title) { state.selectGoal(goal) }
                    }
                    Divider()
                    Button(state.text("goalNoSelection")) { state.selectGoal(nil) }
                } label: {
                    Text(state.currentGoalTitle ?? state.text("goalChoose"))
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                    .disabled(!state.storageReady).help(state.text("goalChoose"))
                Button { state.screen = .focus } label: {
                    HStack(spacing: 8) {
                        Text(state.digits).font(.system(size: 18, weight: .medium, design: .monospaced))
                        Text(state.currentTaskTitle ?? state.text(state.phaseTitle))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(state.text("workspaceOpenTimer"))
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { state.toggleTimer() } label: {
                Image(systemName: state.timer.isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 42, height: 42).foregroundStyle(palette.buttonInk)
                    .background(palette.accent, in: Circle())
            }.buttonStyle(.plain).disabled(!state.storageReady || (state.timer.remaining == 0 && !state.autoAdvance))
                .accessibilityLabel(state.text(state.transportTitle))
        }.padding(.horizontal, 24).padding(.vertical, 14)
            .frame(maxWidth: .infinity).background(palette.panel)
            .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
    }

    private func minimalFocus(size: CGSize) -> some View {
        let diameter = max(120, min(210, size.width - 44, size.height - 195))
        return VStack(spacing: 12) {
            focusContext(compact: true)
            FocusDial(state: state).scaleEffect(diameter / 326).frame(width: diameter, height: diameter)
            TimerTransport(state: state)
            presetMenu
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(18)
    }

    @ViewBuilder private func content(compact: Bool) -> some View {
        switch state.screen {
        case .home: HomeView(state: state)
        case .focus: modernFocus(compact: compact)
        case .activity: ReviewView(state: state)
        case .settings: SettingsView(state: state)
        }
    }

    private func modernFocus(compact: Bool) -> some View {
        VStack(spacing: compact ? 14 : 20) {
            Text(state.text("focusWorkflow")).font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            focusContext(compact: false)
            HStack(spacing: 4) {
                modeTab("focus", phase: .focus)
                modeTab("shortBreak", phase: .shortBreak)
                modeTab("longBreak", phase: .longBreak)
            }.frame(maxWidth: 420)
            FocusDial(state: state).scaleEffect(compact ? 0.66 : 0.82)
                .frame(width: compact ? 216 : 268, height: compact ? 216 : 268)
            TimerTransport(state: state)
            presetMenu
            Text(state.text("focusSavedAutomatically")).font(.caption).foregroundStyle(.secondary)
            Divider()
            FocusTodaySummary(state: state)
        }.frame(maxWidth: 520).frame(maxWidth: .infinity)
    }

    private func focusContext(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 16) {
            HStack {
                if !compact { Text(state.text("focusGoal")).font(.caption).foregroundStyle(.secondary); Spacer() }
                Menu {
                    Button(state.text("goalNoSelection")) { state.selectGoal(nil) }
                    ForEach(state.goals) { goal in Button(goal.title) { state.selectGoal(goal) } }
                } label: {
                    Label(state.currentGoalTitle ?? state.text("workspaceFreeFocus"), systemImage: "target")
                        .lineLimit(1).font(.system(size: compact ? 12 : 14, weight: .semibold))
                }.menuStyle(.borderlessButton).disabled(!state.storageReady)
            }
            HStack {
                if !compact { Text(state.text("focusOptionalTask")).font(.caption).foregroundStyle(.secondary); Spacer() }
                Menu { taskMenuItems } label: {
                    Label(state.currentTaskTitle ?? state.text("withoutTask"), systemImage: "checklist")
                        .lineLimit(1).font(.system(size: compact ? 11 : 13))
                }.menuStyle(.borderlessButton).disabled(locked)
            }
        }.frame(maxWidth: .infinity).padding(compact ? 0 : 16)
            .background(compact ? Color.clear : palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func modeTab(_ title: String, phase: FocusTimer.Phase) -> some View {
        let selected = state.timer.phase == phase
        return Button { state.selectPhase(phase) } label: {
            Text(state.text(title))
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.ink : .secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 6).padding(.vertical, 12).frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    Capsule().fill(selected ? palette.accent : .clear).frame(width: 20, height: 2)
                }.contentShape(Rectangle())
        }.buttonStyle(FocusPressStyle()).disabled(locked)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var presetMenu: some View {
        Menu {
            ForEach(state.presets.filter(\.isPinned)) { preset in
                Button("\(preset.focusMinutes) / \(preset.shortBreakMinutes)") {
                    state.selectPreset(work: preset.focusMinutes, rest: preset.shortBreakMinutes)
                }
            }
            Divider()
            Button(state.text("customPreset")) { openCustomPreset() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "slider.horizontal.3")
                Text(String(format: state.text("focusDurationSummary"), locale: state.locale, state.workMinutes, state.restMinutes)).monospacedDigit()
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .disabled(locked).help(state.text("timerSettings"))
        .popover(isPresented: $showCustom) { customPresetEditor }
    }

    private func openCustomPreset() {
        customWork = state.workMinutes
        customRest = state.restMinutes
        editingPresetID = nil
        showCustom = true
    }

    private var customPresetEditor: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text("customPreset")).font(.system(size: 17, weight: .semibold))
            HStack(spacing: 10) {
                durationEditor(state.text("focus"), value: $customWork, limits: 1...240)
                durationEditor(state.text("shortBreak"), value: $customRest, limits: 1...120)
            }
            Button {
                state.saveCustomPreset(work: customWork, rest: customRest, editingID: editingPresetID)
                if state.storageError == nil { showCustom = false }
            } label: {
                Text(state.text("applyPreset")).font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(10)
                    .foregroundStyle(palette.buttonInk)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(FocusPressStyle()).disabled(locked || !(1...240).contains(customWork) || !(1...120).contains(customRest))
            let saved = state.presets.filter { $0.id.hasPrefix("custom-") }
            if !saved.isEmpty {
                Divider()
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(saved) { preset in
                            HStack {
                                Button {
                                    editingPresetID = preset.id
                                    customWork = preset.focusMinutes
                                    customRest = preset.shortBreakMinutes
                                } label: {
                                    HStack {
                                        Text("\(preset.focusMinutes) / \(preset.shortBreakMinutes)").monospacedDigit()
                                        Spacer()
                                        Image(systemName: editingPresetID == preset.id ? "checkmark" : "pencil")
                                    }.padding(8).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button(role: .destructive) {
                                    state.removeCustomPreset(preset)
                                    if editingPresetID == preset.id { editingPresetID = nil }
                                } label: { Image(systemName: "trash").padding(8) }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(locked)
                            }.background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.frame(maxHeight: 160)
            }
        }.padding(20).frame(width: 340).background(palette.background)
    }

    private func durationEditor(_ title: String, value: Binding<Int>, limits: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button { value.wrappedValue = max(limits.lowerBound, value.wrappedValue - 1) } label: {
                    Image(systemName: "minus").frame(width: 24, height: 28)
                }.buttonStyle(.plain)
                TextField("", value: value, format: .number.grouping(.never))
                    .textFieldStyle(.plain).multilineTextAlignment(.center)
                    .font(.system(size: 23, weight: .medium)).monospacedDigit()
                Button { value.wrappedValue = min(limits.upperBound, value.wrappedValue + 1) } label: {
                    Image(systemName: "plus").frame(width: 24, height: 28)
                }.buttonStyle(.plain)
            }
            Text(state.text("minutes")).font(.caption).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth: .infinity)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
    }

    @ViewBuilder private var taskMenuItems: some View {
        Button(state.text("withoutTask")) { state.chooseTask(nil) }
        ForEach(state.tasks.filter { task in !task.isCompleted && (state.currentGoalID == nil || state.goals.first { $0.id == state.currentGoalID }?.taskIDs.contains(task.id) == true) }) { task in
            Button(task.title) { state.chooseTask(task) }
        }
        Divider()
        Button(state.text("openTasks")) { state.screen = .home }
    }
}

struct StageNotice: View {
    @ObservedObject var state: AppState
    var icon: String
    var title: String
    var detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(state.text(title)).font(.title2)
            Text(state.text(detail)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(30).frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.07)))
    }
}

// Keep native scrolling and hit testing, with a quieter overlay indicator.
private struct QuietScrollStyle: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.scheduleUpdate() }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleUpdate()
        }
        func scheduleUpdate() {
            DispatchQueue.main.async { [weak self] in
                guard let scroll = self?.enclosingScrollView else { return }
                if !(scroll.verticalScroller is QuietScroller) {
                    scroll.verticalScroller = QuietScroller()
                }
                scroll.scrollerStyle = .overlay
                scroll.autohidesScrollers = true
                scroll.verticalScroller?.controlSize = .small
            }
        }
    }
}

private final class QuietScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) { }
    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.height > 0 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (dark ? NSColor(white: 0.24, alpha: 0.65) : NSColor(white: 0.2, alpha: 0.25)).setFill()
        let height = max(12, knob.height - 6)
        let slim = NSRect(x: knob.midX - 1.5, y: knob.midY - height / 2, width: 3, height: height)
        NSBezierPath(roundedRect: slim, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
