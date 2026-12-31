import Foundation

@main
struct ProTemplatesTests {
    static func fail(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("Malformed template was accepted") }
        catch { }
    }
    static func main() throws {
        let work = Pastime(id:"edit",category:"work",minutes:60,energy:1,resource:"none",name:"Монтаж")
        let study = Pastime(id:"learn",category:"study",minutes:45,energy:2,resource:"none",name:"Учёба")
        let rest = Pastime(id:"rest",category:"rest",minutes:15,energy:0,resource:"none",name:"Перерыв")
        let walk = Pastime(id:"walk",category:"rest",minutes:30,energy:0,resource:"none",name:"Прогулка")
        let goals = ["edit":"goal-edit","learn":"goal-learn","walk":"goal-rest"]
        let source = [
            ActivityPlan(id:"s1",item:work,day:"2026-12-28",startMinute:540),
            ActivityPlan(id:"s2",item:study,day:"2026-12-28",startMinute:600,completedAt:.now),
            ActivityPlan(id:"s3",item:rest,day:"2026-12-28",startMinute:690),
            ActivityPlan(id:"s4",item:walk,day:"2026-12-28"),
            ActivityPlan(id:"s5",item:study,day:"2026-12-29",startMinute:780)
        ]
        let captured = try ProTemplates.capture(id:"tpl-study",name:"  Рабочий день ",
                                                day:"Mon Dec 28 2026",plans:source,
                                                activePlanID:"s3",goalAssignments:goals)
        precondition(captured.name == "Рабочий день")
        precondition(captured.items == [
            .init(item:work,startMinute:540,goalID:"goal-edit"),.init(item:walk,goalID:"goal-rest")
        ])
        precondition(source.count == 5)
        fail { _ = try ProTemplates.capture(id:"x",name:"x",day:"2026-12-27",plans:source) }
        fail { _ = try ProTemplates.capture(id:"x",name:"x",day:"2027-02-29",plans:source) }

        let patterned = ProTemplates.Template(id:"pattern1",name:"Работа и отдых",items:[
            .init(item:work,startMinute:540,goalID:"goal-edit"),
            .init(item:study,startMinute:610,goalID:"goal-learn"),
            .init(item:rest,startMinute:650),
            .init(item:walk,goalID:"goal-rest"),
            .init(item:rest,startMinute:1370),
            .init(item:work,startMinute:540,goalID:"goal-edit")
        ])
        var shortened = study
        shortened.minutes = 20
        let existing = [
            ActivityPlan(id:"existing-a",item:shortened,day:"2026-12-29",startMinute:555),
            ActivityPlan(id:"existing-b",item:walk,day:"2027-01-05"),
            ActivityPlan(id:"existing-done",item:rest,day:"2027-01-05",startMinute:625,completedAt:.now)
        ]
        let input = ProTemplates.Input(template:patterned,startDay:"Tue Dec 29 2026",weeks:2,plans:existing,
                                       activePlanID:"existing-a",goalAssignments:["learn":"existing-goal"],
                                       goalIDs:["goal-edit","goal-learn","goal-rest"],endMinute:1260)
        let preview = try ProTemplates.preview(input)
        var scoped = input
        scoped.workspaceGeneration = UUID()
        let scopedPreview = try ProTemplates.preview(scoped)
        precondition(ProTemplates.isFresh(scopedPreview, input: scoped))
        precondition(!ProTemplates.isFresh(preview, input: scoped))
        scoped.workspaceGeneration = UUID()
        precondition(!ProTemplates.isFresh(scopedPreview, input: scoped))
        let reopened = try ProTemplates.preview(scoped)
        precondition(reopened.additions == scopedPreview.additions)
        precondition(preview.days == ["2026-12-29","2027-01-05"])
        precondition(preview.additions.count == 4)
        precondition(preview.additions.map(\.day) == ["2026-12-29","2026-12-29","2027-01-05","2027-01-05"])
        precondition(preview.additions.map { $0.item.id } == ["learn","walk","edit","rest"])
        precondition(preview.additions.map(\.startMinute) == [610,nil,540,650])
        precondition(preview.skipped.count == 8)
        precondition(preview.skipped.filter { $0.reason == "outside-day" }.count == 2)
        for id in ["existing-a","existing-done"] {
            precondition(preview.skipped.contains { $0.reason == "overlap" && $0.conflictingPlanID == id })
        }
        precondition(preview.skipped.contains { $0.reason == "duplicate" && $0.conflictingPlanID == "existing-b" })
        precondition(preview.assignments.map(\.itemID) == ["walk","edit"])
        precondition(preview.assignments.map(\.goalID) == ["goal-rest","goal-edit"])
        precondition(preview.assignmentConflicts.count == 1 && preview.assignmentConflicts[0].reason == "different-goal")
        precondition(existing.count == 3 && ProTemplates.isFresh(preview,input:input))
        var reordered = input
        reordered.plans.reverse()
        precondition(ProTemplates.isFresh(preview,input:reordered))
        reordered.endMinute = 1200
        precondition(!ProTemplates.isFresh(preview,input:reordered))
        var applied = input
        applied.plans += preview.additions
        let second = try ProTemplates.preview(applied)
        precondition(second.additions.isEmpty && second.assignments.isEmpty)
        precondition(!ProTemplates.isFresh(preview,input:applied))
        precondition(Set(preview.additions.map(\.id)).count == preview.additions.count)
        var conflict = input
        var usedID = preview.additions[0]
        usedID.day = "2026-12-30"
        conflict.plans.append(usedID)
        let blocked = try ProTemplates.preview(conflict)
        precondition(blocked.skipped.contains { $0.reason == "id-conflict" && $0.conflictingPlanID == usedID.id })
        precondition(!blocked.additions.contains { $0.id == usedID.id })

        let missing = try ProTemplates.preview(.init(template:captured,startDay:"2027-01-03",plans:[],goalIDs:[]))
        precondition(missing.additions.count == 2 && missing.assignments.isEmpty && missing.assignmentConflicts.count == 2)
        precondition(missing.assignmentConflicts.allSatisfy { $0.reason == "missing-goal" })
        let repeatPreview = try ProTemplates.preview(.init(template:captured,startDay:"2027-03-07",weeks:3,plans:[]))
        precondition(repeatPreview.days == ["2027-03-07","2027-03-14","2027-03-21"])
        fail { _ = try ProTemplates.preview(.init(template:captured,startDay:"2026-12-29",weeks:13,plans:[])) }
        fail { _ = try ProTemplates.preview(.init(template:captured,startDay:"2026-12-29",plans:[source[0],source[0]])) }

        // Applying a saved morning routine this afternoon must skip elapsed
        // slots today, but preserve the same times on later repeated days.
        let liveTemplate = ProTemplates.Template(id:"morning",name:"Morning",items:[
            .init(item:work,startMinute:540),
            .init(item:study,startMinute:610),
            .init(item:walk)
        ])
        var live = ProTemplates.Input(template:liveTemplate,startDay:"2026-12-29",weeks:2,plans:[])
        live.earliestStartMinute = 600
        let livePreview = try ProTemplates.preview(live)
        precondition(livePreview.skipped.count == 1 && livePreview.skipped[0].reason == "elapsed")
        precondition(livePreview.additions.map(\.startMinute) == [610,nil,540,610,nil])
        var advanced = live
        advanced.earliestStartMinute = 605
        precondition(ProTemplates.isFresh(livePreview,input:advanced),
                     "A minute tick that changes no visible addition does not invalidate a template")
        advanced.earliestStartMinute = 611
        precondition(!ProTemplates.isFresh(livePreview,input:advanced))
        let elapsed = try ProTemplates.preview(advanced)
        precondition(elapsed.skipped.filter { $0.reason == "elapsed" }.count == 2)
        precondition(elapsed.additions.filter { $0.day == "2026-12-29" }.allSatisfy{$0.startMinute==nil})
        var recorded = live
        let recordedID = livePreview.additions.first!.id
        recorded.recordedPlanIDs = [recordedID]
        let noReplay = try ProTemplates.preview(recorded)
        precondition(noReplay.skipped.contains{$0.reason=="recorded" && $0.conflictingPlanID==recordedID})
        precondition(!noReplay.additions.contains{$0.id==recordedID} && !ProTemplates.isFresh(livePreview,input:recorded))
        var invalidCutoff = live;invalidCutoff.earliestStartMinute = 1441
        fail { _ = try ProTemplates.preview(invalidCutoff) }

        // ID parity fixtures computed with the shipped JS engine.
        let crossA = ProTemplates.Template(id:"cross-test",name:"Test",items:[.init(item:walk)])
        let crossB = ProTemplates.Template(id:"cross-test",name:"Test",items:[.init(item:walk,startMinute:540)])
        let a = try ProTemplates.preview(.init(template:crossA,startDay:"2026-12-29",plans:[]))
        let b = try ProTemplates.preview(.init(template:crossB,startDay:"2026-12-29",plans:[]))
        precondition(a.additions[0].id == "tpl-629fd0837f5b2794")
        precondition(b.additions[0].id == "tpl-121b0683dfe8bcb6")
        print("PASS: day templates capture, scheduler conflicts, weekly repeat, stale preview, idempotence and JS ID parity")
    }
}
