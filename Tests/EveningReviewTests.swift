import SwiftUI
import AppKit
@main @MainActor struct EveningReviewTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-sync-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let suiteA = "focuselle.sync.tests.A.\(UUID().uuidString)", suiteB = "focuselle.sync.tests.B.\(UUID().uuidString)"
        let aDefaults = UserDefaults(suiteName: suiteA)!, bDefaults = UserDefaults(suiteName: suiteB)!
        defer { aDefaults.removePersistentDomain(forName: suiteA); bDefaults.removePersistentDomain(forName: suiteB) }
        let bundle = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/Review.bundle")!
        let project = SupabaseAuthMock.project
        SupabaseAuthMock.reset(); AccountSyncMock.rows = [:]; AccountSyncMock.requests = 0
        let cloud = SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self])
        let api = AccountSyncClient(project: project, protocolClasses: [AccountSyncMock.self])
        let memoryA = MemoryAccountSessionStore(), memoryB = MemoryAccountSessionStore()
        let a = AppState(defaults: aDefaults, storageURL: temp.appendingPathComponent("A/guest.sqlite"), resourceBundle: bundle,
                         accountConfiguration: nil, supabaseProject: project, cloudClient: cloud, accountSessionStore: memoryA, accountSyncClient: api, proEntitlementClient: ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),allowBrowserHostInstallation:false)
        let b = AppState(defaults: bDefaults, storageURL: temp.appendingPathComponent("B/guest.sqlite"), resourceBundle: bundle,
                         accountConfiguration: nil, supabaseProject: project, cloudClient: cloud, accountSessionStore: memoryB, accountSyncClient: api, proEntitlementClient: ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),allowBrowserHostInstallation:false)
        a.closeOnboarding(); b.closeOnboarding()
        a.language = "ru"
        let now = Date(), yesterday = Calendar.current.date(byAdding:.day,value:-1,to:now)!
        let names = ["Английский", "Работа над проектом", "Чтение", "Прогулка"]
        let plans = names.enumerated().map { i, name in
            ActivityPlan(item:Pastime(id:"sample-\(i)",category:"study",minutes:[30,60,25,40][i],energy:1,resource:"none",name:name),
                         day:LocalDay.string(yesterday),startMinute:i == 3 ? nil : 540+i*120)
        }
        a.day.activityPlans = plans
        let book = a.day
        let data = try JSONEncoder().encode(book)
        let old = try JSONDecoder().decode(DayBook.self,from:data)
        precondition(old.pendingReview(on:yesterday,now:now).count == 4)
        precondition(old.assumedCompletions(on:yesterday,now:now).count==4 && old.history.isEmpty)
        let exception = old.reviewing([.init(plan:plans[2],outcome:.skipped,minutes:nil)],now:now)!
        precondition(exception.assumedCompletions(on:yesterday,now:now).count==3 && exception.history.isEmpty)
        let restored = exception.reviewing([.init(plan:exception.activityPlans![2],outcome:nil,minutes:nil)],now:now)!
        precondition(restored.assumedCompletions(on:yesterday,now:now).count==4 && restored.history.isEmpty)
        precondition(try! DayCloudCodec.snapshot(restored) == DayCloudCodec.snapshot(old),"Reverting an exception restores the same sync snapshot")
        print("PASS default completion, exception and undo without fact or sync drift")
        var busy = book
        busy.active = DayEntry(item:plans[0].item,start:now,end:now,planID:plans[0].id)
        busy.activityPlans![1].completedAt = yesterday
        busy.history = [DayEntry(item:plans[2].item,start:yesterday,end:yesterday,planID:plans[2].id,loggedMinutes:7)]
        precondition(busy.pendingReview(on:yesterday,now:now) == [plans[3]])
        let start = Calendar.current.startOfDay(for:yesterday)
        precondition(book.pendingReview(on:yesterday,now:start).isEmpty)
        let changes = [ReviewChange(plan:plans[0],outcome:.done,minutes:30),
                       ReviewChange(plan:plans[1],outcome:.partial,minutes:12),
                       ReviewChange(plan:plans[2],outcome:.skipped,minutes:nil)]
        precondition(busy.reviewing(changes,now:now) == nil)
        let marked = book.reviewing(changes,now:now)!
        precondition(marked.history.count == 2 && marked.history.reduce(0){$0+$1.duration} == 42*60)
        precondition(marked.reviewing(changes,now:now) == nil)
        precondition(marked.activityPlans![2].completedAt == nil && !marked.activityPlans![2].isOpen)
        let report = ProAnalytics.report(dayBook:marked,goals:[],sessions:[])
        precondition(report.current.completedPlans == 1)
        let fixed = marked.reviewing([.init(plan:marked.activityPlans![1],outcome:.done,minutes:33)],now:now)!
        let undone = fixed.reviewing([.init(plan:fixed.activityPlans![1],outcome:nil,minutes:nil)],now:now)!
        precondition(undone.history.count == 1 && undone.history.first?.planID == plans[0].id)
        print("PASS model, stale batch, manual history, analytics, undo")
        var broken = marked
        broken.history.removeAll()
        precondition((try? DayCloudCodec.snapshot(broken)) == nil)
        try await fixtures(a,yesterday)
        a.day = book
        for state in [a,b] {
            await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
            precondition(state.enableAccountSync(importExisting:false))
            try await AccountSyncTests.wait { state.accountSyncStatus == .synced }
        }
        a.day.activityPlans = plans
        a.syncAccountNow()
        try await AccountSyncTests.wait { a.accountSyncStatus == .synced }
        b.syncAccountNow()
        try await AccountSyncTests.wait { b.accountSyncStatus == .synced && b.day.activityPlans?.count == 4 }
        precondition(a.reviewActivities(changes,workspace:a.proWorkspaceGeneration))
        a.syncAccountNow()
        try await AccountSyncTests.wait { a.accountSyncStatus == .synced }
        precondition(b.reviewActivities([.init(plan:plans[0],outcome:.skipped,minutes:nil)],workspace:b.proWorkspaceGeneration))
        b.syncAccountNow()
        try await AccountSyncTests.wait { b.accountSyncStatus == .conflict }
        precondition(b.resolveAccountSyncConflict(keepingLocal:true))
        try await AccountSyncTests.wait { b.accountSyncStatus == .synced }
        for _ in 0..<2 {
            a.syncAccountNow()
            try await AccountSyncTests.wait { a.accountSyncStatus == .synced }
            precondition(a.day.history.count == 1 && a.day.history.first?.loggedMinutes == 12)
            precondition(a.day.activityPlans?.first(where:{$0.id == plans[0].id})?.review?.outcome == .skipped)
        }
        print("PASS mock conflict and repeated sync")
    }

    static func fixtures(_ state:AppState,_ date:Date) async throws {
        let folder = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/review-previews")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        func show<V:View>(_ view:V,_ w:CGFloat,_ h:CGFloat,_ dark:Bool) -> NSWindow {
            let win = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:w,height:h),styleMask:[.borderless],backing:.buffered,defer:false)
            win.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            win.contentView = NSHostingView(rootView:view.environment(\.colorScheme,dark ? .dark : .light).frame(width:w,height:h))
            win.orderFront(nil)
            return win
        }
        let now = Date()
        let summary = TodaySummaryView(state:state,palette:FocusPalette(phase:.focus,dark:false),now:now,
                                       agenda:DayAgenda(state.day,date:now,now:now))
        let parent = show(summary,430,200,false)
        try await Task.sleep(for:.milliseconds(200))
        try capture(parent.contentView!,folder.appendingPathComponent("summary.png"))
        PlanNavigationTests.click(parent,at:NSPoint(x:80,y:112))
        try await Task.sleep(for:.milliseconds(400))
        if let sheet = parent.attachedSheet, let view = sheet.contentView {
            try capture(view,folder.appendingPathComponent("sheet.png"))
            parent.endSheet(sheet)
            print("PASS Today sheet")
        } else { print("No attached sheet") }
        parent.orderOut(nil)
        var route:EveningReviewRoute?
        let button = ReviewEntryButton(state:state,date:date,palette:FocusPalette(phase:.focus,dark:false),compact:false,
                                      route:Binding(get:{route},set:{route=$0}))
        let entry = show(button,220,60,false)
        try await Task.sleep(for:.milliseconds(200))
        PlanNavigationTests.click(entry,at:NSPoint(x:110,y:30))
        try await PlanNavigationTests.wait { route != nil }
        entry.orderOut(nil)
        for dark in [false,true] {
            for w:CGFloat in [360,600] {
                let win = show(EveningReviewView(state:state,route:route!),w,620,dark)
                try await Task.sleep(for:.milliseconds(250))
                try capture(win.contentView!,folder.appendingPathComponent("review-\(Int(w))-\(dark ? "dark":"light").png"))
                if w == 600 && dark {
                    // The overview is intentionally at the top of the explicit
                    // review entry. From Today Summary the detail route skips
                    // the repeated overview; exercise the real detail actions here.
                    win.orderOut(nil)
                    let detail = show(EveningReviewView(state: state,
                        route: EveningReviewRoute(state, date: date, showsOverview: false)), w, 620, dark)
                    try await Task.sleep(for:.milliseconds(250))
                    PlanNavigationTests.click(detail,at:NSPoint(x:88,y:396))
                    try await Task.sleep(for:.milliseconds(200))
                    PlanNavigationTests.click(detail,at:NSPoint(x:300,y:40))
                    try await Task.sleep(for:.milliseconds(200))
                    try capture(detail.contentView!,folder.appendingPathComponent("preview.png"))
                    precondition(state.day.history.isEmpty)
                    precondition(state.day.activityPlans?.filter{$0.review?.outcome == .skipped}.count == 1)
                    PlanNavigationTests.click(detail,at:NSPoint(x:495,y:40))
                    try await Task.sleep(for:.milliseconds(200))
                    precondition(state.day.history.count == 3)
                    precondition(state.day.pendingReview(on:date,now:now).isEmpty)
                    try capture(detail.contentView!,folder.appendingPathComponent("confirmed.png"))
                    detail.orderOut(nil)
                }
                win.orderOut(nil)
            }
        }
        // Preserve the single-day fixture above; screenshot a returning
        // user with gaps in isolated test data, in both themes and widths.
        let savedBook = state.day
        defer { state.day = savedBook }
        if let source = savedBook.activityPlans?.first {
            var older = source
            older.id = UUID().uuidString
            older.day = LocalDay.string(Calendar.current.date(byAdding: .day, value: -8, to: date)!)
            older.completedAt = nil; older.review = nil
            state.day.activityPlans?.append(older)
            var recent=older
            recent.id=UUID().uuidString
            recent.day=LocalDay.string(Calendar.current.date(byAdding:.day,value:-3,to:date)!)
            state.day.activityPlans?.append(recent)
            precondition(state.day.pendingReviewDays(now: now).count >= 2)
            for dark in [false, true] {
                for width: CGFloat in [360, 600] {
                    let theme = dark ? "dark" : "light"
                    let summary = TodaySummaryView(state: state, palette: FocusPalette(phase: .focus, dark: dark),
                                                   now: now, agenda: DayAgenda(state.day, date: now, now: now))
                    let summaryWindow = show(summary, width, 240, dark)
                    try await Task.sleep(for: .milliseconds(200))
                    try capture(summaryWindow.contentView!, folder.appendingPathComponent("backlog-summary-\(Int(width))-\(theme).png"))
                    summaryWindow.orderOut(nil)
                    let review = EveningReviewView(state: state, route: EveningReviewRoute(state, date: date))
                    let reviewWindow = show(review, width, 620, dark)
                    try await Task.sleep(for: .milliseconds(200))
                    try capture(reviewWindow.contentView!, folder.appendingPathComponent("backlog-review-\(Int(width))-\(theme).png"))
                    reviewWindow.orderOut(nil)
                }
            }
        }
        if let source=savedBook.activityPlans?.first {
            let mockNow=Calendar.current.startOfDay(for:now).addingTimeInterval(15*3600)
            var first=source; first.id=UUID().uuidString;first.day=LocalDay.string(mockNow);first.startMinute=600;first.review=nil;first.completedAt=nil
            var second=first; second.id=UUID().uuidString;second.startMinute=660;second.item.name="Прогулка"
            state.day.activityPlans?.append(contentsOf:[first,second])
            let before=state.day.history.count
            let clock=TodayTimeSummary(book:state.day,sessions:[],activity:[],now:mockNow)
            precondition(clock.assumed==2 && clock.counted==2)
            let palette=FocusPalette(phase:.focus,dark:true,style:.classic)
            let review=TodaySummaryView(state:state,palette:palette,now:mockNow,agenda:DayAgenda(state.day,date:mockNow,now:mockNow),embedded:true)
            let window=show(review,510,550,true)
            try await Task.sleep(for:.milliseconds(250))
            try capture(window.contentView!,folder.appendingPathComponent("inline-default.png"))
            precondition(state.reviewActivities([.init(plan:first,outcome:.skipped,minutes:nil)],workspace:state.proWorkspaceGeneration,now:mockNow))
            try await Task.sleep(for:.milliseconds(250))
            try capture(window.contentView!,folder.appendingPathComponent("inline-skipped.png"))
            let skipped=state.day.activityPlans!.first{$0.id==first.id}!
            precondition(state.day.history.count==before && TodayTimeSummary(book:state.day,sessions:[],activity:[],now:mockNow).counted==1)
            precondition(state.reviewActivities([.init(plan:skipped,outcome:nil,minutes:nil)],workspace:state.proWorkspaceGeneration,now:mockNow))
            precondition(state.day.history.count==before && TodayTimeSummary(book:state.day,sessions:[],activity:[],now:mockNow).counted==2)
            window.orderOut(nil)
            print("PASS inline default count, exception, undo and unchanged fact")
        }
        print("PASS entry button, previews")
    }
    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }
}
