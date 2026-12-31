import Foundation
@main struct CalendarImportModelTests {
    static func main() throws {
        let zone=TimeZone(identifier:"America/New_York")!
        let start=LocalDay.date("2026-03-01",timeZone:zone)!
        let end=LocalDay.date("2026-03-31",timeZone:zone)!
        func parse(_ body:String, zone:TimeZone = TimeZone(identifier:"America/New_York")!) throws -> CalendarImport.Output {
            let text="BEGIN:VCALENDAR\nVERSION:2.0\n"+body+"\nEND:VCALENDAR"
            return try CalendarImport.parse(Data(text.replacingOccurrences(of:"\n",with:"\r\n").utf8),from:start,through:end,zone:zone)
        }
        let repeating="""
        BEGIN:VEVENT
        UID:a@fixture.invalid
        SUMMARY:Заня
         тие
        DTSTART;TZID=America/New_York:20260301T090000
        DTEND;TZID=America/New_York:20260301T100000
        RRULE:FREQ=WEEKLY;BYDAY=SU;COUNT=5
        EXDATE;TZID=America/New_York:20260315T090000
        END:VEVENT
        BEGIN:VEVENT
        UID:a@fixture.invalid
        SUMMARY:Перенос
        RECURRENCE-ID;TZID=America/New_York:20260322T090000
        DTSTART;TZID=America/New_York:20260323T110000
        DTEND;TZID=America/New_York:20260323T113000
        END:VEVENT
        BEGIN:VEVENT
        UID:a@fixture.invalid
        RECURRENCE-ID;TZID=America/New_York:20260329T090000
        STATUS:CANCELLED
        END:VEVENT
        """
        let data=try parse(repeating)
        precondition(data.plans.map(\.day)==["2026-03-01","2026-03-08","2026-03-23"])
        precondition(data.plans.map(\.startMinute)==[540,540,660] && data.cancelled==2)
        precondition(data.plans[0].item.name=="Занятие" && data.plans[2].item.minutes==30)
        let utc = try parse(repeating,zone:TimeZone(secondsFromGMT:0)!)
        precondition(utc.plans.map(\.id) == data.plans.map(\.id))
        precondition(utc.plans.map(\.startMinute) == [840,780,900])
        let daily = """
        BEGIN:VEVENT
        UID:whole-repeat
        SUMMARY:Holiday
        DTSTART;VALUE=DATE:20260307
        RRULE:FREQ=DAILY;COUNT=3
        END:VEVENT
        """
        let nyDaily = try parse(daily)
        let utcDaily = try parse(daily,zone:TimeZone(secondsFromGMT:0)!)
        precondition(nyDaily.plans.count == 3 && nyDaily.plans == utcDaily.plans)
        let timed = try parse("""
        BEGIN:VEVENT
        UID:midnight
        SUMMARY:Night shift
        DTSTART:20260310T000000
        DTEND:20260311T000000
        END:VEVENT
        """)
        precondition(timed.plans.count == 1 && timed.plans[0].startMinute == 0)
        precondition(!timed.plans[0].isCalendarMarker && timed.plans[0].item.minutes == 1440)
        precondition(nyDaily.plans.allSatisfy(\.isCalendarMarker))
        var mixed = DayBook()
        mixed.activityPlans = nyDaily.plans + timed.plans
        precondition(mixed.scheduledPlans == timed.plans)
        precondition(CalendarImport.preview(nyDaily,book:mixed,workspace:UUID()).duplicates == 3)
        let duplicate=try parse(repeating+"\n"+repeating)
        precondition(duplicate.plans==data.plans && duplicate.repeated==3)
        let other=try parse("""
        BEGIN:VEVENT
        UID:overnight
        SUMMARY:Late
        DTSTART:20260313T033000Z
        DTEND:20260313T041500Z
        END:VEVENT
        BEGIN:VEVENT
        UID:whole
        SUMMARY:Holiday
        DTSTART;VALUE=DATE:20260307
        DTEND;VALUE=DATE:20260310
        END:VEVENT
        BEGIN:VEVENT
        UID:error
        SUMMARY:Missing timezone
        DTSTART;TZID=Test/Bad:20260312T100000
        DTEND:20260312T110000
        END:VEVENT
        BEGIN:VEVENT
        UID:hour
        SUMMARY:Unsupported
        DTSTART:20260312T130000
        DTEND:20260312T140000
        RRULE:FREQ=HOURLY
        END:VEVENT
        """)
        precondition(other.warnings.count==2 && other.plans.count==5 && other.allDay==1 && other.split==2)
        precondition(other.plans.map(\.startMinute)==[nil,nil,nil,1410,0])
        precondition(other.plans.map(\.item.minutes)==[1440,1440,1440,30,15])
        let preview=CalendarImport.preview(data,book:DayBook(),workspace:UUID())
        var book=DayBook()
        book.activityPlans=preview.additions
        precondition(CalendarImport.preview(data,book:book,workspace:UUID()).duplicates==3)
        book.activityPlans![0].id="other"
        book.activityPlans![0].completedAt=start
        precondition(CalendarImport.preview(data,book:book,workspace:UUID()).conflicts.count==1)
        precondition((try? parse("BEGIN:VEVENT")) == nil)
        print("PASS UID, recurrence, timezone/DST, EXDATE, moved and cancelled occurrences, duplicate UID, historical conflicts, all-day, midnight, warnings")
    }
}
