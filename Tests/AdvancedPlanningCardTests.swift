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
        let item = Pastime(id:"fixture.read",category:"study",minutes:30,energy:1,resource:"none",name:"Чтение")
        var book = state.day
        book.activityPlans = []
        let today = Calendar.current.startOfDay(for:Date())
        for (i,n) in [45,42,50,43,41,46].enumerated() {
            let date = Calendar.current.date(byAdding:.day,value:-(i%3+1+7*(i/3)),to:today)!
            let plan = ActivityPlan(item:item,day:LocalDay.string(date),startMinute:nil,completedAt:date)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:item,start:date,end:date,goalID:goal.id,planID:plan.id,loggedMinutes:n))
        }
        try await render(state,output,"empty",false)
        state.day = book
        for dark in [false,true] {
            state.proSheet = nil
            try await render(state,output,dark ? "dark" : "light",dark)
            precondition(state.proSheet == .plan && state.day.activityPlans == book.activityPlans && state.day.history.count == 6)
        }
        print("PASS AppKit card, empty, light, dark, smart plan click, unchanged calendar")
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
            PlanNavigationTests.click(window,at:NSPoint(x:width/2,y:48))
            try await Task.sleep(for:.milliseconds(250))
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
