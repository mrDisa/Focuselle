import AppKit
import SwiftUI

final class ProfileRPCMock: URLProtocol {
    static var version = ProfileVersion()
    static var offline = false
    override class func canInit(with request:URLRequest) -> Bool { request.url?.lastPathComponent == "focuselle_profile_v1" }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer "+SupabaseAuthMock.accessToken)
        if Self.offline { client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet)); return }
        var body = request.httpBody ?? Data()
        if let input = request.httpBodyStream, body.isEmpty {
            input.open(); defer { input.close() }
            var buf = [UInt8](repeating:0,count:4096)
            while input.hasBytesAvailable {
                let n = input.read(&buf,maxLength:4096)
                if n <= 0 { break }
                body.append(contentsOf:buf.prefix(n))
            }
        }
        struct Input: Decodable { let expected:Int; let proposed:ProfileCustomization? }
        let params = try! JSONDecoder().decode(Input.self,from:body)
        if let v = params.proposed, params.expected == Self.version.revision, v != Self.version.value {
            precondition(v.valid)
            Self.version = ProfileVersion(revision:params.expected+1,value:v)
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONEncoder().encode(Self.version))
        client?.urlProtocolDidFinishLoading(self)
    }
}
@main @MainActor struct ProfileCustomizationTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-sync-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let suiteA = "focuselle.sync.tests.A.\(UUID().uuidString)", suiteB = "focuselle.sync.tests.B.\(UUID().uuidString)"
        let aDefaults = UserDefaults(suiteName: suiteA)!, bDefaults = UserDefaults(suiteName: suiteB)!
        defer { aDefaults.removePersistentDomain(forName: suiteA); bDefaults.removePersistentDomain(forName: suiteB) }
        let bundle = Bundle(path: FileManager.default.currentDirectoryPath + "/.build/Profile.bundle")!
        let project = SupabaseAuthMock.project
        SupabaseAuthMock.reset(); AccountSyncMock.rows = [:]; AccountSyncMock.requests = 0
        let cloud = SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self])
        let api = AccountSyncClient(project: project, protocolClasses: [ProfileRPCMock.self,AccountSyncMock.self])
        let memoryA = MemoryAccountSessionStore(), memoryB = MemoryAccountSessionStore()
        let a = AppState(defaults: aDefaults, storageURL: temp.appendingPathComponent("A/guest.sqlite"), resourceBundle: bundle,
                         accountConfiguration: nil, supabaseProject: project, cloudClient: cloud, accountSessionStore: memoryA, accountSyncClient: api, proEntitlementClient: ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]))
        let b = AppState(defaults: bDefaults, storageURL: temp.appendingPathComponent("B/guest.sqlite"), resourceBundle: bundle,
                         accountConfiguration: nil, supabaseProject: project, cloudClient: cloud, accountSessionStore: memoryB, accountSyncClient: api, proEntitlementClient: ProEntitlementClient(project:project,protocolClasses:[PlanMock.self]))
        a.closeOnboarding(); b.closeOnboarding()
        a.language = "ru"
        let file = temp.appendingPathComponent("private-name.png")
        let img = NSImage(size:NSSize(width:440,height:310))
        img.lockFocus()
        NSColor(calibratedWhite:0.14,alpha:1).setFill()
        NSRect(x:0,y:0,width:440,height:310).fill()
        NSColor.white.setFill()
        NSBezierPath(ovalIn:NSRect(x:145,y:80,width:150,height:150)).fill()
        NSColor.darkGray.setFill()
        NSBezierPath(ovalIn:NSRect(x:182,y:110,width:105,height:105)).fill()
        img.unlockFocus()
        let png = NSBitmapImageRep(data:img.tiffRepresentation!)!.representation(using:.png,properties:[:])!
        try png.write(to:file)
        let photo = try ProfileCustomization.photo(from:file)
        let v = ProfileCustomization(name:"Алексей Орлов",nickname:"alex_orlov",photo:photo)
        precondition(v.valid && v.image?.width == 256 && v.image?.height == 256)
        precondition(photo.range(of:Data("private-name".utf8)) == nil)
        for data in [Data("bad".utf8), Data(count:ProfileCustomization.maxSource+1)] {
            try data.write(to:file)
            precondition((try? ProfileCustomization.photo(from:file)) == nil)
        }
        precondition(!ProfileCustomization(name:String(repeating:"я",count:61)).valid)
        precondition(!ProfileCustomization(nickname:"@test").valid)
        precondition(!ProfileCustomization(photo:Data(count:65537)).valid)
        print("PASS raster, size, format, fields")
        for s in [a,b] {
            await s.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
            try await AccountSyncTests.wait { s.profileSnapshot != nil }
            precondition(s.displayedNickname == nil)
        }
        let auth = a.account.session!.account
        let first = a.profileSnapshot!
        precondition(a.saveProfile(v,from:first))
        precondition(a.displayedNickname == "@alex_orlov" && a.account.session!.account == auth)
        precondition(!a.saveProfile(.init(),from:first))
        // Wrong property-list type or impossible revision must not look like a
        // fresh profile. Use a disposable suite so the real fixture remains.
        let brokenSuite="focuselle.profile.invalid."+UUID().uuidString
        let broken=UserDefaults(suiteName:brokenSuite)!
        defer {broken.removePersistentDomain(forName:brokenSuite)}
        let key="profile.v1."+first.scope.identifier
        broken.set("not a profile",forKey:key)
        precondition(ProfileCache.load(broken,scope:first.scope)==nil && broken.string(forKey:key)=="not a profile")
        let invalidMemory=MemoryAccountSessionStore();invalidMemory.value=a.account.session
        let invalidState=AppState(defaults:broken,storageURL:temp.appendingPathComponent("broken/guest.sqlite"),resourceBundle:bundle,
            accountConfiguration:nil,supabaseProject:project,cloudClient:cloud,accountSessionStore:invalidMemory,accountSyncClient:api)
        await invalidState.account.restore()
        try await AccountSyncTests.wait {invalidState.profileCacheIssue}
        precondition(invalidState.profileSnapshot==nil)
        invalidState.retryProfileCache()
        precondition(invalidState.profileCacheIssue && broken.string(forKey:key)=="not a profile")
        var invalid=ProfileCache();invalid.local.revision=Int.max
        precondition((try? invalid.save(broken,scope:first.scope))==nil && broken.string(forKey:key)=="not a profile")
        broken.set(Data(count:256_001),forKey:key)
        precondition(ProfileCache.load(broken,scope:first.scope)==nil)
        var conflict=ProfileCache();conflict.conflict=ProfileVersion(revision:0,value:ProfileCustomization(name:"Conflict"))
        precondition(!conflict.valid)
        let persistent = ProfileCache.load(aDefaults,scope:first.scope)
        precondition(persistent?.local.value == v && persistent?.dirty == true)
        let other = AccountSession(token:"fixture",expiresAt:Date().timeIntervalSince1970+600,
                                   account:AccountIdentity(id:UUID().uuidString,username:"Other"))
        precondition(ProfileCache.load(aDefaults,scope:SyncScope(project:project,session:other)!)?.local.value == ProfileCustomization())
        // Fresh controller and defaults handle, restored test session, no network.
        SupabaseAuthMock.networkUnavailable = true
        do {
            let reopened = AppState(defaults:UserDefaults(suiteName:suiteA)!,
                storageURL:temp.appendingPathComponent("reopen/guest.sqlite"),resourceBundle:bundle,
                accountConfiguration:nil,supabaseProject:project,cloudClient:cloud,
                accountSessionStore:memoryA,accountSyncClient:api)
            await reopened.account.restore()
            try await AccountSyncTests.wait { reopened.profileSnapshot != nil && reopened.account.offline }
            precondition(reopened.displayedName == v.name && reopened.displayedPhoto != nil)
        }
        SupabaseAuthMock.networkUnavailable = false
        print("PASS offline restore after restarting controller")
        try await fixtures(a)
        for s in [a,b] {
            precondition(s.enableAccountSync(importExisting:false))
            try await AccountSyncTests.wait { s.profileSnapshot?.cache.local.revision == 1 }
        }
        precondition(b.displayedName == v.name && b.displayedPhoto != nil)
        let edited = ProfileCustomization(name:"Обновлённое имя")
        precondition(a.saveProfile(edited,from:a.profileSnapshot!))
        try await AccountSyncTests.wait { a.profileSnapshot?.cache.local.revision == 2 }
        precondition(b.saveProfile(.init(name:"Другая версия"),from:b.profileSnapshot!))
        try await AccountSyncTests.wait { b.profileSnapshot?.cache.conflict != nil }
        precondition(b.resolveProfile(b.profileSnapshot!,keepingLocal:false))
        precondition(b.displayedName == edited.name && b.displayedPhoto == nil)
        ProfileRPCMock.offline = true
        precondition(a.saveProfile(v,from:a.profileSnapshot!))
        try await Task.sleep(for:.milliseconds(350))
        precondition(a.profileSnapshot?.cache.dirty == true)
        ProfileRPCMock.offline = false
        a.syncAccountNow()
        try await AccountSyncTests.wait { a.profileSnapshot?.cache.local.revision == 3 }
        precondition(b.saveProfile(.init(name:"Мой вариант"),from:b.profileSnapshot!))
        try await AccountSyncTests.wait { b.profileSnapshot?.cache.conflict != nil }
        precondition(b.resolveProfile(b.profileSnapshot!,keepingLocal:true))
        try await AccountSyncTests.wait { b.profileSnapshot?.cache.local.revision == 4 }
        precondition(b.saveProfile(.init(),from:b.profileSnapshot!))
        try await AccountSyncTests.wait { b.profileSnapshot?.cache.local.revision == 5 }
        precondition(b.displayedName == auth.username && b.displayedNickname == nil)
        // The deployed focus-only workspace RPC cannot acknowledge newer
        // calendar records. A server profile edit must still be fetched.
        AccountSyncMock.version=1
        let now=Date()
        let item=Pastime(id:"profile-sync-calendar-fixture",category:"work",minutes:15,energy:1,resource:"screen",name:"Local calendar",detail:nil)
        b.day.activityPlans=[ActivityPlan(item:item,day:LocalDay.string(now),startMinute:nil)]
        let remote=ProfileCustomization(name:"Имя с другого Mac",nickname:"other_mac")
        ProfileRPCMock.version=ProfileVersion(revision:6,value:remote)
        b.syncAccountNow()
        try await AccountSyncTests.wait { b.profileSnapshot?.cache.local.revision == 6 && b.displayedName == remote.name }
        try await AccountSyncTests.wait { b.accountSyncStatus == .idle }
        precondition(b.day.activityPlans?.contains(where:{$0.item.id==item.id})==true,
                     "Unsupported calendar records remain local while profile sync succeeds")
        AccountSyncMock.version=3
        print("PASS profile sync independent of workspace compatibility")
        let stale = a.profileSnapshot!
        await a.account.logout()
        precondition(a.profileSnapshot == nil && a.displayedPhoto == nil && a.displayedName == nil)
        precondition(!a.saveProfile(.init(),from:stale))
        SupabaseAuthMock.reset()
        SupabaseAuthMock.handler = { request, _ in
            var user = SupabaseAuthMock.user(provider:"email")
            user["id"] = other.account.id
            if request.url?.lastPathComponent == "token" {
                var response = try! JSONSerialization.jsonObject(with:SupabaseAuthMock.session(provider:"email")) as! [String:Any]
                response["user"] = user
                return (200,SupabaseAuthMock.json(response))
            }
            return (200,SupabaseAuthMock.json(user))
        }
        await a.account.authenticate(username:SupabaseAuthMock.email,password:"tested-password",register:false)
        try await AccountSyncTests.wait { a.profileSnapshot?.scope.accountID == other.account.id.lowercased() }
        precondition(a.displayedPhoto == nil && a.displayedNickname == nil && a.displayedName == auth.username)
        precondition(!a.saveProfile(v,from:stale) && !a.accountSyncEnabled)
        print("PASS second identity with same login label")
        TelegramAvatarMock.reset()
        SupabaseAuthMock.reset()
        SupabaseAuthMock.pictureURL = TelegramAvatarMock.first.absoluteString
        let suiteT = "profile.telegram."+UUID().uuidString
        let td = UserDefaults(suiteName:suiteT)!
        defer { td.removePersistentDomain(forName:suiteT) }
        let telegram = AppState(defaults:td,storageURL:temp.appendingPathComponent("telegram/guest.sqlite"),
            resourceBundle:bundle,accountConfiguration:nil,supabaseProject:project,cloudClient:cloud,
            accountSessionStore:MemoryAccountSessionStore(),
            accountAvatarClient:TelegramAvatarClient(protocolClasses:[TelegramAvatarMock.self]),accountSyncClient:api)
        telegram.language = "ru"
        await telegram.account.signInWithTelegram { url,_ in
            SupabaseAuthMock.expectedChallenge = URLComponents(url:url,resolvingAgainstBaseURL:false)!
                .queryItems!.first(where: { $0.name == "code_challenge" })!.value
            return URL(string:"dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        }
        try await AccountSyncTests.wait { telegram.displayedPhoto?.width == 96 && telegram.profileSnapshot != nil }
        let identity = telegram.account.session!.account
        precondition(telegram.displayedName=="Test Profile" && telegram.displayedNickname=="@testtelegram")
        let defaults=ProfileCustomization().displayed(using:identity)
        precondition(defaults.name=="Test Profile" && defaults.nickname=="testtelegram")
        precondition(defaults.stored(against:defaults)==ProfileCustomization(),"Unchanged provider values remain defaults")
        precondition(telegram.saveProfile(v,from:telegram.profileSnapshot!) && telegram.displayedPhoto?.width == 256)
        precondition(telegram.saveProfile(.init(),from:telegram.profileSnapshot!))
        precondition(telegram.displayedPhoto?.width == 96 && telegram.account.session!.account == identity && telegram.displayedNickname=="@testtelegram")
        let fixture=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:900,height:610),styleMask:[.borderless],backing:.buffered,defer:false)
        fixture.appearance=NSAppearance(named:.darkAqua)
        fixture.contentView=NSHostingView(rootView:ProfileEditor(state:telegram,palette:FocusPalette(phase:.focus,dark:true),original:telegram.profileSnapshot!,dismiss:{}).environment(\.colorScheme,.dark).frame(width:900,height:610))
        fixture.orderFront(nil)
        try await Task.sleep(for:.milliseconds(220))
        try capture(fixture.contentView!,URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/profile-previews/telegram-prefilled-dark.png"))
        fixture.orderOut(nil)
        print("PASS Telegram photo restore without identity changes")
        print("PASS local persistence, scoped cache, identity, logout, offline retry, conflicts both ways, reset")
    }
    static func fixtures(_ state:AppState) async throws {
        let folder = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/profile-previews")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        func show<V:View>(_ view:V,_ w:CGFloat,_ h:CGFloat,_ dark:Bool) -> NSWindow {
            let win = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:w,height:h),styleMask:[.borderless],backing:.buffered,defer:false)
            win.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            win.contentView = NSHostingView(rootView:view.environment(\.colorScheme,dark ? .dark : .light).frame(width:w,height:h))
            win.orderFront(nil)
            return win
        }
        for dark in [false,true] {
            let palette = FocusPalette(phase:.focus,dark:dark)
            let theme = dark ? "dark" : "light"
            for w:CGFloat in [330,440,900] {
                let win = show(ProfileEditor(state:state,palette:palette,original:state.profileSnapshot!,dismiss:{}),w,w == 330 ? 420 : 610,dark)
                try await Task.sleep(for:.milliseconds(220))
                try capture(win.contentView!,folder.appendingPathComponent("editor-\(Int(w))-\(theme).png"))
                win.orderOut(nil)
            }
            let win = show(AccountProfilePage(state:state,account:state.account,palette:palette),410,530,dark)
            try await Task.sleep(for:.milliseconds(220))
            try capture(win.contentView!,folder.appendingPathComponent("profile-\(theme).png"))
            PlanNavigationTests.click(win,at:NSPoint(x:347,y:405))
            try await Task.sleep(for:.milliseconds(75))
            try capture(win.contentView!,folder.appendingPathComponent("entry-motion-"+theme+".png"))
            try await Task.sleep(for:.milliseconds(350))
            let entry = folder.appendingPathComponent("entry-"+theme+".png")
            try capture(win.contentView!,entry)
            let before = try Data(contentsOf:folder.appendingPathComponent("profile-"+theme+".png"))
            let after = try Data(contentsOf:entry)
            precondition(before != after)
            PlanNavigationTests.click(win,at:NSPoint(x:366,y:489))
            try await Task.sleep(for:.milliseconds(75))
            try capture(win.contentView!,folder.appendingPathComponent("exit-motion-"+theme+".png"))
            try await Task.sleep(for:.milliseconds(350))
            let returned=folder.appendingPathComponent("returned-"+theme+".png")
            try capture(win.contentView!,returned)
            let returnedData=try Data(contentsOf:returned)
            precondition(returnedData != after)
            print("PASS profile entry and return "+theme)
            win.orderOut(nil)
        }
    }
    static func capture(_ view: NSView, _ url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }
}
