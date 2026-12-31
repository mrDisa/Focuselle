import Foundation

@main struct AdvancedPlanningModelTests {
    static func main() {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"America/New_York")!
        let now = LocalDay.date("2026-03-12",timeZone:calendar.timeZone)!.addingTimeInterval(3600)
        func date(_ days:Int) -> Date { calendar.date(byAdding:.day,value:-days,to:now)! }
        func key(_ d:Date) -> String { LocalDay.string(d,timeZone:calendar.timeZone) }
        let item = Pastime(id:"read",category:"study",minutes:30,energy:1,resource:"none",name:"Read")
        let goal = PersonalGoal(id:"g",title:"English",period:.week,targetMinutes:140)
        var book = DayBook()
        book.activityPlans = []
        func append(_ d:Int,_ n:Int) {
            let at = date(d)
            let p = ActivityPlan(item:item,day:key(at),startMinute:nil,completedAt:at)
            book.activityPlans?.append(p)
            book.history.append(DayEntry(item:item,start:at,end:at,goalID:"g",planID:p.id,loggedMinutes:n))
        }
        func result(_ b:DayBook,_ sessions:[FocusSession] = [],_ goals:[PersonalGoal]? = nil) -> AdvancedPlanningInsights {
            .make(book:b,sessions:sessions,goals:goals ?? [goal],activity:[],now:now,calendar:calendar)
        }
        precondition(result(book).estimate == nil && result(book).pace == nil)
        append(1,40); append(2,42)
        let two = book
        append(2,30); append(2,65); append(0,200); append(29,200)
        precondition(result(book).estimate == nil)
        book = two
        append(3,140)
        let three = book
        let sample = result(book).estimate!
        precondition(sample.days == 3 && sample.planned == 30 && sample.actual == 42 && sample.error == 12 && sample.suggested == 45)
        precondition(result(book).pace == nil)
        var multiple=three
        var second=item
        second.id="practice";second.minutes=50
        for n in 1...3 {
            let at=date(n)
            let plan=ActivityPlan(item:second,day:key(at),startMinute:nil,completedAt:at)
            multiple.activityPlans?.append(plan)
            multiple.history.append(DayEntry(item:second,start:at,end:at,planID:plan.id,loggedMinutes:35))
        }
        let ranked=result(multiple).estimates
        precondition(ranked.count==2 && ranked.contains{ $0.item.id=="practice" && $0.suggested==35 })
        for outcome in [PlanReview.Outcome.partial,.skipped] {
            var changed = three
            changed.activityPlans![2].review = PlanReview(outcome:outcome,entryID:nil,minutes:nil)
            precondition(result(changed).estimate == nil)
        }
        book.activityPlans![2].completedAt = nil
        precondition(result(book).estimate == nil)
        book = three
        book.history.append(three.history[2])
        precondition(result(book).estimate == nil)
        book = three
        book.activityPlans![2].item.minutes = 120
        precondition(result(book).estimate == nil)
        book = three
        book.history[2].item.id = "other"
        precondition(result(book).estimate == nil)
        book = three
        let third = book.history.removeLast()
        let start = third.start
        book.focusLinks = ["s":DayFocusLink(id:"s",item:item,start:start,planID:third.planID,groupID:nil,finished:true)]
        var session = FocusSession(id:"s",taskID:nil,taskTitle:nil,startedAt:start,endedAt:start.addingTimeInterval(3600),
            focusSeconds:1800,status:"completed",localDay:key(start),timeZoneID:calendar.timeZone.identifier,
            goalID:goal.id,focusSpans:[.init(start:start,end:start.addingTimeInterval(900)),
                .init(start:start.addingTimeInterval(2700),end:start.addingTimeInterval(3600))])
        precondition(result(book,[session]).estimate?.actual == 40)
        precondition(result(book,[session,session]).estimate == nil)
        book.history.append(DayEntry(item:item,start:start,end:start.addingTimeInterval(45)))
        precondition(result(book,[session]).estimate == nil)
        book.history.removeLast()
        session.status = "interrupted"
        precondition(result(book,[session]).estimate == nil)
        session.status = "completed"
        session.focusSpans = nil
        precondition(result(book,[session]).estimate == nil)
        print("PASS linked durations, median, distinct days, outlier, exclusions, DST, exact active spans, overlaps")
        book = two
        append(3,38); append(8,50); append(9,45); append(10,55)
        append(0,400)
        let pace = result(book).pace!
        precondition(pace.recent == 120 && pace.previous == 150 && pace.status == .behind)
        var daily = goal
        daily.period = .day
        daily.targetMinutes = 15
        precondition(result(book,[],[daily]).pace?.status == .steady)
        var mirror = session
        mirror.id = "manual-activity-"+book.history[0].id
        precondition(result(book,[mirror]).pace?.recent == 120)
        book.history[2].goalID = nil
        book.goalAssignments = [item.id:"g"]
        precondition(result(book).pace == nil)
        print("PASS complete rolling windows, goal targets, mirrors and insufficient explicit history")
    }
}
