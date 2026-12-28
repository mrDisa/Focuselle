import SwiftUI
import AppKit
import UserNotifications

@main
struct FocuselleApp: App {
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    init() {
        // Read-only diagnostic mode: no windows, tracking, timer or storage startup.
        if CommandLine.arguments.contains("--notification-probe") {
            let center = UNUserNotificationCenter.current()
            center.delegate = delegate
            Task { @MainActor in
                let client = SystemActivityNotificationClient()
                let access = await client.access()
                guard access.allowed else { print("Notification permission denied"); exit(1) }
                let id = ActivityNotification.testCategory + ".probe." + UUID().uuidString
                do {
                    try await client.sendTest(id: id, title: "Focuselle", body: "Проверка уведомлений Focuselle")
                    try await Task.sleep(nanoseconds: 2_500_000_000)
                    let delivered = await client.wasDelivered(id: id)
                    print("Notification delivered: \(delivered); banners enabled: \(access.banners)")
                    exit(delivered ? 0 : 1)
                } catch { print(error.localizedDescription); exit(1) }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(8))
            exit(2)
        }
        if CommandLine.arguments.contains("--notification-status") {
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                let status: [String: Int] = ["authorization": settings.authorizationStatus.rawValue,
                                           "alertStyle": settings.alertStyle.rawValue,
                                           "alerts": settings.alertSetting.rawValue,
                                           "notificationCenter": settings.notificationCenterSetting.rawValue]
                if let data = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]) {
                    FileHandle.standardOutput.write(data)
                }
                exit(0)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(5))
            exit(2)
        }
    }

    private func revealMainWindow() {
        openWindow(id: "main")
        delegate.showMain()
    }

    var body: some Scene {
        Window("Focuselle", id: "main") {
            FocuselleRoot(state: state, showMini: { delegate.showMini(state: state) })
                .preferredColorScheme(state.theme.scheme)
                .environment(\.locale, state.locale)
                .task { await state.account.restore() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    state.recordProfileVisit()
                    Task {
                        await state.account.restoreOrRefresh()
                    }
                }
                .onAppear {
                    state.recordProfileVisit()
                    state.updates.start()
                    delegate.configureNotifications(state: state) { openWindow(id: "main"); delegate.showMain() }
                }
                .onChange(of: state.language) {
                    delegate.configureNotifications(state: state) { openWindow(id: "main"); delegate.showMain() }
                }
        }
        .defaultSize(width: 1200, height: 760)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(state.text("planImport") + "…") { state.transferPlan(importing: true) }
                    .disabled(state.dayError || state.showsOnboarding)
                Button(state.text("planExport") + "…") { state.transferPlan(importing: false) }
                    .disabled(state.dayError || state.showsOnboarding)
            }
            CommandGroup(after: .appInfo) {
                UpdateCheckButton(state: state, updates: state.updates)
            }
            CommandGroup(after: .windowArrangement) {
                Button(state.text("miniTimer")) { delegate.showMini(state: state) }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
            CommandMenu(state.text("navigation")) {
                if !state.showsOnboarding {
                    ForEach(Screen.navigation) { screen in
                        Button(state.text(screen.titleKey)) {
                            if screen == .planner { state.openPlanner() }
                            else { state.screen = screen }
                            revealMainWindow()
                        }
                        .keyboardShortcut(KeyEquivalent(screen.shortcutKey), modifiers: .command)
                    }
                    Button(state.text("desktopCatalogSearch")) { state.openPlanner(catalog: true); revealMainWindow() }
                        .keyboardShortcut("5", modifiers: .command)
                    Divider()
                    Button(state.text("desktopPlannerOpen")) { state.openPlanner(); revealMainWindow() }
                        .keyboardShortcut("p", modifiers: [.command, .shift])
                    Button(state.text(state.transportTitle)) { state.toggleTimer() }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button(state.text("settings") + "…") {
                    state.openSettings()
                    revealMainWindow()
                }.keyboardShortcut(KeyEquivalent(Screen.settings.shortcutKey), modifiers: .command)
                    .disabled(state.showsOnboarding)
            }
        }

        MenuBarExtra {
            MenuContent(state: state, showMain: delegate.showMain,
                        showMini: { delegate.showMini(state: state) })
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: FocuselleMenuMark.image).renderingMode(.template)
                if state.timer.isRunning || state.hasProgress {
                    Text(state.digits).monospacedDigit()
                }
            }.accessibilityLabel(state.timer.isRunning || state.hasProgress ? "Focuselle " + state.digits : "Focuselle")
        }
        .menuBarExtraStyle(.window)
    }
}

