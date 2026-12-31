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
        let repeatedBase=ActivityPlan(id:"fixture-repeat",item:item,day:tomorrow,startMinute:800)
        let repeatPending=CalendarRecurrence.prepare(base:repeatedBase,expected:nil,cadence:.weekly,count:4,book:baseBook,now:now)!
        let repeated=CalendarRecurrence.apply(repeatPending,book:baseBook,now:now)!
        let syncedRepeat=try DayCloudCodec.snapshot(repeated)
        let repeatRestored=try DayCloudCodec.apply(syncedRepeat,to:DayBook())
        precondition(Set(repeatRestored.scheduledPlans.map(\.id))==Set(repeated.scheduledPlans.map(\.id)))
        precondition(repeatRestored.history.isEmpty && repeatRestored.scheduledPlans.count==5)
        print("PASS repeated Free plans use ordinary interoperable synced rows")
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
        let entryConflict=SyncKey(kind:.entry,id:done.history[0].id)
        let reviewRelated=try DayCloudCodec.completionKeys(for:[entryConflict],local:doneRows,remote:partialRows)
        precondition(reviewRelated.contains(originalKey) && reviewRelated.contains(SyncKey(kind:.entry,id:partial.history[0].id)))
        let link=DayFocusLink(id:"conflicting-link",item:item,start:now,planID:original.id,groupID:nil,finished:true)
        let linkKey=SyncKey(kind:.focusLink,id:link.id)
        var linkedRows=base;linkedRows[linkKey]=SyncRecord(kind:.focusLink,id:link.id,payload:try SyncCodec.encode(link),revision:1)
        let reviewFocus=try DayCloudCodec.completionKeys(for:[linkKey],local:linkedRows,remote:doneRows)
        precondition(reviewFocus.contains(originalKey) && reviewFocus.contains(entryConflict))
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
        try randomizedMerge()
        try historicalDayBoundary(now:now)
        try parentDeletion(now:now)
        try shelfDeletion(now:now)
        print("PASS Account sync model: device additions, in-flight edits, tombstones, review conflicts, active protection, overlapping independent plans and privacy")
    }
    private struct Generator {
        var seed: UInt64 = 0xC4A1_E11E_F00D_2026
        mutating func next(_ upper: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 32) % UInt64(upper))
        }
    }
    static func randomizedMerge() throws {
        let day = "2026-12-30"
        let item = Pastime(id: "merge-test", category: "work", minutes: 25, energy: 1, resource: "none")
        let keys = (0..<16).map { SyncKey(kind: .plan, id: "random-plan-\($0)") }
        // -1 means absent/deleted; all other values are known distinct times.
        // Precompute valid production-codec payloads rather than JSON stubs.
        let payloads = try keys.map { key in try (0..<4).map { variant in
            try SyncCodec.encode(ActivityPlan(id: key.id, item: item, day: day, startMinute: 600 + variant * 30))
        } }
        func records(_ values: [Int], tombstones: Bool, revision: Int) -> [SyncKey:SyncRecord] {
            var rows = [SyncKey:SyncRecord]()
            for i in keys.indices {
                let key = keys[i], variant = values[i]
                if variant >= 0 || tombstones {
                    rows[key] = SyncRecord(kind: key.kind, id: key.id,
                                           payload: variant >= 0 ? payloads[i][variant] : nil, revision: revision)
                }
            }
            return rows
        }
        var random = Generator()
        for _ in 0..<500 {
            let sent = keys.map { _ in random.next(5) - 1 }
            let local = sent.map { old in random.next(3) == 0 ? random.next(5) - 1 : old }
            let remote = sent.map { old in random.next(3) == 0 ? random.next(5) - 1 : old }
            let s = records(sent, tombstones: false, revision: 1)
            let l = records(local, tombstones: false, revision: 1)
            let r = records(remote, tombstones: true, revision: 7)
            let expectedConflicts = Set(keys.indices.filter {
                local[$0] != sent[$0] && remote[$0] != sent[$0] && local[$0] != remote[$0]
            }.map { keys[$0] })
            precondition(SyncMerge.concurrentConflicts(sent:s,current:l,latest:r) == expectedConflicts)
            let desired = local.indices.map { local[$0] == sent[$0] ? remote[$0] : local[$0] }
            let merged = SyncMerge.merge(sent:s,current:l,latest:r)
            let expected = records(desired,tombstones:false,revision:0)
            precondition(merged.keys.count == expected.keys.count)
            for key in keys { precondition(merged[key]?.payload == expected[key]?.payload) }
            let delta = SyncMerge.changes(local:merged,base:r)
            let changed = Set(keys.indices.filter { desired[$0] != remote[$0] }.map { keys[$0] })
            precondition(Set(delta.map(\.key)) == changed && delta.allSatisfy{$0.revision == 7})
            // A retry after acknowledging a server response is idempotent.
            precondition(SyncMerge.merge(sent:merged,current:merged,latest:merged) == merged)
        }
        print("PASS 500 deterministic randomized sync races, tombstones, conflicts and retries")
    }
    static func historicalDayBoundary(now: Date) throws {
        let today = LocalDay.string(now), previous = LocalDay.string(Calendar.current.date(byAdding:.day,value:-1,to:now)!)
        let goal = PersonalGoal(title: "Goal")
        func row(_ day: String, _ amount: Double) throws -> SyncRecord {
            let plan = DailyGoalPlan(day: day, goalID: goal.id, title: goal.title, targetSeconds: 600, seconds: amount)
            return .init(kind: .goalDay, id: day + "." + goal.id, payload: try SyncCodec.encode(plan), revision: 1)
        }
        let old = try SyncCodec.map([row(previous,0),row(today,0)],remote:true)
        let local = try SyncCodec.map([row(previous,60),row(today,60)],remote:false)
        let remote = try SyncCodec.map([row(previous,120),row(today,120)],remote:true)
        let yesterdayKey = SyncKey(kind:.goalDay,id:previous+"."+goal.id)
        let todayKey = SyncKey(kind:.goalDay,id:today+"."+goal.id)
        precondition(SyncMerge.changes(local:local,base:old,now:now).map(\.key)==[yesterdayKey])
        precondition(SyncMerge.concurrentConflicts(sent:old,current:local,latest:remote,now:now)==[yesterdayKey])
        let midnight = Calendar.current.date(byAdding:.day,value:1,to:Calendar.current.startOfDay(for:now))!
        precondition(Set(SyncMerge.changes(local:local,base:old,now:midnight).map(\.key))==[yesterdayKey,todayKey])
        precondition(SyncMerge.concurrentConflicts(sent:old,current:local,latest:remote,now:midnight)==[yesterdayKey,todayKey])
        print("PASS one consistent local day for goal snapshots, including midnight")
    }
    static func parentDeletion(now: Date) throws {
        let task = FocusTask(title:"Parent",plannedDay:LocalDay.string(now))
        let child = Subtask(taskID:task.id,title:"Child")
        let parentRow = SyncRecord(kind:.task,id:task.id,payload:try SyncCodec.encode(task),revision:1)
        let childRow = SyncRecord(kind:.subtask,id:child.id,payload:try SyncCodec.encode(child),revision:1)
        let base = try SyncCodec.map([parentRow,childRow],remote:true)
        var newChild = child; newChild.title="Unsent local edit"
        let local = try SyncCodec.map([parentRow,.init(kind:.subtask,id:child.id,payload:try SyncCodec.encode(newChild),revision:1)],remote:false)
        let remote = try SyncCodec.map([.init(kind:.task,id:task.id,payload:nil,revision:2),
                                        .init(kind:.subtask,id:child.id,payload:nil,revision:2)],remote:true)
        let desired = SyncMerge.merge(sent:base,current:local,latest:remote)
        precondition(desired[parentRow.key] == nil && desired[childRow.key]?.payload == local[childRow.key]?.payload)
        let dependencies = try SyncMerge.dependencyConflicts(base:base,current:local,desired:desired)
        precondition(dependencies == [parentRow.key,childRow.key])
        print("PASS remote parent deletion protects locally edited child from SQLite cascade")
    }
    static func shelfDeletion(now:Date) throws {
        let item=Pastime(id:"custom-shelf",category:"work",minutes:25,energy:1,resource:"none",name:"Shelf item")
        let plan=ActivityPlan(item:item,day:LocalDay.string(now),startMinute:nil)
        let goal=PersonalGoal(title:"Retained goal")
        var book=DayBook(); book.own=[item]; book.activityPlans=[plan]
        book.goalAssignments=[item.id:goal.id]
        book.setHabit(item.id,enabled:true)
        book.toggleHabitCheck(item.id,on:now)
        book.favorites=[item.id];book.hidden=[item.id]
        book.history=[DayEntry(item:item,start:now,end:now,goalID:goal.id,loggedMinutes:12)]
        let before=try revisioned(DayCloudCodec.snapshot(book),revision:1)
        let removed=book.removingCatalogItem(item)!
        let after=try DayCloudCodec.snapshot(removed)
        let changes=SyncMerge.changes(local:after,base:before)
        precondition(Set(changes.map(\.kind)) == [.activity,.habit,.favorite,.hidden] &&
                     changes.allSatisfy{$0.payload==nil})
        let sync=try DayCloudCodec.apply(after,to:book)
        precondition(sync.activityPlans==[plan] && sync.history.count==1 && sync.history[0].goalID==goal.id)
        precondition(sync.habitChecks?[item.id]==[LocalDay.string(now)] && sync.goalAssignments?[item.id]==goal.id)
        print("PASS shelf sync tombstones preserve schedule, history, habit marks and attribution")
    }

    static func revisioned(_ rows:[SyncKey:SyncRecord],revision:Int) throws->[SyncKey:SyncRecord] {
        try SyncCodec.map(rows.values.map{SyncRecord(kind:$0.kind,id:$0.id,payload:$0.payload,revision:revision)},remote:true)
    }
}
