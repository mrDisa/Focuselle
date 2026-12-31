import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct WorkspaceView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var updates: UpdateController
    @ViewState<Bool> private var showSessionSetup = false
    @ViewState<Bool> private var profileMenuOpen = false
    @ViewState<String?> private var activityToDiscard = nil
    @FocusState private var profileTriggerFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState<Bool> private var showCustom = false
    @ViewState<Int> private var customWork = 40
    @ViewState<Int> private var customRest = 8
    @ViewState<String?> private var editingPresetID = nil
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    private var locked: Bool { state.timer.isRunning || state.hasProgress || !state.storageReady }

    init(state: AppState, profileMenuInitiallyOpen: Bool = false, updatesOverride: UpdateController? = nil) {
        self.state = state
        self.updates = updatesOverride ?? state.updates
        _profileMenuOpen = ViewState(initialValue: profileMenuInitiallyOpen)
    }

    private let sidebarWidth: CGFloat = 56
    private let railRowHeight: CGFloat = 48
    private struct RailDrag: Equatable {
        let screen: Screen
        let target: Int
        let displacement: CGFloat
    }
    @GestureState private var railDrag: RailDrag? = nil
    private var railPreview: [Screen] {
        guard let drag = railDrag else { return state.navigationOrder }
        return Screen.moving(drag.screen, to: drag.target, in: state.navigationOrder)
    }
    private var intervalPresentation: WorkspaceIntervalPresentation {
        .resolve(hasPomodoro: state.hasOpenInterval, hasActivity: state.day.active != nil)
    }

    private var showIntervalDock: Bool {
        let fullPage = !state.showsAccountProfile && !state.showsPlanComparison &&
            (state.screen == .home || state.screen == .focus)
        return intervalPresentation.showsDock(fullSessionPage: fullPage,
            conflictingActivity: fullPage && state.screen == .home && state.day.active != nil)
    }

    var body: some View {
        GeometryReader { geometry in
            let minimal = state.screen == .focus && (geometry.size.width < 390 || geometry.size.height < 560)
            let contentWidth = max(0, geometry.size.width - sidebarWidth)
            Group {
                if state.showsAccountAuth {
                    AccountAuthPage(state: state, account: state.account, palette: palette)
                } else {
                    HStack(spacing: 0) {
                        navigation.zIndex(1)
                        VStack(spacing: 0) {
                            if state.showsPlanComparison {
                                PlanComparisonPage(state: state, account: state.account, palette: palette).focusellePanelEntrance()
                            } else if state.showsAccountProfile {
                                AccountProfilePage(state: state, account: state.account, palette: palette).focusellePanelEntrance()
                            } else if minimal {
                                minimalFocus(size: CGSize(width: contentWidth, height: geometry.size.height))
                            } else if state.screen == .planner {
                                ActivityPlannerView(state: state, contentHeight: geometry.size.height, wide: contentWidth >= 724,
                                                    catalogWidth: contentWidth * 0.39)
                                    .padding(.horizontal, contentWidth < 440 ? 16 : 24)
                                    .padding(.top, geometry.size.height < 500 ? 8 : 16)
                                    .padding(.bottom, geometry.size.height < 500 ? 12 : 24)
                                    .frame(width: min(1120, contentWidth)).frame(maxWidth: .infinity)
                                    .transition(.identity)
                            } else if state.screen == .settings {
                                header.frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, contentWidth < 480 ? 16 : 24)
                                    .frame(width: min(920, contentWidth))
                                    .padding(.top, geometry.size.height < 500 ? 8 : 16)
                                SettingsView(state: state, compact: contentWidth < 480, initialArea: state.settingsArea)
                                    .id(state.settingsRequest)
                                    .frame(width: min(920, contentWidth)).frame(maxWidth: .infinity).focusellePanelEntrance()
                            } else {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 28) {
                                        if state.screen != .home && state.screen != .focus { header }
                                        StorageStatusView(state: state)
                                        content(contentWidth: contentWidth, contentHeight: geometry.size.height)
                                    }
                                    .padding(.horizontal, contentWidth < 440 ? 16 : 32)
                                    .padding(.top, 14).padding(.bottom, 24)
                                    .frame(width: min(1120, contentWidth), alignment: .leading)
                                    .frame(maxWidth: .infinity)
                                    .background(QuietScrollStyle())
                                }.id(state.screen).transition(.opacity)
                            }
                            if showIntervalDock {
                                if intervalPresentation == .activity, let entry=state.day.active {
                                    activityDock(entry)
                                } else {
                                    timerDock
                                }
                            }
                        }
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(palette.background,in:workspacePaneShape)
                        .clipShape(workspacePaneShape)
                        .overlay {
                            if palette.dark {
                                GeometryReader { geo in
                                    let r:CGFloat=12
                                    Path { path in
                                        path.move(to:CGPoint(x:0,y:geo.size.height))
                                        path.addLine(to:CGPoint(x:0,y:r))
                                        path.addQuadCurve(to:CGPoint(x:r,y:0),control:CGPoint(x:0,y:0))
                                        path.addLine(to:CGPoint(x:geo.size.width,y:0))
                                    }.stroke(palette.border.opacity(0.65),lineWidth:0.6)
                                }.allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            .accessibilityHidden(profileMenuOpen && !state.showsAccountAuth)
            .background((state.showsAccountAuth ? palette.background:palette.navigationBackground).ignoresSafeArea())
            .overlay(alignment: .bottomLeading) {
                if profileMenuOpen && !state.showsAccountAuth {
                    ProfileMenuOverlay(state: state, account: state.account, palette: palette,
                                       sidebarWidth: sidebarWidth, availableWidth: geometry.size.width,
                                       dismiss: dismissProfileMenu) { entry in
                        profileMenuOpen = false
                        entry.open(in: state)
                    }
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)))
                    .clipped()
                    .zIndex(2)
                }
            }
        }
        .workspaceModalHost(state:state,palette:palette)
        .workspaceDialogHost(state:state,palette:palette)
        .controlSize(.regular).tint(palette.accent)
        .frame(minWidth: 340, minHeight: 400)
        .overlay(alignment:.top) {
            if let notice=state.activityLaunchNotice {
                Label(state.text(notice.key),systemImage:"exclamationmark.circle")
                    .font(.system(size:12,weight:.medium))
                    .fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal,14).padding(.vertical,10)
                    .foregroundStyle(palette.ink)
                    .background(palette.elevated,in:RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(palette.border,lineWidth:1))
                    .padding(.top,8).padding(.horizontal,18)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with:.offset(y:reduceMotion ? 0:-6)))
                    .accessibilityLabel(state.text(notice.key))
            }
        }
        .animation(reduceMotion ? nil:.focuselle(0.18),value:state.activityLaunchNotice?.id)
        .task(id:state.activityLaunchNotice?.id) {
            guard let notice=state.activityLaunchNotice else{return}
            do {try await Task.sleep(for:.seconds(4))} catch{return}
            if state.activityLaunchNotice?.id==notice.id {state.activityLaunchNotice=nil}
        }
        .animation(reduceMotion ? nil : .focuselle(0.2), value: state.screen)
        .animation(reduceMotion ? nil : .focuselle(0.2), value: state.showsAccountAuth)
        .animation(reduceMotion ? nil : .focuselle(0.2), value: state.showsAccountProfile)
        .animation(reduceMotion ? nil : .focuselle(0.2), value: state.showsPlanComparison)
        .animation(reduceMotion ? nil : .focuselle(0.18), value: profileMenuOpen)
        .onChange(of: state.screen) { _, _ in profileMenuOpen = false }
        .onChange(of: state.settingsRequest) { _, _ in profileMenuOpen = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            profileMenuOpen = false
        }
        .onChange(of: state.showsAccountAuth) { _, _ in profileMenuOpen = false }
        .onChange(of: state.showsAccountProfile) { _, _ in profileMenuOpen = false }
        // The entire native traffic-light strip is one colour. The
        // rounded content surface begins below it rather than running a
        // rail-colour stripe through the green window button.
        .toolbarBackground(state.showsAccountAuth ? palette.background:palette.navigationBackground, for:.windowToolbar)
        .toolbarBackground(.visible,for:.windowToolbar)
        .alert(state.text("desktopMVPDiscardTitle"),isPresented:Binding(
            get:{activityToDiscard != nil},set:{if !$0 {activityToDiscard=nil}}),presenting:activityToDiscard) { id in
            Button(state.text("desktopMVPDiscard"),role:.destructive) {
                state.discardActivity(expectedID:id)
                activityToDiscard=nil
            }
            Button(state.text("cancel"),role:.cancel){activityToDiscard=nil}
        } message:{_ in Text(state.text("desktopMVPDiscardDetail"))}
    }

    private var workspacePaneShape:UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius:12,bottomLeadingRadius:0,bottomTrailingRadius:0,topTrailingRadius:0,style:.continuous)
    }
    private var navigation: some View {
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                ForEach(state.navigationOrder) { screen in
                    navigationButton(screen)
                        .offset(y: railOffset(screen))
                        .zIndex(railDrag?.screen == screen ? 2 : 1)
                        .animation(railDrag?.screen == screen || reduceMotion ? nil : .focuselle(0.16),
                                   value: railPreview)
                }
            }.coordinateSpace(name: "focuselle-navigation-rail")
            Spacer(minLength: 12)
            if let version=updates.availableVersion {
                Button {updates.checkForUpdates()} label:{
                    Image(systemName:"arrow.down.circle.fill").font(.system(size:19,weight:.medium))
                        .foregroundStyle(palette.accentLabel)
                        .frame(width:40,height:40)
                        .background(palette.selected,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                        .contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette:palette))
                    .accessibilityIdentifier("focuselle-update-badge")
                    .accessibilityLabel(state.text("updateAvailable")+" · "+version)
                    .delayedIconLabel(state.text("updateAvailable")+" · "+version,palette:palette)
            }
            ProfileMenuButton(state: state, account: state.account, palette: palette, menuOpen: $profileMenuOpen)
                .focused($profileTriggerFocused)
        }.padding(.top, 8).padding(.bottom, 16)
            .frame(width: sidebarWidth).frame(maxHeight: .infinity)
            .background {
                Rectangle().fill(palette.navigationBackground)
            }
    }

    private func dismissProfileMenu() {
        profileMenuOpen = false
        profileTriggerFocused = true
    }

    private func railOffset(_ screen: Screen) -> CGFloat {
        guard let original = state.navigationOrder.firstIndex(of: screen),
              let target = railPreview.firstIndex(of: screen) else { return 0 }
        if railDrag?.screen == screen, let drag = railDrag {
            return max(-CGFloat(original) * railRowHeight,
                       min(CGFloat(state.navigationOrder.count - 1 - original) * railRowHeight, drag.displacement))
        }
        return CGFloat(target - original) * railRowHeight
    }

    private func railReorderGesture(_ screen: Screen) -> some Gesture {
        LongPressGesture(minimumDuration: 0.30, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("focuselle-navigation-rail")))
            .updating($railDrag) { value, draft, _ in
                let dy: CGFloat
                switch value {
                case .first(true): dy = 0
                case .second(true, let drag): dy = drag?.translation.height ?? 0
                default: return
                }
                guard let target = Screen.navigationDestination(screen, displacement: Double(dy),
                    rowHeight: Double(railRowHeight), in: state.navigationOrder) else { return }
                draft = RailDrag(screen: screen, target: target, displacement: dy)
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value,
                      let target = Screen.navigationDestination(screen, displacement: Double(drag.translation.height),
                          rowHeight: Double(railRowHeight), in: state.navigationOrder) else { return }
                withAnimation(reduceMotion ? nil : .focuselle(0.16)) {
                    state.moveNavigation(screen, to: target)
                }
            }
    }

    private func railMove(_ screen: Screen, by amount: Int) {
        guard let index = state.navigationOrder.firstIndex(of: screen) else { return }
        withAnimation(reduceMotion ? nil : .focuselle(0.16)) { state.moveNavigation(screen, to: index + amount) }
    }

    private func navigationButton(_ screen: Screen) -> some View {
        let active = !state.showsAccountProfile && !state.showsPlanComparison && state.screen == screen
        let dragging = railDrag?.screen == screen
        let index = state.navigationOrder.firstIndex(of: screen) ?? 0
        return Button {
            guard railDrag == nil else { return }
            if screen == .planner { state.openPlanner() }
            else { state.screen = screen }
        } label: {
            Image(systemName: screen.symbol)
                .font(.system(size: 18, weight: active ? .medium : .regular))
                .foregroundStyle(active ? palette.accentLabel : palette.secondary)
                .frame(width: 40, height: 40)
                .background(active || dragging ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if dragging {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.accent.opacity(0.65))
                    }
                }
                .scaleEffect(dragging && !reduceMotion ? 1.06 : 1)
                .contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .simultaneousGesture(railReorderGesture(screen))
            .contextMenu {
                Button(state.text("navigationMoveUp")) { railMove(screen, by: -1) }.disabled(index == 0)
                Button(state.text("navigationMoveDown")) { railMove(screen, by: 1) }.disabled(index == state.navigationOrder.count - 1)
            }
            .delayedIconLabel(state.text(screen.titleKey), palette: palette, shortcut: screen.shortcut(in: state.navigationOrder), enabled: railDrag == nil)
            .accessibilityIdentifier("focuselle-navigation-" + screen.rawValue)
            .accessibilityLabel(state.text(screen.titleKey))
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityHint(screen.shortcut(in: state.navigationOrder) + " · " + state.text("navigationReorderHint"))
            .accessibilityAction(named: Text(state.text("navigationMoveUp"))) { railMove(screen, by: -1) }
            .accessibilityAction(named: Text(state.text("navigationMoveDown"))) { railMove(screen, by: 1) }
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
                    .disabled(!state.canToggleTimer)
            } else {
                Button(state.text("openFocusSession")) { state.screen = .focus }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity).background(palette.panel)
            .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
    }

    private func activityDock(_ entry:DayEntry) -> some View {
        TimelineView(.periodic(from:.now,by:1)) {tick in
            let countdown=ActivityCountdown(end:entry.end,now:tick.date)
            HStack(spacing:12) {
                Button {state.screen = .focus} label:{
                    HStack(spacing:10) {
                        ActivityIcon(item:entry.item,palette:palette,size:32)
                        VStack(alignment:.leading,spacing:4) {
                            Text(state.text(countdown.statusKey)).font(.system(size:12)).foregroundStyle(palette.secondary)
                            HStack(spacing:8) {
                                Text(countdown.digits).font(.system(size:20,weight:.medium)).monospacedDigit()
                                Text(state.title(entry.item)).font(.system(size:14)).foregroundStyle(palette.ink).lineLimit(1)
                            }
                        }.frame(maxWidth:.infinity,minHeight:40,alignment:.leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette:palette))
                    .accessibilityLabel(state.text("desktopMVPOpenActivity") + " · " + state.title(entry.item))
                    .accessibilityValue(Text(state.text(countdown.statusKey) + " · " + countdown.digits))
                    .help(state.title(entry.item))
                Button {
                    guard state.day.active?.id==entry.id,!state.dayError else{return}
                    state.finishActivity(expectedID: entry.id)
                } label:{
                    Image(systemName:"checkmark").font(.system(size:15,weight:.semibold))
                        .frame(width:40,height:40).foregroundStyle(palette.buttonInk)
                        .background(palette.accent,in:palette.actionShape)
                }.buttonStyle(FocusPressStyle()).disabled(state.dayError)
                    .accessibilityLabel(state.text("activityFinishAction")).help(state.text("activityFinishAction"))
            }.padding(.horizontal,16).padding(.vertical,12)
                .frame(maxWidth:.infinity).background(palette.panel)
                .overlay(alignment:.top){Rectangle().fill(palette.border).frame(height:1)}
                .accessibilityIdentifier("workspace-activity-dock")
        }
    }

    private func activityFocusStage(_ entry:DayEntry,diameter:CGFloat,small:Bool)->some View {
        TimelineView(.periodic(from:.now,by:1)) {tick in
            let countdown=ActivityCountdown(end:entry.end,now:tick.date)
            let duration=max(1,entry.end.timeIntervalSince(entry.start))
            let fraction=max(0,min(1,1-Double(countdown.seconds)/duration))
            VStack(spacing:small ? 12:22) {
                VStack(spacing:6) {
                    Text(state.title(entry.item))
                        .font(.system(size:small ? 19:25,weight:.semibold,design:.rounded))
                        .multilineTextAlignment(.center).lineLimit(3).accessibilityAddTraits(.isHeader)
                    if let goal=state.goals.first(where:{$0.id==entry.goalID}) {
                        Text(goal.title).font(.callout).foregroundStyle(palette.secondary).lineLimit(2)
                    }
                }
                ZStack {
                    Circle().stroke(palette.border,lineWidth:2)
                    Circle().trim(from:0,to:fraction).stroke(palette.accent,style:StrokeStyle(lineWidth:3,lineCap:.round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing:8) {
                        ActivityIcon(item:entry.item,palette:palette,size:small ? 30:42)
                        Text(state.text(countdown.statusKey)).font(.system(size:small ? 12:14,weight:.medium))
                            .foregroundStyle(palette.secondary)
                        Text(countdown.digits).font(.system(size:diameter*0.19,weight:.medium,design:.rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .accessibilityLabel(state.text("timerRemaining"))
                            .accessibilityValue(Text(Duration.seconds(countdown.seconds).formatted(.units(allowed:[.hours,.minutes,.seconds],width:.wide).locale(state.locale))))
                    }.padding(16)
                }.frame(width:diameter,height:diameter)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8){activityFocusActions(entry)}.fixedSize()
                    VStack(spacing:8){activityFocusActions(entry)}
                }
                Text(state.text("activityFinishHint")).font(.caption).foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity)
        }.accessibilityIdentifier("workspace-active-activity")
    }

    @ViewBuilder private func activityFocusActions(_ entry:DayEntry)->some View {
        Button {
            guard state.day.active?.id==entry.id,!state.dayError else{return}
            state.finishActivity(expectedID: entry.id)
        } label:{Label(state.text("activityFinishAction"),systemImage:"checkmark")}
            .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).disabled(state.dayError)
        Button(state.text("desktopMVPDiscard")){activityToDiscard=entry.id}
            .buttonStyle(WorkspaceActionStyle(palette:palette)).disabled(state.dayError)
    }

    private var sessionSubject:String {state.intervalSubject}

    private func sessionCaption(small: Bool) -> some View {
        VStack(spacing: 5) {
            Text(sessionSubject)
                .font(.system(size: small ? 17 : 25, weight: .semibold, design: .rounded))
                .lineLimit(2).help(sessionSubject).accessibilityAddTraits(.isHeader)
            if state.timer.phase == .focus, state.currentTaskTitle != nil, let goal = state.currentGoalTitle {
                Text(goal).font(.system(size: 13)).foregroundStyle(palette.secondary).lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func minimalFocus(size: CGSize) -> some View {
        let diameter = max(124, min(224, size.width - 44, size.height - 192))
        return ScrollView {
            VStack(spacing:16) {
                focusStage(diameter: diameter, small: true, wide: false)
                DistractionSetupButton(state:state,tracker:state.activity,palette:palette)
                FocusProtectionCard(state:state,tracker:state.activity,palette:palette)
            }.padding(16).frame(minHeight:size.height)
        }.scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func content(contentWidth: CGFloat, contentHeight: CGFloat) -> some View {
        switch state.screen {
        case .home: TodayView(state: state, wide: contentWidth >= 860, contentHeight: contentHeight)
        case .focus: modernFocus(contentWidth: contentWidth, contentHeight: contentHeight)
        case .activity: ReviewView(state: state, contentWidth: min(1120, contentWidth))
        case .settings, .planner: EmptyView()
        }
    }

    private func modernFocus(contentWidth: CGFloat, contentHeight: CGFloat) -> some View {
        let wide = contentWidth >= 540
        let diameter = min(contentWidth - 64, max(290, min(392, contentHeight * 0.55)))
        return VStack(spacing: 32) {
            focusStage(diameter: diameter, small: false, wide: wide)
                .padding(.top, max(0, (contentHeight - diameter - 268) / 2))
            DistractionSetupButton(state:state,tracker:state.activity,palette:palette).frame(maxWidth:560)
            FocusProtectionCard(state: state, tracker: state.activity, palette: palette)
                .frame(maxWidth: 560)
            if state.focusTimelineSessions.contains(where: { $0.localDay == LocalDay.string(Date()) }) {
                VStack(spacing: 18) {
                    Divider()
                    FocusTodaySummary(state: state)
                }.frame(maxWidth: 560)
            }
        }.frame(maxWidth: 720).frame(maxWidth: .infinity)
    }

    private func focusClock(diameter: CGFloat, wide: Bool) -> some View {
        let wave = state.timerFace == .scale
        let dialSize = wave ? diameter : diameter * (wide ? 326 / 338 * 0.88 : 0.82)
        return FocusDial(state: state, diameter: dialSize)
            .frame(width: wide ? nil : diameter, height: diameter)
            .frame(maxWidth: wide ? diameter * 1.33 : diameter)
            .background {
                if !wave {
                    FocusWave(color: palette.accent, wide: wide,
                              paused: reduceMotion || (state.hasProgress && !state.timer.isRunning))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder private func focusStage(diameter: CGFloat, small: Bool, wide: Bool) -> some View {
        if intervalPresentation == .activity, let entry=state.day.active {
            activityFocusStage(entry,diameter:diameter,small:small)
        } else {
            VStack(spacing: small ? 12 : 22) {
                sessionCaption(small: small)
                focusClock(diameter: diameter, wide: wide)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: small ? 6 : 10) { focusCommands(small: small) }.fixedSize()
                    VStack(spacing: 8) { focusCommands(small: small) }
                }
                if !state.hasOpenInterval && state.timer.phase != .focus { returnToFocus }
                savedSession
            }.frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func focusCommands(small: Bool) -> some View {
        TimerTransport(state: state, layout: small ? .compact : .focus)
        editSessionButton
    }

    @ViewBuilder private var editSessionButton: some View {
        if !state.hasOpenInterval {
            Button { showSessionSetup = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 20)
            }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 44, rounded: true))
                .help(state.text("desktopFocusParameters"))
                .accessibilityLabel(state.text("desktopFocusParameters"))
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
            Label(state.text("focusSessionSaved") + " · " + state.elapsed(entry.focusSeconds).replacingOccurrences(of: " ", with: "\u{00A0}"), systemImage: "checkmark.circle")
                .font(.system(size: 13)).foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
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
    func delayedIconLabel(_ text: String, palette: FocusPalette, before: Bool = false, shortcut: String? = nil, enabled: Bool = true) -> some View {
        modifier(DelayedIconLabel(title: text, palette: palette, before: before, shortcut: shortcut, enabled: enabled))
    }
}

private struct DelayedIconLabel: ViewModifier {
    let title: String
    let palette: FocusPalette
    let before: Bool
    let shortcut: String?
    let enabled: Bool
    @Environment(\.controlActiveState) private var window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState<Bool> private var hovering = false
    @ViewState<Bool> private var visible = false

    func body(content: Content) -> some View {
        let eligible = enabled && hovering && window != .inactive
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

final class QuietScroller: NSScroller {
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
