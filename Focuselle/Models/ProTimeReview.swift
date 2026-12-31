
import Foundation

/// Local opt-in foreground-app intervals. No window titles, URLs or document contents.
/// The raw source is not part of the account sync protocol.
struct ProUsageSpan: Equatable {
    let bundleID:String
    let start:Date
    let end:Date
    var duration:Double {end.timeIntervalSince(start)}
    var valid:Bool {
        !bundleID.isEmpty && bundleID.utf8.count<=255 &&
        start.timeIntervalSince1970.isFinite && end.timeIntervalSince1970.isFinite &&
        duration>0 && duration<=86400*2
    }
}

struct ProTimeReview: Equatable {
    struct Group: Equatable,Identifiable {
        let id:String
        let spans:[FocusSpan]
        let suggestedGoalID:String?
        var seconds:Double {spans.reduce(0){$0+$1.end.timeIntervalSince($1.start)}}
    }
    let day:Date
    let capturedSeconds:Double
    let accountedSeconds:Double
    let groups:[Group]
    let hasUntimedRecords:Bool
    let timeline:[ProUsageSpan]

    var unassignedSeconds:Double {groups.reduce(0){$0+$1.seconds}}

    static func make(day:Date,now:Date,usage:[ProUsageSpan],book:DayBook,
                     sessions:[FocusSession],automatic:[GoalActivitySegment],goals:[PersonalGoal],
                     excluded:Set<String>=[],calendar:Calendar = .current)->Self {
        let start=calendar.startOfDay(for:day)
        let end=min(calendar.date(byAdding:.day,value:1,to:start) ?? start,now)
        guard start<end else{return .init(day:start,capturedSeconds:0,accountedSeconds:0,groups:[],hasUntimedRecords:false,timeline:[])}
        // Do not guess missing samples. Resolve overlapping source intervals
        // conservatively once, independent of application or goal.
        var timeline=[ProUsageSpan](),cursor=start
        for row in usage.filter({$0.valid && !excluded.contains($0.bundleID)}).sorted(by:{
            $0.start==$1.start ? $0.bundleID<$1.bundleID:$0.start<$1.start
        }) {
            let from=max(start,cursor,row.start),to=min(end,row.end)
            guard to>from else{continue}
            timeline.append(.init(bundleID:row.bundleID,start:from,end:to));cursor=to
        }
        let actual=book.history.filter{$0.loggedMinutes==nil}.map{FocusSpan(start:$0.start,end:$0.end)}
        let live=book.active.map{[FocusSpan(start:$0.start,end:min(now,$0.end))]} ?? []
        let recorded=sessions.flatMap{$0.focusSpans ?? []}+actual+live+automatic.map{FocusSpan(start:$0.start,end:$0.end)}
        let cuts=recorded.filter{$0.end>$0.start && $0.end>start && $0.start<end}
        let missing=book.history.contains{ $0.loggedMinutes != nil && calendar.isDate($0.start,inSameDayAs:day) } ||
            sessions.contains{ $0.localDay==LocalDay.string(day,timeZone:calendar.timeZone) && ($0.isManual || $0.focusSpans==nil || ($0.legacyFocusSeconds ?? 0)>0) }
        let grouped=Dictionary(grouping:timeline,by:\.bundleID)
        let all=grouped.map{ id,rows -> Group in
            let raw=rows.map{FocusSpan(start:$0.start,end:$0.end)}
            let remaining=FocusSpan.subtract(raw,excluding:cuts)
            let owner=goals.first{$0.applicationIDs.contains(id)}?.id
            return .init(id:id,spans:remaining,suggestedGoalID:owner)
        }
        let captured=timeline.reduce(0){$0+$1.duration}
        let unassigned=all.reduce(0){$0+$1.seconds}
        let groups=all.filter{$0.seconds>=60}.sorted{$0.seconds == $1.seconds ? $0.id<$1.id : $0.seconds>$1.seconds}
        return .init(day:start,capturedSeconds:captured,accountedSeconds:max(0,captured-unassigned),
                     groups:groups,hasUntimedRecords:missing,timeline:timeline)
    }
}

