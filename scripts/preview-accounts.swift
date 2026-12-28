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
        precondition(local.showsInitialAccountAuth && local.showsOnboarding)
        try await render(FocuselleRoot(state: local, showMini: {}), size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("first-launch-auth.png"))
        // Skip account, preserve onboarding across restarts, then finish it once.
        local.finishAccountAuth(initial: true)
        precondition(!local.showsInitialAccountAuth && local.showsOnboarding)
        try await render(FocuselleRoot(state: local, showMini: {}), size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("first-launch-onboarding.png"))
        let returningBeforeOnboarding = AppState(defaults: defaults,
              storageURL: temporary.appendingPathComponent("local.sqlite"), resourceBundle: bundle,
              accountConfiguration: nil, supabaseProject: nil)
        precondition(!returningBeforeOnboarding.showsInitialAccountAuth && returningBeforeOnboarding.showsOnboarding)
        local.closeOnboarding()
        local.addTask(title: "Локальный план")
        let before = local.tasks
        precondition(ProfileAvatar.initials(for: "test_user") == "TU")
        precondition(ProfileAvatar.initials(for: "tester") == "TE")
        precondition(ProfileAvatar.initials(for: "___") == "?")
        // Exercise the same destination action supplied to the window-local menu rows,
        // including a second destination while settings is already displayed.
        let originalRequest = local.settingsRequest
        ProfileMenuEntry.profile.open(in: local)
        precondition(local.showsAccountProfile && !local.showsAccountAuth)
        precondition(local.settingsRequest == originalRequest)
        try await render(WorkspaceView(state: local, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("avatar-guest-profile.png"))
        ProfileMenuEntry.general.open(in: local)
        precondition(local.screen == .settings && local.settingsArea == .general)
        precondition(local.settingsRequest == originalRequest + 1 && !local.showsAccountAuth)
        try await render(WorkspaceView(state: local, showMini: {}), size: CGSize(width: 340, height: 650),
                   to: output.appendingPathComponent("avatar-guest-general-compact.png"), dark: true)
        try await render(WorkspaceView(state: local, showMini: {}, profileMenuInitiallyOpen: true),
                         size: CGSize(width: 940, height: 650), to: output.appendingPathComponent("avatar-internal-menu-light.png"))
        try await render(WorkspaceView(state: local, showMini: {}, profileMenuInitiallyOpen: true),
                         size: CGSize(width: 340, height: 400), to: output.appendingPathComponent("avatar-internal-menu-compact-dark.png"), dark: true)
        let lightPalette = FocusPalette(phase: .focus, dark: false)
        try await render(ProfileMenuContent(state: local, account: local.account, palette: lightPalette) {
            $0.open(in: local)
        }, size: CGSize(width: 252, height: 155),
                   to: output.appendingPathComponent("avatar-menu-guest.png"))
        local.openAccountProfile()
        try await render(WorkspaceView(state: local, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("local-only.png"))
        local.openAccountAuth()
        precondition(local.showsAccountAuth)
        local.finishAccountAuth(initial: false)
        precondition(local.showsAccountProfile && !local.showsAccountAuth)
        guard let config = AccountConfiguration.development(ProcessInfo.processInfo.environment) else {
            fatalError("Run with a disposable test server")
        }
        let state = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("local.sqlite"),
                             resourceBundle: bundle, accountConfiguration: config, supabaseProject: nil)
        state.language = "ru"
        precondition(!state.showsOnboarding && !state.showsInitialAccountAuth)
        precondition(state.tasks.map(\.id) == before.map(\.id))
        state.openAccountAuth()
        try await render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 650),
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
        precondition(state.showsAccountProfile && !state.showsAccountAuth)
        try await render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("avatar-signed-in-profile.png"), dark: true)
        ProfileMenuEntry.general.open(in: state)
        precondition(state.settingsArea == .general)
        try await render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("avatar-signed-in-general.png"))
        state.openAccountProfile()
        try await render(WorkspaceView(state: state, showMini: {}), size: CGSize(width: 940, height: 650),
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
        precondition(online.showsAccountProfile && !online.showsAccountAuth)
        online.openAccountAuth()
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("telegram-auth-light.png"))
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 340, height: 700),
                         to: output.appendingPathComponent("telegram-auth-compact-dark.png"), dark: true)
        try await render(AccountAuthPage(state: online, account: online.account,
                                         palette: FocusPalette(phase: .focus, dark: false), initialEmail: true),
                         size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("email-sign-in.png"))
        try await render(AccountAuthPage(state: online, account: online.account,
                                         palette: FocusPalette(phase: .focus, dark: true), initialEmail: true),
                         size: CGSize(width: 340, height: 700),
                         to: output.appendingPathComponent("email-sign-in-compact-dark.png"), dark: true)
        try await render(AccountAuthPage(state: online, account: online.account,
                                         palette: FocusPalette(phase: .focus, dark: true), initialEmail: true, initialRegister: true),
                         size: CGSize(width: 940, height: 820),
                         to: output.appendingPathComponent("email-register-dark.png"), dark: true)
        await online.account.authenticate(username: SupabaseAuthMock.email, password: "temporary-test-password", register: true)
        precondition(online.account.confirmationEmail != nil)
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 940, height: 760),
                         to: output.appendingPathComponent("email-verification.png"), dark: true)
        await online.account.confirm(code: "123456")
        precondition(online.account.session?.account.provider == "email")
        online.openAccountProfile()
        precondition(online.showsAccountProfile && !online.showsAccountAuth)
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
        try await render(WorkspaceView(state: online, showMini: {}), size: CGSize(width: 440, height: 700),
                         to: output.appendingPathComponent("telegram-profile-compact.png"))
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
        // A dismissed browser flow must not finish the first-run gate. A restart
        // while it is pending restores it, while success advances only to onboarding.
        SupabaseAuthMock.reset(); TelegramAvatarMock.reset()
        let firstSuite = suite + ".first-sign-in"
        let firstDefaults = UserDefaults(suiteName: firstSuite)!
        defer { firstDefaults.removePersistentDomain(forName: firstSuite) }
        let firstMemory = MemoryAccountSessionStore()
        let firstURL = temporary.appendingPathComponent("first-sign-in.sqlite")
        let first = AppState(defaults: firstDefaults, storageURL: firstURL, resourceBundle: bundle,
                             accountConfiguration: nil, supabaseProject: cloudProject,
                             cloudClient: cloud, accountSessionStore: firstMemory, accountAvatarClient: photoClient)
        first.language = "ru"
        precondition(first.showsInitialAccountAuth && first.showsOnboarding)
        try await render(FocuselleRoot(state: first, showMini: {}), size: CGSize(width: 340, height: 700),
                         to: output.appendingPathComponent("first-launch-telegram-compact.png"), dark: true)
        await first.account.signInWithTelegram { _, _ in throw CancellationError() }
        precondition(first.account.session == nil && first.showsInitialAccountAuth && first.showsOnboarding)
        let restarted = AppState(defaults: firstDefaults, storageURL: firstURL, resourceBundle: bundle,
                                 accountConfiguration: nil, supabaseProject: cloudProject,
                                 cloudClient: cloud, accountSessionStore: firstMemory, accountAvatarClient: photoClient)
        restarted.language = "ru"
        precondition(restarted.showsInitialAccountAuth && restarted.showsOnboarding)
        // The real browser flow is intercepted by the Auth contract mock.
        await restarted.account.signInWithTelegram { url, _ in
            SupabaseAuthMock.expectedChallenge = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                .queryItems!.first(where: { $0.name == "code_challenge" })!.value
            return URL(string: "dev.focuselle.auth://signin/callback?code=mock-oauth-code")!
        }
        precondition(restarted.account.session != nil)
        try await render(FocuselleRoot(state: restarted, showMini: {}), size: CGSize(width: 940, height: 700),
                         to: output.appendingPathComponent("first-login-onboarding.png"))
        precondition(!restarted.showsInitialAccountAuth && restarted.showsOnboarding)
        restarted.closeOnboarding()
        let completed = AppState(defaults: firstDefaults, storageURL: firstURL, resourceBundle: bundle,
                                 accountConfiguration: nil, supabaseProject: cloudProject,
                                 cloudClient: cloud, accountSessionStore: firstMemory, accountAvatarClient: photoClient)
        precondition(!completed.showsInitialAccountAuth && !completed.showsOnboarding)
        await completed.account.restore()
        precondition(completed.account.session?.account.id == restarted.account.session?.account.id)
        await completed.account.logout()
        print("PASS: first-launch guest skip, canceled login and restart, successful login to onboarding, existing account and local tasks preserved, independent native profile")
    }

    @MainActor static func render<V: View>(_ view: V, size: CGSize, to url: URL, dark: Bool = false) async throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // Keep native acceptance snapshots off-screen and avoid stealing user focus.
        window.contentView = host; window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        window.orderOut(nil)
    }
}
