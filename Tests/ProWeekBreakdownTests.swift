import Foundation

@main struct ProWeekBreakdownTests {
    static func main() {
        let zone=TimeZone(identifier:"America/New_York")!
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=zone
        func date(_ text:String)->Date {ISO8601DateFormatter().date(from:text)!}
        let end=date("2027-03-16T12:00:00-04:00")
        let current=date("2027-03-17T12:00:00-04:00")
        let item=Pastime(id:"read",category:"study",minutes:30,energy:1,resource:"book",name:"History")
        var other=item;other.id="other" // even if the display names are identical
        let first=date("2027-03-13T10:00:00-05:00")
        let next=date("2027-03-14T01:30:00-05:00")
        let last=date("2027-03-15T10:00:00-04:00")
        let a=ProWeekDetail.Key(day:"2027-03-13",activity:item.id)
        let b=ProWeekDetail.Key(day:"2027-03-14",activity:item.id)
        var book=DayBook()
        book.activityPlans=[]
        func append(_ id:String,_ start:Date,_ minutes:Int,manual:Bool=false) {
            let stop=start.addingTimeInterval(Double(minutes*60))
            book.activityPlans?.append(ActivityPlan(id:id,item:item,day:LocalDay.string(start,timeZone:zone),startMinute:nil,completedAt:stop))
            book.history.append(DayEntry(id:id,item:item,start:start,end:manual ? start:stop,planID:id,loggedMinutes:manual ? minutes:nil))
        }
        func report(_ sessions:[FocusSession]=[])->ProWeekDetail {
            let (summary,allocation)=ProAnalytics.reportAndAllocation(dayBook:book,goals:[],sessions:sessions,goalActivity:[],
                endingAt:end,dayCount:7,calendar:cal,currentDate:current)
            let detail=allocation.week!
            for day in summary.days {
                let cells=detail.cells.filter{$0.key.day==day.day}.values
                precondition(abs(cells.reduce(0){$0+$1.actual}+(detail.ambiguous[day.day] ?? 0)-day.actualMinutes)<0.0001)
                precondition(cells.reduce(0){$0+$1.planned}==day.plannedMinutes)
            }
            return detail
        }
        precondition(report().cells.isEmpty)
        append("a",first,40,manual:true)
        append("same",first,36,manual:true)
        precondition(report().patterns.isEmpty)
        book.activityPlans?.removeLast();book.history.removeLast()
        append("b",next,50)
        append("c",last,25)
        book.history.append(DayEntry(item:item,start:last,end:last,loggedMinutes:100))
        let week=report()
        precondition(week.cells[a]?.unplaced==40 && week.cells[b]?.actual==50)
        precondition(week.patterns[item.id] == .init(count:3,overruns:2))
        precondition(week.intervals.count==2)
        let base=book
        append("d",last,5,manual:true)
        precondition(report().patterns.isEmpty,"No majority")
        book=base
        book.activityPlans?[1].review=PlanReview(outcome:.partial,entryID:"b",minutes:50)
        precondition(report().patterns.isEmpty)
        book=base
        book.history.append(DayEntry(item:item,start:next,end:next,planID:"b",loggedMinutes:10))
        precondition(report().patterns.isEmpty,"Cannot deduplicate exact and scalar")
        book=base
        book.history.append(DayEntry(item:other,start:next,end:next.addingTimeInterval(600)))
        let conflict=report()
        precondition(conflict.cells[b]?.actual==40 && conflict.ambiguous[b.day]==10 && conflict.patterns.isEmpty)
        book=base
        let midnight=date("2027-03-16T23:55:00-04:00")
        append("split",midnight,45)
        precondition(report().cells[.init(day:"2027-03-16",activity:item.id)]?.comparisons.isEmpty==true)
        book=base
        let session=FocusSession(id:"focus",startedAt:next,endedAt:next.addingTimeInterval(3000),focusSeconds:2400,status:"completed",
            localDay:b.day,timeZoneID:zone.identifier,focusSpans:[.init(start:next,end:next.addingTimeInterval(1200)),
               .init(start:next.addingTimeInterval(1800),end:next.addingTimeInterval(3000))])
        book.focusLinks=["focus":DayFocusLink(id:"focus",item:item,start:next,planID:"b",groupID:nil,finished:true)]
        precondition(report([session]).cells[b]?.actual==50,"Simultaneous sources count once")
        book.history.remove(at:1)
        let linked=report([session])
        precondition(linked.cells[b]?.actual==40 && linked.cells[b]?.comparisons.first?.extra==10)
        let sample=ProUsageSpan(bundleID:"video",start:next.addingTimeInterval(-120),end:next.addingTimeInterval(3300))
        let raw=[sample,sample,ProUsageSpan(bundleID:"work",start:next,end:next.addingTimeInterval(60)),
                 ProUsageSpan(bundleID:"video",start:first,end:first.addingTimeInterval(600))]
        let obs=ProWeekObservations(intervals:linked.intervals,usage:raw,categories:["video":.distracting],excluded:[])
        precondition(obs.total.observed==2340 && obs.total.marked==2340 && obs.cells[a]==nil && obs.cells[b]?.marked==2340)
        precondition(obs.days[b.day]?.observed==obs.activities[item.id]?.observed)
        let period=DateInterval(start:next,end:next.addingTimeInterval(3000))
        let focus=ProAttentionInsight.make(range:period,usage:raw,sessions:[session,session],categories:["video":.distracting])
        precondition(focus.focusSeconds==2400 && focus.distractingSeconds==2340 && focus.observedSeconds==2340)
        let noLabels=ProWeekObservations(intervals:linked.intervals,usage:raw,categories:[:],excluded:[])
        precondition(noLabels.total.observed==2340 && noLabels.total.marked==0)
        let noData=ProWeekObservations(intervals:linked.intervals,usage:[sample],categories:["video":.distracting],excluded:["video"])
        precondition(noData.total.observed==0 && noData.cells.isEmpty)
        // Same activity, two different scheduled blocks and a third
        // unscheduled interval. Observations must not migrate between plans.
        book=base
        let later=next.addingTimeInterval(7200)
        append("second",later,35)
        book.history.append(DayEntry(item:item,start:later.addingTimeInterval(2400),end:later.addingTimeInterval(3000)))
        let two=report()
        let exact=[ProUsageSpan(bundleID:"video",start:later,end:later.addingTimeInterval(120)),
                   ProUsageSpan(bundleID:"video",start:later.addingTimeInterval(2400),end:later.addingTimeInterval(3000))]
        let repeatedDay=ProWeekObservations(intervals:two.intervals,usage:exact,categories:["video":.distracting],excluded:[])
        precondition(repeatedDay.cells[b]?.marked==720 && repeatedDay.plans["second"]?.marked==120)
        precondition(repeatedDay.plans["b"]==nil && two.cells[b]?.unplanned==10)
        print("PASS per-plan observations stay separate from a second occurrence and unplanned time")
        // Fall-back repeats the hour. Elapsed time across both 01:30s
        // is exactly sixty minutes. Reopening in Hawaii keeps the source label.
        let fall=date("2027-11-07T01:30:00-04:00")
        let stop=date("2027-11-07T01:30:00-05:00")
        let repeated=FocusSession(id:"fall",startedAt:fall,endedAt:stop,focusSeconds:3600,status:"completed",
            localDay:"2027-11-07",timeZoneID:zone.identifier,focusSpans:[.init(start:fall,end:stop)])
        var otherZone=cal;otherZone.timeZone=TimeZone(identifier:"Pacific/Honolulu")!
        let fallWeek=ProAnalytics.activityAllocation(dayBook:DayBook(),goals:[],sessions:[repeated],endingAt:stop.addingTimeInterval(86400),
            dayCount:7,calendar:otherZone,currentDate:stop.addingTimeInterval(172800)).week!
        precondition(fallWeek.cells[.init(day:"2027-11-07",activity:"focus-unassigned")]?.actual==60)
        let autumn=ProWeekObservations(intervals:fallWeek.intervals,
            usage:[ProUsageSpan(bundleID:"video",start:fall,end:stop)],categories:["video":.distracting],excluded:[])
        precondition(autumn.days["2027-11-07"]?.marked==3600 && autumn.days["2027-11-06"]==nil)
        print("PASS fall-back elapsed hour and source-local day after timezone change")
        print("PASS weekly allocation, same-name activities, majority, historical durations, partial, manual, cross-day, DST, overlaps, pauses and missing observations")
    }
}
