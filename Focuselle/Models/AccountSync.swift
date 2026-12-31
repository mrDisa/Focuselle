import Foundation

/// Synced working records only. No passive browser/app history, app/site rules,
/// credentials, or live timer state ever enter this protocol.
struct SyncKey: Hashable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case task, subtask, goal, session, visit, goalDay
        case activity, plan, entry, habit, habitCheck, assignment, favorite, hidden, focusLink, proGoalPreference, proTemplate
        var isPro: Bool { self == .proTemplate || self == .proGoalPreference }
        var isDay: Bool {
            switch self {
            case .activity, .plan, .entry, .habit, .habitCheck, .assignment, .favorite, .hidden, .focusLink, .proTemplate, .proGoalPreference: return true
            default: return false
            }
        }
    }
    let kind: Kind
    let id: String
}
struct SyncRecord: Codable, Equatable {
    let kind: SyncKey.Kind
    let id: String
    let payload: String? // nil is a durable deletion tombstone on the server
    let revision: Int
    var key: SyncKey { SyncKey(kind: kind, id: id) }
}
struct SyncExchange: Codable {
    let records: [SyncRecord]
    let conflicts: [SyncKey]
}
struct WorkspaceExchange: Codable {
    let focus: SyncExchange
    let day: SyncExchange
}
enum AccountSyncStatus: Equatable {
    case disabled, idle, syncing, synced, offline, conflict, unavailable, localFailure
}
enum SyncFailure: Error { case invalid, unavailable }

#if os(macOS) && !ACCOUNT_SYNC_MODEL_TEST
struct SyncScope: Equatable {
    let projectHost: String
    let accountID: String
    init?(project: SupabaseProject, session: AccountSession) {
        guard let host = project.origin.host, let id = UUID(uuidString: session.account.id) else { return nil }
        projectHost = host; accountID = id.uuidString.lowercased()
    }
    var identifier: String { projectHost + "." + accountID }
    func databaseURL(near guest: URL) -> URL {
        guest.deletingLastPathComponent().appendingPathComponent("account-sync", isDirectory: true)
            .appendingPathComponent(projectHost, isDirectory: true).appendingPathComponent(accountID, isDirectory: true)
            .appendingPathComponent("focuselle.sqlite")
    }
}

#endif

