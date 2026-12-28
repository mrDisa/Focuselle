import Foundation

@main
struct AccountClientTests {
    @MainActor static func main() async throws {
        precondition(AccountConfiguration.development([:]) == nil)
        precondition(AccountConfiguration.development(["FOCUS_ACCOUNT_TEST_PORT": "https://example.com"]) == nil)
        precondition(AccountConfiguration.development(["FOCUS_ACCOUNT_TEST_PORT": "65536"]) == nil)
        guard let config = AccountConfiguration.development(ProcessInfo.processInfo.environment) else {
            fatalError("Missing test port")
        }
        let controller = AccountController(configuration: config)
        let client = AccountClient(configuration: config)
        precondition(controller.session == nil && controller.failure == nil)
        let first = "tester_one", second = "tester_two", password = "temporary-test-password"
        await controller.authenticate(username: first, password: password, register: true)
        guard let session = controller.session else { fatalError("Registration failed: \(String(describing: controller.failure))") }
        precondition(session.account.username == first && !session.isExpired)
        await controller.refresh()
        precondition(controller.failure == nil && controller.session == session)
        let other = try await client.authenticate(.init(username: second, password: password), register: true)
        precondition(other.account.id != session.account.id)
        let otherProfile = try await client.profile(token: other.token)
        precondition(otherProfile == other.account)
        await controller.logout()
        precondition(controller.session == nil && controller.failure == nil)
        do {
            _ = try await client.profile(token: session.token)
            fatalError("Revoked session remained valid")
        } catch AccountFailure.invalidSession {}
        await controller.authenticate(username: first, password: password, register: true)
        precondition(controller.failure == .usernameUnavailable && controller.session == nil)
        await controller.authenticate(username: first, password: "wrong-test-password", register: false)
        precondition(controller.failure == .invalidCredentials && controller.session == nil)
        await controller.authenticate(username: first, password: password, register: false)
        guard let resumed = controller.session else { fatalError("Login failed") }
        precondition(resumed.account == session.account && resumed.token != session.token)
        try await client.logout(token: resumed.token)
        await controller.refresh()
        precondition(controller.session == nil && controller.failure == .invalidSession)
        let remaining = try await client.profile(token: other.token)
        precondition(remaining.id == other.account.id)
        try await client.logout(token: other.token)
        print("PASS: native account client registration, login, refresh, account isolation and revocation")
    }
}
