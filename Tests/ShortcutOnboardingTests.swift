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
        precondition(state.interfaceScalePercent == 100 && state.interfaceZoomNoticeID == nil)
        precondition(InterfaceZoomCommand.resolve(key: "+", modifiers: [.command, .shift]) == .increase)
        precondition(InterfaceZoomCommand.resolve(key: "=", modifiers: .command) == .increase)
        precondition(InterfaceZoomCommand.resolve(key: "-", modifiers: .command) == .decrease)
        precondition(InterfaceZoomCommand.resolve(key: "0", modifiers: .command) == .reset)
        precondition(InterfaceZoomCommand.resolve(key: ",", modifiers: .command) == nil)
        precondition(InterfaceZoomCommand.resolve(key: "=", modifiers: [.command, .option]) == nil)
        state.applyInterfaceZoom(.increase)
        precondition(state.interfaceScalePercent == 110 && defaults.integer(forKey: "interfaceScalePercent") == 110)
        state.setInterfaceScale(Int.max)
        precondition(state.interfaceScalePercent == 150)
        state.applyInterfaceZoom(.increase)
        precondition(state.interfaceScalePercent == 150)
        state.setInterfaceScale(Int.min)
        precondition(state.interfaceScalePercent == 80)
        state.applyInterfaceZoom(.decrease)
        precondition(state.interfaceScalePercent == 80)
        state.applyInterfaceZoom(.reset)
        precondition(state.interfaceScalePercent == 100)
        let firstNotice = state.interfaceZoomNoticeID!
        state.applyInterfaceZoom(.reset)
        let secondNotice = state.interfaceZoomNoticeID!
        precondition(firstNotice != secondNotice, "Repeated shortcuts refresh the popup even at the limit")
        state.dismissInterfaceZoomNotice(firstNotice)
        precondition(state.interfaceZoomNoticeID == secondNotice, "A stale hide must not dismiss a new popup")
        state.dismissInterfaceZoomNotice(secondNotice)
        precondition(state.interfaceZoomNoticeID == nil)
        for percent in [80, 120, 150] { try await verifyScale(percent: percent) }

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
            state.updateQuickCaptureShortcutRegistration(true)
            try await render(KeyboardShortcutsGuide(state: state, palette: palette).padding(16).background(palette.background),
                             width: 530, height: 790, dark: dark, path: output.appendingPathComponent("shortcuts-" + tag + ".png"))
            try await render(ProfileMenuContent(state: state, account: state.account, palette: palette, select: { _ in }),
                             width: 252, height: 192, dark: dark, path: output.appendingPathComponent("profile-menu-" + tag + ".png"))
            precondition(state.text("desktopKeys") != "desktopKeys")
            if !ru {
                try await render(SettingsView(state: state, initialArea: .shortcuts),
                                 width: 890, height: 640, dark: dark,
                                 path: output.appendingPathComponent("shortcuts-settings-" + tag + ".png"))
                try await render(FocuselleScaleContainer(percent: 120) {
                    OnboardingView(state: state, draft: draft)
                }, width: 800, height: 610, dark: dark,
                   path: output.appendingPathComponent("welcome-zoom120-" + tag + ".png"))
            }
            state.updateQuickCaptureShortcutRegistration(false)
        }
        precondition(state.day.configured == before.configured && state.day.habitIDs == before.habitIDs &&
                     state.day.interests == before.interests && state.goals.isEmpty,
                     "Passive tour/preview must not change user data")
        state.closeOnboarding()
        state.language = "en"
        state.theme = .dark
        state.applyInterfaceZoom(.increase)
        try await render(FocuselleScaleContainer(percent: 110) { WorkspaceView(state: state) }
            .modifier(InterfaceZoomFeedback(state: state)), width: 900, height: 650, dark: true,
            path: output.appendingPathComponent("zoom-notice-dark.png"))
        try await verifyZoomNoticeTimeout(state: state)
        state.openAccountProfile()
        let oldRequest = state.settingsRequest
        ProfileMenuEntry.shortcuts.open(in: state)
        precondition(state.screen == .settings && state.settingsArea == .shortcuts && !state.showsAccountProfile &&
                     state.settingsRequest == oldRequest + 1)
        ProfileMenuEntry.shortcuts.open(in: state)
        precondition(state.settingsRequest == oldRequest + 2)
        ProfileMenuEntry.general.open(in: state)
        precondition(state.settingsArea == .general && state.settingsRequest == oldRequest + 3)
        // Exercise the real focus page with its different timer faces, and
        // check that zoomed/compact windows still leave room for the controls.
        let classicDark = FocusPalette(phase: .focus, dark: true, style: .focuselle)
        precondition(classicDark.navigationBackground == Color(hex: 0x090909))
        precondition(classicDark.accent == Color(hex: 0xFFFFFF))
        print("PASS original Classic palette")
        state.language = "en"
        state.theme = .dark
        state.visualStyle = .focuselle
        state.screen = .focus
        for face in TimerFace.allCases {
            state.timerFace = face
            for (w, h, zoom) in [(1200.0, 760.0, 100), (760.0, 620.0, 150)] {
                let size = CGFloat(zoom) / 100
                let logicalWidth = w / size, logicalHeight = h / size
                let compact = logicalWidth < 390 || logicalHeight < 560
                let diameter = FocusStageLayout.diameter(width: logicalWidth - 56, height: logicalHeight, compact: compact)
                precondition(diameter + (compact ? 220 : 254) <= logicalHeight)
                try await render(FocuselleScaleContainer(percent: zoom) { WorkspaceView(state: state) },
                                 width: CGFloat(w), height: CGFloat(h), dark: true,
                                 path: output.appendingPathComponent("focus-\(face.rawValue)-\(zoom).png"))
            }
        }
        print("PASS three native focus faces at 100% and 150% zoom")
        print("PASS all seven passive onboarding steps in English and Russian; compact tour; shortcut state, profile routes, and native guide render")
    }
    static func verifyZoomNoticeTimeout(state: AppState) async throws {
        // Actual native SwiftUI host. A fresh request arms a new timeout;
        // on-screen controls are not part of the scaled layout.
        state.applyInterfaceZoom(.increase)
        let view = FocuselleScaleContainer(percent: state.interfaceScalePercent) {
            Color.black
        }.modifier(InterfaceZoomFeedback(state: state)).frame(width: 760, height: 620)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: 760, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderFront(nil); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        precondition(state.interfaceZoomNoticeID != nil)
        state.applyInterfaceZoom(.reset)
        precondition(state.interfaceScalePercent == 100 && state.interfaceZoomNoticeID != nil)
        try await Task.sleep(for: .milliseconds(3300))
        precondition(state.interfaceZoomNoticeID == nil, "Zoom notice automatically disappears")
        window.orderOut(nil)
        print("PASS zoom feedback rearm, reset and automatic dismissal in native view")
    }

    static func verifyScale(percent: Int) async throws {
        let w: CGFloat = 760, h: CGFloat = 620
        let factor = CGFloat(percent) / 100
        var clickCount = 0
        var logicalSize: CGSize = .zero
        let scaled = FocuselleScaleContainer(percent: percent) {
            GeometryReader { area in
                Button { clickCount += 1 } label: {
                    Text("Test control").frame(width: 120, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(20)
                    .onAppear { logicalSize = area.size }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }.frame(width: w, height: h)
        let host = NSHostingView(rootView: scaled)
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: w, height: h),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderFront(nil); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        precondition(abs(logicalSize.width - w/factor) < 2 && abs(logicalSize.height - h/factor) < 2,
                     "Content must reflow at the logical width and height")
        let point = NSPoint(x: 80*factor, y: h-40*factor)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type, location:point, modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(120))
        precondition(clickCount == 1, "Scaled controls must remain clickable at their visible position")
        window.orderOut(nil)
        print("PASS \(percent)% scale: reflow and actual native click")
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
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let result = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try result.write(to: path)
        window.orderOut(nil)
    }
}