/// Canonical encoding avoids false conflicts from dictionary or set ordering.
struct SyncCodec {
    static let maxRows = 10_000
    static let maxPayload = 100_000
    static let maxExchangeBytes = 8_000_000
    static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(value)
        guard data.count <= maxPayload else { throw SyncFailure.invalid }
        return String(decoding: data, as: UTF8.self)
    }
    static func decode<T: Decodable>(_ type: T.Type, _ raw: String) throws -> T {
        guard raw.utf8.count <= maxPayload else { throw SyncFailure.invalid }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(type, from: Data(raw.utf8))
    }
    static func map(_ records: [SyncRecord], remote: Bool) throws -> [SyncKey: SyncRecord] {
        guard records.count <= maxRows else { throw SyncFailure.invalid }
        var result: [SyncKey: SyncRecord] = [:]
        for record in records {
            guard record.revision >= (remote ? 1 : 0), record.revision <= 2_000_000_000,
                  record.id.utf8.count <= 160, !record.id.isEmpty, result[record.key] == nil else { throw SyncFailure.invalid }
            if let payload = record.payload { try validate(record.key, payload) }
            result[record.key] = record
        }
        return result
    }
    static func same(_ a: String?, _ b: String?) -> Bool {
        if a == b { return true }
        guard let a, let b,
              let leftObject = try? JSONSerialization.jsonObject(with: Data(a.utf8), options: .fragmentsAllowed),
              let rightObject = try? JSONSerialization.jsonObject(with: Data(b.utf8), options: .fragmentsAllowed),
              let left = leftObject as? NSObject else { return false }
        return left.isEqual(rightObject)
    }
    static func validate(_ key: SyncKey, _ raw: String) throws {
        func validID(_ value: String) -> Bool { UUID(uuidString: value) != nil }
        func day(_ value: String) -> Bool {
            guard value.utf8.count == 10, let date = LocalDay.date(value, timeZone: TimeZone(secondsFromGMT: 0)!) else { return false }
            return LocalDay.string(date, timeZone: TimeZone(secondsFromGMT: 0)!) == value
        }
        func instant(_ date: Date) -> Bool { date.timeIntervalSince1970.isFinite && (-2_208_988_800...7_258_118_400).contains(date.timeIntervalSince1970) }
        func title(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 10_000 }
        switch key.kind {
        case .task:
            let item = try decode(FocusTask.self, raw)
            guard item.id == key.id, validID(item.id), title(item.title), day(item.plannedDay),
                  (1...100_000).contains(item.estimate), (-1_000_000_000...1_000_000_000).contains(item.sortOrder),
                  item.completedAt.map(instant) ?? true, item.details.utf8.count <= 80_000 else { throw SyncFailure.invalid }
        case .subtask:
            let item = try decode(Subtask.self, raw)
            guard item.id == key.id, validID(item.id), validID(item.taskID), title(item.title), (-1_000_000_000...1_000_000_000).contains(item.sortOrder) else { throw SyncFailure.invalid }
        case .goal:
            let item = try decode(SyncGoal.self, raw)
            guard item.id == key.id, validID(item.id), title(item.title), PersonalGoal.Period(rawValue: item.period) != nil,
                  (1...10080).contains(item.targetMinutes), item.taskIDs.allSatisfy(validID),
                  item.taskIDs == Array(Set(item.taskIDs)).sorted() else { throw SyncFailure.invalid }
        case .session:
            let item = try decode(FocusSession.self, raw)
            let validSessionID = validID(item.id) || ["manual-task-", "manual-goal-"].contains {
                item.id.hasPrefix($0) && validID(String(item.id.dropFirst($0.count)))
            }
            guard item.id == key.id, validSessionID, item.endedAt >= item.startedAt, instant(item.startedAt), instant(item.endedAt), day(item.localDay),
                  ["completed", "interrupted"].contains(item.status), item.focusSeconds.isFinite,
                  (0...60_000_000).contains(item.focusSeconds), item.taskID.map(validID) ?? true,
                  item.goalID.map(validID) ?? true, item.focusSpans?.allSatisfy({ $0.end >= $0.start && instant($0.start) && instant($0.end) }) ?? true,
                  item.legacyFocusSeconds.map({ $0.isFinite && (0...60_000_000).contains($0) }) ?? true,
                  item.taskTitle.map({ $0.utf8.count <= 10_000 }) ?? true, item.goalTitle.map({ $0.utf8.count <= 10_000 }) ?? true,
                  item.timeZoneID.utf8.count <= 128 else { throw SyncFailure.invalid }
        case .visit:
            guard try decode(String.self, raw) == key.id, day(key.id) else { throw SyncFailure.invalid }
        case .goalDay:
            let item = try decode(DailyGoalPlan.self, raw)
            guard key.id == item.day + "." + item.goalID, day(item.day), validID(item.goalID), title(item.title),
                  item.targetSeconds.isFinite, (0.000001...604800).contains(item.targetSeconds), item.seconds.isFinite, (0...60_000_000).contains(item.seconds) else { throw SyncFailure.invalid }
        case .activity, .plan, .entry, .habit, .habitCheck, .assignment, .favorite, .hidden, .focusLink, .proTemplate, .proGoalPreference:
            try DayCloudCodec.validate(key, raw)
        }
    }
}
struct SyncGoal: Codable {
    let id: String
    let title: String
    let period: String
    let targetMinutes: Int
    let taskIDs: [String]
    init(_ goal: PersonalGoal) {
        id = goal.id; title = goal.title; period = goal.period.rawValue
        targetMinutes = goal.targetMinutes; taskIDs = goal.taskIDs.sorted()
    }
}

