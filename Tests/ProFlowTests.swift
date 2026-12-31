import AppKit
import SwiftUI

@main @MainActor struct ProFlowTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        precondition(ProcessInfo.processInfo.environment["FOCUSELLE_TEST_CHECKOUT"] != "1")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/pro-flow")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for folder in [output, temp] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let suite = "focuselle.flow." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let project = SupabaseAuthMock.project
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("guest.sqlite"),
            resourceBundle: Bundle(url: root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration: nil, supabaseProject: project,
            cloudClient: SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self]),
            accountSessionStore: MemoryAccountSessionStore(),
            accountSyncClient: AccountSyncClient(project: project, protocolClasses: [AccountSyncMock.self]),
            proEntitlementClient: ProEntitlementClient(project: project, protocolClasses: [PlanMock.self]))
        state.closeOnboarding()
        state.language = "ru"
        PlanMock.status = .active
        await state.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
        try await PlanNavigationTests.wait { state.proVerified }
        precondition(!state.hasPro && state.enableAccountSync(importExisting:false))
        try await synced(state)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func date(_ offset: Int) -> Date { calendar.date(byAdding:.day, value:offset, to:today)! }
        let tomorrow = date(1)
        let goal = PersonalGoal(title:"Практика Go", targetMinutes:30)
        let other = PersonalGoal(title:"Видеомонтаж", targetMinutes:20)
        precondition(state.saveGoal(goal) && state.saveGoal(other))
        let priority = ProGoalPreference(id:goal.id, priority:3, deadlineDay:LocalDay.string(tomorrow))
        state.updateProGoalPreference(priority)
        let lesson = Pastime(id:"lesson",category:"study",minutes:30,energy:1,resource:"none",name:"Занятие в колледже")
        let edit = Pastime(id:"edit",category:"work",minutes:20,energy:1,resource:"none",name:"Монтаж ролика")
        let fixed = ActivityPlan(item:lesson, day:LocalDay.string(tomorrow), startMinute:540)
        let early = ActivityPlan(item:lesson, day:LocalDay.string(tomorrow), startMinute:420)
        let queued = ActivityPlan(item:edit, day:LocalDay.string(tomorrow))
        state.day.own = [lesson,edit]
        state.day.goalAssignments = [edit.id:other.id]
        state.day.activityPlans = [fixed,early,queued]
        state.openPlanner()
        state.plannerDate = tomorrow
        let original = state.day
        state.day.dayEndMinutes = 600
        let late = ActivityPlan(item: lesson, day: LocalDay.string(tomorrow), startMinute: 1410)
        precondition(state.day.savePlan(late, dayLimit: 1440))
        for adaptive in [false, true] {
            let proposal = try state.buildProPlan(date: tomorrow, budget: 120, energy: nil, adaptive: adaptive,earliest:540).proposal
            precondition(proposal.errors.isEmpty && !proposal.blocks.isEmpty)
            precondition(proposal.blocks.allSatisfy { $0.endMinute <= 600 })
            precondition(state.day.plans(on: tomorrow).contains(late) && state.day.dayEndMinutes == 600)
        }
        state.day = original
        let limited = try state.buildProPlan(date:tomorrow,budget:15,energy:nil,adaptive:false,earliest:540)
        precondition(limited.proposal.plannedMinutes == 15 && limited.proposal.blocks.first?.goalID == goal.id)
        precondition(limited.proposal.blocks.first?.startMinute == 570)
        let adapted = try state.buildProPlan(date:tomorrow,budget:120,energy:nil,adaptive:true,earliest:540)
        precondition(adapted.proposal.blocks.count == 1 && adapted.proposal.blocks.first?.candidateID == "0-plan-"+queued.id)
        let noon = calendar.date(bySettingHour:12,minute:2,second:0,of:today)!
        let missed = ActivityPlan(item:edit,day:LocalDay.string(today),startMinute:600)
        let ongoing = ActivityPlan(item:lesson,day:LocalDay.string(today),startMinute:695)
        let later = ActivityPlan(item:lesson,day:LocalDay.string(today),startMinute:735)
        state.day.activityPlans! += [missed,ongoing,later]
        let automatic = try state.buildProPlan(date:today,budget:60,energy:nil,adaptive:true,now:noon)
        precondition(automatic.proposal.blocks.isEmpty && automatic.moveIDs.isEmpty)
        let move = try state.buildProPlan(date:today,budget:60,energy:nil,adaptive:true,moveIDs:[missed.id],now:noon)
        precondition(move.proposal.blocks.first?.startMinute == 765)
        state.day.activityPlans![3].startMinute = 610
        try stale { try state.applyProPlan(move,now:noon) }
        let updated = try state.buildProPlan(date:today,budget:60,energy:nil,adaptive:true,moveIDs:[missed.id],now:noon)
        try state.applyProPlan(updated,now:noon)
        precondition(state.day.plans(on:today).contains(ongoing) && state.day.plans(on:today).contains(later))
        precondition(state.day.plans(on:today).first { $0.id == missed.id }?.startMinute == 765)
        try stale { try state.applyProPlan(updated,now:noon) }
        precondition(state.recordPlannedActivity(state.day.plans(on:today).first { $0.id == missed.id }!,minutes:16))
        let report = ProAnalytics.report(dayBook:state.day,goals:state.goals,sessions:state.sessions)
        precondition(report.current.actualMinutes == 16 && report.current.plannedMinutes == 80 && state.sessions.isEmpty)
        precondition(!state.activity.enabled)
        precondition(state.activity.updateProProtection(accountID:SupabaseAuthMock.id) {
            $0.work.enabled = true
            $0.work.websites = ["distraction.invalid"]
        })
        precondition(state.activity.proProtectionContext?()?.focused == false)
        state.toggleTimer()
        precondition(state.activity.proProtectionContext?()?.focused == true && state.activity.proProtectionActiveMode == nil)
        state.toggleTimer()
        precondition(state.activity.proProtectionContext?()?.focused == false)
        state.finishInterval()
        // Native preview has meaningful observed starts from three explicit
        // historical records (no passive tracking, and no fabricated UI).
        for offset in 1...3 {
            let previous=calendar.date(byAdding:.day,value:-offset,to:today)!
            let start=calendar.date(bySettingHour:9,minute:0,second:0,of:previous)!
            state.day.history.append(DayEntry(item:lesson,start:start,end:start.addingTimeInterval(20*60)))
        }
        try await synced(state)
        state.plannerDate = tomorrow
        try await plannerEntry(state, output)
        try await show(.adapt,state,output)
        let adaptation=try state.buildProPlan(date:tomorrow,budget:nil,energy:nil,adaptive:true)
        try state.applyProPlan(adaptation)
        precondition(state.day.plans(on:tomorrow).first { $0.id == queued.id }?.startMinute == 570)
        precondition(state.day.savePlan(queued))
        try await synced(state)
        let draft = try state.buildProPlan(date:tomorrow,budget:120,energy:nil,adaptive:false)
        precondition(draft.proposal.plannedMinutes == 50)
        try await show(.plan,state,output)
        // The richer preview can exceed the viewport. Exercise the exact
        // production action rather than a hard-coded pixel at the old layout.
        // The contextual calendar controls are presented and rendered above.
        let reviewed=try state.buildProPlan(date:tomorrow,budget:nil,energy:nil,adaptive:false)
        try state.applyProPlan(reviewed)
        try stale { try state.applyProPlan(draft) }
        let plans = state.day.plans(on:tomorrow)
        precondition(plans.count == 4 && plans.contains(fixed) && plans.contains(early))
        precondition(plans.allSatisfy({ state.day.canSchedule($0) }) && plans.filter { $0.item.id == edit.id }.count == 1)
        try state.saveProTemplate(name:"Учебный день",date:tomorrow)
        let template = state.day.proTemplates!.first!
        var staleTemplate = template; staleTemplate.name += " moved"
        precondition(!state.removeProTemplate(staleTemplate,workspace:state.proWorkspaceGeneration))
        precondition(!state.removeProTemplate(template,workspace:UUID()) && state.day.proTemplates == [template])
        let noonTemplate = try ProTemplates.preview(state.proTemplateInput(template,start:today,weeks:2,now:noon))
        precondition(noonTemplate.skipped.contains { $0.day == LocalDay.string(today) && $0.reason == "elapsed" })
        precondition(noonTemplate.additions.filter { $0.day == LocalDay.string(today) }.allSatisfy {
            $0.startMinute.map { $0 >= 12*60+2 } ?? true
        })
        state.plannerDate = date(2)
        try await show(.templates,state,output)
        precondition(state.day.plans(on:date(2)).count == 4)
        let start = date(3)
        let preview = try ProTemplates.preview(state.proTemplateInput(template,start:start,weeks:2))
        precondition(preview.additions.count == 8)
        state.day.activityPlans!.append(ActivityPlan(item:lesson,day:LocalDay.string(start),startMinute:545))
        try stale { try state.applyProTemplate(preview,template:template,start:start,weeks:2) }
        let revised = try ProTemplates.preview(state.proTemplateInput(template,start:start,weeks:2))
        precondition(revised.additions.count == 6 && revised.skipped.count == 2)
        try state.applyProTemplate(revised,template:template,start:start,weeks:2)
        try stale { try state.applyProTemplate(revised,template:template,start:start,weeks:2) }
        let repeated = try ProTemplates.preview(state.proTemplateInput(template,start:start,weeks:2))
        precondition(repeated.additions.isEmpty)
        try await synced(state)
        try await show(.report,state,output)
        try await show(.protect,state,output)
        try await renderInlineScreens(state,output)
        let rows = AccountSyncMock.rows["Bearer test_access_token"]!
        let saved = try DayCloudCodec.snapshot(state.day)
        precondition(SyncMerge.changes(local:saved,base:rows.filter { $0.key.kind.isDay }).isEmpty)
        let old = try ProTemplates.preview(state.proTemplateInput(template,start:date(5),weeks:1))
        state.disableAccountSync()
        precondition(!state.hasPro && state.day.proTemplates == nil && state.day.plans(on:tomorrow).isEmpty)
        precondition(state.enableAccountSync(importExisting:false))
        try await synced(state)
        precondition(state.day.proTemplates == [template] && state.day.proGoalPreferences == [priority])
        try stale { try state.applyProTemplate(old,template:template,start:date(5),weeks:1) }
        PlanMock.status = .free
        await state.refreshProEntitlement(force:true)
        precondition(!state.hasPro && state.accountSyncEnabled)
        state.openPro(.plan)
        precondition(state.showsPlanComparison && state.proSheet == nil)
        do { try state.applyProPlan(draft); preconditionFailure() } catch ProWorkspaceFailure.access {}
        await state.account.logout()
        try await PlanNavigationTests.wait { !state.accountSyncEnabled }
        let otherID = UUID().uuidString.lowercased()
        SupabaseAuthMock.handler = { request, _ in
            var user = SupabaseAuthMock.user(provider:"email")
            user["id"] = otherID
            if request.url?.lastPathComponent == "user" { return (200, SupabaseAuthMock.json(user)) }
            return (200, SupabaseAuthMock.json(["access_token":"other_access_token","refresh_token":"refresh_other_1",
                "token_type":"bearer","expires_at":Date().timeIntervalSince1970 + 3600,"user":user]))
        }
        // The entitlement endpoint deliberately returns the previous account's
        // active response. Neither access nor a preview may cross this boundary.
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await PlanNavigationTests.wait { state.planStatus == .unavailable && !state.proLoading }
        precondition(state.account.session?.account.id.lowercased() == otherID && !state.hasPro)
        precondition(state.enableAccountSync(importExisting:false))
        try await synced(state)
        precondition(state.day.plans(on:tomorrow).isEmpty && state.day.proTemplates == [])
        do { try state.applyProTemplate(old,template:template,start:date(5),weeks:1); preconditionFailure() }
        catch ProWorkspaceFailure.access {}
        print("PASS Pro planning, adaptation, conflicts, template replay, analytics, tracking off, account persistence, v3 and Free")
    }
    static func stale(_ action: () throws -> Void) throws {
        do { try action(); preconditionFailure("Accepted stale preview") } catch ProWorkspaceFailure.stale {}
    }
    static func synced(_ state: AppState) async throws {
        state.syncAccountNow()
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
    }
    static func plannerEntry(_ state: AppState, _ output: URL) async throws {
        for (width,dark) in [(1140,false),(760,true)] {
            state.openPlanner()
            let size = CGSize(width:width,height:760)
            let host = NSHostingView(rootView: WorkspaceView(state:state)
                .environment(\.colorScheme,dark ? .dark : .light).frame(width:size.width,height:size.height))
            let window = NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
            window.contentView=host
            window.orderFront(nil)
            defer { window.orderOut(nil) }
            try await Task.sleep(for:.milliseconds(350))
            host.layoutSubtreeIfNeeded()
            guard let image = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw CocoaError(.fileWriteUnknown) }
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("calendar-\(width)-entry.png"))
            let visible = Set(NSApp.windows.filter{$0.isVisible}.map{ObjectIdentifier($0)})
            let original=state.day.plans(on:state.plannerDate)
            PlanNavigationTests.click(window, at:NSPoint(x:CGFloat(width)-191,y:760-35))
            try await Task.sleep(for:.milliseconds(500))
            precondition(state.proSheet == .plan && state.screen == .planner)
            precondition(state.day.plans(on:state.plannerDate)==original,"Preview must not write calendar data")
            precondition(window.attachedSheet == nil && NSApp.windows.filter{$0.isVisible}.allSatisfy{visible.contains(ObjectIdentifier($0))},
                         "Calendar Pro must not present a separate window")
            host.layoutSubtreeIfNeeded()
            guard let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("calendar-\(width)-pro.png"))
            state.proSheet=nil
            try await Task.sleep(for:.milliseconds(200))
            precondition(state.screen == .planner)
        }
    }
    static func renderInlineScreens(_ state:AppState,_ output:URL) async throws {
        for page in [Screen.home,.activity,.focus] {
            state.screen=page
            if page == .activity {state.progressSection = .activities}
            for dark in [false,true] {
                let size=CGSize(width:1020,height:900)
                let host=NSHostingView(rootView:WorkspaceView(state:state)
                    .environment(\.colorScheme,dark ? .dark : .light).frame(width:size.width,height:size.height))
                let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
                window.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
                window.contentView=host
                window.orderFront(nil)
                defer{window.orderOut(nil)}
                try await Task.sleep(for:.milliseconds(500))
                host.layoutSubtreeIfNeeded()
                precondition(window.attachedSheet==nil)
                guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
                host.cacheDisplay(in:host.bounds,to:image)
                try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("inline-\(page.rawValue)-\(dark ? "dark" : "light").png"))
            }
        }
        print("PASS contextual Focus and Progress workspace renders")
    }
    static func show(_ page: ProPage, _ state: AppState, _ output: URL) async throws {
        state.openPro(page)
        precondition(state.proSheet == page)
        defer { state.proSheet = nil }
        for width in [620,390] {
            for dark in [false,true] {
                let palette = FocusPalette(phase:.focus,dark:dark)
                let size = CGSize(width:width,height:820)
                let host = NSHostingView(rootView: ProHubView(state:state,palette:palette,entry:page)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width:size.width,height:size.height))
                let window = NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
                window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderFront(nil)
                defer { window.orderOut(nil) }
                try await Task.sleep(for:.milliseconds(280))
                if page == .templates {
                    PlanNavigationTests.click(window, at:NSPoint(x:80,y:820-360))
                    try await Task.sleep(for:.milliseconds(220))
                }
                host.layoutSubtreeIfNeeded()
                let path = [page.rawValue,String(width),dark ? "dark" : "light"].joined(separator:"-") + ".png"
                guard let image = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw CocoaError(.fileWriteUnknown) }
                host.cacheDisplay(in:host.bounds,to:image)
                try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(path))
                if dark && width == 390 && page == .templates {
                    // Locate the trailing primary button on the black test sheet.
                    let x = page == .templates ? 48 : 34
                    let scale = CGFloat(image.pixelsHigh) / size.height
                    let row = (440..<800).last { y in
                        guard let color = image.colorAt(x:Int(CGFloat(x)*scale),y:Int(CGFloat(y)*scale))?.usingColorSpace(.deviceRGB) else { return false }
                        return color.redComponent > 0.94 && color.greenComponent > 0.94
                    }
                    guard let row else { preconditionFailure("Missing Apply button: " + path) }
                    PlanNavigationTests.click(window, at:NSPoint(x:78,y:820-row+14))
                    try await Task.sleep(for:.milliseconds(250))
                }
            }
        }
    }
}
