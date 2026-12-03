import AppKit
import CoreGraphics
import SwiftUI
import UserNotifications
import ServiceManagement

enum ActivityNotification {
    static let category = "focuselle.activity.reminder"
    static let limitCategory = "focuselle.activity.limit"
    static let testCategory = "focuselle.activity.test"
    static let snooze = "focuselle.activity.snooze"
    static let neutral = "focuselle.activity.neutral"
    static func content(_ reminder: ActivityReminder, title: String, body: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = reminder.isDailyLimit ? limitCategory : category
        content.userInfo = ["bundleID": reminder.bundleID]
        // System renders its own icon, typography and controls. No custom view or sound.
        return content
    }
}

struct NotificationAccess {
    var authorization: UNAuthorizationStatus
    var banners: Bool
    var notificationCenter: Bool
    var allowed: Bool { authorization == .authorized || authorization == .provisional }
}

@MainActor
protocol ActivityNotificationClient {
    func access() async -> NotificationAccess
    func request() async throws -> Bool
    func sendTest(id: String, title: String, body: String) async throws
    func wasDelivered(id: String) async -> Bool
}

@MainActor
struct SystemActivityNotificationClient: ActivityNotificationClient {
    func access() async -> NotificationAccess {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationAccess(authorization: settings.authorizationStatus,
                                  banners: settings.alertSetting == .enabled && settings.alertStyle != .none,
                                  notificationCenter: settings.notificationCenterSetting == .enabled)
    }
    func request() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
    }
    func sendTest(id: String, title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.categoryIdentifier = ActivityNotification.testCategory
        // A unique request cannot replace a previous test in Notification Center.
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
    }
    func wasDelivered(id: String) async -> Bool {
        await UNUserNotificationCenter.current().deliveredNotifications().contains { $0.request.identifier == id }
    }
}

@MainActor
final class ActivityTracker: ObservableObject {
    var browserSnapshot: ((String, Date) -> BrowserDomainSnapshot?)?
    var trackingChanged: ((Bool) -> Void)?
    private var browserObserver: NSObjectProtocol?
    var goalAccrual: (([ActivityAccrual]) -> Void)?
    var goalDataRemoval: ((String?) -> Void)?
    @Published private(set) var ledger = ActivityLedger()
    @Published private(set) var enabled = false
    @Published private(set) var consented: Bool
    @Published private(set) var trackingChoice: Bool?
    @Published private(set) var loginNeedsAttention = false
    @Published private(set) var status = "disabled"
    @Published private(set) var error = false
    @Published private(set) var reminder: ActivityReminder?
    @Published private(set) var notificationPermission = "optional"
    @Published private(set) var notificationTestState: String?
    @Published private(set) var notificationTestError: String?
    @Published private(set) var notificationBannersEnabled = true
    @Published private(set) var automaticCategories: [String: ActivityCategory] = [:]
    @Published private(set) var blockedAppID: String?
    var showLimitShield: ((String?) -> Void)?
    static let protectedAppIDs: Set<String> = ActivityLedger.ignoredAppIDs.union([
        "com.apple.systempreferences", "com.apple.ActivityMonitor", "com.apple.loginwindow"
    ])
    var notificationText: ((ActivityReminder) -> (String, String))?
    var notificationTestText: (() -> (String, String))?
    private let notificationClient: any ActivityNotificationClient
    private let notificationWait: () async -> Void
    private let notificationsAvailable: Bool
    private let defaults: UserDefaults
    private let url: URL
    private let queue = DispatchQueue(label: "dev.focuselle.activity-storage", qos: .utility)
    private let source: () -> ActivitySample
    private let categoryType: (String) -> String?
    private var timer: Timer?
    private var activation: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var lockObservers: [NSObjectProtocol] = []
    private var terminate: NSObjectProtocol?
    private var suspended = false
    private var lastSave: Double = 0
    private var advisor = DistractionAdvisor()
    private var nativeReminderIDs: Set<String> = []