/// Compare each record against the known server revision; absence is a tombstone,
/// not a blind deletion. A concurrent local edit is never replaced by a response.
enum SyncMerge {
    static func changes(local: [SyncKey: SyncRecord], base: [SyncKey: SyncRecord], now: Date = .now) -> [SyncRecord] {
        let today = LocalDay.string(now)
        return Set(local.keys).union(base.keys).compactMap { key in
            if key.kind == .goalDay && String(key.id.prefix(10)) >= today { return nil }
            let payload = local[key]?.payload
            guard !SyncCodec.same(payload, base[key]?.payload) else { return nil }
            return SyncRecord(kind: key.kind, id: key.id, payload: payload, revision: base[key]?.revision ?? 0)
        }.sorted { ($0.kind.rawValue, $0.id) < ($1.kind.rawValue, $1.id) }
    }
    static func concurrentConflicts(sent: [SyncKey: SyncRecord], current: [SyncKey: SyncRecord], latest: [SyncKey: SyncRecord], now: Date = .now) -> Set<SyncKey> {
        let today = LocalDay.string(now)
        return Set(Set(sent.keys).union(current.keys).union(latest.keys).filter { key in
            if key.kind == .goalDay && String(key.id.prefix(10)) >= today { return false }
            let old = sent[key]?.payload, local = current[key]?.payload, remote = latest[key]?.payload
            return !SyncCodec.same(local, old) && !SyncCodec.same(remote, old) && !SyncCodec.same(local, remote)
        })
    }
    /// A remote task deletion also affects its subtasks and recorded references.
    /// If one of those records was edited locally, do not advance the checkpoint
    /// or let SQLite's FK cascade quietly erase that work. Both related records
    /// must be part of the explicit conflict decision.
    static func dependencyConflicts(base: [SyncKey: SyncRecord], current: [SyncKey: SyncRecord], desired: [SyncKey: SyncRecord]) throws -> Set<SyncKey> {
        var conflicts = Set<SyncKey>()
        for (key, value) in current where !SyncCodec.same(value.payload, base[key]?.payload) {
            guard let raw = value.payload else { continue }
            let parents: [SyncKey]
            switch key.kind {
            case .subtask:
                parents = [SyncKey(kind: .task, id: try SyncCodec.decode(Subtask.self, raw).taskID)]
            case .session:
                let session = try SyncCodec.decode(FocusSession.self, raw)
                parents = [session.taskID.map { SyncKey(kind: .task, id: $0) },
                           session.goalID.map { SyncKey(kind: .goal, id: $0) }].compactMap { $0 }
            case .goal:
                parents = try SyncCodec.decode(SyncGoal.self, raw).taskIDs.map { SyncKey(kind: .task, id: $0) }
            default: continue
            }
            for parent in parents where current[parent]?.payload != nil && desired[parent]?.payload == nil {
                conflicts.insert(key); conflicts.insert(parent)
            }
        }
        return conflicts
    }
    static func merge(sent: [SyncKey: SyncRecord], current: [SyncKey: SyncRecord],
                      latest: [SyncKey: SyncRecord]) -> [SyncKey: SyncRecord] {
        var result = current
        for key in Set(sent.keys).union(current.keys).union(latest.keys) where SyncCodec.same(sent[key]?.payload, current[key]?.payload) {
            if let value = latest[key], value.payload != nil { result[key] = value }
            else { result.removeValue(forKey: key) }
        }
        return result
    }
}

