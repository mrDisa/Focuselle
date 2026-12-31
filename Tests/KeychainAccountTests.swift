import Foundation
import Security
import LocalAuthentication
@main struct KeychainProbe {
    static func main() throws {
        let namespace = "dev.focuselle.auth.test." + UUID().uuidString
        let store = KeychainAccountSessionStore(namespace: namespace)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: namespace, kSecAttrAccount as String: "session-v1",
            kSecAttrSynchronizable as String: false]
        func label() -> String? {
            var params = query
            params[kSecReturnAttributes as String] = true
            params[kSecMatchLimit as String] = kSecMatchLimitOne
            let context = LAContext(); context.interactionNotAllowed = true
            params[kSecUseAuthenticationContext as String] = context
            var item: CFTypeRef?
            guard SecItemCopyMatching(params as CFDictionary, &item) == errSecSuccess else { return nil }
            return (item as? [String: Any])?[kSecAttrLabel as String] as? String
        }
        let session = AccountSession(token: "fake-access", expiresAt: 123,
             account: AccountIdentity(id: "fake", username: "test@example.invalid", provider: "email"), refreshToken: "fake-refresh")
        defer { try? store.clear() }
        let initial = try store.load()
        precondition(initial == nil)
        try store.save(session)
        let first = try store.load()
        precondition(first == session && label() == KeychainAccountSessionStore.displayLabel)
        // Emulate the old unlabelled item without touching any real account.
        precondition(SecItemUpdate(query as CFDictionary, [kSecAttrLabel as String: namespace] as CFDictionary) == errSecSuccess)
        precondition(label() == namespace)
        let legacy = try store.load()
        precondition(legacy == session)
        let next = AccountSession(token: "fake-access-rotated", expiresAt: 456, account: session.account, refreshToken: "fake-refresh-rotated")
        try store.save(next)
        let second = try store.load()
        precondition(second == next && label() == KeychainAccountSessionStore.displayLabel)
        try store.clear()
        let removed = try store.load()
        precondition(removed == nil)
        print("PASS: disposable macOS Keychain label on create and legacy update, session preserved, delete")
    }
}
