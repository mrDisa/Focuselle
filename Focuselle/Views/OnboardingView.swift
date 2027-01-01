import SwiftUI
import AppKit

private typealias WelcomeState<Value> = SwiftUI.State<Value>

/// Lay out the workspace at its logical size, then scale it into the
/// physical window. Native titlebar controls stay outside this transform.
struct FocuselleScaleContainer<Content: View>: View {
    let percent: Int
    @ViewBuilder let content: Content
    private var requested: CGFloat { CGFloat(InterfaceZoomCommand.normalized(percent)) / 100 }
    var body: some View {
        GeometryReader { area in
            let width = max(1, area.size.width), height = max(1, area.size.height)
            // While the system is resizing a narrow window, never crop a
            // minimum-size editor or onboarding screen.
            let scale = min(requested, max(0.01, min(width / 340, height / 400)))
            content
                .frame(width: width / scale, height: height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: width, height: height, alignment: .topLeading)
                .clipped()
        }.frame(minWidth: max(340, 340 * requested), minHeight: max(400, 400 * requested))
    }
}

/// Browser-like zoom feedback is intentionally outside FocuselleScaleContainer:
/// the popup and hit targets remain the same physical size at every zoom level.
struct InterfaceZoomFeedback: ViewModifier {
    @ObservedObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            if let notice = state.interfaceZoomNoticeID {
                InterfaceZoomNotice(state: state, notice: notice,
                    palette: FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle))
                    .padding(.top, 10).padding(.trailing, 14)
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : -5)))
                    .zIndex(100)
            }
        }.animation(reduceMotion ? nil : .focuselle(0.18), value: state.interfaceZoomNoticeID != nil)
    }
}

struct InterfaceZoomNotice: View {
    @ObservedObject var state: AppState
    let notice: UUID
    let palette: FocusPalette
    @WelcomeState private var hovered = false
    private struct Lifetime: Hashable { let notice: UUID; let hovered: Bool }
    private var russian: Bool { state.language == "ru" }
    var body: some View {
        HStack(spacing: 4) {
            Text("\(state.interfaceScalePercent)%")
                .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 46).accessibilityLabel(russian ? "Масштаб \(state.interfaceScalePercent)%" : "Zoom \(state.interfaceScalePercent)%")
            action(.decrease, icon: "minus", label: russian ? "Уменьшить масштаб" : "Zoom out", enabled: state.interfaceScalePercent > 80)
            action(.increase, icon: "plus", label: russian ? "Увеличить масштаб" : "Zoom in", enabled: state.interfaceScalePercent < 150)
            Rectangle().fill(palette.border).frame(width: 1, height: 18).padding(.horizontal, 4)
                .accessibilityHidden(true)
            Button { state.applyInterfaceZoom(.reset) } label: {
                Text(russian ? "Сбросить" : "Reset").font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 7).frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(FocusPressStyle()).foregroundStyle(palette.secondary)
                .disabled(state.interfaceScalePercent == 100)
                .accessibilityIdentifier("interface.zoom.reset")
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.background, in: Capsule())
        .overlay { Capsule().strokeBorder(palette.border, lineWidth: 0.7) }
        .shadow(color: .black.opacity(palette.dark ? 0.30 : 0.10), radius: 8, y: 3)
        .fixedSize().accessibilityElement(children: .contain)
        .accessibilityIdentifier("interface.zoom.notice")
        .onHover { hovered = $0 }
        .task(id: Lifetime(notice: notice, hovered: hovered)) {
            guard !hovered else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled else { return }
            state.dismissInterfaceZoomNotice(notice)
        }
    }
    private func action(_ command: InterfaceZoomCommand, icon: String, label: String, enabled: Bool) -> some View {
        Button { state.applyInterfaceZoom(command) } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(FocusPressStyle()).foregroundStyle(palette.secondary)
            .disabled(!enabled).accessibilityLabel(label).help(label)
            .accessibilityIdentifier("interface.zoom." + icon)
    }
}

struct FocuselleRoot: View {
    @ObservedObject var state: AppState
    @ObservedObject private var updates:UpdateController
    @Environment(\.colorScheme) private var scheme

