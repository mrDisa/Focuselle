import Foundation

/// A pure, deterministic proposal for one local day. No app state, storage,
/// clock, or account access. The caller previews and revalidates a proposal
/// before applying it. Existing fixed commitments are never mutations.
enum ProPlanner {
    struct Window: Codable, Equatable {
        var startMinute: Int
        var endMinute: Int
    }

    struct Fixed: Codable, Equatable {
        var id: String
        var startMinute: Int
        var endMinute: Int
        var goalID: String?
        var candidateID: String?
        var status: String?

        init(id: String, startMinute: Int, endMinute: Int, goalID: String? = nil,
             candidateID: String? = nil, status: String? = nil) {
            self.id = id; self.startMinute = startMinute; self.endMinute = endMinute
            self.goalID = goalID; self.candidateID = candidateID; self.status = status
        }
    }

    struct Goal: Codable, Equatable {
        var id: String
        var title: String
        var targetMinutes: Int
        var completedMinutes: Int
        var daysRemaining: Int?
        var priority: Int?
        var deadlineDays: Int?

        init(id: String, title: String = "", targetMinutes: Int, completedMinutes: Int,
             daysRemaining: Int? = nil, priority: Int? = nil, deadlineDays: Int? = nil) {
            self.id = id; self.title = title; self.targetMinutes = targetMinutes
            self.completedMinutes = completedMinutes; self.daysRemaining = daysRemaining
            self.priority = priority; self.deadlineDays = deadlineDays
        }
    }

    struct Candidate: Codable, Equatable {
        var id: String
        var title: String
        var minutes: Int
        var goalID: String?
        var priority: Int?
        var deadlineDays: Int?
        var energy: Int?
        var status: String?
        var completionRate: Int?
        var splittable: Bool?
        /// Existing user-authored plans are distinct from generated goal suggestions.
        /// nil preserves the legacy/shared planner semantics.
        var intent: String?
        /// Native concrete activity linked to a goal, ranked before optional
        /// generic goal-time while the goal still needs a contribution.
        var goalAction: Bool?

        init(id: String, title: String = "", minutes: Int, goalID: String? = nil,
             priority: Int? = nil, deadlineDays: Int? = nil, energy: Int? = nil,
             status: String? = nil, completionRate: Int? = nil, splittable: Bool? = nil, intent: String? = nil, goalAction: Bool? = nil) {
            self.id = id; self.title = title; self.minutes = minutes; self.goalID = goalID
            self.priority = priority; self.deadlineDays = deadlineDays; self.energy = energy
            self.status = status; self.completionRate = completionRate; self.splittable = splittable; self.intent = intent; self.goalAction = goalAction
        }
    }

    struct Input: Codable, Equatable {
        var workspaceGeneration: UUID?
        var nowMinute: Int
        var endMinute: Int
        var budgetMinutes: Int?
        var windows: [Window]?
        var fixed: [Fixed]?
        var goals: [Goal]?
        var candidates: [Candidate]
        var energy: Int?
        var breakMinutes: Int?
        var focusBlockMinutes: Int?

        init(nowMinute: Int, endMinute: Int, budgetMinutes: Int? = nil,
             windows: [Window]? = nil, fixed: [Fixed]? = nil, goals: [Goal]? = nil,
             candidates: [Candidate], energy: Int? = nil, breakMinutes: Int? = nil,
             focusBlockMinutes: Int? = nil) {
            self.nowMinute = nowMinute; self.endMinute = endMinute; self.budgetMinutes = budgetMinutes
            self.windows = windows; self.fixed = fixed; self.goals = goals; self.candidates = candidates
            self.energy = energy; self.breakMinutes = breakMinutes; self.focusBlockMinutes = focusBlockMinutes
        }
    }

    struct Block: Codable, Equatable {
        var kind: String
        var candidateID: String?
        var goalID: String?
        var title: String?
        var startMinute: Int
        var endMinute: Int
        var reasons: [String]

        var minutes: Int { endMinute - startMinute }
    }

    struct Deferred: Codable, Equatable {
        var candidateID: String
        var reason: String
        var remainingMinutes: Int
    }

    struct GoalProgress: Codable, Equatable {
        var goalID: String
        var targetTodayMinutes: Int
        var fixedMinutes: Int
        var proposedMinutes: Int
        var remainingMinutes: Int
        var remainingTotalMinutes: Int
    }

