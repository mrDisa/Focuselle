import Foundation
import AppKit

final class AccountSyncMock: URLProtocol {
    static var rows: [String: [SyncKey: SyncRecord]] = [:]
    static var requests = 0
    static var version = 3
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if request.url?.lastPathComponent == "focuselle_profile_v1" {
            client?.urlProtocol(self,didFailWithError:URLError(.unsupportedURL))
            return
        }
        let expected = SupabaseAuthMock.project.origin.appendingPathComponent("rest/v1/rpc/focuselle_workspace_exchange")
        let v3 = URL(string: expected.absoluteString + "_v3")!
        let v1 = SupabaseAuthMock.project.origin.appendingPathComponent("rest/v1/rpc/focuselle_sync_exchange")
        if (Self.version < 3 && request.url == v3) || (Self.version == 1 && request.url == expected) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url:request.url!, statusCode:404, httpVersion:nil,
                headerFields:["Content-Type":"application/json"])!, cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"code":"PGRST202"}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        precondition(request.url == (Self.version == 1 ? v1 : Self.version == 2 ? expected : v3) && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "apikey") == SupabaseAuthMock.project.publicKey)
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        let token = request.value(forHTTPHeaderField: "Authorization")!
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096); defer { buf.deallocate() }
            while stream.hasBytesAvailable { let n = stream.read(buf, maxLength: 4096); if n <= 0 { break }; body.append(buf, count: n) }
        }
        let requestBody = try! JSONDecoder().decode([String:[SyncRecord]].self, from: body)
        let mutations = requestBody["changes"] ?? (requestBody["focus_changes"]! + requestBody["day_changes"]!)
        precondition(Self.version != 1 || !mutations.contains { $0.kind.isDay })
        precondition(Self.version == 3 || !mutations.contains { $0.kind.isPro })
        Self.requests += 1
        var records = Self.rows[token] ?? [:]
        let conflicts = mutations.filter { change in
            if let remote = records[change.key] { return remote.revision != change.revision && remote.payload != change.payload }
            return change.revision != 0
        }.map(\.key)
        if conflicts.isEmpty {
            for change in mutations where records[change.key]?.payload != change.payload || records[change.key] == nil {
                records[change.key] = SyncRecord(kind: change.kind, id: change.id, payload: change.payload, revision: (records[change.key]?.revision ?? 0) + 1)
            }
            Self.rows[token] = records
        }
        let response = WorkspaceExchange(
            focus:SyncExchange(records:records.values.filter { !$0.kind.isDay },conflicts:conflicts.filter { !$0.kind.isDay }),
            day:SyncExchange(records:records.values.filter { $0.kind.isDay && !(Self.version < 3 && $0.kind.isPro) },conflicts:conflicts.filter { $0.kind.isDay }))
        let data = Self.version == 1 ? try! JSONEncoder().encode(response.focus) : try! JSONEncoder().encode(response)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
}

