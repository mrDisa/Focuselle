import SwiftUI
import AppKit
import UserNotifications
import Combine
import Carbon

#if !FOCUS_WINDOW_TESTS
@main
#endif
struct FocuselleApp: App {
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    init() {
        // Read-only diagnostic mode: no windows, tracking, timer or storage startup.
        if CommandLine.arguments.contains("--notification-probe") {
            let center = UNUserNotificationCenter.current()
            center.delegate = delegate
            Task { @MainActor in
                let client = SystemActivityNotificationClient()
                let access = await client.access()
                guard access.allowed else { print("Notification permission denied"); exit(1) }
                let id = ActivityNotification.testCategory + ".probe." + UUID().uuidString
                do {
                    try await client.sendTest(id: id, title: "Focuselle", body: "Проверка уведомлений Focuselle")
                    try await Task.sleep(nanoseconds: 2_500_000_000)
                    let delivered = await client.wasDelivered(id: id)
                    print("Notification delivered: \(delivered); banners enabled: \(access.banners)")
                    exit(delivered ? 0 : 1)
                } catch { print(error.localizedDescription); exit(1) }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(8))
            exit(2)
        }
        if CommandLine.arguments.contains("--notification-status") {
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                let status: [String: Int] = ["authorization": settings.authorizationStatus.rawValue,
                                           "alertStyle": settings.alertStyle.rawValue,
                                           "alerts": settings.alertSetting.rawValue,
                                           "notificationCenter": settings.notificationCenterSetting.rawValue]
                if let data = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]) {
                    FileHandle.standardOutput.write(data)
                }
                exit(0)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(5))
            exit(2)
        }
    }

    private func revealMainWindow() {
        openWindow(id: "main")
        delegate.showMain()
    }

    var body: some Scene {
        Window("", id: "main") {
            FocuselleScaleContainer(percent: state.interfaceScalePercent) {
                FocuselleRoot(state: state)
            }
                .modifier(InterfaceZoomFeedback(state: state))
                // Native titlebar color must not depend on SwiftUI toolbar
                // preferences propagating through the scaled GeometryReader.
                .background(MainWindowDragSetup(chromeColor: NSColor(state.showsAccountAuth
                    ? FocusPalette(phase: state.timer.phase, dark: state.resolvedColorScheme == .dark, style: state.visualStyle).background
                    : FocusPalette(phase: state.timer.phase, dark: state.resolvedColorScheme == .dark, style: state.visualStyle).navigationBackground)))
                .preferredColorScheme(state.resolvedColorScheme)
                .environment(\.colorScheme, state.resolvedColorScheme)
                .environment(\.locale, state.locale)
                .task { await state.account.restore() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    state.refreshSystemAppearance()
                    state.recordProfileVisit()
                    Task {
                        await state.account.restoreOrRefresh()
                    }
                }
                .onAppear {
                    state.recordProfileVisit()
                    state.updates.start()
                    delegate.configureStatusMenu(state: state) { openWindow(id: "main"); delegate.showMain() }
                    delegate.configureNotifications(state: state) { openWindow(id: "main"); delegate.showMain() }
                }
                .onChange(of: state.language) {
                    delegate.configureNotifications(state: state) { openWindow(id: "main"); delegate.showMain() }
                }
        }
        .defaultSize(width: 1200, height: 760)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(state.text("desktopPlannerAdd") + "…") {
                    state.requestNewActivity()
                    revealMainWindow()
                }.keyboardShortcut("n",modifiers:.command)
                    .disabled(!state.canRequestNewActivity)
                Divider()
                Button(state.text("planImport") + "…") { state.transferPlan(importing: true) }
                    .disabled(!state.canTransferPlan)
                Button(state.text("planExport") + "…") { state.transferPlan(importing: false) }
                    .disabled(!state.canTransferPlan)
            }
            CommandGroup(after: .appInfo) {
                UpdateCheckButton(state: state, updates: state.updates)
            }
            CommandMenu(state.text("navigation")) {
                if state.canNavigateWorkspace {
                    // The native menu keeps a stable command per slot even when
                    // the rail is reordered. Resolve its destination at invocation.
                    ForEach(state.navigationOrder.indices, id: \.self) { position in
                        let screen = state.navigationOrder[position]
                        Button(state.text(screen.titleKey)) {
                            let destination = state.navigationOrder[position]
                            if destination == .planner { state.openPlanner() }
                            else { state.screen = destination }
                            revealMainWindow()
                        }
                        .keyboardShortcut(KeyEquivalent(screen.shortcutKey(in: state.navigationOrder)), modifiers: .command)
                    }
                    Button(state.text("desktopCatalogSearch")) { state.openPlanner(catalog: true); revealMainWindow() }
                        .keyboardShortcut("5", modifiers: .command)
                    Divider()
                    Button(state.text("calendar")) { state.openPlanner(); revealMainWindow() }
                        .keyboardShortcut("p", modifiers: [.command, .shift])
                    Button(state.text(state.transportTitle)) { state.toggleTimer() }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                        .disabled(!state.canToggleTimer)
                    Divider()
                    Button(state.text("desktopKeys")) { state.openSettings(.shortcuts); revealMainWindow() }
                }
            }
            CommandGroup(after: .toolbar) {
                Button(state.language == "ru" ? "Увеличить масштаб" : "Zoom In") {
                    state.applyInterfaceZoom(.increase)
                }.keyboardShortcut("+", modifiers: .command)
                    .disabled(state.interfaceScalePercent >= 150)
                Button(state.language == "ru" ? "Уменьшить масштаб" : "Zoom Out") {
                    state.applyInterfaceZoom(.decrease)
                }.keyboardShortcut("-", modifiers: .command)
                    .disabled(state.interfaceScalePercent <= 80)
                Button(state.language == "ru" ? "Сбросить масштаб" : "Actual Size") {
                    state.applyInterfaceZoom(.reset)
                }.keyboardShortcut("0", modifiers: .command)
                    .disabled(state.interfaceScalePercent == 100)
            }
            CommandGroup(replacing: .appSettings) {
                Button(state.text("settings") + "…") {
                    state.openSettings()
                    revealMainWindow()
                }.keyboardShortcut(KeyEquivalent(Screen.settings.shortcutKey), modifiers: .command)
                    .disabled(!state.canNavigateWorkspace)
            }
        }

    }
}