    struct Proposal: Codable, Equatable {
        var workspaceGeneration: UUID?
        var fingerprint: String
        var blocks: [Block]
        var deferred: [Deferred]
        var goalProgress: [GoalProgress]
        var freeMinutes: Int
        var plannedMinutes: Int
        var restMinutes: Int
        var remainingFreeMinutes: Int
        var errors: [String]
    }

    private struct GoalState {
        var goal: Goal
        var remainingTotalMinutes: Int
        var targetTodayMinutes: Int
        var fixedMinutes = 0
        var proposedMinutes = 0

        var deficit: Int { max(0, targetTodayMinutes - fixedMinutes - proposedMinutes) }
    }

    private struct CandidateState {
        var candidate: Candidate
        var remaining: Int
        var fixed: Bool
    }

    private struct Normalized {
        var dayRange: Window
        var budget: Int?
        var windows: [Window]
        var fixed: [Fixed]
        var goals: [Goal]
        var candidates: [Candidate]
        var energy: Int?
        var breakMinutes: Int
        var focusBlockMinutes: Int
        var errors: [String]
    }

    private static func clamp(_ n: Int, _ lo: Int, _ hi: Int) -> Int {
        min(hi, max(lo, n))
    }

    private static func idOK(_ id: String?) -> Bool {
        guard let id = id else { return false }
        return !id.isEmpty && id.utf16.count <= 256
    }

    private static func priority(_ n: Int?) -> Int { n.map { clamp($0, 1, 3) } ?? 2 }

    private static func cleanEnergy(_ n: Int?) -> Int? {
        guard let n = n, (0...2).contains(n) else { return nil }
        return n
    }

    private static func idLess(_ a: String, _ b: String) -> Bool {
        a.utf16.lexicographicallyPrecedes(b.utf16)
    }

    private static func duration(_ w: Window) -> Int { w.endMinute - w.startMinute }

    private static func validRange(_ w: Window) -> Bool {
        w.startMinute >= 0 && w.endMinute <= 1440 && w.endMinute > w.startMinute
    }

    private static func intersect(_ a: Window, _ b: Window) -> Window {
        Window(startMinute: max(a.startMinute, b.startMinute), endMinute: min(a.endMinute, b.endMinute))
    }

    private static func merge(_ ranges: [Window]) -> [Window] {
        let arr = ranges.filter { duration($0) > 0 }.sorted {
            $0.startMinute != $1.startMinute ? $0.startMinute < $1.startMinute : $0.endMinute < $1.endMinute
        }
        var result: [Window] = []
        for r in arr {
            if let i = result.indices.last, result[i].endMinute >= r.startMinute {
                result[i].endMinute = max(result[i].endMinute, r.endMinute)
            } else {
                result.append(r)
            }
        }
        return result
    }

    private static func subtract(_ ranges: [Window], _ occupied: [Window]) -> [Window] {
        var result: [Window] = []
        for r in ranges {
            var cursor = r.startMinute
            for busy in occupied {
                if busy.endMinute <= cursor || busy.startMinute >= r.endMinute { continue }
                if cursor < busy.startMinute {
                    result.append(Window(startMinute: cursor, endMinute: busy.startMinute))
                }
                cursor = max(cursor, busy.endMinute)
                if cursor >= r.endMinute { break }
            }
            if cursor < r.endMinute { result.append(Window(startMinute: cursor, endMinute: r.endMinute)) }
        }
        return result
    }

