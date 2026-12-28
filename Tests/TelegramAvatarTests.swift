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
