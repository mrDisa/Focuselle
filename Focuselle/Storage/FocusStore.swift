import Foundation

final class FocusStore {
    let database: Database
    init(url: URL) throws { database = try Database(url: url) }

    static func defaultURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Focuselle", isDirectory: true).appendingPathComponent("focuselle.sqlite")
    }

    func goals() throws -> [PersonalGoal] {
        try database.rows("SELECT * FROM goals ORDER BY rowid").map { row in
            guard let period = PersonalGoal.Period(rawValue: try row.string("period")) else { throw DatabaseError.invalidData }
            let id = try row.string("id")
            let ids = try database.rows("SELECT task_id FROM goal_tasks WHERE goal_id = ?", [.text(id)]).map { try $0.string("task_id") }
            let apps = try database.rows("SELECT bundle_id FROM goal_apps WHERE goal_id = ?", [.text(id)]).map { try $0.string("bundle_id") }
            let hosts = try database.rows("SELECT host FROM goal_sites WHERE goal_id = ?", [.text(id)]).map { try $0.string("host") }
            return PersonalGoal(id: id, title: try row.string("title"), period: period,
                                targetMinutes: try row.integer("target_minutes",in:1...10080), taskIDs: Set(ids), applicationIDs: Set(apps), siteHosts: Set(hosts))
        }
    }

    func saveGoal(_ goal: PersonalGoal) throws {
        guard !goal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...10080).contains(goal.targetMinutes) else { throw DatabaseError.invalidData }
        try database.transaction {
            try database.execute("""
                INSERT INTO goals VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET
                title=excluded.title, period=excluded.period, target_minutes=excluded.target_minutes
                """, [.text(goal.id), .text(goal.title), .text(goal.period.rawValue), .number(Double(goal.targetMinutes))])
            try database.execute("DELETE FROM goal_tasks WHERE goal_id = ?", [.text(goal.id)])
            for id in goal.taskIDs {
                try database.execute("INSERT INTO goal_tasks VALUES (?, ?)", [.text(goal.id), .text(id)])
            }
            try database.execute("DELETE FROM goal_apps WHERE goal_id = ?", [.text(goal.id)])
            for id in goal.applicationIDs {
                try database.execute("INSERT INTO goal_apps VALUES (?, ?)", [.text(id), .text(goal.id)])
            }
            try database.execute("DELETE FROM goal_sites WHERE goal_id = ?", [.text(goal.id)])
            for host in goal.siteHosts {
                try database.execute("INSERT INTO goal_sites VALUES (?, ?)", [.text(host), .text(goal.id)])
            }
        }
    }

    func dailyGoalPlans() throws -> [DailyGoalPlan] {
        try database.rows("SELECT * FROM goal_day_plans ORDER BY day, goal_id").map { row in
            DailyGoalPlan(day: try row.string("day"), goalID: try row.string("goal_id"), title: try row.string("title"),
                          targetSeconds: try row.boundedDouble("target_seconds",in:0.000001...604800), seconds: try row.boundedDouble("seconds",in:0...60_000_000))
        }
    }
    func saveDailyGoalPlans(_ plans: [DailyGoalPlan], day: String) throws {
        try database.transaction {
            try database.execute("DELETE FROM goal_day_plans WHERE day = ?", [.text(day)])
            for plan in plans {
                try database.execute("INSERT INTO goal_day_plans VALUES (?, ?, ?, ?, ?)",
                                     [.text(plan.day), .text(plan.goalID), .text(plan.title), .number(plan.targetSeconds), .number(plan.seconds)])
            }
        }
    }

    func goalActivity() throws -> [GoalActivitySegment] {
        try database.rows("SELECT * FROM goal_activity ORDER BY starts_at").map { row in
            GoalActivitySegment(goalID: try row.string("goal_id"), bundleID: try row.string("bundle_id"),
                                start: try row.date("starts_at"),
                                end: try row.date("ends_at"))
        }
    }

    func recordGoalActivity(_ segment: GoalActivitySegment) throws {
        guard segment.end > segment.start else { return }
        try database.transaction {
            let previous = try database.rows("SELECT * FROM goal_activity WHERE goal_id = ? AND bundle_id = ? ORDER BY ends_at DESC LIMIT 1",
                                             [.text(segment.goalID), .text(segment.bundleID)]).first
            if let previous, let end = previous["ends_at"]?.number,
               abs(end - segment.start.timeIntervalSince1970) < 0.01 {
                try database.execute("UPDATE goal_activity SET ends_at = ? WHERE id = ?", [.date(segment.end), previous["id"]!])
            } else {
                try database.execute("INSERT INTO goal_activity(goal_id, bundle_id, starts_at, ends_at) VALUES (?, ?, ?, ?)",
                                     [.text(segment.goalID), .text(segment.bundleID), .date(segment.start), .date(segment.end)])
            }
            // Same retention as passive activity. No window titles or document contents.
            let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: segment.end)!
            try database.execute("DELETE FROM goal_activity WHERE ends_at < ?", [.date(cutoff)])
        }
    }

    func pruneGoalActivity(now: Date) throws {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now)!
        try database.execute("DELETE FROM goal_activity WHERE ends_at < ?", [.date(cutoff)])
    }

    func deleteGoalActivity(bundleID: String? = nil) throws {
        try database.execute("DELETE FROM goal_activity" + (bundleID == nil ? "" : " WHERE bundle_id = ? OR bundle_id LIKE ?"),
                             bundleID.map { [.text($0), .text("site:" + $0 + ":%") ] } ?? [])
    }

    func deleteGoal(id: String) throws {
        try database.execute("DELETE FROM goals WHERE id = ?", [.text(id)])
    }

    func saveTask(_ task: FocusTask) throws {
        try database.execute("""
            INSERT INTO tasks (id, title, planned_day, estimate, completed, completed_at, sort_order, details) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET title=excluded.title, planned_day=excluded.planned_day,
            estimate=excluded.estimate, completed=excluded.completed, completed_at=excluded.completed_at, sort_order=excluded.sort_order, details=excluded.details
            """, [.text(task.id), .text(task.title), .text(task.plannedDay), .number(Double(task.estimate)),
                  .number(task.isCompleted ? 1 : 0), .date(task.completedAt), .number(Double(task.sortOrder)), .text(task.details)])
    }

    /// Saving task edits and their goal links is one commit, including a new task.
    func saveTask(_ task: FocusTask, goalIDs: Set<String>) throws {
        try database.transaction {
            try saveTask(task)
            try database.execute("DELETE FROM goal_tasks WHERE task_id = ?", [.text(task.id)])
            for id in goalIDs {
                try database.execute("INSERT INTO goal_tasks VALUES (?, ?)", [.text(id), .text(task.id)])
            }
        }
    }

    func tasks(day: String? = nil) throws -> [FocusTask] {
        let rows = try database.rows("SELECT * FROM tasks" + (day == nil ? "" : " WHERE planned_day = ?") + " ORDER BY sort_order, id",
                                     day.map { [.text($0)] } ?? [])
        return try rows.map { row in
            FocusTask(id: try row.string("id"), title: try row.string("title"), plannedDay: try row.string("planned_day"),
                      estimate: try row.integer("estimate",in:1...100_000), isCompleted: try row.double("completed") == 1,
                      completedAt: try row.optionalBoundedDouble("completed_at",in:-62_135_596_800...253_402_300_799).map(Date.init(timeIntervalSince1970:)),
                      sortOrder: try row.integer("sort_order",in:-1_000_000_000...1_000_000_000), details: try row.string("details"))
        }
    }

    /// One editable manual record tops up recorded timer time to the entered total.
    /// Completion and the time entry commit together; retries cannot duplicate time.
    func recordTaskTime(taskID: String, totalSeconds: Double?, goal: PersonalGoal?, complete: Bool, date: Date = Date()) throws {
        try database.transaction {
            guard var task = try tasks().first(where: { $0.id == taskID }) else { throw DatabaseError.invalidData }
            let id = FocusSession.manualID(taskID: taskID)
            if let totalSeconds {
                guard totalSeconds.isFinite, totalSeconds >= 0, totalSeconds <= 60_000_000 else { throw DatabaseError.invalidData }
                let recorded = try sessions().filter { $0.taskID == taskID && $0.id != id }.reduce(0) { $0 + $1.focusSeconds }
                guard totalSeconds >= recorded - 1 else { throw DatabaseError.invalidData }
                let extra = max(0, totalSeconds - recorded)
                if extra == 0 {
                    try database.execute("DELETE FROM sessions WHERE id = ?", [.text(id)])
                } else {
                    try database.execute("""
                        INSERT INTO sessions(id, task_id, task_title, started_at, ended_at, focus_seconds, status, local_day, time_zone, goal_id, goal_title, focus_spans)
                        VALUES (?, ?, ?, ?, ?, ?, 'completed', ?, ?, ?, ?, '[]')
                        ON CONFLICT(id) DO UPDATE SET focus_seconds=excluded.focus_seconds, task_title=excluded.task_title
                        """, [.text(id), .text(task.id), .text(task.title), .date(date), .date(date), .number(extra),
                              .text(LocalDay.string(date)), .text(TimeZone.current.identifier), .optional(goal?.id), .optional(goal?.title)])
                }
            }
            if complete && !task.isCompleted {
                task.isCompleted = true; task.completedAt = date
                try saveTask(task)
            }
        }
    }

    func deleteTask(id: String) throws {
        try database.execute("DELETE FROM tasks WHERE id = ?", [.text(id)])
    }

    func recordGoalTime(id: String, goalID: String, minutes: Int, date: Date, now: Date = .now) throws {
        guard id.hasPrefix("manual-goal-"), (1...1440).contains(minutes),
              LocalDay.string(date) <= LocalDay.string(now) else { throw DatabaseError.invalidData }
        try database.transaction {
            guard let goal = try goals().first(where: { $0.id == goalID }) else { throw DatabaseError.invalidData }
            let previous = try manualGoalTime(id: id)
            if let previous, try previous.string("goal_id") != goalID { throw DatabaseError.invalidData }
            let day = LocalDay.string(date)
            let seconds = Double(minutes * 60)
            try database.execute("""
                INSERT INTO sessions(id, started_at, ended_at, focus_seconds, status, local_day, time_zone, goal_id, goal_title, focus_spans)
                VALUES (?, ?, ?, ?, 'completed', ?, ?, ?, ?, '[]')
                ON CONFLICT(id) DO UPDATE SET started_at=excluded.started_at, ended_at=excluded.ended_at,
                focus_seconds=excluded.focus_seconds, local_day=excluded.local_day, time_zone=excluded.time_zone,
                goal_title=excluded.goal_title
                """, [.text(id), .date(date), .date(date), .number(seconds), .text(day),
                      .text(TimeZone.current.identifier), .text(goal.id), .text(goal.title)])
            let previousDay = previous?["local_day"]?.text
            let previousSeconds = previous?["focus_seconds"]?.number ?? 0
            if let previousDay, previousDay != day {
                try updateGoalTimePlan(goal, day: previousDay, delta: -previousSeconds)
            }
            try updateGoalTimePlan(goal, day: day, delta: seconds - (previousDay == day ? previousSeconds : 0))
        }
    }

    func deleteGoalTime(id: String, goalID: String) throws {
        guard id.hasPrefix("manual-goal-") else { throw DatabaseError.invalidData }
        try database.transaction {
            guard let previous = try manualGoalTime(id: id) else { return }
            guard try previous.string("goal_id") == goalID else { throw DatabaseError.invalidData }
            try database.execute("DELETE FROM sessions WHERE id = ?", [.text(id)])
            if let goal = try goals().first(where: { $0.id == goalID }) {
                try updateGoalTimePlan(goal, day: previous.string("local_day"), delta: -previous.double("focus_seconds"))
            }
        }
    }

    private func manualGoalTime(id: String) throws -> [String: SQLValue]? {
        let row = try database.rows("SELECT task_id, goal_id, local_day, focus_seconds FROM sessions WHERE id = ?",
                                    [.text(id)]).first
        guard row?["task_id"]?.text == nil else { throw DatabaseError.invalidData }
        return row
    }

    private func updateGoalTimePlan(_ goal: PersonalGoal, day: String, delta: Double) throws {
        let keys: [SQLValue] = [.text(day), .text(goal.id)]
        if try database.rows("SELECT day FROM goal_day_plans WHERE day = ? AND goal_id = ?", keys).first != nil {
            try database.execute("UPDATE goal_day_plans SET seconds = max(0, seconds + ?) WHERE day = ? AND goal_id = ?",
                                 [.number(delta)] + keys)
        } else if let date = LocalDay.date(day) {
            let range = ReportRange.make(period: .today, now: date, customStart: date, customEnd: date)
            let progress = GoalProgress(goal: goal, tasks: [], sessions: try sessions(), activity: try goalActivity(),
                                        now: date, reporting: range)
            let target = Double(goal.targetMinutes * 60) / (goal.period == .day ? 1 : 7)
            try database.execute("INSERT INTO goal_day_plans(day, goal_id, title, target_seconds, seconds) VALUES (?, ?, ?, ?, ?)",
                                 keys + [.text(goal.title), .number(target), .number(progress.seconds)])
        }
    }

    func saveSubtask(_ subtask: Subtask) throws {
        try database.execute("""
            INSERT INTO subtasks VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET
            task_id=excluded.task_id, title=excluded.title, completed=excluded.completed, sort_order=excluded.sort_order
            """, [.text(subtask.id), .text(subtask.taskID), .text(subtask.title),
                  .number(subtask.isCompleted ? 1 : 0), .number(Double(subtask.sortOrder))])
    }

    func subtasks(taskID: String) throws -> [Subtask] {
        try database.rows("SELECT * FROM subtasks WHERE task_id = ? ORDER BY sort_order, id", [.text(taskID)]).map { row in
            Subtask(id: try row.string("id"), taskID: try row.string("task_id"), title: try row.string("title"),
                    isCompleted: try row.double("completed") == 1, sortOrder: try row.integer("sort_order",in:-1_000_000_000...1_000_000_000))
        }
    }

    func saveTimeBlock(_ block: TimeBlock) throws {
        try database.execute("""
            INSERT INTO time_blocks VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET
            task_id=excluded.task_id, planned_day=excluded.planned_day, starts_at=excluded.starts_at, ends_at=excluded.ends_at
            """, [.text(block.id), .optional(block.taskID), .text(block.plannedDay), .date(block.startsAt), .date(block.endsAt)])
    }

    func timeBlocks(day: String) throws -> [TimeBlock] {
        try database.rows("SELECT * FROM time_blocks WHERE planned_day = ? ORDER BY starts_at", [.text(day)]).map { row in
            TimeBlock(id: try row.string("id"), taskID: row["task_id"]?.text, plannedDay: try row.string("planned_day"),
                      startsAt: try row.date("starts_at"),
                      endsAt: try row.date("ends_at"))
        }
    }

    func savePreset(_ preset: TimerPreset) throws {
        try database.execute("""
            INSERT INTO presets VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET
            focus_minutes=excluded.focus_minutes, short_break=excluded.short_break, long_break=excluded.long_break,
            long_frequency=excluded.long_frequency, pinned=excluded.pinned
            """, [.text(preset.id), .number(Double(preset.focusMinutes)), .number(Double(preset.shortBreakMinutes)),
                  .number(Double(preset.longBreakMinutes)), .number(Double(preset.longBreakFrequency)), .number(preset.isPinned ? 1 : 0)])
    }

    func deleteCustomPreset(id: String) throws {
        guard id.hasPrefix("custom-") else { return }
        try database.execute("DELETE FROM presets WHERE id = ?", [.text(id)])
    }

    func presets() throws -> [TimerPreset] {
        try database.rows("SELECT * FROM presets ORDER BY focus_minutes, id").map { row in
            TimerPreset(id: try row.string("id"), focusMinutes: try row.integer("focus_minutes",in:1...1440),
                        shortBreakMinutes: try row.integer("short_break",in:1...1440), longBreakMinutes: try row.integer("long_break",in:1...1440),
                        longBreakFrequency: try row.integer("long_frequency",in:1...100_000), isPinned: try row.double("pinned") == 1)
        }
    }

    func activeInterval() throws -> ActiveInterval? {
        guard let payload = try database.rows("SELECT payload FROM active_interval WHERE singleton = 1").first?["payload"]?.text else { return nil }
        let active = try JSONDecoder().decode(ActiveInterval.self, from: Data(payload.utf8))
        guard Self.validCheckpoint(active) else{throw DatabaseError.invalidData}
        return active
    }

    private static func validCheckpoint(_ active:ActiveInterval)->Bool {
        let dates=(-62_135_596_800.0...253_402_300_799.0)
        return active.duration.isFinite && active.remaining.isFinite && active.duration>0 &&
            active.duration<=FocusTimer.maximumDuration && active.remaining>=0 && active.remaining<=active.duration &&
            (1...240).contains(active.workMinutes) && (1...120).contains(active.restMinutes) &&
            (active.startedAt.map{dates.contains($0.timeIntervalSince1970)} ?? true) &&
            (active.legacyFocusSeconds.map{(0...60_000_000).contains($0)} ?? true) &&
            (active.focusSpans?.allSatisfy{dates.contains($0.start.timeIntervalSince1970) && dates.contains($0.end.timeIntervalSince1970) && $0.end >= $0.start} ?? true)
    }

    /// Session insertion and checkpoint replacement commit together. A session UUID
    /// makes retries idempotent, including a retry after an uncertain commit result.
    func checkpoint(_ active: ActiveInterval, session: FocusSession? = nil) throws {
        guard Self.validCheckpoint(active) else{throw DatabaseError.invalidData}
        let payload = String(decoding: try JSONEncoder().encode(active), as: UTF8.self)
        try database.transaction {
            if let session {
                // A task may have been removed after the interval began. Keep its title snapshot.
                let taskID = try session.taskID.flatMap { id in
                    try database.rows("SELECT id FROM tasks WHERE id = ?", [.text(id)]).first?["id"]?.text
                }
                try database.execute("""
                    INSERT INTO sessions (id, task_id, task_title, started_at, ended_at, focus_seconds, status, local_day, time_zone, goal_id, goal_title, focus_spans, legacy_seconds) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO NOTHING
                    """, [.text(session.id), .optional(taskID), .optional(session.taskTitle), .date(session.startedAt),
                          .date(session.endedAt), .number(session.focusSeconds), .text(session.status),
                          .text(session.localDay), .text(session.timeZoneID), .optional(session.goalID), .optional(session.goalTitle),
                          .optional(try session.focusSpans.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }),
                          session.legacyFocusSeconds.map { .number($0) } ?? .null])
            }
            try database.execute("""
                INSERT INTO active_interval VALUES (1, ?) ON CONFLICT(singleton) DO UPDATE SET payload=excluded.payload
                """, [.text(payload)])
        }
    }

    func sessions(day: String? = nil) throws -> [FocusSession] {
        try database.rows("SELECT * FROM sessions" + (day == nil ? "" : " WHERE local_day = ?") + " ORDER BY started_at, id",
                          day.map { [.text($0)] } ?? []).map { row in
            FocusSession(id: try row.string("id"), taskID: row["task_id"]?.text, taskTitle: row["task_title"]?.text,
                         startedAt: try row.date("started_at"),
                         endedAt: try row.date("ended_at"), focusSeconds: try row.boundedDouble("focus_seconds",in:0...60_000_000),
                         status: try row.string("status"), localDay: try row.string("local_day"), timeZoneID: try row.string("time_zone"), goalID: row["goal_id"]?.text,
                         goalTitle: row["goal_title"]?.text,
                         focusSpans: try row.validSpans(),
                         legacyFocusSeconds: try row.optionalBoundedDouble("legacy_seconds",in:0...60_000_000))
        }
    }
}

