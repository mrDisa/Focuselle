import SwiftUI
import AppKit

private typealias WelcomeState<Value> = SwiftUI.State<Value>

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

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 680
            let inset: CGFloat = wide ? 32 : 16
            VStack(spacing: wide ? 22 : 14) {
                HStack(spacing: 12) {
                    if !wide { emblem(size: 46) }
                    Text("Focuselle").font(.system(size: 17, weight: .semibold, design: .rounded))
                    Text(stepCount).font(.caption).monospacedDigit().foregroundStyle(palette.secondary)
                    Spacer()
                    let exit = state.text(step == .tour && !state.day.configured ? "welcomeLater" : "welcomeExit")
                    Button { state.closeOnboarding() } label: {
                        Text(exit).font(.system(size:wide ? 14:12,weight:.medium))
                            .lineLimit(1).minimumScaleFactor(0.82).padding(.vertical,8).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(palette.secondary).keyboardShortcut(.cancelAction)
                        .help(exit).accessibilityLabel(exit)
                }
                HStack(spacing: 5) {
                    ForEach(WelcomeStep.allCases, id: \.rawValue) { page in
                        Capsule().fill(page.rawValue <= step.rawValue ? palette.accent : palette.border)
                            .frame(height: 3)
                    }
                }.accessibilityElement(children: .ignore).accessibilityLabel(stepCount)
                HStack(spacing: 32) {
                    if wide && step != .tour { emblem(size: min(232, area.size.width * 0.28, area.size.height * 0.52)) }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(state.text(step.titleKey))
                                .font(.system(size: wide ? 29 : 23, weight: .semibold, design: .rounded))
                                .accessibilityAddTraits(.isHeader)
                            Text(state.text(step.titleKey + "Hint"))
                                .font(.system(size: 14)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            switch step {
                            case .tour: tour(wide:wide)
                            case .interests: interests
                            case .routine: routine
                            case .goal: goal
                            case .habits: habits
                            case .reminders: CalendarReminderSettings(state:state,palette:palette,compact:true)
                            case .preview: preview
                            }
                        }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: wide ? max(0, area.size.height - 204) : 0, alignment: .leading)
                    }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).id(step)
                }.frame(maxHeight: .infinity)
                if failed { Text(state.text("welcomeError")).foregroundStyle(palette.error) }
                HStack(spacing: 10) {
                    if step != .tour {
                        Button {
                            failed = false
                            draft.step = WelcomeStep(rawValue: step.rawValue - 1) ?? .tour
                        } label: {
                            Image(systemName: "chevron.left").frame(width: 16)
                        }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 40))
                            .accessibilityLabel(state.text("back")).help(state.text("back"))
                    }
                    Spacer(minLength: 0)
                    if step != .preview {
                        Button(state.text("skip")) {
                            let previous = draft.step
                            draft.skip(day: state.day)
                            if previous == .routine { endTimeText = plannedTime(draft.endMinutes) }
                            query = ""
                        }.buttonStyle(.plain).foregroundStyle(palette.secondary)
                    }
                    Button(state.text(step == .preview ? "welcomeFinish" : "next")) {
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

    /// Small, concrete examples replace a long feature description. Tour never
    /// starts a timer, tracking, blocking, or notification permission by itself.
    private func tour(wide:Bool)->some View {
        let items:[(id:String,symbol:String)] = [
            ("Today","sun.max"),("Calendar","calendar"),("Goals","target"),("Focus","timer"),
            ("Progress","chart.bar.xaxis"),("Protection","shield.lefthalf.filled"),
            ("Account","person.crop.circle"),("Pro","clock.arrow.circlepath")
        ]
        return LazyVGrid(columns:[GridItem(.adaptive(minimum:wide ? 174:215),spacing:10,alignment:.top)],alignment:.leading,spacing:10) {
            ForEach(items,id:\.id){item in
                VStack(alignment:.leading,spacing:8) {
                    HStack(spacing:8) {
                        Image(systemName:item.symbol).font(.system(size:17,weight:.medium))
                            .foregroundStyle(palette.ink).frame(width:34,height:34)
                            .background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
                        Text(state.text("welcomeTour"+item.id+"Title")).font(.system(size:14,weight:.semibold))
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Text(state.text("welcomeTour"+item.id+"Detail")).font(.system(size:12.5))
                        .foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                }.padding(10).frame(maxWidth:.infinity,minHeight:wide ? 126:0,alignment:.topLeading)
                 .workspacePanel(palette,radius:14).accessibilityElement(children:.combine)
            }
        }.accessibilityIdentifier("welcome.featureTour")
    }

    private var interests: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 162), spacing: 8)], spacing: 8) {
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
            TextField(state.text("welcomeGoalName"), text: $draft.goal.title)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            Text(state.text("welcomeDaily")).font(.headline)
            HStack {
                ForEach([10, 15, 30, 60], id: \.self) { minutes in
                    Button { draft.goal.targetMinutes = minutes } label: {
                        Text(String(minutes)).frame(maxWidth: .infinity)
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: draft.goal.targetMinutes == minutes, rounded: true))
                        .accessibilityAddTraits(draft.goal.targetMinutes == minutes ? .isSelected : [])
                }
            }
            Stepper(state.minutes(draft.goal.targetMinutes), value: $draft.goal.targetMinutes, in: 1...1440)
                .monospacedDigit().controlSize(.large)
            if !state.goals.isEmpty { Text(state.text("welcomeExisting")).foregroundStyle(palette.secondary) }
        }
    }

    private var habits: some View {
        let options = draft.suggestions(state.pastimes.filter {
            (!state.day.hidden.contains($0.id) || draft.habits.contains($0.id)) &&
            (query.isEmpty || state.title($0).localizedStandardContains(query))
        })
        return VStack(alignment: .leading, spacing: 8) {
            TextField(state.text("search"), text: $query).textFieldStyle(.roundedBorder).controlSize(.large)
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