    private static func normalize(_ input: Input) -> Normalized {
        var errors: [String] = []
        if input.nowMinute < 0 || input.endMinute > 1440 || input.endMinute < input.nowMinute {
            errors.append("invalid-day-range")
        }
        let dayRange = errors.isEmpty
            ? Window(startMinute: input.nowMinute, endMinute: input.endMinute)
            : Window(startMinute: 0, endMinute: 0)
        var sourceWindows = input.windows ?? (duration(dayRange) == 0 ? [] : [dayRange])
        if sourceWindows.count > 5000 { errors.append("too-many-windows"); sourceWindows = [] }
        if sourceWindows.contains(where: { !validRange($0) }) { errors.append("invalid-window") }
        let windows = merge(sourceWindows.filter { validRange($0) }.map { intersect($0, dayRange) })
        if let budget = input.budgetMinutes, budget < 0 { errors.append("invalid-budget") }
        let budget = input.budgetMinutes.map { clamp($0, 0, 1440) }

        var sourceFixed = input.fixed ?? []
        if sourceFixed.count > 5000 { errors.append("too-many-fixed"); sourceFixed = [] }
        var fixedIDs = Set<String>(), fixed: [Fixed] = []
        for var f in sourceFixed {
            let w = Window(startMinute: f.startMinute, endMinute: f.endMinute)
            guard validRange(w), idOK(f.id), fixedIDs.insert(f.id).inserted else {
                errors.append("invalid-fixed"); continue
            }
            if !idOK(f.goalID) { f.goalID = nil }
            if !idOK(f.candidateID) { f.candidateID = nil }
            if f.status?.isEmpty != false { f.status = "pending" }
            fixed.append(f)
        }
        fixed.sort {
            if $0.startMinute != $1.startMinute { return $0.startMinute < $1.startMinute }
            if $0.endMinute != $1.endMinute { return $0.endMinute < $1.endMinute }
            return idLess($0.id, $1.id)
        }

        var sourceGoals = input.goals ?? []
        if sourceGoals.count > 5000 { errors.append("too-many-goals"); sourceGoals = [] }
        var goalIDs = Set<String>(), goals: [Goal] = []
        for var g in sourceGoals {
            guard idOK(g.id), (0...100000).contains(g.targetMinutes),
                  (0...100000).contains(g.completedMinutes), goalIDs.insert(g.id).inserted else {
                errors.append("invalid-goal"); continue
            }
            g.daysRemaining = clamp(g.daysRemaining ?? 1, 1, 366)
            g.priority = priority(g.priority)
            g.deadlineDays = g.deadlineDays.map { clamp($0, -365, 366) }
            goals.append(g)
        }
        goals.sort { idLess($0.id, $1.id) }

        var sourceCandidates = input.candidates
        if sourceCandidates.count > 5000 { errors.append("too-many-candidates"); sourceCandidates = [] }
        var candidateIDs = Set<String>(), candidates: [Candidate] = []
        for var c in sourceCandidates {
            guard idOK(c.id), (1...1440).contains(c.minutes), candidateIDs.insert(c.id).inserted else {
                errors.append("invalid-candidate"); continue
            }
            if !idOK(c.goalID) || !goalIDs.contains(c.goalID ?? "") { c.goalID = nil }
            c.priority = c.priority.map { priority($0) }
            c.deadlineDays = c.deadlineDays.map { clamp($0, -365, 366) }
            c.energy = cleanEnergy(c.energy)
            c.completionRate = c.completionRate.map { clamp($0, 0, 100) }
            c.status = c.status?.isEmpty == false ? c.status : "pending"
            c.splittable = c.splittable == true
            c.intent = ["planned", "missed", "reschedule", "habit"].contains(c.intent ?? "") ? c.intent : nil
            c.goalAction = c.goalAction == true && c.goalID != nil ? true:nil
            candidates.append(c)
        }
        candidates.sort { idLess($0.id, $1.id) }
        return Normalized(dayRange: dayRange, budget: budget, windows: windows, fixed: fixed, goals: goals,
                          candidates: candidates, energy: cleanEnergy(input.energy),
                          breakMinutes: clamp(input.breakMinutes ?? 10, 0, 45),
                          focusBlockMinutes: clamp(input.focusBlockMinutes ?? 50, 15, 180),
                          errors: Set(errors).sorted(by: idLess))
    }

