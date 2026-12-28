import Foundation

@main
struct DayBookTests {
    static func main() throws {
        let catalog = try JSONDecoder().decode(DayCatalog.self, from: Data(contentsOf: URL(fileURLWithPath: "pwa/day.json")))
        try testImport(catalog)
        testSuggestions(catalog)
        print("PASS: plan preview, validation, conflicts, round trip, free time and low-energy suggestions")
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
            ActivityPlan(item: custom, day: today, startMinute: book.dayEndMinutes - 24),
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
