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
        let expectedRegistration = ISO8601DateFormatter().date(from: "2025-11-15T12:34:56Z")!
        precondition(abs(controller.session!.account.registeredAt!.timeIntervalSince(expectedRegistration) - 0.123456) < 0.002)
        let legacy = try JSONDecoder().decode(AccountIdentity.self, from: Data("{\"id\":\"old\",\"username\":\"legacy\"}".utf8))
        precondition(legacy.registeredAt == nil)
        SupabaseAuthMock.createdAt = "2025-11-15T12:34:56Z"
        let plainDate = try await client.profile(token: controller.session!.token, provider: "email")
        precondition(plainDate.registeredAt == expectedRegistration)
        for malformed: Any? in [nil, "invalid", 123] {
            SupabaseAuthMock.createdAt = malformed
            let identity = try await client.profile(token: controller.session!.token, provider: "email")
            precondition(identity.registeredAt == nil && identity.username == email)
        }
        SupabaseAuthMock.createdAt = "2025-11-15T12:34:56.123456Z"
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
        // Bot login is a separate, opt-in OAuth identity; never silently relabel
        // an official token response as a bot account or replace an existing session.
        SupabaseAuthMock.reset()
        let both = SupabaseProject(url: project.origin.absoluteString, key: project.publicKey,
                                   telegramEnabled: true, telegramBotEnabled: true)!
        let botOnly = SupabaseProject(url: project.origin.absoluteString, key: project.publicKey,
                                      telegramBotEnabled: true)!
        precondition(project.primaryTelegramProvider == .official && !project.telegramBotEnabled)
        precondition(botOnly.primaryTelegramProvider == .bot && !botOnly.permits(.official))
        let configuration = SupabaseProject.configured(["FOCUSELLE_SUPABASE_URL": project.origin.absoluteString,
            "FOCUSELLE_SUPABASE_PUBLISHABLE_KEY": project.publicKey, "FOCUSELLE_TELEGRAM_BOT_ENABLED": "1"])!
        precondition(configuration.telegramBotEnabled && !configuration.telegramEnabled)
        do { _ = try client.startTelegram(provider: .bot); fatalError("Bot default enabled") }
        catch AccountFailure.registrationUnavailable {}
        let botClient = SupabaseAuthClient(project: both, protocolClasses: [SupabaseAuthMock.self])
        let botStore = MemoryAccountSessionStore()
        let bot = AccountController(configuration: nil, project: both, cloudClient: botClient, sessionStore: botStore)
        func browser(_ url: URL, _ scheme: String, expect: String) throws -> URL {
            let fields = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
            precondition(fields["provider"] == expect && fields["code_challenge"]?.count == 43)
            precondition(fields["scopes"] == (expect == "custom:telegram-bot" ? "profile" : "openid profile"))
            SupabaseAuthMock.expectedChallenge = fields["code_challenge"]
            return URL(string: "dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        }
        // Wrong provider response fails before persistence.
        func nativeBrowser(_ url: URL) -> Bool {
            precondition(url.absoluteString == "https://focuselle-auth.netlify.app/telegram-login.html#mode=native&start=" + SupabaseAuthMock.brokerStart + "&pin=" + SupabaseAuthMock.brokerPIN + "&bot=focuselle_bot")
            precondition(!url.absoluteString.contains(SupabaseAuthMock.brokerBrowser) && !url.absoluteString.contains(SupabaseAuthMock.brokerCSRF))
            return true
        }
        await bot.signInWithTelegram(openNativeBrowser: nativeBrowser) { _, _ in fatalError("Bot opened callback browser") }
        precondition(bot.failure == .invalidSession && bot.session == nil && botStore.value == nil)
        SupabaseAuthMock.oauthResponseProvider = "custom:telegram-bot"
        await bot.signInWithTelegram(openNativeBrowser: nativeBrowser) { _, _ in fatalError("Bot opened callback browser") }
        precondition(bot.session?.account.provider == "custom:telegram-bot" && bot.session?.account.id == SupabaseAuthMock.botID)
        let botSession = bot.session
        await bot.signInWithTelegram(provider: .official) { _, _ in fatalError("Opened login while signed in") }
        precondition(bot.session == botSession)
        await bot.refresh()
        precondition(bot.session?.account.provider == "custom:telegram-bot" && !bot.offline)
        await bot.logout()
        SupabaseAuthMock.reset()
        await bot.signInWithTelegram(provider: .official) { url, scheme in try browser(url, scheme, expect: "custom:telegram") }
        precondition(bot.session?.account.provider == "custom:telegram" && bot.session?.account.id == SupabaseAuthMock.id)
        precondition(bot.session?.account.id != botSession?.account.id)
        await bot.logout()
        print("PASS: explicit bot opt-in, independent provider identity, mismatch rejection, official fallback and no session replacement")
        // A broker challenge and its capability never enter Chrome. Verify each
        // untrusted redirect fails closed, then denial/expiry/cancellation.
        for fault in ["evil-broker", "evil-page", "duplicate", "evil-finish", "wrong-state", "evil-callback", "expired"] {
            SupabaseAuthMock.reset(); SupabaseAuthMock.botFault = fault
            do {
                _ = try await botClient.pollTelegramBot(try botClient.startTelegram(), interval: .milliseconds(5), openBrowser: nativeBrowser)
                fatalError("Accepted invalid broker response")
            } catch let failure as AccountFailure { precondition(failure == (fault == "expired" ? .oauthExpired : .oauthCallback)) }
        }
        SupabaseAuthMock.reset(); SupabaseAuthMock.botStatus = "pending-then-approved"
        let polled = try await botClient.pollTelegramBot(try botClient.startTelegram(), interval: .milliseconds(5), openBrowser: nativeBrowser)
        precondition(SupabaseAuthMock.botPollCount == 2 && polled.absoluteString == "dev.focuselle.auth://signin/callback?code=mock-oauth-code")
        SupabaseAuthMock.reset(); SupabaseAuthMock.networkUnavailable = true
        do { _ = try await botClient.pollTelegramBot(try botClient.startTelegram(), openBrowser: nativeBrowser); fatalError("No network error") }
        catch AccountFailure.unavailable {}
        SupabaseAuthMock.reset(); SupabaseAuthMock.botStatus = "denied"
        do { _ = try await botClient.pollTelegramBot(try botClient.startTelegram(), openBrowser: nativeBrowser); fatalError("Accepted denial") }
        catch AccountFailure.oauthDenied {}
        SupabaseAuthMock.reset(); SupabaseAuthMock.botStatus = "pending"
        do { _ = try await botClient.pollTelegramBot(try botClient.startTelegram(), timeout: .milliseconds(50), interval: .milliseconds(5), openBrowser: nativeBrowser); fatalError("No timeout") }
        catch AccountFailure.oauthExpired {}
        SupabaseAuthMock.reset(); SupabaseAuthMock.botStatus = "pending"
        let cancelledBot = Task { @MainActor in
            try await botClient.pollTelegramBot(try botClient.startTelegram(), interval: .milliseconds(5), openBrowser: nativeBrowser)
        }
        while SupabaseAuthMock.botPollCount < 1 { await Task.yield() }
        cancelledBot.cancel()
        do { _ = try await cancelledBot.value; fatalError("Cancellation ignored") } catch is CancellationError {}
        print("PASS: native bot polling, capability redaction, strict chain, expiry, denial, cancellation")
        // Inject a non-launching browser opener. Exercise the exact continuation
        // coordinator used by NSWorkspace/AppDelegate without any browser/UI.
        let external = ExternalOAuthCallback()
        let authorization = try botClient.startTelegram().authorizationURL
        let callback = URL(string: "dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        precondition(!external.receive(callback))
        let attempt = Task { @MainActor in
            try await external.authenticate(authorization) { opened in
                precondition(opened == authorization); return true
            }
        }
        while !external.isPending { await Task.yield() }
        do { _ = try await external.authenticate(authorization) { _ in fatalError("Duplicate opened") }; fatalError("Allowed duplicate") }
        catch AccountFailure.oauthCallback {}
        precondition(!external.receive(URL(string: "dev.focuselle.auth://evil/callback?code=a")!))
        precondition(!external.receive(URL(string: "dev.focuselle.auth://signin/callback?code=a&token=b")!))
        precondition(external.isPending)
        precondition(external.receive(callback)); precondition(!external.receive(callback))
        let received = try await attempt.value
        precondition(received == callback && !external.isPending)
        let cancelled = Task { @MainActor in try await external.authenticate(authorization) { _ in true } }
        while !external.isPending { await Task.yield() }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Not cancelled") } catch is CancellationError {}
        precondition(!external.receive(callback) && !external.isPending)
        do { _ = try await external.authenticate(authorization, timeout: .milliseconds(5)) { _ in true }; fatalError("No timeout") }
        catch AccountFailure.oauthCallback {}
        precondition(!external.receive(callback) && !external.isPending)
        do { _ = try await external.authenticate(authorization) { _ in false }; fatalError("Opened failed handler") }
        catch AccountFailure.oauthCallback {}
        precondition(!external.isPending)
        let retry = Task { @MainActor in try await external.authenticate(authorization) { _ in true } }
        while !external.isPending { await Task.yield() }
        precondition(external.receive(callback))
        let retried = try await retry.value
        precondition(retried == callback && !external.isPending)
        print("PASS: external browser callback coordinator, URL filtering, single attempt, cancellation, timeout, open failure, retry")
        print("PASS: mock HTTPS email/OTP, Keychain contract, rotation, offline, scoped logout, Telegram PKCE and strict callback validation")
    }
}