    init(state:AppState){self.state=state;updates=state.updates}

    var body: some View {
        Group {
        if state.showsInitialAccountAuth {
            AccountAuthPage(state: state, account: state.account,
                            palette: FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle),
                            initial: true)
                .frame(minWidth: 340, minHeight: 400)
        } else if state.showsOnboarding {
            OnboardingView(state: state)
                .frame(minWidth: 340, minHeight: 400)
        } else {
            WorkspaceView(state: state)
        }
        }.alert(state.language=="ru" ? "Установи Focuselle в «Программы»":"Install Focuselle in Applications",isPresented:$updates.showsInstallHelp) {
            Button(state.language=="ru" ? "Открыть «Программы»":"Open Applications") {
                NSWorkspace.shared.open(URL(fileURLWithPath:"/Applications",isDirectory:true))
            }
            Button(state.text("cancel"),role:.cancel){}
        } message:{
            Text(state.language=="ru" ? "Закрой Focuselle (⌘Q), перетащи Focuselle.app из скачанного образа в «Программы» через Finder, запусти оттуда и повтори обновление." : "Quit Focuselle (⌘Q), drag Focuselle.app from the downloaded disk image into Applications using Finder, reopen that copy and try updating again.")
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var state: AppState
    @WelcomeState private var draft: WelcomeDraft
    @WelcomeState private var openedWorkspace:UUID
    @WelcomeState private var endTimeText: String
    @WelcomeState private var query = ""
    @WelcomeState private var failed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: AppState, draft: WelcomeDraft? = nil) {
        self.state = state
        let initial = draft ?? WelcomeDraft(day: state.day)
        _draft = WelcomeState(initialValue: initial)
        _openedWorkspace=WelcomeState(initialValue:state.proWorkspaceGeneration)
        _endTimeText = WelcomeState(initialValue: plannedTime(initial.endMinutes))
    }

    private var palette: FocusPalette {
        FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
    }

