import Foundation

@main
struct DayBookTests {
    static func main() throws {
        let catalog = try JSONDecoder().decode(DayCatalog.self, from: Data(contentsOf: URL(fileURLWithPath: "pwa/day.json")))
        try testImport(catalog)
        testSuggestions(catalog)
        testUnmarkedCapacity()
        testLaunchSafety()
        testInteractiveEditSnapshots()
        testSafeLocalValues()
        print("PASS: plan preview, validation, conflicts, round trip, free time, low-energy suggestions, unmarked capacity, and stale calendar edits")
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
