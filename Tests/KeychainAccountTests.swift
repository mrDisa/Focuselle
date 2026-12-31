import Foundation
import Security
import LocalAuthentication

@main struct KeychainProbe {
    static func main() throws {
        // A separate disposable keychain, never the owner's login items.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-keychain-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let password = UUID().uuidString
        var isolated: SecKeychain?
        let create = password.withCString { raw in
            SecKeychainCreate(root.appendingPathComponent("fixture.keychain").path, UInt32(password.utf8.count), raw, false, nil, &isolated)
        }
        guard create == errSecSuccess, let keychain = isolated else { throw AccountFailure.secureStore }
        defer {
            SecKeychainDelete(keychain)
            try? FileManager.default.removeItem(at: root)
        }
        let namespace = "dev.focuselle.auth.test." + UUID().uuidString
        let store = KeychainAccountSessionStore(namespace: namespace, keychain: keychain)
        let another = KeychainAccountSessionStore(namespace: namespace+"-other", keychain: keychain)
        let session = AccountSession(token: "fake-access", expiresAt: 123,
            account: AccountIdentity(id: "fake", username: "test@example.invalid", provider: "email"), refreshToken: "fake-refresh")
        let next = AccountSession(token: "fake-access-rotated", expiresAt: 456, account: session.account, refreshToken: "fake-refresh-rotated")

        func query(legacy: Bool, adding: Bool = false) -> [String:Any] {
            var params: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
                kSecAttrService as String:legacy ? namespace:KeychainAccountSessionStore.service,
                kSecAttrAccount as String:legacy ? "session-v1":store.accountKey,
                kSecAttrSynchronizable as String:false]
            if adding { params[kSecUseKeychain as String] = keychain }
            else { params[kSecMatchSearchList as String] = [keychain] }
            let context = LAContext(); context.interactionNotAllowed = true
            params[kSecUseAuthenticationContext as String] = context
            return params
        }
        func metadata(legacy: Bool) -> [String:Any]? {
            var params = query(legacy: legacy)
            params[kSecReturnAttributes as String] = true
            params[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(params as CFDictionary, &item)
            precondition(status == errSecSuccess || status == errSecItemNotFound, "metadata status: \(status)")
            return item as? [String:Any]
        }
        func seedLegacy(_ value:AccountSession) throws {
            var params=query(legacy:true,adding:true)
            params[kSecAttrLabel as String]=namespace
            params[kSecValueData as String]=try JSONEncoder().encode(value)
            let status=SecItemAdd(params as CFDictionary,nil)
            precondition(status==errSecSuccess,"seed status: \(status)")
        }
        func expect(_ expected:AccountSession?, _ target:KeychainAccountSessionStore) throws {
            let result=try target.load()
            precondition(result==expected)
        }
        try expect(nil,store)
        try store.save(session)
        try expect(session,store)
        precondition(metadata(legacy:false)?[kSecAttrService as String] as? String == "Focuselle")
        precondition(metadata(legacy:false)?[kSecAttrLabel as String] as? String == KeychainAccountSessionStore.displayLabel)
        precondition(metadata(legacy:true)==nil)
        try expect(nil,another)
        try another.save(next)
        try store.clear()
        try expect(nil,store)
        try expect(next,another)

        // Legacy restore renames in place, keeping the complete session.
        try seedLegacy(session)
        precondition(metadata(legacy:true)?[kSecAttrLabel as String] as? String == namespace)
        try expect(session,store)
        precondition(metadata(legacy:true)==nil,"legacy service still exists after restore")
        precondition(metadata(legacy:false)?[kSecAttrService as String] as? String == "Focuselle")
        precondition(metadata(legacy:false)?[kSecAttrLabel as String] as? String == KeychainAccountSessionStore.displayLabel)
        try store.save(next)
        try expect(next,store)
        try store.clear()
        try expect(nil,store)

        // Migration and token rotation in the same save; no second old item.
        try seedLegacy(session)
        try store.save(next)
        try expect(next,store)
        precondition(metadata(legacy:true)==nil)
        // If a second old-version client created a stale item, the new one wins.
        try seedLegacy(session)
        try expect(next,store)
        try store.clear()
        precondition(metadata(legacy:true)==nil && metadata(legacy:false)==nil)
        try expect(nil,store)
        try expect(next,another)
        // Malformed legacy records must not migrate or overwrite another scope.
        let invalid=AccountSession(token:"fake",expiresAt:123,account:session.account,refreshToken:nil)
        try seedLegacy(invalid)
        do {
            _=try store.load()
            preconditionFailure("Accepted invalid legacy session")
        } catch AccountFailure.secureStore {}
        precondition(metadata(legacy:true) != nil && metadata(legacy:false) == nil)
        try store.clear()
        try another.clear()
        print("PASS: isolated macOS Keychain, friendly service, in-place legacy migration, session rotation, project isolation, logout clears both")
    }
}
