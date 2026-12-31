#!/usr/bin/env python3
"""Build a local-only Pro demonstration using the application's real mock-tested flows.
This script never changes production entitlements, payment flags, or the user's account.
The generated entry and test transports are compiled into a separate review bundle only.
"""
import argparse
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
tier = parser.parse_args().tier
app_name = "Focuselle "+tier.capitalize()+" Review"
root = repo/".build"/(tier+"-review-"+uuid.uuid4().hex)
root.mkdir(parents=True)
data = root/"data"
data.mkdir()
identity = "dev.focuselle.review."+tier+"."+uuid.uuid4().hex
suite = identity+".data"
app = root/(app_name+".app")
shutil.copytree(repo/".build/Focuselle.app", app, symlinks=True)
info_path = app/"Contents/Info.plist"
info = isolated.isolated_info(plistlib.loads(info_path.read_bytes()), identity)
info.update(CFBundleName=app_name, CFBundleDisplayName=app_name)
info_path.write_bytes(plistlib.dumps(info))
source = isolated.isolated_entry_source((repo/"Focuselle/App/FocuselleApp.swift").read_text(), suite, data)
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
        let montage=Pastime(id:"review-montage",category:"work",minutes:60,energy:1,resource:"screen",name:"Монтаж ролика")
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
        for offset in 1...4 {
            let previous=cal.date(byAdding:.day,value:-offset,to:today)!
            let start=cal.date(bySettingHour:9,minute:0,second:0,of:previous)!
            let end=start.addingTimeInterval(Double((45+offset*5)*60))
            var plannedMontage=montage;plannedMontage.minutes=30
            let plan=ActivityPlan(item:plannedMontage,day:LocalDay.string(previous),startMinute:9*60,completedAt:end)
            book.activityPlans?.append(plan)
            book.history.append(DayEntry(item:montage,start:start,end:end,goalID:edit.id,planID:plan.id))
            let readingStart=cal.date(bySettingHour:13,minute:0,second:0,of:previous)!
            let readingEnd=readingStart.addingTimeInterval(20*60)
            let readingPlan=ActivityPlan(item:bible,day:LocalDay.string(previous),startMinute:13*60,completedAt:readingEnd)
            book.activityPlans?.append(readingPlan)
            book.history.append(DayEntry(item:bible,start:readingStart,end:readingEnd,goalID:reading.id,planID:readingPlan.id))
        }
        guard state.commitCalendarEdit(book,workspace:state.proWorkspaceGeneration) else{return}
    }
    state.screen = .home
    state.plannerDate=Date()
    let ready=URL(fileURLWithPath:READY_PATH)
    try? Data((isProReview ? "PRO_REVIEW_READY" : "FREE_REVIEW_READY").utf8).write(to:ready,options:.atomic)
}
""".replace("READY_PATH",json.dumps(str(data/"ready.txt"))).replace("REVIEW_TIER","true" if tier == "pro" else "false")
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
