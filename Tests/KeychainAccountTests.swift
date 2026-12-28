import Foundation
@main struct KeychainProbe {
    static func main() throws {
        let store = KeychainAccountSessionStore(namespace: "dev.focuselle.auth.test." + UUID().uuidString)
        let session = AccountSession(token: "fake-access", expiresAt: 123,
             account: AccountIdentity(id: "fake", username: "test@example.invalid", provider: "email"), refreshToken: "fake-refresh")
        defer { try? store.clear() }
        let initial = try store.load()
        precondition(initial == nil)
        try store.save(session)
        let first = try store.load()
        precondition(first == session)
        let next = AccountSession(token: "fake-access-rotated", expiresAt: 456, account: session.account, refreshToken: "fake-refresh-rotated")
        try store.save(next)
        let second = try store.load()
        precondition(second == next)
        try store.clear()
        let removed = try store.load()
        precondition(removed == nil)
        print("PASS: actual disposable macOS Keychain save/read/update/delete")
    }
}
