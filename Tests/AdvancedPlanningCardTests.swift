import AppKit
import SwiftUI

@main @MainActor struct AdvancedPlanningCardTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = root.appendingPathComponent(".build/advanced-previews")
        for folder in [temp,output] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        let suite = "focuselle.progress." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:temp) }
        defaults.set(false,forKey:"soundEnabled")
        let tracker = ActivityTracker(defaults:defaults, url:temp.appendingPathComponent("tracking.json"),
            source:{ ActivitySample(date:Date(), uptime:1,status:"active",bundleID:nil) },
            systemEvents:false, categoryType:{ _ in nil })
        let project = SupabaseAuthMock.project
        let state = AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Advanced.bundle"))!,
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
        state.progressSection = .activities
        let goal = PersonalGoal(title:"Английский",period:.week,targetMinutes:180)
        precondition(state.saveGoal(goal))
        let item = Pastime(id:"fixture-read",category:"study",minutes:30,energy:1,resource:"none",name:"Чтение")
        var book = state.day
        book.activityPlans = []
        book.own = [item]
        let today = Calendar.current.startOfDay(for:Date())
        for (i,n) in [45,42,50,43,41,46].enumerated() {
            let date = Calendar.current.date(byAdding:.day,value:-(i%3+1+7*(i/3)),to:today)!
            let plan = ActivityPlan(item:item,day:LocalDay.string(date),startMinute:nil,completedAt:date)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:item,start:date,end:date,goalID:goal.id,planID:plan.id,loggedMinutes:n))
        }
        try await render(state,output,"empty",false)
        precondition(state.commitCalendarEdit(book,workspace:state.proWorkspaceGeneration))
        state.syncAccountNow()
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        // Account sync may canonicalize storage ordering; compare records,
        // not arbitrary array order.
        let baselinePlans=state.day.activityPlans?.sorted{$0.id<$1.id}
        let baselineHistory=try SyncCodec.encode(state.day.history.sorted{$0.id<$1.id})
        for dark in [false,true] {
            state.proSheet = nil
            state.screen = .activity
            try await render(state,output,dark ? "dark" : "light",dark)
            let history=try SyncCodec.encode(state.day.history.sorted{$0.id<$1.id})
            precondition(state.screen == .planner && state.proSheet == nil && state.day.activityPlans?.sorted{$0.id<$1.id} == baselinePlans && history==baselineHistory,
                "Routing must not edit persisted records")
        }
        state.screen = .activity
        state.progressSection = .activities
        state.selectReportPeriod(.sevenDays)
        try await renderProgress(state,output)
        // The export uses the exact selected report and protects spreadsheet
        // formulas in names; it never includes raw app identifiers or account IDs.
        let range=state.reportRange
        let report=ProAnalytics.report(dayBook:state.day,goals:state.goals,sessions:state.sessions,
            endingAt:range.end,dayCount:range.count,calendar:range.calendar)
        let allocation=ProAnalytics.activityAllocation(dayBook:state.day,goals:state.goals,sessions:state.sessions,
            endingAt:range.end,dayCount:range.count,calendar:range.calendar)
        let snapshot=ProgressInsight(report:report,pending:[:],allocation:allocation)
        let exported=ProPeriodCSV.make(insight:snapshot,byGoal:false,russian:true){_ in "=1+1"}
        precondition(exported.prefix(3)==Data([0xEF,0xBB,0xBF]))
        let exportedText=String(decoding:exported,as:UTF8.self)
        precondition(exportedText.contains("'=1+1") && exportedText.contains("Учтено, мин")
            && exportedText.contains(report.startDay) && !exportedText.contains("focuselle-test@example.invalid"))
        let goalsCSV=ProPeriodCSV.make(insight:snapshot,byGoal:true,russian:true){_ in "unused"}
        let goalsText=String(decoding:goalsCSV,as:UTF8.self)
        precondition(goalsText.contains("Английский") && goalsText.contains("не складывать с занятиями")
            && !goalsText.contains("unused"))
        try exported.write(to:output.appendingPathComponent("export-fixture.csv"),options:.atomic)
        print("PASS local allocation CSV: UTF-8, range, formula-safe names, separate goal rows")
        try await renderContext(state,output,goal:goal,item:item)
        let estimate=AdvancedPlanningInsights.make(book:state.day,sessions:state.sessions,goals:state.goals,
            activity:state.goalActivity,now:Date()).estimate!
        let expected=state.durationCandidate(for:estimate)!
        let scope=state.proWorkspaceGeneration
        precondition(!state.acceptDurationEstimate(estimate,expected:expected,workspace:UUID()))
        precondition(state.acceptDurationEstimate(estimate,expected:expected,workspace:scope))
        precondition(state.day.own.first?.minutes==estimate.suggested)
        let adoptedHistory=try SyncCodec.encode(state.day.history.sorted{$0.id<$1.id})
        precondition(state.day.activityPlans?.sorted{$0.id<$1.id}==baselinePlans && adoptedHistory==baselineHistory)
        precondition(!state.acceptDurationEstimate(estimate,expected:expected,workspace:scope))
        PlanMock.status = .free
        await state.refreshProEntitlement(force:true)
        precondition(!state.hasPro && !state.acceptDurationEstimate(estimate,expected:expected,workspace:scope))
        print("PASS AppKit card, empty, light, dark, smart plan click, exact future shelf duration adoption, unchanged calendar, Free gate")
    }

    static func renderContext(_ state:AppState,_ output:URL,goal:PersonalGoal,item:Pastime) async throws {
        for dark in [false,true] {
            let palette=FocusPalette(phase:.focus,dark:dark)
            let size=CGSize(width:400,height:310)
            let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
            let host=NSHostingView(rootView:VStack(alignment:.leading,spacing:18) {
                ProGoalPlanningControl(state:state,palette:palette,goal:goal)
                ShelfDurationInsight(state:state,palette:palette,item:item)
                Spacer()
            }.padding(16).frame(width:size.width,height:size.height).background(palette.background)
                .environment(\.colorScheme,dark ? .dark:.light))
            window.contentView=host;window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(750))
            try capture(host,output.appendingPathComponent("context-"+(dark ? "dark":"light")+".png"))
            if !dark {
                PlanNavigationTests.click(window,at:NSPoint(x:80,y:310-153))
                try await Task.sleep(for:.milliseconds(500))
                precondition(state.day.own.first?.minutes == 45,"Shelf recommendation must be visible and clickable")
                var reset=state.day
                reset.own[0].minutes=item.minutes
                precondition(state.commitCalendarEdit(reset,workspace:state.proWorkspaceGeneration))
            }
            precondition(window.attachedSheet==nil)
            window.orderOut(nil)
        }
        let before=state.day.proGoalPreferences?.first{$0.id==goal.id} ?? .init(id:goal.id)
        var new=before;new.priority=3;new.deadlineDay=LocalDay.string(Date())
        let owner=state.proWorkspaceGeneration
        precondition(!state.updateProGoalPreference(new,workspace:UUID(),expected:before))
        precondition(state.updateProGoalPreference(new,workspace:owner,expected:before))
        precondition(!state.updateProGoalPreference(before,workspace:owner,expected:before))
        precondition(state.updateProGoalPreference(before,workspace:owner,expected:new))
    }

    static func renderProgress(_ state:AppState,_ folder:URL) async throws {
        for dark in [false,true] {
            let size=CGSize(width:1020,height:840)
            let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
            let view=NSHostingView(rootView:WorkspaceView(state:state)
                .environment(\.colorScheme,dark ? .dark : .light).frame(width:size.width,height:size.height))
            window.contentView=view
            window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(750))
            try capture(view,folder.appendingPathComponent("integrated-"+(dark ? "dark" : "light")+".png"))
            precondition(window.attachedSheet==nil)
            window.orderOut(nil)
        }
    }

    static func render(_ state:AppState,_ folder:URL,_ scenario:String,_ dark:Bool) async throws {
        let width:CGFloat = dark ? 340 : 480
        let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:540),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        let palette = FocusPalette(phase:.focus,dark:dark)
        let host = NSHostingView(rootView:AdvancedPlanningInsightsCard(state:state,palette:palette)
            .padding(12).frame(width:width).background(palette.background)
            .environment(\.colorScheme,dark ? .dark : .light))
        window.contentView = host
        window.orderFront(nil)
        try await Task.sleep(for:.milliseconds(650))
        let height = ceil(host.fittingSize.height)
        window.setContentSize(NSSize(width:width,height:height))
        try await Task.sleep(for:.milliseconds(200))
        try capture(host,folder.appendingPathComponent("advanced-"+scenario+".png"))
        if scenario != "empty" {
            // The CTA is the last control, with 18pt card padding and 12pt
            // outer padding. Use the actual window coordinate and give the
            // newly contextual route time to publish.
            PlanNavigationTests.click(window,at:NSPoint(x:width/2,y:46))
            try await Task.sleep(for:.milliseconds(400))
            if state.screen != .planner {
                PlanNavigationTests.click(window,at:NSPoint(x:width/2,y:60))
                try await Task.sleep(for:.milliseconds(300))
            }
        }
        window.orderOut(nil)
    }

    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }

}
