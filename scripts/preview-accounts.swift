import AppKit
import SwiftUI

@main
struct AccountPreview {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/account-previews")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-account-preview-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suite = "dev.focuselle.account-preview." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let bundle = Bundle(path: root.appendingPathComponent(".build/Focuselle.app").path)!
        let local = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("local.sqlite"),
                             resourceBundle: bundle, accountConfiguration: nil, supabaseProject: nil)
        local.language = "ru"
        local.addTask(title: "Локальный план")
        let before = local.tasks
        precondition(ProfileAvatar.initials(for: "test_user") == "TU")
        precondition(ProfileAvatar.initials(for: "tester") == "TE")
        precondition(ProfileAvatar.initials(for: "___") == "?")
        // Exercise the same destination action supplied to the popover rows,
        // including a second destination while settings is already displayed.
        let originalRequest = local.settingsRequest
        ProfileMenuEntry.profile.open(in: local)
        precondition(local.showsAccountAuth)
        precondition(local.settingsRequest == originalRequest)
        try await render(WorkspaceView(state: local, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("avatar-guest-profile.png"))
        ProfileMenuEntry.general.open(in: local)
        precondition(local.screen == .settings && local.settingsArea == .general)
        precondition(local.settingsRequest == originalRequest + 1 && !local.showsAccountAuth)
        try await render(WorkspaceView(state: local, showMini: {}), size: CGSize(width: 340, height: 650),
                   to: output.appendingPathComponent("avatar-guest-general-compact.png"), dark: true)
        let lightPalette = FocusPalette(phase: .focus, dark: false)
        try await render(ProfileMenuContent(state: local, account: local.account, palette: lightPalette) {
            $0.open(in: local)
        }, size: CGSize(width: 252, height: 155),
                   to: output.appendingPathComponent("avatar-menu-guest.png"))
        try await render(SettingsView(state: local, initialArea: .account), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("local-only.png"))
        guard let config = AccountConfiguration.development(ProcessInfo.processInfo.environment) else {
            fatalError("Run with a disposable test server")
        }
        let state = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("local.sqlite"),
                             resourceBundle: bundle, accountConfiguration: config, supabaseProject: nil)
        state.language = "ru"
        precondition(state.tasks.map(\.id) == before.map(\.id))
        try await render(SettingsView(state: state, initialArea: .account), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("sign-in.png"), dark: true)
        try await render(AccountAuthPage(state: state, account: state.account,
                                         palette: FocusPalette(phase: .focus, dark: false), initialEmail: true),
                    size: CGSize(width: 340, height: 650),
                   to: output.appendingPathComponent("compact-sign-in.png"))
        let username = "preview_" + UUID().uuidString.lowercased().prefix(12).replacingOccurrences(of: "-", with: "")
        await state.account.authenticate(username: username, password: "temporary-preview-password", register: true)
        precondition(state.account.session?.account.username == username)
        precondition(state.tasks.map(\.id) == before.map(\.id))
        // Signed-in avatar derives only the actual username returned by the service.
        precondition(ProfileAvatar.initials(for: username).first == "P")
        let darkPalette = FocusPalette(phase: .focus, dark: true)
        try await render(ProfileMenuContent(state: state, account: state.account, palette: darkPalette) {
            $0.open(in: state)
        }, size: CGSize(width: 252, height: 155),
                   to: output.appendingPathComponent("avatar-menu-signed-in.png"), dark: true)
        ProfileMenuEntry.profile.open(in: state)
        precondition(state.settingsArea == .account)
        try await render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("avatar-signed-in-profile.png"), dark: true)
        ProfileMenuEntry.general.open(in: state)
        precondition(state.settingsArea == .general)
        try await render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("avatar-signed-in-general.png"))
        try await render(SettingsView(state: state, initialArea: .account), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("signed-in.png"))
        for _ in 0..<100 {
            if !state.account.busy { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(!state.account.busy)
        await state.account.logout()
        precondition(state.account.session == nil && state.tasks.map(\.id) == before.map(\.id))
        // Hosted API contract is intercepted by URLProtocol; no real email, browser,
        // service or user Keychain is touched during preview.
        SupabaseAuthMock.reset()
        let cloudProject = SupabaseAuthMock.project
        let cloud = SupabaseAuthClient(project: cloudProject, protocolClasses: [SupabaseAuthMock.self])
        let memory = MemoryAccountSessionStore()
        let photoClient = TelegramAvatarClient(protocolClasses: [TelegramAvatarMock.self])
        let online = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("local.sqlite"),
                              resourceBundle: bundle, accountConfiguration: nil, supabaseProject: cloudProject,
                              cloudClient: cloud, accountSessionStore: memory, accountAvatarClient: photoClient)
        online.language = "ru"
        ProfileMenuEntry.profile.open(in: online)
        precondition(online.showsAccountAuth)
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("telegram-auth-light.png"))
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 340, height: 700),
                         to: output.appendingPathComponent("telegram-auth-compact-dark.png"), dark: true)
        try await render(AccountAuthPage(state: online, account: online.account,
                                         palette: FocusPalette(phase: .focus, dark: false), initialEmail: true),
                         size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("email-sign-in.png"))
        await online.account.authenticate(username: SupabaseAuthMock.email, password: "temporary-test-password", register: true)
        precondition(online.account.confirmationEmail != nil)
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 940, height: 760),
                         to: output.appendingPathComponent("email-verification.png"), dark: true)
        await online.account.confirm(code: "123456")
        precondition(online.account.session?.account.provider == "email")
        online.openAccountProfile()
        precondition(online.settingsArea == .account && !online.showsAccountAuth)
        await online.account.logout()
        SupabaseAuthMock.reset()
        TelegramAvatarMock.reset()
        SupabaseAuthMock.pictureURL = TelegramAvatarMock.first.absoluteString
        await online.account.signInWithTelegram { url, _ in
            SupabaseAuthMock.expectedChallenge = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                .queryItems!.first(where: { $0.name == "code_challenge" })!.value
            return URL(string: "dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        }
        precondition(online.account.session?.account.provider == "custom:telegram")
        for _ in 0..<100 {
            if online.account.avatar != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(online.account.avatar?.width == 96)
        ProfileMenuEntry.profile.open(in: online)
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("telegram-profile.png"), dark: true)
        try await render(ProfileMenuContent(state: online, account: online.account, palette: lightPalette) {
            $0.open(in: online)
        }, size: CGSize(width: 252, height: 155), to: output.appendingPathComponent("telegram-avatar.png"))
        precondition(online.tasks.map(\.id) == before.map(\.id))
        SupabaseAuthMock.pictureURL = nil
        await online.account.refresh()
        precondition(online.account.avatar == nil)
        try await render(ProfileMenuContent(state: online, account: online.account, palette: lightPalette) {
            $0.open(in: online)
        }, size: CGSize(width: 252, height: 155), to: output.appendingPathComponent("telegram-avatar-initials.png"))
        await online.account.logout()
        precondition(online.account.session == nil && online.tasks.map(\.id) == before.map(\.id))
        print("PASS: native profile/guest, Telegram-first page, secondary email confirmation, authenticated Telegram profile, unchanged local tasks")
    }

    @MainActor static func render<V: View>(_ view: V, size: CGSize, to url: URL, dark: Bool = false) async throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host; window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        window.orderOut(nil)
    }
}
