import Foundation

@main
struct TelegramAvatarTests {
    @MainActor static func main() async throws {
        for bad in [
            "http://cdn4.telesco.pe/file/pic.png", "https://cdn4.telesco.pe.evil.example/file/pic.png",
            "https://cdn4.telesco.pe@evil.example/file/pic.png", "https://cdn4.telesco.pe:444/file/pic.png",
            "https://cdn4.telesco.pe/image.png", "https://cdn4.telesco.pe/file/../evil",
            "https://cdn4.telesco.pe/file/%2e%2e/evil", "https://cdn4.telesco.pe/file/pic.png?token=anything",
            "https://api.telegram.org/file/bot-secret/photo.png", "https://t.me/anything"
        ] { precondition(TelegramAvatarURL.validated(bad) == nil, "Unsafe URL accepted") }
        precondition(TelegramAvatarURL.validated(TelegramAvatarMock.first.absoluteString) == TelegramAvatarMock.first)
        let fixture = TelegramAvatarMock.fixture(width: 512, height: 512)
        let thumbnail = TelegramAvatarClient.decode(fixture, mime: "image/png")
        precondition(thumbnail?.width == 256 && thumbnail?.height == 256)
        precondition(TelegramAvatarClient.decode(fixture, mime: "image/jpeg") == nil)
        precondition(TelegramAvatarClient.decode(Data("<svg/>".utf8), mime: "image/svg+xml") == nil)
        precondition(TelegramAvatarClient.decode(TelegramAvatarMock.fixture(width: 4097, height: 1), mime: "image/png") == nil)
        let photos = TelegramAvatarClient(protocolClasses: [TelegramAvatarMock.self])
        TelegramAvatarMock.reset()
        let rejected = await photos.fetch(URL(string: "https://evil.example/file/avatar.png")!)
        precondition(rejected == nil && TelegramAvatarMock.requests.isEmpty)
        let completed = await photos.fetch(TelegramAvatarMock.first)
        precondition(completed?.width == 96)
        TelegramAvatarMock.responseMIME = "text/html"
        let badMIME = await photos.fetch(TelegramAvatarMock.first)
        precondition(badMIME == nil)
        TelegramAvatarMock.responseMIME = "image/png"
        TelegramAvatarMock.declaredLength = TelegramAvatarClient.maxBytes + 1
        let tooLong = await photos.fetch(TelegramAvatarMock.first)
        precondition(tooLong == nil)
        TelegramAvatarMock.reset()
        SupabaseAuthMock.reset(); SupabaseAuthMock.pictureURL = TelegramAvatarMock.first.absoluteString
        let project = SupabaseAuthMock.project
        let client = SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self])
        let memory = MemoryAccountSessionStore()
        let controller = AccountController(configuration: nil, project: project, cloudClient: client,
                                           sessionStore: memory, avatarClient: photos)
        await controller.signInWithTelegram { url, _ in
            SupabaseAuthMock.expectedChallenge = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                .queryItems!.first(where: { $0.name == "code_challenge" })!.value
            return URL(string: "dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        }
        precondition(controller.session?.account.pictureURL == TelegramAvatarMock.first)
        try await waitFor { controller.avatar?.width == 96 }
        let count = TelegramAvatarMock.requests.count
        await controller.refresh()
        precondition(TelegramAvatarMock.requests.count == count, "Do not duplicate photo downloads during rapid UI redraws")
        SupabaseAuthMock.pictureURL = TelegramAvatarMock.second.absoluteString
        await controller.refresh()
        try await waitFor { controller.avatar?.width == 72 }
        precondition(TelegramAvatarMock.requests.last == TelegramAvatarMock.second)
        SupabaseAuthMock.networkUnavailable = true
        await controller.refresh()
        precondition(controller.offline && controller.avatar?.width == 72)
        SupabaseAuthMock.networkUnavailable = false
        SupabaseAuthMock.pictureURL = "https://evil.example/file/avatar.png"
        await controller.refresh()
        precondition(controller.session?.account.pictureURL == nil && controller.avatar == nil)
        SupabaseAuthMock.pictureURL = TelegramAvatarMock.first.absoluteString
        await controller.refresh()
        try await waitFor { controller.avatar != nil }
        await controller.logout()
        precondition(controller.session == nil && controller.avatar == nil && memory.value == nil)
        // A bot avatar is a verified same-project resource, not profile metadata.
        TelegramAvatarMock.reset(); SupabaseAuthMock.reset()
        let botProject = SupabaseProject(url: project.origin.absoluteString, key: project.publicKey,
                                         telegramBotEnabled: true)!
        let botIdentity = AccountIdentity(id: SupabaseAuthMock.botID, username: "Bot test", provider: "custom:telegram-bot",
                                          pictureURL: TelegramAvatarMock.first)
        precondition(botIdentity.pictureURL == nil)
        let botSession = AccountSession(token: "test_access_token", expiresAt: Date().timeIntervalSince1970 + 300,
                                        account: botIdentity, refreshToken: "refresh_test_1")
        let image = await photos.fetchBot(project: botProject, session: botSession)
        if case .photo(let photo) = image { precondition(photo.width == 100) } else { fatalError("No bot photo") }
        TelegramAvatarMock.botStatus = 204
        if case .missing = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("No 204 clear") }
        TelegramAvatarMock.botStatus = 401
        if case .unauthorized = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("No 401 reject") }
        TelegramAvatarMock.botStatus = 302; TelegramAvatarMock.botRedirect = TelegramAvatarMock.first.absoluteString
        if case .unavailable = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("Accepted redirect") }
        precondition(TelegramAvatarMock.requests.allSatisfy { $0 == TelegramAvatarMock.botURL })
        TelegramAvatarMock.botStatus = 200; TelegramAvatarMock.botRedirect = nil
        TelegramAvatarMock.responseMIME = "image/svg+xml"
        if case .unavailable = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("Accepted SVG") }
        TelegramAvatarMock.responseMIME = "image/jpeg"
        if case .unavailable = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("Accepted wrong raster MIME") }
        TelegramAvatarMock.responseMIME = "image/png"
        TelegramAvatarMock.declaredLength = TelegramAvatarClient.maxBytes + 1
        if case .unavailable = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("Accepted oversized body") }
        TelegramAvatarMock.declaredLength = nil; TelegramAvatarMock.bodyOverride = TelegramAvatarMock.fixture(width: 4097, height: 1)
        if case .unavailable = await photos.fetchBot(project: botProject, session: botSession) {} else { fatalError("Accepted oversized raster") }
        TelegramAvatarMock.reset()
        let wrongProvider = AccountSession(token: botSession.token, expiresAt: botSession.expiresAt,
                                           account: AccountIdentity(id: botIdentity.id, username: "Other", provider: "email"))
        if case .unauthorized = await photos.fetchBot(project: botProject, session: wrongProvider) {} else { fatalError("Accepted other provider") }
        precondition(TelegramAvatarMock.requests.isEmpty)

        let botClient = SupabaseAuthClient(project: botProject, protocolClasses: [SupabaseAuthMock.self])
        let botMemory = MemoryAccountSessionStore()
        // Force a verified token refresh in this disposable controller, with a
        // changed token and response while the original avatar request is delayed.
        SupabaseAuthMock.oauthResponseProvider = "custom:telegram-bot"
        SupabaseAuthMock.expiry = 30
        TelegramAvatarMock.botDelay = true
        let botController = AccountController(configuration: nil, project: botProject, cloudClient: botClient,
            sessionStore: botMemory, avatarClient: photos, avatarCooldown: 0.03)
        await botController.signInWithTelegram(openNativeBrowser: { _ in true }) { _,_ in fatalError("Bot opened callback browser") }
        precondition(botController.session?.account.id == botIdentity.id)
        try await waitFor { TelegramAvatarMock.requests.count == 1 }
        SupabaseAuthMock.accessToken = "rotated_test_token"
        SupabaseAuthMock.expiry = 3600
        TelegramAvatarMock.botExpectedToken = SupabaseAuthMock.accessToken
        TelegramAvatarMock.botDelay = false; TelegramAvatarMock.botWidth = 81
        await botController.refresh()
        try await waitFor { botController.avatar?.width == 81 }
        precondition(botController.session?.token == SupabaseAuthMock.accessToken)
        try await Task.sleep(for: .milliseconds(260))
        precondition(botController.avatar?.width == 81, "Stale avatar overwrote rotated session")
        TelegramAvatarMock.botWidth = 77
        await botController.refresh()
        try await waitFor { botController.avatar?.width == 77 }
        SupabaseAuthMock.networkUnavailable = true
        await botController.refresh()
        precondition(botController.offline && botController.avatar?.width == 77)
        SupabaseAuthMock.networkUnavailable = false
        TelegramAvatarMock.botStatus = 204
        try await Task.sleep(for: .milliseconds(50))
        await botController.refresh()
        try await waitFor { botController.avatar == nil }
        TelegramAvatarMock.botStatus = 200; TelegramAvatarMock.botDelay = true
        try await Task.sleep(for: .milliseconds(50))
        let priorRequests = TelegramAvatarMock.requests.count
        await botController.refresh()
        try await waitFor { TelegramAvatarMock.requests.count > priorRequests }
        await botController.logout()
        try await Task.sleep(for: .milliseconds(260))
        precondition(botController.session == nil && botController.avatar == nil && botMemory.value == nil)
        print("PASS: bot avatar exact project endpoint/headers, no redirects, 204/401, MIME/size/pixels, token rotation, refresh, offline and cancellation")
        print("PASS: Telegram URL allowlist, raster MIME/pixel/byte limits, no credential headers, mock CDN photo updates, offline and logout cleanup")
    }

    @MainActor static func waitFor(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(predicate(), "Avatar did not finish")
    }
}
