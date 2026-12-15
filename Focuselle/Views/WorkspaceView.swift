import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct WorkspaceView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var updates: UpdateController
    @ViewState<Bool> private var showSessionSetup = false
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

    private let sidebarWidth: CGFloat = 56

    var body: some View {
        GeometryReader { geometry in
            let minimal = state.screen == .focus && (geometry.size.width < 390 || geometry.size.height < 560)
            let contentWidth = max(0, geometry.size.width - sidebarWidth)
            HStack(spacing: 0) {
                navigation.zIndex(1)
                VStack(spacing: 0) {
                    if minimal {
                        minimalFocus(size: CGSize(width: contentWidth, height: geometry.size.height))
                    } else if state.screen == .planner {
                        ActivityPlannerView(state: state, contentHeight: geometry.size.height, wide: contentWidth >= 724,
                                            catalogWidth: contentWidth * 0.39)
                            .padding(.horizontal, contentWidth < 440 ? 16 : 24)
                            .padding(.vertical, geometry.size.height < 500 ? 12 : 24)
                            .frame(width: min(1120, contentWidth)).frame(maxWidth: .infinity)
                        if state.hasOpenInterval { timerDock }
                    } else if state.screen == .settings {
                        header.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, contentWidth < 480 ? 16 : 24)
                            .frame(width: min(920, contentWidth))
                            .padding(.top, geometry.size.height < 500 ? 12 : 24)
                        SettingsView(state: state, compact: contentWidth < 480)
                            .frame(width: min(920, contentWidth)).frame(maxWidth: .infinity)
                        if state.timer.isRunning || state.hasProgress { timerDock }
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 28) {
                                if state.screen != .home { header }
                                if state.dayError { Text(state.text("failed")).foregroundStyle(palette.error) }
                                StorageStatusView(state: state)
                                content(compact: geometry.size.height < 780, contentWidth: contentWidth, contentHeight: geometry.size.height)
                            }
                            .padding(.horizontal, contentWidth < 440 ? 16 : 32).padding(.vertical, 24)
                            .frame(width: min(1120, contentWidth), alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .background(QuietScrollStyle())
                        }.id(state.screen)
                        if state.screen != .focus && state.hasOpenInterval &&
                            (state.screen != .home || state.day.active != nil) { timerDock }
                    }
                }
            }
            .background(palette.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: showMini) { Image(systemName: "pip").frame(width: 26, height: 24) }
                        .help(state.text("miniTimer")).accessibilityLabel(state.text("miniTimer"))
                }
            }
        }
        .controlSize(.regular).tint(palette.accent)
        .frame(minWidth: 340, minHeight: 400)
        .animation(reduceMotion ? nil : .focuselle(0.2), value: state.screen)
        .toolbarBackground(.ultraThinMaterial, for: .windowToolbar)
    }

    private var navigation: some View {
        VStack(spacing: 8) {
            ForEach(Screen.navigation) { navigationButton($0) }
            Spacer(minLength: 12)
            if updates.availableVersion != nil {
                Button { updates.checkForUpdates() } label: {
                    Image(systemName: "arrow.down.circle").font(.system(size: 18))
                        .frame(width: 40, height: 40).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette: palette))
                    .delayedIconLabel(state.text("updateAvailable"), palette: palette)
            }
            navigationButton(.settings)
        }.padding(.vertical, 16)
            .frame(width: sidebarWidth).frame(maxHeight: .infinity)
            .background(palette.navigationBackground)
            .overlay(alignment: .trailing) { Rectangle().fill(palette.border).frame(width: 1) }
    }

    private func navigationButton(_ screen: Screen) -> some View {
        let active = state.screen == screen
        return Button {
            if screen == .planner { state.openPlanner() }
            else { state.screen = screen }
        } label: {
            Image(systemName: screen.symbol)
                .font(.system(size: 18, weight: active ? .medium : .regular))
                .foregroundStyle(active ? palette.accent : palette.secondary)
                .frame(width: 40, height: 40)
                .background(active ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .delayedIconLabel(state.text(screen.titleKey), palette: palette, shortcut: screen.shortcut)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityHint(screen.shortcut)
    }

    private var header: some View {
        Text(state.text(state.screen.titleKey))
            .font(.system(size: 34, weight: .medium)).foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
    }

    private var timerDock: some View {
        HStack(spacing: 12) {
            Button { state.screen = .focus } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.text(state.intervalStatus)).font(.system(size: 12)).foregroundStyle(palette.secondary)
                    HStack(spacing: 8) {
                        Text(state.digits).font(.system(size: 20, weight: .medium)).monospacedDigit()
                        Text(sessionSubject).font(.system(size: 14)).foregroundStyle(palette.ink).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(state.text("openFocusSession"))
            if state.timer.remaining > 0 {
                Button { state.toggleTimer() } label: {
                    Image(systemName: state.timer.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 40, height: 40).foregroundStyle(palette.buttonInk)
                        .background(palette.accent, in: palette.actionShape)
                }.buttonStyle(.plain).disabled(!state.storageReady)
                    .help(state.text(state.transportTitle)).accessibilityLabel(state.text(state.transportTitle))
            } else {
                Button(state.text("openFocusSession")) { state.screen = .focus }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity).background(palette.panel)
            .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
    }

    private var sessionSubject: String {
        if state.timer.phase == .focus {
            return state.currentTaskTitle ?? state.currentGoalTitle ?? state.text("workspaceFreeFocus")
        }
        return state.text(state.phaseTitle)
    }

    private var sessionCaption: some View {
        VStack(alignment: .leading, spacing: 4) {
            if state.hasOpenInterval {
                Text(state.text(state.intervalStatus)).font(.system(size: 13)).foregroundStyle(palette.secondary)
            }
            Text(sessionSubject).font(.system(size: 18, weight: .medium))
                .lineLimit(2).multilineTextAlignment(.leading)
            if state.timer.phase == .focus {
                if state.currentTaskTitle != nil, let goal = state.currentGoalTitle {
                    Text(goal).font(.system(size: 13)).foregroundStyle(palette.secondary).lineLimit(1)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func minimalFocus(size: CGSize) -> some View {
        let diameter = max(124, min(200, size.width - 44, size.height - 208))
        return focusStage(diameter: diameter, compact: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
    }

    @ViewBuilder private func content(compact: Bool, contentWidth: CGFloat, contentHeight: CGFloat) -> some View {
        switch state.screen {
        case .home: TodayView(state: state, wide: contentWidth >= 860, contentHeight: contentHeight)
        case .focus: modernFocus(compact: compact, contentWidth: contentWidth)
        case .activity: ReviewView(state: state, contentWidth: min(1120, contentWidth))
        case .settings, .planner: EmptyView()
        }
    }

    private func modernFocus(compact: Bool, contentWidth: CGFloat) -> some View {
        let wide = contentWidth >= 720
        let diameter = max(176, min(wide ? 326 : 286, contentWidth - 64))
        return VStack(alignment: .leading, spacing: 24) {
            if wide {
                HStack(spacing: 0) {
                    focusClock(diameter: diameter)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, minHeight: 338)
                        .background(palette.isClassic ? Color.clear : palette.selected.opacity(0.52))
                    VStack(alignment: .leading, spacing: 16) {
                        sessionCaption
                        Divider()
                        focusCommands(stacked: palette.isClassic)
                        savedSession
                    }.padding(24).frame(width: 248, alignment: .leading)
                }.workspacePanel(palette, radius: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                focusStage(diameter: diameter, compact: compact).padding(compact ? 16 : 24)
                    .workspacePanel(palette, radius: 16)
            }
            if state.focusTimelineSessions.contains(where: { $0.localDay == LocalDay.string(Date()) }) {
                FocusTodaySummary(state: state)
                    .padding(16).workspacePanel(palette, radius: 12)
            }
        }.frame(maxWidth: 800).frame(maxWidth: .infinity)
    }

    private func focusClock(diameter: CGFloat) -> some View {
        FocusDial(state: state).scaleEffect(diameter / 326)
            .frame(width: diameter, height: state.timerFace == .ring ? diameter : diameter * 0.76)
    }

    private func focusStage(diameter: CGFloat, compact: Bool) -> some View {
        VStack(spacing: compact ? 12 : 16) {
            sessionCaption
            focusClock(diameter: diameter)
            focusCommands(stacked: false)
            savedSession
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private func focusCommands(stacked: Bool) -> some View {
        if state.day.active != nil && !state.hasOpenInterval {
            Button(state.text("desktopMVPOpenActivity")) { state.screen = .home }
                .buttonStyle(WorkspaceActionStyle(palette: palette))
        } else {
            TimerTransport(state: state, stacked: stacked)
        }
        if !state.hasOpenInterval && state.day.active == nil {
            if state.timer.phase != .focus { returnToFocus }
            editSessionButton(stacked: stacked)
        }
    }

    @ViewBuilder private func editSessionButton(stacked: Bool) -> some View {
        if !state.hasOpenInterval {
            Button { showSessionSetup = true } label: {
                Label(state.text("desktopFocusParameters"), systemImage: "slider.horizontal.3")
                    .frame(maxWidth: stacked ? .infinity : nil)
            }.buttonStyle(WorkspaceActionStyle(palette: palette))
                .accessibilityLabel(state.text("focusChangeSession"))
                .disabled(!state.storageReady)
                .popover(isPresented: $showSessionSetup, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(state.text("timerSetup")).font(.system(size: 18, weight: .medium))
                            .accessibilityAddTraits(.isHeader)
                        focusContext(compact: true)
                        HStack(spacing: 8) {
                            Text(state.text("duration")).font(.system(size: 14)).foregroundStyle(palette.secondary)
                            Spacer(minLength: 4)
                            presetMenu
                        }
                        phaseMenu
                        HStack {
                            Spacer()
                            Button(state.text("doneAction")) { showSessionSetup = false }
                                .keyboardShortcut(.defaultAction)
                        }
                    }.frame(width: 292).padding(16)
                }
        }
    }

    @ViewBuilder private var savedSession: some View {
        if !state.hasOpenInterval, let entry = state.lastFinishedFocus {
            Label(state.text("focusSessionSaved") + " · " + state.elapsed(entry.focusSeconds), systemImage: "checkmark")
                .font(.system(size: 13)).foregroundStyle(palette.accent)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
    }

    private func focusContext(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 12) {
            HStack(spacing: 8) {
                Text(state.text("focusGoal")).font(.system(size: 14)).foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                Menu {
                    Button(state.text("goalNoSelection")) { state.selectGoal(nil) }
                    ForEach(state.goals) { goal in Button(goal.title) { state.selectGoal(goal) } }
                } label: {
                    Text(state.currentGoalTitle ?? state.text("goalNoSelection"))
                        .lineLimit(1).font(.system(size: compact ? 12 : 14))
                }.controlSize(.regular).disabled(locked)
                    .accessibilityLabel(state.text("focusGoal"))
                    .accessibilityValue(state.currentGoalTitle ?? state.text("goalNoSelection"))
            }
        }.frame(maxWidth: .infinity)
    }

    private var returnToFocus: some View {
        Button(state.text("backToFocus")) { state.selectPhase(.focus) }
            .buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(locked)
    }

    private var phaseMenu: some View {
        Picker(state.text("timerAlternatives"), selection: Binding(
            get: { state.timer.phase },
            set: { state.selectPhase($0) }
        )) {
            Text(state.text("focus")).tag(FocusTimer.Phase.focus)
            Text(state.text("shortBreak")).tag(FocusTimer.Phase.shortBreak)
            Text(state.text("longBreak")).tag(FocusTimer.Phase.longBreak)
        }.disabled(locked)
    }

    private var presetMenu: some View {
        Menu {
            ForEach(state.presets.filter(\.isPinned)) { preset in
                Button(String(format: state.text("focusDurationSummary"), locale: state.locale, preset.focusMinutes, preset.shortBreakMinutes)) {
                    state.selectPreset(work: preset.focusMinutes, rest: preset.shortBreakMinutes)
                }
            }
            Divider()
            Button(state.text("customPreset")) { openCustomPreset() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "slider.horizontal.3")
                Text(String(format: state.text("focusDurationSummary"), locale: state.locale, state.workMinutes, state.restMinutes)).monospacedDigit()
            }.font(.system(size: 13, weight: .regular)).foregroundStyle(.secondary)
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
            Text(state.text("customPreset")).font(.system(size: 18, weight: .medium)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                durationEditor(state.text("focus"), value: $customWork, limits: 1...240)
                durationEditor(state.text("shortBreak"), value: $customRest, limits: 1...120)
            }
            Button {
                state.saveCustomPreset(work: customWork, rest: customRest, editingID: editingPresetID)
                if state.storageError == nil { showCustom = false }
            } label: {
                Text(state.text("applyPreset")).font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(8)
                    .foregroundStyle(palette.buttonInk)
                    .background(palette.accent, in: palette.actionShape)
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
                                }.buttonStyle(.plain).accessibilityAddTraits(editingPresetID == preset.id ? .isSelected : [])
                                Button(role: .destructive) {
                                    state.removeCustomPreset(preset)
                                    if editingPresetID == preset.id { editingPresetID = nil }
                                } label: { Image(systemName: "trash").padding(8) }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(locked)
                                    .accessibilityLabel(state.text("removePreset") + " \(preset.focusMinutes) / \(preset.shortBreakMinutes)")
                            }.background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.frame(maxHeight: 160)
            }
        }.padding(20).frame(width: 340).background(palette.background)
    }

    private func durationEditor(_ title: String, value: Binding<Int>, limits: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .regular)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button { value.wrappedValue = max(limits.lowerBound, value.wrappedValue - 1) } label: {
                    Image(systemName: "minus").frame(width: 24, height: 28)
                }.buttonStyle(.plain).accessibilityLabel(state.text("decrease") + " · " + title)
                TextField(title, value: value, format: .number.grouping(.never))
                    .textFieldStyle(.plain).multilineTextAlignment(.center)
                    .accessibilityLabel(title + " · " + state.text("minutes"))
                    .font(.system(size: 23, weight: .medium)).monospacedDigit()
                Button { value.wrappedValue = min(limits.upperBound, value.wrappedValue + 1) } label: {
                    Image(systemName: "plus").frame(width: 24, height: 28)
                }.buttonStyle(.plain).accessibilityLabel(state.text("increase") + " · " + title)
            }
            Text(state.text("minutes")).font(.caption).foregroundStyle(.secondary)
        }.padding(12).frame(maxWidth: .infinity)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
    }


}

extension View {
    func delayedIconLabel(_ text: String, palette: FocusPalette, before: Bool = false, shortcut: String? = nil) -> some View {
        modifier(DelayedIconLabel(title: text, palette: palette, before: before, shortcut: shortcut))
    }
}

private struct DelayedIconLabel: ViewModifier {
    let title: String
    let palette: FocusPalette
    let before: Bool
    let shortcut: String?
    @Environment(\.controlActiveState) private var window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState<Bool> private var hovering = false
    @ViewState<Bool> private var visible = false

    func body(content: Content) -> some View {
        let eligible = hovering && window != .inactive
        content
            .accessibilityLabel(title)
            .onHover { inside in
                hovering = inside
                if !inside { visible = false }
            }
            .task(id: eligible) {
                guard eligible else { visible = false; return }
                do { try await Task.sleep(for: .milliseconds(600)) }
                catch { return }
                guard !Task.isCancelled, hovering else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { visible = true }
            }
            .overlay {
                if eligible && visible {
                    GeometryReader { bounds in
                        HStack(spacing: 12) {
                            Text(title)
                            if let shortcut {
                                Text(shortcut).foregroundStyle(palette.secondary).monospacedDigit()
                            }
                        }
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(palette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border))
                            .shadow(color: .black.opacity(palette.dark ? 0.24 : 0.09), radius: 8, y: 3)
                            .fixedSize()
                            .frame(width: bounds.size.width, height: bounds.size.height,
                                   alignment: before ? .trailing : .leading)
                            .offset(x: before ? -bounds.size.width - 8 : bounds.size.width + 12)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

struct QuietScrollStyle: NSViewRepresentable {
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
