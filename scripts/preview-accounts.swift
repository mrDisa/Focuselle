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
                             resourceBundle: bundle, accountConfiguration: nil)
        local.language = "ru"
        local.addTask(title: "Локальный план")
        let before = local.tasks
        try await render(SettingsView(state: local, initialArea: .account), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("local-only.png"))
        guard let config = AccountConfiguration.development(ProcessInfo.processInfo.environment) else {
            fatalError("Run with a disposable test server")
        }
        let state = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("local.sqlite"),
                             resourceBundle: bundle, accountConfiguration: config)
        state.language = "ru"
        precondition(state.tasks.map(\.id) == before.map(\.id))
        try await render(SettingsView(state: state, initialArea: .account), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("sign-in.png"), dark: true)
        try await render(AccountView(state: state, account: state.account, palette: FocusPalette(phase: .focus, dark: false))
                    .padding(12), size: CGSize(width: 340, height: 410),
                   to: output.appendingPathComponent("compact-sign-in.png"))
        let username = "preview_" + UUID().uuidString.lowercased().prefix(12).replacingOccurrences(of: "-", with: "")
        await state.account.authenticate(username: username, password: "temporary-preview-password", register: true)
        precondition(state.account.session?.account.username == username)
        precondition(state.tasks.map(\.id) == before.map(\.id))
        try await render(SettingsView(state: state, initialArea: .account), size: CGSize(width: 940, height: 650),
                   to: output.appendingPathComponent("signed-in.png"))
        for _ in 0..<100 {
            if !state.account.busy { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(!state.account.busy)
        await state.account.logout()
        precondition(state.account.session == nil && state.tasks.map(\.id) == before.map(\.id))
        print("PASS: native settings account states and unchanged local task identity")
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
