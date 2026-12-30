import Foundation

/// Same production validation, merge, and day codec, without authentication,
/// network calls or live account records. Simulate independent devices.
@main struct AccountSyncModelTests {
    static func main() throws {
        let cal=Calendar.current
        let now=cal.date(bySettingHour:20,minute:0,second:0,of:Date())!
        let day=LocalDay.string(now)
        let tomorrow=LocalDay.string(cal.date(byAdding:.day,value:1,to:now)!)
        let item=Pastime(id:"calendar-fixture",category:"work",minutes:30,energy:1,resource:"none",name:"Study",detail:nil)
        let original=ActivityPlan(item:item,day:day,startMinute:600)
        var baseBook=DayBook();baseBook.own=[item];baseBook.activityPlans=[original]
        let base=try revisioned(DayCloudCodec.snapshot(baseBook),revision:1)
        var a=baseBook,b=baseBook
        var moved=original;moved.startMinute=720
        a.activityPlans=[moved]
        let independent=ActivityPlan(item:item,day:tomorrow,startMinute:720)
        b.activityPlans?.append(independent)
        let localA=try DayCloudCodec.snapshot(a),localB=try DayCloudCodec.snapshot(b)
        let changesA=SyncMerge.changes(local:localA,base:base),changesB=SyncMerge.changes(local:localB,base:base)
        precondition(changesA.count==1 && changesA[0].id==original.id && changesA[0].revision==1)
        precondition(changesB.count==1 && changesB[0].id==independent.id && changesB[0].revision==0)
        var server=base
        for change in changesA+changesB {server[change.key]=SyncRecord(kind:change.kind,id:change.id,payload:change.payload,revision:change.revision+1)}
        // B made a local addition after request; acknowledge the remote move
        // without replacing that additional local work.
        var bDuring=localB
        let later=ActivityPlan(item:item,day:tomorrow,startMinute:780)
        let laterKey=SyncKey(kind:.plan,id:later.id)
        bDuring[laterKey]=SyncRecord(kind:.plan,id:later.id,payload:try SyncCodec.encode(later),revision:0)
        precondition(SyncMerge.concurrentConflicts(sent:localB,current:bDuring,latest:server).isEmpty)
        let merged=SyncMerge.merge(sent:localB,current:bDuring,latest:server)
        let restored=try DayCloudCodec.apply(merged,to:b)
        precondition(Set(restored.activityPlans!.map(\.id))==Set([original.id,independent.id,later.id]))
        precondition(restored.activityPlans!.first{$0.id==original.id}==moved)
        precondition(SyncMerge.changes(local:merged,base:server).map(\.id)==[later.id])
        var tombstones=server
        let originalKey=SyncKey(kind:.plan,id:original.id)
        tombstones[originalKey]=SyncRecord(kind:.plan,id:original.id,payload:nil,revision:3)
        let deleted=SyncMerge.merge(sent:server,current:server,latest:tombstones)
        precondition(deleted[originalKey]==nil)
        var during=server;var changed=moved;changed.startMinute=800
        during[originalKey]=SyncRecord(kind:.plan,id:original.id,payload:try SyncCodec.encode(changed),revision:2)
        precondition(SyncMerge.concurrentConflicts(sent:server,current:during,latest:tombstones)==[originalKey])
        precondition(SyncMerge.merge(sent:server,current:during,latest:tombstones)[originalKey]==during[originalKey])
        // Same missed plan explicitly reviewed differently on each device.
        let done=baseBook.reviewing([ReviewChange(plan:original,outcome:.done,minutes:25)],now:now)!
        let partial=baseBook.reviewing([ReviewChange(plan:original,outcome:.partial,minutes:10)],now:now)!
        let doneRows=try DayCloudCodec.snapshot(done),partialRows=try DayCloudCodec.snapshot(partial)
        let conflictKeys=try DayCloudCodec.completionKeys(for:[originalKey],local:doneRows,remote:partialRows)
        precondition(conflictKeys.contains(originalKey) && conflictKeys.contains(SyncKey(kind:.entry,id:done.history[0].id)))
        var invalid=done;invalid.history=[]
        precondition((try? DayCloudCodec.snapshot(invalid))==nil)
        var running=baseBook;running.active=DayEntry(item:item,start:now,end:now.addingTimeInterval(60))
        precondition((try? DayCloudCodec.apply(server,to:running))==nil)
        // Independent plans may honestly overlap after sync; preserve both,
        // show both lanes, and never silently delete data to fix the overlap.
        let overlap=ActivityPlan(item:item,day:tomorrow,startMinute:735)
        var overlapRows=server;overlapRows[SyncKey(kind:.plan,id:overlap.id)]=SyncRecord(kind:.plan,id:overlap.id,payload:try SyncCodec.encode(overlap),revision:1)
        let conflictCalendar=try DayCloudCodec.apply(overlapRows,to:baseBook)
        let placed=PlannerCalendarGeometry.placements(conflictCalendar.activityPlans!.filter{$0.day==tomorrow})
        precondition(placed.count==2 && placed.allSatisfy{$0.lanes==2})
        precondition((try? DayCloudCodec.union(a,b))==nil,"Guest import must not overwrite identical IDs with different values")
        // Passive/live data never enter the codec snapshot.
        let snapshot=try DayCloudCodec.snapshot(running)
        precondition(snapshot==base.mapValues{SyncRecord(kind:$0.kind,id:$0.id,payload:$0.payload,revision:0)})
        let workspace=UUID(),stamp=WorkspaceEditStamp(workspace:workspace,original:original)
        precondition(stamp.matches(workspace:workspace,records:[original]))
        precondition(!stamp.matches(workspace:UUID(),records:[original]))
        precondition(!stamp.matches(workspace:workspace,records:[moved]))
        precondition(!stamp.matches(workspace:workspace,records:[]))
        let creation=WorkspaceEditStamp<ActivityPlan>(workspace:workspace,original:nil)
        precondition(creation.matches(workspace:workspace,records:[]) && !creation.matches(workspace:workspace,records:[original]))
        let payload=try DayWorkspacePayload(book:restored,base:server,scope:"fixture-account")
        let encoded=try JSONDecoder().decode(DayCloudEnvelope.self,from:payload.envelope!)
        precondition(encoded.scope=="fixture-account" && encoded.day.activityPlans?.count==3)
        precondition(try! SyncCodec.map(encoded.base,remote:true)==server)
        var corrupt=restored;corrupt.endHour=Int.max
        precondition((try? DayWorkspacePayload(book:corrupt,base:server,scope:"fixture"))==nil)
        let legacy=try DayWorkspacePayload(book:restored,base:[:],scope:nil)
        precondition(legacy.envelope==nil)
        // An oversized account payload must be rejected before the caller can
        // advance a different database checkpoint. Use fixture-only text.
        var oversized=restored
        let blob=String(repeating:"a",count:100_000)
        oversized.own=(0..<161).map{index in Pastime(id:"large-\(index)",category:"work",minutes:1,energy:1,resource:"none",name:"Fixture",detail:blob)}
        precondition((try? DayWorkspacePayload(book:oversized,base:server,scope:"fixture"))==nil)
        print("PASS Account sync model: device additions, in-flight edits, tombstones, review conflicts, active protection, overlapping independent plans and privacy")
    }
    static func revisioned(_ rows:[SyncKey:SyncRecord],revision:Int) throws->[SyncKey:SyncRecord] {
        try SyncCodec.map(rows.values.map{SyncRecord(kind:$0.kind,id:$0.id,payload:$0.payload,revision:revision)},remote:true)
    }
}