// Template image: the rounded silhouette of the native Focuselle F, without the icon tile.
enum FocuselleMenuMark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 18), flipped: true) { _ in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 4.0, y: 0.35))
            path.curve(to: NSPoint(x: 8.0, y: 0.55), controlPoint1: NSPoint(x: 5.4, y: 0.05), controlPoint2: NSPoint(x: 6.4, y: 0.85))
            path.curve(to: NSPoint(x: 12.6, y: 0.35), controlPoint1: NSPoint(x: 9.6, y: 0.38), controlPoint2: NSPoint(x: 11.4, y: 0.02))
            path.curve(to: NSPoint(x: 15.65, y: 3.45), controlPoint1: NSPoint(x: 14.4, y: 0.07), controlPoint2: NSPoint(x: 15.6, y: 1.65))
            path.curve(to: NSPoint(x: 11.05, y: 6.05), controlPoint1: NSPoint(x: 15.6, y: 5.5), controlPoint2: NSPoint(x: 13.7, y: 6.48))
            path.curve(to: NSPoint(x: 5.9, y: 6.55), controlPoint1: NSPoint(x: 8.9, y: 5.66), controlPoint2: NSPoint(x: 6.2, y: 5.19))
            path.curve(to: NSPoint(x: 8.55, y: 7.28), controlPoint1: NSPoint(x: 5.3, y: 7.6), controlPoint2: NSPoint(x: 7.0, y: 7.55))
            path.curve(to: NSPoint(x: 12.2, y: 9.1), controlPoint1: NSPoint(x: 10.5, y: 6.95), controlPoint2: NSPoint(x: 12.15, y: 7.4))
            path.curve(to: NSPoint(x: 8.0, y: 11.8), controlPoint1: NSPoint(x: 12.5, y: 11.05), controlPoint2: NSPoint(x: 10.3, y: 12.1))
            path.curve(to: NSPoint(x: 6.0, y: 14.0), controlPoint1: NSPoint(x: 6.1, y: 11.4), controlPoint2: NSPoint(x: 5.9, y: 12.35))
            path.curve(to: NSPoint(x: 3.15, y: 17.65), controlPoint1: NSPoint(x: 6.3, y: 16.4), controlPoint2: NSPoint(x: 5.0, y: 17.65))
            path.curve(to: NSPoint(x: 0.22, y: 13.45), controlPoint1: NSPoint(x: 0.7, y: 17.7), controlPoint2: NSPoint(x: -0.02, y: 15.65))
            path.curve(to: NSPoint(x: 0.28, y: 5.55), controlPoint1: NSPoint(x: 0.65, y: 10.35), controlPoint2: NSPoint(x: 0.65, y: 8.6))
            path.curve(to: NSPoint(x: 4.0, y: 0.35), controlPoint1: NSPoint(x: -0.1, y: 3.0), controlPoint2: NSPoint(x: 1.2, y: 0.52))
            path.close()
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.size = NSSize(width:13,height:14.5)
        image.isTemplate = true
        return image
    }()

    // The ring opens first. F shrinks into its centre and stays visible,
    // with an unobtrusive movement confined inside the progress track.
    // The same geometry runs backwards for pause/finish.
    static func focusMorph(_ amount: Double) -> (scale:Double,opacity:Double,ring:Double,track:Double) {
        let t=max(0,min(1,amount))
        let scale=0.44+0.56*pow(max(0,1-t/0.85),1.6)
        let opacity=1.0
        let ring=min(1,t/0.32)
        let track=(0.26+0.38*sin(Double.pi*t))*ring
        return (scale,opacity,ring,track)
    }

    // Tiny, slow orbit within the ring. Ramp in from the exact centre;
    // the 1.1pt radius keeps the F fully inside even at the edge.
    static func orbitOffset(_ elapsed: TimeInterval) -> CGPoint {
        let t=max(0,elapsed)
        let radius=1.1*min(1,t/0.6)
        let angle=2*Double.pi*t/4.5
        return CGPoint(x:radius*sin(angle),y:radius*cos(angle))
    }

    static func focusRing(morph: Double, progress: Double, orbit:CGPoint = .zero, restMix:Double = 0) -> NSImage {
        let t=max(0,min(1,morph)), p=max(0,min(1,progress))
        let pose=focusMorph(t)
        let rest=max(0,min(1,restMix))
        let rendered=NSImage(size:NSSize(width:18,height:18),flipped:true) { _ in
            if pose.ring > 0 {
                let r=6.9*(0.92+0.08*pose.ring)
                let track=NSBezierPath(ovalIn:NSRect(x:9-r,y:9-r,width:2*r,height:2*r))
                track.lineWidth=1.65
                if rest>0.5 {track.setLineDash([1.2,1.8],count:2,phase:0)}
                NSColor.black.withAlphaComponent(pose.track).setStroke();track.stroke()
                let arc=NSBezierPath()
                arc.lineWidth=2.2;arc.lineCapStyle = .round
                // Keep a small starting cap visible without implying completed time.
                let angle=2*Double.pi*max(0.001,p)
                let count=max(1,Int(ceil(angle*14)))
                for i in 0...count {
                    let a = -Double.pi/2 + angle*Double(i)/Double(count)
                    let pt=NSPoint(x:9+r*cos(a),y:9+r*sin(a))
                    if i==0 {arc.move(to:pt)} else {arc.line(to:pt)}
                }
                NSColor.black.withAlphaComponent(pose.ring).setStroke();arc.stroke()
            }
            if pose.scale > 0.015 && pose.opacity > 0.01 && rest<0.999 {
                let size=NSSize(width:image.size.width*pose.scale,height:image.size.height*pose.scale)
                // Sub-point travel towards the lower centre gives the F a
                // drop rather than a cross-fade.
                let drop=0.6*sin(Double.pi*t)
                let offsetX=t*orbit.x
                let offsetY=t*orbit.y + 0.25*t
                image.draw(in:NSRect(x:(18-size.width)/2+offsetX,y:(18-size.height)/2+drop+offsetY,width:size.width,height:size.height),
                           from:.zero,operation:.sourceOver,fraction:pose.opacity*(1-rest),respectFlipped:true,hints:nil)
            }
            // The same ring measures the break. A small cup replaces F, and
            // the dotted unfilled track makes the phase recognisable in mono.
            if rest>0.001 {
                let ink=NSColor.black.withAlphaComponent(rest)
                let cup=NSBezierPath()
                cup.move(to:NSPoint(x:5.7,y:6.1))
                cup.line(to:NSPoint(x:11.2,y:6.1))
                cup.line(to:NSPoint(x:11.0,y:8.8))
                cup.curve(to:NSPoint(x:8.45,y:10.7),controlPoint1:NSPoint(x:10.9,y:10.0),controlPoint2:NSPoint(x:9.9,y:10.7))
                cup.curve(to:NSPoint(x:5.9,y:8.8),controlPoint1:NSPoint(x:7.0,y:10.7),controlPoint2:NSPoint(x:6.0,y:10.0))
                cup.close()
                ink.setFill();cup.fill()
                let handle=NSBezierPath()
                handle.move(to:NSPoint(x:11.0,y:6.9))
                handle.curve(to:NSPoint(x:11.0,y:9.1),controlPoint1:NSPoint(x:13.6,y:6.4),controlPoint2:NSPoint(x:13.6,y:9.1))
                handle.lineWidth=0.85;handle.lineCapStyle = .round
                ink.setStroke();handle.stroke()
                let saucer=NSBezierPath()
                saucer.move(to:NSPoint(x:5.4,y:12));saucer.line(to:NSPoint(x:12.0,y:12))
                saucer.lineWidth=0.9;saucer.lineCapStyle = .round;saucer.stroke()
            }
            return true
        }
        rendered.isTemplate=true
        return rendered
    }
}

