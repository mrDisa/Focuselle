#!/usr/bin/env python3
"""Build a local-only Pro demonstration using the application's real mock-tested flows.
This script never changes production entitlements, payment flags, or the user's account.
The generated entry and test transports are compiled into a separate review bundle only.
"""
import argparse
from datetime import date, timedelta
import importlib.util
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import uuid

repo = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("isolated_review", repo/"scripts/build-isolated-review.py")
isolated = importlib.util.module_from_spec(spec)
spec.loader.exec_module(isolated)

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--tier", choices=("free","pro"), default="pro")
parser.add_argument("--daily-hotkey", action="store_true", help="Opt in to the global quick-capture key for this isolated demo only.")
parser.add_argument("--screen", choices=("protection","weekly","today","menu","day-review","past-menu"), default="protection")
args = parser.parse_args()
tier = args.tier
review_version = plistlib.loads((repo/"Focuselle/Info.plist").read_bytes())["CFBundleShortVersionString"]
app_name = f"Focuselle {review_version} Daily Review" if args.daily_hotkey and args.screen == "today" else "Focuselle "+tier.capitalize()+" Review"
root = repo/".build"/(tier+"-review-"+uuid.uuid4().hex)
root.mkdir(parents=True)
data = root/"data"
data.mkdir()
# Synthetic aggregate usage is independent of the exact opt-in interval fixture.
# No machine history, running application details or real account data are read.
fake_days={}
for offset in range(14):
    if offset in (3,10):
        continue
    fake_days[(date.today()-timedelta(days=offset)).isoformat()]={
        "applications":{"com.Adobe.PremierePro":5700+offset*60,"com.google.Chrome":1500+offset*45,
                        "com.microsoft.VSCode":2700+offset*30,"com.apple.Safari":1200},
        "idle":900,"unknown":120,"switches":12+offset}
(data/"activity-summary.json").write_text(json.dumps({"version":4,"days":fake_days,"excluded":[],
    "categories":{"com.Adobe.PremierePro":"helpful","com.google.Chrome":"distracting",
                  "com.microsoft.VSCode":"helpful","com.apple.Safari":"neutral"}}))

identity = "dev.focuselle.review."+tier+"."+uuid.uuid4().hex
suite = identity+".data"
app = root/(app_name+".app")
shutil.copytree(repo/".build/Focuselle.app", app, symlinks=True)
info_path = app/"Contents/Info.plist"
info = isolated.isolated_info(plistlib.loads(info_path.read_bytes()), identity)
info.update(CFBundleName=app_name, CFBundleDisplayName=app_name)
info_path.write_bytes(plistlib.dumps(info))
source = isolated.isolated_entry_source((repo/"Focuselle/App/FocuselleApp.swift").read_text(), suite, data)
if args.daily_hotkey:
    # Deliberately opt in only for this generated mock demo; production and
    # ordinary reviews retain their original bundle-identity restrictions.
    guard = 'if visible && Bundle.main.bundleIdentifier == "dev.focuselle.local" {'
    assert source.count(guard) == 1
    source = source.replace(guard, 'if visible && Bundle.main.bundleIdentifier?.hasPrefix("dev.focuselle.review.") == true {')

old = "return AppState(defaults: defaults, storageURL: root.appendingPathComponent(\"focuselle.sqlite\"),\n                    accountConfiguration: nil, supabaseProject: nil, activityTracker: tracker,"
assert source.count(old)==1
source=source.replace(old, """let project = SupabaseProject(url: SupabaseAuthMock.project.origin.absoluteString,
        key: SupabaseAuthMock.project.publicKey, telegramEnabled: false, telegramBotEnabled: false)!
    return AppState(defaults: defaults, storageURL: root.appendingPathComponent("focuselle.sqlite"),
                    accountConfiguration: nil, supabaseProject: project,
                    cloudClient: SupabaseAuthClient(project:project, protocolClasses:[SupabaseAuthMock.self]),
                    accountSessionStore: MemoryAccountSessionStore(),
                    accountAvatarClient: TelegramAvatarClient(protocolClasses:[ProReviewRejectNetwork.self]),
                    accountSyncClient: AccountSyncClient(project:project, protocolClasses:[AccountSyncMock.self]),
                    proEntitlementClient: ProEntitlementClient(project:project, protocolClasses:[PlanMock.self]),
                    activityTracker: tracker,""")
