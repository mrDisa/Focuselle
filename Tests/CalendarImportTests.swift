import AppKit
import SwiftUI

@main @MainActor struct CalendarImportTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = root.appendingPathComponent(".build/import-previews")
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
        let date = Calendar.current.date(byAdding:.day,value:-2,to:Date())!
        let key = LocalDay.string(date).replacingOccurrences(of:"-",with:"")
        let fixture = Data("""
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:a@fixture.invalid
        SUMMARY:Английский
        DTSTART:\(key)T090000
        DTEND:\(key)T100000
        RRULE:FREQ=DAILY;COUNT=4
        END:VEVENT
        BEGIN:VEVENT
        UID:b@fixture.invalid
        SUMMARY:Созвон
        DTSTART:\(key)T093000
        DTEND:\(key)T100000
        END:VEVENT
        BEGIN:VEVENT
        UID:c@fixture.invalid
        SUMMARY:Работа над проектом
        DTSTART:\(key)T140000
        DTEND:\(key)T153000
        END:VEVENT
        BEGIN:VEVENT
        UID:d@fixture.invalid
        SUMMARY:Выходной
        DTSTART;VALUE=DATE:\(key)
        END:VEVENT
        END:VCALENDAR
        """.utf8)
        let parsed = try CalendarImport.parse(fixture,from:date,through:Date().addingTimeInterval(7*86400))
        let preview = CalendarImport.preview(parsed,book:state.day,workspace:state.proWorkspaceGeneration)
        precondition(preview.additions.count == 6 && preview.conflicts.count == 1)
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
                .environment(\.colorScheme,dark ? .dark:.light).environment(\.importFixture,fixture))
            window.contentView=host
            window.orderFront(nil)
            func shot(_ name:String) async throws {
                try await Task.sleep(for:.milliseconds(470))
                try capture(host,output.appendingPathComponent(name+"-"+theme+".png"))
            }
            try await shot("entry")
            PlanNavigationTests.click(window,at:NSPoint(x:width-(args.first ?? 177),y:700-(args.dropFirst().first ?? (dark ? 162:125))))
            try await shot("choose")
            PlanNavigationTests.click(window,at:NSPoint(x:(width-min(550,width-32))/2+100,y:700-(args.dropFirst(2).first ?? (dark ? 288:264))))
            try await shot("preview")
            precondition(state.day.history.isEmpty && (state.day.activityPlans ?? []).isEmpty)
            if dark {
                PlanNavigationTests.click(window,at:NSPoint(x:width-(width-min(550,width-32))/2-60,y:args.dropFirst(3).first ?? 76))
                try await shot("result")
            }
            window.orderOut(nil)
        }
        precondition(state.day.activityPlans?.count==6 && state.day.history.isEmpty)
        precondition(state.day.activityPlans!.allSatisfy{$0.isOpen})
        state.plannerDate = date
        for dark in [false,true] {
            for width:CGFloat in [490,760] {
                state.language = (dark == (width == 490)) ? "ru":"en"
                let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
                window.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
                let palette = FocusPalette(phase:.focus,dark:dark)
                let host = NSHostingView(rootView:ActivityPlannerView(state:state,contentHeight:680,wide:false,catalogWidth:290,initialMode:.day)
                    .padding(12).frame(width:width,height:700).foregroundStyle(palette.ink).background(palette.background)
                .workspaceModalHost(state:state,palette:palette)
                    .environment(\.colorScheme,dark ? .dark:.light))
                window.contentView=host
                window.orderFront(nil)
                try await Task.sleep(for:.milliseconds(500))
                let name = "marker-\(Int(width))-" + (dark ? "dark":"light")
                try capture(host,output.appendingPathComponent(name+".png"))
                window.orderOut(nil)
            }
        }
        state.syncAccountNow()
        try await PlanNavigationTests.wait {state.accountSyncStatus == .synced}
        precondition(AccountSyncMock.rows.values.flatMap{$0.values}.filter{$0.kind == .plan}.count == 6)
        precondition(CalendarImport.preview(parsed,book:state.day,workspace:state.proWorkspaceGeneration).additions.isEmpty)
        precondition((try? state.applyCalendarImport(preview,accountID:SupabaseAuthMock.id)) == nil)
        await state.account.logout()
        try await PlanNavigationTests.wait {!state.accountSyncEnabled}
        precondition(state.day.own.contains(guest) && (state.day.activityPlans ?? []).isEmpty)
        precondition((try? state.applyCalendarImport(preview,accountID:SupabaseAuthMock.id)) == nil)
        func login(_ path:String) async throws -> AppState {
            let client = fresh(path)
            await client.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
            precondition(client.accountSyncEnabled || client.enableAccountSync(importExisting:false))
            try await PlanNavigationTests.wait {client.accountSyncStatus == .synced}
            return client
        }
        let restored = try await login("second")
        let again = CalendarImport.preview(parsed,book:restored.day,workspace:restored.proWorkspaceGeneration)
        precondition(again.duplicates == 6 && again.additions.isEmpty && restored.day.history.isEmpty)
        let agenda = DayAgenda(restored.day,date:date,now:Date())
        precondition(agenda.missed.isEmpty && agenda.pending.count == 2 && agenda.flexible.isEmpty)
        let markers = restored.day.calendarMarkers(on:[date])
        precondition(markers.count == 1 && markers.first?.item.name == "Выходной")
        precondition(CalendarVisiblePlans(restored.day,dates:[date]).plans(on:date).count == 2)
        let summary = TodayTimeSummary(book:restored.day,sessions:[],activity:[],now:date)
        precondition(summary.planned == 150 && summary.count == 2 && summary.measured == 0 && summary.manual == 0)
        let report = ProAnalytics.report(dayBook:restored.day,goals:[],sessions:[],endingAt:date,dayCount:7)
        precondition(report.current.plannedMinutes == 150 && report.current.actualMinutes == 0 && report.current.totalPlans == 2)
        var empty = DayBook()
        empty.activityPlans = markers
        precondition(!empty.canRecordPlan(markers[0],now:Date()))
        precondition(empty.removingPlan(markers[0])?.activityPlans?.isEmpty == true)
        precondition(empty.pendingReviewDays(now:Date()).isEmpty)
        let allocation = ProAnalytics.activityAllocation(dayBook:restored.day,goals:[],sessions:[],endingAt:date,dayCount:7)
        precondition(allocation.rows.count == 2 && allocation.rows.reduce(0) { $0 + $1.plannedMinutes } == 150)
        let markerAllocation = ProAnalytics.activityAllocation(dayBook:empty,goals:[],sessions:[],endingAt:date,dayCount:7)
        precondition(markerAllocation.rows.isEmpty)
        let only = ProAnalytics.report(dayBook:empty,goals:[],sessions:[],endingAt:date,dayCount:7)
        precondition(!only.hasData && only.current.totalPlans == 0 && only.current.plannedMinutes == 0)
        let ahead = Calendar.current.date(byAdding:.day,value:-1,to:date)!
        let withMarker = DayAgenda(empty,date:date,now:ahead)
        let baseline = DayAgenda(DayBook(),date:date,now:ahead)
        precondition(withMarker.remaining == baseline.remaining && withMarker.freeNow == baseline.freeNow)
        print("PASS synced all-day marker, mixed agenda, zero marker plan/actual, no attendance or capacity impact")
        precondition((try? restored.applyCalendarImport(again,accountID:SupabaseAuthMock.id)) == nil)
        // A past imported event is only actual time after an explicit review,
        // and the manual time appears on the original day, not the import date.
        guard let imported=restored.day.pendingReview(on:date,now:Date()).first else {preconditionFailure("Imported activity not available for review")}
        precondition(restored.reviewActivities([ReviewChange(plan:imported,outcome:.done,minutes:25)],workspace:restored.proWorkspaceGeneration))
        let recordedReport=ProAnalytics.report(dayBook:restored.day,goals:[],sessions:[],endingAt:date,dayCount:7)
        precondition(recordedReport.current.plannedMinutes==150 && recordedReport.current.actualMinutes==25 && recordedReport.current.manualMinutes==25)
        precondition(restored.day.history.first?.planID==imported.id && LocalDay.string(restored.day.history.first!.start)==LocalDay.string(date))
        print("PASS imported past activity review records actual minutes on the original day")
        await restored.account.logout()
        SupabaseAuthMock.accessToken = "other_test_token"
        SupabaseAuthMock.handler = { request,_ in
            let data = request.url?.lastPathComponent == "token" ? SupabaseAuthMock.session(provider:"email") : SupabaseAuthMock.json(SupabaseAuthMock.user(provider:"email"))
            return (200,Data(String(decoding:data,as:UTF8.self).replacingOccurrences(of:SupabaseAuthMock.id,with:SupabaseAuthMock.botID).utf8))
        }
        let other = try await login("third")
        precondition(other.calendarImportAccount == SupabaseAuthMock.botID && (other.day.activityPlans ?? []).isEmpty)
        await other.account.logout()
        SupabaseAuthMock.reset()
        AccountSyncMock.version = 1
        let legacy = try await login("legacy")
        precondition((legacy.day.activityPlans ?? []).isEmpty)
        print("PASS account restore, isolated second identity, no missed, legacy focus-only cannot restore calendar")
        print("PASS Free calendar entry, file fixture, preview and explicit apply, account sync, no history, no guest transfer, stale preview")
    }
    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }

}
