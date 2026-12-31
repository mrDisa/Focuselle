import AppKit
import SwiftUI
import UserNotifications
import CryptoKit

// Acceptance harness: real WindowServer window discovery/ordering and real
// timers, but ONLY a uniquely identified disposable fixture application.
// No user app is sampled, no network/real subscription or notification is used.
@main @MainActor struct LiveProProtectionTests {
    struct NoNotifications: ActivityNotificationClient {
        func access() async -> NotificationAccess {.init(authorization:.denied,banners:false,notificationCenter:false)}
        func request() async throws -> Bool {false}
        func sendTest(id:String,title:String,body:String) async throws {}
        func wasDelivered(id:String) async -> Bool {false}
    }
    struct Failure: Error, CustomStringConvertible {
        let description:String
        init(_ text:String){description=text}
    }
    static func require(_ condition:Bool,_ text:String)throws {
        if !condition{throw Failure(text)}
    }
    static func wait(_ text:String, seconds:Double=5,_ condition:()->Bool)async throws {
        let end=Date().addingTimeInterval(seconds)
        while Date()<end {
            if condition(){return}
            try await Task.sleep(for:.milliseconds(50))
        }
        try require(condition(),text)
    }
    static func main() async throws {
        let args=CommandLine.arguments
        if args.count==3,args[1]=="--fixture" {
            try await fixture(URL(fileURLWithPath:args[2]));return
        }
        if args.count==4,args[1]=="--chromium-ui",let pid=Int32(args[3]) {
            try await chromiumUI(URL(fileURLWithPath:args[2]),pid:pid);return
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-live-"+UUID().uuidString)
        let output=root.appendingPathComponent(".build/live-protection")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let suite="dev.focuselle.live."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:dir)}
        let targetID="dev.focuselle.LiveFixture."+UUID().uuidString.lowercased()
        let app=dir.appendingPathComponent("Focuselle Test Window.app")
        let contents=app.appendingPathComponent("Contents")
        let bin=contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at:bin,withIntermediateDirectories:true)
        let exe=bin.appendingPathComponent("Fixture")
        try FileManager.default.copyItem(at:Bundle.main.executableURL!,to:exe)
        let plist:[String:Any]=["CFBundleIdentifier":targetID,"CFBundleExecutable":"Fixture","CFBundleName":"Focuselle Test Window",
            "CFBundleDisplayName":"Focuselle Test Window","CFBundlePackageType":"APPL","CFBundleVersion":"1","LSMinimumSystemVersion":"14.0"]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0).write(to:contents.appendingPathComponent("Info.plist"))
        let sign=Process();sign.executableURL=URL(fileURLWithPath:"/usr/bin/codesign")
        sign.arguments=["--force","--sign","-",app.path];try sign.run();sign.waitUntilExit()
        try require(sign.terminationStatus==0,"Fixture signing failed")
        let configuration=NSWorkspace.OpenConfiguration();configuration.arguments=["--fixture",dir.path]
        configuration.activates=true;configuration.createsNewApplicationInstance=true
        let running=try await NSWorkspace.shared.openApplication(at:app,configuration:configuration)
        defer {try? Data().write(to:dir.appendingPathComponent("stop"));if !running.isTerminated{running.terminate()}}
        try requireFixtureIdentity(running,targetID)
        try await wait("Fixture not frontmost",seconds:8){NSWorkspace.shared.frontmostApplication?.processIdentifier==running.processIdentifier &&
            !ActivityLimitShield.applicationWindows(targetID).isEmpty}
        let tracker=ActivityTracker(defaults:defaults,url:dir.appendingPathComponent("tracking.json"),
            source:{
                let front=NSWorkspace.shared.frontmostApplication
                let matches=front?.processIdentifier==running.processIdentifier && front?.bundleIdentifier==targetID
                return ActivitySample(date:.now,uptime:ProcessInfo.processInfo.systemUptime,
                    status:matches ? "active":"unknown",bundleID:matches ? targetID:nil)
            },systemEvents:true,categoryType:{_ in nil},notificationClient:NoNotifications())
        defer{tracker.shutdown()}
        let project=SupabaseAuthMock.project
        let state=AppState(defaults:defaults,storageURL:dir.appendingPathComponent("fixture.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/LiveShield.bundle"))!,
            accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),
            accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),
            activityTracker:tracker,allowBrowserHostInstallation:false)
        state.closeOnboarding();state.language="ru";state.theme = .dark
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await wait("Mock Pro not verified"){state.proVerified}
        try require(state.enableAccountSync(importExisting:false),"Mock account scope")
        try await wait("Mock sync"){state.accountSyncStatus == .synced}
        let shield=ActivityLimitShield()
        tracker.showLimitShield={id in
            guard id==targetID else{shield.dismiss();return}
            shield.present(id:targetID,state:state,openFocuselle:{})
        }
        defer {tracker.showLimitShield=nil;shield.dismiss()}
        try require(tracker.updateProProtection(accountID:SupabaseAuthMock.id){
            $0.study.setActivation(.calendar);$0.study.applications=[targetID]
        },"Could not configure fixture rule")
        let start=Date().addingTimeInterval(3)
        let end=start.addingTimeInterval(16)
        let window=ProScheduledProtectionWindow(planID:"live-fixture",title:"Английский",category:"learn",start:start,end:end)
        tracker.proScheduleProvider={_ in [window]}
        tracker.start()
        func panel()->NSWindow?{NSApp.windows.first{$0.identifier?.rawValue=="activity-limit-shield" && $0.isVisible}}
        try require(tracker.blockedAppID==nil && panel()==nil && !state.timer.isRunning,"Blocked before scheduled window")
        try await wait("Calendar did not automatically activate",seconds:7){
            tracker.blockedAppID==targetID && panel() != nil
        }
        try require(Date()>=start && Date().timeIntervalSince(start)<2.5,"Calendar activation late/early")
        try require(!state.timer.isRunning,"Calendar protection incorrectly started focus timer")
        guard let p=panel(),let view=p.contentView,
              let base=ActivityLimitShield.applicationWindows(targetID).first else{throw Failure("WindowServer frames missing")}
        try require(p.frame==ActivityLimitShield.contentFrame(base.value),"Real panel bounds mismatch")
        try await wait("Shield not ordered above real fixture") {
            guard let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]],
                  let target=list.firstIndex(where:{($0[kCGWindowNumber as String] as? UInt32)==base.key}),
                  let top=list.firstIndex(where:{($0[kCGWindowNumber as String] as? Int)==p.windowNumber}) else{return false}
            return top<target
        }
        try ProShieldCapture(view,output.appendingPathComponent("live-calendar-shield.png"))
        // Actual window geometry changes, not a mocked frame.
        try Data().write(to:dir.appendingPathComponent("move"))
        try await wait("Shield did not follow real window movement"){
            guard let frame=ActivityLimitShield.applicationWindows(targetID)[base.key],let panel=panel() else{return false}
            return frame != base.value && panel.frame==ActivityLimitShield.contentFrame(frame)
        }
        let center=NSWorkspace.shared.notificationCenter
        // Process-local notifications: no real machine sleep or user lock.
        center.post(name:NSWorkspace.willSleepNotification,object:nil)
        try require(panel()==nil && tracker.blockedAppID==nil,"Sleep did not release panel")
        center.post(name:NSWorkspace.screensDidSleepNotification,object:nil)
        center.post(name:NSWorkspace.didWakeNotification,object:nil)
        try require(panel()==nil,"Wake incorrectly bypassed display suspension")
        center.post(name:NSWorkspace.screensDidWakeNotification,object:nil)
        try await wait("Wake did not restore active calendar protection"){panel() != nil && tracker.blockedAppID==targetID}
        try require(tracker.pauseCalendarProtection() && panel()==nil,"Pause did not release")
        tracker.resumeCalendarProtection()
        try await wait("Resume did not restore real overlay"){panel() != nil}
        try await wait("Calendar did not release at end",seconds:20){Date()>=end && panel()==nil && tracker.blockedAppID==nil}
        try require(Date().timeIntervalSince(end)<2.5,"Calendar end release late")
        print("PASS actual foreground test application, WindowServer layering, move, clock-based calendar start/end, pause/resume, process-local sleep/wake notifications")
        tracker.pause()
        try require(panel()==nil,"Tracking pause left a panel")
    }

    // A real visible Chromium window, with explicit PID scoping so any
    // regular Chrome instance and its windows are NEVER shielded by this test.
    static func chromiumUI(_ bridge:URL,pid:Int32)async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try require(bridge.deletingLastPathComponent().lastPathComponent.hasPrefix("focuselle-chromium-pilot-") && bridge.lastPathComponent=="bridge",
            "Only isolated Chromium bridge paths allowed")
        let browserID="com.google.Chrome"
        guard let app=NSRunningApplication(processIdentifier:pid),app.bundleIdentifier==browserID else{throw Failure("Unexpected Chromium process")}
        let directory=bridge.appendingPathComponent("pilot-ui")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let suite="dev.focuselle.chromium-ui."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite)}
        func fixtureFront()->Bool {NSWorkspace.shared.frontmostApplication?.processIdentifier==pid && !app.isTerminated}
        func fixtureFrames(_ id:String)->[CGWindowID:CGRect] {
            guard id==browserID,let main=NSScreen.screens.first,
                  let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else{return [:]}
            var frames:[CGWindowID:CGRect]=[:]
            for item in list {
                guard item[kCGWindowOwnerPID as String] as? Int32==pid,
                      item[kCGWindowLayer as String] as? Int==0,
                      let number=item[kCGWindowNumber as String] as? CGWindowID,
                      let bounds=item[kCGWindowBounds as String] as? [String:Any],
                      let rect=CGRect(dictionaryRepresentation:bounds as CFDictionary),
                      rect.width>0,rect.height>0 else{continue}
                frames[number]=ActivityLimitShield.appKitFrame(rect,mainScreenTop:main.frame.maxY)
            }
            return frames
        }
        let tracker=ActivityTracker(defaults:defaults,url:directory.appendingPathComponent("tracking.json"),
            source:{.init(date:.now,uptime:ProcessInfo.processInfo.systemUptime,status:fixtureFront() ? "active":"unknown",bundleID:fixtureFront() ? browserID:nil)},
            systemEvents:true,categoryType:{_ in nil},notificationClient:NoNotifications())
        defer{tracker.shutdown()}
        let project=SupabaseAuthMock.project
        let base=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let state=AppState(defaults:defaults,storageURL:directory.appendingPathComponent("fixture.sqlite"),
            resourceBundle:Bundle(url:base.appendingPathComponent(".build/LiveShield.bundle"))!,accountConfiguration:nil,supabaseProject:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),accountSessionStore:MemoryAccountSessionStore(),
            accountSyncClient:AccountSyncClient(project:project,protocolClasses:[AccountSyncMock.self]),
            proEntitlementClient:ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]),activityTracker:tracker,allowBrowserHostInstallation:false)
        state.closeOnboarding();state.language="ru";state.theme = .dark
        PlanMock.status = .active
        await state.account.authenticate(username:SupabaseAuthMock.email,password:"synthetic",register:false)
        try await wait("Mock Pro not verified"){state.proVerified}
        try require(state.enableAccountSync(importExisting:false),"Mock account scope")
        try await wait("Mock sync"){state.accountSyncStatus == .synced}
        let browser=BrowserActivity(defaults:defaults,root:bridge,allowHostInstallation:false)
        browser.selectedID=browserID;browser.enabled=true;browser.setActivityEnabled(true)
        tracker.browserSnapshot={id,at in browser.snapshot(for:id,at:at)}
        let shield=ActivityLimitShield(windowFrames:fixtureFrames,frontmostID:{fixtureFront() ? browserID:nil},runningName:{_ in "Chromium"})
        tracker.showLimitShield={id in
            guard id==browserID,fixtureFront() else{shield.dismiss();return}
            shield.present(id:browserID,state:state,openFocuselle:{})
        }
        defer{tracker.showLimitShield=nil;shield.dismiss()}
        try require(tracker.updateProProtection(accountID:SupabaseAuthMock.id){
            $0.study.setActivation(.calendar);$0.study.websites=["blocked.focuselle.test"]
        },"Website fixture mode")
        let now=Date()
        tracker.proScheduleProvider={_ in [.init(planID:"actual-visible-tab",title:"Английский",category:"learn",start:now.addingTimeInterval(-2),end:now.addingTimeInterval(60))]}
        tracker.start()
        func panel()->NSWindow?{NSApp.windows.first{$0.identifier?.rawValue=="activity-limit-shield" && $0.isVisible}}
        try await wait("Actual Chromium block did not show scoped panel",seconds:10){fixtureFront() && tracker.proBlockedDomain=="blocked.focuselle.test" && panel() != nil}
        guard let p=panel(),let view=p.contentView else{throw Failure("Browser panel disappeared")}
        try require(fixtureFrames(browserID).values.contains{ActivityLimitShield.contentFrame($0)==p.frame},"Unexpected browser window covered")
        let output=base.appendingPathComponent(".build/live-protection")
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        try ProShieldCapture(view,output.appendingPathComponent("live-chromium-shield.png"))
        try Data().write(to:directory.appendingPathComponent("blocked"))
        try await wait("Allowed real tab was not released",seconds:12){fixtureFront() && tracker.blockedAppID==nil && panel()==nil && browser.snapshot(for:browserID,at:.now)?.domain=="allowed.focuselle.test"}
        try Data().write(to:directory.appendingPathComponent("allowed"))
        try await wait("Blocked domain was not covered on return",seconds:12){fixtureFront() && tracker.proBlockedDomain=="blocked.focuselle.test" && panel() != nil}
        try Data().write(to:directory.appendingPathComponent("reentered"))
        try await wait("Disabled extension retained its live overlay",seconds:12){tracker.blockedAppID==nil && panel()==nil && browser.snapshot(for:browserID,at:.now)==nil}
        try Data().write(to:directory.appendingPathComponent("stopped"))
        print("PASS actual Chromium PID-scoped window shield, allowed tab releases, return to blocked tab re-shields, opt-out releases")
    }

    static func requireFixtureIdentity(_ running:NSRunningApplication,_ id:String)throws {
        try require(running.bundleIdentifier==id,"Unexpected app identity")
    }
    static func ProShieldCapture(_ view:NSView,_ url:URL)throws {
        view.layoutSubtreeIfNeeded()
        guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw Failure("Could not capture own panel")}
        view.cacheDisplay(in:view.bounds,to:bitmap)
        guard let png=bitmap.representation(using:.png,properties:[:]) else{throw Failure("Could not encode panel")}
        try png.write(to:url)
    }
    static func fixture(_ dir:URL)async throws {
        NSApplication.shared.setActivationPolicy(.regular)
        let window=NSWindow(contentRect:NSRect(x:100,y:120,width:540,height:390),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="Focuselle Test Window"
        window.contentView=NSHostingView(rootView:VStack(spacing:16){
            Image(systemName:"macwindow").font(.largeTitle)
            Text("Безопасное тестовое окно").font(.title2)
            Text("Проверка защиты фокуса · отдельное приложение").foregroundStyle(.secondary)
        }.frame(width:540,height:390))
        window.center();window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        var moved=false
        let end=Date().addingTimeInterval(48)
        while Date()<end && !FileManager.default.fileExists(atPath:dir.appendingPathComponent("stop").path) {
            if !moved && FileManager.default.fileExists(atPath:dir.appendingPathComponent("move").path) {
                moved=true;window.setFrameOrigin(NSPoint(x:window.frame.minX+32,y:window.frame.minY+24))
            }
            try await Task.sleep(for:.milliseconds(50))
        }
        window.orderOut(nil)
    }
}