    // Stable semantic fingerprint (not an authorization primitive). A second
    // check of each concrete interval is still required in the caller.
    private static func fingerprint(_ n: Normalized) -> String {
        var atoms: [String] = []
        func string(_ v: Int?) -> String? { v.map { String($0) } }
        func atom(_ value: String?) {
            guard let value = value else { atoms.append("-"); return }
            atoms.append("\(value.utf8.count):\(value)")
        }
        func seq(_ values: [String?]) {
            atom(String(values.count))
            for value in values { atom(value) }
        }
        seq([string(n.dayRange.startMinute), string(n.dayRange.endMinute), string(n.budget),
             string(n.energy), string(n.breakMinutes), string(n.focusBlockMinutes)])
        seq(n.errors.map { Optional($0) })
        atom(String(n.windows.count))
        for w in n.windows { seq([string(w.startMinute), string(w.endMinute)]) }
        atom(String(n.fixed.count))
        for f in n.fixed {
            seq([f.id, string(f.startMinute), string(f.endMinute), f.goalID, f.candidateID, f.status])
        }
        atom(String(n.goals.count))
        for g in n.goals {
            seq([g.id, g.title, string(g.targetMinutes), string(g.completedMinutes),
                 string(g.daysRemaining), string(g.priority), string(g.deadlineDays)])
        }
        atom(String(n.candidates.count))
        for c in n.candidates {
            seq([c.id, c.title, string(c.minutes), c.goalID, string(c.priority), string(c.deadlineDays),
                 string(c.energy), string(c.completionRate), c.status, c.splittable == true ? "1" : "0"])
        }
        // Optional native intent participates in freshness without changing the existing shared fixtures.
        let explicit = n.candidates.filter { $0.intent != nil }
        if !explicit.isEmpty {
            atom("native-intent-v1")
            for c in explicit { seq([c.id, c.intent]) }
        }
        let actions = n.candidates.filter { $0.goalAction == true }
        if !actions.isEmpty {
            atom("native-goal-action-v1")
            for c in actions { atom(c.id) }
        }
        var a: UInt32 = 2166136261
        var b: UInt32 = 0x9e3779b9
        for v in atoms.joined(separator: "|").utf8 {
            a = (a ^ UInt32(v)) &* 16777619
            b = (b ^ UInt32(v)) &* 2246822519
        }
        func hex(_ n: UInt32) -> String {
            let s = String(n, radix: 16)
            return String(repeating: "0", count: max(0, 8 - s.count)) + s
        }
        return hex(a) + hex(b)
    }

    private static func goalTargets(_ n: Normalized) -> [String: GoalState] {
        var map: [String: GoalState] = [:]
        for g in n.goals {
            let remaining = max(0, g.targetMinutes - g.completedMinutes)
            let days = g.daysRemaining ?? 1
            let effective = min(days, g.deadlineDays.map { max(1, $0 + 1) } ?? days)
            let pace = (remaining + effective - 1) / effective
            map[g.id] = GoalState(goal: g, remainingTotalMinutes: remaining, targetTodayMinutes: pace)
        }
        var claimed: [Window] = []
        for f in n.fixed {
            let clipped = intersect(Window(startMinute: f.startMinute, endMinute: f.endMinute), n.dayRange)
            guard duration(clipped) > 0 else { continue }
            if let id = f.goalID, var value = map[id], f.status != "completed" {
                value.fixedMinutes += subtract([clipped], claimed).reduce(0) { $0 + duration($1) }
                map[id] = value
            }
            claimed = merge(claimed + [clipped])
        }
        return map
    }

    private static func taskDue(_ c: CandidateState) -> Bool {
        if let d = c.candidate.deadlineDays { return d <= 0 }
        return false
    }

    private static func score(_ c: CandidateState, _ g: GoalState?, _ n: Normalized) -> Int {
        let p = c.candidate.priority ?? g?.goal.priority ?? 2
        let d = [c.candidate.deadlineDays, g?.goal.deadlineDays].compactMap { $0 }.min() ?? 999999
        let due = d <= 0 ? 10000 + min(365, -d) : d <= 1 ? 5000 : d <= 3 ? 2500 : d <= 7 ? 800 : 0
        let needed = g?.deficit ?? 0
        let behind = needed > 0 ? 800 + min(500, needed) : 0
        let history = c.candidate.completionRate.map { Int(floor(Double($0 - 50) / 5)) } ?? 0
        var energyFit = 0
        if let energy = n.energy, let taskEnergy = c.candidate.energy {
            energyFit = taskEnergy <= energy ? 10 : -20 * (taskEnergy - energy)
        }
        // Honor the user’s existing commitments before invented optional work,
        // but do not override the much stronger imminent-deadline score.
        let intent = ["missed", "reschedule"].contains(c.candidate.intent ?? "") ? 750 : c.candidate.intent == "planned" ? 500 : c.candidate.intent == "habit" ? 350 : 0
        return due + p * 300 + behind + history + energyFit + intent + (c.candidate.goalAction == true ? 150:0)
    }

    private static func eligible(_ c: CandidateState, _ g: GoalState?) -> Bool {
        c.remaining > 0 && c.candidate.status == "pending" && !c.fixed
            && (c.candidate.intent != nil || g == nil || (g?.deficit ?? 0) > 0 || taskDue(c))
    }