/// Carbon's registered global hotkey does not listen to unrelated keys and
/// does not require Accessibility or Input Monitoring. Fail gracefully if taken.
@MainActor
final class DailyCaptureHotKey {
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private let action: () -> Void
    private static let signature: OSType = 0x464F4355
    init(action: @escaping () -> Void) { self.action = action }
    var registered: Bool { hotKey != nil }
    func start() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x464F4355, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<DailyCaptureHotKey>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor [weak owner] in if let owner, owner.registered { owner.action() } }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { handler = nil; return }
        let register = RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey),
                                           EventHotKeyID(signature: Self.signature, id: 1),
                                           GetApplicationEventTarget(), 0, &hotKey)
        if register != noErr { stop() }
    }
    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}

// A fixed-width native status item preserves the original click popover,
// without shifting adjacent menu extras on start, pause or the next tick.
@MainActor
final class FocuselleStatusMenu: NSObject {
    private let item: NSStatusItem
    private let popover = NSPopover()
    private let dailyMenu = DailyMenuPresentation()
    private var captureHotKey: DailyCaptureHotKey?
    private var captureHotKeyObservation: AnyCancellable?
    private var timerObservation: AnyCancellable?
    private var activityClock: Timer?
    private var latestTimer=FocusTimer()
    private var latestActivity:DayEntry?
    private var transition: Task<Void,Never>?
    private var orbitLoop: Task<Void,Never>?
    private var orbit=CGPoint.zero
    private enum MarkMode {case idle,focus,rest}
    private var desiredMode:MarkMode = .idle
    private var restMix=0.0
    private var morph = 0.0
    private var progress = 0.0
    private var displayedProgress = -1.0
    private let animateMark: Bool
    private let reduceMotion: () -> Bool
    private weak var state:AppState?
    var onOpen: () -> Void
    var title: String { item.button?.title ?? "" }
    var isFocusMark: Bool { morph > 0.999 && restMix < 0.001 }
    var isRestMark:Bool { morph > 0.999 && restMix > 0.999 }
    var focusFraction: Double { progress }
    var renderedIcon:NSImage? {item.button?.image}