    private var step: WelcomeStep { draft.step }
    private var stepCount: String { "\(step.rawValue + 1) / \(WelcomeStep.allCases.count)" }
    private var ru: Bool { state.language == "ru" }
    private func t(_ russian: String, _ english: String) -> String { ru ? russian : english }
    private var stepLabel: String {
        t("Шаг \(step.rawValue + 1) из \(WelcomeStep.allCases.count)",
          "Step \(step.rawValue + 1) of \(WelcomeStep.allCases.count)")
    }


    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 680
            let inset: CGFloat = wide ? (step == .tour ? 23 : 32) : 14
            VStack(spacing: 12) {
                HStack(spacing: 9) {
                    emblem(size: wide ? 38 : 32)
                    Text("Focuselle").font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 4)
                    let exit = state.text(step == .tour && !state.day.configured ? "welcomeLater" : "welcomeExit")
                    Button { state.closeOnboarding() } label: {
                        Text(exit).font(.system(size:wide ? 13:12,weight:.medium))
                            .lineLimit(1).minimumScaleFactor(0.82).padding(.vertical,8).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(palette.secondary).keyboardShortcut(.cancelAction)
                        .help(exit).accessibilityLabel(exit)
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(stepLabel).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(palette.secondary)
                    HStack(spacing: 5) {
                        ForEach(WelcomeStep.allCases, id: \.rawValue) { page in
                            Capsule().fill(page.rawValue <= step.rawValue ? palette.accent : palette.border)
                                .frame(height: 3)
                        }
                    }.accessibilityElement(children: .ignore).accessibilityLabel(stepCount)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(state.text(step.titleKey))
                                .font(.system(size: wide ? 27 : 22, weight: .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text(state.text(step.titleKey + "Hint"))
                                .font(.system(size: 13)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        switch step {
                        case .tour: tour(wide:wide)
                        case .interests: interests
                        case .routine: routine
                        case .goal: goal
                        case .habits: habits
                        case .reminders:
                            CalendarReminderSettings(state:state,palette:palette,compact:true)
                                .padding(14).workspacePanel(palette,radius:14)
                        case .preview: preview
                        }
                    }.padding(.horizontal, 2).padding(.vertical, 4)
                        .frame(maxWidth: step == .tour ? 800 : 540, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).id(step)
                    .frame(maxHeight: .infinity)
                if failed { Text(state.text("welcomeError")).foregroundStyle(palette.error) }
                HStack(spacing: 10) {
                    if step != .tour {
                        Button {
                            failed = false
                            draft.step = WelcomeStep(rawValue: step.rawValue - 1) ?? .tour
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left").font(.caption.weight(.semibold))
                                if wide { Text(state.text("back")) }
                            }.frame(minWidth: 16)
                        }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 40))
                            .accessibilityLabel(state.text("back")).help(state.text("back"))
                    }
                    Spacer(minLength: 0)
                    if step != .preview && step != .tour {
                        Button(state.text("skip")) {
                            let previous = draft.step
                            draft.skip(day: state.day)
                            if previous == .routine { endTimeText = plannedTime(draft.endMinutes) }
                            query = ""
                        }.buttonStyle(.plain).foregroundStyle(palette.secondary)
                    }
                    Button(state.text(step == .preview ? "welcomeFinish" : step == .tour ? "welcomeSetup" : "next")) {
                        if step == .preview {
                            failed = !state.finishOnboarding(draft,workspace:openedWorkspace)
                        } else {
                            if step == .routine, let value = planMinute(endTimeText) {
                                draft.endMinutes = value == 0 ? 1440 : value
                                endTimeText = plannedTime(value)
                            }
                            query = ""
                            draft.advance()
                        }
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, minimumHeight: 42, rounded: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled((step == .goal && draft.goalTitle.isEmpty) || (step == .routine && planMinute(endTimeText) == nil))
                }
            }.padding(inset)
        }
        .onChange(of:state.proWorkspaceGeneration) { _, value in
            openedWorkspace=value
            draft=WelcomeDraft(day:state.day)
            endTimeText=plannedTime(draft.endMinutes)
            query="";failed=false
        }
        .frame(maxWidth: 860, maxHeight: 620)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background).foregroundStyle(palette.ink).tint(palette.accent)
    }

    private func emblem(size: CGFloat) -> some View {
        ZStack {
            FocusWave(color: palette.accent, wide: false, paused: reduceMotion, cycle: 13,
                      lineWidth: size < 60 ? 2 : 1)
            Image(systemName: step.symbol).font(.system(size: size * 0.26, weight: .light))
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: step)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }

    /// The shortcut is a passive demonstration, never a request for access.
    /// No account, tracking, notification or blocking setting changes on this step.
    private func tour(wide:Bool)->some View {
        let items:[(id:String,symbol:String)] = [
            ("Today","sun.max"),("Calendar","calendar"),("Goals","target"),("Focus","timer"),
            ("Progress","chart.bar.xaxis"),("Protection","shield.lefthalf.filled"),
            ("Account","person.crop.circle"),("Pro","clock.arrow.circlepath")
        ]
        let columnCount = wide ? 2 : 1
        return VStack(alignment: .leading, spacing: 12) {
            quickCaptureExample
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8, alignment: .top), count: columnCount),
                      alignment: .leading, spacing: 8) {
                ForEach(items,id:\.id){item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName:item.symbol).font(.system(size:16,weight:.medium))
                            .foregroundStyle(palette.ink).frame(width:32,height:32)
                            .background(palette.elevated,in:RoundedRectangle(cornerRadius:8))
                        VStack(alignment:.leading,spacing:4) {
                            Text(state.text("welcomeTour"+item.id+"Title")).font(.system(size:13.5,weight:.semibold))
                                .fixedSize(horizontal:false,vertical:true)
                            Text(tourDetail(item.id)).font(.system(size:12))
                                .foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer(minLength:0)
                    }.padding(8).frame(maxWidth:.infinity,minHeight:wide ? 59 : nil,alignment:.topLeading)
                        .workspacePanel(palette,radius:12).accessibilityElement(children:.combine)
                        .help(state.text("welcomeTour"+item.id+"Detail"))
                }
            }
        }.accessibilityIdentifier("welcome.featureTour")
    }

    private func tourDetail(_ id: String) -> String {
        guard ["ru","en"].contains(state.language) else { return state.text("welcomeTour"+id+"Detail") }
        switch id {
        case "Today": return t("Следующее занятие, свободное время и итоги.", "Next activity, free time and daily review.")
        case "Calendar": return t("План, перенос занятий и импорт .ics.", "Plan, reschedule and import .ics events.")
        case "Goals": return t("Норма времени и регулярные привычки.", "Time targets and habits you can stick to.")
        case "Focus": return t("Работа, отдых и таймер в меню Mac.", "Work, breaks and a menu-bar timer.")
        case "Progress": return t("План и факт, время по целям и графики.", "See planned vs actual time and goal charts.")
        case "Protection": return t("Учёт по желанию; строгие режимы в Pro.", "Optional app tracking; strict protection in Pro.")
        case "Account": return t("Гостевой режим или синхронизация в профиле.", "Use as a guest or enable sync in your profile.")
        case "Pro": return t("Расширенный разбор и автоматизация. Покупка пока недоступна.", "Advanced review and automation. Purchasing is not available yet.")
        default: return state.text("welcomeTour"+id+"Detail")
        }
    }

    private var quickCaptureExample: some View {
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Label(t("Добавляй занятия из любого приложения", "Add activities from any app"),
                          systemImage: "keyboard").font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 8)
                    ShortcutKeycaps(keys: "⌃⌥N", palette: palette)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 7) {
                    Label(t("Добавляй занятия из любого приложения", "Add activities from any app"),
                          systemImage: "keyboard").font(.system(size: 15, weight: .semibold))
                    ShortcutKeycaps(keys: "⌃⌥N", palette: palette)
                }
            }
            Text(t("После настройки нажми эти клавиши, пока Focuselle запущен. Все сочетания — в меню профиля.",
                   "After setup, press these keys while Focuselle is running. Find all shortcuts in the profile menu."))
                .font(.system(size: 12.5)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.selected, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityIdentifier("welcome.quickCapture")
    }

    private var interests: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(t("Выбери любые подходящие", "Choose any that fit")).font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                Text(t("Выбрано: \(draft.interests.count)", "Selected: \(draft.interests.count)"))
                    .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(palette.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), spacing: 8)], spacing: 8) {
            ForEach(activityCategories, id: \.self) { category in
                let selected = draft.interests.contains(category)
                Button {
                    if selected { draft.interests.remove(category) }
                    else { draft.interests.insert(category) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: selected ? "checkmark.circle.fill" : categorySymbol(category)).frame(width: 20)
                        Text(state.text(category)).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 12).frame(minHeight: 46)
                        .foregroundStyle(selected ? palette.buttonInk : palette.ink)
                        .background(selected ? palette.accent : palette.panel, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
            }
        }
    }

    private var routine: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text("desktopDayEnd")).font(.system(size: 14, weight: .medium))
            PlanTimePicker(time: $endTimeText, palette: palette,
                           hourLabel: state.text("hoursShort"), minuteLabel: state.text("minute"),
                           inputLabel: state.text("desktopDayEnd"))
            if planMinute(endTimeText) == nil {
                Text(state.text("welcomeTimeFormat")).font(.caption).foregroundStyle(palette.error)
            }
            Divider()
            SettingsPicker(title: state.text("recommendationTime"), selection: $draft.window) {
                ForEach(activityDurations, id: \.self) { Text(state.minutes($0)).tag($0) }
            }
        }.controlSize(.large).padding(18).workspacePanel(palette, radius: 16)
    }

    private var goal: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t("Название цели", "Goal name")).font(.system(size: 13, weight: .medium))
            TextField(state.text("welcomeGoalName"), text: $draft.goal.title)
                .proField(palette)
                .accessibilityLabel(t("Название цели", "Goal name"))
            Text(state.text("welcomeDaily")).font(.system(size: 14, weight: .medium))
            HStack {
                ForEach([10, 15, 30, 60], id: \.self) { minutes in
                    Button { draft.goal.targetMinutes = minutes } label: {
                        Text(String(minutes)).frame(maxWidth: .infinity)
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: draft.goal.targetMinutes == minutes))
                        .accessibilityAddTraits(draft.goal.targetMinutes == minutes ? .isSelected : [])
                }
            }
            Stepper(state.minutes(draft.goal.targetMinutes), value: $draft.goal.targetMinutes, in: 1...1440)
                .monospacedDigit().controlSize(.large)
            if !state.goals.isEmpty { Text(state.text("welcomeExisting")).foregroundStyle(palette.secondary) }
        }.padding(14).workspacePanel(palette, radius: 14)
    }

    private var habits: some View {
        let options = draft.suggestions(state.pastimes.filter {
            (!state.day.hidden.contains($0.id) || draft.habits.contains($0.id)) &&
            (query.isEmpty || state.title($0).localizedStandardContains(query))
        })
        return VStack(alignment: .leading, spacing: 8) {
            WorkspaceSearchField(title:state.text("search"),query:$query,palette:palette)
            Text(t("Выбрано привычек: \(draft.habits.count)", "Habits selected: \(draft.habits.count)"))
                .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
            if options.isEmpty { Text(state.text("welcomeNoResults")) }
            LazyVStack(spacing: 4) {
                ForEach(options) { item in
                    Button { draft.toggleHabit(item.id) } label: {
                        HStack(spacing: 8) {
                            ActivityIcon(item: item, palette: palette)
                            Text(state.title(item)).multilineTextAlignment(.leading)
                            Spacer()
                            Text(state.minutes(item.minutes)).foregroundStyle(palette.secondary)
                            Image(systemName: draft.habits.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18))
                        }.padding(8).background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(draft.habits.contains(item.id) ? .isSelected : [])
                }
            }
        }
    }

    private func membership(_ id: String, in selection: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue.contains(id) }, set: { enabled in
            if enabled { selection.wrappedValue.insert(id) }
            else { selection.wrappedValue.remove(id) }
        })
    }

    private var preview: some View {
        let items = draft.habits.compactMap { id in state.pastimes.first { $0.id == id } }
        let existing = Set(state.day.plans(on: .now).map { $0.item.id })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "timer").font(.system(size: 19, weight: .medium)).foregroundStyle(palette.secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.text("welcomeFirstStep")).font(.callout.weight(.semibold))
                    Text(state.text("welcomeFirstStepHint")).font(.caption).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                ShortcutKeycaps(keys: "⌃⌥N", palette: palette)
                Text(t("Быстро добавить занятие после настройки", "Quick add an activity after setup"))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Divider()
            Text(state.text("desktopDailyGoals")).font(.headline)
            if !draft.goalTitle.isEmpty {
                Label(draft.goalTitle + " · " + state.minutes(draft.goal.targetMinutes), systemImage: "target")
            } else if state.goals.isEmpty {
                Text(state.text("welcomeNoGoal")).foregroundStyle(palette.secondary)
            }
            ForEach(state.goals) { goal in Text(goal.title) }
            Divider()
            Text(state.text("desktopHabits")).font(.headline)
            if items.isEmpty { Text(state.text("welcomeNoHabits")).foregroundStyle(palette.secondary) }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        ActivityIcon(item: item, palette: palette)
                        Text(state.title(item))
                        Spacer()
                        Text(state.minutes(item.minutes)).foregroundStyle(palette.secondary)
                    }
                    if !existing.contains(item.id) {
                        Toggle(state.text("desktopPlannerAddToday"), isOn: membership(item.id, in: $draft.planned))
                    }
                    if !draft.goalTitle.isEmpty && state.day.goalAssignments?[item.id] == nil {
                        Toggle(state.text("welcomeLink") + " «" + draft.goalTitle + "»", isOn: membership(item.id, in: $draft.linked))
                    }
                }.toggleStyle(.checkbox)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).workspacePanel(palette, radius: 16)
    }
}