// Native authentication/network and SQLite adapter remain macOS-only. The
// exact record validation and merge engines above/below are portable.
#if os(macOS) && !ACCOUNT_SYNC_MODEL_TEST
final class AccountSyncClient {
    private let project: SupabaseProject
    private let network: URLSession
    init(project: SupabaseProject, protocolClasses: [AnyClass]? = nil) {
        self.project = project
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.urlCache = nil; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 30
        if let protocolClasses { config.protocolClasses = protocolClasses }
        network = URLSession(configuration: config, delegate: AccountRedirectGuard(), delegateQueue: nil)
    }
    deinit { network.invalidateAndCancel() }
    func exchangeProfile(_ cache: ProfileCache, session: AccountSession) async throws -> ProfileVersion {
        struct Input: Encodable { let expected: Int; let proposed: ProfileCustomization? }
        let url = project.origin.appendingPathComponent("rest/v1/rpc/focuselle_profile_v1")
        var request = URLRequest(url:url)
        request.httpMethod = "POST"
        request.setValue("Bearer "+session.token,forHTTPHeaderField:"Authorization")
        request.setValue(project.publicKey,forHTTPHeaderField:"apikey")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(Input(expected:cache.local.revision,proposed:cache.dirty ? cache.local.value : nil))
        let (bytes,response) = try await network.bytes(for:request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url else { throw SyncFailure.invalid }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 150_000 else { throw SyncFailure.invalid }
            data.append(byte)
        }
        let remote = try JSONDecoder().decode(ProfileVersion.self,from:data)
        guard remote.revision >= cache.local.revision, remote.value.valid else { throw SyncFailure.invalid }
        return remote
    }
    enum ProtocolVersion {
        case focusOnly, workspace, proWorkspace
        func supports(_ key: SyncKey) -> Bool {
            switch self {
            case .focusOnly: return !key.kind.isDay
            case .workspace: return !key.kind.isPro
            case .proWorkspace: return true
            }
        }
    }
    private struct MissingRPC: Error {}
    func exchangeWorkspace(focus: [SyncRecord], day: [SyncRecord], session: AccountSession) async throws -> (WorkspaceExchange, ProtocolVersion) {
        do {
            return (try await workspaceRPC("focuselle_workspace_exchange_v3", focus, day, session), .proWorkspace)
        } catch is MissingRPC {
            try Task.checkCancellation()
            do {
                return (try await workspaceRPC("focuselle_workspace_exchange", focus, day.filter { !$0.kind.isPro }, session), .workspace)
            } catch is MissingRPC {
                try Task.checkCancellation()
                let result = try await exchange(focus, session: session)
                return (WorkspaceExchange(focus: result, day: SyncExchange(records: [], conflicts: [])), .focusOnly)
            }
        }
    }
    private func workspaceRPC(_ name: String, _ focus: [SyncRecord], _ day: [SyncRecord], _ session: AccountSession) async throws -> WorkspaceExchange {
        guard focus.allSatisfy({ !$0.kind.isDay }), day.allSatisfy({ $0.kind.isDay }),
              !session.isExpired, session.token.utf8.count <= 32_768, !session.token.isEmpty,
              session.token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw SyncFailure.unavailable }
        _ = try SyncCodec.map(focus, remote: false); _ = try SyncCodec.map(day, remote: false)
        let data = try JSONEncoder().encode(["focus_changes": focus, "day_changes": day])
        guard data.count <= SyncCodec.maxExchangeBytes else { throw SyncFailure.invalid }
        let url = project.origin.appendingPathComponent("rest/v1/rpc/" + name)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"; request.httpBody = data
        request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        request.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let maxSize = 15_000_000
        let (bytes, response) = try await network.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, [200,404].contains(http.statusCode),
              http.mimeType == "application/json", response.expectedContentLength < 0 || response.expectedContentLength <= maxSize else {
            bytes.task.cancel(); throw SyncFailure.unavailable
        }
        var body = Data()
        for try await byte in bytes {
            guard !Task.isCancelled, body.count < maxSize else { bytes.task.cancel(); throw SyncFailure.unavailable }
            body.append(byte)
        }
        // Retry only when PostgREST explicitly reports a missing function.
        if http.statusCode == 404 {
            struct PostgRESTError: Decodable { let code: String }
            guard (try? JSONDecoder().decode(PostgRESTError.self, from: body))?.code == "PGRST202" else { throw SyncFailure.unavailable }
            throw MissingRPC()
        }
        let value = try JSONDecoder().decode(WorkspaceExchange.self, from: body)
        for (exchange, changes, isDay) in [(value.focus,focus,false),(value.day,day,true)] {
            _ = try SyncCodec.map(exchange.records, remote: true)
            guard exchange.records.allSatisfy({ $0.kind.isDay == isDay }),
                  Set(exchange.conflicts).isSubset(of: Set(changes.map(\.key))) else { throw SyncFailure.invalid }
        }
        return value
    }
    func exchange(_ changes: [SyncRecord], session: AccountSession) async throws -> SyncExchange {
        guard !session.isExpired, session.token.utf8.count <= 32_768, !session.token.isEmpty,
              session.token.utf8.allSatisfy({ (33...126).contains($0) }), changes.count <= SyncCodec.maxRows else { throw SyncFailure.unavailable }
        _ = try SyncCodec.map(changes, remote: false)
        let data = try JSONEncoder().encode(["changes": changes])
        guard data.count <= SyncCodec.maxExchangeBytes else { throw SyncFailure.invalid }
        let url = project.origin.appendingPathComponent("rest/v1/rpc/focuselle_sync_exchange")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"; request.httpBody = data
        request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        request.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let (bytes, response) = try await network.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200,
              http.mimeType == "application/json", response.expectedContentLength < 0 || response.expectedContentLength <= SyncCodec.maxExchangeBytes else {
            bytes.task.cancel(); throw SyncFailure.unavailable
        }
        var body = Data()
        for try await byte in bytes {
            guard !Task.isCancelled, body.count < SyncCodec.maxExchangeBytes else { bytes.task.cancel(); throw SyncFailure.unavailable }
            body.append(byte)
        }
        let value = try JSONDecoder().decode(SyncExchange.self, from: body)
        _ = try SyncCodec.map(value.records, remote: true)
        guard value.conflicts.count <= changes.count, Set(value.conflicts).isSubset(of: Set(changes.map(\.key))) else { throw SyncFailure.invalid }
        return value
    }
}