    init(state: AppState, visible: Bool = true, animate:Bool? = nil,
         reduceMotion:@escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         onOpen: @escaping () -> Void) {
        self.onOpen = onOpen
        self.state=state
        self.reduceMotion = reduceMotion
        animateMark = animate ?? visible
        item = NSStatusBar.system.statusItem(withLength: 29)
        super.init()
        item.isVisible = visible
        if let button = item.button {
            button.image = FocuselleMenuMark.focusRing(morph:0,progress:0)
            button.imagePosition = .imageOnly
            button.title = ""
            button.target = self
            button.action = #selector(togglePopover)
        }
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuContent(state: state, dailyMenu: dailyMenu, showMain: { [weak self] in
            self?.popover.performClose(nil)
            self?.onOpen()
        }))
        // Review/test bundles never claim a shortcut from the installed app.
        if visible && Bundle.main.bundleIdentifier == "dev.focuselle.local" {
            let hotkey = DailyCaptureHotKey { [weak self] in self?.showQuickCapture() }
            captureHotKey = hotkey
            captureHotKeyObservation = state.$quickCaptureShortcutEnabled.removeDuplicates().sink { [weak self] enabled in
                guard let self, let hotkey = self.captureHotKey else { return }
                if enabled { hotkey.start() } else { hotkey.stop() }
                self.dailyMenu.hotKeyAvailable = hotkey.registered
                self.state?.updateQuickCaptureShortcutRegistration(hotkey.registered)
            }
        }
        timerObservation = state.$timer.combineLatest(state.$day.map(\.active)).sink { [weak self] timer,activity in
            guard let self else{return}
            self.latestTimer=timer; self.latestActivity=activity
            self.update()
        }
    }
    private func render() {
        guard let button=item.button else{return}
        button.image=FocuselleMenuMark.focusRing(morph:morph,progress:progress,orbit:orbit,restMix:restMix)
        button.needsDisplay=true
        displayedProgress=progress
    }

    // Timed activities use DayBook, not the Pomodoro timer. Observe both paths
    // and tick an activity only while it actually has time left.
    private func updateActivityClock(active:Bool) {
        if !active {activityClock?.invalidate();activityClock=nil;return}
        guard activityClock == nil else{return}
        let clock=Timer(timeInterval:0.25,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {self?.update()}
        }
        activityClock=clock
        RunLoop.main.add(clock,forMode:.common)
    }
    private func stopOrbit() {
        orbitLoop?.cancel();orbitLoop=nil
    }
    private func startOrbit() {
        guard animateMark,desiredMode == .focus,orbitLoop==nil,transition==nil,
              !reduceMotion() else{return}
        let start=ProcessInfo.processInfo.systemUptime
        orbitLoop=Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for:.milliseconds(40))
                guard !Task.isCancelled,let self,self.desiredMode == .focus else{return}
                if self.reduceMotion() {
                    self.orbit = .zero;self.render();self.orbitLoop=nil;return
                }
                self.orbit=FocuselleMenuMark.orbitOffset(ProcessInfo.processInfo.systemUptime-start)
                self.render()
            }
        }
    }
    private func update() {
        guard let button = item.button else {return}
        let timer=latestTimer
        let now=Date()
        let active=latestActivity.flatMap { entry in
            entry.start <= now && now < entry.end ? entry:nil
        }
        updateActivityClock(active:active != nil)
        let pomodoro=timer.isRunning && timer.remaining > 0
        let activityRunning = !timer.isRunning && active != nil
        let running=pomodoro || activityRunning
        let isRest = (pomodoro && timer.phase != .focus) || (activityRunning && active?.item.category == "rest")
        let mode:MarkMode = !running ? .idle : (isRest ? .rest:.focus)
        let remaining=activityRunning ? active!.end.timeIntervalSince(now):timer.remaining
        let duration=activityRunning ? active!.duration:timer.duration
        let seconds = FocusTimer.displaySeconds(remaining)
        let digits = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        if running {progress=max(0,min(1,1-remaining/max(1,duration)))}
        let russian=state?.language == "ru"
        let phase=mode == .rest ? (russian ? "Отдых":"Break") :
            (activityRunning ? (russian ? "Занятие":"Activity") : (russian ? "Фокус":"Focus"))
        button.setAccessibilityLabel(running ? "Focuselle · " + phase + " · " + digits:"Focuselle")
        button.toolTip=running ? "Focuselle · " + phase + " · " + digits:"Focuselle"
        guard desiredMode != mode else {
            if running && transition == nil {
                if orbitLoop == nil && abs(displayedProgress-progress)>=0.0005 {render()}
                startOrbit()
            }
            return
        }
        desiredMode=mode
        stopOrbit()
        orbit = .zero
        transition?.cancel();transition=nil
        let target=running ? 1.0:0.0
        let restTarget=mode == .rest ? 1.0:0.0
        guard animateMark, !reduceMotion() else {
            morph=target;restMix=restTarget;render();return
        }
        let start=morph, restStart=restMix
        transition=Task { @MainActor [weak self] in
            for step in 1...19 {
                try? await Task.sleep(for:.milliseconds(17))
                guard !Task.isCancelled,let self else{return}
                let t=Double(step)/19
                let eased=t*t*(3-2*t)
                self.morph=start+(target-start)*eased
                self.restMix=restStart+(restTarget-restStart)*eased
                self.render()
            }
            guard !Task.isCancelled,let self else{return}
            self.morph=target;self.restMix=restTarget;self.orbit = .zero;self.render()
            self.transition=nil
            self.startOrbit()
        }
    }
    private func showQuickCapture() {
        guard let state, state.canRequestNewActivity, let button = item.button else { return }
        dailyMenu.beginCapture()
        if !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        // Activate the popover for keyboard typing, but never open the main window.
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }
    func remove() {
        captureHotKeyObservation = nil
        captureHotKey?.stop(); captureHotKey = nil
        state?.updateQuickCaptureShortcutRegistration(false)
        timerObservation = nil
        activityClock?.invalidate();activityClock=nil
        transition?.cancel();transition=nil
        stopOrbit()
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(item)
    }
}

