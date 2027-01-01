import Foundation

@main
struct DayBookTests {
    static func main() throws {
        let catalog = try JSONDecoder().decode(DayCatalog.self, from: Data(contentsOf: URL(fileURLWithPath: "pwa/day.json")))
        try testImport(catalog)
        testSuggestions(catalog)
        testUnmarkedCapacity()
        testTodayOverview()
        testReviewAcrossDays()
        testAlreadyRecordedPlan()
        testFinishSnapshot()
        testHabitAndShelfTransactions()
        testLaunchSafety()
        testInteractiveEditSnapshots()
        testFreeRecurrence()
        testSafeLocalValues()
        print("PASS: plan preview, validation, conflicts, round trip, free time, low-energy suggestions, unmarked capacity, and stale calendar edits")
    }

    static func testTodayOverview() {
        let day = "2027-01-04"
        let now = LocalDay.date(day)!.addingTimeInterval(8 * 3600 + 1)
        let reading = PersonalGoal(title: "Reading")
        let study = PersonalGoal(title: "Study")
        let goals = [reading, study]
        var book = DayBook()
        book.dayEndMinutes = 12 * 60
        func plan(_ id: String, _ start: Int?, _ duration: Int) -> ActivityPlan {
            let item = Pastime(id: id, category: "work", minutes: duration, energy: 1, resource: "none")
            return ActivityPlan(id: id, item: item, day: day, startMinute: start)
        }
        func overview(_ active: String? = nil, at date: Date = now) -> TodayOverview {
            TodayOverview(agenda: DayAgenda(book, date: date, now: date), goals: goals,
                          activeID: active, assignments: book.goalAssignments ?? [:])
        }
        precondition(overview().plannedMinutes == 0 && overview().goal == nil)
        precondition(overview().openings == [481..<720])
        var marker = plan("ics-marker", nil, 1440)
        marker.item.id = "icsitem-marker"
        var skipped = plan("skip", 660, 20)
        skipped.review = PlanReview(outcome: .skipped, entryID: nil, minutes: nil)
        book.activityPlans = [plan("late", 700, 40), plan("read", 540, 40), plan("overlap", 570, 30),
                              plan("extra", nil, 15), skipped, marker, plan("past", 420, 10)]
        book.goalAssignments = ["read": reading.id, "skip": study.id]
        let summary = TodayTimeSummary(book: book, sessions: [], activity: [], now: now)
        precondition(summary.planned == 155 && overview().plannedMinutes == summary.planned)
        precondition(summary.measured == 0 && summary.manual == 0 && book.history.isEmpty)
        precondition(overview().openings == [481..<540, 600..<700])
        precondition(overview().goal == reading && overview(study.id).goal == study)
        book.goalAssignments?["extra"] = study.id
        precondition(overview("removed").goal == nil)
        precondition(overview(at: now.addingTimeInterval(75 * 60)).openings == [600..<700])
        precondition(overview(at: now.addingTimeInterval(4 * 3600)).openings.isEmpty)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        precondition(overview(at: tomorrow).plannedMinutes == 0 && overview(at: tomorrow).goal == nil)
        book.activityPlans = [plan("full", 480, 240)]
        precondition(overview().openings.isEmpty)
        print("PASS Today overview: gaps, partial minute, overlap, cutoff, plan vs fact, goal ambiguity, rollover")
    }