extension FocusStore {
    func prepareAccountSync(_ scope: SyncScope) throws {
        try database.transaction {
            try database.execute("CREATE TABLE IF NOT EXISTS account_sync_meta (singleton INTEGER PRIMARY KEY CHECK(singleton=1), scope TEXT NOT NULL, base TEXT NOT NULL)")
            try database.execute("CREATE TABLE IF NOT EXISTS account_sync_visits (day TEXT PRIMARY KEY NOT NULL)")
            try database.execute("INSERT OR IGNORE INTO account_sync_meta VALUES (1, ?, '[]')", [.text(scope.identifier)])
            try checkAccountSyncScope(scope)
        }
    }
    private func checkAccountSyncScope(_ scope: SyncScope) throws {
        guard try database.rows("SELECT scope FROM account_sync_meta WHERE singleton=1").first?["scope"]?.text == scope.identifier else { throw SyncFailure.invalid }
    }
    func syncVisits(_ scope: SyncScope) throws -> Set<String> {
        try checkAccountSyncScope(scope)
        return Set(try database.rows("SELECT day FROM account_sync_visits").compactMap { $0["day"]?.text })
    }
    func recordSyncVisit(_ day: String, scope: SyncScope) throws {
        try checkAccountSyncScope(scope)
        try SyncCodec.validate(SyncKey(kind: .visit, id: day), SyncCodec.encode(day))
        try database.execute("INSERT OR IGNORE INTO account_sync_visits VALUES (?)", [.text(day)])
    }
    func syncBase(_ scope: SyncScope) throws -> [SyncKey: SyncRecord] {
        try checkAccountSyncScope(scope)
        guard let raw = try database.rows("SELECT base FROM account_sync_meta WHERE singleton=1").first?["base"]?.text,
              raw.utf8.count <= SyncCodec.maxExchangeBytes else { throw SyncFailure.invalid }
        return try SyncCodec.map(JSONDecoder().decode([SyncRecord].self, from: Data(raw.utf8)), remote: true)
    }
    func syncSnapshot(visits: Set<String>) throws -> [SyncKey: SyncRecord] {
        var result: [SyncRecord] = []
        func append<T: Encodable>(_ kind: SyncKey.Kind, _ id: String, _ value: T) throws {
            result.append(SyncRecord(kind: kind, id: id, payload: try SyncCodec.encode(value), revision: 0))
        }
        for task in try tasks() {
            try append(.task, task.id, task)
            for subtask in try subtasks(taskID: task.id) { try append(.subtask, subtask.id, subtask) }
        }
        for goal in try goals() { try append(.goal, goal.id, SyncGoal(goal)) }
        // DayBook activity pseudo-sessions are never sent; any legacy stored
        // synthetic rows must stay local rather than blocking the whole sync.
        for entry in try sessions() where !entry.isRecordedActivityTime && !entry.id.hasPrefix("activity-") { try append(.session, entry.id, entry) }
        let today = LocalDay.string(Date())
        for plan in try dailyGoalPlans() where plan.day < today {
            try append(.goalDay, plan.day + "." + plan.goalID, plan)
        }
        for day in visits { try append(.visit, day, day) }
        return try SyncCodec.map(result, remote: false)
    }
    /// Replace only whitelisted working records in an account-scoped store; local
    /// tracking preferences and history do not enter the payload. Apply all rows
    /// and the server revision checkpoint in the same SQLite transaction.
    func applyAccountSync(_ desired: [SyncKey: SyncRecord], remote: [SyncKey: SyncRecord], scope: SyncScope) throws {
        guard desired.keys.allSatisfy({ !$0.kind.isDay }), remote.keys.allSatisfy({ !$0.kind.isDay }) else { throw SyncFailure.invalid }
        _ = try SyncCodec.map(Array(desired.values), remote: false)
        _ = try SyncCodec.map(Array(remote.values), remote: true)
        let baseData = try JSONEncoder().encode(remote.values.filter {
            $0.kind != .goalDay || String($0.id.prefix(10)) < LocalDay.string(Date())
        })
        guard baseData.count <= SyncCodec.maxExchangeBytes else { throw SyncFailure.invalid }
        try database.transaction {
            try checkAccountSyncScope(scope)
            let old = try syncSnapshot(visits: syncVisits(scope))
            // Delete dependencies first. Removing an account goal intentionally
            // removes its device-local automation rules by the existing FK cascade.
            for kind in [SyncKey.Kind.subtask, .session, .task, .goal, .visit, .goalDay] {
                let table: String = switch kind {
                case .subtask: "subtasks"; case .session: "sessions"; case .task: "tasks"
                case .goal: "goals"; case .visit: "account_sync_visits"; case .goalDay: "goal_day_plans"
                default: ""
                }
                guard !table.isEmpty else { throw SyncFailure.invalid }
                for key in old.keys where key.kind == kind && desired[key]?.payload == nil {
                    if kind == .goalDay {
                        guard let raw = old[key]?.payload else { throw SyncFailure.invalid }
                        let item = try SyncCodec.decode(DailyGoalPlan.self, raw)
                        try database.execute("DELETE FROM goal_day_plans WHERE day=? AND goal_id=?", [.text(item.day), .text(item.goalID)])
                    } else {
                        try database.execute("DELETE FROM \(table) WHERE \(kind == .visit ? "day" : "id")=?", [.text(key.id)])
                    }
                }
            }
            let live = desired.values.filter { $0.payload != nil }
            let taskIDs = Set(live.filter { $0.kind == .task }.map(\.id))
            for entry in live where entry.kind == .task {
                try saveTask(SyncCodec.decode(FocusTask.self, entry.payload!))
            }
            for entry in live where entry.kind == .subtask {
                let item = try SyncCodec.decode(Subtask.self, entry.payload!)
                guard taskIDs.contains(item.taskID) else { continue }
                try saveSubtask(item)
            }
            for entry in live where entry.kind == .goal {
                let item = try SyncCodec.decode(SyncGoal.self, entry.payload!)
                try database.execute("INSERT INTO goals VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET title=excluded.title, period=excluded.period, target_minutes=excluded.target_minutes",
                    [.text(item.id), .text(item.title), .text(item.period), .number(Double(item.targetMinutes))])
                try database.execute("DELETE FROM goal_tasks WHERE goal_id=?", [.text(item.id)])
                for id in item.taskIDs where taskIDs.contains(id) {
                    try database.execute("INSERT INTO goal_tasks VALUES (?, ?)", [.text(item.id), .text(id)])
                }
            }
            for entry in live where entry.kind == .session {
                let item = try SyncCodec.decode(FocusSession.self, entry.payload!)
                let taskID = item.taskID.flatMap { taskIDs.contains($0) ? $0 : nil }
                try database.execute("""
                    INSERT INTO sessions(id, task_id, task_title, started_at, ended_at, focus_seconds, status, local_day, time_zone, goal_id, goal_title, focus_spans, legacy_seconds) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET task_id=excluded.task_id, task_title=excluded.task_title, started_at=excluded.started_at, ended_at=excluded.ended_at, focus_seconds=excluded.focus_seconds, status=excluded.status, local_day=excluded.local_day, time_zone=excluded.time_zone, goal_id=excluded.goal_id, goal_title=excluded.goal_title, focus_spans=excluded.focus_spans, legacy_seconds=excluded.legacy_seconds
                    """, [.text(item.id), .optional(taskID), .optional(item.taskTitle), .date(item.startedAt), .date(item.endedAt), .number(item.focusSeconds),
                            .text(item.status), .text(item.localDay), .text(item.timeZoneID), .optional(item.goalID), .optional(item.goalTitle),
                            .optional(try item.focusSpans.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }),
                            item.legacyFocusSeconds.map { .number($0) } ?? .null])
            }
            for entry in live where entry.kind == .goalDay {
                let item = try SyncCodec.decode(DailyGoalPlan.self, entry.payload!)
                // Today's derived plan is never uploaded; nor should an adjacent
                // timezone's historical snapshot overwrite this device's today.
                guard item.day < LocalDay.string(Date()) else { continue }
                try database.execute("INSERT INTO goal_day_plans VALUES (?,?,?,?,?) ON CONFLICT(day,goal_id) DO UPDATE SET title=excluded.title,target_seconds=excluded.target_seconds,seconds=excluded.seconds",
                                     [.text(item.day), .text(item.goalID), .text(item.title), .number(item.targetSeconds), .number(item.seconds)])
            }
            for entry in live where entry.kind == .visit {
                try database.execute("INSERT OR IGNORE INTO account_sync_visits VALUES (?)", [.text(entry.id)])
            }
            try database.execute("UPDATE account_sync_meta SET base=? WHERE singleton=1", [.text(String(decoding: baseData, as: UTF8.self))])
        }
    }
}

