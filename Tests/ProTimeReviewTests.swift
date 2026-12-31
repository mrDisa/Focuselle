
import AppKit
import SwiftUI

@main @MainActor struct ProTimeReviewTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output=root.appendingPathComponent(".build/time-review")
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let suite="focuselle.time-review."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temp)}
        let now=Date(),cal=Calendar.current
        let today=cal.startOfDay(for:now),day=cal.date(byAdding:.day,value:-1,to:today)!
        func at(_ h:Int,_ m:Int=0)->Date{cal.date(bySettingHour:h,minute:m,second:0,of:day)!}
        let premiere="com.Adobe.PremierePro",chrome="com.google.Chrome"
        let goal=PersonalGoal(title:"Видеомонтаж",targetMinutes:90,applicationIDs:[premiere])
        let english=PersonalGoal(title:"Английский",targetMinutes:45)
        let raw:[ProUsageSpan]=[
            .init(bundleID:premiere,start:at(9),end:at(10)),
            .init(bundleID:chrome,start:at(9,45),end:at(10,30)),
            .init(bundleID:premiere,start:at(11),end:at(11,30))
        ]
        let item=Pastime(id:"test-activity",category:"work",minutes:15,energy:1,resource:"screen",name:"Монтаж")
        var book=DayBook()
        book.history=[DayEntry(item:item,start:at(9,15),end:at(9,30),goalID:goal.id)]
        var sessions=[FocusSession]()
        sessions.append(.init(id:"test-explicit-session",startedAt:at(11),endedAt:at(11,10),focusSeconds:600,status:"completed",localDay:LocalDay.string(day),timeZoneID:cal.timeZone.identifier,goalID:english.id,focusSpans:[.init(start:at(11),end:at(11,10))]))
        let automatic=[GoalActivitySegment(goalID:goal.id,bundleID:premiere,start:at(9,30),end:at(9,45))]
        let model=ProTimeReview.make(day:day,now:now,usage:raw,book:book,sessions:sessions,automatic:automatic,goals:[goal,english])
        precondition(model.capturedSeconds==7200 && model.accountedSeconds==2400)
        precondition(model.groups.first(where:{$0.id==premiere})?.seconds==3000)
        precondition(model.groups.first(where:{$0.id==chrome})?.seconds==1800)
        precondition(!model.hasUntimedRecords)
        var manual=book;manual.history.append(DayEntry(item:item,start:at(12),end:at(12),loggedMinutes:10))
        precondition(ProTimeReview.make(day:day,now:now,usage:raw,book:manual,sessions:sessions,automatic:automatic,goals:[goal]).hasUntimedRecords)
        precondition(ProTimeReview.make(day:day,now:now,usage:raw,book:book,sessions:sessions,automatic:automatic,goals:[goal],excluded:[premiere]).groups.allSatisfy{$0.id != premiere})
        print("PASS exact intervals, no double credit across app overlap, automatic goals, explicit timer and recorded history, unplaced warning")
        let attentionSession=FocusSession(id:"attention-fixture",startedAt:at(9),endedAt:at(10,30),focusSeconds:5400,status:"completed",localDay:LocalDay.string(day),timeZoneID:cal.timeZone.identifier,focusSpans:[.init(start:at(9),end:at(10,30))])
        let period=DateInterval(start:at(8),end:at(12))
        let attention=ProAttentionInsight.make(range:period,usage:raw,sessions:[attentionSession],categories:[chrome:.distracting])
        precondition(attention.focusSeconds==5400 && attention.observedSeconds==4500 && attention.distractingSeconds==1800)
        precondition(ProAttentionInsight.make(range:period,usage:raw,sessions:[attentionSession],categories:[:]).distractingSeconds==0)
        precondition(ProAttentionInsight.make(range:period,usage:raw,sessions:[attentionSession],categories:[chrome:.distracting],excluded:[chrome]).distractingSeconds==0)
        var allocationBook=book
        allocationBook.activityPlans=[ActivityPlan(item:item,day:LocalDay.string(day),startMinute:9*60)]
        let allocation=ProAnalytics.activityAllocation(dayBook:allocationBook,goals:[goal,english],sessions:sessions,endingAt:day,dayCount:1,currentDate:now)
        precondition(allocation.totalMinutes==25 && allocation.rows.first(where:{$0.id==item.id})?.actualMinutes==15 && allocation.rows.first(where:{$0.id==item.id})?.plannedMinutes==15)
        print("PASS real activity allocation, planned vs recorded, explicit labels, unknown and conflicting foreground coverage")

        let database=try FocusStore(url:temp.appendingPathComponent("raw.sqlite"))
        try database.appendProUsage([.init(bundleID:premiere,start:at(8),end:at(8,1)),.init(bundleID:premiere,start:at(8,1),end:at(8,2)),.init(bundleID:chrome,start:at(8,1),end:at(8,3))],now:now)
        let merged=try database.proUsage(on:day,now:now)
        precondition(merged.count==1 && merged[0].duration==120)
        try database.deleteProUsage(bundleID:premiere)
        let removed=try database.proUsage(on:day,now:now)
        precondition(removed.isEmpty)
        let tracker=ActivityTracker(defaults:defaults,url:temp.appendingPathComponent("apps.json"),
            source:{ActivitySample(date:Date(),uptime:ProcessInfo.processInfo.systemUptime,status:"active",bundleID:"dev.focuselle.fixture.Sample")},
            systemEvents:false,categoryType:{_ in nil})
        defer{tracker.shutdown()}
        let project=SupabaseAuthMock.project
        let state=AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),activityTracker:tracker)
        state.closeOnboarding();state.language="ru"
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait{state.proVerified}
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait{state.accountSyncStatus == .synced}
        precondition(state.hasPro && !state.proUsageCaptureEnabled && !state.setProUsageCapture(true))
        precondition(state.saveGoal(goal) && state.saveGoal(english))
        precondition(state.commitCalendarEdit(book,workspace:state.proWorkspaceGeneration))
        // The real review screen defaults to today; use a time window ending
        // before now. All records are synthetic, tracker remains disabled.
        let start=now.addingTimeInterval(-3600)
        let todayRaw=[ProUsageSpan(bundleID:premiere,start:start,end:start.addingTimeInterval(1800)),
            .init(bundleID:chrome,start:start.addingTimeInterval(1800),end:start.addingTimeInterval(2700))]
        try state.seedProUsageFixture(todayRaw,now:now)
        let current=state.proTimeReview(on:now,now:now)!
        let group=current.groups.first{$0.id==premiere}!
        precondition(group.seconds==1800 && group.suggestedGoalID==goal.id)
        let scope=state.proWorkspaceGeneration
        precondition(!state.acceptProUsage(group,date:now,goalID:goal.id,workspace:UUID(),confirmedUntimed:true,now:now))
        state.screen = .activity;state.progressSection = .apps;state.selectReportPeriod(.today)
        try await testDistractions(state,tracker:tracker,chrome:chrome,output:output)
        try await render(state,output)
        precondition(!state.acceptProUsage(group,date:now,goalID:goal.id,workspace:scope,confirmedUntimed:true,now:now))
        let entry=state.day.history.first{$0.item.id=="pro-reviewed-"+goal.id}!
        precondition(entry.goalID==goal.id && abs(entry.start.timeIntervalSince(start))<0.001 && abs(entry.duration-1800)<0.001 && entry.loggedMinutes==nil)

        let payload=try SyncCodec.encode(entry)
        precondition(!payload.contains(premiere) && !payload.contains(chrome),"Raw app identity must not sync")
        precondition(state.proTimeReview(on:now,now:now)?.groups.first{$0.id==premiere}==nil)
        precondition(state.rememberProUsageRule(bundleID:chrome,goalID:english.id,workspace:scope))
        precondition(!state.rememberProUsageRule(bundleID:chrome,goalID:goal.id,workspace:scope))
        let creditedHistory=try SyncCodec.encode(state.day.history)
        precondition(!state.removeProUsageRule(bundleID:chrome,goalID:english.id,workspace:UUID()))
        precondition(!state.removeProUsageRule(bundleID:chrome,goalID:goal.id,workspace:scope))
        precondition(state.removeProUsageRule(bundleID:chrome,goalID:english.id,workspace:scope))
        precondition(!state.goals.first(where:{$0.id==english.id})!.applicationIDs.contains(chrome))
        let afterUnlink=try SyncCodec.encode(state.day.history)
        precondition(afterUnlink==creditedHistory)
        precondition(state.rememberProUsageRule(bundleID:chrome,goalID:english.id,workspace:scope))
        try await renderRules(state,output)
        print("PASS automatic goal link removal checks ownership and keeps history")
        tracker.setTrackingEnabled(true)
        precondition(state.setProUsageCapture(true) && state.proUsageRecording)
        let beforeCapture=state.proTimeReview(on:Date())!.capturedSeconds
        tracker.refresh(reminders:false)
        try await Task.sleep(for:.milliseconds(500))
        tracker.refresh(reminders:false)
        let afterCapture=state.proTimeReview(on:Date())!.capturedSeconds
        precondition(afterCapture>beforeCapture,"Live fake samples must reach the Pro ledger only after consent")
        precondition(state.setProUsageCapture(false))
        let paused=state.proTimeReview(on:Date())!.capturedSeconds
        tracker.refresh(reminders:false)
        try await Task.sleep(for:.milliseconds(300))
        tracker.refresh(reminders:false)
        precondition(state.proTimeReview(on:Date())!.capturedSeconds==paused)
        tracker.pause()
        state.syncAccountNow()
        try await PlanNavigationTests.wait{state.accountSyncStatus == .synced}
        state.disableAccountSync()
        precondition(state.proTimeReview(on:now)==nil && !state.proUsageCaptureEnabled)
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait{state.accountSyncStatus == .synced}
        precondition(state.proTimeReview(on:now)?.groups.first{$0.id==chrome} != nil)
        PlanMock.status = .free
        await state.refreshProEntitlement(force:true)
        precondition(!state.hasPro && state.proTimeReview(on:now)==nil && !state.setProUsageCapture(true))
        precondition(!state.enableMarkedDistractionProtection(apps:[chrome],mode:.study,workspace:state.proWorkspaceGeneration))
        print("PASS actual native review, confirmed exact record, no duplicate, rule ownership, account isolation, Free gate")
    }

    static func testDistractions(_ state:AppState,tracker:ActivityTracker,chrome:String,output:URL) async throws {
        let size=CGSize(width:510,height:660)
        let palette=FocusPalette(phase:.focus,dark:true,style:state.visualStyle)
        let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua)
        let host=NSHostingView(rootView:DistractionSetupSheet(state:state,tracker:tracker,palette:palette,fixtureApps:[chrome])
            .environment(\.colorScheme,.dark).frame(width:size.width,height:size.height))
        window.contentView=host;window.orderFront(nil)
        try await Task.sleep(for:.milliseconds(650))
        host.layoutSubtreeIfNeeded()
        func capture(_ name:String)throws {
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name))
        }
        try capture("distractions-before.png")
        PlanNavigationTests.click(window,at:NSPoint(x:245,y:450))
        try await Task.sleep(for:.milliseconds(500))
        precondition(tracker.ledger.categories[chrome] == .distracting,"Visible checkbox must mark the chosen app")
        precondition(!tracker.enabled && tracker.proProtectionSettings?.study.applications.contains(chrome) != true,"Classification never enables tracking or blocks apps")
        let scope=state.proWorkspaceGeneration
        precondition(!state.enableMarkedDistractionProtection(apps:[chrome],mode:.study,workspace:UUID()))
        precondition(!state.enableMarkedDistractionProtection(apps:["com.example.Unmarked"],mode:.study,workspace:scope))
        precondition(state.enableMarkedDistractionProtection(apps:[chrome],mode:.study,workspace:scope))
        let settings=tracker.proProtectionSettings!
        precondition(settings.study.enabled && settings.study.applications.contains(chrome) && !settings.study.isStrict && settings.timerMode == .study && !tracker.enabled)
        try await Task.sleep(for:.milliseconds(350))
        host.layoutSubtreeIfNeeded()
        try capture("distractions-after.png")
        tracker.setCategory(.unknown,for:chrome)
        window.orderOut(nil)
        print("PASS native distraction row, explicit classification, account-gated protection without tracking or strict activation")
    }

    static func renderRules(_ state:AppState,_ output:URL) async throws {
        for dark in [false,true] {
            let size=CGSize(width:440,height:460)
            let palette=FocusPalette(phase:.focus,dark:dark,style:state.visualStyle)
            let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
            let host=NSHostingView(rootView:ProUsageRulesPanel(state:state,palette:palette)
                .environment(\.colorScheme,dark ? .dark:.light).frame(width:size.width,height:size.height)
                .background(palette.panel))
            window.contentView=host;window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(450))
            host.layoutSubtreeIfNeeded()
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("auto-rules-"+(dark ? "dark":"light")+".png"))
            window.orderOut(nil)
        }
    }

    static func render(_ state:AppState,_ output:URL) async throws {
        for dark in [false,true] {
            let size=CGSize(width:1020,height:940)
            let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
            let host=NSHostingView(rootView:WorkspaceView(state:state).environment(\.colorScheme,dark ? .dark:.light)
                .frame(width:size.width,height:size.height))
            window.contentView=host;window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(650))
            host.layoutSubtreeIfNeeded()
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("review-"+(dark ? "dark":"light")+".png"))
            if !dark, let review=state.proTimeReview(on:Date()),let span=review.timeline.first {
                let selected=span.start.addingTimeInterval(span.duration/2)
                let end=Calendar.current.date(byAdding:.day,value:1,to:review.day)!
                let fraction=selected.timeIntervalSince(review.day)/end.timeIntervalSince(review.day)
                let historyCount=state.day.history.count
                PlanNavigationTests.click(window,at:NSPoint(x:104+868*fraction,y:333))
                try await Task.sleep(for:.milliseconds(500))
                host.layoutSubtreeIfNeeded()
                guard let detail=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
                host.cacheDisplay(in:host.bounds,to:detail)
                let rendered=detail.representation(using:.png,properties:[:])!
                try rendered.write(to:output.appendingPathComponent("timeline-selected.png"))
                precondition(rendered != image.representation(using:.png,properties:[:])! && state.day.history.count==historyCount,"Selecting an app interval is read-only and shows details")
                print("PASS selected timeline instant without recording or changing data")
            }
            if dark {
                PlanNavigationTests.click(window,at:NSPoint(x:904,y:111))
                try await Task.sleep(for:.milliseconds(500))
                precondition(state.day.history.contains{$0.item.id.hasPrefix("pro-reviewed-")},"Native log button must create a regular history entry")
                host.layoutSubtreeIfNeeded()
                guard let after=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
                host.cacheDisplay(in:host.bounds,to:after)
                try after.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("review-after.png"))
            }
            window.orderOut(nil)
        }
    }
}
