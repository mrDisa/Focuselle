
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
