import AppKit
import SwiftUI

@main @MainActor struct CalendarCopyTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = root.appendingPathComponent(".build/copy-previews")
        for folder in [temp,output] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        let suite = "focuselle.progress." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:temp) }
        defaults.set(false,forKey:"soundEnabled")
        let tracker = ActivityTracker(defaults:defaults, url:temp.appendingPathComponent("tracking.json"),
            source:{ ActivitySample(date:Date(), uptime:1,status:"active",bundleID:nil) },
            systemEvents:false, categoryType:{ _ in nil })
        let project = SupabaseAuthMock.project
        func fresh(_ path:String) -> AppState {
        AppState(defaults:path == "guest" ? defaults : UserDefaults(suiteName:suite+"."+path)!,storageURL:temp.appendingPathComponent(path+".sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Import.bundle"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),
            activityTracker:tracker)
        }
        defer {for path in ["second","third","legacy"] { defaults.removePersistentDomain(forName:suite+"."+path) }}
        let state = fresh("guest")
        state.closeOnboarding()
        state.language = "ru"
        defer { tracker.shutdown() }
        let guest = Pastime(id:"guest",category:"work",minutes:20,energy:1,resource:"none",name:"Guest")
        state.day.own = [guest]
        precondition(state.calendarImportAccount == nil)
        PlanMock.status = .free
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        precondition(state.calendarImportAccount == nil)
        precondition(state.enableAccountSync(importExisting:false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced && state.calendarImportAccount != nil }
        precondition(!state.hasPro && !state.day.own.contains(guest))
        state.openPlanner()
        func offset(_ days:Int) -> Date { Calendar.current.date(byAdding:.day,value:days,to:Calendar.current.startOfDay(for:Date()))! }
        let source = offset(-1), target = offset(1)
        let timed = Pastime(id:"reading",category:"work",minutes:40,energy:1,resource:"none",name:"Чтение")
        let loose = Pastime(id:"essay",category:"work",minutes:20,energy:1,resource:"none",name:"Черновик")
        let original = [
            ActivityPlan(item:timed,day:LocalDay.string(source),startMinute:600,completedAt:source),
            ActivityPlan(item:loose,day:LocalDay.string(source),startMinute:nil),
            ActivityPlan(item:loose,day:LocalDay.string(target),startMinute:615)]
        state.day.activityPlans = original
        state.plannerDate = source
        precondition((try? state.previewCalendarCopy(from:source,to:[target])) == nil)
        PlanMock.status = .active
        await state.refreshProEntitlement(force:true)
        precondition(state.hasPro)
        let dates = try CalendarCopy.targets([target,offset(8)],weeks:2)
        precondition(dates == [target,offset(8),offset(15)])
        let group = try state.previewCalendarCopy(from:source,to:dates)
        precondition(group.additions.count == 5 && group.additions.allSatisfy(\.isOpen))
        precondition(group.previews.first?.skipped.first?.reason == "overlap")
        precondition((try? state.previewCalendarCopy(from:source,to:[offset(-2)])) == nil)
        let today = try state.previewCalendarCopy(from:source,to:[offset(0)],now:offset(0).addingTimeInterval(43200))
        precondition(today.previews.first?.skipped.first?.reason == "elapsed")
        state.day.activityPlans![0].startMinute = 660
        precondition((try? state.applyCalendarCopy(group)) == nil && state.day.activityPlans?.count == 3)
        state.day.activityPlans = original
        let args = CommandLine.arguments.dropFirst().compactMap {Double($0)}
        for dark in [false,true] {
            state.workspaceModal=nil
            let width:CGFloat = dark ? 490:760
            let theme = dark ? "dark":"light"
            let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
            let palette = FocusPalette(phase:.focus,dark:dark)
            let host = NSHostingView(rootView:ActivityPlannerView(state:state,contentHeight:680,wide:false,catalogWidth:290,initialMode:.day)
                .padding(12).frame(width:width,height:700).foregroundStyle(palette.ink).background(palette.background)
                .workspaceModalHost(state:state,palette:palette)
                .environment(\.colorScheme,dark ? .dark:.light))
            window.contentView=host
            window.orderFront(nil)
            func shot(_ name:String) async throws {
                try await Task.sleep(for:.milliseconds(470))
                try capture(host,output.appendingPathComponent(name+"-"+theme+".png"))
            }
            try await shot("entry")
            PlanNavigationTests.click(window,at:NSPoint(x:width-(args.first ?? 245),y:700-(args.dropFirst().first ?? (dark ? 162:125))))
            try await shot("choose")
            PlanNavigationTests.click(window,at:NSPoint(x:(width-min(550,width-32))/2+90,y:args.dropFirst(2).first ?? 76))
            try await shot("preview")
            precondition(state.day.history.isEmpty && state.day.activityPlans?.count == 3 && original.allSatisfy { state.day.activityPlans!.contains($0) })
            if dark {
                PlanNavigationTests.click(window,at:NSPoint(x:width-(width-min(550,width-32))/2-60,y:args.dropFirst(3).first ?? 76))
                try await shot("result")
            }
            window.orderOut(nil)
        }
        precondition(state.day.activityPlans?.count == 4 && state.day.history.isEmpty)
        precondition(original.allSatisfy { state.day.activityPlans!.contains($0) } && (state.day.proTemplates ?? []).isEmpty)
        let repeated = try state.previewCalendarCopy(from:source,to:[target])
        precondition(repeated.additions.isEmpty)
        let final = try state.previewCalendarCopy(from:source,to:dates)
        try state.applyCalendarCopy(final)
        precondition(state.day.activityPlans?.count == 8 && state.day.activityPlans!.filter { $0.day > LocalDay.string(source) }.allSatisfy(\.isOpen))
        precondition((try? state.applyCalendarCopy(final)) == nil)
        print("PASS Pro copy UI, Free guard, repeat, elapsed, conflict, stale, idempotent, no history or templates")
    }
    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }

}