    private static func reasonCodes(_ c: CandidateState, _ g: GoalState?, _ n: Normalized,
                                    isSplit: Bool) -> [String] {
        var reasons: [String] = []
        if c.candidate.intent == "planned" { reasons.append("user-planned") }
        if c.candidate.intent == "habit" { reasons.append("daily-habit") }
        if c.candidate.intent == "missed" { reasons.append("missed-activity") }
        if c.candidate.intent == "reschedule" { reasons.append("selected-reschedule") }
        if (g?.deficit ?? 0) > 0 { reasons.append("goal-behind") }
        if c.candidate.goalAction == true { reasons.append("concrete-goal-action") }
        if (c.candidate.deadlineDays ?? 999999) <= 7 || (g?.goal.deadlineDays ?? 999999) <= 7 {
            reasons.append("deadline")
        }
        if (c.candidate.priority ?? g?.goal.priority ?? 2) == 3 { reasons.append("priority") }
        if let r = c.candidate.completionRate, r >= 80 { reasons.append("history-achievable") }
        if let r = c.candidate.completionRate, r < 40 { reasons.append("history-conservative") }
        if let energy = n.energy, let taskEnergy = c.candidate.energy, taskEnergy <= energy {
            reasons.append("energy-fit")
        }
        if isSplit { reasons.append("partial") }
        reasons.append("fits-window")
        return reasons
    }

    private static func desiredLength(_ c: CandidateState, _ g: GoalState?, _ n: Normalized) -> Int {
        guard c.candidate.splittable == true else { return c.remaining }
        var target = c.remaining
        if let g = g, !taskDue(c) { target = max(1, g.deficit) }
        return min(c.remaining, n.focusBlockMinutes, target)
    }

    private static func fit(_ c: CandidateState, _ g: GoalState?, _ n: Normalized,
                            capacity: Int, continuousWork: Int) -> (length: Int, rest: Int)? {
        let desired = desiredLength(c, g, n)
        let threshold = min(10, desired)
        let needsRest = continuousWork > 0 && n.breakMinutes > 0
            && (continuousWork >= n.focusBlockMinutes
                || (continuousWork >= n.focusBlockMinutes / 2 && continuousWork + desired > n.focusBlockMinutes + min(10, n.focusBlockMinutes / 5)))
        let rest = needsRest ? n.breakMinutes : 0
        let space = capacity - rest
        let length = c.candidate.splittable == true ? min(desired, space) : desired <= space ? desired : 0
        if (c.candidate.splittable == true && length < threshold) || length <= 0 { return nil }
        return (length, rest)
    }

    /// Full available calendar windows, independent of the requested budget.
    static func availableWindows(_ input: Input) -> [Window] {
        let n = normalize(input)
        guard n.errors.isEmpty else { return [] }
        let occupied = merge(n.fixed.map { Window(startMinute: $0.startMinute, endMinute: $0.endMinute) })
        return subtract(n.windows, occupied)
    }

    /// Remaining contribution after actual time and fixed calendar time.
    /// The native adapter uses this to avoid inventing a second commitment
    /// merely because a linked goal still has a nonzero total target.
    static func goalDeficits(_ input: Input) -> [String: Int] {
        let normalized = normalize(input)
        guard normalized.errors.isEmpty else { return [:] }
        return goalTargets(normalized).mapValues(\.deficit)
    }

