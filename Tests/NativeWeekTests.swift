import AppKit
import SwiftUI

/// A compressed, synthetic week. No production notifications, browser, network or tracking.
@main @MainActor struct NativeWeekTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let resume = ProcessInfo.processInfo.environment["FOCUSELLE_WEEK_FIXTURE"].flatMap(UUID.init(uuidString:))
        let id = resume ?? UUID()
        let suite = "focuselle.week." + id.uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/week")
        for path in [dir,output] { try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true) }
        defer { if resume == nil { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:dir) } }
        let url = dir.appendingPathComponent("week.sqlite")
        let cal = Calendar.current
        let today = cal.startOfDay(for:Date())
        func at(_ index:Int,_ minute:Int=0) -> Date {
            let day = cal.date(byAdding:.day,value:index-6,to:today)!
            return cal.date(bySettingHour:minute/60,minute:minute%60,second:0,of:day)!
        }
        let tracker = ActivityTracker(defaults:defaults,url:dir.appendingPathComponent("apps.json"),
            source:{ ActivitySample(date:Date(),uptime:0,status:"unknown",bundleID:nil) },systemEvents:false)
        defer {tracker.shutdown()}
        func open() -> AppState {
            let state = AppState(defaults:defaults,storageURL:url,
                resourceBundle:Bundle(url:root.appendingPathComponent(".build/Week.bundle"))!,
                accountConfiguration:nil,supabaseProject:nil,accountSessionStore:MemoryAccountSessionStore(),activityTracker:tracker)
            state.closeOnboarding(); state.language="ru"; state.soundEnabled=false
            precondition(!state.accountSyncEnabled && !state.hasPro && !tracker.enabled)
            return state
        }
        let snapshot = dir.appendingPathComponent("dayBook.snapshot")
        if resume != nil {
            // The sandbox can disable cross-process cfprefsd writes. Transfer
            // only the exact encoded guest payload, never the default domain.
            if defaults.data(forKey:"dayBook.v1") == nil {
                defaults.set(try Data(contentsOf:snapshot),forKey:"dayBook.v1")
                print("LIMIT preferences daemon unavailable, using exact guest dayBook bytes")
            }
            let restarted = open()
            precondition(restarted.sessions.count == 1 && restarted.day.history.count == 6)
            precondition(restarted.day.scheduledPlans.count == 10 && restarted.day.habitIDs == ["walk"])
            print("PASS fresh process restored synthetic SQLite and defaults")
            return
        }
        let reading = Pastime(id:"reading",category:"learn",minutes:25,energy:1,resource:"book",name:"Чтение")
        let course = Pastime(id:"course",category:"work",minutes:60,energy:1,resource:"none",name:"Разбор проекта")
        let walk = Pastime(id:"walk",category:"other",minutes:15,energy:1,resource:"none",name:"Прогулка")
        do {
            let state = open()
            let scope = state.proWorkspaceGeneration
            var book = state.day
            book.own = [reading,course,walk]
            precondition(state.commitCalendarEdit(book,workspace:scope))
            precondition(state.setHabitMembership(walk.id,enabled:true,workspace:scope))
            let initial = at(0,420)
            func series(_ item:Pastime,_ minute:Int,_ cadence:CalendarRecurrence.Cadence,_ count:Int) -> [ActivityPlan] {
                let plan = ActivityPlan(item:item,day:LocalDay.string(initial),startMinute:minute)
                let draft = CalendarRecurrence.prepare(base:plan,expected:nil,cadence:cadence,count:count,
                    limit:1440,book:state.day,now:initial)!
                let next = CalendarRecurrence.apply(draft,book:state.day,now:initial)!
                precondition(draft.preview.added.count == count && state.commitCalendarEdit(next,workspace:scope))
                precondition(CalendarRecurrence.apply(draft,book:state.day,now:initial) == nil)
                return draft.preview.added
            }
            let daily = series(reading,540,.daily,8)
            let weekly = series(course,960,.weekly,2)
            precondition(weekly[1].day == LocalDay.string(at(7)))
            let moved = PlannerCalendarGeometry.moved(daily[2],in:state.day,to:at(2),minute:690,now:initial)!
            precondition(state.saveCalendarPlan(moved,replacing:daily[2],dayLimit:1440,workspace:scope,now:initial))
            precondition(!state.saveCalendarPlan(moved,replacing:daily[2],dayLimit:1440,workspace:scope,now:initial))
            precondition(PlannerCalendarGeometry.moved(daily[0],in:state.day,to:at(0),minute:970,now:initial) == nil)
            for i in 0..<6 {
                let now = at(i,1200)
                let key = LocalDay.string(now)
                precondition(state.setTodayHabitMark(walk.id,checked:true,displayedDay:key,workspace:scope,now:now))
                precondition(!state.setTodayHabitMark(walk.id,checked:false,displayedDay:key,workspace:scope,now:at(i+1)))
                let plan = i == 2 ? moved : daily[i]
                if i == 3 {
                    let skip = ReviewChange(plan:plan,outcome:.skipped,minutes:nil)
                    precondition(state.reviewActivities([skip],workspace:scope,now:now))
                    precondition(!state.recordPlannedActivity(plan,minutes:25,now:now))
                } else {
                    precondition(state.recordPlannedActivity(plan,minutes:25,now:now))
                    precondition(!state.recordPlannedActivity(plan,minutes:25,now:now))
                }
            }
            precondition(state.recordUnplannedActivity(walk,minutes:15,entryID:"extra",now:at(5,1000)))
            precondition(!state.recordUnplannedActivity(walk,minutes:15,entryID:"extra",now:at(5,1000)))
            precondition(state.day.history.count == 6)
            print("PASS Free daily + weekly repeat, stale preview, drag, conflict, skip, manual records, midnight habit guard")
        }
        // Real controller and SQLite with an injected clock, spanning 23:50–00:15.
        do {
            let store = try FocusStore(url:url)
            let clock = try SessionController(store:store)
            let start = at(4,1430)
            try clock.select(phase:.focus,work:25,rest:5)
            try clock.toggle(now:0,date:start)
            let complete = try clock.refresh(now:1500,date:start.addingTimeInterval(1500),autoAdvance:true)
            precondition(complete && clock.timer.phase == .shortBreak)
            let rested = try clock.refresh(now:1800,date:start.addingTimeInterval(1800),autoAdvance:true)
            precondition(rested && clock.timer.phase == .focus)
            try clock.reset(now:1800,date:start.addingTimeInterval(1800))
        }
        guard let payload = defaults.data(forKey:"dayBook.v1") else { throw CocoaError(.fileReadUnknown) }
        try payload.write(to:snapshot,options:.atomic)
        _ = defaults.synchronize()
        let process = Process()
        process.executableURL = URL(fileURLWithPath:CommandLine.arguments[0])
        process.environment = ProcessInfo.processInfo.environment.merging(["FOCUSELLE_WEEK_FIXTURE":id.uuidString]) { _,new in new }
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        let state = open()
        precondition(state.day.history.count == 6 && state.day.scheduledPlans.count == 10)
        precondition(state.day.habitDays(since:at(0))[walk.id]?.count == 6)
        precondition(state.sessions.count == 1 && state.sessions[0].focusSeconds == 1500)
        let report = ProAnalytics.report(dayBook:state.day,goals:[],sessions:state.sessions,endingAt:at(6,1200),dayCount:7,currentDate:at(6,1200))
        precondition(report.current.plannedMinutes == 235 && report.current.actualMinutes == 165)
        let split = [4,5].map {TodayTimeSummary(book:state.day,sessions:state.sessions,activity:[],now:at($0,1439)).measured}
        precondition(split == [540,900])
        let fake = FakeCalendarReminderClient()
        state.calendarReminders.configure(fake)
        state.calendarReminders.chooseLead(.fiveMinutes)
        await state.calendarReminders.settle()
        let scheduled = state.day.plans(on:at(7))
        precondition(scheduled.count == 2 && scheduled.allSatisfy { plan in fake.queued.values.contains{$0.route.planID == plan.id} })
        let prior = scheduled.first!
        let route = fake.queued.values.first{$0.route.planID == prior.id}!.route
        let changed = PlannerCalendarGeometry.moved(prior,in:state.day,to:at(7),minute:660,now:Date())!
        precondition(state.saveCalendarPlan(changed,replacing:prior,dayLimit:1440,workspace:state.proWorkspaceGeneration))
        await state.calendarReminders.settle()
        precondition(!state.calendarReminders.accepts(route) && fake.queued.values.contains{$0.route.planID==prior.id && $0.fire==at(7,655)})
        print("PASS guest offline reopen, history, SQLite, focus/rest, day split, totals 235/165, rescheduled mock reminder")
        state.selectReportPeriod(.sevenDays)
        try await render(state,output,at(6,480))
        try await networkLoss(dir,root,at(7))
    }
    static func networkLoss(_ dir:URL,_ root:URL,_ day:Date) async throws {
        let suite = "focuselle.disconnected."+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let tracker = ActivityTracker(defaults:defaults,url:dir.appendingPathComponent("mock-usage.json"),
            source:{ ActivitySample(date:Date(),uptime:0,status:"unknown",bundleID:nil) },systemEvents:false)
        defer { tracker.shutdown(); defaults.removePersistentDomain(forName:suite); WeekOutage.enabled = false }
        let project = SupabaseAuthMock.project
        let state = AppState(defaults:defaults,storageURL:dir.appendingPathComponent("disconnected.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Week.bundle"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[WeekOutage.self,AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),
            activityTracker:tracker)
        state.closeOnboarding()
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        WeekOutage.enabled = true
        let item = Pastime(id:"offline",category:"work",minutes:25,energy:1,resource:"none",name:"Заметки")
        let plan = ActivityPlan(item:item,day:LocalDay.string(day),startMinute:600)
        precondition(state.saveCalendarPlan(plan,workspace:state.proWorkspaceGeneration))
        state.syncAccountNow()
        try await PlanNavigationTests.wait { state.accountSyncStatus == .offline }
        precondition(state.day.plans(on:day) == [plan])
        precondition(!AccountSyncMock.rows.values.flatMap{$0.values}.contains{$0.kind == .plan})
        WeekOutage.enabled = false
        state.syncAccountNow()
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        precondition(AccountSyncMock.rows.values.flatMap{$0.values}.filter{$0.kind == .plan}.count == 1)
        precondition(state.day.plans(on:day) == [plan])
        try await verifyCalendarProtection(state,tracker:tracker,plan:plan,date:day)
        await state.account.logout()
        try await PlanNavigationTests.wait { !state.accountSyncEnabled }
        precondition(state.day.scheduledPlans.isEmpty && state.day.history.isEmpty && !state.hasPro)
        print("PASS mock network outage, local edit, reconnect, single remote plan, guest isolation")
    }
    /// One plan, three consumers: Today, scheduled protection and the
    /// persisted time report. No real foreground app or browser is sampled.
    static func verifyCalendarProtection(_ state:AppState,tracker:ActivityTracker,plan:ActivityPlan,date:Date) async throws {
        let calendar=Calendar.current
        let tomorrow=calendar.date(byAdding:.day,value:1,to:date)!
        func moment(_ day:Date,_ hour:Int)->Date {
            calendar.date(bySettingHour:hour,minute:5,second:0,of:day)!
        }
        let oldStart=moment(date,10),newStart=moment(tomorrow,10)
        let workspace=state.proWorkspaceGeneration
        precondition(!state.hasPro && state.scheduledProtectionWindows(on:date).isEmpty)
        PlanMock.status = .active
        defer {PlanMock.status = .free}
        await state.refreshProEntitlement(force:true)
        precondition(state.hasPro && tracker.updateProProtection(accountID:SupabaseAuthMock.id) {
            $0.work.setActivation(.calendar)
            $0.work.applications=["dev.focuselle.fixture.Distraction"]
        })
        precondition(tracker.calendarWindows(at:oldStart).isEmpty)
        tracker.trackingChanged=nil
        tracker.browserSnapshot=nil
        tracker.start()
        defer {tracker.pause()}
        func ids(_ now:Date)->[String] {tracker.calendarWindows(at:now).map(\.planID)}
        precondition(ids(oldStart)==[plan.id] && ids(newStart).isEmpty)
        var moved=plan
        moved.day=LocalDay.string(tomorrow)
        precondition(state.saveCalendarPlan(moved,replacing:plan,dayLimit:1440,workspace:workspace,now:moment(date,9)))
        precondition(ids(oldStart).isEmpty && ids(newStart)==[plan.id])
        precondition(!state.setTodaySkipped(moved,skipped:true,workspace:workspace,now:newStart))
        let after=moment(tomorrow,11)
        precondition(state.setTodaySkipped(moved,skipped:true,workspace:workspace,now:after))
        precondition(ids(newStart).isEmpty)
        let skipped=state.day.plans(on:tomorrow).first!
        precondition(skipped.review?.outcome == .skipped && state.day.history.isEmpty)
        precondition(!state.setTodaySkipped(skipped,skipped:false,workspace:UUID(),now:after))
        precondition(state.setTodaySkipped(skipped,skipped:false,workspace:workspace,now:after))
        precondition(ids(newStart)==[plan.id] && ids(after).isEmpty)
        precondition(!state.setTodaySkipped(skipped,skipped:false,workspace:workspace,now:after))
        let result=ProAnalytics.report(dayBook:state.day,goals:[],sessions:state.sessions,endingAt:tomorrow,
                                       dayCount:2,currentDate:after)
        precondition(result.current.plannedMinutes==25 && result.current.actualMinutes==0 && result.current.totalPlans==1)
        PlanMock.status = .revoked
        await state.refreshProEntitlement(force:true)
        precondition(!state.hasPro && ids(newStart).isEmpty && state.day.plans(on:tomorrow)==[moved])
        state.syncAccountNow()
        try await PlanNavigationTests.wait {state.accountSyncStatus == .synced}
        precondition(AccountSyncMock.rows.values.flatMap{$0.values}.filter{$0.kind == .plan}.count == 1)
        print("PASS calendar move, skip and undo invalidate protection windows, no artificial fact, revocation keeps plan")
    }

    static func render(_ state:AppState,_ output:URL,_ now:Date) async throws {
        for dark in [false,true] {
            let theme = dark ? "dark":"light"
            let palette = FocusPalette(phase:.focus,dark:dark)
            let agenda = DayAgenda(state.day,date:now,now:now)
            let summary = TodaySummaryView(state:state,palette:palette,now:now,agenda:agenda)
            let host = NSHostingView(rootView:summary.environment(\.colorScheme,dark ? .dark:.light)
                .frame(width:360).fixedSize(horizontal:false,vertical:true))
            let w = window(host,dark:dark,size:host.fittingSize)
            try await Task.sleep(for:.milliseconds(300))
            try capture(host,output.appendingPathComponent("summary-"+theme+".png"))
            PlanNavigationTests.click(w,at:NSPoint(x:90,y:51))
            try await Task.sleep(for:.milliseconds(200))
            precondition(state.screen == .planner && state.highlightedPlanID == agenda.upcoming.first?.id)
            w.orderOut(nil)
            for screen in [Screen.planner,.home,.focus,.activity] {
                state.screen=screen;state.progressSection = .activities
                let h = NSHostingView(rootView:WorkspaceView(state:state).environment(\.colorScheme,dark ? .dark:.light)
                    .frame(width:760,height:640))
                let page = window(h,dark:dark,size:NSSize(width:760,height:640))
                try await Task.sleep(for:.milliseconds(450))
                try capture(h,output.appendingPathComponent(screen.rawValue+"-"+theme+".png"))
                page.orderOut(nil)
            }
            state.highlightedPlanID=nil
            state.screen = .home
        }
        print("PASS native Today → calendar click and compact Workspace in light and dark")
    }
    static func window(_ host:NSView,dark:Bool,size:NSSize)->NSWindow {
        let w=NSWindow(contentRect:NSRect(origin:NSPoint(x:-5000,y:-5000),size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false
        w.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        w.contentView=host;w.orderFront(nil);host.layoutSubtreeIfNeeded()
        return w
    }
    static func capture(_ view:NSView,_ url:URL)throws {
        view.layoutSubtreeIfNeeded()
        guard let image=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw CocoaError(.fileWriteUnknown)}
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }
}


// AccountSyncMock intercepts every request when this simulated outage ends.
private final class WeekOutage: URLProtocol {
    static var enabled = false
    override class func canInit(with request:URLRequest) -> Bool { enabled }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