private extension Dictionary where Key == String, Value == SQLValue {
    func string(_ key: String) throws -> String {
        guard let value = self[key]?.text else { throw DatabaseError.invalidData }; return value
    }
    func double(_ key: String) throws -> Double {
        guard let value = self[key]?.number,value.isFinite else { throw DatabaseError.invalidData }; return value
    }
    func integer(_ key:String,in range:ClosedRange<Int>) throws -> Int {
        guard let value=Int(exactly:try double(key)),range.contains(value) else{throw DatabaseError.invalidData}
        return value
    }
    func boundedDouble(_ key:String,in range:ClosedRange<Double>) throws -> Double {
        let value=try double(key)
        guard range.contains(value) else{throw DatabaseError.invalidData};return value
    }
    func optionalBoundedDouble(_ key:String,in range:ClosedRange<Double>) throws -> Double? {
        guard let field=self[key] else{return nil}
        if case .null=field{return nil}
        return try boundedDouble(key,in:range)
    }
    func date(_ key:String) throws -> Date {
        Date(timeIntervalSince1970:try boundedDouble(key,in:-62_135_596_800...253_402_300_799))
    }
    func validSpans() throws -> [FocusSpan]? {
        guard let raw=self["focus_spans"]?.text else{return nil}
        let spans=try JSONDecoder().decode([FocusSpan].self,from:Data(raw.utf8))
        let bounds=(-62_135_596_800.0...253_402_300_799.0)
        guard spans.allSatisfy({bounds.contains($0.start.timeIntervalSince1970) && bounds.contains($0.end.timeIntervalSince1970) && $0.end >= $0.start}) else {throw DatabaseError.invalidData}
        return spans
    }
}
