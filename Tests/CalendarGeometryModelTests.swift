import Foundation

@main struct CalendarGeometryModelTests {
    static func main() {
        let cal=Calendar.current
        let today=cal.startOfDay(for:Date())
        let tomorrow=cal.date(byAdding:.day,value:1,to:today)!
        let yesterday=cal.date(byAdding:.day,value:-1,to:today)!
        let now=cal.date(bySettingHour:10,minute:12,second:30,of:today)!
        let key=LocalDay.string(today),next=LocalDay.string(tomorrow)
        func item(_ id:String,_ mins:Int)->Pastime {Pastime(id:id,category:"work",minutes:mins,energy:1,resource:"none",name:id,detail:nil)}
        let one=ActivityPlan(item:item("one",30),day:key,startMinute:630)
        let two=ActivityPlan(item:item("two",15),day:key,startMinute:645)
        let three=ActivityPlan(item:item("three",20),day:key,startMinute:690)
        let placements=PlannerCalendarGeometry.placements([one,two,three])
        precondition(placements.count==3 && placements[0].lanes==2 && placements[1].lane != placements[0].lane && placements[2].lanes==1)
        precondition(PlannerCalendarGeometry.destinationMinute(y:64*10+16,hourHeight:64)==615)
        precondition(PlannerCalendarGeometry.destinationMinute(y:-0.1,hourHeight:64)==(-1))
        precondition(PlannerCalendarGeometry.destinationMinute(y:1536,hourHeight:64)==(-1))
        for (dy,expected) in [(15.0,585),(-15.0,555),(64.0,630)] {
            let dest=PlannerCalendarGeometry.dragTarget(pointerX:68+2*120+40,translationY:dy,originalStart:570,gutter:68,columnWidth:120,dayCount:7,hourHeight:64)
            precondition(dest?.minute==expected && dest?.dayIndex==2)
        }
        precondition(PlannerCalendarGeometry.dragTarget(pointerX:100,translationY:0,originalStart:570,gutter:68,columnWidth:.infinity,dayCount:7,hourHeight:64)==nil)
        precondition(PlannerCalendarGeometry.dragTarget(pointerX:100,translationY:0,originalStart:570,gutter:68,columnWidth:120,dayCount:7,hourHeight:.infinity)==nil)
        var book=DayBook();book.activityPlans=[one,three]
        precondition(PlannerCalendarGeometry.earliestManualMinute(date:today,now:now)==613)
        precondition(PlannerCalendarGeometry.manualGaps(book,date:today,now:now).first==613..<630)
        precondition(PlannerCalendarGeometry.manualGaps(book,date:yesterday,now:now).isEmpty)
        precondition(PlannerCalendarGeometry.moved(one,in:book,to:yesterday,minute:720,now:now)==nil)
        precondition(PlannerCalendarGeometry.moved(one,in:book,to:today,minute:600,now:now)==nil)
        precondition(PlannerCalendarGeometry.moved(one,in:book,to:today,minute:700,now:now)==nil)
        // The authoritative editor (including Today and file import) must
        // reject stale local-time destinations, not only drag/drop.
        let elapsed = ActivityPlan(item:item("elapsed",15),day:key,startMinute:612)
        let valid = ActivityPlan(item:item("valid",15),day:key,startMinute:613)
        let pastLoose = ActivityPlan(item:item("past-loose",15),day:LocalDay.string(yesterday))
        precondition(book.editingFuturePlan(elapsed,replacing:nil,dayLimit:1440,now:now)==nil)
        precondition(book.editingFuturePlan(pastLoose,replacing:nil,dayLimit:1440,now:now)==nil)
        precondition(book.editingFuturePlan(valid,replacing:nil,dayLimit:1440,now:now) != nil)
        // The same old preview must fail once its first minute is in the past.
        precondition(book.editingFuturePlan(valid,replacing:nil,dayLimit:1440,now:now.addingTimeInterval(31))==nil)
        var legacy = book
        var recorded = one; recorded.completedAt = now
        legacy.activityPlans = [recorded,three]
        let overlaps = ActivityPlan(item:item("overlap-recorded",15),day:key,startMinute:645)
        precondition(legacy.editingFuturePlan(overlaps,replacing:nil,dayLimit:1440,now:now)==nil)
        legacy.activityPlans = [one,three]
        legacy.history = [DayEntry(item:one.item,start:now,end:now,planID:one.id,loggedMinutes:10)]
        var movedRecorded = one; movedRecorded.startMinute=720
        precondition(legacy.editingFuturePlan(movedRecorded,replacing:one,dayLimit:1440,now:now)==nil)
        let futureLoose=ActivityPlan(item:item("future-loose",15),day:next)
        precondition(book.editingFuturePlan(futureLoose,replacing:nil,dayLimit:1440,now:now) != nil)
        precondition(book.activityPlans==[one,three], "Rejected edits and previews do not mutate original data")

        let moved=PlannerCalendarGeometry.moved(one,in:book,to:tomorrow,minute:720,now:now)!
        precondition(moved.day==next && moved.startMinute==720)
        let reversal=CalendarMoveUndo(original:one,moved:moved)
        let movedBook=book.editingPlan(moved,replacing:one,dayLimit:1440)!
        let restored=reversal.restoring(in:movedBook,now:now)!
        precondition(restored.activityPlans?.contains(one)==true && restored.activityPlans?.contains(moved)==false)
        precondition(reversal.restoring(in:restored,now:now)==nil,"Undo must not be replayable")
        var occupied=movedBook;occupied.activityPlans?.append(two)
        precondition(reversal.restoring(in:occupied,now:now)==nil,"Undo can't displace a new event")
        var changed=moved;changed.startMinute=780
        let remote=movedBook.editingPlan(changed,replacing:moved,dayLimit:1440)!
        precondition(reversal.restoring(in:remote,now:now)==nil,"Undo can't overwrite a remote move")
        var active=movedBook;active.active=DayEntry(item:moved.item,start:now,end:now.addingTimeInterval(60),planID:moved.id)
        precondition(reversal.restoring(in:active,now:now)==nil,"Undo can't move an active event")
        precondition(reversal.restoring(in:movedBook,now:cal.date(bySettingHour:11,minute:0,second:0,of:today)!)==nil,"Undo cannot invent retroactive time")
        let queued=ActivityPlan(item:item("English",25),day:next)
        book.activityPlans?.append(queued)
        let encodedBefore=try! JSONEncoder().encode(book)
        precondition(CalendarQuickPlan.canMake(name:" english ",selectedID:nil,start:720,end:750,date:tomorrow,book:book,items:[queued.item],now:now,title:{$0.name ?? $0.id}))
        precondition(!CalendarQuickPlan.canMake(name:"Late",selectedID:nil,start:1435,end:1450,date:tomorrow,book:book,items:[queued.item],now:now,title:{$0.name ?? $0.id}))
        let encodedAfter=try! JSONEncoder().encode(book)
        let beforeObject=try! JSONSerialization.jsonObject(with:encodedBefore) as! NSDictionary
        let afterObject=try! JSONSerialization.jsonObject(with:encodedAfter) as! NSDictionary
        precondition(beforeObject==afterObject,"Enabling Save never changes the calendar")
        var synonym=queued.item;synonym.id="other-English"
        let exact=CalendarQuickPlan.make(name:"English",selectedID:nil,start:720,end:750,date:tomorrow,book:book,items:[synonym,queued.item],now:now,title:{$0.name ?? $0.id})!
        precondition(exact.plan.id==queued.id,"Queued exact match wins over another identically named item")
        let selected=CalendarQuickPlan.make(name:"English",selectedID:synonym.id,start:720,end:750,date:tomorrow,book:book,items:[synonym,queued.item],now:now,title:{$0.name ?? $0.id})!
        precondition(selected.plan.item.id==synonym.id && selected.plan.id != queued.id,"Explicit selection beats automatic matching")
        let new=CalendarQuickPlan.make(name:" english ",selectedID:nil,start:720,end:750,date:tomorrow,book:book,items:[queued.item],now:now,title:{$0.name ?? $0.id})!
        precondition(new.plan.id==queued.id && new.plan.item.minutes==30 && new.book.own.isEmpty)
        precondition(CalendarQuickPlan.make(name:"New",selectedID:nil,start:730,end:760,date:tomorrow,book:new.book,items:[queued.item],now:now,title:{$0.name ?? $0.id})==nil)
        let study=CalendarQuickPlan.make(name:"Japanese",selectedID:nil,start:800,end:845,date:tomorrow,book:book,items:[queued.item],now:now,newCategory:"learn",title:{$0.name ?? $0.id})!
        precondition(study.plan.item.category=="learn" && study.book.own.contains{$0.id==study.plan.item.id && $0.category=="learn"})
        precondition(CalendarQuickPlan.make(name:"Invalid",selectedID:nil,start:800,end:845,date:tomorrow,book:book,items:[],now:now,newCategory:"bad",title:{$0.name ?? $0.id})==nil)
        precondition(CalendarQuickPlan.endMinute("00:00")==1440 && CalendarQuickPlan.displayTime(1440)=="00:00")
        precondition(CalendarQuickPlan.formatTyping("17",previous:"1")=="17:")
        precondition(CalendarQuickPlan.formatTyping("17",previous:"17:")=="17" && CalendarQuickPlan.formatTyping("905")=="09:05")
        precondition(planMinute("0905")==545 && planMinute("24:00")==nil && planMinute("12:60")==nil)
        precondition(PlanWheelMotion.number(24,count:24)==0 && PlanWheelMotion.number(-1,count:60)==59)
        precondition(PlanWheelMotion.nearest(0,to:23,count:24)==24 && PlanWheelMotion.nearest(23,to:0,count:24)==(-1))
        precondition(PlanWheelMotion.number(.infinity,count:24)==0 && PlanWheelMotion.number(0,count:0)==0)
        // The visible-day snapshot must preserve the exact model ordering,
        // missed/current state and occupied intervals during a drag/redraw.
        var large=DayBook()
        var synthetic=[ActivityPlan]()
        for offset in -80...80 {
            let date=cal.date(byAdding:.day,value:offset,to:today)!
            for index in 0..<18 {
                let start=index%5 == 0 ? nil : 360+(index%8)*45
                var event=ActivityPlan(id:"event-\(offset)-\(index)",item:item("item-\(index)",30),
                                       day:LocalDay.string(date),startMinute:start)
                if index%3==0 {event.completedAt=date}
                synthetic.append(event)
            }
        }
        large.activityPlans=Array(synthetic.reversed())
        large.active=DayEntry(item:item("active",30),start:now,end:now.addingTimeInterval(1800))
        let dates=PlannerCalendarGeometry.days(today,mode:.week,calendar:cal)
        let display=CalendarVisiblePlans(large,dates:dates)
        for date in dates {
            let plans=display.plans(on:date)
            precondition(plans==large.plans(on:date))
            let old=DayAgenda(large,date:date,now:now)
            let new=DayAgenda(large,date:date,now:now,displayPlans:plans)
            precondition(old.plans==new.plans && old.missed==new.missed &&
                         old.pending==new.pending && old.current==new.current &&
                         old.upcoming==new.upcoming && old.flexible==new.flexible &&
                         old.gaps==new.gaps && old.freeNow==new.freeNow &&
                         old.capacity==new.capacity && old.needed==new.needed && old.end==new.end)
            precondition(PlannerCalendarGeometry.manualGaps(large,date:date,now:now) ==
                         PlannerCalendarGeometry.manualGaps(large,date:date,now:now,displayPlans:plans))
        }
        let outside=cal.date(byAdding:.day,value:45,to:today)!
        precondition(display.plans(on:outside).isEmpty && !large.plans(on:outside).isEmpty)
        let previous=display.plans(on:today)
        large.activityPlans?.append(ActivityPlan(item:item("fresh",10),day:key,startMinute:1300))
        precondition(display.plans(on:today)==previous)
        precondition(CalendarVisiblePlans(large,dates:dates).plans(on:today).count==previous.count+1)
        print("PASS visible-week snapshot: exact order, agenda, gaps, active interval, out-of-range dates and fresh render")
        print("PASS Calendar geometry: drag offset/column, invalid coordinates, current/future windows, conflict, free entry reuse, keyboard and wheel")
    }
}
