import Foundation

@main
struct NativeProPlanningTests {
    static func main() throws {
        let calendar=Calendar.current
        let now=LocalDay.date("2026-12-30")!.addingTimeInterval(10*3600+15*60+30)
        let today=LocalDay.string(now)
        let tomorrow=calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:now))!
        let futureKey=LocalDay.string(tomorrow)
        let scope=UUID()
        let goal=PersonalGoal(id:"g",title:"Монтаж",targetMinutes:60)
        let linkA=Pastime(id:"slow",category:"work",minutes:60,energy:1,resource:"none",name:"Монтаж длинный")
        let linkB=Pastime(id:"habit",category:"work",minutes:45,energy:1,resource:"none",name:"Монтаж практика")
        let fixedItem=Pastime(id:"meeting",category:"work",minutes:90,energy:1,resource:"none",name:"Meeting")
        let flexItem=Pastime(id:"flex",category:"work",minutes:15,energy:1,resource:"none",name:"Read")
        var book=DayBook()
        book.dayEndMinutes=840
        book.own=[linkA,linkB,fixedItem,flexItem]
        book.goalAssignments=[linkA.id:goal.id,linkB.id:goal.id]
        for (index, minutes) in [30,35,40,35,180].enumerated() {
            let date=calendar.date(byAdding:.day,value:-index-1,to:calendar.startOfDay(for:now))!
            let start=date.addingTimeInterval(9*3600)
            let id="historical-"+String(index)
            let e=DayEntry(id:id,item:linkB,start:start,end:start.addingTimeInterval(Double(minutes*60)),goalID:goal.id,planID:id)
            book.history.append(e)
            if index==0 { // same precise record from another device, distinct ID: no double duration
                var duplicate=e;duplicate.id += "-duplicate";book.history.append(duplicate)
            }
            book.activityPlans=(book.activityPlans ?? [])+[ActivityPlan(id:id,item:linkB,day:LocalDay.string(date),
                startMinute:540,completedAt:start,review:nil)]
        }
        let yesterday=calendar.date(byAdding:.day,value:-1,to:calendar.startOfDay(for:now))!
        book.habitChecks=[LocalDay.string(yesterday):[linkB.id]]
        // Explicit partial record and skipped mark; no mark on elapsed plan.
        var partialItem=linkB;partialItem.minutes=60
        let partial=ActivityPlan(id:"partial",item:partialItem,day:LocalDay.string(yesterday),startMinute:600,
            review:PlanReview(outcome:.partial,entryID:"partial-entry",minutes:15))
        let skipped=ActivityPlan(id:"skipped",item:linkB,day:LocalDay.string(yesterday),startMinute:700,
            review:PlanReview(outcome:.skipped,entryID:nil,minutes:nil))
        let unmarked=ActivityPlan(id:"unknown",item:linkB,day:LocalDay.string(yesterday),startMinute:780)
        book.activityPlans! += [partial,skipped,unmarked]
        let evidence=NativeProPlanning.evidence(book:book,sessions:[],date:now,now:now)[linkB.id]!
        precondition(evidence.durations == [30,35,35,40,180])
        precondition(evidence.median==35 && evidence.days==5 && evidence.habitDays==1)
        precondition(evidence.done==5 && evidence.partial==1 && evidence.skipped==1 && evidence.partialCredit==0.25)
        precondition(evidence.completionRate==75)
        precondition(NativeProPlanning.observedStart(book:book,sessions:[],before:now)==540)

        func build(_ b:DayBook, date:Date=now, goals:[PersonalGoal]=[goal], budget:Int?=nil,
                   adaptive:Bool=false, moves:Set<String>=[], earliest:Int?=nil, stamp:Date=now,
                   workspace:UUID=scope) throws -> ProWorkspacePlan {
            try NativeProPlanning.build(book:b,goals:goals,sessions:[],goalActivity:[],items:b.own,
                title:{$0.name ?? $0.id},workspace:workspace,date:date,budget:budget,energy:nil,
                adaptive:adaptive,moveIDs:moves,earliest:earliest,now:stamp)
        }
        func apply(_ draft:ProWorkspacePlan,_ fresh:ProWorkspacePlan,_ b:DayBook,now:Date=now)throws->DayBook{
            try NativeProPlanning.applying(draft,fresh:fresh,book:b,items:b.own,breakTitle:"Break",now:now)
        }
        let fixed=ActivityPlan(id:"fixed",item:fixedItem,day:today,startMinute:650)
        let past=ActivityPlan(id:"past",item:flexItem,day:today,startMinute:500)
        let completed=ActivityPlan(id:"today-done",item:flexItem,day:today,startMinute:570,completedAt:now)
        book.activityPlans! += [fixed,past,completed]
        let smart=try build(book)
        precondition(smart.input.nowMinute==616 && smart.calendarMinutes==134)
        precondition(smart.proposal.blocks.first?.candidateID=="1-goal-g")
        precondition(smart.sources["1-goal-g"]?.item.id==linkB.id && smart.sources["1-goal-g"]?.evidence?.median==35)
        precondition(smart.proposal.blocks.first?.startMinute==740) // cannot divide a linked activity into shorter slots
        precondition(smart.proposal.plannedMinutes==35 && smart.proposal.goalProgress.first?.remainingMinutes==25)
        let applied=try apply(smart,smart,book)
        precondition(applied.plans(on:now).contains(fixed) && applied.plans(on:now).contains(past) && applied.plans(on:now).contains(completed))
        precondition(applied.plans(on:now).filter{$0.item.id==linkB.id}.count==1)
        let rerun=try build(applied)
        precondition(rerun.sources["1-goal-g"]?.item.id != linkB.id)
        do{_ = try apply(smart,rerun,applied);preconditionFailure("Reapply accepted")}catch ProWorkspaceFailure.stale{}
        let defaultAdapt=try build(book,adaptive:true)
        precondition(defaultAdapt.proposal.blocks.isEmpty && defaultAdapt.sources["0-plan-past"]==nil)
        let explicit=try build(book,budget:20,adaptive:true,moves:[past.id])
        precondition(explicit.proposal.blocks.first?.candidateID=="0-plan-past")
        precondition(explicit.proposal.blocks.first?.reasons.contains("selected-reschedule")==true)
        let moved=try apply(explicit,explicit,book)
        precondition(moved.plans(on:now).first{$0.id==past.id}?.startMinute==616)
        precondition(moved.plans(on:now).contains(fixed))
        for invalid in [completed.id,fixed.id,"unknown","nonexistent"] {
            do{_ = try build(book,adaptive:true,moves:[invalid]);preconditionFailure("Invalid transfer accepted")}
            catch ProWorkspaceFailure.stale{}
        }
        var remote=book
        remote.activityPlans!.removeAll{$0.id==past.id}
        do{_ = try build(remote,budget:20,adaptive:true,moves:[past.id]);preconditionFailure("Deleted item accepted")}
        catch ProWorkspaceFailure.stale{}
        let later=try build(book,budget:20,adaptive:true,moves:[past.id],stamp:now.addingTimeInterval(60))
        do{_ = try apply(explicit,later,book,now:now.addingTimeInterval(60));preconditionFailure("Minute changed")}
        catch ProWorkspaceFailure.stale{}
        let otherScope=try build(book,budget:20,adaptive:true,moves:[past.id],workspace:UUID())
        do{_ = try apply(explicit,otherScope,book);preconditionFailure("Scope changed")}
        catch ProWorkspaceFailure.stale{}
        let future=try build(book,date:tomorrow)
        precondition(future.startFromHistory && future.input.nowMinute==540)
        let explicitFuture=try build(book,date:tomorrow,earliest:600)
        precondition(explicitFuture.input.nowMinute==600 && !explicitFuture.startFromHistory)
        let empty=DayBook()
        let cold=try build(empty,date:tomorrow)
        precondition(cold.input.nowMinute==0 && !cold.startFromHistory && cold.sources["1-goal-g"]?.evidence==nil)
        // Habit check-ins are not recorded goal minutes or duration samples.
        var habits=empty;habits.habitChecks=[LocalDay.string(yesterday):["only-check"]]
        let check=NativeProPlanning.evidence(book:habits,sessions:[],date:now,now:now)["only-check"]!
        precondition(check.median==nil && check.days==0 && check.habitDays==1)
        // An existing fixed activity that fulfills the target isn't cloned.
        var fulfilled=DayBook();fulfilled.dayEndMinutes=840;fulfilled.own=[linkA];fulfilled.goalAssignments=[linkA.id:goal.id]
        fulfilled.activityPlans=[.init(id:"future-linked",item:linkA,day:futureKey,startMinute:600)]
        let planned=try build(fulfilled,date:tomorrow)
        precondition(planned.proposal.blocks.isEmpty && planned.proposal.goalProgress.first?.fixedMinutes==60)
        // Day and week target actual time count only real historical records.
        var weekGoal=goal;weekGoal.period = .week;weekGoal.targetMinutes=300
        let week=try build(book,goals:[weekGoal])
        let daily=try build(book)
        precondition(week.input.goals?.first?.completedMinutes ?? 0 > 0)
        precondition(daily.input.goals?.first?.completedMinutes==0)
        // Explicit deadlines change target pacing and order. The earlier week
        // is not treated as an invented completed day.
        var urgent=DayBook();urgent.dayEndMinutes=840
        let second=PersonalGoal(id:"b",title:"Other",targetMinutes:60)
        urgent.proGoalPreferences=[.init(id:second.id,priority:3,deadlineDay:today)]
        let due=try build(urgent,goals:[goal,second],budget:20)
        precondition(due.proposal.blocks.first?.goalID==second.id && due.proposal.blocks.first?.reasons.contains("deadline")==true)

        // Fixed seed fuzz: independent fixed/closed intervals, unscheduled
        // activities, explicit historical transfer and stale minute. Verify
        // proposal AND application through the real DayBook future editor.
        var seed:UInt64=0x9e3779b97f4a7c15
        func next(_ bound:Int)->Int { seed=seed &* 6364136223846793005 &+ 1;return Int((seed>>32)%UInt64(bound)) }
        for i in 0..<300 {
            var b=DayBook();b.dayEndMinutes=740+next(500);b.own=[flexItem]
            var plans=[ActivityPlan]()
            for j in 0..<12 {
                var item=flexItem;item.id="random-item-\(j)";item.minutes=5+next(45);b.own.append(item)
                let start=next(1200)
                let fixed=next(3)>0
                plans.append(.init(id:"p-\(j)",item:item,day:today,startMinute:fixed ? start:nil))
            }
            // Independent joined calendars can include overlapping fixed rows.
            b.activityPlans=plans
            let options=b.pendingReview(on:now,now:now)
            let chosen=Set(options.filter{_ in next(2)==0}.map(\.id))
            let draft=try build(b,goals:[],budget:5+next(300),adaptive:true,moves:chosen)
            let repeated=try build(b,goals:[],budget:draft.requestedBudget,adaptive:true,moves:chosen)
            precondition(draft==repeated)
            let blocks=draft.proposal.blocks
            precondition(draft.proposal.plannedMinutes+draft.proposal.restMinutes<=draft.proposal.freeMinutes)
            for block in blocks {
                precondition(block.startMinute>=616 && block.endMinute<=b.dayEndMinutes)
                precondition((draft.input.fixed ?? []).allSatisfy{block.endMinute<=$0.startMinute || block.startMinute>=$0.endMinute})
            }
            if !blocks.isEmpty {
                let next=try apply(draft,draft,b)
                for plan in plans where !(chosen.contains(plan.id)||plan.startMinute==nil) {
                    precondition(next.plans(on:now).contains(plan),"fixed plan changed in fixture \(i)")
                }
                for block in blocks {
                    precondition(next.plans(on:now).contains{$0.startMinute==block.startMinute && $0.item.minutes==block.minutes})
                }
            }
        }
        print("PASS NativeProPlanning: exact history, partial/skip/unmarked, median and habit evidence, actual windows, daily/weekly/deadline goals, explicit adaptation, atomic scope/stale application, 300 fixed-seed scenarios")
    }
}
