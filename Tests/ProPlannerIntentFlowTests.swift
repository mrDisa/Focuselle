import AppKit
import SwiftUI

@main @MainActor struct ProPlannerIntentFlowTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let output=root.appendingPathComponent(".build/planner-intent")
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories:true)
        let suite="focuselle.intent-fixture."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temp) }
        let project=SupabaseAuthMock.project
        let state=AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]))
        state.closeOnboarding();state.language="ru";PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait { state.proVerified }
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        let cal=Calendar.current
        let today=cal.startOfDay(for:Date())
        func date(_ h:Int,_ m:Int=0)->Date { cal.date(bySettingHour:h,minute:m,second:0,of:today)! }
        let key=LocalDay.string(today)
        let goal=PersonalGoal(title:"Монтаж",targetMinutes:60)
        precondition(state.saveGoal(goal))
        let edit=Pastime(id:"fixture-edit",category:"work",minutes:25,energy:1,resource:"screen",name:"Экспорт ролика")
        let revise=Pastime(id:"fixture-revise",category:"work",minutes:20,energy:1,resource:"screen",name:"Правки от клиента")
        let meeting=Pastime(id:"fixture-meeting",category:"work",minutes:40,energy:1,resource:"none",name:"Встреча")
        state.day.own=[edit,revise,meeting]
        state.day.goalAssignments=[edit.id:goal.id,revise.id:goal.id]
        state.day.dayEndMinutes=18*60
        let done=ActivityPlan(item:edit,day:key,startMinute:540,completedAt:date(10))
        let missed=ActivityPlan(item:revise,day:key,startMinute:600)
        let flex=ActivityPlan(item:edit,day:key)
        let fixed=ActivityPlan(item:meeting,day:key,startMinute:740)
        state.day.activityPlans=[done,missed,flex,fixed]
        state.day.history=[DayEntry(item:edit,start:date(9),end:date(10),goalID:goal.id,planID:done.id)]
        let now=date(12)
        let initial=try state.buildProPlan(date:today,budget:70,energy:nil,adaptive:true,now:now)
        precondition(initial.input.goals?.first?.completedMinutes == 60)
        precondition(initial.proposal.goalProgress.first?.targetTodayMinutes == 0)
        precondition(!initial.proposal.blocks.contains{$0.candidateID=="0-plan-"+missed.id})
        precondition(initial.proposal.blocks.contains{$0.candidateID=="0-plan-"+flex.id})
        let limited=try state.buildProPlan(date:today,budget:20,energy:nil,adaptive:true,moveIDs:[missed.id],now:now)
        precondition(limited.proposal.blocks.first?.candidateID=="0-plan-"+missed.id)
        precondition(limited.proposal.blocks.first?.reasons.contains("selected-reschedule")==true)
        precondition(limited.proposal.deferred.contains{ $0.candidateID=="0-plan-"+flex.id && $0.reason=="no-time" })
        try state.applyProPlan(limited,now:now)
        precondition(state.day.plans(on:today).contains(fixed) && state.day.plans(on:today).contains(done))
        precondition(state.day.plans(on:today).contains(flex))
        precondition(state.day.plans(on:today).first{$0.id==missed.id}?.startMinute==720)
        do {try state.applyProPlan(initial,now:now);preconditionFailure("Accepted stale proposal")}catch ProWorkspaceFailure.stale {}
        // Future overloaded schedule: the UI should show exact deferred work.
        let tomorrow=cal.date(byAdding:.day,value:1,to:today)!
        let tom=LocalDay.string(tomorrow)
        var big=edit;big.minutes=85;big.name="Подготовить чистовой монтаж"
        var second=revise;second.minutes=65;second.name="Правки и экспорт"
        state.day.activityPlans!.append(contentsOf:[ActivityPlan(item:big,day:tom),ActivityPlan(item:second,day:tom),ActivityPlan(item:meeting,day:tom,startMinute:540)])
        // Three real recorded starts seed the future-day preview fixture.
        for offset in 1...3 {
            let previous=cal.date(byAdding:.day,value:-offset,to:today)!
            let start=cal.date(bySettingHour:9,minute:0,second:0,of:previous)!
            state.day.history.append(DayEntry(item:meeting,start:start,end:start.addingTimeInterval(20*60)))
        }
        // The native panel defaults to all genuinely free windows. Make
        // this fixture itself overloaded so both the model assertion and the
        // rendered default UI show deferred work, not an artificial budget.
        state.day.dayEndMinutes=690
        let future=try state.buildProPlan(date:tomorrow,budget:nil,energy:nil,adaptive:false)
        precondition(future.proposal.blocks.contains{$0.kind=="activity"} && future.proposal.deferred.contains{$0.reason=="no-time"})
        state.plannerDate=tomorrow;state.openPro(.plan)
        precondition(state.updateProGoalPreference(.init(id:goal.id,priority:3,deadlineDay:LocalDay.string(tomorrow))))
        for dark in [false,true] {
            let size=CGSize(width:740,height:900)
            let palette=FocusPalette(phase:.focus,dark:dark)
            let host=NSHostingView(rootView:ProHubView(state:state,palette:palette,entry:.plan)
                .environment(\.colorScheme,dark ? .dark : .light).frame(width:size.width,height:size.height))
            let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
            window.contentView=host
            window.setFrameOrigin(NSPoint(x:-10000,y:-10000));host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(350))
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("overload-\(dark ? "dark":"light").png"))
            window.orderOut(nil)
            // Render the actual expanded settings under the real system appearance.
            let expandedSize=CGSize(width:560,height:880)
            let expandedHost=NSHostingView(rootView:ProHubView(state:state,palette:palette,entry:.plan,expandPlannerControls:true)
                .environment(\.colorScheme,dark ? .dark : .light).frame(width:expandedSize.width,height:expandedSize.height))
            let expandedWindow=NSWindow(contentRect:CGRect(origin:.zero,size:expandedSize),styleMask:[.borderless],backing:.buffered,defer:false)
            expandedWindow.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
            expandedWindow.contentView=expandedHost
            expandedWindow.setFrameOrigin(NSPoint(x:-10000,y:-10000))
            expandedHost.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(350))
            guard let expandedImage=expandedHost.bitmapImageRepForCachingDisplay(in:expandedHost.bounds) else {throw CocoaError(.fileWriteUnknown)}
            expandedHost.cacheDisplay(in:expandedHost.bounds,to:expandedImage)
            try expandedImage.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("parameters-\(dark ? "dark":"light").png"))
            var blue=0
            for y in stride(from:0,to:expandedImage.pixelsHigh,by:4) {
                for x in stride(from:0,to:expandedImage.pixelsWide,by:4) {
                    if let rgb=expandedImage.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB),
                       rgb.blueComponent>0.5 && rgb.blueComponent-rgb.redComponent>0.18 &&
                       rgb.blueComponent-rgb.greenComponent>0.12 {blue+=1}
                }
            }
            precondition(blue<8,"System blue leaked into expanded Pro settings: \(blue)")
            expandedWindow.orderOut(nil)
        }
        // A user sees a real daily proposal without opening the Pro panel.
        state.proSheet=nil
        state.screen = .home
        var daily=state.day
        daily.dayEndMinutes=18*60
        let habit=Pastime(id:"fixture-daily-habit",category:"learn",minutes:20,energy:0,resource:"paper",name:"Чтение")
        daily.own.append(habit);daily.setHabit(habit.id,enabled:true)
        precondition(state.commitCalendarEdit(daily,workspace:state.proWorkspaceGeneration))
        let before=state.day.plans(on:today)
        let dailyDraft=try state.buildProPlan(date:today,budget:nil,energy:nil,adaptive:false,now:now)
        precondition(dailyDraft.proposal.blocks.contains{$0.candidateID=="0-habit-"+habit.id})
        for dark in [false,true] {
            let palette=FocusPalette(phase:.focus,dark:dark)
            let size=CGSize(width:520,height:340)
            let view=ProDailyAssistant(state:state,palette:palette,now:now).padding(16).background(palette.background)
            let host=NSHostingView(rootView:view.environment(\.colorScheme,dark ? .dark : .light).frame(width:size.width,height:size.height))
            let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
            window.contentView=host
            window.setFrameOrigin(NSPoint(x:-10000,y:-10000))
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(500))
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("daily-assistant-\(dark ? "dark":"light").png"))
            precondition(state.day.plans(on:today)==before,"Daily proposal must not write calendar")
            window.orderOut(nil)
        }
        print("PASS native intent: goal already met, explicit unmarked transfer and flexible activities, overload, deferred work retained, fixed appointments preserved, stale plan rejected, SwiftUI rendered")
    }
}
