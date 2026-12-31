import Foundation

@main struct NativeWeekPerformance {
    static func measure(_ name:String, _ run:()->Int) {
        let expected = run()
        precondition(expected > 0)
        let samples = (0..<9).map { _ -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            let value = run()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            precondition(value == expected)
            return Double(elapsed)/1e6
        }.sorted()
        print("\(name) result=\(expected) median_ms=\(String(format:"%.3f",samples[4])) max_ms=\(String(format:"%.3f",samples[8]))")
    }

    static func main() {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = .current
        let now = LocalDay.date("2027-01-01")!
        let item = Pastime(id:"study",category:"learn",minutes:25,energy:1,resource:"book",name:"Чтение")
        var book = DayBook(), plans = [ActivityPlan](), sessions = [FocusSession](), events = [CalendarReminderEvent]()
        for i in -365..<120 {
            let date = calendar.date(byAdding:.day,value:i,to:now)!
            let day = LocalDay.string(date)
            for j in 0..<10 {
                let id = "\(i)-\(j)", minute = 480+60*j
                plans.append(ActivityPlan(id:id,item:item,day:day,startMinute:minute))
                events.append(CalendarReminderEvent(id:id,day:day,startMinute:minute,duration:25,name:"Чтение"))
                if i < 0 && j < 6 {
                    let start = date.addingTimeInterval(Double(minute*60)), end = start.addingTimeInterval(1500)
                    sessions.append(FocusSession(id:id,startedAt:start,endedAt:end,focusSeconds:1500,status:"completed",localDay:day,
                        timeZoneID:calendar.timeZone.identifier,focusSpans:[FocusSpan(start:start,end:end)]))
                }
            }
        }
        book.activityPlans = plans
        let dates = (0..<42).map {calendar.date(byAdding:.day,value:$0,to:now)!}
        let base = ActivityPlan(id:"extra",item:item,day:LocalDay.string(now),startMinute:1120)
        print("plans=\(plans.count) sessions=\(sessions.count) future=1200")
        measure("grid42") {
            let grid = CalendarVisiblePlans(book,dates:dates)
            return dates.reduce(0){$0+grid.plans(on:$1).count}
        }
        measure("repeat12") {
            CalendarRecurrence.prepare(base:base,expected:nil,cadence:.daily,count:12,limit:1440,book:book,now:now)!.preview.added.count
        }
        measure("report7") {
            let report = ProAnalytics.report(dayBook:book,goals:[],sessions:sessions,endingAt:now,dayCount:7,currentDate:now)
            return Int(report.current.actualMinutes)
        }
        let last = calendar.date(byAdding:.day,value:-1,to:now)!
        measure("completedWeekWithAllocation") {
            let pair = ProAnalytics.reportAndAllocation(dayBook:book,goals:[],sessions:sessions,goalActivity:[],endingAt:last,dayCount:7,currentDate:now)
            return Int(pair.1.totalMinutes)
        }
        let range = DateInterval(start:calendar.date(byAdding:.day,value:-7,to:now)!,end:now)
        let samples = sessions.suffix(42).flatMap { session in
            (0..<100).map { index -> ProUsageSpan in
                let t = session.startedAt.addingTimeInterval(Double(index*15))
                return ProUsageSpan(bundleID:index%5==0 ? "fixture.video":"fixture.editor",start:t,end:t.addingTimeInterval(15))
            }
        }
        print("usage=\(samples.count)")
        measure("observedFocusSeconds") {
            let insight = ProAttentionInsight.make(range:range,usage:samples,sessions:sessions,categories:["fixture.video":.distracting])
            precondition(insight.observedSeconds==63000 && insight.distractingSeconds==12600)
            return Int(insight.observedSeconds)
        }
        let detail = ProAnalytics.activityAllocation(dayBook:book,goals:[],sessions:sessions,endingAt:last,dayCount:7,currentDate:now).week!
        measure("weeklyActivityIntersections") {
            let value = ProWeekObservations(intervals:detail.intervals,usage:samples,categories:["fixture.video":.distracting],excluded:[])
            precondition(value.total.observed==63000 && value.total.marked==12600 && value.days.count==7)
            return Int(value.total.observed)
        }
        measure("reminderQueue") {
            let specs = CalendarReminderPlanner.specs(events:events,prefs:.init(lead:.fiveMinutes),scope:"week",language:"ru",now:now,calendar:calendar,pendingOnly:true)
            return CalendarReminderPlanner.pending(specs,now:now).count
        }
    }
}
