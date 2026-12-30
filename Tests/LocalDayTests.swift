import Foundation

@main struct LocalDayTests {
    static func main() {
        let zones=["UTC","Europe/Moscow","America/New_York","Asia/Yerevan","Pacific/Apia","Pacific/Kiritimati","Asia/Kathmandu","America/Los_Angeles","Australia/Lord_Howe","Europe/Paris"].map{ TimeZone(identifier:$0)! } + [TimeZone(secondsFromGMT:1234)!,TimeZone(secondsFromGMT:1255)!]
        let dates=["2026-03-08T06:59:59Z","2026-03-08T07:00:00Z","2026-11-01T05:30:00Z","2026-11-01T06:30:00Z","2026-12-31T23:59:59Z","2027-01-01T00:00:00Z","2000-02-29T12:00:00Z","2011-12-30T10:00:00Z","2026-12-31T23:39:10Z"].map{ ISO8601DateFormatter().date(from:$0)! }
        let expected=zones.map {zone -> [(String,Date?)] in
            let f=DateFormatter();f.calendar=Calendar(identifier:.gregorian);f.locale=Locale(identifier:"en_US_POSIX");f.timeZone=zone;f.dateFormat="yyyy-MM-dd"
            return dates.map{let key=f.string(from:$0);return (key,f.date(from:key))}
        }
        DispatchQueue.concurrentPerform(iterations:24) {iteration in
            for i in zones.indices {
                let zi=(i+iteration)%zones.count
                for di in dates.indices {
                    let key=LocalDay.string(dates[di],timeZone:zones[zi])
                    precondition(key==expected[zi][di].0)
                    precondition(LocalDay.date(key,timeZone:zones[zi])==expected[zi][di].1)
                }
            }
        }
        precondition(LocalDay.date("not-a-day",timeZone:zones[0])==nil)
        precondition(LocalDay.string(dates[4],timeZone:zones[0])=="2026-12-31")
        print("PASS LocalDay: exact POSIX keys, DST, leap day, timezone changes, bounded multi-thread cache")
    }
}
