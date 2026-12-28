import Foundation

@main
struct SupabaseAuthTests {
    @MainActor static func main() async throws {
        let project = SupabaseAuthMock.project
        precondition(SupabaseProject(url: "http://abcdefghijklmnopqrst.supabase.co", key: project.publicKey) == nil)
        precondition(SupabaseProject(url: "https://abcdefghijklmnopqrst.supabase.co.evil.example", key: project.publicKey) == nil)
        precondition(SupabaseProject(url: project.origin.absoluteString, key: "sb_secret_test") == nil)
        precondition(SupabaseProject(url: project.origin.absoluteString + "/evil", key: project.publicKey) == nil)
        func anon(role: String, ref: String) -> String {
            let b64 = SupabaseAuthMock.json(["role": role, "ref": ref]).base64EncodedString()
                .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
            return "header.\(b64).signature"
        }
        precondition(SupabaseProject(url: project.origin.absoluteString, key: anon(role: "anon", ref: "abcdefghijklmnopqrst")) != nil)
        precondition(SupabaseProject(url: project.origin.absoluteString, key: anon(role: "service_role", ref: "abcdefghijklmnopqrst")) == nil)
        precondition(SupabaseProject(url: project.origin.absoluteString, key: anon(role: "anon", ref: "bbbbbbbbbbbbbbbbbbbb")) == nil)
        SupabaseAuthMock.reset()
        let store = MemoryAccountSessionStore()
        let client = SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self])
        let controller = AccountController(configuration: nil, project: project, cloudClient: client, sessionStore: store)
        let email = SupabaseAuthMock.email
        precondition(controller.telegramAvailable && controller.isCloud)
        await controller.authenticate(username: email, password: "temporary-test-password", register: true)
        precondition(controller.confirmationEmail == email && controller.session == nil && store.value == nil)
        await controller.confirm(code: "000000")
        precondition(controller.failure == .invalidCode && controller.session == nil)
        await controller.resendConfirmation()
        precondition(controller.resendNotice)
        await controller.confirm(code: "123456")
        precondition(controller.session?.account.username == email && store.value == controller.session)
        precondition(controller.confirmationEmail == nil)
        let newController = AccountController(configuration: nil, project: project, cloudClient: client, sessionStore: store)
        SupabaseAuthMock.networkUnavailable = true
        await newController.restore()
        precondition(newController.offline && newController.session?.account.username == email)
        SupabaseAuthMock.networkUnavailable = false
        await newController.refresh()
        precondition(!newController.offline && newController.failure == nil)
        // Force access-token refresh without using a real clock or reconnecting provider.
        let saved = store.value!
        store.value = AccountSession(token: saved.token, expiresAt: 1, account: saved.account, refreshToken: saved.refreshToken)
        let refreshed = AccountController(configuration: nil, project: project, cloudClient: client, sessionStore: store)
        await refreshed.restore()
        precondition(refreshed.session?.refreshToken == "refresh_test_1_rotated" && store.value == refreshed.session)
        store.failClear = true
        await refreshed.logout()
        precondition(refreshed.session != nil && refreshed.failure == .secureStore)
        store.failClear = false
        await refreshed.logout()
        precondition(refreshed.session == nil && store.value == nil && SupabaseAuthMock.revoked)
        SupabaseAuthMock.reset()
        await controller.logout() // clear old in-memory test controller; mock only
        SupabaseAuthMock.reset()
        let telegram = AccountController(configuration: nil, project: project, cloudClient: client, sessionStore: store)
        await telegram.signInWithTelegram { url, scheme in
            precondition(url.host == project.origin.host && url.path == "/auth/v1/authorize")
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let fields = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value!) })
            precondition(fields["provider"] == "custom:telegram" && fields["scopes"] == "openid profile")
            precondition(fields["redirect_to"] == "dev.focuselle.auth://signin/callback" && scheme == "dev.focuselle.auth")
            precondition(fields["code_challenge_method"] == "s256" && fields["code_challenge"]?.count == 43)
            precondition(fields["client_secret"] == nil && fields["code_verifier"] == nil)
            SupabaseAuthMock.expectedChallenge = fields["code_challenge"]
            return URL(string: "dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        }
        precondition(telegram.session?.account.provider == "custom:telegram" && telegram.session?.account.username == "Test Profile")
        precondition(store.value == telegram.session)
        await telegram.refresh()
        precondition(!telegram.offline)
        for bad in ["https://signin/callback?code=abc","dev.focuselle.auth://evil/callback?code=a",
                    "dev.focuselle.auth://signin/callback?code=a&code=b","dev.focuselle.auth://signin/callback#access_token=secret",
                    "dev.focuselle.auth://signin/callback?code=a&refresh_token=anything"] {
            do {
                _ = try SupabaseAuthClient.OAuthAttempt.code(from: URL(string: bad)!)
                fatalError("Accepted invalid callback")
            } catch AccountFailure.oauthCallback {}
        }
        SupabaseAuthMock.networkUnavailable = true
        await telegram.logout()
        precondition(telegram.session == nil && store.value == nil && telegram.failure == .logoutOffline)
        print("PASS: mock HTTPS email/OTP, Keychain contract, rotation, offline, scoped logout, Telegram PKCE and strict callback validation")
    }
}
