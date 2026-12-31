import Foundation

/// Stress the optimized planning adapter against its authoritative report.
/// Mix source-local focus anchors, exact and unplaced entries, historical
/// overlap, mirrors, and several calendar ranges without network or UI.
struct NativeProGoalFactsParityTests {
    static func run() {
        let calendar=Calendar.current
        let now=LocalDay.date("2026-03-11")!.addingTimeInterval(12*3600)
        let midnight=calendar.startOfDay(for:now)
        let goals=(0..<3).map{PersonalGoal(id:"g-\($0)",title:"Goal \($0)",targetMinutes:180)}
        let items=(0..<4).map{Pastime(id:"i-\($0)",category:"work",minutes:30,energy:1,resource:"none",name:"Item \($0)")}
        let zones=["UTC","America/Los_Angeles","Asia/Tokyo","Pacific/Kiritimati","Europe/Moscow"].compactMap(TimeZone.init(identifier:))
        var seed:UInt64=0x1870fde8ca8419b2
        func next(_ bound:Int)->Int { seed=seed &* 6364136223846793005 &+ 1;return Int((seed>>32)%UInt64(bound)) }
        func timestamp()->Date {
            let d=calendar.date(byAdding:.day,value:-(1+next(45)),to:midnight)!
            return d.addingTimeInterval(Double(next(1440)*60))
        }
        for scenario in 0..<160 {
            var book=DayBook()
            book.own=items
            book.goalAssignments=Dictionary(uniqueKeysWithValues:items.prefix(3).enumerated().map{($0.element.id,goals[$0.offset].id)})
            var history=[DayEntry](), plans=[ActivityPlan](), sessions=[FocusSession](), passive=[GoalActivitySegment]()
            for index in 0..<70 {
                let item=items[next(items.count)], start=timestamp(), minutes=5+next(150)
                let manual=next(4)==0, planID="p-\(index)"
                let goalID=next(3)==0 ? goals[next(goals.count)].id:nil
                let event=DayEntry(id:"h-\(index)",item:item,start:start,
                    end:manual ? start:start.addingTimeInterval(Double(minutes*60)),
                    goalID:goalID,planID:next(2)==0 ? planID:nil,loggedMinutes:manual ? minutes:nil)
                history.append(event)
                if next(9)==0 {history.append(event)}
                plans.append(ActivityPlan(id:planID,item:item,day:LocalDay.string(start),startMinute:600,completedAt:start))
                if next(4)==0 {
                    // A legacy mirror must never count its own timestamps or
                    // goal twice even when they disagree with the original.
                    let other=timestamp()
                    sessions.append(FocusSession(id:(manual ? "manual-activity-":"activity-")+event.id,
                        taskID:nil,taskTitle:nil,startedAt:other,endedAt:other.addingTimeInterval(1800),
                        focusSeconds:1800,status:"completed",localDay:LocalDay.string(other),
                        timeZoneID:TimeZone.current.identifier,goalID:goals[next(goals.count)].id))
                }
            }
            book.history=history;book.activityPlans=plans
            for index in 0..<60 {
                let start=timestamp(), seconds=Double((5+next(150))*60), end=start.addingTimeInterval(seconds)
                let zone=zones[next(zones.count)], day=LocalDay.string(start,timeZone:zone)
                let id="f-\(index)", manual=next(5)==0
                sessions.append(FocusSession(id:manual ? "manual-"+id:id,taskID:nil,taskTitle:nil,
                    startedAt:start,endedAt:manual ? start:end,focusSeconds:seconds,status:"completed",localDay:day,
                    timeZoneID:zone.identifier,goalID:next(2)==0 ? goals[next(goals.count)].id:nil,
                    focusSpans:manual ? nil:[.init(start:start,end:end)]))
                if !manual && next(2)==0 {
                    let item=items[next(items.count)]
                    if book.focusLinks==nil {book.focusLinks=[:]}
                    book.focusLinks?[id] = .init(id:id,item:item,start:start,planID:next(2)==0 ? nil:"p-\(next(70))",groupID:nil,finished:true)
                }
                if next(2)==0 {
                    passive.append(.init(goalID:goals[next(goals.count)].id,bundleID:"test",start:start,end:end))
                }
            }
            let count=1+next(7)
            let date=calendar.date(byAdding:.day,value:-next(5),to:now)!
            let full=ProAnalytics.report(dayBook:book,goals:goals,sessions:sessions,goalActivity:passive,
                endingAt:date,dayCount:count,currentDate:now)
            let optimized=NativeProPlanning.goalFacts(book:book,goals:goals,sessions:sessions,goalActivity:passive,
                date:date,now:now,dayCount:count)
            for report in full.goals {
                guard let actual=optimized[report.id],actual.count==report.days.count else{
                    preconditionFailure("Missing goal days at scenario \(scenario)")
                }
                for (a,b) in zip(actual,report.days) {
                    precondition(a.day==b.day && abs(a.actualMinutes-b.actualMinutes)<1e-8,
                        "Fact differs: scenario \(scenario), \(report.id), \(a.day): \(a.actualMinutes) vs \(b.actualMinutes)")
                }
            }
        }
        print("PASS 160 optimized goal-fact parity scenarios with source time zones, manual/mirrored and overlapping actual records")
    }
}
