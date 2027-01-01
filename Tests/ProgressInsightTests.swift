import AppKit
import SwiftUI

@main @MainActor struct ProgressInsightTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = root.appendingPathComponent(".build/progress-previews")
        for folder in [temp,output] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        let suite = "focuselle.progress." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:temp) }
        defaults.set(false,forKey:"soundEnabled")
        let trackingURL=temp.appendingPathComponent("tracking.json")
        var activity=ActivityLedger()
        let cal=Calendar.current
        for offset in [0,1,2,4,6] {
            let date=cal.date(byAdding:.day,value:-offset,to:.now)!
            activity.days[LocalDay.string(date)]=ActivityDay(applications:["com.apple.TextEdit":1800+Double(offset*300),"com.google.Chrome":600],idle:200,unknown:0,switches:4)
        }
        activity.categories=["com.apple.TextEdit":.helpful,"com.google.Chrome":.distracting]
        try JSONEncoder().encode(activity).write(to:trackingURL)
        let tracker = ActivityTracker(defaults:defaults, url:trackingURL,
            source:{ ActivitySample(date:Date(), uptime:1,status:"active",bundleID:nil) },
            systemEvents:false, categoryType:{ _ in nil })
        let project = SupabaseAuthMock.project
        let state = AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Progress.bundle"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),
            activityTracker:tracker)
        state.closeOnboarding()
        state.language = "ru"
        defer { tracker.shutdown() }
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait { state.proVerified }
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        state.screen = .activity
        state.progressSection = .analysis
        try await render(state,output,"empty")
        let today = Calendar.current.startOfDay(for:Date())
        let goal=PersonalGoal(title:"Чтение",targetMinutes:45)
        precondition(state.saveGoal(goal))
        let item = Pastime(id:"reading",category:"study",minutes:40,energy:1,resource:"none",name:"Чтение")
        var book = state.day
        book.activityPlans = []
        for (index,n) in [30,56,0,45,24,80,55,30,20,0,0,0,25,10].enumerated() where n > 0 {
            let date = Calendar.current.date(byAdding:.day,value:-index,to:today)!
            let plan = ActivityPlan(item:item,day:LocalDay.string(date),startMinute:nil,completedAt:date)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:item,start:date,end:date,goalID:goal.id,planID:plan.id,loggedMinutes:n))
        }
        book.history.append(DayEntry(item:item,start:today,end:today,loggedMinutes:20))
        let design=Pastime(id:"design",category:"work",minutes:45,energy:1,resource:"screen",name:"Дизайн")
        var usage=[ProUsageSpan]()
        for offset in [2,4,6] {
            let date=cal.date(byAdding:.day,value:-offset,to:today)!
            let begin=cal.date(bySettingHour:10,minute:0,second:0,of:date)!
            let finish=begin.addingTimeInterval(offset==4 ? 2100:3600)
            let plan=ActivityPlan(item:design,day:LocalDay.string(date),startMinute:600,completedAt:finish)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:design,start:begin,end:finish,planID:plan.id))
            if offset==6 {
                book.history.append(DayEntry(item:design,start:finish,end:finish,loggedMinutes:5))
            }
            if offset != 4 {
                let split=begin.addingTimeInterval(600)
                usage.append(.init(bundleID:"com.google.Chrome",start:begin,end:split))
                usage.append(.init(bundleID:"com.apple.TextEdit",start:split,end:finish))
            }
        }
        state.day = book
        try await render(state,output,"day")
        state.reportPeriod = .sevenDays
        try await render(state,output,"week")
        let week=ProWeeklyPeriod.range()!
        // Load synthetic historical goal snapshots and a completed focus
        // interval through the actual mock account transport.
        state.syncAccountNow()
        try await AccountSyncTests.wait{state.accountSyncStatus == .synced}
        let key="Bearer "+state.account.session!.token
        var rows=AccountSyncMock.rows[key] ?? [:]
        let previous=Calendar.current.date(byAdding:.day,value:-2,to:today)!
        let start=Calendar.current.date(bySettingHour:16,minute:0,second:0,of:previous)!
        let end=start.addingTimeInterval(30*60)
        let session=FocusSession(id:UUID().uuidString,startedAt:start,endedAt:end,focusSeconds:1800,status:"completed",localDay:LocalDay.string(previous),timeZoneID:Calendar.current.timeZone.identifier,goalID:goal.id,focusSpans:[.init(start:start,end:end)])
        let record=SyncRecord(kind:.session,id:session.id,payload:try SyncCodec.encode(session),revision:1)
        rows[record.key]=record
        for day in week.days {
            let dayKey=LocalDay.string(day)
            let snapshot=DailyGoalPlan(day:dayKey,goalID:goal.id,title:goal.title,targetSeconds:45*60,seconds:0)
            let record=SyncRecord(kind:.goalDay,id:dayKey+"."+goal.id,payload:try SyncCodec.encode(snapshot),revision:1)
            rows[record.key]=record
        }
        AccountSyncMock.rows[key]=rows
        state.syncAccountNow()
        try await AccountSyncTests.wait{state.sessions.contains{$0.id==session.id} && state.accountSyncStatus == .synced}
        tracker.setCategory(.distracting,for:"com.google.Chrome")
        try state.seedProUsageFixture(usage+[
            .init(bundleID:"com.google.Chrome",start:start,end:start.addingTimeInterval(7*60)),
            .init(bundleID:"com.apple.TextEdit",start:start.addingTimeInterval(7*60),end:end)
        ])
        state.selectReportRange(start:week.start,end:week.end)
        let detail=ProAnalytics.activityAllocation(dayBook:state.day,goals:state.goals,sessions:state.sessions,
                                                  endingAt:week.end,dayCount:7).week!
        let samples=state.proWeekSamples(detail.intervals)!
        let observed=ProWeekObservations(intervals:detail.intervals,usage:samples,categories:tracker.ledger.categories,excluded:[])
        precondition(observed.activities[design.id]?.marked==1200 && observed.total.marked==1620)
        precondition(observed.activities[item.id]==nil)
        try await render(state,output,"completed-week")
        precondition(state.day.history.count == book.history.count)
        precondition(state.proAttentionInsight(range:week)?.distractingSeconds==420)
        print("PASS completed-week native review with historical goal snapshots and observed distractions")
        // The same native Review entry point used by the app. A representative
        // snapshot in each subsection plus selection, compact/theme coverage.
        state.selectReportPeriod(.sevenDays)
        for (section,scenario) in [(ProgressSection.goals,"goal-detail"),(.focus,"focus-detail"),(.apps,"app-detail")] {
            state.progressSection=section
            try await render(state,output,scenario)
        }
        precondition(reviewTimeCeiling(0)==600)
        precondition(reviewTimeCeiling(44*60)==60*60)
        precondition(reviewTimeCeiling(121*60)==180*60)
        print("PASS goals, focus and apps native review rendering")
        state.progressSection = .analysis
        state.selectReportRange(start:week.start,end:week.end)
        state.language="en"
        try await render(state,output,"english-detail")
        state.language="ru"
        try await render(state,output,"revoke")
        precondition(!state.hasPro && state.proWeekSamples(detail.intervals)==nil)
        state.progressSection = .activities
        state.selectReportPeriod(.sevenDays)
        try await render(state,output,"free-week")
        state.reportPeriod = .thirtyDays
        try await render(state,output,"free-month")
        precondition(state.day.history.count == book.history.count)
        print("PASS Progress page, Free daily history, 30 days, Pro comparisons, empty and read-only rendering")
    }

    static func render(_ state:AppState,_ folder:URL,_ scenario:String) async throws {
        for dark in [false,true] {
            if dark && scenario=="revoke" {continue}
            let theme = dark ? "dark" : "light"
            let detailed=scenario.hasSuffix("-detail")
            let width:CGFloat = scenario == "completed-week" || detailed ? (dark ? 390:980) : (dark ? 390 : 620)
            let height:CGFloat = scenario == "completed-week" || detailed ? (dark ? 1000:1100) : 710
            let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:height),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            let palette = FocusPalette(phase:.focus,dark:dark)
            let view = NSHostingView(rootView:ScrollView {
                ReviewView(state:state,contentWidth:width-32).padding(16)
            }.frame(width:width,height:height).foregroundStyle(palette.ink).background(palette.background)
                .environment(\.colorScheme,dark ? .dark : .light))
            window.contentView = view
            window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(scenario=="completed-week" ? 1000:650))
            try capture(view,folder.appendingPathComponent(scenario+"-"+theme+".png"))
            if scenario == "completed-week" {
                var previous=try Data(contentsOf:folder.appendingPathComponent("completed-week-"+theme+".png"))
                func clickAndCheck(_ x:CGFloat,_ top:CGFloat,_ name:String) async throws {
                    PlanNavigationTests.click(window,at:NSPoint(x:x,y:height-top))
                    try await Task.sleep(for:.milliseconds(420))
                    let detail=folder.appendingPathComponent("completed-week-"+name+"-"+theme+".png")
                    try capture(view,detail)
                    let after=try Data(contentsOf:detail)
                    precondition(previous != after,"Expected native weekly drill-down: "+name+" "+theme)
                    previous=after
                }
                // Open the second activity, then select the sixth day. The
                // list is filtered and its first row is now that same activity.
                try await clickAndCheck(90,dark ? 640:590,"activity")
                try await clickAndCheck(width*0.75,dark ? 400:360,"selected")
                try await clickAndCheck(90,dark ? 640:590,"selected-activity")
                precondition(state.progressSection == .analysis && state.reportRange.dayKeys==ProWeeklyPeriod.range()!.dayKeys)
                let previousScreen=state.screen
                let expected=Calendar.current.date(byAdding:.day,value:5,to:state.reportRange.start)!
                // On compact Retina windows the trailing icon is inset by the scroll gutter.
                PlanNavigationTests.click(window,at:NSPoint(x:width-(dark ? 74:58),y:height-(dark ? 504:470)))
                try await PlanNavigationTests.wait {
                    state.screen == .planner && Calendar.current.isDate(state.plannerDate,inSameDayAs:expected)
                }
                state.screen=previousScreen
                print("PASS weekly activity, day, filtered activity and calendar date clicks "+theme)
            }
            if scenario=="revoke" && !dark {
                PlanMock.status = .free
                await state.refreshProEntitlement(force:true)
                try await PlanNavigationTests.wait{ !state.hasPro && state.progressSection == .activities }
                try await Task.sleep(for:.milliseconds(450))
                try capture(view,folder.appendingPathComponent("after-revocation.png"))
                print("PASS live entitlement revocation leaves the Pro review")
            }
            if scenario == "week" || scenario == "free-week" {
                PlanNavigationTests.click(window,at:NSPoint(x:width*0.53,y:height-329))
                try await Task.sleep(for:.milliseconds(350))
                let detail = folder.appendingPathComponent(scenario+"-selected-"+theme+".png")
                try capture(view,detail)
                let before = try Data(contentsOf:folder.appendingPathComponent(scenario+"-"+theme+".png"))
                let after = try Data(contentsOf:detail)
                precondition(before != after)
                if scenario=="week" && !dark {
                    // Click the actual "Итоги недели" action in the standard Review page.
                    PlanNavigationTests.click(window,at:NSPoint(x:width-100,y:height-147))
                    try await Task.sleep(for:.milliseconds(500))
                    precondition(state.reportRange.dayKeys==ProWeeklyPeriod.range()!.dayKeys)
                    state.selectReportPeriod(.sevenDays)
                    print("PASS native weekly review entry selects complete local days")
                }
            }
            window.orderOut(nil)
        }
    }

    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }

}
