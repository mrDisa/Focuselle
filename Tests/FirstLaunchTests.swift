import SwiftUI
import AppKit

@main @MainActor
struct FirstLaunchTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let reopening = CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--reopen"
        let id = reopening ? UUID(uuidString: CommandLine.arguments[2])! : UUID()
        let suite = "focuselle.first." + id.uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let url = dir.appendingPathComponent("guest.sqlite")
        defer {
            if !reopening {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: dir)
            }
        }
        let bundle = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/Focuselle.app")!
        let project = SupabaseAuthMock.project
        SupabaseAuthMock.reset()
        let memory = MemoryAccountSessionStore()
        func launch() -> AppState {
            AppState(defaults: defaults, storageURL: url, resourceBundle: bundle,
                     accountConfiguration: nil, supabaseProject: project,
                     cloudClient: SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self]),
                     accountSessionStore: memory,
                     accountSyncClient: AccountSyncClient(project: project, protocolClasses: [AccountSyncMock.self]))
        }
        let fixture = dir.appendingPathComponent("defaults.plist")
        if reopening {
            // The sandbox may deny cfprefsd writes. Replay only this test suite.
            let data = try Data(contentsOf: fixture)
            let values = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            defaults.setPersistentDomain(values, forName: suite)
            let state = launch()
            precondition(!state.showsInitialAccountAuth && !state.showsOnboarding && state.day.configured)
            precondition(state.goals.count == 1 && state.day.history.count == 1)
            precondition(state.day.history.first?.goalID == state.goals.first?.id)
            precondition(state.day.history.first?.loggedMinutes == 12)
            print("PASS fresh process reopened guest SQLite and defaults fixture")
            return
        }
        let now = Date()
        do {
            let state = launch()
            await state.account.restore()
            precondition(state.showsInitialAccountAuth && state.showsOnboarding && !state.dayError)
            precondition(!state.canNavigateWorkspace && !state.canTransferPlan && !state.canRequestNewActivity)
            precondition(!state.canContinuePlanTransfer(workspace:state.proWorkspaceGeneration))
        }
        do {
            let state = launch()
            precondition(state.showsInitialAccountAuth)
            state.finishAccountAuth(initial: true)
            precondition(!state.showsInitialAccountAuth && state.showsOnboarding)
            precondition(!state.canNavigateWorkspace && !state.canTransferPlan)
        }
        let goalID: String
        let legacyItem: Pastime
        do {
            let state = launch()
            precondition(!state.showsInitialAccountAuth && state.showsOnboarding)
            var draft = WelcomeDraft(day: state.day)
            precondition(draft.step == .tour)
            draft.advance()
            precondition(draft.step == .interests)
            draft.skip(day: state.day)
            draft.endMinutes = 1325
            draft.advance()
            draft.goal.title = "Прочитать книгу"
            goalID = draft.goal.id
            draft.advance()
            legacyItem = state.pastimes.first!
            let id = legacyItem.id
            draft.toggleHabit(id)
            draft.planned.insert(id)
            draft.linked.insert(id)
            draft.advance()
            precondition(draft.step == .reminders)
            draft.skip(day:state.day)
            precondition(draft.step == .preview)
            var malformed=draft;malformed.window=Int.max
            precondition(!state.finishOnboarding(malformed,now:now) && state.goals.isEmpty && !state.day.configured)
            precondition(!state.finishOnboarding(draft,now:now,workspace:UUID()) && state.goals.isEmpty)
            precondition(state.finishOnboarding(draft, now: now))
            precondition(!state.showsOnboarding && state.goals.map(\.id) == [goalID])
            precondition(state.canNavigateWorkspace && state.canTransferPlan && state.canRequestNewActivity)
            precondition(state.canContinuePlanTransfer(workspace:state.proWorkspaceGeneration))
            precondition(!state.canContinuePlanTransfer(workspace:UUID()))
            state.openAccountAuth()
            precondition(!state.canNavigateWorkspace && !state.canTransferPlan && !state.canRequestNewActivity)
            state.finishAccountAuth(initial:false)
            let plans = state.day.plans(on: now)
            precondition(plans.count == 1 && state.recordPlannedActivity(plans[0], minutes: 12, now: now))
        }
        do {
            let state = launch()
            precondition(!state.showsInitialAccountAuth && !state.showsOnboarding && state.day.configured)
            precondition(state.day.dayEndMinutes == 1325 && state.day.history.count == 1)
            precondition(state.day.history.first?.goalID == goalID && state.day.history.first?.loggedMinutes == 12)
            precondition(state.day.history.first?.planID == state.day.plans(on: now).first?.id)
        }
        let snapshot = defaults.persistentDomain(forName: suite)!
        try PropertyListSerialization.data(fromPropertyList: snapshot, format: .binary, options: 0)
            .write(to: fixture, options: .atomic)
        let child = Process()
        child.executableURL = Bundle.main.executableURL!
        child.arguments = ["--reopen", id.uuidString]
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationStatus == 0)
        print("PASS interrupted auth, skip, resume onboarding, linked first goal/plan and logged time survive reopen")
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: dir)
        do {
            let state = launch()
            let host = NSHostingView(rootView: FocuselleRoot(state: state))
            host.frame = NSRect(x: 0, y: 0, width: 760, height: 640)
            host.layoutSubtreeIfNeeded()
            precondition(state.showsInitialAccountAuth)
            await state.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
            precondition(state.account.session != nil && !state.account.offline)
            for _ in 0..<40 where state.showsInitialAccountAuth {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            precondition(!state.showsInitialAccountAuth && state.showsOnboarding)
            state.closeOnboarding()
            precondition(state.addTask(title: "guest"))
            let scope = SyncScope(project: project, session: state.account.session!)!
            for key in ["dayBook.v1.sync.", "dayBook.workspace.v2."].map({ $0 + scope.identifier }) {
                defaults.set("unreadable", forKey: key)
                precondition(!state.enableAccountSync(importExisting: true))
                precondition(defaults.string(forKey: key) == "unreadable" && state.tasks.map(\.title) == ["guest"])
                defaults.removeObject(forKey: key)
            }
            precondition(state.enableAccountSync(importExisting: false))
            try await AccountSyncTests.wait { state.accountSyncStatus == .synced }
            precondition(state.tasks.isEmpty && state.addTask(title: "account"))
            state.syncAccountNow()
            try await AccountSyncTests.wait { state.accountSyncStatus == .synced }
        }
        SupabaseAuthMock.networkUnavailable = true
        let requests = AccountSyncMock.requests
        for attempt in 0...1 {
            let state = launch()
            precondition(state.tasks.map(\.title) == ["guest"] && !state.showsOnboarding)
            await state.account.restore()
            try await AccountSyncTests.wait { state.accountSyncEnabled && state.account.offline }
            precondition(state.tasks.map(\.title) == ["account"])
            if attempt == 0 {
                precondition(state.recordUnplannedActivity(state.pastimes.first!, minutes: 8, entryID: UUID().uuidString))
            } else {
                precondition(state.day.history.count == 1 && state.day.history.first?.loggedMinutes == 8)
                await state.account.logout()
                try await AccountSyncTests.wait { !state.accountSyncEnabled }
                precondition(state.tasks.map(\.title) == ["guest"] && state.day.history.isEmpty)
            }
        }
        precondition(AccountSyncMock.requests == requests)
        print("PASS SwiftUI verified sign-in, skip welcome, offline restore/edit/reopen and logout isolation")
        let task = FocusTask(title: "Old task", plannedDay: LocalDay.string(now))
        let goal = PersonalGoal(title: "Old goal", taskIDs: [task.id])
        do {
            let store = try FocusStore(url: url)
            try store.saveTask(task)
            try store.saveGoal(goal)
        }
        defaults.removePersistentDomain(forName: suite)
        var legacy = DayBook()
        legacy.endHour = 24
        legacy.anchor = now
        legacy.queue = [legacyItem]
        defaults.set(try JSONEncoder().encode(legacy), forKey: "dayBook.v1")
        for _ in 0...1 {
            let state = launch()
            precondition(!state.showsOnboarding && !state.dayError && state.day.dayEndMinutes == 1440)
            let plans = state.day.plans(on: now)
            precondition(plans.count == 3 && Set(plans.map(\.id)).count == 3)
            precondition(state.day.goalAssignments?["legacy-task-" + task.id] == goal.id)
        }
        print("PASS legacy task, queue, goal links and midnight migrated exactly once")
        let broken = Data("{".utf8)
        defaults.set(broken, forKey: "dayBook.v1")
        precondition(launch().dayError && defaults.data(forKey: "dayBook.v1") == broken)
        defaults.set("unreadable", forKey: "dayBook.v1")
        precondition(launch().dayError && defaults.string(forKey: "dayBook.v1") == "unreadable")
        var unsafe=DayBook();unsafe.endHour=Int.max
        let validJSON=try JSONEncoder().encode(unsafe)
        defaults.set(validJSON,forKey:"dayBook.v1")
        precondition(launch().dayError && defaults.data(forKey:"dayBook.v1")==validJSON,
                     "Unsafe but syntactically valid JSON must be preserved without crash or migration")
        print("PASS unreadable and unsafe numeric defaults preserved")
        try await checkConnectedOnboarding(bundle:bundle)
    }

    /// New Mac login, explicit account storage selection before creating a
    /// goal. All credentials, remote data and app history are synthetic.
    private static func checkConnectedOnboarding(bundle:Bundle) async throws {
        SupabaseAuthMock.reset();AccountSyncMock.rows=[:];AccountSyncMock.requests=0;AccountSyncMock.version=3
        let suite="focuselle.connected-welcome."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:dir)}
        let tracker=ActivityTracker(defaults:defaults,url:dir.appendingPathComponent("apps.json"),
            source:{ActivitySample(date:Date(),uptime:0,status:"unknown",bundleID:nil)},systemEvents:false)
        defer{tracker.shutdown()}
        let project=SupabaseAuthMock.project
        let state=AppState(defaults:defaults,storageURL:dir.appendingPathComponent("guest.sqlite"),resourceBundle:bundle,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),activityTracker:tracker)
        state.language="ru"
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        state.finishAccountAuth(initial:true)
        precondition(state.showsOnboarding && !state.accountSyncEnabled && state.goals.isEmpty)
        let size=NSSize(width:820,height:620)
        let output=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/connected-welcome")
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let host=NSHostingView(rootView:FocuselleRoot(state:state).environment(\.colorScheme,.dark).frame(width:size.width,height:size.height))
        let window=NSWindow(contentRect:NSRect(origin:NSPoint(x:-5000,y:-5000),size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua);window.contentView=host;window.orderFront(nil)
        defer{window.orderOut(nil)}
        func capture(_ name:String) async throws {
            try await Task.sleep(for:.milliseconds(500));host.layoutSubtreeIfNeeded()
            guard let img=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:img)
            try img.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name))
        }
        try await capture("before.png")
        precondition(state.enableAccountSync(importExisting:false))
        try await AccountSyncTests.wait{state.accountSyncStatus == .synced}
        try await capture("connected.png")
        // A remote change of onboarding settings must not be overwritten by
        // a draft open before that update arrived.
        var stale=WelcomeDraft(day:state.day);stale.step = .preview;stale.goal.title="Старый черновик"
        var settings=state.day;settings.window = settings.window == 15 ? 30:15
        precondition(state.commitCalendarEdit(settings,workspace:state.proWorkspaceGeneration))
        precondition(!state.finishOnboarding(stale,workspace:state.proWorkspaceGeneration))
        let goalID:String
        var draft=WelcomeDraft(day:state.day)
        draft.step = .preview;draft.goal.title="Моя первая цель";goalID=draft.goal.id
        precondition(state.finishOnboarding(draft,workspace:state.proWorkspaceGeneration))
        state.syncAccountNow()
        try await AccountSyncTests.wait{state.accountSyncStatus == .synced}
        precondition(state.goals.first?.id==goalID && state.accountSyncEnabled)
        precondition(AccountSyncMock.rows.values.contains(where:{$0.values.contains(where:{$0.id==goalID})}))
        await state.account.logout()
        try await AccountSyncTests.wait{!state.accountSyncEnabled}
        precondition(state.goals.isEmpty,"First account goal must not leak into guest storage")
        print("PASS connected welcome: account selection before first goal, synced record and guest isolation")
    }
}
