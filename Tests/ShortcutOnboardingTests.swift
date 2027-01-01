import AppKit
import SwiftUI

@main @MainActor struct ShortcutOnboardingTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/shortcut-onboarding-previews")
        let suite = "focuselle.shortcut-onboarding." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let tracker = ActivityTracker(defaults: defaults, url: temp.appendingPathComponent("usage.json"),
            source: { ActivitySample(date: .now, uptime: 0, status: "unknown", bundleID: nil) }, systemEvents: false)
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("guest.sqlite"),
            resourceBundle: Bundle(url: root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration: nil, supabaseProject: nil, activityTracker: tracker, allowBrowserHostInstallation: false)
        state.finishAccountAuth(initial: true)
        let before = state.day
        precondition(WelcomeStep.allCases.count == 7)
        precondition(!state.quickCaptureShortcutRegistered)
        state.updateQuickCaptureShortcutRegistration(true)
        precondition(state.quickCaptureShortcutRegistered)
        state.updateQuickCaptureShortcutRegistration(false)
        state.quickCaptureShortcutEnabled = false
        precondition(defaults.object(forKey: "quickCaptureShortcutEnabled") as? Bool == false)
        state.quickCaptureShortcutEnabled = true

        for (ru, dark) in [(true, false), (false, true)] {
            state.language = ru ? "ru" : "en"
            state.theme = dark ? .dark : .light
            let palette = FocusPalette(phase: .focus, dark: dark, style: .focuselle)
            let tag = (ru ? "ru" : "en") + (dark ? "-dark" : "-light")
            var draft = WelcomeDraft(day: state.day)
            draft.goal.title = ru ? "Учить английский" : "Learn English"
            draft.interests = ["learn", "work"]
            if let item = state.pastimes.first { draft.toggleHabit(item.id) }
            for step in WelcomeStep.allCases {
                draft.step = step
                // Render the actual view with a test-only draft; never save the draft.
                let name = "welcome-" + String(step.rawValue + 1) + "-" + tag
                try await render(OnboardingView(state: state, draft: draft), width: 800, height: 610,
                                 dark: dark, path: output.appendingPathComponent(name + ".png"))
            }
            draft.step = .tour
            try await render(OnboardingView(state: state, draft: draft), width: 340, height: 400,
                             dark: dark, path: output.appendingPathComponent("welcome-compact-" + tag + ".png"))
            try await render(KeyboardShortcutsGuide(state: state, palette: palette).padding(16).background(palette.background),
                             width: 530, height: 680, dark: dark, path: output.appendingPathComponent("shortcuts-" + tag + ".png"))
            try await render(ProfileMenuContent(state: state, account: state.account, palette: palette, select: { _ in }),
                             width: 252, height: 192, dark: dark, path: output.appendingPathComponent("profile-menu-" + tag + ".png"))
            precondition(state.text("desktopKeys") != "desktopKeys")
        }
        precondition(state.day.configured == before.configured && state.day.habitIDs == before.habitIDs &&
                     state.day.interests == before.interests && state.goals.isEmpty,
                     "Passive tour/preview must not change user data")
        state.closeOnboarding()
        state.openAccountProfile()
        let oldRequest = state.settingsRequest
        ProfileMenuEntry.shortcuts.open(in: state)
        precondition(state.screen == .settings && state.settingsArea == .shortcuts && !state.showsAccountProfile &&
                     state.settingsRequest == oldRequest + 1)
        ProfileMenuEntry.shortcuts.open(in: state)
        precondition(state.settingsRequest == oldRequest + 2)
        ProfileMenuEntry.general.open(in: state)
        precondition(state.settingsArea == .general && state.settingsRequest == oldRequest + 3)
        print("PASS all seven passive onboarding steps in English and Russian; compact tour; shortcut state, profile routes, and native guide render")
    }
    static func render<V: View>(_ view: V, width: CGFloat, height: CGFloat, dark: Bool, path: URL) async throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).frame(width: width, height: height))
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(130))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds),
              let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let result = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try result.write(to: path)
        _ = png
        window.orderOut(nil)
    }
}
