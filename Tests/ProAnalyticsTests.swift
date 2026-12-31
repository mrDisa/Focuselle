// Standalone native parity tests:
// xcrun swiftc -swift-version 5 Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift Focuselle/Models/DayBook.swift Focuselle/Models/ProAnalytics.swift Tests/ProAnalyticsTests.swift -o .build/ProAnalyticsTests
// .build/ProAnalyticsTests
import Foundation

@main
struct ProAnalyticsTests {
    static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }
    static func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }
    static func span(_ day: String, _ from: Int, _ to: Int) -> ProAnalytics.Span {
        let start = date(day + "T00:00:00Z")
        return ProAnalytics.Span(day: day, start: start.addingTimeInterval(Double(from * 60)),
                                  end: start.addingTimeInterval(Double(to * 60)))
    }
    static func near(_ a: Double, _ b: Double, _ message: String = "") {
        precondition(abs(a-b) < 0.000001, "\(a) != \(b) \(message)")
    }

    static func main() {
        let end = "2026-12-12", today = date(end + "T12:00:00Z")
        let sampleDay = "2026-12-10"
        let goals = [ProAnalytics.Goal(id:"g1",title:"Development",targetMinutes:60,period:"day"),
                     ProAnalytics.Goal(id:"g2",title:"Design",targetMinutes:180,period:"week")]
        func report(plans: [ProAnalytics.Plan] = [], entries: [ProAnalytics.Entry] = [],
                    goals: [ProAnalytics.Goal] = []) -> ProAnalyticsReport {
            ProAnalytics.report(plans: plans, entries: entries, goals: goals,
                endingDay: end, dayCount: 7, calendar: calendar(), currentDate: today)
        }

        let empty = report(goals:goals)
        precondition(!empty.hasData && empty.changePercent == nil && empty.current.completionRate == nil)
        precondition(empty.days.map(\.day) == ["2026-12-06","2026-12-07","2026-12-08","2026-12-09","2026-12-10","2026-12-11","2026-12-12"])
        precondition(empty.days.allSatisfy { !$0.hasRecords })
        precondition(empty.includesPartialDay && empty.productiveDays.isEmpty && empty.observations.isEmpty)
        near(empty.goals[0].targetMinutes, 420); near(empty.goals[1].targetMinutes, 180)
        precondition(empty.goals[1].targetBasis == "currentRate")

        let plans = [ProAnalytics.Plan(id:"p1",day:sampleDay,minutes:60,completed:true),
                     ProAnalytics.Plan(id:"p2",day:"2026-12-11",minutes:45,completed:false),
                     ProAnalytics.Plan(id:"p3",day:sampleDay,minutes:15,completed:true),
                     ProAnalytics.Plan(id:"p4",day:end,minutes:30,completed:false)]
        let first = ProAnalytics.Entry(id:"a",day:sampleDay,planID:"p1",goalID:"g1",goalSource:"explicit",
                                        spans:[span(sampleDay,540,600)])
        let mixed = report(plans:plans, entries:[
            first,first,
            ProAnalytics.Entry(id:"b",day:sampleDay,planID:"p1",goalID:"g1",goalSource:"explicit",focus:true,
                                spans:[span(sampleDay,570,630)]),
            ProAnalytics.Entry(id:"m",day:sampleDay,goalID:"g1",goalSource:"explicit",manual:true,scalarMinutes:20),
            ProAnalytics.Entry(id:"p",day:sampleDay,goalID:"g2",passive:true,spans:[span(sampleDay,585,660)]),
            ProAnalytics.Entry(id:"c",day:sampleDay,spans:[span(sampleDay,660,670)]),
            ProAnalytics.Entry(id:"prev",day:"2026-12-02",goalID:"g1",goalSource:"explicit",manual:true,scalarMinutes:60)
        ],goals:goals)
        let over = report(plans:[.init(id:"work1",day:sampleDay,minutes:20,completed:true),
                                 .init(id:"work2",day:end,minutes:20,completed:true)],
                          entries:[.init(id:"d1",day:sampleDay,planID:"work1",scalarMinutes:30),
                                   .init(id:"d2",day:end,planID:"work2",scalarMinutes:40)])
        precondition(ProgressInsight(report:over,pending:[:]).step == .adjust(2,15))
        let insight = ProgressInsight(report:mixed,pending:[:])
        precondition(insight.delta == 60 && insight.step == .checkOverlap)
        precondition(ProgressInsight(report:mixed,pending:[sampleDay:2]).step == .review(sampleDay,2))
        precondition(ProgressInsight(report:empty,pending:[:]).step == .record)
        let unplanned = report(entries:[.init(id:"unscheduled",day:sampleDay,manual:true,scalarMinutes:38)])
        let suggestion = ProgressInsight(report:unplanned,pending:[:])
        precondition(suggestion.step == .reserve(30) && suggestion.delta == nil)
        near(mixed.current.actualMinutes,120)
        near(mixed.current.plannedActualMinutes,90)
        near(mixed.current.unplannedMinutes,30)
        near(mixed.current.plannedMinutes,150)
        near(mixed.current.manualMinutes,20)
        near(mixed.current.focusMinutes,60)
        near(mixed.current.overlapMinutes,30)
        near(mixed.current.unplacedMinutes,20)
        precondition(mixed.current.completedPlans == 2 && mixed.current.totalPlans == 4 && mixed.current.recordCount == 4)
        near(mixed.current.completionRate!,50)
        precondition(mixed.current.activeDays == 1)
        near(mixed.previous.actualMinutes,60)
        near(mixed.changePercent!,100)
        near(mixed.goals[0].actualMinutes,110)
        near(mixed.goals[0].previousActualMinutes,60)
        precondition(mixed.goals[0].activeDays == 1)
        near(mixed.goals[1].actualMinutes,30); near(mixed.goals[1].automaticMinutes,30)
        precondition(mixed.productiveDays.first?.day == sampleDay)
        let unfinished = mixed.observations.first { $0.code == "uncompletedPastPlans" }!
        precondition(unfinished.count == 1); near(unfinished.minutes,45)
        let noTime = mixed.observations.first { $0.code == "completedWithoutTime" }!
        precondition(noTime.count == 1); near(noTime.minutes,15)

        // Conflicting explicit goal assignments across two devices: union clock
        // time; neither goal receives the ambiguous interval.
        let conflict=report(entries:[
            ProAnalytics.Entry(id:"a",day:sampleDay,goalID:"g1",goalSource:"explicit",focus:true,
                                spans:[span(sampleDay,60,120)]),
            ProAnalytics.Entry(id:"b",day:sampleDay,goalID:"g2",goalSource:"explicit",
                                spans:[span(sampleDay,90,150)]),
            ProAnalytics.Entry(id:"auto",day:sampleDay,goalID:"g2",passive:true,
                                spans:[span(sampleDay,90,120)])
        ],goals:goals)
        near(conflict.current.actualMinutes,90); near(conflict.current.overlapMinutes,30)
        near(conflict.current.ambiguousGoalMinutes,30)
        near(conflict.goals[0].actualMinutes,30); near(conflict.goals[1].actualMinutes,30)

        let missing = report(entries:[ProAnalytics.Entry(id:"prior",day:"2026-12-03",scalarMinutes:45)])
        precondition(missing.changePercent == nil)
        let zero = report(plans:[ProAnalytics.Plan(id:"today",day:end,minutes:25,completed:false),
                      ProAnalytics.Plan(id:"logged",day:sampleDay,minutes:10,completed:true)], entries:[
            ProAnalytics.Entry(id:"zero",day:sampleDay,planID:"logged",manual:true,scalarMinutes:0),
            ProAnalytics.Entry(id:"old",day:"2026-12-03",scalarMinutes:45)
        ])
        precondition(zero.current.recordCount == 1 && zero.current.completedPlans == 1)
        near(zero.changePercent!, -100)
        precondition(!zero.observations.contains { $0.code == "uncompletedPastPlans" })
        precondition(!zero.observations.contains { $0.code == "unplannedTime" })

        // A weekly review uses complete local days, historical targets only
        // where snapshots exist, and a like-for-like previous seven days.
        let full=ProWeeklyPeriod.range(now:today,calendar:calendar())!
        precondition(full.dayKeys.first=="2026-12-05" && full.dayKeys.last=="2026-12-11" && full.count==7)
        let future=ProWeeklyPeriod.range(endingAt:date("2027-01-03T00:00:00Z"),now:today,calendar:calendar())!
        precondition(future==full)
        let dstWeek=ProWeeklyPeriod.range(now:date("2026-03-09T15:00:00Z"),calendar:calendar("America/New_York"))!
        precondition(dstWeek.count==7 && dstWeek.interval.duration==167*3600)
        let completedWeek=ProAnalytics.report(plans:plans,entries:[first,
            .init(id:"extra",day:"2026-12-09",goalID:"g1",goalSource:"explicit",manual:true,scalarMinutes:20),
            .init(id:"previous",day:"2026-12-02",goalID:"g1",manual:true,scalarMinutes:25)],
            goals:goals,endingDay:full.dayKeys.last,dayCount:7,calendar:calendar(),currentDate:today)
        let historical=[
            DailyGoalPlan(day:sampleDay,goalID:"g1",title:"Development",targetSeconds:40*60,seconds:0),
            DailyGoalPlan(day:"2026-12-09",goalID:"g1",title:"Development",targetSeconds:25*60,seconds:0),
            DailyGoalPlan(day:"2026-12-09",goalID:"g1",title:"Development",targetSeconds:45*60,seconds:0),
            DailyGoalPlan(day:"2026-12-12",goalID:"g1",title:"Development",targetSeconds:900*60,seconds:0)]
        let week=ProWeeklyReport.make(report:completedWeek,allocation:nil,snapshots:historical,
            pending:[sampleDay:2,"2026-12-11":1,"2026-12-12":90],now:today,calendar:calendar())!
        precondition(week.pendingCount==3 && week.reviewDay==sampleDay && week.reviewDayCount==2)
        near(week.delta!,55)
        let historicGoal=week.goals.first{$0.id=="g1"}!
        precondition(historicGoal.savedDays==1 && !historicGoal.usesCurrentTarget)
        near(historicGoal.targetMinutes,40);near(historicGoal.actualMinutes,80);near(historicGoal.comparedMinutes,60)
        precondition(historicGoal.fraction==1)
        precondition(week.goals.first{$0.id=="g2"}!.usesCurrentTarget)
        precondition(ProWeeklyReport.make(report:mixed,allocation:nil,snapshots:[],pending:[:],now:today,calendar:calendar())==nil)
        let emptyComplete=ProAnalytics.report(plans:[],entries:[],goals:goals,endingDay:full.dayKeys.last,
            dayCount:7,calendar:calendar(),currentDate:today)
        let emptyWeek=ProWeeklyReport.make(report:emptyComplete,allocation:nil,snapshots:[],pending:[:],now:today,calendar:calendar())!
        precondition(!emptyWeek.hasData && emptyWeek.delta==nil && emptyWeek.topActivities.isEmpty)
        print("PASS complete weekly review, DST, no partial comparison, saved target coverage, explicit current-rate fallback, pending-day range")

        // Native actual session spans cross New York's DST jump, while the
        // viewing device uses another zone. Local day labels stay intact.
        let start = date("2026-03-08T04:30:00Z"), finish = date("2026-03-08T07:30:00Z")
        let item = Pastime(id:"work",category:"work",minutes:30,energy:1,resource:"none",name:"Work",detail:nil)
        var book = DayBook()
        book.activityPlans = [ActivityPlan(id:"p",item:item,day:"2026-03-07",startMinute:nil,completedAt:finish)]
        book.focusLinks = ["native":DayFocusLink(id:"native",item:item,start:start,planID:"p",groupID:nil,finished:true)]
        let session = FocusSession(id:"native",taskID:nil,taskTitle:nil,startedAt:start,endedAt:finish,
            focusSeconds:10800,status:"completed",localDay:"2026-03-07",timeZoneID:"America/New_York",goalID:"goal",
            focusSpans:[FocusSpan(start:start,end:finish)])
        let goal = PersonalGoal(id:"goal",title:"Goal",targetMinutes:60)
        let dst = ProAnalytics.report(dayBook:book,goals:[goal],sessions:[session],
            endingAt:date("2026-03-08T12:00:00Z"),dayCount:2,calendar:calendar("Europe/Moscow"),
            currentDate:date("2026-03-09T12:00:00Z"))
        near(dst.current.actualMinutes,180)
        near(dst.days[0].actualMinutes,30); near(dst.days[1].actualMinutes,150)
        near(dst.days[0].plannedMinutes,30); near(dst.goals[0].actualMinutes,180)
        near(dst.current.unplacedMinutes,0)
        let combined=ProAnalytics.reportAndAllocation(dayBook:book,goals:[goal],sessions:[session],goalActivity:[],
            endingAt:date("2026-03-08T12:00:00Z"),dayCount:2,calendar:calendar("Europe/Moscow"),currentDate:date("2026-03-09T12:00:00Z"))
        precondition(combined.0==dst)
        precondition(combined.1==ProAnalytics.activityAllocation(dayBook:book,goals:[goal],sessions:[session],
            endingAt:date("2026-03-08T12:00:00Z"),dayCount:2,calendar:calendar("Europe/Moscow"),currentDate:date("2026-03-09T12:00:00Z")))

        var another = session
        another.id = "native-other"; another.timeZoneID = "Europe/Moscow"; another.localDay = "2026-03-08"
        let crossZone = ProAnalytics.report(dayBook:book,goals:[goal],sessions:[session,another],
            endingAt:date("2026-03-08T12:00:00Z"),dayCount:2,calendar:calendar("Europe/Moscow"),
            currentDate:date("2026-03-09T12:00:00Z"))
        near(crossZone.current.actualMinutes,180)
        near(crossZone.current.overlapMinutes,180)
        near(crossZone.current.ambiguousCalendarMinutes,30)

        // AppState produces synthetic goal-progress sessions for DayEntry. They
        // must not become a second fact. A current assignment cannot override
        // an explicitly recorded historic goal.
        var recorded = DayBook()
        let loggedAt = date("2026-12-10T10:00:00Z")
        recorded.activityPlans = [ActivityPlan(id:"p",item:item,day:sampleDay,startMinute:nil,completedAt:loggedAt)]
        recorded.goalAssignments = [item.id:"new"]
        recorded.history = [DayEntry(id:"d",item:item,start:loggedAt,end:loggedAt,
                                     goalID:"old",planID:"p",loggedMinutes:25)]
        let mirror = FocusSession(id:"manual-activity-d",taskID:nil,taskTitle:nil,
            startedAt:loggedAt,endedAt:loggedAt,focusSeconds:1500,status:"completed",
            localDay:sampleDay,timeZoneID:"UTC",goalID:"old")
        let actual = ProAnalytics.report(dayBook:recorded,
            goals:[PersonalGoal(id:"old",title:"Old"),PersonalGoal(id:"new",title:"New")],
            sessions:[mirror],endingAt:today,dayCount:7,calendar:calendar(),currentDate:today)
        near(actual.current.actualMinutes,25); near(actual.current.manualMinutes,25)
        near(actual.goals[0].actualMinutes,25); near(actual.goals[1].actualMinutes,0)

        print("Pro analytics parity fixtures passed")
    }
}
