import Foundation
import CryptoKit

/// Bounded, local importer for Google Calendar/iCalendar exports. Unknown rule
/// shapes reject the series with a visible warning instead of guessing its dates.
enum CalendarImport {
    enum Failure: Error { case file, limit, dates, unsupported, stale, access }
    static let maxBytes = 8*1024*1024
    struct Output: Equatable {
        var plans = [ActivityPlan]()
        var warnings = [String]()
        var cancelled = 0
        var repeated = 0
        var outside = 0
        var allDay = 0
        var split = 0
        var rounded = 0
        var zone: String
    }
    struct Preview: Equatable {
        let workspace: UUID
        let parsed: Output
        var additions = [ActivityPlan]()
        var duplicates = 0
        var conflicts = [ActivityPlan]()
    }
    private struct Field:Equatable {
        let value:String
        var zone:String?
        var kind:String?
        var invalid = false
    }
    private typealias Event = [String:[Field]]
    private struct Stamp {
        let date:Date
        let cal:Calendar
        let allDay:Bool
    }
    private static func digest(_ text:String) -> String {
        SHA256.hash(data:Data(text.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func read(_ url:URL) throws -> Data {
        guard url.isFileURL, try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {throw Failure.file}
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount:maxBytes+1),data.count <= maxBytes else {throw Failure.limit}
        return data
    }

    private static func fields(_ data:Data) throws -> [Event] {
        guard data.count <= maxBytes,let text = String(data:data,encoding:.utf8) else {throw Failure.file}
        let raw = text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:"\n ",with:"").replacingOccurrences(of:"\n\t",with:"")
            .trimmingCharacters(in:CharacterSet(charactersIn:"\u{FEFF}\n"))
        guard raw.uppercased().hasPrefix("BEGIN:VCALENDAR\n"),raw.uppercased().hasSuffix("END:VCALENDAR") else {throw Failure.file}
        var stack = [String](), results = [Event](), event = Event()
        for line in raw.split(separator:"\n") {
            guard let colon = line.firstIndex(of:":") else {throw Failure.file}
            let head = line[..<colon].split(separator:";")
            guard let key = head.first?.uppercased() else {throw Failure.file}
            let value = String(line[line.index(after:colon)...])
            if key == "BEGIN" {
                guard stack.count < 8, value.uppercased() != "VEVENT" || stack == ["VCALENDAR"] else {throw Failure.file}
                stack.append(value.uppercased())
            } else if key == "END" {
                guard stack.popLast() == value.uppercased() else {throw Failure.file}
                if value.uppercased() == "VEVENT" {
                    results.append(event); event = [:]
                    guard results.count <= 20000 else {throw Failure.limit}
                }
            } else if stack.last == "VEVENT",
                      ["UID","SUMMARY","STATUS","DTSTART","DTEND","DURATION","RECURRENCE-ID","RRULE","EXDATE","RDATE","EXRULE","SEQUENCE"].contains(key) {
                var field = Field(value:value)
                for part in head.dropFirst() {
                    let pair = part.split(separator:"=",maxSplits:1)
                    guard pair.count == 2 else {throw Failure.file}
                    switch pair[0].uppercased() {
                    case "TZID": field.zone = String(pair[1]).trimmingCharacters(in:CharacterSet(charactersIn:"\""))
                    case "VALUE": field.kind = pair[1].uppercased()
                    case "RANGE","ENCODING": field.invalid = true
                    default: break
                    }
                }
                event[key,default:[]].append(field)
            }
        }
        guard stack.isEmpty else {throw Failure.file}
        return results
    }
    private static func stamp(_ f:Field, _ fallback:Calendar) throws -> Stamp {
        var cal = fallback
        let utc = f.value.hasSuffix("Z")
        let s = utc ? String(f.value.dropLast()) : f.value
        let all = f.kind == "DATE" || (f.kind == nil && s.utf8.count == 8)
        guard !f.invalid, f.kind == nil || f.kind == "DATE" || f.kind == "DATE-TIME",
              !all || !utc, s.utf8.count == (all ? 8:15), s.utf8.allSatisfy({$0 < 128}) else {throw Failure.unsupported}
        if utc { cal.timeZone = TimeZone(secondsFromGMT:0)! }
        else if let id = f.zone, !all {
            guard let zone = TimeZone(identifier:id) else {throw Failure.unsupported}
            cal.timeZone = zone
        }
        let b = Array(s.utf8)
        func num(_ i:Int,_ count:Int = 2) throws -> Int {
            let digits = b[i..<(i+count)]
            guard digits.allSatisfy({(48...57).contains($0)}) else {throw Failure.unsupported}
            return digits.reduce(0){$0*10+Int($1)-48}
        }
        let y = try num(0,4)
        guard (1900...2200).contains(y),all || b[8]==84 else {throw Failure.unsupported}
        let c = try DateComponents(year:y,month:num(4),day:num(6),hour:all ? 0:num(9),minute:all ? 0:num(11),second:all ? 0:num(13))
        guard c.isValidDate(in:cal),let date = cal.date(from:c),
              cal.dateComponents([.year,.month,.day,.hour,.minute,.second],from:date) == c else {throw Failure.unsupported}
        return Stamp(date:date,cal:cal,allDay:all)
    }

    private static func occurrences(_ field:Field?,_ first:Stamp,_ end:Date,_ budget:inout Int) throws -> [Date] {
        guard let field else {return [first.date]}
        var rule = [String:String]()
        for part in field.value.uppercased().split(separator:";") {
            let kv = part.split(separator:"=")
            guard kv.count == 2,rule.updateValue(String(kv[1]),forKey:String(kv[0])) == nil else {throw Failure.unsupported}
        }
        guard let freq = rule["FREQ"],["DAILY","WEEKLY","MONTHLY","YEARLY"].contains(freq),
              Set(rule.keys).isSubset(of:["FREQ","COUNT","UNTIL","INTERVAL","BYDAY","WKST"]),
              rule["UNTIL"] == nil || rule["COUNT"] == nil,
              let every = Int(rule["INTERVAL"] ?? "1"),(1...10000).contains(every),
              let count = Int(rule["COUNT"] ?? "1000000"),count > 0 else {throw Failure.unsupported}
        let cal = first.cal
        let until = try rule["UNTIL"].map {try stamp(Field(value:$0),cal).date} ?? .distantFuture
        let weekdays = ["SU","MO","TU","WE","TH","FR","SA"]
        let days = Set(rule["BYDAY"]?.split(separator:",").map(String.init) ?? [])
        guard days.isSubset(of:weekdays), days.isEmpty || freq == "WEEKLY" || freq == "DAILY",
              let wk = weekdays.firstIndex(of:rule["WKST"] ?? "MO") else {throw Failure.unsupported}
        let origin = cal.component(.weekday,from:first.date)-1
        let initial = cal.dateComponents([.month,.day,.hour,.minute,.second],from:first.date)
        var dates = [Date](), offset = 0
        while dates.count < count {
            try Task.checkCancellation()
            budget -= 1
            guard budget >= 0 else {throw Failure.limit}
            guard let d = cal.date(byAdding:.day,value:offset,to:first.date),d < end,d <= until else {break}
            let c = cal.dateComponents([.month,.day,.hour,.minute,.second,.weekday],from:d)
            let weekday = (c.weekday ?? 1)-1
            let month = cal.dateComponents([.month],from:cal.dateInterval(of:.month,for:first.date)!.start,
                                           to:cal.dateInterval(of:.month,for:d)!.start).month ?? 0
            let matches:Bool
            switch freq {
            case "DAILY": matches = offset%every == 0 && (days.isEmpty || days.contains(weekdays[weekday]))
            case "WEEKLY": matches = ((offset+(origin-wk+7)%7)/7)%every == 0 && (days.isEmpty ? weekday == origin:days.contains(weekdays[weekday]))
            case "MONTHLY": matches = month%every == 0 && c.day == initial.day
            default: matches = month%(12*every) == 0 && c.day == initial.day
            }
            if matches && c.hour == initial.hour && c.minute == initial.minute { dates.append(d) }
            offset += 1
        }
        return dates
    }

    private static func title(_ event:Event) -> String {
        let text = event["SUMMARY"]?.first?.value ?? ""
        return String(text.replacingOccurrences(of:"\\,",with:",").replacingOccurrences(of:"\\;",with:";")
            .replacingOccurrences(of:"\\n",with:" ").replacingOccurrences(of:"\\\\",with:"\\").prefix(240))
    }

    static func parse(_ data:Data,from:Date,through:Date,zone:TimeZone = .current) throws -> Output {
        var local = Calendar(identifier:.gregorian)
        local.timeZone = zone
        let lower = local.startOfDay(for:from)
        guard let upper = local.date(byAdding:.day,value:1,to:local.startOfDay(for:through)),upper > lower,
              (local.dateComponents([.day],from:lower,to:upper).day ?? 999) <= 366 else {throw Failure.dates}
        var result = Output(zone:zone.identifier)
        let groups = Dictionary(grouping:try fields(data)) { $0["UID"]?.first?.value ?? "" }
        var budget = 300000
        for uid in groups.keys.sorted() {
            try Task.checkCancellation()
            let group = groups[uid]!
            guard !uid.isEmpty,uid.utf8.count <= 1024 else {result.warnings += group.map(title);continue}
            var rows = [ActivityPlan]()
            var overrides = [Date:Event](), master:Event?
            var skipped = 0, outside = 0, allCount = 0, split = 0, rounded = 0
            do {
                for event in group {
                    guard event["EXRULE"] == nil, event["DURATION"] == nil,
                          event.allSatisfy({ $0.key == "EXDATE" || $0.key == "RDATE" || $0.value.count == 1 }),
                          !event.values.joined().contains(where:{$0.invalid}) else {throw Failure.unsupported}
                    if let id = event["RECURRENCE-ID"]?.first {
                        let key = try stamp(id,local).date
                        if let prior = overrides[key] {
                            guard prior == event else {throw Failure.unsupported}
                            result.repeated += 1
                        } else {overrides[key] = event}
                    } else if let prior = master {
                        guard prior == event else {throw Failure.unsupported}
                        result.repeated += 1
                    } else {master = event}
                }
                func append(_ event:Event,occurrence:Date?,original:Date?) throws {
                    if event["STATUS"]?.first?.value.uppercased() == "CANCELLED" {skipped += 1;return}
                    guard let raw = event["DTSTART"]?.first else {throw Failure.unsupported}
                    let stamp0 = try stamp(raw,local),start = occurrence ?? stamp0.date
                    let end:Date
                    if let rawEnd = event["DTEND"]?.first {
                        let stop = try stamp(rawEnd,local)
                        guard stop.allDay == stamp0.allDay else {throw Failure.unsupported}
                        if stamp0.allDay {
                            let days = local.dateComponents([.day],from:stamp0.date,to:stop.date).day ?? 0
                            guard let d = local.date(byAdding:.day,value:days,to:start) else {throw Failure.unsupported}
                            end = d
                        } else {end = start.addingTimeInterval(stop.date.timeIntervalSince(stamp0.date))}
                    } else if stamp0.allDay {end = local.date(byAdding:.day,value:1,to:start)!}
                    else {throw Failure.unsupported}
                    guard start < end else {throw Failure.unsupported}
                    guard start < upper && end > lower else {outside += 1;return}
                    let name = title(event)
                    guard !name.isEmpty,(event["SUMMARY"]?.first?.value.count ?? 0) <= 240 else {throw Failure.unsupported}
                    let identity = uid + "|" + (original.map{stamp0.allDay ? LocalDay.string($0,timeZone:zone) : String(Int($0.timeIntervalSince1970))} ?? "single")
                    var cursor = local.startOfDay(for:start)
                    let base = cursor
                    if stamp0.allDay {allCount += 1}
                    if cursor < lower {cursor = lower}
                    var parts = 0
                    while cursor < min(upper,end) {
                        guard let next = local.date(byAdding:.day,value:1,to:cursor),next > cursor else {throw Failure.unsupported}
                        let day = LocalDay.string(cursor,timeZone:zone)
                        let first = max(cursor,start), last = min(next,end)
                        func minute(_ d:Date) -> Int {local.component(.hour,from:d)*60+local.component(.minute,from:d)}
                        let a = minute(first),b = last == next ? 1440:minute(last)+(local.component(.second,from:last)>0 ? 1:0)
                        guard b > a else {throw Failure.unsupported}
                        if local.component(.second,from:first) != 0 || local.component(.second,from:last) != 0 {rounded += 1}
                        let index = local.dateComponents([.day],from:base,to:cursor).day ?? 0
                        let item = Pastime(id:"icsitem-"+digest(uid),category:"other",minutes:b-a,energy:1,resource:"none",name:name)
                        rows.append(ActivityPlan(id:"ics-"+digest(identity+"|"+String(index)),item:item,day:day,startMinute:stamp0.allDay ? nil:a))
                        guard result.plans.count + rows.count <= 2000 else {throw Failure.limit}
                        cursor = next
                        parts += 1
                    }
                    if parts > 1 || start < lower || end > upper {split += 1}
                }
                if let event = master {
                    if event["STATUS"]?.first?.value.uppercased() == "CANCELLED" {skipped += 1; overrides.removeAll()}
                    else {
                        guard let raw = event["DTSTART"]?.first else {throw Failure.unsupported}
                        let origin = try stamp(raw,local)
                        func extras(_ key:String) throws -> Set<Date> {
                            var values = Set<Date>()
                            for field in event[key] ?? [] {
                                for v in field.value.split(separator:",") {
                                    let d = try stamp(Field(value:String(v),zone:field.zone,kind:field.kind),origin.cal)
                                    guard d.allDay == origin.allDay else {throw Failure.unsupported}
                                    values.insert(d.date)
                                }
                            }
                            return values
                        }
                        let excluded = try extras("EXDATE")
                        let isSeries = event["RRULE"] != nil || event["RDATE"] != nil || !overrides.isEmpty
                        let dates = try occurrences(event["RRULE"]?.first,origin,upper,&budget)
                        let set = try Set(dates).union(extras("RDATE")).union([origin.date])
                        for d in set.sorted() where overrides[d] == nil {
                            if excluded.contains(d) {skipped += 1;continue}
                            try append(event,occurrence:d,original:isSeries ? d:nil)
                        }
                    }
                }
                for (id,event) in overrides.sorted(by:{$0.key<$1.key}) {try append(event,occurrence:nil,original:id)}
                result.plans += rows
                result.cancelled += skipped
                result.outside += outside
                result.split += split
                result.rounded += rounded
                result.allDay += allCount
            } catch Failure.unsupported {result.warnings.append(title(master ?? group[0]))}
        }
        result.plans.sort { ($0.day,$0.startMinute ?? -1,$0.id) < ($1.day,$1.startMinute ?? -1,$1.id) }
        return result
    }
}

extension CalendarImport {
    static func preview(_ parsed:Output, book:DayBook, workspace:UUID) -> Preview {
        var result = Preview(workspace:workspace,parsed:parsed)
        var ids = Set((book.activityPlans ?? []).map(\.id))
        ids.formUnion(book.history.compactMap(\.planID))
        ids.formUnion(book.focusLinks?.values.compactMap(\.planID) ?? [])
        var days = Dictionary(grouping:book.activityPlans ?? [],by:\.day)
        for plan in parsed.plans {
            if ids.contains(plan.id) { result.duplicates += 1;continue }
            if let start = plan.startMinute,days[plan.day]?.contains(where:{ other in
                guard let minute = other.startMinute else {return false}
                return start < minute+other.item.minutes && minute < start+plan.item.minutes
            }) == true {
                result.conflicts.append(plan)
                continue
            }
            result.additions.append(plan)
            ids.insert(plan.id)
            days[plan.day,default:[]].append(plan)
        }
        return result
    }
}

#if !ICS_MODEL_TEST
@MainActor extension AppState {
    var calendarImportAccount:String? {
        guard accountSyncEnabled, storageReady,!account.busy,!dayError,account.isCloud,
              accountSyncStatus != .localFailure,accountSyncStatus != .conflict,
              let id = account.session?.account.id.lowercased(),
              profileSnapshot?.scope.accountID == id else {return nil}
        return id
    }
    func applyCalendarImport(_ preview:CalendarImport.Preview,accountID:String) throws {
        guard calendarImportAccount == accountID, !hasOpenInterval,day.active == nil,
              preview.workspace == proWorkspaceGeneration, !preview.additions.isEmpty,
              preview.parsed.zone == TimeZone.current.identifier,
              CalendarImport.preview(preview.parsed,book:day,workspace:proWorkspaceGeneration) == preview
        else {throw CalendarImport.Failure.stale}
        var next = day
        next.activityPlans = (next.activityPlans ?? []) + preview.additions
        let records = try DayCloudCodec.snapshot(next)
        guard records.values.reduce(0,{ $0 + ($1.payload?.utf8.count ?? 0) + 256 }) < SyncCodec.maxExchangeBytes,
              commitCalendarEdit(next,workspace:preview.workspace) else {throw CalendarImport.Failure.limit}
    }
}
#endif
