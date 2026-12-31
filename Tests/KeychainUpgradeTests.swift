import Foundation
import Security
import LocalAuthentication

/// Runs as two distinct signed fixture executables using the exact previous
/// store logic and the current store logic, with an isolated temporary keychain.
/// Tests real persistence and auth restore across process replacement;
/// production ACLs and data are never touched.
@main @MainActor struct KeychainUpgradeTests {
    struct Failure:Error,CustomStringConvertible {let description:String; init(_ d:String){description=d}}
    static func check(_ condition:Bool,_ message:String)throws {if !condition{throw Failure(message)}}
    static func main() async throws {
        let args=CommandLine.arguments
        guard args.count==5,let password=ProcessInfo.processInfo.environment["FOCUSELLE_FIXTURE_KEYCHAIN_PASSWORD"],
              args[2].contains("focuselle-upgrade-keychain-") else{throw Failure("Only disposable fixture keychains are supported")}
        // Process-local: never display a password prompt to the owner.
        SecKeychainSetUserInteractionAllowed(false)
        var optional:SecKeychain?
        let mode=args[1],path=args[2],previous=args[3],new=args[4]
        if mode=="legacy" {
            let status=password.withCString{SecKeychainCreate(path,UInt32(password.utf8.count),$0,false,nil,&optional)}
            try check(status==errSecSuccess,"Create fixture Keychain: \(status)")
        } else {
            let status=SecKeychainOpen(path,&optional)
            try check(status==errSecSuccess,"Open fixture Keychain: \(status)")
        }
        guard let keychain=optional else{throw Failure("Missing fixture")}
        let unlock=password.withCString{SecKeychainUnlock(keychain,UInt32(password.utf8.count),$0,true)}
        try check(unlock==errSecSuccess,"Unlock disposable keychain: \(unlock)")
        defer {if mode=="logout"{SecKeychainDelete(keychain)}}
        let project=SupabaseAuthMock.project
        #if LEGACY_KEYCHAIN_FIXTURE
        // At creation, trust only both exact signed test executables. Never
        // edit an existing ACL or authorize an unknown application.
        var trustedOld:SecTrustedApplication?,trustedNew:SecTrustedApplication?,access:SecAccess?
        try check(SecTrustedApplicationCreateFromPath(previous,&trustedOld)==errSecSuccess,"Trust old test binary")
        try check(SecTrustedApplicationCreateFromPath(new,&trustedNew)==errSecSuccess,"Trust new test binary")
        guard let trustedOld,let trustedNew else{throw Failure("Fixture app ACL not created")}
        try check(SecAccessCreate("Focuselle isolated upgrade fixture" as CFString,[trustedOld,trustedNew] as CFArray,&access)==errSecSuccess,"Fixture ACL creation")
        guard let access else{throw Failure("No fixture ACL")}
        let store=KeychainAccountSessionStore(namespace:project.namespace,keychain:keychain,fixtureAccess:access)
        #else
        let store=KeychainAccountSessionStore(namespace:project.namespace,keychain:keychain)
        #endif
        SupabaseAuthMock.reset()
        let controller=AccountController(configuration:nil,project:project,
            cloudClient:SupabaseAuthClient(project:project,protocolClasses:[SupabaseAuthMock.self]),sessionStore:store)
        func lookup(_ legacy:Bool,reference:Bool=false)throws->CFTypeRef? {
            #if LEGACY_KEYCHAIN_FIXTURE
            let service=project.namespace,account="session-v1"
            #else
            let service=legacy ? project.namespace:KeychainAccountSessionStore.service
            let account=legacy ? "session-v1":store.accountKey
            #endif
            let q:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,
                kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false,kSecMatchSearchList as String:[keychain],
                (reference ? kSecReturnRef:kSecReturnAttributes) as String:true,kSecMatchLimit as String:kSecMatchLimitOne]
            var result:CFTypeRef?
            let status=SecItemCopyMatching(q as CFDictionary,&result)
            try check(status==errSecSuccess || status==errSecItemNotFound,"Lookup fixture metadata: \(status)")
            return result
        }
        #if LEGACY_KEYCHAIN_FIXTURE
        try check(mode=="legacy","Wrong fixture executable")
        await controller.authenticate(username:SupabaseAuthMock.email,password:"synthetic-password",register:false)
        guard let session=controller.session else{throw Failure("Previous build login failed")}
        try check(controller.failure==nil && controller.persistent,"Previous build failed to save")
        // Exercise an expired access token plus an unexpired rotating session.
        try store.save(.init(token:session.token,expiresAt:1,account:session.account,refreshToken:session.refreshToken))
        let oldRecord=try lookup(true)
        try check(oldRecord != nil,"Previous build did not persist its original service")
        print("PASS previous signed fixture performs login and writes legacy Keychain record")
        #else
        if mode=="migrate" {
            SupabaseAuthMock.networkUnavailable=true
            await controller.restore()
            try check(controller.session?.account.id==SupabaseAuthMock.id && controller.offline,"Offline restore failed during upgrade")
            let old=try lookup(true),new=try lookup(false) as? [String:Any]
            try check(old==nil && new?[kSecAttrService as String] as? String=="Focuselle","Legacy item was not renamed")
            SupabaseAuthMock.networkUnavailable=false
            await controller.refresh()
            let persisted=try store.load()
            try check(controller.session?.refreshToken=="refresh_test_1_rotated" && persisted==controller.session && !controller.offline,"Rotating refresh was not persisted")
            print("PASS replacement signed fixture restores offline, atomically migrates, refreshes and persists session")
        } else if mode=="reopen" || mode=="logout" {
            SupabaseAuthMock.lastRefresh="refresh_test_1_rotated"
            await controller.restore()
            try check(controller.session?.account.id==SupabaseAuthMock.id && controller.failure==nil && !controller.offline,"New process failed to restore authenticated session")
            if mode=="logout" {
                await controller.logout()
                let result=try store.load();let old=try lookup(true);let new=try lookup(false)
                try check(controller.session==nil && result==nil && old==nil && new==nil,"Logout left persisted credentials")
                print("PASS logout removes both locations from disposable Keychain")
            } else {print("PASS another fresh process restores rotated token without signing in")}
        } else {throw Failure("Unknown phase")}
        #endif
    }
}