assert source.count(".task { await state.account.restore() }")==1
source=source.replace(".task { await state.account.restore() }", ".task { await prepareProReview(state) }")
source += """
// Prevent any incidental URLSession request from leaving this process.
private final class ProReviewRejectNetwork: URLProtocol {
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet))}
}
@MainActor private func prepareProReview(_ state:AppState) async {
    if state.accountSyncEnabled && state.account.session != nil {return}
    let isProReview = REVIEW_TIER
    _ = URLProtocol.registerClass(ProReviewRejectNetwork.self)
    SupabaseAuthMock.reset()
    PlanMock.status = isProReview ? .active : .free
    PlanMock.leaseSeconds = 30 * 86400
    state.closeOnboarding()
    state.language = "ru"
    for _ in 0..<40 where state.account.busy {try? await Task.sleep(for:.milliseconds(50))}
    if state.account.session == nil {
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
    }
    for _ in 0..<100 {
        if (isProReview ? state.proVerified : state.planStatus == .free) && !state.account.busy {break}
        try? await Task.sleep(for:.milliseconds(50))
    }
    guard (isProReview ? state.proVerified : state.planStatus == .free), state.enableAccountSync(importExisting:false) else {return}
    state.syncAccountNow()
    for _ in 0..<100 {
        if state.hasPro == isProReview && state.accountSyncStatus == .synced {break}
        try? await Task.sleep(for:.milliseconds(50))
    }
    guard state.hasPro == isProReview, state.accountSyncStatus == .synced else{return}
    let cal=Calendar.current
    let today=cal.startOfDay(for:.now)
    let target=cal.date(byAdding:.day,value:1,to:today)!
    if state.goals.isEmpty {
        let edit=PersonalGoal(title:"Видеомонтаж",targetMinutes:90)
        let english=PersonalGoal(title:"Английский",targetMinutes:45)
        let reading=PersonalGoal(title:"Чтение",targetMinutes:30)
        guard state.saveGoal(edit),state.saveGoal(english),state.saveGoal(reading) else{return}
        let deadline=LocalDay.string(target)
        _=state.updateProGoalPreference(.init(id:edit.id,priority:3,deadlineDay:deadline))
        _=state.updateProGoalPreference(.init(id:english.id,priority:2))
        _=state.updateProGoalPreference(.init(id:reading.id,priority:1))
        let montage=Pastime(id:"review-montage",category:"work",minutes:30,energy:1,resource:"screen",name:"Монтаж ролика")
        let study=Pastime(id:"review-english",category:"learn",minutes:45,energy:1,resource:"screen",name:"Разобрать английский")
        let meeting=Pastime(id:"review-meeting",category:"social",minutes:60,energy:1,resource:"none",name:"Встреча")
        let bible=Pastime(id:"review-reading",category:"learn",minutes:20,energy:0,resource:"paper",name:"Чтение книги")
        var book=state.day
        book.own=[montage,study,meeting,bible]
        book.setHabit(bible.id,enabled:true)
        book.dayEndMinutes=18*60
        book.goalAssignments=[montage.id:edit.id,study.id:english.id,bible.id:reading.id]
        book.activityPlans=[ActivityPlan(item:meeting,day:deadline,startMinute:11*60),
                            ActivityPlan(item:montage,day:deadline),ActivityPlan(item:study,day:deadline)]
        // A linked history is necessary to demonstrate advanced estimates;
        // it is generated exclusively in this isolated fake account.
        for offset in 1...14 where offset != 5 && offset != 12 {
            let previous=cal.date(byAdding:.day,value:-offset,to:today)!
            let dayKey=LocalDay.string(previous)
            let start=cal.date(bySettingHour:9,minute:0,second:0,of:previous)!
            let end=start.addingTimeInterval(Double((45+(offset%5)*5)*60))
            let plan=ActivityPlan(item:montage,day:dayKey,startMinute:9*60,completedAt:end)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:montage,start:start,end:end,goalID:edit.id,planID:plan.id))
            let studyStart=cal.date(bySettingHour:11,minute:30,second:0,of:previous)!
            let studyEnd=studyStart.addingTimeInterval(Double((25+(offset%3)*5)*60))
            let studyPlan=ActivityPlan(item:study,day:dayKey,startMinute:11*60+30,completedAt:studyEnd)
            book.activityPlans?.append(studyPlan)
            book.history.append(DayEntry(item:study,start:studyStart,end:studyEnd,goalID:english.id,planID:studyPlan.id))
            if offset%4 != 0 {
                let readingStart=cal.date(bySettingHour:13,minute:0,second:0,of:previous)!
                let readingEnd=readingStart.addingTimeInterval(20*60)
                let readingPlan=ActivityPlan(item:bible,day:dayKey,startMinute:13*60,completedAt:readingEnd)
                book.activityPlans?.append(readingPlan)
                book.history.append(DayEntry(item:bible,start:readingStart,end:readingEnd,goalID:reading.id,planID:readingPlan.id))
                book.toggleHabitCheck(bible.id,on:previous)
            }
        }
        let now=Date()
        let currentMinute=cal.component(.hour,from:now)*60+cal.component(.minute,from:now)
        if currentMinute>=100 {
            let start=today.addingTimeInterval(Double((currentMinute-95)*60))
            let end=start.addingTimeInterval(50*60)
            let plan=ActivityPlan(item:montage,day:LocalDay.string(today),startMinute:currentMinute-95,completedAt:end)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:montage,start:start,end:end,goalID:edit.id,planID:plan.id))
            let studyStart=end.addingTimeInterval(10*60),studyEnd=studyStart.addingTimeInterval(20*60)
            book.history.append(DayEntry(item:study,start:studyStart,end:studyEnd,goalID:english.id))
        }
        // A missed small task in the synthetic Today's queue, no fact recorded.
        if (REVIEW_TODAY || REVIEW_DAYREVIEW || REVIEW_PASTMENU) && currentMinute >= 160 {
            let missed=Pastime(id:"review-missed",category:"learn",minutes:20,energy:1,resource:"paper",name:"Повторить слова")
            book.own.append(missed)
            book.activityPlans?.append(ActivityPlan(item:missed,day:LocalDay.string(today),startMinute:currentMinute-150))
            if (REVIEW_DAYREVIEW || REVIEW_PASTMENU) && currentMinute >= 200 {
                let other=Pastime(id:"review-walk",category:"move",minutes:20,energy:0,resource:"none",name:"Прогулка")
                book.own.append(other)
                book.activityPlans?.append(ActivityPlan(item:other,day:LocalDay.string(today),startMinute:currentMinute-185))
            }
        }
        book.dayEndMinutes=23*60
        let calendarDemo=isProReview && currentMinute>15 && currentMinute+45<book.dayEndMinutes
        let upcoming=((currentMinute+(calendarDemo ? 59:29))/15)*15
        if upcoming+60<book.dayEndMinutes {
            book.activityPlans?.append(ActivityPlan(item:meeting,day:LocalDay.string(today),startMinute:upcoming))
        }
        if calendarDemo {
            var scheduledStudy=study;scheduledStudy.minutes=45
            book.activityPlans?.append(ActivityPlan(item:scheduledStudy,day:LocalDay.string(today),startMinute:currentMinute-5))
        } else {
            book.activityPlans?.append(ActivityPlan(item:study,day:LocalDay.string(today)))
        }
        book.activityPlans?.append(ActivityPlan(item:bible,day:LocalDay.string(today)))
        let routineDay=cal.date(byAdding:.day,value:2,to:today)!
        let routineKey=LocalDay.string(routineDay)
        book.activityPlans?.append(contentsOf:[
            ActivityPlan(item:montage,day:routineKey,startMinute:10*60),
            ActivityPlan(item:study,day:routineKey,startMinute:12*60),
            ActivityPlan(item:bible,day:routineKey,startMinute:13*60)])
        guard state.commitCalendarEdit(book,workspace:state.proWorkspaceGeneration) else{return}
        if isProReview {try? state.saveProTemplate(name:"Рабочий день",date:routineDay,workspace:state.proWorkspaceGeneration)}
        state.syncAccountNow()
        for _ in 0..<120 {
            if state.accountSyncStatus == .synced {break}
            try? await Task.sleep(for:.milliseconds(50))
        }
        // Seed focus records only into the isolated in-process mock server.
        if let mockSession=state.account.session {
            let key="Bearer "+mockSession.token
            var records=AccountSyncMock.rows[key] ?? [:]
            var focusByDay:[String:Double]=[:]
            for offset in 1...14 where offset%3 != 0 {
                let previous=cal.date(byAdding:.day,value:-offset,to:today)!
                let start=cal.date(bySettingHour:16,minute:0,second:0,of:previous)!
                let duration=Double((25+(offset%3)*5)*60)
                let end=start.addingTimeInterval(duration)
                focusByDay[LocalDay.string(previous),default:0]+=duration
                let session=FocusSession(id:UUID().uuidString,taskTitle:"Работа над проектом",startedAt:start,endedAt:end,
                    focusSeconds:duration,status:"completed",localDay:LocalDay.string(previous),timeZoneID:TimeZone.current.identifier,
                    goalID:edit.id,goalTitle:edit.title,focusSpans:[FocusSpan(start:start,end:end)])
                if let payload=try? SyncCodec.encode(session) {
                    let record=SyncRecord(kind:.session,id:session.id,payload:payload,revision:1)
                    records[record.key]=record
                }
            }
            if currentMinute>250 {
                let start=today.addingTimeInterval(Double((currentMinute-205)*60))
                let end=today.addingTimeInterval(Double((currentMinute-160)*60))
                let session=FocusSession(id:UUID().uuidString,taskTitle:"Работа над проектом",startedAt:start,endedAt:end,
                    focusSeconds:2700,status:"completed",localDay:LocalDay.string(today),timeZoneID:TimeZone.current.identifier,
                    goalID:edit.id,goalTitle:edit.title,focusSpans:[FocusSpan(start:start,end:end)])
                if let payload=try? SyncCodec.encode(session) {
                    let record=SyncRecord(kind:.session,id:session.id,payload:payload,revision:1)
                    records[record.key]=record
                }
            }
            // Past contribution cells are explicit mock-account snapshots
            // derived from the same synthetic recorded activities and timer.
            for offset in 1...14 {
                let previous=cal.date(byAdding:.day,value:-offset,to:today)!
                let dayKey=LocalDay.string(previous)
                let rows=book.history.filter{LocalDay.string($0.start)==dayKey}
                guard !rows.isEmpty || focusByDay[dayKey] != nil else{continue}
                for goal in [edit,english,reading] {
                    let actual=rows.filter{$0.goalID==goal.id}.reduce(0.0){$0+$1.duration} +
                        (goal.id==edit.id ? focusByDay[dayKey,default:0]:0)
                    let plan=DailyGoalPlan(day:dayKey,goalID:goal.id,title:goal.title,
                        targetSeconds:Double(goal.targetMinutes)*60,seconds:actual)
                    if let payload=try? SyncCodec.encode(plan) {
                        let record=SyncRecord(kind:.goalDay,id:dayKey+"."+goal.id,payload:payload,revision:1)
                        records[record.key]=record
                    }
                }
            }
            AccountSyncMock.rows[key]=records
            state.syncAccountNow()
            for _ in 0..<120 {
                if state.sessions.count>=(currentMinute>250 ? 10:9) && state.accountSyncStatus == .synced {break}
                try? await Task.sleep(for:.milliseconds(50))
            }
        }
    }
    if isProReview {
        state.activity.setCategory(.distracting,for:"com.google.Chrome")
        // Synthetic exact foreground observations in the last completed week.
        // Match the fixture's 16:00 completed focus sessions; no real Mac history.
        var fixtureSpans:[ProUsageSpan]=[]
        for offset in [1,2,4,7] {
            let day=cal.date(byAdding:.day,value:-offset,to:today)!
            let montageStart=cal.date(bySettingHour:9,minute:0,second:0,of:day)!
            let montageEnd=montageStart.addingTimeInterval(Double((45+(offset%5)*5)*60))
            let montageInterrupted=montageStart.addingTimeInterval(Double((offset%3+4)*60))
            fixtureSpans += [
                .init(bundleID:"com.google.Chrome",start:montageStart,end:montageInterrupted),
                .init(bundleID:"com.Adobe.PremierePro",start:montageInterrupted,end:montageEnd)
            ]
            if offset%3 != 0 {
                let start=cal.date(bySettingHour:16,minute:0,second:0,of:day)!
                let focusEnd=start.addingTimeInterval(Double((25+(offset%3)*5)*60))
                let interrupted=start.addingTimeInterval(Double((offset%3+3)*60))
                fixtureSpans += [
                    .init(bundleID:"com.google.Chrome",start:start,end:interrupted),
                    .init(bundleID:"com.Adobe.PremierePro",start:interrupted,end:focusEnd)
                ]
            }
        }
        let now=Date(),m=cal.component(.hour,from:now)*60+cal.component(.minute,from:now)
        if m>250 {
            func at(_ minutes:Int)->Date{today.addingTimeInterval(Double(minutes*60))}
            fixtureSpans += [
                .init(bundleID:"com.Adobe.PremierePro",start:at(m-230),end:at(m-185)),
                .init(bundleID:"com.google.Chrome",start:at(m-180),end:at(m-155)),
                .init(bundleID:"com.Adobe.PremierePro",start:at(m-150),end:at(m-130)),
                .init(bundleID:"com.Adobe.PremierePro",start:at(m-90),end:at(m-60))
            ]
        }
        // The store accepts observations chronologically. One batch preserves
        // all demo days rather than silently dropping older fixture entries.
        try? state.seedProUsageFixture(fixtureSpans)
    }
    state.screen = .activity
    state.progressSection = .goals
    state.selectReportPeriod(.sevenDays)
    // Capture real native views of only this synthetic review account.
    let output=URL(fileURLWithPath:READY_PATH).deletingLastPathComponent()
    // Today review captures just the new workflow. Skip unrelated legacy
    // modal probes that can wait for an offscreen native sheet.
    if REVIEW_TODAY || REVIEW_MENU || REVIEW_DAYREVIEW || REVIEW_PASTMENU {
        // Daily preview matches the released Classic palette, not Olive.
        state.visualStyle = REVIEW_TODAY ? .focuselle : .classic
        if REVIEW_TODAY { state.theme = .dark; state.language = "en" }
        // Daily review opens with the original animated Wave face. Only this
        // disposable fixture is changed, not the user’s selected timer style.
        state.timerFace = .scale
        if let account=state.activity.proProtectionSettings?.accountID {
            _=state.activity.updateProProtection(accountID:account){
                $0.timerMode = .work
                $0.work.setActivation(.timer)
                $0.work.applications=["com.valvesoftware.steam"]
                $0.work.websites=["tiktok.com"]
                $0.study.setActivation(.calendar)
                $0.study.applications=["com.valvesoftware.steam"]
                $0.study.websites=["tiktok.com"]
            }
            state.activity.start()
        }
        state.screen = .focus
        if REVIEW_MENU {
            state.openProtection()
            for page in ["overview","activation","categories","apps","websites","consent","browser"] {
                WorkspaceProtectionPanel.testInitialPage=page
                await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:860),to:output.appendingPathComponent("menu-"+page+".png"))
            }
            WorkspaceProtectionPanel.testInitialPage=nil
            // Refresh the live modal after the isolated snapshots.
            state.workspaceModal=nil
            state.openProtection()
            try? Data("PRO_REVIEW_READY".utf8).write(to:URL(fileURLWithPath:READY_PATH),options:.atomic)
            return
        }
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1080),to:output.appendingPathComponent("final-focus-review.png"))
        state.screen = .home
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("final-today-review.png"))
        if REVIEW_PASTMENU {
            await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("past-menu.png"),click:CGPoint(x:160,y:260))
        }
        if REVIEW_DAYREVIEW {
            state.workspaceModal = .daySummary
            await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("final-day-summary.png"))
        }
        try? Data("PRO_REVIEW_READY".utf8).write(to:URL(fileURLWithPath:READY_PATH),options:.atomic)
        return
    }
    let dark=FocusPalette(phase:.focus,dark:true,style:state.visualStyle)
    let selected=state.reportRange
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("goals.png"),click:CGPoint(x:530,y:430))
    state.progressSection = isProReview ? .analysis : .activities
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("progress.png"))
    if isProReview {
        if let week=ProWeeklyPeriod.range() {
            state.selectReportRange(start:week.start,end:week.end)
            await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("weekly-review.png"))
            state.selectReportPeriod(.sevenDays)
        }
        let report=ProAnalytics.report(dayBook:state.day,goals:state.goals,sessions:state.sessions,goalActivity:state.goalActivity,
            tasks:state.tasks,endingAt:selected.end,dayCount:selected.count,calendar:selected.calendar)
        let allocation=ProAnalytics.activityAllocation(dayBook:state.day,goals:state.goals,sessions:state.sessions,
            endingAt:selected.end,dayCount:selected.count,calendar:selected.calendar)
        await captureProReview(ProPeriodAllocationCard(state:state,palette:dark,insight:ProgressInsight(report:report,pending:[:],allocation:allocation))
            .padding(14).background(dark.background),size:CGSize(width:630,height:460),to:output.appendingPathComponent("allocation.png"))
        state.selectReportPeriod(.today)
        await captureProReview(ProAttentionCard(state:state,tracker:state.activity,palette:dark,range:state.reportRange)
            .padding(14).background(dark.background),size:CGSize(width:630,height:350),to:output.appendingPathComponent("attention.png"))
    }
    state.progressSection = .activities
    state.selectReportPeriod(.sevenDays)
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("activities-progress.png"))
    state.progressSection = .focus
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("focus-progress.png"),click:CGPoint(x:630,y:585))
    state.screen = .focus
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("focus.png"))
    state.screen = .activity
    state.progressSection = .apps
    state.selectReportPeriod(.sevenDays)
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("apps.png"),click:CGPoint(x:640,y:490))
    state.selectReportPeriod(.today)
    await captureProReview(TodaySummaryView(state:state,palette:dark,now:.now,agenda:DayAgenda(state.day,date:.now,now:.now)).padding(18).background(dark.background),size:CGSize(width:510,height:500),to:output.appendingPathComponent("today-summary.png"))
    state.visualStyle = .classic
    state.screen = .home
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("olive-today.png"))
    state.screen = .activity
    state.progressSection = .apps
    state.selectReportPeriod(.sevenDays)
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("olive-apps.png"),click:CGPoint(x:640,y:470))
    state.progressSection = .goals
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("olive-goals.png"),click:CGPoint(x:530,y:320))
    state.visualStyle = .midnight
    state.screen = .home
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("midnight-today.png"))
    state.screen = .activity
    state.progressSection = .goals
    state.selectReportPeriod(.sevenDays)
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("midnight-goals.png"))
    state.progressSection = .focus
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("midnight-focus-progress.png"))
    state.progressSection = .activities
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("midnight-activities.png"))
    state.progressSection = .apps
    state.selectReportPeriod(.sevenDays)
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("midnight-apps.png"),click:CGPoint(x:640,y:470))
    if isProReview {
        state.progressSection = .analysis
        state.selectReportPeriod(.sevenDays)
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("midnight-analysis.png"))
    }
    state.screen = .focus
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("midnight-focus.png"))
    var welcome=WelcomeDraft(day:state.day)
    welcome.step = .tour
    await captureProReview(OnboardingView(state:state,draft:welcome),size:CGSize(width:860,height:620),to:output.appendingPathComponent("welcome-tour.png"))
    await captureProReview(OnboardingView(state:state,draft:welcome),size:CGSize(width:360,height:620),to:output.appendingPathComponent("welcome-tour-compact.png"))
    welcome.step = .reminders
    // Only the disposable demo preferences are changed; no system notification client.
    state.calendarReminders.chooseLead(.fiveMinutes)
    await captureProReview(OnboardingView(state:state,draft:welcome),size:CGSize(width:860,height:620),to:output.appendingPathComponent("welcome-reminders.png"))
    await captureProReview(OnboardingView(state:state,draft:welcome),size:CGSize(width:360,height:620),to:output.appendingPathComponent("welcome-reminders-compact.png"))
    state.calendarReminders.chooseLead(.off)
    state.screen = .home
    state.workspaceModal = .daySummary
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:780),to:output.appendingPathComponent("modal-day-summary.png"),click:CGPoint(x:960,y:600))
    let summaryDismissed = state.workspaceModal == nil
    state.screen = .planner
    state.workspaceModal = .calendarImport
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:780),to:output.appendingPathComponent("modal-calendar-import.png"),click:CGPoint(x:960,y:600))
    let importDismissed = state.workspaceModal == nil
    state.workspaceModal = nil
    state.openAccountProfile()
    await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:1000),to:output.appendingPathComponent("profile-sync.png"))
    await checkNavigationRail(state,output:output,summaryDismissed:summaryDismissed,importDismissed:importDismissed)
    await checkNavigationShortcuts(state,output:output)
    await checkHabitDialog(state,output:output)
    await checkRecordDialog(state,output:output)
    state.screen = .activity
    state.visualStyle = .classic
    if isProReview,let account=state.activity.proProtectionSettings?.accountID {
        // Only a synthetic account/sample. No live foreground app or system
        // notifications are read and no real applications can be blocked.
        _=state.activity.updateProProtection(accountID:account){
            $0.timerMode = .study
            $0.study.setActivation(.calendar)
            $0.study.applications=["com.valvesoftware.steam"]
            $0.study.websites=["tiktok.com"]
        }
        let p=FocusPalette(phase:.focus,dark:true,style:state.visualStyle)
        state.screen = .planner;state.plannerDate = .now
        let lesson=state.day.plans(on:.now).first{$0.item.id=="review-english" && $0.startMinute != nil && $0.isOpen}
        state.openProtection(on:.now,plan:lesson)
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("scheduled-protection-rules.png"))
        // Native in-place editor in a narrow app window as well.
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:420,height:850),to:output.appendingPathComponent("scheduled-protection-rules-compact.png"))
        state.workspaceModal=nil
        state.activity.start()
        state.screen = .planner;state.plannerDate = .now
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("scheduled-protection-calendar.png"))
        await captureProReview(FocusProtectionCard(state:state,tracker:state.activity,palette:p).padding(20).background(p.background),
            size:CGSize(width:650,height:340),to:output.appendingPathComponent("scheduled-protection-active.png"))
        state.openProtection(on:.now,plan:lesson)
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("scheduled-protection-center-active.png"))
    } else {
        state.progressSection = .goals
        state.selectReportPeriod(.sevenDays)
    }
    state.plannerDate=Date()
    if isProReview && REVIEW_WEEKLY {
        state.workspaceModal=nil
        state.screen = .activity;state.progressSection = .analysis
        if let week=ProWeeklyPeriod.range() {state.selectReportRange(start:week.start,end:week.end)}
        state.activity.pause()
        await captureProReview(WorkspaceView(state:state),size:CGSize(width:1020,height:940),to:output.appendingPathComponent("final-weekly-review.png"))
    }
    if !isProReview {state.showsOnboarding=true}
    let ready=URL(fileURLWithPath:READY_PATH)
    try? Data((isProReview ? "PRO_REVIEW_READY" : "FREE_REVIEW_READY").utf8).write(to:ready,options:.atomic)
}

@MainActor private func checkNavigationRail(_ state:AppState,output:URL,summaryDismissed:Bool,importDismissed:Bool) async {
    state.screen = .home
    for (index,screen) in Screen.navigation.enumerated() {state.moveNavigation(screen,to:index)}
    let size=CGSize(width:1020,height:760)
    let host=NSHostingView(rootView:WorkspaceView(state:state).environment(\\.colorScheme,.dark).frame(width:size.width,height:size.height))
    let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:.darkAqua)
    window.contentView=host;window.orderFront(nil)
    try? await Task.sleep(for:.milliseconds(500))
    host.layoutSubtreeIfNeeded()
    let x:CGFloat=28,top:CGFloat=size.height-28
    func mouse(_ type:NSEvent.EventType,_ y:CGFloat) {
        if let event=NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:9,clickCount:1,pressure:type == .leftMouseUp ? 0:1) {window.sendEvent(event)}
    }
    PlanNavigationTests.click(window,at:CGPoint(x:x,y:top-48))
    try? await Task.sleep(for:.milliseconds(200))
    let clickOpened=state.screen == .planner
    state.screen = .home
    mouse(.leftMouseDown,top)
    try? await Task.sleep(for:.milliseconds(440))
    for step in 1...8 {
        mouse(.leftMouseDragged,top-CGFloat(step)*12)
        try? await Task.sleep(for:.milliseconds(45))
    }
    mouse(.leftMouseUp,top-96)
    try? await Task.sleep(for:.milliseconds(300))
    let reordered=state.navigationOrder == [.planner,.activity,.home,.focus]
    let dragDidNotNavigate=state.screen == .home
    host.layoutSubtreeIfNeeded()
    if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("rail-reordered.png"))
    }
    let verdict="summary outside=\\(summaryDismissed) import outside=\\(importDismissed) rail click=\\(clickOpened) rail drag=\\(reordered) no navigation on drag=\\(dragDidNotNavigate) order=\\(state.navigationOrder.map(\\.rawValue))"
    try? Data(verdict.utf8).write(to:output.appendingPathComponent("rail-modal-check.txt"))
    window.orderOut(nil)
    for (index,screen) in Screen.navigation.enumerated() { state.moveNavigation(screen,to:index) }
}

// Invoke the production NSMenu key equivalents in this isolated app only.
// Verify both the default mapping and live reordering without relaunching.
@MainActor private func checkNavigationShortcuts(_ state:AppState,output:URL) async {
    var results:[String]=[]
    let orders:[(String,[Screen])]=[
        ("default",Screen.navigation),
        ("reordered",[.focus,.activity,.home,.planner]),
        ("restored",Screen.navigation)
    ]
    state.workspaceModal=nil
    for (name,order) in orders {
        for (index,screen) in order.enumerated() {state.moveNavigation(screen,to:index)}
        try? await Task.sleep(for:.milliseconds(500))
        for (position,expected) in order.enumerated() {
            state.screen = expected == .home ? .focus : .home
            let key=String(position+1)
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,
                characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:[18,19,20,21][position])!
            let handled=NSApp.mainMenu?.performKeyEquivalent(with:event) ?? false
            try? await Task.sleep(for:.milliseconds(200))
            let passed=handled && state.screen == expected
            results.append("\\(passed ? "PASS" : "FAIL") \\(name) Cmd+\\(key) expected=\\(expected.rawValue) actual=\\(state.screen.rawValue) handled=\\(handled)")
        }
    }
    try? Data(results.joined(separator:"\\n").utf8).write(to:output.appendingPathComponent("navigation-shortcuts-check.txt"))
}

@MainActor private func checkHabitDialog(_ state:AppState,output:URL) async {
    state.screen = .home
    let size=CGSize(width:1020,height:780)
    let host=NSHostingView(rootView:WorkspaceView(state:state).environment(\\.colorScheme,.dark).frame(width:size.width,height:size.height))
    let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:.darkAqua)
    window.contentView=host;window.orderFront(nil)
    try? await Task.sleep(for:.milliseconds(500))
    host.layoutSubtreeIfNeeded()
    PlanNavigationTests.click(window,at:CGPoint(x:972,y:state.hasPro ? 261 : 349))
    try? await Task.sleep(for:.milliseconds(650))
    if WorkspaceDialogProbe.activeCount == 0 {
        PlanNavigationTests.click(window,at:CGPoint(x:972,y:state.hasPro ? 236 : 325))
        try? await Task.sleep(for:.milliseconds(500))
    }
    let opened=WorkspaceDialogProbe.activeCount == 1
    host.layoutSubtreeIfNeeded()
    if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("habits-panel.png"))
    }
    PlanNavigationTests.click(window,at:CGPoint(x:975,y:600))
    try? await Task.sleep(for:.milliseconds(380))
    let closed=WorkspaceDialogProbe.activeCount == 0
    try? Data("habits opened=\\(opened) backdrop closed=\\(closed)".utf8).write(to:output.appendingPathComponent("habit-dialog-check.txt"))
    window.orderOut(nil)
    window.contentView=nil
}

@MainActor private func checkRecordDialog(_ state:AppState,output:URL) async {
    state.screen = .home
    let size=CGSize(width:1020,height:780)
    let host=NSHostingView(rootView:WorkspaceView(state:state).environment(\\.colorScheme,.dark).frame(width:size.width,height:size.height))
    let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:.darkAqua)
    window.contentView=host;window.orderFront(nil)
    try? await Task.sleep(for:.milliseconds(500))
    host.layoutSubtreeIfNeeded()
    PlanNavigationTests.click(window,at:CGPoint(x:738,y:735))
    try? await Task.sleep(for:.milliseconds(650))
    let opened=WorkspaceDialogProbe.activeCount == 1
    host.layoutSubtreeIfNeeded()
    if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("record-time-new.png"))
    }
    PlanNavigationTests.click(window,at:CGPoint(x:widthSafe(size.width),y:600))
    try? await Task.sleep(for:.milliseconds(420))
    let closed=WorkspaceDialogProbe.activeCount == 0
    PlanNavigationTests.click(window,at:CGPoint(x:738,y:735))
    try? await Task.sleep(for:.milliseconds(500))
    PlanNavigationTests.click(window,at:CGPoint(x:368,y:265))
    try? await Task.sleep(for:.milliseconds(420))
    let cancelClosed=WorkspaceDialogProbe.activeCount==0
    PlanNavigationTests.click(window,at:CGPoint(x:738,y:735))
    try? await Task.sleep(for:.milliseconds(500))
    PlanNavigationTests.click(window,at:CGPoint(x:345,y:350))
    try? await Task.sleep(for:.milliseconds(350))
    PlanNavigationTests.click(window,at:CGPoint(x:widthSafe(size.width),y:600))
    try? await Task.sleep(for:.milliseconds(420))
    let protected=WorkspaceDialogProbe.activeCount==1
    try? Data("record opened=\\(opened) backdrop closed=\\(closed) cancel closed=\\(cancelClosed) edited protected=\\(protected)".utf8).write(to:output.appendingPathComponent("record-dialog-check.txt"))
    if let sheet=window.attachedSheet {window.endSheet(sheet,returnCode:.cancel)}
    window.orderOut(nil)
    window.contentView=nil
}
private func widthSafe(_ width:CGFloat)->CGFloat {width-45}

@MainActor private func captureProReview<V:View>(_ view:V,size:CGSize,to url:URL,click:CGPoint?=nil) async {
    let host=NSHostingView(rootView:view.environment(\\.colorScheme,.dark).frame(width:size.width,height:size.height))
    let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:size.width,height:size.height),styleMask:[.borderless],backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:.darkAqua)
    window.contentView=host
    window.orderFront(nil)
    try? await Task.sleep(for:.milliseconds(800))
    host.layoutSubtreeIfNeeded()
    if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:url)
    }
    if let click {
        PlanNavigationTests.click(window,at:click)
        try? await Task.sleep(for:.milliseconds(500))
        host.layoutSubtreeIfNeeded()
        if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
            host.cacheDisplay(in:host.bounds,to:bitmap)
            let selected=url.deletingPathExtension().lastPathComponent+"-selected.png"
            try? bitmap.representation(using:.png,properties:[:])?.write(to:url.deletingLastPathComponent().appendingPathComponent(selected))
        }
    }
    window.orderOut(nil)
}
""".replace("READY_PATH",json.dumps(str(data/"ready.txt"))).replace("REVIEW_TIER","true" if tier == "pro" else "false").replace("REVIEW_WEEKLY","true" if args.screen == "weekly" else "false").replace("REVIEW_TODAY","true" if args.screen == "today" else "false").replace("REVIEW_MENU","true" if args.screen == "menu" else "false").replace("REVIEW_DAYREVIEW","true" if args.screen == "day-review" else "false").replace("REVIEW_PASTMENU","true" if args.screen == "past-menu" else "false")
entry=root/"FocuselleApp.swift"
entry.write_text(source)
sources=sorted(str(p) for p in (repo/"Focuselle").rglob("*.swift") if p!=repo/"Focuselle/App/FocuselleApp.swift")
mocks=[str(repo/"Tests"/name) for name in ("SupabaseAuthMock.swift","PlanNavigationTests.swift","AccountSyncTests.swift")]
sdk=subprocess.check_output([str(repo/"scripts/prepare-sparkle.sh")],cwd=repo,text=True).strip()
subprocess.run(["xcrun","swiftc","-D","PRO_FLOW_TESTS","-parse-as-library","-swift-version","5","-target","arm64-apple-macosx14.0",
    "-module-cache-path",str(repo/".build/module-cache"),*sources,*mocks,str(entry),"-F",sdk,"-framework","Sparkle",
    "-Xlinker","-rpath","-Xlinker","@executable_path/../Frameworks","-lsqlite3","-o",str(app/"Contents/MacOS/Focuselle")],check=True)
subprocess.run(["codesign","--force","--sign","-",str(app)],check=True)
subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)
receipt={"app":str(app),"data_root":str(data),"defaults_suite":suite,"ready_file":str(data/"ready.txt"),
    "mode":"In-process mock entitlement and sync only; all other endpoints unavailable; no real checkout."}
(repo/".build"/(tier+"-review-latest.json")).write_text(json.dumps(receipt,indent=2))
print(json.dumps(receipt,indent=2))
