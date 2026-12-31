import Foundation

/// Pure preview of a day-template. It neither changes DayBook nor performs
/// recurring work in the background. Recompute before applying the exact
/// displayed additions and assignments after the user confirms.
enum ProTemplates {
    enum Failure: Swift.Error, Equatable {
        case invalidDay, invalidItem, invalidTemplate, invalidPlans, invalidGoal, invalidOptions, emptyCapture
    }

    struct Item: Codable, Equatable {
        var item: Pastime
        var startMinute: Int?
        var goalID: String?
        init(item: Pastime, startMinute: Int? = nil, goalID: String? = nil) {
            self.item = item; self.startMinute = startMinute; self.goalID = goalID
        }
    }
    struct Template: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var items: [Item]
    }
    struct Input {
        var workspaceGeneration: UUID?
        var template: Template
        var startDay: String
        var weeks: Int
        var plans: [ActivityPlan]
        var activePlanID: String?
        var goalAssignments: [String:String]
        var goalIDs: Set<String>?
        var endMinute: Int
        // Native preview constraints. nil retains the shared legacy fixtures
        // and deterministic template IDs used by the frozen mobile client.
        var earliestStartMinute: Int?
        var recordedPlanIDs: Set<String>?
        init(template: Template, startDay: String, weeks: Int = 1,
             plans: [ActivityPlan], activePlanID: String? = nil,
             goalAssignments: [String:String] = [:], goalIDs: Set<String>? = nil,
             endMinute: Int = 1440) {
            self.template = template; self.startDay = startDay; self.weeks = weeks
            self.plans = plans; self.activePlanID = activePlanID
            self.goalAssignments = goalAssignments; self.goalIDs = goalIDs; self.endMinute = endMinute
        }
    }
    struct Skipped: Codable, Equatable {
        let day: String
        let itemID: String
        let startMinute: Int?
        let reason: String
        let conflictingPlanID: String?
    }
    struct Assignment: Codable, Equatable {
        let itemID: String
        let goalID: String
    }
    struct AssignmentConflict: Codable, Equatable {
        let itemID: String
        let existingGoalID: String?
        let templateGoalID: String
        let reason: String
    }
    struct Preview: Codable, Equatable {
        var workspaceGeneration: UUID?
        let fingerprint: String
        let days: [String]
        let additions: [ActivityPlan]
        let skipped: [Skipped]
        let assignments: [Assignment]
        let assignmentConflicts: [AssignmentConflict]
    }

    private struct PlanRow: Codable {
        let id: String
        let item: Pastime
        let day: String
        let startMinute: Int?
        let completed: Bool
    }
    private struct Fingerprint: Encodable {
        let template: Template
        let startDay: String
        let weeks: Int
        let endMinute: Int
        let activePlanID: String?
        let plans: [PlanRow]
        let goalAssignments: [[String]]
        let goalIDs: [String]?
    }
    private static let maxItems = 100
    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
    private static func validID(_ id: String) -> Bool {
        guard (1...128).contains(id.utf8.count) else { return false }
        return id.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }
    private static func validMinute(_ minute: Int?) -> Bool {
        minute.map { (0..<1440).contains($0) } ?? true
    }
    private static func validItem(_ item: Pastime) -> Bool {
        validID(item.id) && (1...50).contains(item.category.utf16.count) &&
        (1...1440).contains(item.minutes) && (0...2).contains(item.energy) &&
        (1...50).contains(item.resource.utf16.count) &&
        (item.name?.utf8.count ?? 0) <= 10000 && (item.detail?.utf8.count ?? 0) <= 80000
    }
    private static func date(year: Int, month: Int, day: Int) throws -> Date {
        guard (1900...2200).contains(year),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            throw Failure.invalidDay
        }
        let components = calendar.dateComponents([.year,.month,.day], from: date)
        guard components.year == year, components.month == month, components.day == day else {
            throw Failure.invalidDay
        }
        return date
    }
    private static func dayString(_ date: Date) throws -> String {
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day, (1900...2200).contains(y) else {
            throw Failure.invalidDay
        }
        return String(format: "%04d-%02d-%02d", y,m,d)
    }
    /// Native ISO calendar-day keys and the PWA's legacy Date.toDateString().
    private static func parse(_ day: String) throws -> Date {
        let v = day.split(separator: "-", omittingEmptySubsequences: false)
        if v.count == 3 && v[0].count == 4 && v[1].count == 2 && v[2].count == 2,
           let y = Int(v[0]), let m = Int(v[1]), let d = Int(v[2]) {
            let result = try date(year: y, month: m, day: d)
            guard try dayString(result) == day else { throw Failure.invalidDay }
            return result
        }
        let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        let weekdays = ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]
        let p = day.split(separator: " ", omittingEmptySubsequences: false)
        guard p.count == 4, p[2].count == 2, p[3].count == 4, let week = weekdays.firstIndex(of: String(p[0])),
              let month = months.firstIndex(of: String(p[1])), let d = Int(p[2]), let y = Int(p[3]) else {
            throw Failure.invalidDay
        }
        let result = try date(year: y, month: month+1, day: d)
        guard calendar.component(.weekday, from: result) == week+1,
              String(format: "%02d", d) == String(p[2]),
              String(format: "%04d", y) == String(p[3]) else { throw Failure.invalidDay }
        return result
    }
    private static func normalizeDay(_ day: String) throws -> String {
        try dayString(parse(day))
    }
    private static func addDays(_ day: String, _ amount: Int) throws -> String {
        guard let next = calendar.date(byAdding: .day, value: amount, to: try parse(day)) else {
            throw Failure.invalidDay
        }
        return try dayString(next)
    }
    private static func normalizePlans(_ plans: [ActivityPlan]) throws -> [PlanRow] {
        guard plans.count <= 10000 else { throw Failure.invalidPlans }
        var ids = Set<String>()
        return try plans.map { p in
            guard validID(p.id), ids.insert(p.id).inserted, validItem(p.item), validMinute(p.startMinute) else {
                throw Failure.invalidPlans
            }
            return PlanRow(id: p.id,item: p.item,day: try normalizeDay(p.day),startMinute: p.startMinute,
                           completed: !p.isOpen)
        }
    }
    private static func validateAssignments(_ assignments: [String:String]) throws {
        guard assignments.allSatisfy({ validID($0.key) && validID($0.value) }) else {
            throw Failure.invalidGoal
        }
    }
    static func normalizeTemplate(_ template: Template) throws -> Template {
        let name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validID(template.id), (1...120).contains(name.utf8.count), !template.items.isEmpty,
              template.items.count <= maxItems else { throw Failure.invalidTemplate }
        var goals: [String:String] = [:]
        for row in template.items {
            guard validItem(row.item), validMinute(row.startMinute) else { throw Failure.invalidItem }
            if let goal = row.goalID {
                guard validID(goal), goals[row.item.id].map({ $0 == goal }) ?? true else {
                    throw Failure.invalidGoal
                }
                goals[row.item.id] = goal
            }
        }
        return Template(id: template.id,name: name,items: template.items)
    }
    private static func slotLess(_ first: (Int?,String), _ second: (Int?,String)) -> Bool {
        if (first.0 ?? 1440) != (second.0 ?? 1440) { return (first.0 ?? 1440) < (second.0 ?? 1440) }
        return first.1 < second.1
    }
    private static func planLess(_ first: PlanRow, _ second: PlanRow) -> Bool {
        let a = (first.startMinute,first.item.id), b = (second.startMinute,second.item.id)
        if a == b { return first.id < second.id }
        return slotLess(a,b)
    }
    private static func sameSlot(_ first: PlanRow, _ second: PlanRow) -> Bool {
        first.item.id == second.item.id && first.startMinute == second.startMinute
    }
    private static func intersects(_ first: PlanRow, _ second: PlanRow) -> Bool {
        guard let a = first.startMinute, let b = second.startMinute else { return false }
        return a < b+second.item.minutes && b < a+first.item.minutes
    }
    private static func hash(_ data: Data) -> String {
        var value: UInt64 = 0xcbf29ce484222325
        for byte in data {
            value = (value ^ UInt64(byte)) &* 0x100000001b3
        }
        let text = String(value,radix:16)
        return String(repeating:"0",count:max(0,16-text.count))+text
    }
    private static func stableID(_ template: Template, day: String, row: Item) throws -> String {
        // ID parts use the same JSON array / FNV-1a-64 as PWA.
        let bits: [Any] = [template.id,day,row.item.id,row.startMinute.map { $0 as Any } ?? NSNull()]
        return "tpl-"+hash(try JSONSerialization.data(withJSONObject: bits, options:[.withoutEscapingSlashes]))
    }

    static func capture(id: String,name: String,day: String,plans: [ActivityPlan],
                        activePlanID: String? = nil,goalAssignments: [String:String] = [:]) throws -> Template {
        let day = try normalizeDay(day)
        try validateAssignments(goalAssignments)
        guard activePlanID.map(validID) ?? true else { throw Failure.invalidOptions }
        let rows = try normalizePlans(plans)
            .filter { $0.day == day && !$0.completed && $0.id != activePlanID }
            .sorted(by: planLess)
        guard !rows.isEmpty else { throw Failure.emptyCapture }
        return try normalizeTemplate(Template(id: id,name: name,items: rows.map {
            Item(item: $0.item,startMinute: $0.startMinute,goalID: goalAssignments[$0.item.id])
        }))
    }

    static func preview(_ input: Input) throws -> Preview {
        let snapshot = try normalizeTemplate(input.template)
        let start = try normalizeDay(input.startDay)
        guard (1...12).contains(input.weeks), (1...1440).contains(input.endMinute),
              input.earliestStartMinute.map({ (0...1440).contains($0) }) ?? true,
              input.activePlanID.map(validID) ?? true else { throw Failure.invalidOptions }
        let existing = try normalizePlans(input.plans)
        try validateAssignments(input.goalAssignments)
        if let goals = input.goalIDs, !goals.allSatisfy(validID) { throw Failure.invalidGoal }
        let days = try (0..<input.weeks).map { try addDays(start,$0*7) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        let token = hash(try encoder.encode(Fingerprint(template:snapshot,startDay:start,weeks:input.weeks,
            endMinute:input.endMinute,activePlanID:input.activePlanID,
            plans:existing.sorted { $0.id < $1.id },
            goalAssignments:input.goalAssignments.sorted { $0.key < $1.key }.map { [$0.key,$0.value] },
            goalIDs:input.goalIDs?.sorted())))
        var ids = Dictionary(uniqueKeysWithValues:existing.map { ($0.id,$0) })
        var additions: [ActivityPlan] = []
        var skipped: [Skipped] = []
        var assignments: [Assignment] = []
        var assignmentConflicts: [AssignmentConflict] = []
        var assigned = Set<String>(), conflicts = Set<String>()
        let rows = snapshot.items.enumerated().sorted { a,b in
            let left = (a.element.startMinute,a.element.item.id), right = (b.element.startMinute,b.element.item.id)
            return left == right ? a.offset < b.offset : slotLess(left,right)
        }.map { $0.element }
        for day in days {
            // Completed plans and any currently active planned entry occupy
            // their existing time slots, even if the normal editor allows
            // editing history. Preview never changes or deletes those entries.
            var occupied = existing.filter { $0.day == day }.sorted(by: planLess)
            for row in rows {
                let id = try stableID(snapshot,day:day,row:row)
                let candidate = PlanRow(id:id,item:row.item,day:day,startMinute:row.startMinute,completed:false)
                func skip(_ reason: String,_ conflict: String? = nil) {
                    skipped.append(Skipped(day:day,itemID:row.item.id,startMinute:row.startMinute,
                                           reason:reason,conflictingPlanID:conflict))
                }
                if let prior = ids[id], prior.day != day || !sameSlot(prior,candidate) {
                    skip("id-conflict",prior.id); continue
                }
                if let duplicate = occupied.first(where:{ sameSlot($0,candidate) }) {
                    skip("duplicate",duplicate.id); continue
                }
                if input.recordedPlanIDs?.contains(id) == true {
                    skip("recorded",id); continue
                }
                // On the first date, skip a timed activity once its actual
                // start passes. Untimed captures and subsequent weeks are
                // still valid. Freshness follows the resulting exact preview,
                // not an irrelevant minute tick when no slot changed.
                if day == start, let earliest = input.earliestStartMinute,
                   let minute = row.startMinute, minute < earliest {
                    skip("elapsed"); continue
                }
                if let minute = row.startMinute, minute+row.item.minutes > input.endMinute {
                    skip("outside-day"); continue
                }
                if let collision = occupied.first(where:{ intersects($0,candidate) }) {
                    skip("overlap",collision.id); continue
                }
                additions.append(ActivityPlan(id:id,item:row.item,day:day,startMinute:row.startMinute))
                occupied.append(candidate); ids[id] = candidate
                if let goal = row.goalID {
                    let prior = input.goalAssignments[row.item.id]
                    if let goals = input.goalIDs, !goals.contains(goal) {
                        if conflicts.insert(row.item.id).inserted {
                            assignmentConflicts.append(AssignmentConflict(itemID:row.item.id,existingGoalID:prior,
                                                                         templateGoalID:goal,reason:"missing-goal"))
                        }
                    } else if let prior, prior != goal {
                        if conflicts.insert(row.item.id).inserted {
                            assignmentConflicts.append(AssignmentConflict(itemID:row.item.id,existingGoalID:prior,
                                                                         templateGoalID:goal,reason:"different-goal"))
                        }
                    } else if prior == nil, assigned.insert(row.item.id).inserted {
                        assignments.append(Assignment(itemID:row.item.id,goalID:goal))
                    }
                }
            }
        }
        return Preview(workspaceGeneration: input.workspaceGeneration, fingerprint:token,days:days,additions:additions,skipped:skipped,
                       assignments:assignments,assignmentConflicts:assignmentConflicts)
    }
    static func isFresh(_ preview: Preview,input: Input) -> Bool {
        guard let fresh = try? Self.preview(input) else { return false }
        return fresh == preview
    }
}
