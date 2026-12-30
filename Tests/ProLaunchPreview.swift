import AppKit
import SwiftUI

@main @MainActor struct ProLaunchPreview {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let output=root.appendingPathComponent(".build/pro-launch-previews")
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for folder in [output,temp] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        let suite="focuselle.launch-fixtures."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temp) }
        let bundle=Bundle(url:root.appendingPathComponent(".build/Focuselle.app"))!
        let user=AppState(defaults:defaults,storageURL:temp.appendingPathComponent("onboarding.sqlite"),resourceBundle:bundle,
                          accountConfiguration:nil,supabaseProject:nil)
        user.language="ru"
        // Same native setup controls, disposable defaults, never user records.
        var welcome=WelcomeDraft(day:user.day)
        welcome.step = .routine
        welcome.endMinutes=22*60+30
        for dark in [false,true] {
            for width in [940,360] {
                try await render(OnboardingView(state:user,draft:welcome),size:CGSize(width:width,height:620),dark:dark,
                                 to:output.appendingPathComponent("onboarding-routine-\(width)-\(dark ? "dark" : "light").png"))
            }
        }
        precondition(planMinute("22:30")==1350 && planMinute("905")==545 && planMinute("25:10")==nil)
        welcome.step = .preview
        welcome.goal=PersonalGoal(title:"Английский",targetMinutes:30)
        if let item=user.pastimes.first {welcome.habits=[item.id];welcome.planned=[item.id];welcome.linked=[item.id]}
        for dark in [false,true] {
            try await render(OnboardingView(state:user,draft:welcome),size:CGSize(width:940,height:620),dark:dark,
                             to:output.appendingPathComponent("onboarding-ready-\(dark ? "dark" : "light").png"))
        }
        precondition(user.finishOnboarding(welcome))
        precondition(!user.showsOnboarding && user.day.configured)
        precondition(user.goals.contains { $0.title == "Английский" })

        let mock=SupabaseAuthMock.project
        let syncSuite=suite+".pro"
        let proDefaults=UserDefaults(suiteName:syncSuite)!
        defer { proDefaults.removePersistentDomain(forName:syncSuite) }
        let state=AppState(defaults:proDefaults,storageURL:temp.appendingPathComponent("pro.sqlite"),resourceBundle:bundle,
                           accountConfiguration:nil,supabaseProject:mock,
                           cloudClient:SupabaseAuthClient(project:mock,protocolClasses:[SupabaseAuthMock.self]),
                           accountSessionStore:MemoryAccountSessionStore(),
                           accountSyncClient:AccountSyncClient(project:mock,protocolClasses:[AccountSyncMock.self]),
                           proEntitlementClient:ProEntitlementClient(project:mock,protocolClasses:[PlanMock.self]))
        state.closeOnboarding();state.language="ru"
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait { state.proVerified }
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        let project=PersonalGoal(title:"Личный проект",targetMinutes:60)
        let english=PersonalGoal(title:"Английский",targetMinutes:30)
        precondition(state.saveGoal(project) && state.saveGoal(english))
        let work=Pastime(id:"launch_work",category:"work",minutes:60,energy:1,resource:"screen",name:"Работа над проектом")
        let study=Pastime(id:"launch_english",category:"study",minutes:30,energy:1,resource:"none",name:"Английский")
        let meeting=Pastime(id:"launch_meeting",category:"work",minutes:45,energy:1,resource:"screen",name:"Встреча")
        state.day.own=[work,study,meeting]
        state.day.goalAssignments=[work.id:project.id,study.id:english.id]
        let cal=Calendar.current
        let today=cal.startOfDay(for:Date())
        func date(_ offset:Int,_ h:Int,_ m:Int=0)->Date {
            cal.date(bySettingHour:h,minute:m,second:0,of:cal.date(byAdding:.day,value:offset,to:today)!)!
        }
        let actualWork=[35,60,45,65,50,70,30]
        let actualStudy=[20,25,30,15,30,20,15]
        var plans:[ActivityPlan]=[],history:[DayEntry]=[]
        for (i,offset) in (-6...0).enumerated() {
            for (item,h,goal,mins) in [(work,9,project,actualWork[i]),(study,17,english,actualStudy[i])] {
                let start=date(offset,h),end=start.addingTimeInterval(Double(mins*60))
                // The current day may be partial. Do not invent future recorded time.
                if end>Date() {continue}
                let p=ActivityPlan(item:item,day:LocalDay.string(start),startMinute:h*60,completedAt:end)
                plans.append(p)
                history.append(DayEntry(item:item,start:start,end:end,goalID:goal.id,planID:p.id))
            }
        }
        let tomorrow=date(1,0)
        plans.append(ActivityPlan(item:meeting,day:LocalDay.string(tomorrow),startMinute:10*60))
        state.day.activityPlans=plans
        state.day.history=history
        state.day.dayEndMinutes=22*60+30
        state.updateProGoalPreference(ProGoalPreference(id:project.id,priority:3,deadlineDay:LocalDay.string(tomorrow)))
        state.openPlanner(); state.plannerDate=tomorrow
        let report=ProAnalytics.report(dayBook:state.day,goals:state.goals,sessions:state.sessions)
        precondition(report.current.activeDays>=6 && report.current.actualMinutes>200)
        for page in [ProPage.plan,.report] {
            state.openPro(page)
            for dark in [false,true] {
                let palette=FocusPalette(phase:.focus,dark:dark)
                try await render(ProHubView(state:state,palette:palette,entry:page),size:CGSize(width:740,height:900),dark:dark,
                                 to:output.appendingPathComponent("showcase-\(page.rawValue)-\(dark ? "dark" : "light").png"))
            }
            state.proSheet=nil
        }
        print("PASS onboarding routine validation and completion, multi-day Pro history and actual SwiftUI renders")
    }
    static func render<V:View>(_ content:V,size:CGSize,dark:Bool,to:URL) async throws {
        let host=NSHostingView(rootView:content.environment(\.colorScheme,dark ? .dark : .light).frame(width:size.width,height:size.height))
        let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
        window.contentView=host
        window.setFrameOrigin(NSPoint(x:-10000,y:-10000));host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(280))
        guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:to)
        window.orderOut(nil)
    }
}
