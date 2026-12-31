import Foundation

@main struct TodayTimeSummaryModelTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now=ISO8601DateFormatter().date(from:"2026-11-01T20:00:00Z")!
        let midnight=calendar.startOfDay(for:now)
        func at(_ seconds:Double)->Date {midnight.addingTimeInterval(seconds)}
        let key=LocalDay.string(now,timeZone:calendar.timeZone)
        let item=Pastime(id:"work",category:"work",minutes:20,energy:1,resource:"",name:"Work",detail:nil)
        var book=DayBook()
        let done=ActivityPlan(item:item,day:key,startMinute:600,completedAt:at(36000))
        let partial=ActivityPlan(item:item,day:key,startMinute:620,review:.init(outcome:.partial,entryID:"partial",minutes:7))
        let skipped=ActivityPlan(item:item,day:key,startMinute:640,review:.init(outcome:.skipped,entryID:nil,minutes:nil))
        let unmarked=ActivityPlan(item:item,day:key,startMinute:660)
        precondition(done.isDone && !partial.isDone && !skipped.isDone && !unmarked.isDone)
        book.activityPlans=[done,partial,skipped,unmarked]
        book.history=[DayEntry(id:"cross",item:item,start:at(-10),end:at(40)),
                      DayEntry(id:"partial",item:item,start:at(240),end:at(240),planID:partial.id,loggedMinutes:7),
                      DayEntry(id:"cross",item:item,start:at(200),end:at(500))]
        book.active=DayEntry(item:item,start:at(50),end:at(100))
        let focus=FocusSession(id:"focus",startedAt:at(30),endedAt:at(160),focusSeconds:90,status:"completed",localDay:key,timeZoneID:calendar.timeZone.identifier,
            focusSpans:[FocusSpan(start:at(30),end:at(90)),FocusSpan(start:at(130),end:at(160))])
        let legacy=FocusSession(id:"legacy",startedAt:at(200),endedAt:at(260),focusSeconds:60,status:"completed",localDay:key,timeZoneID:calendar.timeZone.identifier)
        let manual=FocusSession(id:"manual-goal-1",startedAt:at(220),endedAt:at(220),focusSeconds:180,status:"completed",localDay:key,timeZoneID:calendar.timeZone.identifier)
        let mirror=FocusSession(id:"manual-activity-partial",startedAt:at(240),endedAt:at(240),focusSeconds:420,status:"completed",localDay:key,timeZoneID:calendar.timeZone.identifier)
        let activity=[GoalActivitySegment(goalID:"g",bundleID:"app",start:at(90),end:at(140))]
        let result=TodayTimeSummary(book:book,sessions:[focus,focus,legacy,manual,mirror],activity:activity,now:now,calendar:calendar)
        precondition(result.measured==160 && result.overlap==70,"Exact intervals union; duplicates and mirrors ignored")
        precondition(result.manual==600 && result.legacy==60)
        precondition(result.planned==80 && result.completed==1 && result.partial==1 && result.skipped==1 && result.count==4)
        precondition(result.assumed == 1 && result.counted == 2)
        precondition(book.assumedCompletions(on:now,now:now,calendar:calendar).map(\.id)==[unmarked.id])
        let early=calendar.date(bySettingHour:10,minute:59,second:0,of:now)!
        precondition(book.assumedCompletions(on:early,now:early,calendar:calendar).isEmpty)
        var flexibleBook=DayBook(); flexibleBook.dayEndMinutes=14*60
        let loose=ActivityPlan(item:item,day:key,startMinute:nil)
        flexibleBook.activityPlans=[loose]
        precondition(flexibleBook.assumedCompletions(on:early,now:early,calendar:calendar).isEmpty)
        precondition(flexibleBook.assumedCompletions(on:now,now:now,calendar:calendar).map(\.id)==[loose.id])
        let withoutRecord=TodayTimeSummary(book:flexibleBook,sessions:[],activity:[],now:now,calendar:calendar)
        precondition(withoutRecord.counted==1 && withoutRecord.measured==0 && withoutRecord.manual==0)
        precondition(flexibleBook.history.isEmpty && flexibleBook.activityPlans?.first?.completedAt==nil)
        print("PASS default planned completion follows wall time and cutoff, never generates fact")
        let live=TodayTimeSummary(book:book,sessions:[focus],activity:activity,now:at(70),calendar:calendar)
        precondition(live.measured==70 && live.manual==0 && live.legacy==0,"Never count future portions of measured intervals")
        // Autumn DST day has 25 hours. Treat it as a calendar day, not 86400 seconds.
        let end=calendar.date(byAdding:.day,value:1,to:midnight)!
        precondition(end.timeIntervalSince(midnight)==90000)
        var late=DayBook();late.history=[DayEntry(item:item,start:at(86400),end:at(88200))]
        precondition(TodayTimeSummary(book:late,sessions:[],activity:[],now:at(89000),calendar:calendar).measured==1800)
        print("PASS Today summary model: exact union, pause, duplicates, manual, legacy, review outcomes, cross midnight and DST")
    }
}
