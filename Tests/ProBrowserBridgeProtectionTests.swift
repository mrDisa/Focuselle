import AppKit
import CryptoKit
import Foundation

/// Exercises the actual host executable, domain-only on-disk transport,
/// BrowserActivity and the production Pro protection policy end-to-end.
/// A synthetic tab observation replaces Chromium in this portable Mac fixture;
/// the ordinary browser profile and its host registration are untouched.
@main @MainActor struct ProBrowserBridgeProtectionTests {
    struct Failure:Error,CustomStringConvertible {let description:String;init(_ d:String){description=d}}
    static func check(_ condition:Bool,_ message:String)throws {if !condition{throw Failure(message)}}
    // Called while the real isolated Chromium instance is running, so the
    // policy consumes the actual extension/host snapshot, not a copied fixture.
    static func chromiumSnapshot(root:URL,expected:String)throws {
        try check(root.deletingLastPathComponent().lastPathComponent.hasPrefix("focuselle-chromium-pilot-") && root.lastPathComponent=="bridge",
            "Only the isolated Chromium bridge is allowed")
        try check(["blocked.focuselle.test","allowed.focuselle.test"].contains(expected),"Unexpected test host")
        let suite="dev.focuselle.chromium-policy."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let ledger=root.appendingPathComponent("pilot-"+UUID().uuidString+".json")
        defer{defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:ledger)}
        let id="com.google.Chrome"
        let browser=BrowserActivity(defaults:defaults,root:root,allowHostInstallation:false)
        browser.selectedID=id;browser.enabled=true;browser.setActivityEnabled(true)
        let now=Date(),account=UUID().uuidString.lowercased()
        let tracker=ActivityTracker(defaults:defaults,url:ledger,source:{
            .init(date:.now,uptime:ProcessInfo.processInfo.systemUptime,status:"active",bundleID:id)
        },systemEvents:false,categoryType:{_ in nil})
        defer{tracker.shutdown()}
        tracker.proProtectionContext={.init(accountID:account,entitled:true,focused:false)}
        tracker.proScheduleProvider={_ in [.init(planID:"actual-tab",title:"Английский",category:"learn",start:now.addingTimeInterval(-15),end:now.addingTimeInterval(60))]}
        tracker.browserSnapshot={id,at in browser.snapshot(for:id,at:at)}
        try check(tracker.updateProProtection(accountID:account){$0.study.setActivation(.calendar);$0.study.websites=["blocked.focuselle.test"]},"Rule setup")
        try check(browser.snapshot(for:id,at:.now)?.domain==expected,"Real browser snapshot changed or expired")
        tracker.start()
        if expected=="blocked.focuselle.test" {
            try check(tracker.proBlockedDomain==expected && tracker.blockedAppID==id,"Actual Chromium blocked site did not trigger policy")
        } else {
            try check(tracker.blockedAppID==nil,"Actual Chromium allowed site was blocked")
        }
        print("PASS calendar protection consumes current real Chromium domain: "+expected)
    }

    static func main()throws {
        let arguments=CommandLine.arguments
        if arguments.count==4,arguments[1]=="--chromium-snapshot" {
            try chromiumSnapshot(root:URL(fileURLWithPath:arguments[2]),expected:arguments[3])
            return
        }
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-bridge-policy-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let suite="dev.focuselle.bridge-policy."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:dir)}
        let id="com.google.Chrome"
        let browser=BrowserActivity(defaults:defaults,root:dir,allowHostInstallation:false)
        browser.selectedID=id;browser.enabled=true
        browser.setActivityEnabled(true)
        var now=Date(),uptime=1000.0
        let tracker=ActivityTracker(defaults:defaults,url:dir.appendingPathComponent("ledger.json"),
            source:{ActivitySample(date:now,uptime:uptime,status:"active",bundleID:id)},systemEvents:false,categoryType:{_ in nil})
        defer{tracker.shutdown()}
        let account=UUID().uuidString.lowercased()
        var entitled=true
        tracker.proProtectionContext={.init(accountID:account,entitled:entitled,focused:false)}
        let start=now.addingTimeInterval(-30),end=now.addingTimeInterval(180)
        tracker.proScheduleProvider={_ in [.init(planID:"calendar",title:"Английский",category:"learn",start:start,end:end)]}
        tracker.browserSnapshot={id,at in browser.snapshot(for:id,at:at)}
        try check(tracker.updateProProtection(accountID:account){
            $0.study.setActivation(.calendar);$0.study.websites=["video.invalid"]
        },"Could not configure rule")
        let manifest=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("Focuselle/Resources/BrowserExtension/manifest.json"))) as! [String:Any]
        let bytes=Data(base64Encoded:manifest["key"] as! String)!
        let extensionID=SHA256.hash(data:bytes).prefix(16).flatMap{[Character(UnicodeScalar(97+Int($0>>4))!),Character(UnicodeScalar(97+Int($0&15))!)]}.map(String.init).joined()
        let origin="chrome-extension://"+extensionID+"/"
        let input=Pipe(),output=Pipe()
        let host=Process();host.executableURL=root.appendingPathComponent(".build/FocuselleBrowserHostFixture")
        host.arguments=["--browser",id,"--origin",origin,origin]
        host.environment=ProcessInfo.processInfo.environment.merging(["FOCUSELLE_BROWSER_TEST_ROOT":dir.path]){_,new in new}
        host.standardInput=input;host.standardOutput=output
        try host.run()
        defer{try? input.fileHandleForWriting.close();if host.isRunning{host.terminate()}}
        func read(_ length:Int)throws->Data {
            var data=Data()
            while data.count<length {
                guard let part=try output.fileHandleForReading.read(upToCount:length-data.count),!part.isEmpty else{throw Failure("Host closed")}
                data.append(part)
            }
            return data
        }
        func receive()throws->[String:Any] {
            let size=try read(4).withUnsafeBytes{$0.loadUnaligned(as:UInt32.self)}
            guard size>0,size<=4096 else{throw Failure("Invalid frame")}
            return try JSONSerialization.jsonObject(with:read(Int(size))) as! [String:Any]
        }
        let hello=try receive()
        try check(hello["type"] as? String=="hello" && hello["allowed"] as? Bool==true,"Consent handshake")
        let session=hello["session"] as! String
        var seq=0
        @discardableResult func send(_ status:String,_ domain:String?=nil)throws->Bool {
            seq+=1
            var request:[String:Any]=["version":1,"type":"snapshot","session":session,"sequence":seq,
                "status":status,"observedAt":Date().timeIntervalSince1970*1000]
            if let domain{request["domain"]=domain}
            let data=try JSONSerialization.data(withJSONObject:request)
            var size=UInt32(data.count)
            try withUnsafeBytes(of:&size){try input.fileHandleForWriting.write(contentsOf:Data($0))}
            try input.fileHandleForWriting.write(contentsOf:data)
            let ack=try receive()
            now=Date();uptime+=1
            tracker.refresh(reminders:false)
            return ack["allowed"] as? Bool==true
        }
        // Consent for website collection is separate from application tracking.
        try send("domain","watch.video.invalid")
        try check(tracker.blockedAppID==nil && !tracker.enabled,"Blocked before activity consent")
        tracker.start()
        try check(tracker.proBlockedDomain=="watch.video.invalid","Real bridge did not trigger scheduled protection")
        try send("domain","video.invalid.lookalike")
        try check(tracker.blockedAppID==nil,"Lookalike host should not match")
        try send("domain","safe.invalid")
        try check(tracker.blockedAppID==nil,"Safe tab remained shielded")
        try send("domain","video.invalid")
        try check(tracker.proBlockedDomain=="video.invalid","Second blocked tab not observed")
        try send("inactive")
        try check(tracker.blockedAppID==nil,"Inactive/private tab retained protection")
        try send("domain","video.invalid")
        now=now.addingTimeInterval(10.1);uptime+=10.1;tracker.refresh(reminders:false)
        try check(tracker.blockedAppID==nil,"Stale domain failed open")
        try send("domain","video.invalid")
        try check(tracker.proShieldActive,"Fresh snapshot missing after stale")
        entitled=false;tracker.refreshProProtection()
        try check(tracker.blockedAppID==nil,"Revoked entitlement did not release")
        entitled=true;tracker.refreshProProtection()
        try check(tracker.proShieldActive,"Restored entitlement did not restore")
        browser.setActivityEnabled(false)
        let allowed=try send("domain","video.invalid")
        try check(!allowed && tracker.blockedAppID==nil,"Consent revocation did not release")
        browser.setActivityEnabled(true)
        try send("domain","video.invalid")
        try check(tracker.proShieldActive,"Reenabled collection not observed")
        try input.fileHandleForWriting.close();host.waitUntilExit()
        now=Date();uptime+=1;tracker.refresh(reminders:false)
        try check(host.terminationStatus==0 && tracker.blockedAppID==nil,"Disconnected native host left a shield")
        print("PASS real native host -> domain snapshot -> BrowserActivity -> calendar protection, safe lookalikes, safe/inactive tabs, stale data, Pro revoke, separate consent and disconnect")
    }
}
