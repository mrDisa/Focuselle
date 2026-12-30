// Standalone platform-independent tests:
// swiftc Focuselle/Models/ProPlanner.swift Tests/ProPlannerTests.swift -o /tmp/pro-planner-tests
// /tmp/pro-planner-tests Tests/ProPlannerFixtures.json
import Foundation

@main
struct ProPlannerTests {
    struct Fixture: Decodable {
        var name: String
        var input: ProPlanner.Input
        var expected: ProPlanner.Proposal
    }

    static func verify(_ input: ProPlanner.Input, _ proposal: ProPlanner.Proposal) {
        let blocks = proposal.blocks
        precondition(proposal.plannedMinutes >= 0 && proposal.restMinutes >= 0 && proposal.remainingFreeMinutes >= 0)
        precondition(proposal.plannedMinutes == blocks.filter { $0.kind == "activity" }.reduce(0) { $0 + $1.minutes })
        precondition(proposal.restMinutes == blocks.filter { $0.kind == "break" }.reduce(0) { $0 + $1.minutes })
        precondition(proposal.freeMinutes == proposal.plannedMinutes + proposal.restMinutes + proposal.remainingFreeMinutes)
        if let budget = input.budgetMinutes { precondition(proposal.freeMinutes <= budget) }
        var usage: [String: Int] = [:]
        for (i, block) in blocks.enumerated() {
            precondition(block.startMinute >= input.nowMinute && block.endMinute <= input.endMinute && block.minutes > 0)
            if i > 0 { precondition(block.startMinute >= blocks[i - 1].endMinute) }
            precondition((input.fixed ?? []).allSatisfy {
                block.endMinute <= $0.startMinute || block.startMinute >= $0.endMinute
            })
            if let windows = input.windows {
                for minute in block.startMinute..<block.endMinute {
                    precondition(windows.contains { minute >= $0.startMinute && minute < $0.endMinute })
                }
            }
            if block.kind == "activity" {
                guard let id = block.candidateID, let c = input.candidates.first(where: { $0.id == id }) else {
                    preconditionFailure("Unknown candidate")
                }
                precondition(c.status == nil || c.status == "pending")
                precondition(!(input.fixed ?? []).contains { ($0.candidateID ?? $0.id) == id })
                let previous = usage[id] ?? 0
                precondition(c.splittable == true || previous == 0)
                usage[id] = previous + block.minutes
                precondition((usage[id] ?? 0) <= c.minutes)
            } else {
                precondition(block.kind == "break")
                precondition(i > 0 && i < blocks.count - 1)
                precondition(blocks[i + 1].kind == "activity" && blocks[i + 1].startMinute == block.endMinute)
            }
        }
        for goal in proposal.goalProgress {
            let sum = blocks.filter { $0.kind == "activity" && $0.goalID == goal.goalID }.reduce(0) { $0 + $1.minutes }
            precondition(sum == goal.proposedMinutes)
            precondition(goal.remainingMinutes == max(0, goal.targetTodayMinutes - goal.fixedMinutes - goal.proposedMinutes))
        }
    }

    static func main() throws {
        let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Tests/ProPlannerFixtures.json"
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let fixtures = try JSONDecoder().decode([Fixture].self, from: data)
        for fixture in fixtures {
            let got = ProPlanner.make(fixture.input)
            precondition(got == fixture.expected, "JS / Swift fixture mismatch: \(fixture.name)\nExpected: \(fixture.expected)\nActual: \(got)")
            verify(fixture.input, got)
            precondition(ProPlanner.isFresh(got, input: fixture.input) == got.errors.isEmpty)
        }
        let byName = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.name, $0) })
        let everyday = byName["everyday"]!
        let initial = ProPlanner.make(everyday.input)
        precondition(initial.plannedMinutes == 105 && initial.restMinutes == 10)
        var scoped = everyday.input
        scoped.workspaceGeneration = UUID()
        let draft = ProPlanner.make(scoped)
        precondition(ProPlanner.isFresh(draft, input: scoped))
        precondition(!ProPlanner.isFresh(initial, input: scoped))
        var modified = draft
        modified.blocks.removeAll()
        precondition(!ProPlanner.isFresh(modified, input: scoped))
        scoped.workspaceGeneration = UUID()
        precondition(!ProPlanner.isFresh(draft, input: scoped))
        var moved = everyday.input
        moved.nowMinute += 1
        precondition(!ProPlanner.isFresh(initial, input: moved))
        var reordered = everyday.input
        reordered.goals = reordered.goals.map { Array($0.reversed()) }
        reordered.candidates.reverse()
        precondition(ProPlanner.isFresh(initial, input: reordered))
        var newCommitment = everyday.input
        newCommitment.fixed = [ProPlanner.Fixed(id: "new-fixed", startMinute: 550, endMinute: 560)]
        precondition(!ProPlanner.isFresh(initial, input: newCommitment))
        let revised = ProPlanner.make(newCommitment)
        verify(newCommitment, revised)
        precondition(revised != initial)
        precondition(!ProPlanner.isFresh(initial, input: byName["replan"]!.input))
        // Native product semantics: a completed daily target must not hide a
        // real user-authored appointment; suggested goal work remains optional.
        let goal = ProPlanner.Goal(id:"g",targetMinutes:60,completedMinutes:60)
        let planned = ProPlanner.Candidate(id:"manual",title:"Finish edit",minutes:25,goalID:"g",intent:"planned")
        let missed = ProPlanner.Candidate(id:"missed",title:"Missed English",minutes:20,goalID:"g",intent:"missed")
        let automatic = ProPlanner.Candidate(id:"suggest",minutes:15,goalID:"g",splittable:true)
        var scenario = ProPlanner.Input(nowMinute:720,endMinute:850,budgetMinutes:70,
            fixed:[.init(id:"meeting",startMinute:740,endMinute:780)],
            goals:[goal],candidates:[planned,missed,automatic])
        var result=ProPlanner.make(scenario)
        verify(scenario,result)
        precondition(result.blocks.contains { $0.candidateID == "missed" && $0.startMinute == 720 && $0.reasons.contains("missed-activity") })
        precondition(result.blocks.contains { $0.candidateID == "manual" && $0.startMinute >= 780 && $0.reasons.contains("user-planned") })
        precondition(result.deferred == [.init(candidateID:"suggest",reason:"goal-met",remainingMinutes:15)])
        precondition(result.goalProgress.first?.targetTodayMinutes == 0)
        var changedIntent=scenario; changedIntent.candidates[0].intent=nil
        precondition(!ProPlanner.isFresh(result,input:changedIntent))
        scenario.budgetMinutes=20
        result=ProPlanner.make(scenario)
        verify(scenario,result)
        precondition(result.plannedMinutes == 20 && result.deferred.contains(.init(candidateID:"manual",reason:"no-time",remainingMinutes:25)))
        // A near deadline must still win when both real plans fit.
        let urgent=ProPlanner.Candidate(id:"deadline",minutes:20,deadlineDays:0)
        scenario.candidates.append(urgent)
        result=ProPlanner.make(scenario); verify(scenario,result)
        precondition(result.blocks.first?.candidateID == "deadline")
        precondition(result.deferred.contains(.init(candidateID:"missed",reason:"no-time",remainingMinutes:20)))
        print("PASS ProPlanner: \(fixtures.count) cross-platform fixtures, stale/replan, manual intent, overloaded day, and deadlines")
    }
}
