import Foundation
import AppKit

final class AccountSyncMock: URLProtocol {
    static var rows: [String: [SyncKey: SyncRecord]] = [:]
    static var requests = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let expected = SupabaseAuthMock.project.origin.appendingPathComponent("rest/v1/rpc/focuselle_sync_exchange")
        precondition(request.url == expected && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "apikey") == SupabaseAuthMock.project.publicKey)
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        let token = request.value(forHTTPHeaderField: "Authorization")!
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096); defer { buf.deallocate() }
            while stream.hasBytesAvailable { let n = stream.read(buf, maxLength: 4096); if n <= 0 { break }; body.append(buf, count: n) }
        }
        let mutations = try! JSONDecoder().decode([String:[SyncRecord]].self, from: body)["changes"]!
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
        let data = try! JSONEncoder().encode(SyncExchange(records: Array(records.values), conflicts: conflicts))
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: expected, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct AccountSyncTests {
    @MainActor static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<160 { if condition() { return }; try await Task.sleep(for: .milliseconds(50)) }
        precondition(condition(), "Sync did not reach expected state")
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
        precondition(a.enableAccountSync(importExisting: true))
        try await wait { a.accountSyncStatus == .synced }
        precondition(a.tasks.count == 1 && a.goals.count == 1 && a.sessions.count == 1)
        precondition(a.goals[0].applicationIDs.isEmpty && a.goals[0].siteHosts.isEmpty)
        precondition(b.enableAccountSync(importExisting: false))
        try await wait { b.accountSyncStatus == .synced && b.tasks.count == 1 }
        precondition(b.tasks[0].id == task.id && b.goals[0].id == goal.id && b.sessions.count == 1)
        precondition(!b.profileVisitDays.isEmpty && b.dailyGoalPlans.contains { $0.day < LocalDay.string(.now) })
        precondition(try! guestA.tasks().map(\.id) == [task.id] && guestA.goals().first?.applicationIDs == ["private.application"])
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
        b.disableAccountSync()
        precondition(!b.accountSyncEnabled && b.tasks.map(\.title) == ["Guest B private"] && b.goals.isEmpty)
        let corruptKey = "dayBook.v1.sync." + bScope.identifier
        bDefaults.set(Data("not-json".utf8), forKey: corruptKey)
        precondition(!b.enableAccountSync(importExisting: false))
        precondition(!b.accountSyncEnabled && b.tasks.map(\.title) == ["Guest B private"] && bDefaults.data(forKey: corruptKey) == Data("not-json".utf8))
        bDefaults.removeObject(forKey: corruptKey)
        await a.account.logout(); try await wait { !a.accountSyncEnabled }
        precondition(a.tasks.map(\.title) == ["Guest A task"] && a.goals.first?.applicationIDs == ["private.application"])
        let key = SyncKey(kind: .goal, id: goal.id)
        let sent = SyncRecord(kind: .goal,id: goal.id,payload:"before",revision:1), local = SyncRecord(kind:.goal,id:goal.id,payload:"local",revision:1)
        let remote = SyncRecord(kind:.goal,id:goal.id,payload:nil,revision:2)
        precondition(SyncMerge.concurrentConflicts(sent:[key:sent],current:[key:local],latest:[key:remote]) == [key])
        precondition(SyncMerge.concurrentConflicts(sent:[key:sent],current:[key:local],latest:[key:sent]).isEmpty)
        print("PASS: native AppState two-device tasks/goals/sessions/visits/day snapshots, explicit import, passive privacy, CAS conflict resolution, tombstones, account disable/logout isolation and concurrent edit detection")
    }
}