#endif

// DayBook is its own versioned collection. The legacy v1 RPC never sees these
// kinds. A durable account cache stores its records and checkpoint together.
struct DayCloudEnvelope: Codable {
    static let maxBytes=16_000_000
    let scope: String
    let day: DayBook
    let base: [SyncRecord]
}

/// Encode the complete day checkpoint before committing a separate database
/// transaction. A malformed remote review or an oversized envelope must be
/// rejected before advancing the local SQLite focus revision.
struct DayWorkspacePayload {
    let legacy:Data
    let envelope:Data?
    init(book:DayBook,base:[SyncKey:SyncRecord],scope:String?) throws {
        guard book.hasSafeLocalValues else{throw SyncFailure.invalid}
        legacy=try JSONEncoder().encode(book)
        if let scope {
            let value=DayCloudEnvelope(scope:scope,day:book,base:Array(base.values))
            let bytes=try JSONEncoder().encode(value)
            guard bytes.count<=DayCloudEnvelope.maxBytes else{throw SyncFailure.invalid}
            envelope=bytes
        } else {envelope=nil}
    }
}
enum DayCloudCodec {
    struct ID: Codable { let id: String }
    struct Check: Codable { let id: String; let itemID: String; let day: String }
    struct Assignment: Codable { let id: String; let goalID: String }
    static func validID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 128 else { return false }
        return id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }
    static func validDay(_ value: String) -> Bool {
        guard value.utf8.count == 10, let zone = TimeZone(secondsFromGMT: 0),
              let date = LocalDay.date(value, timeZone: zone) else { return false }
        return LocalDay.string(date, timeZone: zone) == value
    }
    static func validDate(_ date: Date) -> Bool {
        (-2_208_988_800...7_258_118_400).contains(date.timeIntervalSince1970)
    }
    static func valid(_ item: Pastime) -> Bool {
        validID(item.id) && (1...1440).contains(item.minutes) && (0...2).contains(item.energy) &&
        (1...50).contains(item.category.count) && (1...50).contains(item.resource.count) &&
        (item.name?.utf8.count ?? 0) <= 10000 && (item.detail?.utf8.count ?? 0) <= 80000
    }
    static func validate(_ key: SyncKey, _ raw: String) throws {
        guard key.kind.isDay else { throw SyncFailure.invalid }
        switch key.kind {
        case .proGoalPreference:
            let value = try SyncCodec.decode(ProGoalPreference.self, raw)
            guard value.id == key.id, UUID(uuidString: value.id) != nil, (1...3).contains(value.priority),
                  value.deadlineDay.map(validDay) ?? true else { throw SyncFailure.invalid }
        case .proTemplate:
            let value = try SyncCodec.decode(ProTemplates.Template.self, raw)
            guard value.id == key.id, try ProTemplates.normalizeTemplate(value) == value else { throw SyncFailure.invalid }
        case .activity:
            let value = try SyncCodec.decode(Pastime.self, raw)
            guard value.id == key.id, valid(value) else { throw SyncFailure.invalid }
        case .plan:
            let value = try SyncCodec.decode(ActivityPlan.self, raw)
            if let review = value.review {
                guard review.valid, review.entryID.map(validID) ?? true,
                      (review.outcome == .done) == (value.completedAt != nil) else { throw SyncFailure.invalid }
            }
            guard value.id == key.id, validID(value.id), valid(value.item), validDay(value.day),
                  value.startMinute.map({ (0...1439).contains($0) && value.item.minutes <= 1440 - $0 }) ?? true,
                  value.completedAt.map(validDate) ?? true else { throw SyncFailure.invalid }
        case .entry:
            let value = try SyncCodec.decode(DayEntry.self, raw)
            guard value.id == key.id, validID(value.id), valid(value.item), validDate(value.start), validDate(value.end),
                  value.end >= value.start, value.end.timeIntervalSince(value.start) <= 604800,
                  value.goalID.map({ UUID(uuidString: $0) != nil }) ?? true,
                  value.planID.map(validID) ?? true,
                  value.loggedMinutes.map({ (0...10080).contains($0) }) ?? true else { throw SyncFailure.invalid }
        case .focusLink:
            let value=try SyncCodec.decode(DayFocusLink.self,raw)
            guard key.id==value.id,validID(value.id),valid(value.item),validDate(value.start),
                  value.planID.map(validID) ?? true,value.groupID.map(validID) ?? true else { throw SyncFailure.invalid }
        case .habitCheck:
            let value = try SyncCodec.decode(Check.self, raw)
            guard value.id == key.id, value.id == value.itemID + "|" + value.day,
                  validID(value.itemID), validDay(value.day) else { throw SyncFailure.invalid }
        case .assignment:
            let value = try SyncCodec.decode(Assignment.self, raw)
            guard value.id == key.id, validID(value.id), UUID(uuidString: value.goalID) != nil else { throw SyncFailure.invalid }
        case .habit, .favorite, .hidden:
            let value = try SyncCodec.decode(ID.self, raw)
            guard value.id == key.id, validID(value.id) else { throw SyncFailure.invalid }
        default: throw SyncFailure.invalid
        }
    }
    // A plan and the history rows created by completing it are one decision.
    // Two clients can have different entry UUIDs for that same completion.
    static func completionKeys(for conflicts: Set<SyncKey>, local: [SyncKey: SyncRecord],
                               remote: [SyncKey: SyncRecord]) throws -> Set<SyncKey> {
        var plans = Set(conflicts.filter { $0.kind == .plan }.map(\.id))
        // A server-side review-integrity conflict may identify a sent entry or
        // focus link without the already-existing plan itself. Expand from the
        // actual linked records on both sides, including deleted local rows.
        func planID(_ row: SyncRecord) throws -> String? {
            guard let raw = row.payload else { return nil }
            switch row.kind {
            case .entry: return try SyncCodec.decode(DayEntry.self, raw).planID
            case .focusLink: return try SyncCodec.decode(DayFocusLink.self, raw).planID
            default: return nil
            }
        }
        for rows in [local, remote] {
            for key in conflicts {
                if let row = rows[key], let id = try planID(row) { plans.insert(id) }
            }
        }
        var keys = conflicts
        for plan in plans { keys.insert(SyncKey(kind: .plan, id: plan)) }
        for rows in [local, remote] {
            for (key, row) in rows where key.kind == .entry || key.kind == .focusLink {
                if let id = try planID(row), plans.contains(id) { keys.insert(key) }
            }
        }
        return keys
    }

    private static func validateReviews(_ day: DayBook) throws {
        let reviewed = (day.activityPlans ?? []).filter { $0.review != nil }
        guard !reviewed.isEmpty else { return }
        let entries = Dictionary(grouping: day.history, by: \.planID)
        let focus = Set(day.focusLinks?.values.compactMap(\.planID) ?? [])
        for plan in reviewed {
            guard let review = plan.review, !focus.contains(plan.id) else { throw SyncFailure.invalid }
            let rows = entries[plan.id] ?? []
            if review.outcome == .skipped {
                guard rows.isEmpty else { throw SyncFailure.invalid }
            } else {
                guard rows.count == 1, let row = rows.first, row.id == review.entryID,
                      row.loggedMinutes == review.minutes, row.start == row.end else { throw SyncFailure.invalid }
            }
        }
    }

    static func snapshot(_ day: DayBook) throws -> [SyncKey: SyncRecord] {
        try validateReviews(day)
        var items = [SyncRecord]()
        func add<T: Encodable>(_ kind: SyncKey.Kind, _ id: String, _ value: T) throws {
            items.append(SyncRecord(kind: kind, id: id, payload: try SyncCodec.encode(value), revision: 0))
        }
        for preference in day.proGoalPreferences ?? [] { try add(.proGoalPreference, preference.id, preference) }
        for template in day.proTemplates ?? [] { try add(.proTemplate, template.id, template) }
        for item in day.own { try add(.activity, item.id, item) }
        for plan in day.activityPlans ?? [] { try add(.plan, plan.id, plan) }
        for entry in day.history { try add(.entry, entry.id, entry) }
        for link in (day.focusLinks ?? [:]).values { try add(.focusLink,link.id,link) }
        for id in Set(day.habitIDs ?? []) { try add(.habit,id,ID(id:id)) }
        for (itemID, days) in day.habitChecks ?? [:] {
            for day in days {
                let id = itemID + "|" + day
                try add(.habitCheck,id,Check(id:id,itemID:itemID,day:day))
            }
        }
        for (id, goalID) in day.goalAssignments ?? [:] { try add(.assignment,id,Assignment(id:id,goalID:goalID)) }
        for id in day.favorites { try add(.favorite,id,ID(id:id)) }
        for id in day.hidden { try add(.hidden,id,ID(id:id)) }
        return try SyncCodec.map(items, remote:false)
    }
    static func apply(_ rows: [SyncKey:SyncRecord], to old: DayBook) throws -> DayBook {
        guard rows.keys.allSatisfy({ $0.kind.isDay }), old.active == nil else { throw SyncFailure.invalid }
        _ = try SyncCodec.map(Array(rows.values), remote:false)
        var result=old
        result.proTemplates=[]; result.proGoalPreferences=[]
        result.own=[]; result.activityPlans=[]; result.history=[]
        result.habitIDs=[]; result.habitChecks=[:]; result.goalAssignments=[:]; result.focusLinks=[:]
        result.favorites=[]; result.hidden=[]
        for row in rows.values.sorted(by: { ($0.kind.rawValue,$0.id) < ($1.kind.rawValue,$1.id) }) {
            guard let raw=row.payload else { continue }
            switch row.kind {
            case .proTemplate: result.proTemplates?.append(try SyncCodec.decode(ProTemplates.Template.self, raw))
            case .proGoalPreference: result.proGoalPreferences?.append(try SyncCodec.decode(ProGoalPreference.self, raw))
            case .activity: result.own.append(try SyncCodec.decode(Pastime.self,raw))
            case .plan: result.activityPlans?.append(try SyncCodec.decode(ActivityPlan.self,raw))
            case .entry: result.history.append(try SyncCodec.decode(DayEntry.self,raw))
            case .focusLink: result.focusLinks?[row.id]=try SyncCodec.decode(DayFocusLink.self,raw)
            case .habit: result.habitIDs?.append(row.id)
            case .habitCheck:
                let check=try SyncCodec.decode(Check.self,raw)
                result.habitChecks?[check.itemID,default:[]].insert(check.day)
            case .assignment:
                let value=try SyncCodec.decode(Assignment.self,raw)
                result.goalAssignments?[value.id]=value.goalID
            case .favorite: result.favorites.insert(row.id)
            case .hidden: result.hidden.insert(row.id)
            default: throw SyncFailure.invalid
            }
        }
        result.history.sort { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        // A legacy planner migration is local maintenance, not a fresh copy
        // of the account's already-synced plans.
        try validateReviews(result)
        result.migratedActivityPlanner=true
        return result
    }
    static func union(_ guest: DayBook, _ account: DayBook) throws -> DayBook {
        var rows=try snapshot(account)
        for (key,value) in try snapshot(guest) where !key.kind.isPro {
            if let old=rows[key], !SyncCodec.same(old.payload,value.payload) { throw SyncFailure.invalid }
            rows[key]=value
        }
        return try apply(rows,to:account)
    }
}
