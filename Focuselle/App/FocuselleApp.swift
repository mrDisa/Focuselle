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
                .onAppear {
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
            CommandGroup(replacing: .newItem) { }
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
                    state.screen = .settings
                    revealMainWindow()
                }.keyboardShortcut(KeyEquivalent(Screen.settings.shortcutKey), modifiers: .command)
                    .disabled(state.showsOnboarding)
            }
        }

        MenuBarExtra {
            MenuContent(state: state, showMain: delegate.showMain,
                        showMini: { delegate.showMini(state: state) })
        } label: {
            Label(state.timer.isRunning || state.hasProgress ? state.digits : "Focuselle", systemImage: "timer")
                .monospacedDigit()
        }
        .menuBarExtraStyle(.window)
    }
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
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 290, height: 235),
                                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = "Focuselle · " + state.text("miniTimer")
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
