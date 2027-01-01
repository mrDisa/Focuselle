import AppKit
import SwiftUI

@main @MainActor struct ProShieldTests {
    static let dummy = "dev.focuselle.ShieldFixture"
    static let browser = "com.google.Chrome"
    static let account = SupabaseAuthMock.id

    @MainActor final class Sample {
        var date = Date()
        var id = dummy
        var host: BrowserDomainSnapshot?
        var uptime = 200.0
        func advance(_ seconds: Double) { date.addTimeInterval(seconds); uptime += seconds }
    }

    static func scheduleEntry(_ state:AppState,_ output:URL) async throws {
        let calendar=Calendar.current
        let date=calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:.now))!
        let key=LocalDay.string(date)
        state.language="ru"
        let goal=PersonalGoal(title:"Английский B2",targetMinutes:45)
        precondition(state.saveGoal(goal))
        let lesson=Pastime(id:"lesson",category:"learn",minutes:45,energy:1,resource:"none",name:"Английский с Анной")
        let cut=Pastime(id:"edit",category:"work",minutes:60,energy:1,resource:"screen",name:"Монтаж интервью")
        let walk=Pastime(id:"walk",category:"move",minutes:30,energy:1,resource:"none",name:"Прогулка")
        state.day.own=[lesson,cut,walk]
        state.day.goalAssignments=[lesson.id:goal.id]
        let plans=[ActivityPlan(item:lesson,day:key,startMinute:540),ActivityPlan(item:cut,day:key,startMinute:660),
                   ActivityPlan(item:walk,day:key,startMinute:840)]
        state.day.activityPlans=plans
        state.plannerDate=date
        state.openPlanner()
        let settings=state.activity.proProtectionSettings!
        let w:CGFloat=1140
        let h:CGFloat=840
        let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:w,height:h),styleMask:[.borderless],backing:.buffered,defer:false)
        let host=NSHostingView(rootView:WorkspaceView(state:state).environment(\.colorScheme,.light).frame(width:w,height:h))
        window.contentView=host
        window.appearance=NSAppearance(named:.aqua)
        window.orderFront(nil)
        defer {window.orderOut(nil)}
        let prefix="entry-"+state.language+"-"+String(Int(w))+"-"
        func shot(_ name:String) async throws {
            try await Task.sleep(for:.milliseconds(470))
            host.layoutSubtreeIfNeeded()
            try capture(host,output.appendingPathComponent(prefix+name+".png"))
        }
        try await shot("calendar")
        func click(_ x:CGFloat,_ top:CGFloat,_ name:String) async throws {
            PlanNavigationTests.click(window,at:NSPoint(x:x,y:h-top))
            try await shot(name)
        }
        try await click(864,35,"toolbar")
        guard case .protection?=state.workspaceModal else {preconditionFailure("Missing protection modal")}
        try await click(345,101,"schedule")
        try await click(450,340,"pick")
        try await click(419,467,"calendar-enable")
        precondition(state.activity.proProtectionSettings==settings)
        try await click(780,736,"saved")
        precondition(state.workspaceModal==nil)
        precondition(state.activity.proProtectionSettings?.work.activation == .both)
        precondition(!state.activity.enabled && state.day.plans(on:date)==plans)
        print("PASS Calendar → Schedule → Work → save without changing tracking or plans")
    }

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--dummy" {
            try await dummyWindow(URL(fileURLWithPath:CommandLine.arguments[2]), dark:CommandLine.arguments[3] == "dark")
            return
        }
        let title = ActivityLimitShieldView.title
        precondition(title(nil, dummy, nil, true) == "Приложение")
        precondition(title(dummy, dummy, nil, false) == "Application")
        precondition(title("Видео", dummy, nil, true) == "Видео")
        precondition(title("Браузер", browser, "watch.video.invalid", true) == "watch.video.invalid")
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = root.appendingPathComponent(".build/shield-previews")
        for folder in [temp,output] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        let suite = "focuselle.shield." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:temp) }
        defaults.set(false,forKey:"soundEnabled")
        let sample = Sample()
        let tracker = ActivityTracker(defaults:defaults, url:temp.appendingPathComponent("tracking.json"),
            source:{ ActivitySample(date:sample.date, uptime:sample.uptime,status:"active",bundleID:sample.id) },
            systemEvents:false, categoryType:{ _ in nil })
        let project = SupabaseAuthMock.project
        let state = AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Shield.bundle"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),
            activityTracker:tracker,allowBrowserHostInstallation:false)
        state.closeOnboarding()
        state.language = "ru"
        tracker.browserSnapshot = { id, _ in id == browser ? sample.host : nil }
        defer { tracker.shutdown() }
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait { state.proVerified }
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        precondition(tracker.updateProProtection(accountID:account) {
            $0.work.enabled = true
            $0.work.applications = [dummy]
            $0.work.websites = ["video.invalid","feed.invalid"]
        })
        precondition(!tracker.enabled && !tracker.consented)
        if CommandLine.arguments.contains("--schedule-entry") {
            try await scheduleEntry(state,output)
            return
        }
        precondition(tracker.timerProtection(at:sample.date)?.phase == .unavailable)
        let owner = state.proWorkspaceGeneration
        let prior = tracker.ledger.categories[dummy]
        let edit = tracker.editCategory(.distracting,for:dummy,workspace:owner)!
        precondition(tracker.ledger.categories[dummy] == .distracting)
        precondition(!tracker.undoCategory(edit,workspace:UUID()))
        precondition(tracker.undoCategory(edit,workspace:owner))
        precondition(tracker.ledger.categories[dummy] == prior)
        precondition(!tracker.undoCategory(edit,workspace:owner))
        print("PASS category correction and single undo; stale workspace blocked; automatic classification restored")
        state.toggleTimer()
        precondition(tracker.blockedAppID == nil)
        tracker.start()
        precondition(tracker.proShieldActive && tracker.blockedAppID == dummy)
        precondition(tracker.timerProtection(at:sample.date)?.phase == .running)
        precondition(tracker.timerProtection(at:sample.date)?.applications == [dummy])
        state.toggleTimer()
        precondition(!tracker.proShieldActive && tracker.blockedAppID == nil)
        precondition(tracker.timerProtection(at:sample.date)?.phase == .ready)
        print("PASS timer protection status: unavailable, running, paused timer and configured app count")
        precondition(tracker.updateProProtection(accountID:account) { $0.work.strict = true })
        try await inlineScreens(state,output)
        state.toggleTimer()
        precondition(tracker.strictProfileRunning && tracker.blockedAppID == dummy)
        sample.id = browser
        sample.host = BrowserDomainSnapshot(domain:"watch.video.invalid",expires:sample.date.addingTimeInterval(8))
        tracker.refresh(reminders:false)
        tracker.allowTemporarily(true,for:browser,at:sample.date)
        precondition(tracker.proBlockedDomain == "watch.video.invalid")
        sample.host = nil
        tracker.refresh(reminders:false)
        precondition(tracker.blockedAppID == nil)
        sample.id = dummy
        tracker.refresh(reminders:false)
        tracker.allowTemporarily(true,for:dummy,at:sample.date)
        tracker.pauseRestrictions(true,at:sample.date)
        precondition(tracker.proShieldActive && tracker.blockedAppID == dummy)
        precondition(!tracker.updateProProtection(accountID:account) { $0.work.enabled = false })
        precondition(tracker.updateProProtection(accountID:account) {$0.rest.websites.insert("example.invalid")})
        precondition(tracker.proShieldActive,"Editing another profile never releases the strict focus")
        state.toggleTimer()
        precondition(!tracker.strictProfileRunning && tracker.blockedAppID == nil)
        tracker.pauseRestrictions(false,at:sample.date)
        precondition(tracker.updateProProtection(accountID:account) { $0.work.strict = false })
        print("PASS strict app, exception, pause, edit guard and release")
        for theme in ["light","dark"] {
            try await overlay(state, temp, output, theme)
        }
        state.toggleTimer()
        precondition(tracker.proShieldActive)
        tracker.allowTemporarily(true,for:dummy,at:sample.date)
        precondition(tracker.blockedAppID == nil && tracker.ledger.restrictionExceptions.isEmpty)
        sample.advance(599)
        tracker.refresh(reminders:false)
        precondition(tracker.blockedAppID == nil)
        sample.advance(1)
        tracker.refresh(reminders:false)
        precondition(tracker.proShieldActive)
        tracker.allowTemporarily(true,for:dummy,at:sample.date)
        state.toggleTimer()
        state.toggleTimer()
        precondition(tracker.proShieldActive)
        tracker.suspend(.display)
        tracker.suspend(.lock)
        tracker.suspend(.session)
        precondition(tracker.blockedAppID == nil)
        sample.advance(90)
        tracker.resume(.display)
        tracker.resume(.session)
        precondition(tracker.blockedAppID == nil)
        tracker.resume(.lock)
        precondition(tracker.proShieldActive)
        tracker.suspend(.system)
        state.pauseAndSave()
        tracker.suspend(.lock)
        sample.advance(3600)
        tracker.resume(.system)
        tracker.resume(.lock)
        precondition(!state.timer.isRunning && tracker.blockedAppID == nil)
        state.toggleTimer()
        precondition(tracker.proShieldActive)
        state.finishInterval()
        precondition(tracker.blockedAppID == nil)
        for phase in [FocusTimer.Phase.shortBreak,.longBreak] {
            state.selectPhase(phase)
            state.toggleTimer()
            precondition(state.timer.phase == phase && state.timer.isRunning && tracker.blockedAppID == nil)
            state.finishInterval()
        }
        state.selectPhase(.focus)
        state.toggleTimer()
        precondition(tracker.proShieldActive)
        sample.id = browser
        func tab(_ host: String?, _ ttl: Double = 8) {
            sample.host = host.map { BrowserDomainSnapshot(domain:$0, expires:sample.date.addingTimeInterval(ttl)) }
            tracker.refresh(reminders:false)
        }
        tab("watch.video.invalid")
        precondition(tracker.proBlockedDomain == "watch.video.invalid")
        tracker.setRestriction(minutes:30,window:nil,for:browser)
        tracker.allowTemporarily(true,for:browser,at:sample.date)
        precondition(tracker.ledger.restrictionExceptions[browser] == nil && tracker.blockedAppID == nil)
        tab("feed.invalid")
        precondition(tracker.proBlockedDomain == "feed.invalid")
        tab("watch.video.invalid")
        precondition(tracker.blockedAppID == nil)
        tab("feed.invalid",0)
        precondition(!tracker.proShieldActive && tracker.proBlockedDomain == nil)
        tab("feed.invalid")
        tab("safe.invalid")
        precondition(tracker.blockedAppID == nil)
        tab("feed.invalid")
        tab(nil)
        precondition(tracker.blockedAppID == nil)
        sample.id = dummy
        tracker.refresh(reminders:false)
        precondition(tracker.proShieldActive)
        let hour = Calendar.current.component(.hour,from:sample.date)
        let minute = ((hour + 3) % 24) * 60
        tracker.setRestriction(minutes:nil,window:AppAllowedWindow(startMinute:minute,endMinute:minute+30),for:dummy)
        precondition(!tracker.proShieldActive && tracker.blockedAppID == dummy)
        state.toggleTimer()
        precondition(tracker.blockedAppID == dummy)
        tracker.pauseRestrictions(true,at:sample.date)
        precondition(tracker.blockedAppID == nil)
        tracker.pauseRestrictions(false,at:sample.date)
        precondition(tracker.blockedAppID == dummy)
        tracker.setRestriction(minutes:nil,window:nil,for:dummy)
        precondition(tracker.blockedAppID == nil)
        state.toggleTimer()
        precondition(tracker.proShieldActive)
        PlanMock.status = .revoked
        await state.refreshProEntitlement(force:true)
        precondition(!state.hasPro && tracker.blockedAppID == nil && state.accountSyncEnabled)
        PlanMock.status = .active
        PlanMock.leaseSeconds = 2
        await state.refreshProEntitlement(force:true)
        precondition(tracker.proShieldActive)
        try await PlanNavigationTests.wait { !state.hasPro && tracker.blockedAppID == nil }
        PlanMock.leaseSeconds = 3600
        await state.refreshProEntitlement(force:true)
        precondition(tracker.proShieldActive)
        tracker.pause()
        precondition(tracker.blockedAppID == nil)
        tracker.start()
        precondition(tracker.proShieldActive)
        state.finishInterval()
        precondition(!state.timer.isRunning)
        // Exercise the real AppState calendar provider, not a replacement closure.
        let cal=Calendar.current
        let day=cal.startOfDay(for:.now)
        let begin=cal.date(bySettingHour:16,minute:40,second:0,of:day)!
        let end=cal.date(bySettingHour:18,minute:0,second:0,of:day)!
        let item=Pastime(id:"schedule-english",category:"learn",minutes:80,energy:1,resource:"screen",name:"Английский",detail:nil)
        let plan=ActivityPlan(item:item,day:LocalDay.string(day),startMinute:16*60+40)
        sample.date=begin.addingTimeInterval(-1);sample.id=dummy;sample.host=nil
        var book=state.day
        book.activityPlans=[plan]
        state.day=book
        precondition(tracker.updateProProtection(accountID:account){
            $0.study.enabled=true;$0.study.calendarEnabled=true
            $0.study.applications=[dummy];$0.study.websites=["tiktok.com"]
        })
        tracker.refresh(reminders:false)
        precondition(tracker.blockedAppID==nil)
        sample.advance(1)
        tracker.refresh(reminders:false)
        precondition(tracker.blockedAppID==dummy && tracker.proShieldActive && !state.timer.isRunning)
        precondition(tracker.restrictionState(for:dummy,at:sample.date).until==end)
        tracker.allowTemporarily(true,for:dummy,at:sample.date)
        tracker.pauseRestrictions(true,at:sample.date)
        precondition(tracker.blockedAppID==dummy)
        tracker.pauseRestrictions(false,at:sample.date)
        precondition(tracker.pauseCalendarProtection(at:sample.date) && tracker.blockedAppID==nil)
        tracker.resumeCalendarProtection()
        precondition(tracker.blockedAppID==dummy)
        // Website rule uses a verified observation, not a browser-wide block.
        sample.id=browser
        sample.host=BrowserDomainSnapshot(domain:"www.tiktok.com",expires:sample.date.addingTimeInterval(8))
        tracker.refresh(reminders:false)
        precondition(tracker.proBlockedDomain=="www.tiktok.com")
        sample.host=BrowserDomainSnapshot(domain:"safe.invalid",expires:sample.date.addingTimeInterval(8))
        tracker.refresh(reminders:false)
        precondition(tracker.blockedAppID==nil)
        sample.id=dummy;sample.host=nil
        sample.date=end.addingTimeInterval(-1)
        tracker.refresh(reminders:false);precondition(tracker.proShieldActive)
        sample.advance(1)
        tracker.refresh(reminders:false);precondition(tracker.blockedAppID==nil)
        // The schedule is recalculated from the persisted calendar after edits.
        sample.date=begin.addingTimeInterval(10*60)
        tracker.refresh(reminders:false);precondition(tracker.proShieldActive)
        var moved=plan;moved.startMinute=17*60
        book=state.day;book.activityPlans=[moved];state.day=book
        tracker.refresh(reminders:false);precondition(tracker.blockedAppID==nil)
        sample.date=cal.date(bySettingHour:17,minute:0,second:0,of:day)!
        tracker.refresh(reminders:false);precondition(tracker.proShieldActive)
        moved.review=PlanReview(outcome:.skipped,entryID:nil,minutes:nil)
        book.activityPlans=[moved];state.day=book
        tracker.refresh(reminders:false);precondition(tracker.blockedAppID==nil)
        // On account revocation and sleep the shield is released immediately.
        book.activityPlans=[plan];state.day=book
        tracker.refresh(reminders:false);precondition(tracker.proShieldActive)
        tracker.suspend(.system);precondition(tracker.blockedAppID==nil)
        tracker.resume(.system);precondition(tracker.proShieldActive)
        PlanMock.status = .revoked
        await state.refreshProEntitlement(force:true)
        precondition(tracker.blockedAppID==nil)
        PlanMock.status = .active
        await state.refreshProEntitlement(force:true)
        precondition(tracker.proShieldActive)
        print("PASS scheduled English 16:40–18:00, timer independent, strict, pause/resume, website, moves, skipped, wake and revoke")
        book.activityPlans=[];state.day=book
        state.selectPhase(.focus);state.toggleTimer()
        precondition(tracker.proShieldActive)
        await state.account.logout()
        try await PlanNavigationTests.wait { tracker.blockedAppID == nil && tracker.proProtectionSettings == nil }
        let otherID = UUID().uuidString.lowercased()
        SupabaseAuthMock.handler = { request, _ in
            var user = SupabaseAuthMock.user(provider:"email")
            user["id"] = otherID
            if request.url?.lastPathComponent == "user" { return (200,SupabaseAuthMock.json(user)) }
            return (200,SupabaseAuthMock.json(["access_token":"other_access_token","refresh_token":"refresh_other_1",
                "token_type":"bearer","expires_at":Date().timeIntervalSince1970 + 3600,"user":user]))
        }
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait { tracker.proProtectionSettings?.accountID == otherID }
        precondition(tracker.proProtectionSettings?.work.enabled == false && tracker.blockedAppID == nil)
        precondition(!tracker.updateProProtection(accountID:account) { $0.work.enabled = true })
        print("PASS Pro shield: consent, actual dummy panels, pause/resume, both breaks, end, sleep/lock, exceptions, tabs, Free, revoke/lease, logout/switch")
    }

    static func inlineScreens(_ state:AppState,_ folder:URL) async throws {
        for dark in [false,true] {
            state.proSheet=nil
            state.workspaceModal=nil
            state.screen = .planner
            let theme = dark ? "dark" : "light"
            let palette = FocusPalette(phase:.focus,dark:dark)
            let width:CGFloat = dark ? 380 : 540
            let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:820),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            let view = NSHostingView(rootView:ScrollView {
                FocusProtectionCard(state:state,tracker:state.activity,palette:palette).padding(12)
            }.frame(width:width,height:820).background(palette.background)
                .workspaceModalHost(state:state,palette:palette).environment(\.colorScheme,dark ? .dark : .light))
            window.contentView = view
            window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(200))
            let before = folder.appendingPathComponent("focus-"+theme+".png")
            try capture(view,before)
            PlanNavigationTests.click(window,at:NSPoint(x:width-46,y:778))
            try await Task.sleep(for:.milliseconds(400))
            let after = folder.appendingPathComponent("rules-"+theme+".png")
            try capture(view,after)
            let a = try Data(contentsOf:before)
            if try Data(contentsOf:after)==a {
                // Inactive offscreen windows may drop the first NSEvent.
                // Exercise the real calendar toolbar route as a second path.
                state.openPro(.protect)
                try await Task.sleep(for:.milliseconds(500))
                try capture(view,after)
                print("Verified calendar route opened protection controls")
            }
            precondition(try! Data(contentsOf:after) != a)
            guard case .protection?=state.workspaceModal else{preconditionFailure("Protection did not open in-place")}
            precondition(state.screen == .planner,"Protection must stay inside the calendar")
            if case .protection(let route)? = state.workspaceModal, let settings = state.activity.proProtectionSettings {
                // Render each real modal page with the same account-bound draft.
                // The test route only selects its initial page; no real settings are written.
                defer { WorkspaceProtectionPanel.testInitialPage = nil }
                for name in ["overview","schedule","activation","categories","apps","websites","consent","browser"] {
                    WorkspaceProtectionPanel.testInitialPage = name
                    let pageHost=NSHostingView(rootView:WorkspaceProtectionPanel(state:state,tracker:state.activity,
                        palette:palette,route:route,settings:settings,close:{})
                        .frame(width:width,height:820).environment(\.colorScheme,dark ? .dark : .light))
                    let pageWindow=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:820),
                        styleMask:[.borderless],backing:.buffered,defer:false)
                    pageWindow.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
                    pageWindow.contentView=pageHost;pageWindow.orderFront(nil)
                    try await Task.sleep(for:.milliseconds(280))
                    try capture(pageHost,folder.appendingPathComponent("menu-"+theme+"-"+name+".png"))
                    pageWindow.orderOut(nil);pageWindow.contentView=nil
                }
                precondition(state.activity.proProtectionSettings==settings,"Opening every page must not change protection rules")
            }
            if !dark {
                let snapshot=state.activity.proProtectionSettings
                PlanNavigationTests.click(window,at:NSPoint(x:width-60,y:445))
                try await Task.sleep(for:.milliseconds(350))
                let activation=folder.appendingPathComponent("protection-activation.png")
                try capture(view,activation)
                precondition(try! Data(contentsOf:activation) != Data(contentsOf:after),"Activation opens in the same modal")
                PlanNavigationTests.click(window,at:NSPoint(x:47,y:600))
                try await Task.sleep(for:.milliseconds(350))
                precondition(state.activity.proProtectionSettings==snapshot,"Navigating back must not commit rules")
                // The category row must be hit in both 1x and Retina layouts.
                PlanNavigationTests.click(window,at:NSPoint(x:width-60,y:378))
                try await Task.sleep(for:.milliseconds(350))
                let page=folder.appendingPathComponent("protection-categories.png")
                try capture(view,page)
                precondition(try! Data(contentsOf:page) != Data(contentsOf:after) && Data(contentsOf:page) != Data(contentsOf:activation),"The category row opens a distinct in-place list")
                precondition(state.activity.proProtectionSettings==snapshot,"Browsing categories must not write rules")
                // The shared content heading now sits below the navigation bar.
                PlanNavigationTests.click(window,at:NSPoint(x:width-65,y:615))
                try await Task.sleep(for:.milliseconds(220))
                precondition(state.activity.proProtectionSettings==snapshot,"Editing a category must remain a draft")
                PlanNavigationTests.click(window,at:NSPoint(x:width-65,y:97))
                try await Task.sleep(for:.milliseconds(350))
                precondition(state.workspaceModal==nil,"Saving returns to the calendar")
                precondition(state.activity.proProtectionSettings != snapshot,"Explicit save applies the modified draft")
                if let original=snapshot {precondition(state.activity.updateProProtection(accountID:original.accountID){$0=original})}
            }
            state.workspaceModal=nil
            let activity = NSHostingView(rootView:ScrollView {
                ActivityView(state:state,tracker:state.activity).padding(12)
            }.frame(width:width,height:820).background(palette.background).environment(\.colorScheme,dark ? .dark : .light))
            window.contentView = activity
            try await Task.sleep(for:.milliseconds(250))
            try capture(activity,folder.appendingPathComponent("activity-"+theme+".png"))
            window.orderOut(nil)
        }
    }

    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }

    struct Fixture: Codable { let id: UInt32; let frame: CGRect }
    static func dummyWindow(_ folder: URL, dark: Bool) async throws {
        let window = NSWindow(contentRect:NSRect(x:100,y:120,width:540,height:390),styleMask:[.titled],backing:.buffered,defer:false)
        window.title = "Focuselle • Test"
        window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        let view = NSHostingView(rootView:VStack(spacing:16) {
            Image(systemName:"macwindow").font(.largeTitle)
            Text("Тестовое окно").font(.title2)
            Text("Focuselle · Проверка профиля защиты").foregroundStyle(.secondary)
        }.frame(width:540,height:390).background(Color(nsColor:.windowBackgroundColor)))
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for:.milliseconds(220))
        // Headless AppKit has no WindowServer IDs. Never use a zero relative
        // window number in a real desktop session.
        precondition(window.windowNumber > 0 || (window.windowNumber == 0 && NSScreen.screens.isEmpty && CGSessionCopyCurrentDictionary() == nil))
        let value = Fixture(id:UInt32(window.windowNumber),frame:window.frame)
        try JSONEncoder().encode(value).write(to:folder.appendingPathComponent("window.json"),options:.atomic)
        for _ in 0..<160 {
            if FileManager.default.fileExists(atPath:folder.appendingPathComponent("released").path) {
                try capture(view,folder.appendingPathComponent("after.png"))
                return
            }
            try await Task.sleep(for:.milliseconds(50))
        }
    }

    static func overlay(_ state: AppState, _ temp: URL, _ output: URL, _ theme: String) async throws {
        let folder = temp.appendingPathComponent(theme)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let child = Process()
        child.executableURL = Bundle.main.executableURL!
        child.arguments = ["--dummy",folder.path,theme]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let file = folder.appendingPathComponent("window.json")
        try await PlanNavigationTests.wait { FileManager.default.fileExists(atPath:file.path) || !child.isRunning }
        let fixture = try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:file))
        if fixture.id == 0 {
            precondition(NSScreen.screens.isEmpty && CGSessionCopyCurrentDictionary() == nil)
            print("HEADLESS: AppKit only, external window ordering not verified")
        }
        var inFront = true
        let shield = ActivityLimitShield(windowFrames: { id in
            guard id == dummy, child.isRunning else { return [:] }
            return [fixture.id:fixture.frame]
        }, frontmostID:{ inFront && child.isRunning ? dummy : nil }, runningName: { _ in "Видеоплеер" }, takesKeyboardFocus:false)
        state.activity.showLimitShield = { [weak state] id in
            guard let state, let id else { shield.dismiss(); return }
            precondition(id == dummy)
            shield.present(id:id,state:state,openFocuselle:{})
        }
        defer { state.activity.showLimitShield = nil; shield.dismiss() }
        func panel() -> NSWindow? {
            NSApp.windows.first { $0.identifier?.rawValue == "activity-limit-shield" && $0.isVisible }
        }
        state.toggleTimer()
        guard let window = panel(), let view = window.contentView else { preconditionFailure("Missing panel") }
        window.appearance = NSAppearance(named:theme == "dark" ? .darkAqua : .aqua)
        try await Task.sleep(for:.milliseconds(300))
        precondition(window.isVisible && window.frame == ActivityLimitShield.contentFrame(fixture.frame))
        // Simulate transient frontmost loss without a second activation event.
        for _ in 0..<2 {
            inFront = false
            try await PlanNavigationTests.wait { panel() == nil }
            inFront = true
            try await PlanNavigationTests.wait { panel() === window }
        }
        try capture(view,output.appendingPathComponent("shield-"+theme+".png"))
        let long = "Видеоплеер для просмотра учебных записей и презентаций"
        let narrow = NSHostingView(rootView: ActivityLimitShieldView(state:state,tracker:state.activity,
            appName:long,bundleID:dummy,openFocuselle:{}).frame(width:300,height:440))
        narrow.appearance = window.appearance
        narrow.frame = NSRect(x:0,y:0,width:300,height:440)
        try capture(narrow,output.appendingPathComponent("narrow-"+theme+".png"))
        state.toggleTimer()
        precondition(panel() == nil && state.activity.blockedAppID == nil)
        try await Task.sleep(for: .milliseconds(350))
        precondition(panel() == nil)
        print("PASS repeated Pro re-entry and pause without reappearance: " + theme)
        try Data().write(to:folder.appendingPathComponent("released"))
        try await PlanNavigationTests.wait { !child.isRunning }
        precondition(child.terminationStatus == 0)
        try Data(contentsOf:folder.appendingPathComponent("after.png")).write(to:output.appendingPathComponent("released-"+theme+".png"))
    }
}