// The actual blank AppKit titlebar surface receives mouse-down, then
// hands the entire drag to the WindowServer. No per-event setFrame calls.
struct MainWindowDragSetup: NSViewRepresentable {
    var chromeColor: NSColor
    func makeNSView(context:Context)->Probe {
        let probe = Probe()
        probe.chromeColor = chromeColor
        return probe
    }
    func updateNSView(_ view:Probe,context:Context){
        view.chromeColor = chromeColor
        view.configure()
    }
    final class Probe:NSView {
        var chromeColor: NSColor?
        private var surface:MainWindowDragSurface?
        private var installingChrome=false
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            configure()
            DispatchQueue.main.async{[weak self] in self?.configure()}
        }
        override func layout(){super.layout();configure()}
        func configure(){
            guard let window,!(window is NSPanel),let frame=window.contentView?.superview else{return}
            if window.titleVisibility != .hidden {window.titleVisibility = .hidden}
            if !window.title.isEmpty {window.title = ""}
            // Compact AppKit header keeps the traffic lights at the same
            // vertical position as a normal macOS utility/chat window.
            // No filler item or second toolbar row.
            if window.toolbarStyle != .unifiedCompact {window.toolbarStyle = .unifiedCompact}
            if !installingChrome, (window.toolbar == nil ||
                (window.toolbar?.items.isEmpty == true && window.toolbar?.identifier != "Focuselle.main.chrome")) {
                installingChrome=true
                let toolbar=NSToolbar(identifier:"Focuselle.main.chrome")
                toolbar.allowsUserCustomization=false
                toolbar.autosavesConfiguration=false
                window.toolbar=toolbar
                installingChrome=false
            }
            if #unavailable(macOS 15) { window.toolbar?.showsBaselineSeparator=false }
            // AppKit otherwise draws its default gray toolbar after SwiftUI's
            // zoom container lays out. Let the native traffic lights render
            // over the exact existing palette background, with no change to
            // the content-layout rect or native drag behavior.
            if let chromeColor {
                if window.backgroundColor != chromeColor { window.backgroundColor = chromeColor }
                if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            }
            if !window.isMovable {window.isMovable=true}
            if window.isMovableByWindowBackground {window.isMovableByWindowBackground=false}
            // Only cover blank native chrome, never traffic lights or calendar content.
            let h=window.frame.height
            let bottom=max(h-64,min(h-20,window.contentLayoutRect.maxY))
            let rect=frame.convert(NSRect(x:84,y:bottom,width:max(0,window.frame.width-84-56),height:max(0,h-bottom-4)),from:nil)
            let drag:MainWindowDragSurface
            if let surface,surface.superview === frame {drag=surface}
            else {
                surface?.removeFromSuperview()
                drag=MainWindowDragSurface(frame:rect)
                drag.autoresizingMask=[.width,.minYMargin]
                frame.addSubview(drag,positioned:.above,relativeTo:nil)
                surface=drag
            }
            if drag.frame != rect {drag.frame=rect}
            let hidden=window.styleMask.contains(.fullScreen) || window.attachedSheet != nil
            if drag.isHidden != hidden {drag.isHidden=hidden}
        }
        override func hitTest(_ point:NSPoint)->NSView? {nil}
    }
}