/// Exact intersections of opted-in foreground samples and completed focus
/// intervals. A category is only a user's explicit label, not a judgement.
struct ProAttentionInsight: Equatable {
    struct Row:Equatable,Identifiable {
        let id:String
        let seconds:Double
    }
    let focusSeconds:Double
    let observedSeconds:Double
    let rows:[Row]
    var distractingSeconds:Double {rows.reduce(0){$0+$1.seconds}}
    static func make(range:DateInterval,usage:[ProUsageSpan],sessions:[FocusSession],
                     categories:[String:ActivityCategory],excluded:Set<String> = [])->Self {
        let focus=sessions.filter{!$0.isManual}.flatMap{$0.focusSpans ?? []}
        var spans=[FocusSpan]()
        for row in focus.sorted(by:{$0.start<$1.start}) {
            let from=max(range.start,row.start), to=min(range.end,row.end)
            guard to>from else{continue}
            if let last=spans.last,last.end>=from {
                spans[spans.count-1].end=max(last.end,to)
            } else { spans.append(.init(start:from,end:to)) }
        }
        let total=spans.reduce(0){$0+$1.end.timeIntervalSince($1.start)}
        let samples=foreground(usage,excluded:excluded)
        var cursor=0, observed=0.0, amounts=[String:Double]()
        for span in spans {
            intersect(span,samples:samples,cursor:&cursor){id,seconds in
                observed += seconds
                if categories[id] == .distracting { amounts[id,default:0]+=seconds }
            }
        }
        return .init(focusSeconds:total,observedSeconds:observed,
                     rows:amounts.map{.init(id:$0.key,seconds:$0.value)}.sorted{$0.seconds==$1.seconds ? $0.id<$1.id:$0.seconds>$1.seconds})
    }

    /// Produce disjoint samples once. Conflicting foreground identities are
    /// unknown. Neither an excluded app nor a gap counts as observation.
    static func foreground(_ usage:[ProUsageSpan],excluded:Set<String>)->[ProUsageSpan] {
        var events:[Date:[(String,Int)]]=[:]
        for row in usage where row.valid && !excluded.contains(row.bundleID) && !ActivityLedger.ignoredAppIDs.contains(row.bundleID) {
            events[row.start,default:[]].append((row.bundleID,1))
            events[row.end,default:[]].append((row.bundleID,-1))
        }
        var active=[String:Int](),previous:Date?,result=[ProUsageSpan]()
        for instant in events.keys.sorted() {
            if let previous,instant>previous,active.count==1,let id=active.keys.first {
                result.append(.init(bundleID:id,start:previous,end:instant))
            }
            for (id,delta) in events[instant] ?? [] {
                let count=(active[id] ?? 0)+delta
                if count>0 {active[id]=count} else {active.removeValue(forKey:id)}
            }
            previous=instant
        }
        return result
    }

    /// Both streams are sorted and disjoint. Retain a sample spanning a break.
    static func intersect(_ span:FocusSpan,samples:[ProUsageSpan],cursor:inout Int,visit:(String,Double)->Void) {
        while cursor<samples.count {
            let row=samples[cursor]
            if row.start>=span.end {break}
            let seconds=min(row.end,span.end).timeIntervalSince(max(row.start,span.start))
            if seconds>0 {visit(row.bundleID,seconds)}
            if row.end>span.end {break}
            cursor+=1
        }
    }
}

/// Only the intersection of precise, unambiguous activity spans and local
/// observations. No application names or identifiers enter the export model.
struct ProWeekObservations:Equatable {
    struct Summary:Equatable {
        var observed=0.0
        var apps=[String:Double]()
        var marked:Double {apps.values.reduce(0,+)}
        var ranked:[String] {
            apps.keys.sorted { a,b in
                let x=apps[a,default:0],y=apps[b,default:0]
                return x==y ? a<b:x>y
            }
        }
        mutating func add(_ id:String,_ seconds:Double,_ distracting:Bool) {
            observed+=seconds
            if distracting {apps[id,default:0]+=seconds}
        }
    }
    private(set) var total=Summary()
    private(set) var days=[String:Summary]()
    private(set) var activities=[String:Summary]()
    private(set) var cells=[ProWeekDetail.Key:Summary]()
    private(set) var plans=[String:Summary]()

    init(intervals:[ProWeekDetail.Slice],usage:[ProUsageSpan],categories:[String:ActivityCategory],excluded:Set<String>) {
        let samples=ProAttentionInsight.foreground(usage,excluded:excluded)
        var cursor=0
        for slice in intervals {
            ProAttentionInsight.intersect(slice.span,samples:samples,cursor:&cursor) { id,seconds in
                let marked=categories[id] == .distracting
                total.add(id,seconds,marked)
                days[slice.key.day,default:Summary()].add(id,seconds,marked)
                activities[slice.key.activity,default:Summary()].add(id,seconds,marked)
                cells[slice.key,default:Summary()].add(id,seconds,marked)
                if let plan=slice.planID {plans[plan,default:Summary()].add(id,seconds,marked)}
            }
        }
    }
}