    static func testFreeRecurrence() {
        let now=LocalDay.date("2026-12-30")!
        let item=Pastime(id:"routine",category:"work",minutes:30,energy:1,resource:"none",name:"Read")
        let busy=Pastime(id:"busy",category:"work",minutes:20,energy:1,resource:"none")
        let base=ActivityPlan(id:"base",item:item,day:"2027-01-01",startMinute:600)
        var book=DayBook()
        book.activityPlans=[
            ActivityPlan(id:"block",item:busy,day:"2027-01-02",startMinute:610),
            ActivityPlan(id:"done",item:item,day:"2027-01-03",startMinute:600,completedAt:now)
        ]
        let repeatPlan=CalendarRecurrence.prepare(base:base,expected:nil,cadence:.daily,count:4,limit:1440,book:book,now:now)!
        precondition(repeatPlan.preview.added.map(\.id)==["base","base-r-2027-01-04"])
        precondition(repeatPlan.preview.skipped.map(\.duplicate)==[false,true])
        let saved=CalendarRecurrence.apply(repeatPlan,book:book,now:now)!
        precondition(saved.scheduledPlans.count==4 && saved.history.isEmpty)
        precondition(CalendarRecurrence.apply(repeatPlan,book:saved,now:now)==nil)
        book.activityPlans!.append(ActivityPlan(id:"new-block",item:busy,day:"2027-01-04",startMinute:605))
        precondition(CalendarRecurrence.apply(repeatPlan,book:book,now:now)==nil)
        let untimed=ActivityPlan(id:"read",item:item,day:"2027-03-07",startMinute:nil)
        let weekly=CalendarRecurrence.prepare(base:untimed,expected:nil,own:item,cadence:.weekly,count:3,book:DayBook(),now:now)!
        precondition(weekly.preview.added.map(\.day)==["2027-03-07","2027-03-14","2027-03-21"])
        let weeklySaved=CalendarRecurrence.apply(weekly,book:DayBook(),now:now)!
        precondition(weeklySaved.own==[item] && weeklySaved.scheduledPlans.count==3)
        precondition(CalendarRecurrence.prepare(base:untimed,expected:nil,cadence:.weekly,count:13,book:DayBook(),now:now)==nil)
        var duplicate=untimed;duplicate.id="another-base"
        precondition(CalendarRecurrence.prepare(base:duplicate,expected:nil,cadence:.weekly,count:2,book:weeklySaved,now:now)==nil)
        var legacy=untimed;legacy.id=String(repeating:"x",count:128)
        let long=CalendarRecurrence.prepare(base:legacy,expected:nil,cadence:.weekly,count:2,book:DayBook(),now:now)!
        precondition(long.preview.added.allSatisfy{$0.id.utf8.count<=128})
        // Moving one generated instance must not change its siblings.
        let original=weeklySaved.scheduledPlans.first{$0.id=="read-r-2027-03-14"}!
        var moved=original; moved.day="2027-03-15";moved.startMinute=720
        let changed=weeklySaved.editingFuturePlan(moved,replacing:original,now:now)!
        precondition(changed.scheduledPlans.first{$0.id=="read"}==untimed && changed.scheduledPlans.contains(moved))
        print("PASS Free recurrence preview, conflict/duplicate skip, atomic stale rejection, weekly calendar day and individual movement")
    }

