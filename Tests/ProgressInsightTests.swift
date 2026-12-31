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
        let tracker = ActivityTracker(defaults:defaults, url:temp.appendingPathComponent("tracking.json"),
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
        let item = Pastime(id:"reading",category:"study",minutes:40,energy:1,resource:"none",name:"Чтение")
        var book = state.day
        book.activityPlans = []
        for (index,n) in [30,56,0,45,24,80,40,30,20,0,0,0,25,10].enumerated() where n > 0 {
            let date = Calendar.current.date(byAdding:.day,value:-index,to:today)!
            let plan = ActivityPlan(item:item,day:LocalDay.string(date),startMinute:nil,completedAt:date)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:item,start:date,end:date,planID:plan.id,loggedMinutes:n))
        }
        book.history.append(DayEntry(item:item,start:today,end:today,loggedMinutes:20))
        state.day = book
        try await render(state,output,"day")
        state.reportPeriod = .sevenDays
        try await render(state,output,"week")
        precondition(state.day.history.count == book.history.count)
        PlanMock.status = .free
        await state.refreshProEntitlement(force:true)
        precondition(!state.hasPro)
        state.progressSection = .activities
        try await render(state,output,"free-week")
        state.reportPeriod = .thirtyDays
        try await render(state,output,"free-month")
        precondition(state.day.history.count == book.history.count)
        print("PASS Progress page, Free daily history, 30 days, Pro comparisons, empty and read-only rendering")
    }

    static func render(_ state:AppState,_ folder:URL,_ scenario:String) async throws {
        for dark in [false,true] {
            let theme = dark ? "dark" : "light"
            let width:CGFloat = dark ? 390 : 620
            let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:710),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            let palette = FocusPalette(phase:.focus,dark:dark)
            let view = NSHostingView(rootView:ScrollView {
                ReviewView(state:state,contentWidth:width-32).padding(16)
            }.frame(width:width,height:710).foregroundStyle(palette.ink).background(palette.background)
                .environment(\.colorScheme,dark ? .dark : .light))
            window.contentView = view
            window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(500))
            try capture(view,folder.appendingPathComponent(scenario+"-"+theme+".png"))
            if scenario == "week" || scenario == "free-week" {
                PlanNavigationTests.click(window,at:NSPoint(x:width/2,y:dark ? 455 : 488))
                try await Task.sleep(for:.milliseconds(350))
                let detail = folder.appendingPathComponent(scenario+"-selected-"+theme+".png")
                try capture(view,detail)
                let before = try Data(contentsOf:folder.appendingPathComponent(scenario+"-"+theme+".png"))
                let after = try Data(contentsOf:detail)
                precondition(before != after)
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