final class MainWindowDragSurface:NSView {
    override var mouseDownCanMoveWindow:Bool {false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func accessibilityIsIgnored()->Bool {true}
    override func mouseDown(with event:NSEvent) {
        guard event.clickCount==1,!event.modifierFlags.contains(.control),
              let window,window.isMovable,!(window is NSPanel),
              window.attachedSheet==nil,!window.styleMask.contains(.fullScreen) else{
            super.mouseDown(with:event);return
        }
        // This surface is mounted in the real titlebar, not the SwiftUI
        // content. Native dragging begins on the original down event.
        window.performDrag(with:event)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let limitShield = ActivityLimitShield()
    private var statusMenu: FocuselleStatusMenu?
    private var scaleKeyMonitor: Any?
    private func monitorScaleKeys(_ state: AppState) {
        guard scaleKeyMonitor == nil else { return }
        // Accept both the physical equals/plus key and a shifted plus sign
        // without intercepting shortcuts in other apps or the status popover.
        scaleKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak state] event in
            let handled = MainActor.assumeIsolated {
                guard let state, let window = event.window,
                      (window.identifier?.rawValue == "main" || window.toolbar?.identifier == "Focuselle.main.chrome"),
                      let command = InterfaceZoomCommand.resolve(key: event.charactersIgnoringModifiers, modifiers: event.modifierFlags)
                else { return false }
                state.applyInterfaceZoom(command)
                return true
            }
            return handled ? nil : event
        }
    }