    static func expectFailure(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("An invalid plan was accepted") } catch { }
    }

    static func testImport(_ catalog: DayCatalog) throws {
        let today = "2026-12-28"
        let custom = Pastime(id: "my_book", category: "work", minutes: 25, energy: 1, resource: "none",
                             name: "Книга", detail: "Read a chapter")
        let local = ActivityPlan(item: catalog.items[0], day: today, startMinute: 600)
        var book = DayBook()
        book.activityPlans = [local]
        book.goalAssignments = [local.item.id: "local-goal"]
        book.active = DayEntry(item: local.item, start: .now, end: .now, planID: local.id)
        let first = ActivityPlan(item: custom, day: today, startMinute: 0)
        let second = ActivityPlan(item: custom, day: today, startMinute: 25)
        let flexible = ActivityPlan(item: catalog.items[1], day: "2026-12-29")
        let file = SharedPlan(plans: [
            local, first, first, second, flexible,
            ActivityPlan(item: custom, day: today, startMinute: 24),
            ActivityPlan(item: custom, day: today, startMinute: 590),
            ActivityPlan(item: custom, day: today, startMinute: 1440 - 24),
            ActivityPlan(item: custom, day: "2026-12-27"),
            ActivityPlan(item: custom, day: today, completedAt: .now)
        ])
        let preview = try file.preview(for: book, catalog: catalog, today: today)
        precondition(book.activityPlans == [local] && book.own.isEmpty, "Preview and cancel are read-only")
        precondition(preview.additions == [first, second, flexible] && preview.newItems == [custom])
        precondition(preview.duplicates == 2 && preview.conflicts == 3 && preview.inactive == 2)
        let merged = preview.applying(to: book)
        precondition(merged.own == [custom] && merged.active?.id == book.active?.id)
        precondition(merged.goalAssignments == book.goalAssignments && merged.history.isEmpty)
        let again = try file.preview(for: merged, catalog: catalog, today: today)
        precondition(again.additions.isEmpty && again.newItems.isEmpty)
        let tomorrow = try file.preview(for: book, catalog: catalog, today: "2026-12-29")
        precondition(tomorrow.additions == [flexible])
        // Real import previews must not resurrect today's elapsed calendar
        // slots, even if the transfer dialog remains open past a minute.
        let currentDate = LocalDay.date(today)!
        let now = Calendar.current.date(bySettingHour:0,minute:0,second:30,of:currentDate)!
        let livePreview = try file.preview(for: book, catalog: catalog, now: now)
        precondition(!livePreview.additions.contains(first) && livePreview.additions.contains(second))
        precondition(livePreview.inactive == 4)
        let after = Calendar.current.date(bySettingHour:0,minute:25,second:1,of:currentDate)!
        let laterPreview = try file.preview(for: book, catalog: catalog, now: after)
        precondition(!laterPreview.additions.contains(second) && laterPreview.additions.contains(flexible))
        precondition(laterPreview.inactive > livePreview.inactive)

        var outbound = merged
        outbound.activityPlans?.append(contentsOf: file.plans.suffix(2))
        let encoded = try SharedPlan.export(from: outbound, today: today)
        let decoded = try SharedPlan.read(encoded)
        precondition(decoded.plans == [local, first, second, flexible])
        precondition(!String(decoding: encoded, as: UTF8.self).contains("local-goal"))

        for minute in [Int.min, -1, 1440, Int.max] {
            var invalid = second
            invalid.startMinute = minute
            expectFailure { _ = try SharedPlan(plans: [first, invalid]).preview(for: book, catalog: catalog, today: today) }
        }
        for day in ["2026-02-29", "2026-12-1", "2026-12-28T00:00"] {
            var invalid = first
            invalid.day = day
            expectFailure { _ = try SharedPlan(plans: [invalid]).preview(for: book, catalog: catalog, today: today) }
        }
        for id in ["", "bad\n", String(repeating: "a", count: 129)] {
            var invalid = first
            invalid.item.id = id
            expectFailure { _ = try SharedPlan(plans: [invalid]).preview(for: book, catalog: catalog, today: today) }
        }
        expectFailure { _ = try SharedPlan.read(Data(#"{"format":"focuselle-plan-2","plans":[]}"#.utf8)) }
        expectFailure { _ = try SharedPlan.read(Data(count: SharedPlan.maxBytes + 1)) }
        outbound.activityPlans = Array(repeating: first, count: SharedPlan.maxPlans + 1)
        expectFailure { _ = try SharedPlan.export(from: outbound, today: today) }
        expectFailure { _ = try SharedPlan.read(JSONEncoder().encode(SharedPlan(plans: outbound.activityPlans!))) }
    }

    static func testSafeLocalValues() {
        var old=DayBook();old.endHour=24
        precondition(old.hasSafeLocalValues && old.dayEndMinutes==1440)
        old.endHour=Int.max
        precondition(!old.hasSafeLocalValues && old.dayEndMinutes==1440)
        old=DayBook();old.window=Int.min
        precondition(!old.hasSafeLocalValues)
        old=DayBook();old.energy=3
        precondition(!old.hasSafeLocalValues)
        let item=Pastime(id:"safe",category:"work",minutes:30,energy:1,resource:"screen",name:"Test",detail:nil)
        let day=LocalDay.string(.now)
        old=DayBook();old.own=[item];old.activityPlans=[ActivityPlan(item:item,day:day,startMinute:1410)]
        precondition(old.hasSafeLocalValues)
        old.activityPlans?[0].startMinute=Int.max
        precondition(!old.hasSafeLocalValues)
        old.activityPlans=nil;old.own[0].energy=Int.min
        precondition(!old.hasSafeLocalValues)
        old=DayBook();old.history=[DayEntry(item:item,start:.now,end:.now,loggedMinutes:Int.max)]
        precondition(!old.hasSafeLocalValues && old.history[0].duration==0)
        let data=try! JSONEncoder().encode(old)
        let decoded=try! JSONDecoder().decode(DayBook.self,from:data)
        precondition(!decoded.hasSafeLocalValues,"Syntactically valid but unsafe JSON is rejected by the workspace reader")
    }

    static func testInteractiveEditSnapshots() {
        let item=Pastime(id:"edit",category:"work",minutes:30,energy:1,resource:"none",name:"Edit",detail:nil)
        let original=ActivityPlan(item:item,day:"2026-12-31",startMinute:600)
        var moved=original;moved.startMinute=660
        var book=DayBook();book.activityPlans=[original]
        precondition(book.editingPlan(moved,replacing:nil)==nil,"A create cannot overwrite an existing ID")
        let changed=book.editingPlan(moved,replacing:original,dayLimit:1440)!
        precondition(changed.activityPlans==[moved] && book.activityPlans==[original])
        precondition(changed.editingPlan(original,replacing:original)==nil,"A stale editor cannot revert a remote drag")
        precondition(changed.removingPlan(original)==nil,"A stale delete must not remove a changed record")
        let deleted=changed.removingPlan(moved)!
        precondition(deleted.activityPlans?.isEmpty==true && deleted.editingPlan(original,replacing:moved)==nil,"Deleted plan cannot be resurrected by an old sheet")
        var complete=original;complete.completedAt=Date();book.activityPlans=[complete]
        precondition(book.editingPlan(moved,replacing:original)==nil && book.removingPlan(original)==nil)
        book.activityPlans=[original];book.active=DayEntry(item:item,start:.now,end:.now,planID:original.id)
        precondition(book.editingPlan(moved,replacing:original)==nil && book.removingPlan(original)==nil)
        book.active=nil;book.activityPlans=[original,original]
        precondition(book.editingPlan(moved,replacing:original)==nil && book.removingPlan(original)==nil,"Ambiguous IDs are rejected")
        let new=ActivityPlan(item:item,day:original.day,startMinute:600)
        book.activityPlans=[original]
        precondition(book.editingPlan(new,replacing:nil)==nil,"Overlapping new event rejected")
    }

    static func testLaunchSafety() {
        let now=LocalDay.date("2026-12-28")!.addingTimeInterval(10*3600)
        let key=LocalDay.string(now)
        let task=Pastime(id:"focus",category:"work",minutes:30,energy:1,resource:"screen",name:"Work",detail:nil)
        let appointment=ActivityPlan(item:task,day:key,startMinute:10*60+15)
        var book=DayBook(); book.dayEndMinutes=18*60; book.activityPlans=[appointment]
        precondition(!book.canBeginTodayChoice(task,now:now),"Free interval is only 15 minutes")
        precondition(!book.beginTodayChoice(task,now:now) && book.active==nil)
        precondition(!book.beginTodayChoice(task,now:now,planID:appointment.id,alignToMinute:true),"Future fixed slot is not due")
        var short=task;short.minutes=15
        precondition(book.canBeginTodayChoice(short,now:now))
        precondition(!book.canBeginTodayChoice(short,now:now.addingTimeInterval(1)),"Last partial minute cannot start an overlong activity")
        let during=now.addingTimeInterval(20*60)
        precondition(!book.canBeginTodayChoice(short,now:during),"Don't start unrelated activity during appointment")
        precondition(!book.beginTodayChoice(task,now:during,planID:appointment.id,alignToMinute:true),"Full stale duration exceeds appointment")
        short.minutes=25
        precondition(book.beginTodayChoice(short,now:during,planID:appointment.id,alignToMinute:true))
        precondition(book.active?.end==now.addingTimeInterval(45*60))
        let exact=book.active!.end
        book.finish(exact)
        precondition(book.history.count==1 && book.activityPlans?.first?.completedAt==exact)
        precondition(!book.beginTodayChoice(short,now:exact,planID:appointment.id),"No replay of completed plan")
        // The cloud merge deliberately preserves independently scheduled
        // overlaps, but launching one appointment must not overrun another.
        let long = Pastime(id:"long",category:"work",minutes:60,energy:1,resource:"none",name:"Long")
        let current = ActivityPlan(item:long,day:key,startMinute:600)
        let next = ActivityPlan(item:task,day:key,startMinute:630)
        var overlap = DayBook(); overlap.activityPlans = [current,next]; overlap.dayEndMinutes = 1080
        let tenPast = now.addingTimeInterval(10*60)
        var remaining = long; remaining.minutes = 50
        precondition(!overlap.canBeginTodayChoice(remaining,now:tenPast,planID:current.id,alignToMinute:true))
        precondition(!overlap.beginTodayChoice(remaining,now:tenPast,planID:current.id,alignToMinute:true))
        var fits = long; fits.minutes = 20
        precondition(overlap.canBeginTodayChoice(fits,now:tenPast,planID:current.id,alignToMinute:true),
                     "The same appointment may only use time before the next fixed block")
        let bothDue = now.addingTimeInterval(35*60)
        var nextRemaining = task; nextRemaining.minutes = 25
        precondition(!overlap.canBeginTodayChoice(nextRemaining,now:bothDue,planID:next.id,alignToMinute:true),
                     "An overlapping due event cannot silently displace an existing due event")
        precondition(overlap.activityPlans == [current,next] && overlap.active == nil)

    }

    static func testUnmarkedCapacity() {
        let now=LocalDay.date("2026-12-28")!.addingTimeInterval(10.5*3600)
        let key=LocalDay.string(now)
        let expired=Pastime(id:"elapsed",category:"work",minutes:120,energy:1,resource:"screen",name:"Already elapsed",detail:nil)
        let future=Pastime(id:"future",category:"work",minutes:15,energy:1,resource:"screen",name:"Next",detail:nil)
        let loose=Pastime(id:"loose",category:"learn",minutes:10,energy:1,resource:"none",name:"Flexible",detail:nil)
        let old=ActivityPlan(item:expired,day:key,startMinute:8*60)
        let next=ActivityPlan(item:future,day:key,startMinute:10*60+45)
        let flexible=ActivityPlan(item:loose,day:key,startMinute:nil)
        var book=DayBook(); book.dayEndMinutes=11*60; book.activityPlans=[old,next,flexible]
        let agenda=DayAgenda(book,date:now,now:now)
        precondition(agenda.capacity==30 && agenda.needed==25 && agenda.remaining==5,
                     "The user's past unmarked work does not create fictitious remaining overload")
        precondition(agenda.missed==[old] && agenda.pending.contains(old) && book.pendingReview(on:now,now:now)==[old])
        precondition(book.history.isEmpty && book.activityPlans==[old,next,flexible],"Capacity has no side effects")
        // Moving the old item to remaining time is an explicit decision; the
        // scheduled budget then counts its newly remaining duration.
        var shorter=old; shorter.item.minutes=10; shorter.startMinute=10*60+30
        book.activityPlans=[shorter,next,flexible]
        let moved=DayAgenda(book,date:now,now:now)
        precondition(moved.needed==35 && moved.remaining == -5 && moved.missed.isEmpty)
    }

    static func testHabitAndShelfTransactions() {
        let now = LocalDay.date("2026-12-31")!.addingTimeInterval(10*3600)
        let day = LocalDay.string(now)
        let item = Pastime(id: "habit-record", category: "work", minutes: 25, energy: 1, resource: "none", name: "Study")
        let plan = ActivityPlan(item: item, day: day, startMinute: 720)
        var book = DayBook()
        book.own = [item]; book.queue = [item]; book.activityPlans = [plan]
        book.setHabit(item.id, enabled: true); book.favorites = [item.id]; book.hidden = [item.id]
        book.goalAssignments = [item.id: "goal-id"]
        precondition(book.settingTodayHabitMark(item.id, checked: true, displayedDay: "2026-12-30", now: now)==nil)
        let checked = book.settingTodayHabitMark(item.id, checked: true, displayedDay: day, now: now)!
        let twice = checked.settingTodayHabitMark(item.id, checked: true, displayedDay: day, now: now)!
        precondition(twice.habitChecks?[item.id] == [day], "A duplicate click is idempotent, not a toggle")
        let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:now)!
        precondition(twice.settingTodayHabitMark(item.id,checked:false,displayedDay:day,now:tomorrow)==nil)
        let unchecked = twice.settingTodayHabitMark(item.id,checked:false,displayedDay:day,now:now)!
        precondition(unchecked.habitChecks?[item.id]?.isEmpty == true)
        var recorded = checked
        recorded.history = [DayEntry(item:item,start:now,end:now,goalID:"goal-id",loggedMinutes:12)]
        precondition(recorded.hasHabitRecord(item.id,on:now))
        precondition(recorded.settingTodayHabitMark(item.id,checked:false,displayedDay:day,now:now)==nil,
                     "Actual time that arrived from sync cannot be unchecked by a stale UI")
        precondition(recorded.assigningGoal(to:item.id,goalID:"new-goal",replacing:"other-goal")==nil)
        let relinked = recorded.assigningGoal(to:item.id,goalID:"new-goal",replacing:"goal-id")!
        precondition(relinked.goalAssignments?[item.id]=="new-goal" && recorded.goalAssignments?[item.id]=="goal-id")
        var changed = item; changed.name = "Remote edit"
        precondition(recorded.removingCatalogItem(changed)==nil)
        var active = recorded; active.active = DayEntry(item:item,start:now,end:now.addingTimeInterval(60))
        precondition(active.removingCatalogItem(item)==nil)
        let removed = recorded.removingCatalogItem(item)!
        precondition(removed.own.isEmpty && removed.queue.isEmpty && removed.favorites.isEmpty && removed.hidden.isEmpty)
        precondition(removed.habitIDs?.isEmpty == true && removed.habitChecks?[item.id] == [day])
        precondition(removed.activityPlans == [plan] && removed.history.map(\.id) == recorded.history.map(\.id))
        precondition(removed.goalAssignments?[item.id]=="goal-id")
        precondition(recorded.own == [item] && recorded.habitIDs == [item.id])
        print("PASS stale habit/goal edits, idempotent marks and shelf deletion preserves plans and actual history")
    }

    static func testFinishSnapshot() {
        let start = LocalDay.date("2026-12-31")!.addingTimeInterval(10*3600)
        let item = Pastime(id: "finish", category: "work", minutes: 25, energy: 1, resource: "none")
        let first = DayEntry(item: item, start: start, end: start.addingTimeInterval(25*60))
        let second = DayEntry(item: item, start: start.addingTimeInterval(1800), end: start.addingTimeInterval(3300))
        var book = DayBook()
        book.active = first
        let now = start.addingTimeInterval(120)
        precondition(book.finishing(expectedID: second.id, now: now) == nil)
        let finished = book.finishing(expectedID: first.id, now: now)!
        precondition(finished.history.count == 1 && finished.history.first?.duration == 120 && finished.active == nil)
        precondition(book.active?.id == first.id && book.history.isEmpty)
        precondition(finished.finishing(expectedID: first.id, now: now) == nil)
        book = finished; book.active = second
        precondition(book.finishing(expectedID: first.id, now: second.start) == nil)
        book.active = first
        precondition(book.finishing(expectedID: first.id, now: now) == nil, "Existing entry must not be duplicated")
        print("PASS stale finish actions and duplicate entries cannot alter a running activity")
    }

    static func testAlreadyRecordedPlan() {
        let now = LocalDay.date("2026-12-31")!.addingTimeInterval(10*3600)
        let item = Pastime(id: "recorded", category: "work", minutes: 25, energy: 1, resource: "none")
        let plan = ActivityPlan(item: item, day: LocalDay.string(now), startMinute: nil)
        var book = DayBook()
        book.activityPlans = [plan]
        precondition(book.canRecordPlan(plan, now: now))
        precondition(book.canBeginTodayChoice(item, now: now, planID: plan.id))
        book.history = [DayEntry(item: item, start: now, end: now, planID: plan.id, loggedMinutes: 10)]
        precondition(!book.canRecordPlan(plan, now: now))
        precondition(!book.recordPlan(plan.id, minutes: 20, goalID: nil, now: now))
        precondition(!book.beginTodayChoice(item, now: now, planID: plan.id))
        precondition(book.history.count == 1 && book.activityPlans == [plan] && book.active == nil)
        book.history = []
        book.focusLinks = ["earlier": DayFocusLink(id: "earlier", item: item, start: now,
                                                 planID: plan.id, groupID: nil, finished: true)]
        precondition(!book.recordPlan(plan.id, minutes: 20, goalID: nil, now: now))
        precondition(!book.canBeginTodayChoice(item, now: now, planID: plan.id))
        book.focusLinks = nil
        book.activityPlans = [plan, plan]
        precondition(!book.canRecordPlan(plan, now: now) && !book.canBeginTodayChoice(item, now: now, planID: plan.id))
        book.activityPlans = [plan]
        precondition(book.recordPlan(plan.id, minutes: 0, goalID: nil, now: now),
                     "The explicit done-without-time option remains supported")
        precondition(!book.recordPlan(plan.id, minutes: 10, goalID: nil, now: now))
        print("PASS no duplicate completion from open legacy or synced plan")
    }

    static func testReviewAcrossDays() {
        let now = LocalDay.date("2026-12-31")!.addingTimeInterval(12*3600)
        let item = Pastime(id: "review", category: "work", minutes: 30, energy: 1, resource: "none")
        func plan(_ day: String, _ minute: Int? = nil) -> ActivityPlan {
            ActivityPlan(item: item, day: day, startMinute: minute)
        }
        let older = plan("2026-12-18"), older2 = plan("2026-12-18", 540)
        let last = plan("2026-12-27", 600), today = plan("2026-12-31", 600)
        let futureToday = plan("2026-12-31", 780), looseToday = plan("2026-12-31")
        let manual = plan("2026-12-21"), linked = plan("2026-12-22")
        let active = plan("2026-12-23")
        var skipped = plan("2026-12-24"); skipped.review = .init(outcome: .skipped, entryID: nil, minutes: nil)
        var complete = plan("2026-12-25"); complete.completedAt = now
        var book = DayBook()
        book.activityPlans = [older, older2, last, today, futureToday, looseToday, manual, linked,
                              active, skipped, complete, plan("2027-01-01"), plan("2026-02-30")]
        book.history = [DayEntry(item: item, start: now, end: now, planID: manual.id, loggedMinutes: 10)]
        book.focusLinks = ["focus": DayFocusLink(id: "focus", item: item, start: now,
                                                planID: linked.id, groupID: nil, finished: true)]
        book.active = DayEntry(item: item, start: now, end: now, planID: active.id)
        let before = try! JSONEncoder().encode(book)
        let days = book.pendingReviewDays(now: now)
        precondition(days.map(\.day) == ["2026-12-31", "2026-12-27", "2026-12-18"])
        precondition(days.map(\.count) == [1, 1, 2])
        for day in days {
            precondition(book.pendingReview(on: day.date, now: now).count == day.count)
        }
        // Reading the summary neither assigns a result nor edits history.
        precondition(try! JSONDecoder().decode(DayBook.self, from: before).activityPlans == book.activityPlans)
        precondition(book.history.count == 1 && book.active?.planID == active.id)
        let reviewed = book.reviewing([ReviewChange(plan: today, outcome: .done, minutes: 20)], now: now)!
        precondition(reviewed.pendingReviewDays(now: now).map(\.day) == ["2026-12-27", "2026-12-18"])
        let nextMorning = LocalDay.date("2027-01-01")!.addingTimeInterval(60)
        precondition(reviewed.pendingReviewDays(now: nextMorning).first?.count == 2,
                     "Yesterday's unmarked timed and flexible plans remain available after midnight")
        print("PASS review backlog across dates, linked/active exclusions, explicit results and midnight")
    }

    static func testSuggestions(_ catalog: DayCatalog) {
        let morning = LocalDay.date("2026-12-28")!.addingTimeInterval(9 * 3600)
        var book = DayBook()
        book.setWindow(360, now: morning)
        book.interests = ["art", "rest"]
        book.favorites = ["art5"]
        book.hidden = ["rest3"]
        let planned = ActivityPlan(item: catalog.items.first { $0.id == "rest1" }!, day: LocalDay.string(morning))
        book.activityPlans = [planned]
        let all = book.todayChoices(catalog.items, upTo: 360, now: morning)
        let first = book.suggestions(from: all, minutes: 360, energy: 0, excluding: [])
        precondition(first.first?.id == "art5" && first.count > 3)
        precondition(first.allSatisfy { $0.resource == "none" && $0.energy == 0 && !["rest3", "rest1"].contains($0.id) })
        precondition(Set(first.prefix(3).map(\.category)).count == 3)
        let skipped = Set(first.prefix(3).map(\.id))
        let next = book.suggestions(from: all, minutes: 360, energy: 0, excluding: skipped)
        precondition(!next.isEmpty && skipped.isDisjoint(with: next.map(\.id)))
        precondition(book.energy == 1 && book.activityPlans == [planned] && book.history.isEmpty)
        let later = morning.addingTimeInterval(45 * 60)
        precondition(book.beginTodayChoice(first[0], now: morning))
        book.finish(morning.addingTimeInterval(Double(first[0].minutes * 60)))
        precondition(book.history.last?.planID == nil && book.activityPlans == [planned])
        let fresh = book.suggestions(from: all, minutes: book.remaining(later), energy: 0, excluding: [])
        precondition(!fresh.isEmpty && fresh.first?.id != first[0].id && book.remaining(later) == 315)
        let call = ActivityPlan(item: catalog.items[1], day: planned.day, startMinute: 600)
        precondition(book.savePlan(call))
        let free = DayAgenda(book, date: later, now: later).freeNow
        precondition(free == 15)
        let possible = book.todayChoices(catalog.items, upTo: free, now: later)
        precondition(possible.allSatisfy { $0.minutes <= 15 && $0.id != planned.item.id })
        precondition(DayAgenda(book, date: later, now: later.addingTimeInterval(1)).freeNow == 14)
    }
}