    init(defaults: UserDefaults, url: URL, source: (() -> ActivitySample)? = nil, systemEvents: Bool = true,
         categoryType: ((String) -> String?)? = nil,
         notificationClient: (any ActivityNotificationClient)? = nil,
         notificationWait: (() async -> Void)? = nil) {
        self.notificationClient = notificationClient ?? SystemActivityNotificationClient()
        self.notificationsAvailable = notificationClient != nil || Bundle.main.bundleIdentifier != nil
        self.notificationWait = notificationWait ?? { try? await Task.sleep(nanoseconds: 2_000_000_000) }
        self.defaults = defaults
        self.url = url
        var idleCache: (uptime: Double, value: Double)?
        self.source = source ?? { Self.systemSample(idleCache: &idleCache) }
        self.categoryType = categoryType ?? Self.declaredCategory
        consented = defaults.bool(forKey: "activityConsent")
        trackingChoice = defaults.object(forKey: "activityTrackingChoice") as? Bool
        if trackingChoice == nil, consented {
            trackingChoice = true
            defaults.set(true, forKey: "activityTrackingChoice")
        }
        status = "disabled"
        var pruned = false
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                ledger = try JSONDecoder().decode(ActivityLedger.self, from: Data(contentsOf: url))
                guard ledger.version == 4 else { throw CocoaError(.fileReadUnknown) }
                let previousCount = ledger.days.count
                ledger.retainRecentDays(now: Date())
                pruned = ledger.removeSelfFromHistory() || ledger.days.count != previousCount
            }
        } catch { self.error = true }
        for id in Set(ledger.days.values.flatMap { $0.applications.keys }) { suggestCategory(for: id) }
        if systemEvents {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                         NSWorkspace.sessionDidResignActiveNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.suspend() }
                })
            }
            // Waking does not imply that the user unlocked the Mac: reconcile the source.
            for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                         NSWorkspace.sessionDidBecomeActiveNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.resumeSources() }
                })
            }
            // Best-effort macOS notifications, not a documented lock API. Pilot acceptance remains open.
            let distributed = DistributedNotificationCenter.default()
            for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
                lockObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { if locked { self?.suspend() } else { self?.resumeSources() } }
                })
            }
            terminate = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.shutdown() }
            }
        }
        if systemEvents {
            browserObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("dev.focuselle.browser.updated"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(reminders: false) }
            }
        }
        if pruned && !error { save() }
        if trackingChoice == true && !error { start() }
    }

    deinit {
        timer?.invalidate()
        if let browserObserver { DistributedNotificationCenter.default().removeObserver(browserObserver) }
        let center = NSWorkspace.shared.notificationCenter
        if let activation { center.removeObserver(activation) }
        observers.forEach { center.removeObserver($0) }
        lockObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        if let terminate { NotificationCenter.default.removeObserver(terminate) }
    }

    func start() {
        guard !error else { return }
        consented = true
        trackingChoice = true
        defaults.set(true, forKey: "activityTrackingChoice")
        enabled = true
        trackingChanged?(true)
        defaults.set(true, forKey: "activityConsent")
        defaults.set(true, forKey: "activityEnabled")
        resumeSources()
    }

    func setTrackingEnabled(_ value: Bool) {
        if value { start() } else { pause() }
        configureAutoLaunch()
    }

    func configureAutoLaunch() {
        guard Bundle.main.bundleIdentifier == "dev.focuselle.local" else { return }
        do {
            let service = SMAppService.mainApp
            if trackingChoice == true {
                if service.status == .notRegistered { try service.register() }
                loginNeedsAttention = service.status != .enabled
            } else {
                if service.status == .enabled || service.status == .requiresApproval { try service.unregister() }
                loginNeedsAttention = false
            }
        } catch { loginNeedsAttention = true }
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    // Process shutdown preserves the user's choice for the next launch.
    func shutdown() {
        if enabled && !suspended { refresh(reminders: false) }
        enabled = false
        trackingChanged?(false)
        removeSources()
        ledger.stop()
        releaseShield()
        clearReminder()
        save(wait: true)
    }

    func pause() {
        trackingChoice = false
        defaults.set(false, forKey: "activityTrackingChoice")
        if enabled && !suspended { refresh(reminders: false) }
        enabled = false
        trackingChanged?(false)
        defaults.set(false, forKey: "activityEnabled")
        removeSources()
        ledger.stop()
        releaseShield()
        clearReminder()
        status = "disabled"
        save()
    }

    func refresh(reminders: Bool = true) {
        guard enabled, !suspended, !error else { return }
        let value = ActivityLedger.ignoringSelf(source())
        let domain = value.bundleID.flatMap { browserSnapshot?($0, value.date) }
        let sample = ActivitySample(date: value.date, uptime: value.uptime,
                                    status: value.bundleID.map { ledger.excluded.contains($0) } == true ? "excluded" : value.status,
                                    bundleID: value.bundleID.flatMap { ledger.excluded.contains($0) ? nil : $0 }, domain: domain?.domain, domainExpires: domain?.expires)
        if let id = sample.bundleID { suggestCategory(for: id) }
        if let id = sample.bundleID, blockedAppID == id, isLimited(id, at: sample.date) {
            ledger.stop()
        } else {
            let intervals = ledger.advance(sample)
            if !intervals.isEmpty { goalAccrual?(intervals) }
        }
        ledger.retainRecentDays(now: value.date)
        status = sample.status
        if reminders { enforceLimit(sample) }
        let today = ActivityLedger.key(sample.date)
        var reachedLimit: Double?
        if let id = sample.bundleID, let minutes = ledger.dailyLimits[id],
           !ledger.limitNotified[today, default: []].contains(id) {
            let used = ledger.days[today]?.applications[id] ?? 0
            if used >= Double(minutes) * 60 { reachedLimit = used }
        }
        var history = ledger.reminderHistory
        if reminders, let next = advisor.evaluate(sample, categories: effectiveCategories, settings: ledger.reminderSettings, history: &history, dailyLimitSeconds: reachedLimit) {
            ledger.reminderHistory = history
            if next.isDailyLimit { ledger.limitNotified[today, default: []].insert(next.bundleID) }
            reminder = next
            save()
            deliverNotification(next)
        }
        if value.uptime - lastSave >= 60 { save(); lastSave = value.uptime }
    }

    func restrictionState(for id: String, at date: Date) -> AppRestrictionState {
        guard enabled, !error else { return .init(reason: .inactive) }
        guard !Self.protectedAppIDs.contains(id) else { return .init(reason: .available) }
        return ledger.restrictionState(for: id, at: date)
    }

    func isLimited(_ id: String, at date: Date) -> Bool { restrictionState(for: id, at: date).isBlocked }

    func setRestriction(minutes: Int?, window: AppAllowedWindow?, for id: String) {
        guard !error, !ledger.excluded.contains(id), !Self.protectedAppIDs.contains(id) else { return }
        refresh(reminders: false)
        ledger.dailyLimits[id] = minutes.map { min(1440, max(1, $0)) }
        ledger.allowedWindows[id] = window.flatMap { $0.valid ? $0 : nil }
        if ledger.dailyLimits[id] == nil && ledger.allowedWindows[id] == nil { ledger.restrictionExceptions.removeValue(forKey: id) }
        if blockedAppID == id { releaseShield() }
        clearReminder(); save()
        refresh(reminders: false)
    }

    func allowTemporarily(_ allow: Bool, for id: String, at date: Date = Date()) {
        guard !error, !ledger.excluded.contains(id), !Self.protectedAppIDs.contains(id),
              ledger.dailyLimits[id] != nil || ledger.allowedWindows[id] != nil else { return }
        refresh(reminders: false)
        ledger.restrictionExceptions[id] = allow ? date.addingTimeInterval(600) : nil
        if blockedAppID == id { releaseShield() }
        clearReminder(); save(wait: true)
        refresh()
    }

    func pauseRestrictions(_ pause: Bool, at date: Date = Date()) {
        ledger.restrictionsPausedUntil = pause ? date.addingTimeInterval(600) : nil
        releaseShield(); save(wait: true)
        refresh()
    }

    private func enforceLimit(_ sample: ActivitySample) {
        if let id = sample.bundleID, ["active", "idle"].contains(sample.status), isLimited(id, at: sample.date) {
            blockedAppID = id
            showLimitShield?(id)
        } else {
            releaseShield()
        }
    }

    private func releaseShield() {
        guard blockedAppID != nil else { return }
        blockedAppID = nil
        showLimitShield?(nil)
    }

    func settleGoalRules() {
        refresh(reminders: false)
        ledger.stop()
    }

    func exclude(_ id: String) {
        refresh(reminders: false)
        ledger.exclude(id)
        goalDataRemoval?(id)
        if blockedAppID == id { releaseShield() }
        automaticCategories.removeValue(forKey: id)
        clearReminder()
        save()
    }
    func include(_ id: String) { ledger.excluded.remove(id); save() }

    func category(for id: String) -> ActivityCategory {
        if let manual = ledger.categories[id], manual != .unknown { return manual }
        return automaticCategories[id] ?? .neutral
    }
    var effectiveCategories: [String: ActivityCategory] {
        automaticCategories.merging(ledger.categories.filter { $0.value != .unknown }) { _, manual in manual }
    }
    private func suggestCategory(for id: String) {
        guard automaticCategories[id] == nil, !ActivityLedger.ignoredAppIDs.contains(id), !ledger.excluded.contains(id) else { return }
        automaticCategories[id] = AppCategorySuggestion.category(bundleID: id, declaredType: categoryType(id))
    }
    private static func declaredCategory(_ id: String) -> String? {
        let url = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        guard let url, let bundle = Bundle(url: url), bundle.bundleIdentifier == id else { return nil }
        return bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
    }

    func setDailyLimit(_ minutes: Int?, for id: String) {
        guard !error, !ledger.excluded.contains(id), !Self.protectedAppIDs.contains(id) else { return }
        refresh(reminders: false)
        ledger.dailyLimits[id] = minutes.map { min(1440, max(1, $0)) }
        if blockedAppID == id { releaseShield() }
        clearReminder()
        save()
    }

    func setCategory(_ category: ActivityCategory, for id: String) {
        if category == .unknown { ledger.categories.removeValue(forKey: id) }
        else { ledger.categories[id] = category }
        clearReminder()
        save()
    }
    func updateReminders(_ change: (inout DistractionSettings) -> Void) {
        change(&ledger.reminderSettings)
        clearReminder()
        save()
    }
    func snoozeReminders() {
        updateReminders { $0.snoozedUntil = Date().addingTimeInterval(3600) }
    }
    func dismissReminder() {
        reminder = nil
        let identifiers = Array(nativeReminderIDs)
        nativeReminderIDs.removeAll()
        if !identifiers.isEmpty, Bundle.main.bundleIdentifier != nil {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }
    private func clearReminder() { advisor.reset(); dismissReminder() }

    private func applyNotificationAccess(_ access: NotificationAccess) {
        notificationBannersEnabled = access.banners
        switch access.authorization {
        case .authorized, .provisional: notificationPermission = "allowed"
        case .notDetermined: notificationPermission = "optional"
        case .denied: notificationPermission = "denied"
        default: notificationPermission = "unavailable"
        }
        defaults.set(access.allowed, forKey: "activityNotifications")
    }

    func requestNotifications() {
        guard notificationsAvailable else { notificationPermission = "unavailable"; return }
        notificationPermission = "requesting"
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let access = await notificationClient.access()
                if access.authorization == .notDetermined { _ = try await notificationClient.request() }
                applyNotificationAccess(await notificationClient.access())
            } catch { notificationPermission = "unavailable" }
        }
    }
    func checkNotificationPermission() {
        guard notificationsAvailable else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            applyNotificationAccess(await notificationClient.access())
        }
    }
    func testNotification() {
        guard notificationTestState != "pending" else { return }
        notificationTestError = nil
        guard notificationsAvailable, let (title, body) = notificationTestText?() else {
            notificationTestState = "unavailable"; return
        }
        notificationTestState = "pending"
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var access = await notificationClient.access()
                if access.authorization == .notDetermined {
                    _ = try await notificationClient.request()
                    access = await notificationClient.access()
                }
                applyNotificationAccess(access)
                guard access.allowed else { notificationTestState = "denied"; return }
                guard access.banners || access.notificationCenter else { notificationTestState = "disabled"; return }
                let id = ActivityNotification.testCategory + "." + UUID().uuidString
                try await notificationClient.sendTest(id: id, title: title, body: body)
                await notificationWait()
                let delivered = await notificationClient.wasDelivered(id: id)
                // Acceptance by add() is not proof of delivery or of a visible banner.
                notificationTestState = delivered ? (access.banners ? "delivered" : "centerOnly") : "unconfirmed"
            } catch {
                notificationTestState = "failed"
                notificationTestError = error.localizedDescription
            }
        }
    }
    private func deliverNotification(_ value: ActivityReminder) {
        guard defaults.bool(forKey: "activityNotifications"), Bundle.main.bundleIdentifier != nil,
              let (title, body) = notificationText?(value) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            guard self.enabled, self.reminder?.id == value.id, self.ledger.reminderSettings.enabled else { return }
            self.notificationPermission = allowed ? "allowed" : "denied"
            guard allowed else { return } // Refusal leaves the latest reminder in the menu bar.
            let content = ActivityNotification.content(value, title: title, body: body)
            let identifier = "focuselle.activity.reminder." + value.id.uuidString
            self.nativeReminderIDs.insert(identifier)
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
                if self.reminder?.id != value.id {
                    center.removePendingNotificationRequests(withIdentifiers: [identifier])
                    center.removeDeliveredNotifications(withIdentifiers: [identifier])
                    self.nativeReminderIDs.remove(identifier)
                }
            } catch {
                self.nativeReminderIDs.remove(identifier)
                self.notificationPermission = "unavailable"
            }
        }
    }

    func deleteHistory() {
        pause()
        ledger = ActivityLedger()
        goalDataRemoval?(nil)
        automaticCategories = [:]
        consented = false
        defaults.set(false, forKey: "activityConsent")
        configureAutoLaunch()
        error = false
        status = "disabled"
        save(wait: true)
    }

    func save(wait: Bool = false) {
        // A failed read leaves an empty in-memory ledger. Preserve the file until
        // the user explicitly deletes history, including during app termination.
        guard !error else { return }
        let snapshot = ledger
        let url = url
        let write = {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        if wait {
            do { try queue.sync(execute: write) } catch { fail() }
        } else {
            queue.async { [weak self] in
                do { try write() } catch { Task { @MainActor in self?.fail() } }
            }
        }
    }

    private func fail() {
        error = true
        enabled = false
        trackingChanged?(false)
        defaults.set(false, forKey: "activityEnabled")
        removeSources()
        ledger.stop()
        releaseShield()
        clearReminder()
        status = "unavailable"
    }
    private func suspend() {
        if enabled && !suspended { refresh(reminders: false) }
        suspended = true
        removeSources()
        ledger.stop()
        releaseShield()
        clearReminder()
        if enabled { status = "sleep"; save() }
    }
    private func removeSources() {
        timer?.invalidate(); timer = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
    }
    private func resumeSources() {
        guard enabled, !error else { return }
        removeSources()
        suspended = false
        ledger.stop()
        releaseShield()
        refresh()
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static func systemSample(idleCache: inout (uptime: Double, value: Double)?) -> ActivitySample {
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard let onConsole = session?[kCGSessionOnConsoleKey as String] as? Bool, onConsole else {
            return ActivitySample(date: now, uptime: uptime, status: "unknown", bundleID: nil)
        }
        if session?["CGSSessionScreenIsLocked"] as? Bool == true {
            return ActivitySample(date: now, uptime: uptime, status: "sleep", bundleID: nil)
        }
        if idleCache == nil || uptime - idleCache!.uptime >= 10 {
            idleCache = (uptime, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!))
        }
        let idle = idleCache!.value
        guard idle.isFinite, idle >= 0, let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, let id = app.bundleIdentifier else {
            return ActivitySample(date: now, uptime: uptime, status: "unknown", bundleID: nil)
        }
        return ActivitySample(date: now, uptime: uptime, status: idle >= 300 ? "idle" : "active", bundleID: id)
    }
}