#if !PRO_FLOW_TESTS
@main
#endif
struct AccountSyncTests {
    @MainActor static func wait(line: Int = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<160 { if condition() { return }; try await Task.sleep(for: .milliseconds(50)) }
        precondition(condition(), "Sync did not reach expected state at test line \(line)")
    }
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-sync-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let suiteA = "focuselle.sync.tests.A.\(UUID().uuidString)", suiteB = "focuselle.sync.tests.B.\(UUID().uuidString)"
        let aDefaults = UserDefaults(suiteName: suiteA)!, bDefaults = UserDefaults(suiteName: suiteB)!
        defer { aDefaults.removePersistentDomain(forName: suiteA); bDefaults.removePersistentDomain(forName: suiteB) }
        let bundle = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/Focuselle.app")!
        let project = SupabaseAuthMock.project
        SupabaseAuthMock.reset(); AccountSyncMock.rows = [:]; AccountSyncMock.requests = 0
        let cloud = SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self])
        let api = AccountSyncClient(project: project, protocolClasses: [AccountSyncMock.self])
        let memoryA = MemoryAccountSessionStore(), memoryB = MemoryAccountSessionStore()
        let a = AppState(defaults: aDefaults, storageURL: temp.appendingPathComponent("A/guest.sqlite"), resourceBundle: bundle,
                         accountConfiguration: nil, supabaseProject: project, cloudClient: cloud, accountSessionStore: memoryA, accountSyncClient: api)
        let b = AppState(defaults: bDefaults, storageURL: temp.appendingPathComponent("B/guest.sqlite"), resourceBundle: bundle,
                         accountConfiguration: nil, supabaseProject: project, cloudClient: cloud, accountSessionStore: memoryB, accountSyncClient: api)
        a.closeOnboarding(); b.closeOnboarding()
        precondition(a.addTask(title: "Guest A task")); precondition(b.addTask(title: "Guest B private"))
        let task = a.tasks.first!, goal = PersonalGoal(title: "A goal", taskIDs: [task.id], applicationIDs: ["private.application"], siteHosts: ["private.example"])
        precondition(a.saveGoal(goal)); a.recordProfileVisit()
        let guestA = try FocusStore(url: temp.appendingPathComponent("A/guest.sqlite"))
        try guestA.recordGoalTime(id: FocusSession.newGoalTimeID(), goalID: goal.id, minutes: 5, date: Date().addingTimeInterval(-86_400))
        // Guest never transfers automatically, even after verified login.
        await a.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
        await b.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
        precondition(a.account.session != nil && b.account.session != nil)
        precondition(!a.accountSyncEnabled && !b.accountSyncEnabled && AccountSyncMock.requests == 0)
        a.day.proGoalPreferences = [.init(id:goal.id, priority:1)]
        precondition(a.enableAccountSync(importExisting: true))
        precondition(a.day.proGoalPreferences?.isEmpty != false && !a.hasPro)
        try await wait { a.accountSyncStatus == .synced }
        precondition(a.accountCalendarSyncAvailable == true)
        precondition(a.tasks.count == 1 && a.goals.count == 1 && a.sessions.count == 1)
        precondition(a.goals[0].applicationIDs.isEmpty && a.goals[0].siteHosts.isEmpty)
        precondition(b.enableAccountSync(importExisting: false))
        try await wait { b.accountSyncStatus == .synced && b.tasks.count == 1 }
        precondition(b.tasks[0].id == task.id && b.goals[0].id == goal.id && b.sessions.count == 1)
        precondition(!b.profileVisitDays.isEmpty && b.dailyGoalPlans.contains { $0.day < LocalDay.string(.now) })
        precondition(try! guestA.tasks().map(\.id) == [task.id] && guestA.goals().first?.applicationIDs == ["private.application"])
        if CommandLine.arguments.contains("--calendar-time-boundary") {
            calendarTimeBoundary(a)
            return
        }
        if CommandLine.arguments.contains("--manual-calendar") {
            try await manualCalendar(a, b, goal: goal)
            SupabaseAuthMock.networkUnavailable = true
            defer { SupabaseAuthMock.networkUnavailable = false }
            let reopened = AppState(defaults: aDefaults, storageURL: temp.appendingPathComponent("A/guest.sqlite"),
                resourceBundle: bundle, accountConfiguration: nil, supabaseProject: project,
                cloudClient: cloud, accountSessionStore: memoryA, accountSyncClient: api)
            await reopened.account.restore()
            try await wait { reopened.accountSyncEnabled && reopened.account.offline }
            precondition(reopened.day.dayEndMinutes == 1080 && reopened.day.history.count == 2)
            precondition(reopened.day.activityPlans?.filter { $0.completedAt != nil }.count == 2)
            precondition(reopened.day.activityPlans?.contains { $0.startMinute == 1425 } == true)
            print("PASS offline AppState reopen with historical, completed and late plans")
            return
        }
        // DayBook plans on two devices merge into the same account.
        let item=Pastime(id:"custom-test",category:"work",minutes:30,energy:1,resource:"none",name:"Cross-device")
        let pa=ActivityPlan(item:item,day:LocalDay.string(Date()),startMinute:540)
        let pb=ActivityPlan(item:item,day:LocalDay.string(Date()),startMinute:600)
        a.day.own.append(item); a.day.activityPlans?.append(pa)
        precondition(a.accountSyncStatus == .syncing, "Pending plan must not show as synced")
        // Device B still has the old snapshot. Wait for A's actual server commit
        // before sending B's independent plan, rather than racing the debounce.
        try await wait { a.accountSyncStatus == .synced && AccountSyncMock.rows["Bearer test_access_token"]?[SyncKey(kind: .plan, id: pa.id)]?.payload != nil }
        b.day.own.append(item); b.day.activityPlans?.append(pb)
        b.syncAccountNow()
        try await wait { b.accountSyncStatus == .synced && b.day.activityPlans?.contains(where:{$0.id==pa.id})==true }
        a.syncAccountNow()
        try await wait { a.accountSyncStatus == .synced && a.day.activityPlans?.contains(where:{$0.id==pb.id})==true }
        a.day.setHabit(item.id,enabled:true)
        try await wait { a.accountSyncStatus == .synced }
        b.syncAccountNow()
        try await wait { b.accountSyncStatus == .synced && b.day.habitIDs?.contains(item.id)==true }
        // Storage sync is free. Feature access is verified separately.
        let template = ProTemplates.Template(id:UUID().uuidString, name:"Morning", items:[.init(item:item, startMinute:540, goalID:goal.id)])
        let pref = ProGoalPreference(id:goal.id, priority:3, deadlineDay:"2027-01-03")
        a.day.proTemplates = [template]
        a.day.proGoalPreferences = [pref]
        try await wait { a.accountSyncStatus == .synced }
        b.syncAccountNow()
        try await wait { b.accountSyncStatus == .synced && b.day.proTemplates == [template] }
        precondition(!b.hasPro && b.day.proGoalPreferences == [pref])
        AccountSyncMock.version = 2
        a.day.proTemplates?[0].name = "Pending"
        a.day.favorites.insert(item.id)
        try await wait { a.accountSyncStatus == .idle }
        precondition(a.accountCalendarSyncAvailable == true && a.day.proTemplates?.first?.name == "Pending")
        b.syncAccountNow()
        try await wait { b.accountSyncStatus == .synced && b.day.favorites.contains(item.id) }
        precondition(b.day.proTemplates == [template])
        AccountSyncMock.version = 1
        a.day.hidden.insert(item.id)
        try await wait { a.accountSyncStatus == .idle }
        precondition(a.accountCalendarSyncAvailable == false && a.day.hidden.contains(item.id) && a.day.proTemplates?.first?.name == "Pending")
        AccountSyncMock.version = 3
        a.syncAccountNow()
        try await wait { a.accountSyncStatus == .synced }
        b.day.proTemplates?[0].name = "Conflict"
        b.day.proGoalPreferences?[0].priority = 2
        try await wait { b.accountSyncStatus == .conflict }
        precondition(b.accountSyncConflictCount == 1 && b.resolveAccountSyncConflict(keepingLocal:false))
        try await wait { b.accountSyncStatus == .synced && b.day.proTemplates?.first?.name == "Pending" }
        precondition(b.day.proGoalPreferences?.first?.priority == 2 && b.day.hidden.contains(item.id))
        b.day.proTemplates = []
        try await wait { b.accountSyncStatus == .synced }
        a.syncAccountNow()
        try await wait { a.accountSyncStatus == .synced && a.day.proTemplates == [] }
        precondition(a.day.proGoalPreferences?.first?.priority == 2)
        // Same-record simultaneous edit from stale devices must surface conflict.
        var updateA = a.goals[0]; updateA.title = "Remote A"; precondition(a.saveGoal(updateA))
        try await wait { a.accountSyncStatus == .synced && AccountSyncMock.rows["Bearer test_access_token"]?[SyncKey(kind: .goal,id: goal.id)]?.payload?.contains("Remote A") == true }
        var updateB = b.goals[0]; updateB.title = "Local B"; precondition(b.saveGoal(updateB))
        try await wait { b.accountSyncStatus == .conflict }
        precondition(b.goals[0].title == "Local B" && b.accountSyncConflictCount == 1)
        precondition(b.resolveAccountSyncConflict(keepingLocal: false))
        try await wait { b.accountSyncStatus == .synced && b.goals[0].title == "Remote A" }
        // A stale device creates a child + an explicit recorded-time entry while
        // the other device deletes their parent. Do not lose either local row to
        // SQLite's FK cascade; require explicit local-vs-remote decision.
        let bScope = SyncScope(project: project, session: b.account.session!)!
        let bAccountStore = try FocusStore(url: bScope.databaseURL(near: temp.appendingPathComponent("B/guest.sqlite")))
        let child = Subtask(taskID: task.id, title: "Unsynced child")
        try bAccountStore.saveSubtask(child)
        try bAccountStore.recordTaskTime(taskID: task.id, totalSeconds: 120, goal: b.goals[0], complete: false)
        a.deleteTask(a.tasks[0])
        try await wait { a.accountSyncStatus == .synced && AccountSyncMock.rows["Bearer test_access_token"]?[SyncKey(kind:.task,id:task.id)]?.payload == nil }
        b.syncAccountNow(); try await wait { b.accountSyncStatus == .conflict }
        precondition(b.accountSyncConflictCount >= 3)
        precondition(try! bAccountStore.tasks().first?.id == task.id && bAccountStore.subtasks(taskID: task.id).first?.id == child.id)
        precondition(try! bAccountStore.sessions().contains { $0.taskID == task.id && $0.focusSeconds == 120 })
        precondition(b.resolveAccountSyncConflict(keepingLocal: true))
        try await wait { b.accountSyncStatus == .synced && AccountSyncMock.rows["Bearer test_access_token"]?[SyncKey(kind:.task,id:task.id)]?.payload != nil }
        a.syncAccountNow(); try await wait { a.accountSyncStatus == .synced && a.tasks.first?.id == task.id }
        precondition(a.sessions.contains { $0.focusSeconds == 120 })
        a.deleteTask(a.tasks[0]); try await wait { a.accountSyncStatus == .synced && AccountSyncMock.rows["Bearer test_access_token"]?[SyncKey(kind: .task,id: task.id)]?.payload == nil }
        b.syncAccountNow(); try await wait { b.accountSyncStatus == .synced && b.tasks.isEmpty }
        precondition(b.goals[0].taskIDs.isEmpty && b.sessions.count == 2)
        // Guest datasets are restored exactly, not mixed with account records.
        let previous = b.proWorkspaceGeneration
        b.openPro()
        b.disableAccountSync()
        precondition(b.accountCalendarSyncAvailable == nil)
        precondition(b.proSheet == nil && b.proWorkspaceGeneration != previous)
        precondition(b.day.proGoalPreferences == nil && b.day.proTemplates == nil)
        precondition(!b.accountSyncEnabled && b.tasks.map(\.title) == ["Guest B private"] && b.goals.isEmpty)
        let corruptKey = "dayBook.v1.sync." + bScope.identifier
        bDefaults.set(Data("not-json".utf8), forKey: corruptKey)
        precondition(!b.enableAccountSync(importExisting: false))
        precondition(!b.accountSyncEnabled && b.tasks.map(\.title) == ["Guest B private"] && bDefaults.data(forKey: corruptKey) == Data("not-json".utf8))
        bDefaults.removeObject(forKey: corruptKey)
        await a.account.logout(); try await wait { !a.accountSyncEnabled }
        precondition(a.tasks.map(\.title) == ["Guest A task"] && a.goals.first?.applicationIDs == ["private.application"])
        precondition(a.day.proGoalPreferences?.first?.priority == 1)
        let otherID = UUID().uuidString.lowercased()
        SupabaseAuthMock.handler = { request, _ in
            var user = SupabaseAuthMock.user(provider:"email")
            user["id"] = otherID
            if request.url?.lastPathComponent == "user" { return (200, SupabaseAuthMock.json(user)) }
            return (200, SupabaseAuthMock.json(["access_token":"other_access_token","refresh_token":"refresh_other_1",
                "token_type":"bearer","expires_at":Date().timeIntervalSince1970 + 3600,"user":user]))
        }
        await a.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        precondition(a.account.session?.account.id.lowercased() == otherID)
        precondition(a.enableAccountSync(importExisting:false))
        try await wait { a.accountSyncStatus == .synced }
        precondition(a.goals.isEmpty && a.day.proGoalPreferences == [] && a.day.proTemplates == [] && a.day.own.isEmpty)
        a.disableAccountSync()
        SupabaseAuthMock.reset()
        let key = SyncKey(kind: .goal, id: goal.id)
        let sent = SyncRecord(kind: .goal,id: goal.id,payload:"before",revision:1), local = SyncRecord(kind:.goal,id:goal.id,payload:"local",revision:1)
        let remote = SyncRecord(kind:.goal,id:goal.id,payload:nil,revision:2)
        precondition(SyncMerge.concurrentConflicts(sent:[key:sent],current:[key:local],latest:[key:remote]) == [key])
        precondition(SyncMerge.concurrentConflicts(sent:[key:sent],current:[key:local],latest:[key:sent]).isEmpty)
        print("PASS: v1/v2 fallback, v3 templates/preferences CAS and deletion, guest and two accounts, native AppState two-device tasks/goals/sessions/visits/day snapshots, explicit import, passive privacy, CAS conflict resolution, tombstones, account disable/logout isolation and concurrent edit detection")
    }
    @MainActor static func manualCalendar(_ a: AppState, _ b: AppState, goal: PersonalGoal) async throws {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: Date())!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let today = LocalDay.string(now)
        var failures = [String]()
        func check(_ ok: Bool, _ label: String) {
            if !ok { failures.append(label) }
        }
        a.openPlanner()
        a.day.dayEndMinutes = 1080
        b.day.dayEndMinutes = 1020
        // These plans were created at 07:00, before their slots. At 20:00
        // the morning slot must still round-trip, without enabling backdating.
        let morning = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: now)!
        func quick(_ date: Date, _ minute: Int, _ title: String) -> ActivityPlan {
            let result = CalendarQuickPlan.make(name: title, selectedID: nil, start: minute, end: minute + 15,
                date: date, book: a.day, items: a.pastimes, now: morning, title: a.title)!
            a.day = result.book
            precondition(a.link(result.plan.item, to: goal.id, replacing: a.day.goalAssignments?[result.plan.item.id], workspace: a.proWorkspaceGeneration))
            return result.plan
        }
        let early = quick(now, 480, "Утро")
        let evening = quick(now, 1200, "Вечер")
        let late = quick(tomorrow, 1425, "До полуночи")
        let export = try SharedPlan.read(SharedPlan.export(from: a.day, today: today))
        let preview = try export.preview(for: b.day, catalog: b.catalog, today: today)
        check(preview.conflicts == 0 && preview.additions.count == 3, "cutoff import")
        let imported = preview.applying(to: b.day)
        let again = try export.preview(for: imported, catalog: b.catalog, today: today)
        check(again.duplicates == 3 && imported.dayEndMinutes == 1020, "repeat import")
        var occupied = b.day
        occupied.dayEndMinutes = 1440
        var done = early
        done.id = UUID().uuidString
        done.completedAt = now
        occupied.activityPlans = [done]
        occupied.active = DayEntry(item: evening.item, start: now, end: now.addingTimeInterval(900))
        let busy = try export.preview(for: occupied, catalog: b.catalog, today: today)
        check(busy.additions == [late] && busy.conflicts == 2, "completed and active import overlap")
        var overflow = late
        overflow.startMinute = 1426
        var invalid = a.day
        invalid.activityPlans = [overflow]
        check((try? DayCloudCodec.snapshot(invalid)) == nil, "sync past midnight")
        let disk = try JSONDecoder().decode(DayBook.self, from: JSONEncoder().encode(a.day))
        precondition(disk.plans(on: tomorrow) == [late] && disk.dayEndMinutes == 1080)
        var todayBook = disk
        let agenda = DayAgenda(todayBook, date: now, now: now)
        check(agenda.current?.id == evening.id && agenda.missed.map(\.id) == [early.id], "late Today")
        let before = DayAgenda(todayBook, date: now, now: now.addingTimeInterval(-1800))
        precondition(before.upcoming == [evening] && before.missed == [early] && before.freeNow == 0)
        check(agenda.freeNow == 0 && agenda.gaps.isEmpty && todayBook.remaining(now) == 0, "automatic cutoff")
        check(!todayBook.beginTodayChoice(evening.item, now: now), "unplanned cutoff")
        if todayBook.beginTodayChoice(evening.item, now: now, planID: evening.id, alignToMinute: true) {
            precondition(!todayBook.recordPlan(evening.id, minutes: 15, goalID: nil, now: now))
            todayBook.finish(now.addingTimeInterval(900))
            todayBook.finish(now.addingTimeInterval(1800))
            precondition(todayBook.history.count == 1 && todayBook.history.first?.duration == 900)
            precondition(!todayBook.recordPlan(evening.id, minutes: 15, goalID: nil, now: now))
            precondition(todayBook.dayEndMinutes == 1080)
            precondition(!todayBook.beginTodayChoice(evening.item, now: now, planID: evening.id, alignToMinute: true))
        } else { failures.append("explicit late start") }
        try await wait { a.accountSyncStatus == .synced }
        b.syncAccountNow()
        try await wait { b.accountSyncStatus == .synced && b.day.activityPlans?.count == 3 }
        precondition(b.day.plans(on: tomorrow) == [late] && b.day.dayEndMinutes == 1020)
        for (index, plan) in [early, evening].enumerated() {
            precondition(a.recordPlannedActivity(plan, minutes: 15, now: now))
            precondition(!a.recordPlannedActivity(plan, minutes: 15, now: now))
            // Older clients used a random entry ID. Mixed versions must also
            // resolve the plan and the linked completion as a single choice.
            if index == 0 { a.day.history[0].id = UUID().uuidString }
            try await wait { a.accountSyncStatus == .synced }
            precondition(b.recordPlannedActivity(plan, minutes: 12, now: index == 1 ? now : now.addingTimeInterval(60)))
            try await wait { b.accountSyncStatus == .conflict || b.accountSyncStatus == .synced }
            precondition(b.accountSyncStatus == .conflict, "Different minutes must conflict even for identical completion timestamps")
            precondition(b.resolveAccountSyncConflict(keepingLocal: index == 1))
            try await wait { b.accountSyncStatus == .synced }
            a.syncAccountNow()
            try await wait { a.accountSyncStatus == .synced }
            for state in [a,b] {
                let rows = state.day.history.filter { $0.planID == plan.id }
                check(rows.count == 1 && rows.first?.loggedMinutes == (index == 1 ? 12 : 15), "double completion \(index)")
            }
        }
        let remaining = try SharedPlan.read(SharedPlan.export(from: a.day, today: today))
        precondition(remaining.plans == [late])
        a.disableAccountSync()
        precondition(a.enableAccountSync(importExisting: false))
        try await wait { a.accountSyncStatus == .synced }
        check(a.day.dayEndMinutes == 1080 && a.day.plans(on: tomorrow) == [late], "cache reopen")
        check(a.day.history.count == 2 && a.goalProgressSessions.filter { $0.id.hasPrefix("manual-activity-") }
            .reduce(0) { $0 + $1.focusSeconds } == 27 * 60, "goal minutes")
        precondition(failures.isEmpty, "Calendar regressions: \(failures)")
        print("PASS manual calendar, full-day transfer, active/completed, two mock devices, both conflict choices, cache and goal totals")
    }

    @MainActor static func calendarTimeBoundary(_ state: AppState) {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: Date())!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        state.day.dayEndMinutes = 1080
        let late = CalendarQuickPlan.make(name: "До полуночи", selectedID: nil, start: 1425, end: 1440,
            date: tomorrow, book: state.day, items: state.pastimes, now: now, title: state.title)!
        state.day = late.book
        var failures = [String]()
        func check(_ ok: Bool, _ label: String) {
            if !ok { failures.append(label) }
        }
        let partial = now.addingTimeInterval(15 * 60 + 1)
        func allowed(_ minute: Int, on date: Date) -> Bool {
            CalendarQuickPlan.make(name: "Проверка", selectedID: nil, start: minute, end: minute + 15,
                date: date, book: state.day, items: state.pastimes, now: partial, title: state.title) != nil
        }
        check(!allowed(600, on: now) && !allowed(1215, on: now), "backdated quick creation")
        check(allowed(1216, on: now) && allowed(0, on: tomorrow), "rounded current minute and future midnight")
        check(PlannerCalendarGeometry.moved(late.plan, in: state.day, to: now, minute: 600, now: partial) == nil,
              "backdated move")
        check(PlannerCalendarGeometry.moved(late.plan, in: state.day, to: now, minute: 1216, now: partial)?.id == late.plan.id,
              "future move after cutoff")
        precondition(failures.isEmpty, "Calendar time regressions: \(failures)")
        print("PASS quick creation and move reject past time, round up current minute, allow future midnight")
    }
}
