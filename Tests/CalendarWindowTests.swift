import AppKit
import SwiftUI
import Combine

@main @MainActor struct CalendarWindowTests {
    final class DragWindow:NSWindow {
        var dragCount=0
        override func performDrag(with event:NSEvent){dragCount+=1}
    }
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let out=root.appendingPathComponent(".build/window-fixes")
        let suite="focuselle.window-fixture."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temp) }
        let state=AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:out.appendingPathComponent("Focuselle.app"))!,accountConfiguration:nil,supabaseProject:nil)
        state.finishAccountAuth(initial:true);state.closeOnboarding();state.language="ru"
        // A review build is never permitted to register the browser host
        // in the actual user profile. The disabled path returns before I/O.
        let reviewBrowser = BrowserActivity(defaults: defaults, root: temp, allowHostInstallation: false)
        reviewBrowser.selectedID = "com.google.Chrome"
        reviewBrowser.installConnection()
        precondition(reviewBrowser.status == "unsupported" &&
                     !FileManager.default.fileExists(atPath: temp.appendingPathComponent("browser-host-com.google.Chrome").path))
        // A standard AppKit titlebar must remain native: no transparent
        // overlay steals click/drag events from the toolbar or the calendar.
        let w=DragWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        let toolbar=NSToolbar(identifier:"calendar-window-fixture")
        w.toolbar=toolbar
        w.toolbarStyle = .unifiedCompact
        let container=NSView(frame:NSRect(x:0,y:0,width:400,height:300))
        let setup=MainWindowDragSetup.Probe(frame:container.bounds)
        container.addSubview(setup);w.contentView=container
        precondition(w.styleMask.contains(.titled) && w.titleVisibility == .hidden && w.title.isEmpty && w.toolbarStyle == .unifiedCompact)
        precondition(w.toolbar?.items.isEmpty == true,"No visible filler item or toolbar row")
        w.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(160))
        let actualChromeHeight=w.frame.height-w.contentLayoutRect.maxY
        print("Native chrome height after layout: \(actualChromeHeight)")
        if #available(macOS 26,*) {precondition(actualChromeHeight>=30 && actualChromeHeight<=46,"Expected slim native compact chrome height")}


        // A real native frame capture checks the pixel color, not only the
        // SwiftUI style preference. This window is outside the visible screen.
        w.setFrameOrigin(NSPoint(x:-10000,y:-10000))
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        for (dark,expected) in [(true,0x090909 as UInt32),(false,0xEBEBEB as UInt32)] {
            w.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
            setup.chromeColor=NSColor(FocusPalette(phase:.focus,dark:dark,style:.focuselle).navigationBackground)
            setup.configure()
            w.orderFront(nil);w.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(180))
            precondition(w.titlebarAppearsTransparent && abs((w.frame.height-w.contentLayoutRect.maxY)-actualChromeHeight)<1)
            guard let frame=w.contentView?.superview,let bitmap=frame.bitmapImageRepForCachingDisplay(in:frame.bounds) else{preconditionFailure("No native frame")}
            frame.cacheDisplay(in:frame.bounds,to:bitmap)
            guard let color=bitmap.colorAt(x:bitmap.pixelsWide/2,y:15)?.usingColorSpace(.sRGB) else{preconditionFailure("No native titlebar color")}
            let channel=CGFloat(expected & 255)/255
            precondition(abs(color.redComponent-channel)<0.025 && abs(color.greenComponent-channel)<0.025 && abs(color.blueComponent-channel)<0.025,"Titlebar must render the actual navigation palette: \(color)")
            try bitmap.representation(using:.png,properties:[:])?.write(to:out.appendingPathComponent(dark ? "native-titlebar-dark.png":"native-titlebar-light.png"))
            print("PASS rendered native titlebar \(dark ? "dark":"light"): \(color)")
        }
        precondition(w.isMovable && !w.isMovableByWindowBackground)
        precondition(w.standardWindowButton(.closeButton)?.isEnabled == true)
        precondition(w.contentLayoutRect.maxY<w.frame.height,"Native titlebar must reserve its own area")
        precondition(setup.hitTest(NSPoint(x:200,y:290))==nil,"The probe must not intercept pointer events")
        guard let surface=find(MainWindowDragSurface.self,in:w.contentView!.superview!) else{preconditionFailure("Missing titlebar drag surface")}
        precondition(surface.acceptsFirstMouse(for:nil))
        let event=NSEvent.mouseEvent(with:.leftMouseDown,location:NSPoint(x:200,y:w.frame.height-10),modifierFlags:[],timestamp:0,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        surface.mouseDown(with:event)
        precondition(w.dragCount==1,"Actual titlebar surface must start the native drag on mouse-down")
        precondition(CalendarQuickPlan.formatTyping("17",previous:"1")=="17:")
        precondition(CalendarQuickPlan.formatTyping("17",previous:"17:")=="17")
        precondition(CalendarQuickPlan.formatTyping("1733",previous:"")=="17:33")
        precondition(PlanWheelMotion.number(24,count:24)==0 && PlanWheelMotion.number(-1,count:60)==59)
        precondition(PlanWheelMotion.nearest(0,to:23,count:24)==24)
        precondition(PlanWheelMotion.nearest(23,to:0,count:24)==(-1))

        precondition(state.text(Screen.planner.titleKey)=="Календарь")
        w.orderOut(nil)
        precondition(!NSApp.windows.contains{$0.identifier?.rawValue=="FocuselleMiniTimer"},"Standalone mini timer retired")
        let remaining=state.timer.remaining
        precondition(remaining>0 && !state.timer.isRunning)
        let status=FocuselleStatusMenu(state:state,visible:false,onOpen:{})
        precondition(status.title.isEmpty && !status.isFocusMark,"F at rest")
        var tick=FocusTimer(phase:.focus,duration:1500,remaining:750)
        state.timer=tick
        precondition(!status.isFocusMark,"F while paused")
        tick.toggle(now:100);state.timer=tick
        precondition(status.title.isEmpty && status.isFocusMark && abs(status.focusFraction-0.5)<0.001,"Running focus has mark inside progress ring")
        let middle=status.renderedIcon?.tiffRepresentation
        _ = tick.refresh(now:115);state.timer=tick
        precondition(status.isFocusMark && status.focusFraction>0.5 && status.renderedIcon?.tiffRepresentation != middle,"The arc advances with actual focus time")
        tick.toggle(now:115);state.timer=tick
        precondition(!status.isFocusMark,"Pause restores F")
        tick.select(.shortBreak,minutes:5);tick.toggle(now:120);state.timer=tick
        precondition(status.isRestMark && !status.isFocusMark,"Short break has its own progress ring")
        let restIcon=status.renderedIcon?.tiffRepresentation
        _ = tick.refresh(now:150);state.timer=tick
        precondition(status.isRestMark && status.focusFraction>0 && status.renderedIcon?.tiffRepresentation != restIcon)
        tick.toggle(now:150);state.timer=tick
        precondition(!status.isRestMark && !status.isFocusMark,"Paused break restores idle F")
        tick.select(.longBreak,minutes:15);tick.toggle(now:151);state.timer=tick
        precondition(status.isRestMark,"Long break has its own progress ring")
        state.timer=FocusTimer()
        status.remove()
        // Exercise the real asynchronous status bar animation, not only the
        // geometry or an immediate (invisible) fixture. Use controller APIs.
        let animated=FocuselleStatusMenu(state:state,visible:false,animate:true,reduceMotion:{false},onOpen:{})
        state.selectPreset(work:1,rest:1)
        let idleIcon=animated.renderedIcon?.tiffRepresentation
        var unchangedWorkEvents=0, unchangedRestEvents=0, unchangedStorageEvents=0
        let works=state.$workMinutes.dropFirst().sink {_ in unchangedWorkEvents+=1}
        let rests=state.$restMinutes.dropFirst().sink {_ in unchangedRestEvents+=1}
        let errors=state.$storageError.dropFirst().sink {_ in unchangedStorageEvents+=1}
        state.toggleTimer()
        try await Task.sleep(for:.milliseconds(125))
        precondition(state.timer.isRunning && animated.renderedIcon?.tiffRepresentation != idleIcon && !animated.isFocusMark,
                     "Actual start animates through an intermediate image")
        try await Task.sleep(for:.milliseconds(350))
        precondition(animated.isFocusMark,"Actual start completes the morph")
        let liveIcon=animated.renderedIcon?.tiffRepresentation
        try await Task.sleep(for:.milliseconds(630))
        precondition(animated.isFocusMark && animated.renderedIcon?.tiffRepresentation != liveIcon && animated.focusFraction>0,
                     "While focus is running the F and progress actually change")
        precondition(unchangedWorkEvents==0 && unchangedRestEvents==0 && unchangedStorageEvents==0,
                     "Timer ticks must not repeatedly publish unchanged settings and storage status")
        withExtendedLifetime((works,rests,errors)) {}
        state.toggleTimer()
        try await Task.sleep(for:.milliseconds(450))
        precondition(!animated.isFocusMark,"Real pause restores F")
        precondition(animated.renderedIcon?.tiffRepresentation == idleIcon,"Pause restores the idle icon")
        state.finishInterval()
        state.selectPhase(.shortBreak)
        state.toggleTimer()
        try await Task.sleep(for:.milliseconds(450))
        precondition(animated.isRestMark && !animated.isFocusMark,"Real running break shows a distinct mark")
        let resting=animated.renderedIcon?.tiffRepresentation
        try await Task.sleep(for:.milliseconds(630))
        precondition(animated.isRestMark && animated.focusFraction>0 && animated.renderedIcon?.tiffRepresentation != resting)
        state.toggleTimer()
        try await Task.sleep(for:.milliseconds(450))
        precondition(!animated.isRestMark && animated.renderedIcon?.tiffRepresentation == idleIcon)
        state.finishInterval()
        let activity=Pastime(id:"menu-motion-test",category:"work",minutes:1,energy:1,resource:"",name:"Test",detail:nil)
        let activeStart=Date().addingTimeInterval(-15)
        state.day.active=DayEntry(item:activity,start:activeStart,end:activeStart.addingTimeInterval(60))
        precondition(!state.canToggleTimer,"A calendar activity disables the idle Pomodoro transport")
        state.toggleTimer()
        precondition(!state.timer.isRunning)
        try await Task.sleep(for:.milliseconds(450))
        precondition(animated.isFocusMark && animated.focusFraction>0.25,"Timed activities use the same live icon")
        state.day.active=nil
        try await Task.sleep(for:.milliseconds(450))
        precondition(!animated.isFocusMark,"Activity end restores F")
        let restActivity=Pastime(id:"menu-rest-test",category:"rest",minutes:1,energy:1,resource:"",name:"Rest",detail:nil)
        state.day.active=DayEntry(item:restActivity,start:Date().addingTimeInterval(-15),end:Date().addingTimeInterval(45))
        let restID=state.day.active!.id
        try await Task.sleep(for:.milliseconds(450))
        precondition(animated.isRestMark && !animated.isFocusMark,"A timed rest activity uses the rest mark")
        precondition(!state.discardActivity(expectedID:"previous-activity") && state.day.active?.id==restID,
                     "A stale confirmation cannot discard a new interval")
        precondition(state.discardActivity(expectedID:restID) && state.day.active==nil)
        try await Task.sleep(for:.milliseconds(450))
        precondition(!animated.isRestMark && animated.renderedIcon?.tiffRepresentation==idleIcon)
        animated.remove()
        // Every finish action carries the displayed ID; two successive
        // sessions must not be affected by an old menu/button event.
        let fixtureStart = Date().addingTimeInterval(-120)
        let longActivity = Pastime(id: "activity-stage-fixture", category: "work", minutes: 25, energy: 1, resource: "screen",
                                  name: "Разобрать обратную связь по монтажу и выбрать кадры для следующей версии")
        let activeFixture = DayEntry(item: longActivity, start: fixtureStart, end: fixtureStart.addingTimeInterval(25*60))
        state.day.active = activeFixture
        let before = state.day.history.count
        precondition(!state.finishActivity(expectedID: restID) && state.day.active?.id == activeFixture.id)
        try await activityPreviews(state, out: out)
        precondition(state.finishActivity(expectedID: activeFixture.id) && state.day.active == nil)
        precondition(state.day.history.count == before + 1 && !state.finishActivity(expectedID: activeFixture.id))
        let start=FocuselleMenuMark.focusMorph(0),inside=FocuselleMenuMark.focusMorph(0.5),end=FocuselleMenuMark.focusMorph(1)
        precondition(start.scale==1 && start.opacity==1 && start.ring==0)
        precondition(inside.scale<0.6 && inside.opacity==1 && inside.ring==1,"F visibly falls inside the formed ring")
        precondition(abs(end.scale-0.44)<0.001 && end.opacity==1 && end.ring==1,"F remains visible inside ring")
        precondition(FocuselleMenuMark.orbitOffset(0) == .zero)
        for t in stride(from:0.0,through:20.0,by:0.1) {
            let pt=FocuselleMenuMark.orbitOffset(t)
            precondition(hypot(pt.x,pt.y)<=1.101)
        }
        let centred=FocuselleMenuMark.focusRing(morph:1,progress:0.5)
        let moved=FocuselleMenuMark.focusRing(morph:1,progress:0.5,orbit:FocuselleMenuMark.orbitOffset(2))
        precondition(centred.tiffRepresentation != moved.tiffRepresentation,"Orbit actually changes the rendered mark")
        let restingMark=FocuselleMenuMark.focusRing(morph:1,progress:0.5,restMix:1)
        precondition(restingMark.tiffRepresentation != centred.tiffRepresentation)
        if let data=restingMark.tiffRepresentation,let rep=NSBitmapImageRep(data:data),let png=rep.representation(using:.png,properties:[:]) {
            try png.write(to:out.appendingPathComponent("menu-mark-rest.png"))
        }
        for (i,pair) in [(0.0,0.0),(0.20,0.0),(0.45,0.0),(1.0,0.15),(1.0,0.5),(1.0,0.85)].enumerated() {
            let frame=FocuselleMenuMark.focusRing(morph:pair.0,progress:pair.1,orbit:i>=4 ? FocuselleMenuMark.orbitOffset(Double(i-3)*1.3):.zero)
            guard let data=frame.tiffRepresentation,let rep=NSBitmapImageRep(data:data),let png=rep.representation(using:.png,properties:[:]) else {preconditionFailure("Rendered menu icon")}
            try png.write(to:out.appendingPathComponent("menu-mark-\(i).png"))
        }
        precondition(CalendarQuickPlan.endMinute("00:00")==1440 && CalendarQuickPlan.displayTime(1440)=="00:00")
        print("PASS native status progress mark, real progress, pause and break, no text; compact titlebar")
        let now=Date(),calendar=Calendar.current
        let today=calendar.startOfDay(for:now)
        let expected=max(0,min(22,calendar.component(.hour,from:now)-1))
        precondition(PlannerCalendarGeometry.initialHour(selected:today,now:now,starts:[])==expected)
        let future=calendar.date(byAdding:.day,value:1,to:today)!
        precondition(PlannerCalendarGeometry.initialHour(selected:future,now:now,starts:[])==8)
        state.screen = .home
        state.requestNewActivity(now:now)
        precondition(state.screen == .planner && state.plannerCreateRequested && LocalDay.string(state.plannerDate)==LocalDay.string(now))
        precondition(state.consumePlannerCreateRequest() && !state.consumePlannerCreateRequest())
        state.plannerDate=future
        state.requestNewActivity(now:now)
        precondition(state.plannerDate==future && state.consumePlannerCreateRequest())
        state.plannerDate=calendar.date(byAdding:.day,value:-1,to:today)!
        state.requestNewActivity(now:now)
        precondition(LocalDay.string(state.plannerDate)==LocalDay.string(now))
        state.screen = .home
        precondition(!state.plannerCreateRequested && !state.consumePlannerCreateRequest(),"Leaving Calendar clears a queued editor")
        state.openPlanner();state.plannerDate=now
        state.day.activityPlans=[]
        for dark in [false,true] {
            let size=CGSize(width:870,height:740)
            let palette=FocusPalette(phase:.focus,dark:dark)
            let host=NSHostingView(rootView:ActivityPlannerView(state:state,contentHeight:size.height,wide:true,catalogWidth:350,initialMode:.week)
                .padding(24).background(palette.background)
                .environment(\.colorScheme,dark ? .dark:.light).frame(width:size.width,height:size.height))
            let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua);window.contentView=host
            window.setFrameOrigin(NSPoint(x:-10000,y:-10000));host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(850))
            guard let probe=find(PlannerCalendarScrollBridge.Probe.self,in:host),let scroll=probe.enclosingScrollView,let doc=scroll.documentView else {preconditionFailure("Missing native calendar scroll bridge")}
            print("scroll: \(type(of:scroll)) vertical=\(scroll.hasVerticalScroller) scroller=\(String(describing:scroll.verticalScroller.map{type(of:$0)})) style=\(scroll.scrollerStyle.rawValue) applied=\(probe.appliedRequest != nil) rect=\(scroll.documentVisibleRect) extent=\(doc.bounds)", terminator:"\n")
            fflush(stdout)
            precondition(!scroll.hasVerticalScroller || scroll.verticalScroller is QuietScroller,"The thick vertical scrollbar must be hidden or replaced")
            precondition(probe.appliedRequest != nil,"Initial scroll must happen after native layout")
            let rect=scroll.documentVisibleRect
            let offset=doc.isFlipped ? rect.minY-doc.bounds.minY:doc.bounds.maxY-rect.maxY
            let minute=calendar.component(.hour,from:now)*60+calendar.component(.minute,from:now)
            let marker=52+CGFloat(minute)*64/60
            precondition(offset<=marker+8 && offset+rect.height>=marker-8,"Current time marker must be on-screen")
            if expected>0 {precondition(offset>0,"Empty week must not start at midnight")}
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("empty-week-now-\(dark ? "dark":"light").png"))
            // Deliberate user scroll must not be reset by a routine redraw.
            let clip=scroll.contentView
            let top=doc.isFlipped ? doc.bounds.minY:doc.bounds.maxY-clip.bounds.height
            clip.scroll(to:NSPoint(x:clip.bounds.minX,y:top));scroll.reflectScrolledClipView(clip)
            probe.schedule();try await Task.sleep(for:.milliseconds(160))
            precondition(abs(clip.bounds.minY-top)<1,"Calendar snapped back after user scroll")
            let stable=scroll.documentVisibleRect
            state.plannerCatalogOpen=true
            try await Task.sleep(for:.milliseconds(350))
            precondition(find(PlannerCalendarScrollBridge.Probe.self,in:host) === probe,"Opening shelf must retain the calendar")
            precondition(abs(scroll.documentVisibleRect.width-stable.width)<1,"Shelf must not resize calendar")
            state.plannerCatalogOpen=false
            try await Task.sleep(for:.milliseconds(350))
            precondition(find(PlannerCalendarScrollBridge.Probe.self,in:host) === probe,"Closing shelf must retain the calendar")
            precondition(abs(scroll.documentVisibleRect.minY-stable.minY)<1 && abs(scroll.documentVisibleRect.width-stable.width)<1,"Closing shelf must retain grid and scroll")

            window.orderOut(nil)
        }
        print("PASS native titlebar drag on mouse-down, time input separator, wheel wrap, mini panel removed, shelf open/close preserves layout and scroll, empty today week current-time marker visible, native scrollbar quiet, user scroll retained")
    }
    static func activityPreviews(_ state: AppState, out: URL) async throws {
        let savedTheme = state.theme, savedScreen = state.screen
        defer { state.theme = savedTheme; state.screen = savedScreen }
        for dark in [false, true] {
            state.theme = dark ? .dark : .light
            let theme = dark ? "dark" : "light"
            for (width, height) in [(360, 540), (920, 700)] {
                let size = CGSize(width: width, height: height)
                for screen in [Screen.home, .focus, .activity] {
                    state.screen = screen
                    try await renderActivity(WorkspaceView(state: state), size: size, dark: dark,
                                             to: out.appendingPathComponent("active-\(screen.rawValue)-\(width)-\(theme).png"))
                }
            }
            try await renderActivity(MenuTimerView(state: state), size: CGSize(width: 214, height: 152), dark: dark,
                                     to: out.appendingPathComponent("active-menu-\(theme).png"))
        }
    }

    private static func renderActivity<V: View>(_ view: V, size: CGSize, dark: Bool, to: URL) async throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(260))
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds),
              host.bounds.width > 0, host.bounds.height > 0 else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: to, options: .atomic)
    }

    static func find<T:NSView>(_ type:T.Type,in view:NSView)->T? {
        if let match=view as? T{return match}
        for child in view.subviews {if let match=find(type,in:child){return match}}
        return nil
    }
}
