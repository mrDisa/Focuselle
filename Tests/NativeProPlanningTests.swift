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
        book.habitChecks=[linkB.id:[LocalDay.string(yesterday)]]
        // Explicit partial record and skipped mark; no mark on elapsed plan.
        var partialItem=linkB;partialItem.minutes=60
        let partial=ActivityPlan(id:"partial",item:partialItem,day:LocalDay.string(yesterday),startMinute:600,
            review:PlanReview(outcome:.partial,entryID:"partial-entry",minutes:15))
        let skipped=ActivityPlan(id:"skipped",item:linkB,day:LocalDay.string(yesterday),startMinute:700,
            review:PlanReview(outcome:.skipped,entryID:nil,minutes:nil))
        let unmarked=ActivityPlan(id:"unknown",item:linkB,day:LocalDay.string(yesterday),startMinute:780)
        book.activityPlans! += [partial,skipped,unmarked]
        let evidence=NativeProPlanning.evidence(book:book,sessions:[],date:now,now:now)[linkB.id]!
        precondition(evidence.durations == [15,30,35,35,40,180])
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
        precondition(smart.proposal.blocks.contains{$0.candidateID=="1-goal-g"})
        precondition(smart.sources["1-goal-g"]?.item.id==linkB.id && smart.sources["1-goal-g"]?.evidence?.median==35)
        precondition(smart.proposal.blocks.first{$0.candidateID=="1-goal-g"}?.startMinute==740) // cannot divide a linked activity into shorter slots
        precondition(smart.proposal.plannedMinutes==60 && smart.proposal.goalProgress.first?.remainingMinutes==0)
        precondition(smart.proposal.blocks.filter{$0.candidateID=="2-goal-g"}.reduce(0){$0+$1.minutes}==25)
        var shortGoal=goal;shortGoal.targetMinutes=20
        let short=try build(book,goals:[shortGoal])
        precondition(short.sources.values.allSatisfy{$0.item.id != linkA.id && $0.item.id != linkB.id})
        precondition(short.sources["1-goal-g"]?.item.id=="pro-goal-g" && short.proposal.plannedMinutes==20)
        var checked=book;checked.habitChecks?[linkB.id,default:[]].insert(today)
        let avoidsRepeat=try build(checked)
        precondition(avoidsRepeat.sources.values.allSatisfy{$0.item.id != linkB.id})

        let applied=try apply(smart,smart,book)
        precondition(applied.plans(on:now).contains(fixed) && applied.plans(on:now).contains(past) && applied.plans(on:now).contains(completed))
        precondition(applied.plans(on:now).filter{$0.item.id==linkB.id}.count==1)
        let rerun=try build(applied)
        precondition(rerun.sources.values.allSatisfy{$0.item.id != linkB.id && $0.item.id != "pro-goal-g"})
        precondition(applied.plans(on:now).filter{$0.item.id=="pro-goal-g"}.count==1)
        do{_ = try apply(smart,rerun,applied);preconditionFailure("Reapply accepted")}catch ProWorkspaceFailure.stale{}
        var conflictBook=book
        let actualStart=calendar.startOfDay(for:now).addingTimeInterval(495*60)
        conflictBook.history.append(DayEntry(item:linkA,start:actualStart,end:actualStart.addingTimeInterval(30*60)))
        precondition(NativeProPlanning.scheduleConflicts(book:conflictBook,sessions:[],date:now,now:now)==[past.id])
        conflictBook.history.removeLast()
        conflictBook.history.append(DayEntry(item:linkA,start:actualStart,end:actualStart.addingTimeInterval(30*60),loggedMinutes:30))
        precondition(NativeProPlanning.scheduleConflicts(book:conflictBook,sessions:[],date:now,now:now).isEmpty)
        precondition(NativeProPlanning.scheduleConflicts(book:conflictBook,sessions:[],date:tomorrow,now:now).isEmpty)
        let defaultAdapt=try build(book,adaptive:true)
        precondition(defaultAdapt.proposal.blocks.isEmpty && defaultAdapt.sources["0-plan-past"]==nil)
        let explicit=try build(book,budget:20,adaptive:true,moves:[past.id])
        precondition(explicit.proposal.blocks.first?.candidateID=="0-plan-past")
        precondition(explicit.proposal.blocks.first?.reasons.contains("selected-reschedule")==true)
        let moved=try apply(explicit,explicit,book)
        precondition(moved.plans(on:now).first{$0.id==past.id}?.startMinute==616)
        precondition(moved.plans(on:now).contains(fixed))
        for invalid in [completed.id,"unknown","nonexistent"] {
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
        precondition(future.startFromHistory && future.windowStart==540 && future.observedStartDays==5)
        let explicitFuture=try build(book,date:tomorrow,earliest:600)
        precondition(explicitFuture.windowStart==600 && !explicitFuture.startFromHistory)
        let empty=DayBook()
        do{_ = try build(empty,date:tomorrow);preconditionFailure("Cold future day without a chosen start")}
        catch ProWorkspaceFailure.startRequired{}
        let cold=try build(empty,date:tomorrow,earliest:540)
        precondition(cold.windowStart==540 && !cold.startFromHistory && cold.sources["1-goal-g"]?.evidence==nil)
        let coldToday=try build(empty)
        precondition(coldToday.input.nowMinute==616)
        // Habit check-ins are not recorded goal minutes or duration samples.
        var habits=empty;habits.habitChecks=["only-check":[LocalDay.string(yesterday)]]
        let check=NativeProPlanning.evidence(book:habits,sessions:[],date:now,now:now)["only-check"]!
        precondition(check.median==nil && check.days==0 && check.habitDays==1)
        // An empty duration record must not suppress a valid linked focus
        // session. Repeated exact intervals with the same plan merge.
        var linkedEvidence=DayBook()
        let focusStart=yesterday.addingTimeInterval(11*3600)
        let focusEnd=focusStart.addingTimeInterval(30*60)
        let session=FocusSession(id:"focus-id",taskID:nil,taskTitle:nil,
            startedAt:focusStart,endedAt:focusEnd,focusSeconds:1800,status:"completed",localDay:LocalDay.string(focusStart),
            timeZoneID:TimeZone.current.identifier,goalID:goal.id,focusSpans:[.init(start:focusStart,end:focusEnd)])
        linkedEvidence.focusLinks=[session.id:.init(id:session.id,item:linkA,start:focusStart,planID:"zero",groupID:nil,finished:true)]
        linkedEvidence.history=[DayEntry(id:"zero-log",item:linkA,start:focusStart,end:focusStart,goalID:goal.id,planID:"zero",loggedMinutes:0)]
        let valid=NativeProPlanning.evidence(book:linkedEvidence,sessions:[session],date:now,now:now)[linkA.id]!
        precondition(valid.durations==[30])
        linkedEvidence.history.append(DayEntry(id:"exact-overlap",item:linkA,start:focusStart,end:focusEnd,
                                             goalID:goal.id,planID:"zero"))
        let union=NativeProPlanning.evidence(book:linkedEvidence,sessions:[session],date:now,now:now)[linkA.id]!
        precondition(union.durations==[30])

        // An existing fixed activity that fulfills the target isn't cloned.
        var fulfilled=DayBook();fulfilled.dayEndMinutes=840;fulfilled.own=[linkA];fulfilled.goalAssignments=[linkA.id:goal.id]
        fulfilled.activityPlans=[.init(id:"future-linked",item:linkA,day:futureKey,startMinute:600)]
        let planned=try build(fulfilled,date:tomorrow,earliest:540)
        precondition(planned.proposal.blocks.isEmpty && planned.proposal.goalProgress.first?.fixedMinutes==60)
        // The user can set a recommendation start AFTER a fixed commitment,
        // or manually schedule past their normal day end. Both future fixed
        // blocks still contribute to the goal; neither may be moved.
        let delayed=try build(fulfilled,date:tomorrow,earliest:720)
        precondition(delayed.proposal.blocks.isEmpty && delayed.proposal.goalProgress.first?.fixedMinutes==60)
        fulfilled.activityPlans![0].startMinute=900
        let beyondCutoff=try build(fulfilled,date:tomorrow,earliest:540)
        precondition(beyondCutoff.proposal.blocks.isEmpty && beyondCutoff.proposal.goalProgress.first?.fixedMinutes==60)
        var generic=DayBook();generic.dayEndMinutes=840
        let genericItem=Pastime(id:"pro-goal-g",category:"work",minutes:20,energy:1,resource:"none",name:goal.title)
        generic.own=[genericItem];generic.goalAssignments=[genericItem.id:goal.id]
        generic.activityPlans=[.init(id:"already-generic",item:genericItem,day:futureKey,startMinute:600)]
        let noDuplicate=try build(generic,date:tomorrow,earliest:540)
        precondition(noDuplicate.proposal.blocks.isEmpty && noDuplicate.proposal.goalProgress.first?.remainingMinutes==40)
        // Overlapping synced future appointments of distinct goals cannot
        // count the same half hour twice. Their exact rows remain unchanged.
        let overlapGoal=PersonalGoal(id:"overlap",title:"Other",targetMinutes:60)
        let overlapItem=Pastime(id:"overlap-item",category:"work",minutes:60,energy:1,resource:"none",name:"Other")
        var overlapping=fulfilled
        overlapping.activityPlans=[.init(id:"A",item:linkA,day:futureKey,startMinute:600),
                                   .init(id:"B",item:overlapItem,day:futureKey,startMinute:630)]
        overlapping.own.append(overlapItem);overlapping.goalAssignments?[overlapItem.id]=overlapGoal.id
        let overlappingDraft=try build(overlapping,date:tomorrow,goals:[goal,overlapGoal],earliest:540)
        precondition(overlappingDraft.proposal.goalProgress.reduce(0){$0+$1.fixedMinutes}==90)
        precondition(overlappingDraft.proposal.goalProgress.first{$0.goalID==goal.id}?.fixedMinutes==60)
        precondition(overlappingDraft.proposal.goalProgress.first{$0.goalID==overlapGoal.id}?.fixedMinutes==30)
        let overlapApplied=try apply(overlappingDraft,overlappingDraft,overlapping)
        precondition(overlapping.activityPlans!.allSatisfy{overlapApplied.activityPlans!.contains($0)})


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
        // Goal facts use an optimized interval slice, but must exactly match
        // the production full report including cross-midnight, explicit
        // passive attribution, duplicate mirrors outside the selected range,
        // and a session anchored to a distinct recorded local day.
        var parity=DayBook();parity.goalAssignments=[linkA.id:goal.id,linkB.id:second.id]
        let weekStart=calendar.date(byAdding:.day,value:-2,to:calendar.startOfDay(for:now))!
        let outside=weekStart.addingTimeInterval(-3600)
        let crossing=DayEntry(id:"cross",item:linkA,start:weekStart.addingTimeInterval(-1800),
                              end:weekStart.addingTimeInterval(1800),goalID:goal.id)
        let old=DayEntry(id:"old",item:linkA,start:outside.addingTimeInterval(-3600),end:outside,goalID:goal.id)
        let conflicting=DayEntry(id:"overlap",item:linkB,start:weekStart,end:weekStart.addingTimeInterval(900),goalID:second.id)
        let manual=DayEntry(id:"manual",item:linkA,start:now.addingTimeInterval(-600),end:now.addingTimeInterval(-600),
                            goalID:goal.id,loggedMinutes:15)
        parity.history=[crossing,old,conflicting,manual]
        let duplicated=FocusSession(id:"activity-old",taskID:nil,taskTitle:nil,
            startedAt:now.addingTimeInterval(-1800),endedAt:now,focusSeconds:1800,status:"completed",localDay:today,
            timeZoneID:TimeZone.current.identifier,goalID:second.id)
        let anchored=FocusSession(id:"anchor",taskID:nil,taskTitle:nil,startedAt:outside.addingTimeInterval(-3600),endedAt:outside,
            focusSeconds:3600,status:"completed",localDay:today,timeZoneID:TimeZone.current.identifier,goalID:goal.id,
            focusSpans:[.init(start:outside.addingTimeInterval(-3600),end:outside)])
        let automatic=[GoalActivitySegment(goalID:second.id,bundleID:"test",start:weekStart.addingTimeInterval(900),end:weekStart.addingTimeInterval(3600))]
        let all=ProAnalytics.report(dayBook:parity,goals:[goal,second],sessions:[duplicated,anchored],
            goalActivity:automatic,endingAt:now,dayCount:3,currentDate:now)
        let sliced=NativeProPlanning.goalFacts(book:parity,goals:[goal,second],sessions:[duplicated,anchored],
            goalActivity:automatic,date:now,now:now,dayCount:3)
        precondition(sliced==Dictionary(uniqueKeysWithValues:all.goals.map{($0.id,$0.days)}))
        // Exact activity + focus overlap contributes 30 min, not 60.
        // A manual DayEntry of 15 min and its legacy mirror count once.
        // Midnight contributes 20 min to this day, 20 to yesterday's fact.
        // Thus today's direct fact is 65 min and week-to-date is 85 min.
        var precise=DayBook()
        let midnight=calendar.startOfDay(for:now)
        let eight=midnight.addingTimeInterval(8*3600)
        let eightThirty=eight.addingTimeInterval(1800)
        let exact=DayEntry(id:"exact",item:linkA,start:eight,end:eightThirty,goalID:goal.id)
        let manualOnce=DayEntry(id:"manual-once",item:linkA,start:eight,end:eight,goalID:goal.id,loggedMinutes:15)
        let midnightEntry=DayEntry(id:"midnight",item:linkA,start:midnight.addingTimeInterval(-1200),end:midnight.addingTimeInterval(1200),goalID:goal.id)
        precise.history=[exact,manualOnce,midnightEntry]
        let concurrent=FocusSession(id:"concurrent",taskID:nil,taskTitle:nil,startedAt:eight,endedAt:eightThirty,focusSeconds:1800,
            status:"completed",localDay:today,timeZoneID:TimeZone.current.identifier,goalID:goal.id,focusSpans:[.init(start:eight,end:eightThirty)])
        let manualMirror=FocusSession(id:"manual-activity-manual-once",taskID:nil,taskTitle:nil,
            startedAt:eight,endedAt:eight,focusSeconds:900,status:"completed",localDay:today,
            timeZoneID:TimeZone.current.identifier,goalID:goal.id)
        let desiredFacts=NativeProPlanning.goalFacts(book:precise,goals:[goal],sessions:[concurrent,manualMirror],
            goalActivity:[],date:now,now:now,dayCount:3)
        precondition(desiredFacts[goal.id]?.first{$0.day==today}?.actualMinutes==65)
        precondition(desiredFacts[goal.id]?.reduce(0.0){$0+$1.actualMinutes}==85)
        let dayDraft=try NativeProPlanning.build(book:precise,goals:[goal],sessions:[concurrent,manualMirror],goalActivity:[],items:[],
            title:{$0.id},workspace:scope,date:now,budget:nil,energy:nil,adaptive:false,now:now)
        let weekDraft=try NativeProPlanning.build(book:precise,goals:[weekGoal],sessions:[concurrent,manualMirror],goalActivity:[],items:[],
            title:{$0.id},workspace:scope,date:now,budget:nil,energy:nil,adaptive:false,now:now)
        precondition(dayDraft.input.goals?.first?.completedMinutes==65)
        precondition(weekDraft.input.goals?.first?.completedMinutes==85)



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
        NativeProGoalFactsParityTests.run()
        // A real user-selected habit is scheduled without a manual calendar entry.
        var routine=DayBook();routine.dayEndMinutes=840
        let reading=Pastime(id:"daily-reading",category:"learn",minutes:20,energy:1,resource:"paper",name:"Чтение")
        routine.own=[reading,flexItem]
        routine.setHabit(reading.id,enabled:true)
        let routineDraft=try build(routine,goals:[])
        let routineBlock=routineDraft.proposal.blocks.first{$0.candidateID=="0-habit-"+reading.id}
        precondition(routineBlock?.minutes==20 && routineBlock?.reasons.contains("daily-habit")==true)
        let routineApplied=try apply(routineDraft,routineDraft,routine)
        precondition(routineApplied.plans(on:now).filter{$0.item.id==reading.id}.count==1 && routineApplied.history.isEmpty)
        let repeatRoutine=try build(routineApplied,goals:[])
        precondition(repeatRoutine.proposal.blocks.isEmpty)
        routine.toggleHabitCheck(reading.id,on:now)
        let checkedRoutine=try build(routine,goals:[])
        precondition(checkedRoutine.proposal.blocks.isEmpty)
        routine.toggleHabitCheck(reading.id,on:now)
        routine.history=[DayEntry(item:reading,start:now.addingTimeInterval(-2400),end:now.addingTimeInterval(-1200))]
        let recordedRoutine=try build(routine,goals:[])
        precondition(recordedRoutine.proposal.blocks.isEmpty)
        routine.history=[]
        let excluded=try NativeProPlanning.build(book:routine,goals:[],sessions:[],goalActivity:[],items:routine.own,
            title:{$0.name ?? $0.id},workspace:scope,date:now,budget:nil,energy:nil,adaptive:false,includeHabits:false,now:now)
        precondition(excluded.proposal.blocks.isEmpty)
        let adaptRoutine=try build(routine,goals:[],adaptive:true)
        precondition(adaptRoutine.proposal.blocks.isEmpty)
        var residual=DayBook();residual.dayEndMinutes=840;residual.own=[flexItem]
        residual.goalAssignments=[flexItem.id:goal.id]
        residual.activityPlans=[.init(id:"queued-part",item:flexItem,day:today,startMinute:nil)]
        let filled=try build(residual)
        precondition(filled.proposal.plannedMinutes==60 && filled.proposal.blocks.contains{$0.candidateID=="0-plan-queued-part"})
        precondition(filled.proposal.blocks.filter{$0.candidateID=="1-goal-g"}.reduce(0){$0+$1.minutes}==45)
        // A selected future plan that cannot fit retains its original slot;
        // selected moves can swap spaces without an intermediate conflict.
        var replan=DayBook();replan.dayEndMinutes=840;replan.own=[fixedItem,linkA,flexItem]
        let shortPlan=ActivityPlan(id:"future-short",item:flexItem,day:today,startMinute:660)
        let longPlan=ActivityPlan(id:"future-long",item:linkA,day:today,startMinute:700)
        let locked=ActivityPlan(id:"future-locked",item:fixedItem,day:today,startMinute:780-30)
        var fixedShort=locked;fixedShort.item.minutes=30;fixedShort.startMinute=810
        let fixedSafe=fixedShort
        replan.activityPlans=[shortPlan,longPlan,fixedSafe]
        let selectedIDs:Set<String>=[shortPlan.id,longPlan.id]
        let limitedMove=try build(replan,goals:[],budget:20,adaptive:true,moves:selectedIDs)
        precondition(limitedMove.proposal.deferred.contains{$0.candidateID=="0-plan-future-long"})
        let afterLimited=try apply(limitedMove,limitedMove,replan)
        precondition(afterLimited.plans(on:now).contains(longPlan) && afterLimited.plans(on:now).contains(fixedSafe))
        let both=try build(replan,goals:[],budget:120,adaptive:true,moves:selectedIDs)
        let afterBoth=try apply(both,both,replan)
        precondition(afterBoth.plans(on:now).contains(fixedSafe))
        for id in [shortPlan.id,longPlan.id,fixedSafe.id] {
            precondition(afterBoth.plans(on:now).filter{$0.id==id}.count==1)
        }
        precondition(afterBoth.plans(on:now).filter{!$0.item.id.hasPrefix("pro-rest-")}.count==3)
        // Budget is learned from actual recorded days, not theoretical slots.
        var budgetBook=DayBook()
        for (i,duration) in [30,60,90].enumerated() {
            let day=calendar.date(byAdding:.day,value:-i-1,to:calendar.startOfDay(for:now))!
            let start=day.addingTimeInterval(9*3600)
            budgetBook.history.append(DayEntry(item:flexItem,start:start,end:start.addingTimeInterval(Double(duration*60))))
        }
        let estimate=NativeProPlanning.observedBudget(book:budgetBook,sessions:[],date:tomorrow,now:now)
        precondition(estimate?.minutes==60 && estimate?.observedDays==3)
        budgetBook.history.append(DayEntry(item:flexItem,start:now.addingTimeInterval(-1500),end:now))
        let remainingBudget=NativeProPlanning.observedBudget(book:budgetBook,sessions:[],date:now,now:now)
        precondition(remainingBudget?.minutes==35)
        precondition(NativeProPlanning.observedBudget(book:DayBook(),sessions:[],date:now,now:now)==nil)
        print("PASS NativeProPlanning: exact history, partial/skip/unmarked, median and habit evidence, actual windows, daily/weekly/deadline goals, explicit adaptation, atomic scope/stale application, 300 fixed-seed scenarios")
    }
}