    func configureStatusMenu(state: AppState, open: @escaping () -> Void) {
        monitorScaleKeys(state)
        if let statusMenu { statusMenu.onOpen = open }
        else { statusMenu = FocuselleStatusMenu(state:state,onOpen:open) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let scaleKeyMonitor { NSEvent.removeMonitor(scaleKeyMonitor); self.scaleKeyMonitor = nil }
        statusMenu?.remove(); statusMenu=nil
    }
    private var appearanceObservation: NSKeyValueObservation?
    private var dockIcons: [String: NSImage] = [:]
    private var notificationAction: ((String, String?) -> Void)?
    private var calendarNotificationAction: ((String, CalendarReminderRoute) async -> Void)?
    private var calendarNotificationCurrent: ((CalendarReminderRoute) -> Bool)?
    private var reminderWakeObservers: [NSObjectProtocol] = []
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Notification actions can cold-launch the app; install the delegate
        // before any windows appear, not only after the first view is shown.
        if Bundle.main.bundleIdentifier == "dev.focuselle.local" { UNUserNotificationCenter.current().delegate = self }
    }
    func configureNotifications(state: AppState, open: @escaping () -> Void) {
        state.activity.showLimitShield = { [weak self, weak state] id in
            guard let self, let state else { return }
            if let id {
                self.limitShield.present(id: id, state: state) {
                    self.limitShield.dismiss()
                    if state.activity.proShieldActive,state.hasPro {
                        state.openProtection()
                    } else {
                        state.screen = .activity
                        state.progressSection = .apps
                    }
                    open()
                }
            } else { self.limitShield.dismiss() }
        }
        if let id = state.activity.blockedAppID { state.activity.showLimitShield?(id) }
        state.activity.configureAutoLaunch()
        state.activity.checkNotificationPermission()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Review/test bundles never contact native Notification Center for calendar reminders.
        if Bundle.main.bundleIdentifier == "dev.focuselle.local" {
            state.calendarReminders.configure(SystemCalendarReminderClient())
            state.refreshCalendarReminders()
            if reminderWakeObservers.isEmpty {
                reminderWakeObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak state] _ in
                    Task { @MainActor in state?.calendarReminders.refresh() }
                })
                for name in [Notification.Name.NSSystemTimeZoneDidChange, Notification.Name.NSSystemClockDidChange, NSApplication.didBecomeActiveNotification] {
                    reminderWakeObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak state] _ in
                        Task { @MainActor in state?.calendarReminders.refresh() }
                    })
                }
            }
        }
        let calendarSnooze = UNNotificationAction(identifier: CalendarReminderPlanner.snooze,
                                                   title: state.language == "ru" ? "Напомнить через 5 мин" : "Remind in 5 min", options: [])
        let snooze = UNNotificationAction(identifier: ActivityNotification.snooze,
                                           title: state.text("activitySnooze"), options: [])
        let neutral = UNNotificationAction(identifier: ActivityNotification.neutral,
                                            title: state.text("activityNotDistracting"), options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: CalendarReminderPlanner.category, actions: [calendarSnooze], intentIdentifiers: []),
                                         UNNotificationCategory(identifier: ActivityNotification.category,
                                                                  actions: [snooze, neutral], intentIdentifiers: [],
                                                                  options: [.customDismissAction]),
                                         UNNotificationCategory(identifier: ActivityNotification.testCategory, actions: [], intentIdentifiers: []),
                                         UNNotificationCategory(identifier: ActivityNotification.limitCategory,
                                                                  actions: [snooze], intentIdentifiers: [],
                                                                  options: [.customDismissAction])])
        calendarNotificationCurrent = { [weak state] route in state?.calendarReminders.accepts(route) ?? false }
        calendarNotificationAction = { [weak state] action, route in
            guard let state, state.calendarReminders.accepts(route) else { return }
            if action == CalendarReminderPlanner.snooze {
                state.calendarReminders.snooze(route)
                await state.calendarReminders.settle()
            }
            else if action == UNNotificationDefaultActionIdentifier, let plan = state.day.scheduledPlans.first(where: { $0.id == route.planID }),
                    let date = LocalDay.date(plan.day) {
                state.openPlanner(); state.plannerDate = date; state.highlightedPlanID = plan.id; open()
            }
        }
        notificationAction = { [weak state] action, id in
            guard let state else { return }
            switch action {
            case ActivityNotification.snooze: state.activity.snoozeReminders()
            case ActivityNotification.neutral:
                if let id, state.activity.ledger.categories[id] == .distracting {
                    state.activity.setCategory(.neutral, for: id)
                }
            case UNNotificationDismissActionIdentifier: state.activity.dismissReminder()
            case UNNotificationDefaultActionIdentifier: state.screen = .activity; open()
            default: break
            }
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let category = notification.request.content.categoryIdentifier
        if category == CalendarReminderPlanner.category {
            guard let route = CalendarReminderRoute(notification.request.content.userInfo) else { completionHandler([]); return }
            Task { @MainActor [weak self] in
                completionHandler(self?.calendarNotificationCurrent?(route) == true ? [.banner, .list, .sound] : [])
            }
            return
        }
        completionHandler([ActivityNotification.category, ActivityNotification.limitCategory, ActivityNotification.testCategory].contains(category) ? [.banner, .list] : [])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        if content.categoryIdentifier == CalendarReminderPlanner.category {
            let action = response.actionIdentifier
            guard let route = CalendarReminderRoute(content.userInfo) else { completionHandler(); return }
            Task { @MainActor [weak self] in
                // A cold launch may still be restoring the account-local calendar.
                // Never route using an unrelated workspace during that brief load.
                for _ in 0..<24 {
                    if self?.calendarNotificationCurrent?(route) == true, let handler = self?.calendarNotificationAction {
                        await handler(action, route); break
                    }
                    if self == nil { break }
                    try? await Task.sleep(nanoseconds: 125_000_000)
                }
                completionHandler()
            }
            return
        }
        guard [ActivityNotification.category, ActivityNotification.limitCategory, ActivityNotification.testCategory].contains(content.categoryIdentifier) else {
            completionHandler(); return
        }
        let action = response.actionIdentifier, id = content.userInfo["bundleID"] as? String
        Task { @MainActor [weak self] in self?.notificationAction?(action, id) }
        completionHandler()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        for window in NSApp.windows where !(window is NSPanel) {
            window.titleVisibility = .hidden
        }
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateDockIcon() }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationDidBecomeActive(_ notification: Notification) { updateDockIcon() }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if ExternalOAuthCallback.shared.receive(url) { showMain(); break }
        }
    }

    private func updateDockIcon() {
        // Follow macOS itself, independently of the appearance chosen inside Focuselle.
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let name = dark ? "AppIcon" : "AppIconLight"
        if dockIcons[name] == nil,
           let url = Bundle.main.url(forResource: name, withExtension: dark ? "icns" : "png"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = false
            dockIcons[name] = image
        }
        if let image = dockIcons[name] { NSApp.applicationIconImage = image }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }
    func showMain() {
        limitShield.dismiss()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })
            ?? NSApp.windows.first(where: { $0.toolbar?.identifier == "Focuselle.main.chrome" && !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}