    static func make(_ input: Input) -> Proposal {
        let n = normalize(input)
        var goals = goalTargets(n)
        let fingerprintValue = fingerprint(n)
        let occupied = merge(n.fixed.map { Window(startMinute: $0.startMinute, endMinute: $0.endMinute) })
        let free = subtract(n.windows, occupied)
        let available = free.reduce(0) { $0 + duration($1) }
        let freeMinutes = n.errors.isEmpty ? min(available, n.budget ?? available) : 0
        var budget = freeMinutes, planned = 0, rested = 0
        let fixedCandidateIDs = Set(n.fixed.map { $0.candidateID ?? $0.id })
        var candidates = n.candidates.map {
            CandidateState(candidate: $0, remaining: $0.minutes, fixed: fixedCandidateIDs.contains($0.id))
        }
        var blocks: [Block] = []
        func goalFor(_ i: Int) -> GoalState? {
            guard let id = candidates[i].candidate.goalID else { return nil }
            return goals[id]
        }

        if n.errors.isEmpty {
            var lastEnd: Int?, continuousWork = 0
            for (slotIndex, window) in free.enumerated() {
                if budget <= 0 { break }
                var cursor = window.startMinute
                if lastEnd == nil || cursor - (lastEnd ?? cursor) >= n.breakMinutes { continuousWork = 0 }
                while cursor < window.endMinute && budget > 0 {
                    let capacity = min(window.endMinute - cursor, budget)
                    let ordered = candidates.indices.filter { eligible(candidates[$0], goalFor($0)) }.sorted {
                        let a = score(candidates[$0], goalFor($0), n), b = score(candidates[$1], goalFor($1), n)
                        return a != b ? a > b : idLess(candidates[$0].candidate.id, candidates[$1].candidate.id)
                    }
                    var chosen: (index: Int, length: Int, rest: Int)?
                    for (orderIndex, i) in ordered.enumerated() {
                        let c = candidates[i], g = goalFor(i)
                        guard let f = fit(c, g, n, capacity: capacity, continuousWork: continuousWork) else { continue }
                        let later = free.dropFirst(slotIndex + 1)
                        let starved = ordered.prefix(orderIndex).contains { h in
                            let candidate = candidates[h], hg = goalFor(h)
                            if fit(candidate, hg, n, capacity: capacity, continuousWork: continuousWork) != nil {
                                return false
                            }
                            for w in later {
                                if let next = fit(candidate, hg, n, capacity: min(duration(w), budget), continuousWork: 0) {
                                    return budget - f.length - f.rest < next.length + next.rest
                                }
                            }
                            return false
                        }
                        if starved { continue }
                        chosen = (i, f.length, f.rest)
                        break
                    }
                    guard let pick = chosen else { break }
                    let i = pick.index, c = candidates[i], g = goalFor(i)
                    if pick.rest > 0 {
                        blocks.append(Block(kind: "break", candidateID: nil, goalID: nil, title: nil,
                                            startMinute: cursor, endMinute: cursor + pick.rest, reasons: ["rest"]))
                        cursor += pick.rest; budget -= pick.rest; rested += pick.rest; continuousWork = 0
                    }
                    let reasons = reasonCodes(c, g, n, isSplit: pick.length < c.remaining)
                    blocks.append(Block(kind: "activity", candidateID: c.candidate.id,
                                        goalID: c.candidate.goalID, title: c.candidate.title,
                                        startMinute: cursor, endMinute: cursor + pick.length, reasons: reasons))
                    cursor += pick.length; budget -= pick.length; planned += pick.length
                    continuousWork += pick.length; lastEnd = cursor
                    candidates[i].remaining -= pick.length
                    if let id = c.candidate.goalID, var value = goals[id] {
                        value.proposedMinutes += pick.length
                        goals[id] = value
                    }
                }
            }
        }
        let deferred = candidates.indices.filter {
            candidates[$0].remaining > 0 && candidates[$0].candidate.status == "pending" && !candidates[$0].fixed
        }.map { i -> Deferred in
            let c = candidates[i]
            let why: String
            if !n.errors.isEmpty { why = "invalid-input" }
            else if let goal = goalFor(i), goal.deficit <= 0, !taskDue(c), c.candidate.intent == nil { why = "goal-met" }
            else { why = "no-time" }
            return Deferred(candidateID: c.candidate.id, reason: why, remainingMinutes: c.remaining)
        }
        let progress = n.goals.compactMap { goal -> GoalProgress? in
            guard let g = goals[goal.id] else { return nil }
            return GoalProgress(goalID: goal.id, targetTodayMinutes: g.targetTodayMinutes,
                                fixedMinutes: g.fixedMinutes, proposedMinutes: g.proposedMinutes,
                                remainingMinutes: g.deficit, remainingTotalMinutes: g.remainingTotalMinutes)
        }
        return Proposal(workspaceGeneration: input.workspaceGeneration, fingerprint: fingerprintValue, blocks: blocks, deferred: deferred, goalProgress: progress,
                        freeMinutes: freeMinutes, plannedMinutes: planned, restMinutes: rested,
                        remainingFreeMinutes: freeMinutes - planned - rested, errors: n.errors)
    }

    static func isFresh(_ proposal: Proposal, input: Input) -> Bool {
        guard proposal.workspaceGeneration == input.workspaceGeneration, proposal.errors.isEmpty else { return false }
        return proposal == make(input)
    }
}