// Template image: the rounded silhouette of the native Focuselle F, without the icon tile.
private enum FocuselleMenuMark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 18), flipped: true) { _ in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 4.0, y: 0.35))
            path.curve(to: NSPoint(x: 8.0, y: 0.55), controlPoint1: NSPoint(x: 5.4, y: 0.05), controlPoint2: NSPoint(x: 6.4, y: 0.85))
            path.curve(to: NSPoint(x: 12.6, y: 0.35), controlPoint1: NSPoint(x: 9.6, y: 0.38), controlPoint2: NSPoint(x: 11.4, y: 0.02))
            path.curve(to: NSPoint(x: 15.65, y: 3.45), controlPoint1: NSPoint(x: 14.4, y: 0.07), controlPoint2: NSPoint(x: 15.6, y: 1.65))
            path.curve(to: NSPoint(x: 11.05, y: 6.05), controlPoint1: NSPoint(x: 15.6, y: 5.5), controlPoint2: NSPoint(x: 13.7, y: 6.48))
            path.curve(to: NSPoint(x: 5.9, y: 6.55), controlPoint1: NSPoint(x: 8.9, y: 5.66), controlPoint2: NSPoint(x: 6.2, y: 5.19))
            path.curve(to: NSPoint(x: 8.55, y: 7.28), controlPoint1: NSPoint(x: 5.3, y: 7.6), controlPoint2: NSPoint(x: 7.0, y: 7.55))
            path.curve(to: NSPoint(x: 12.2, y: 9.1), controlPoint1: NSPoint(x: 10.5, y: 6.95), controlPoint2: NSPoint(x: 12.15, y: 7.4))
            path.curve(to: NSPoint(x: 8.0, y: 11.8), controlPoint1: NSPoint(x: 12.5, y: 11.05), controlPoint2: NSPoint(x: 10.3, y: 12.1))
            path.curve(to: NSPoint(x: 6.0, y: 14.0), controlPoint1: NSPoint(x: 6.1, y: 11.4), controlPoint2: NSPoint(x: 5.9, y: 12.35))
            path.curve(to: NSPoint(x: 3.15, y: 17.65), controlPoint1: NSPoint(x: 6.3, y: 16.4), controlPoint2: NSPoint(x: 5.0, y: 17.65))
            path.curve(to: NSPoint(x: 0.22, y: 13.45), controlPoint1: NSPoint(x: 0.7, y: 17.7), controlPoint2: NSPoint(x: -0.02, y: 15.65))
            path.curve(to: NSPoint(x: 0.28, y: 5.55), controlPoint1: NSPoint(x: 0.65, y: 10.35), controlPoint2: NSPoint(x: 0.65, y: 8.6))
            path.curve(to: NSPoint(x: 4.0, y: 0.35), controlPoint1: NSPoint(x: -0.1, y: 3.0), controlPoint2: NSPoint(x: 1.2, y: 0.52))
            path.close()
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let limitShield = ActivityLimitShield()
    private var miniPanel: NSPanel?
    private var appearanceObservation: NSKeyValueObservation?
    private var dockIcons: [String: NSImage] = [:]
    private var notificationAction: ((String, String?) -> Void)?
    func configureNotifications(state: AppState, open: @escaping () -> Void) {
        state.activity.showLimitShield = { [weak self, weak state] id in
            guard let self, let state else { return }
            if let id {
                self.limitShield.present(id: id, state: state) {
                    self.limitShield.dismiss()
                    state.screen = .activity
                    open()
                }
            } else { self.limitShield.dismiss() }
        }
        if let id = state.activity.blockedAppID { state.activity.showLimitShield?(id) }
        state.activity.configureAutoLaunch()
        state.activity.checkNotificationPermission()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let snooze = UNNotificationAction(identifier: ActivityNotification.snooze,
                                           title: state.text("activitySnooze"), options: [])
        let neutral = UNNotificationAction(identifier: ActivityNotification.neutral,
                                            title: state.text("activityNotDistracting"), options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: ActivityNotification.category,
                                                                  actions: [snooze, neutral], intentIdentifiers: [],
                                                                  options: [.customDismissAction]),
                                         UNNotificationCategory(identifier: ActivityNotification.testCategory, actions: [], intentIdentifiers: []),
                                         UNNotificationCategory(identifier: ActivityNotification.limitCategory,
                                                                  actions: [snooze], intentIdentifiers: [],
                                                                  options: [.customDismissAction])])
        notificationAction = { [weak state] action, id in
            guard let state else { return }
            switch action {
            case ActivityNotification.snooze: state.activity.snoozeReminders()
            case ActivityNotification.neutral:
                if let id, state.activity.ledger.categories[id] == .distracting {
                    state.activity.setCategory(.neutral, for: id)
                }
            case UNNotificationDismissActionIdentifier: state.activity.dismissReminder()
            case UNNotificationDefaultActionIdentifier: state.screen = .activity; open()
            default: break
            }
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let category = notification.request.content.categoryIdentifier
        completionHandler([ActivityNotification.category, ActivityNotification.limitCategory, ActivityNotification.testCategory].contains(category) ? [.banner, .list] : [])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        guard [ActivityNotification.category, ActivityNotification.limitCategory, ActivityNotification.testCategory].contains(content.categoryIdentifier) else {
            completionHandler(); return
        }
        let action = response.actionIdentifier, id = content.userInfo["bundleID"] as? String
        Task { @MainActor [weak self] in self?.notificationAction?(action, id) }
        completionHandler()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        for window in NSApp.windows where !(window is NSPanel) {
            window.titleVisibility = .hidden
        }
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateDockIcon() }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationDidBecomeActive(_ notification: Notification) { updateDockIcon() }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if ExternalOAuthCallback.shared.receive(url) { showMain(); break }
        }
    }

    private func updateDockIcon() {
        // Follow macOS itself, independently of the appearance chosen inside Focuselle.
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let name = dark ? "AppIcon" : "AppIconLight"
        if dockIcons[name] == nil,
           let url = Bundle.main.url(forResource: name, withExtension: dark ? "icns" : "png"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = false
            dockIcons[name] = image
        }
        if let image = dockIcons[name] { NSApp.applicationIconImage = image }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }
    func showMain() {
        limitShield.dismiss()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })
            ?? NSApp.windows.first(where: { $0.title == "Focuselle" && !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func showMini(state: AppState) {
        if miniPanel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 248, height: 176),
                                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = "Focuselle · " + state.text("miniTimer")
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.titlebarAppearsTransparent = true
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: MiniTimerView(state: state))
            panel.center()
            panel.setFrameAutosaveName("FocuselleMiniTimer")
            miniPanel = panel
        }
        miniPanel?.orderFrontRegardless()
    }
}
