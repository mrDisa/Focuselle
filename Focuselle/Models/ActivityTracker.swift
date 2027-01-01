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
    /// Supplied by AppState. Never starts tracking; checked again on every enforcement decision.
    var proProtectionContext: (() -> ProProtectionContext?)? { didSet { refreshProProtection() } }
    @Published private(set) var proProtectionSettings: ProProtectionSettings?
    @Published private(set) var proShieldActive = false
    @Published private(set) var proBlockedDomain: String?
    @Published private var lastProProtectionContext: ProProtectionContext?
    // AppState provides local calendar data, never a remote instruction. Pause
    // is an explicit, temporary opt-out for exact windows, not a Free limit exception.
    var proScheduleProvider: ((Date)->[ProScheduledProtectionWindow])? { didSet { refreshProProtection() } }
    @Published private(set) var pausedCalendarProtection: Set<ProScheduledProtectionWindow> = []
    private struct ProExceptionKey: Hashable {
        let bundleID: String
        let host: String?

        init(_ bundleID: String, _ match: ProProtectionMatch) {
            self.bundleID = bundleID
            switch match.rule {
            case .application: host = nil
            case .website(let domain): host = domain
            }
        }
    }
    private var proExceptions: [ProExceptionKey: Date] = [:]
    private var lastProSample: ActivitySample?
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
    private let source: (() -> ActivitySample)?
    private let systemEvents: Bool
    private var idleCache: (uptime: Double, value: Double)?
    private let categoryType: (String) -> String?
    private var timer: Timer?
    private var activation: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var lockObservers: [NSObjectProtocol] = []
    private var terminate: NSObjectProtocol?
    enum Suspension { case system, display, session, lock }
    private var suspensions: Set<Suspension> = []
    private var suspended: Bool { !suspensions.isEmpty }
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
        self.source = source
        self.systemEvents = systemEvents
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
                let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                guard size<=64_000_000 else{throw CocoaError(.fileReadTooLarge)}
                let data=try Data(contentsOf:url)
                guard data.count<=64_000_000 else{throw CocoaError(.fileReadTooLarge)}
                ledger = try JSONDecoder().decode(ActivityLedger.self, from:data)
                guard ledger.version == 4 else { throw CocoaError(.fileReadUnknown) }
                let previousCount = ledger.days.count
                ledger.retainRecentDays(now: Date())
                pruned = ledger.removeSelfFromHistory() || ledger.days.count != previousCount
            }
        } catch { self.error = true }
        for id in Set(ledger.days.values.flatMap { $0.applications.keys }) { suggestCategory(for: id) }
        if systemEvents {
            let center = NSWorkspace.shared.notificationCenter
            let events: [(Suspension, Notification.Name, Notification.Name)] = [
                (.system, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
                (.display, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
                (.session, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
            ]
            for (reason, begin, end) in events {
                observers.append(center.addObserver(forName: begin, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.suspend(reason) }
                })
                observers.append(center.addObserver(forName: end, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.resume(reason) }
                })
            }
            // Best-effort macOS notifications, not a documented lock API. Pilot acceptance remains open.
            let distributed = DistributedNotificationCenter.default()
            for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
                lockObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { if locked { self?.suspend(.lock) } else { self?.resume(.lock) } }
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
        collectSample()
        enabled = false
        trackingChanged?(false)
        removeSources()
        ledger.stop()
        lastProSample = nil; proExceptions.removeAll()
        releaseShield()
        clearReminder()
        save(wait: true)
    }

    func pause() {
        trackingChoice = false
        defaults.set(false, forKey: "activityTrackingChoice")
        collectSample()
        enabled = false
        trackingChanged?(false)
        defaults.set(false, forKey: "activityEnabled")
        removeSources()
        ledger.stop()
        lastProSample = nil; proExceptions.removeAll()
        releaseShield()
        clearReminder()
        status = "disabled"
        save()
    }

    @discardableResult
    private func collectSample() -> ActivitySample? {
        guard enabled, !suspended, !error else { return nil }
        let value = ActivityLedger.ignoringSelf(source?() ?? Self.systemSample(idleCache: &idleCache))
        let domain = value.bundleID.flatMap { browserSnapshot?($0, value.date) }
        let sample = ActivitySample(date: value.date, uptime: value.uptime,
                                    status: value.bundleID.map { ledger.excluded.contains($0) } == true ? "excluded" : value.status,
                                    bundleID: value.bundleID.flatMap { ledger.excluded.contains($0) ? nil : $0 }, domain: domain?.domain, domainExpires: domain?.expires)
        lastProSample = sample
        if let id = sample.bundleID { suggestCategory(for: id) }
        let intervals = ledger.advance(sample)
        if !intervals.isEmpty { goalAccrual?(intervals) }
        ledger.retainRecentDays(now: value.date)
        status = sample.status
        return sample
    }

    func refresh(reminders: Bool = true) {
        guard let sample = collectSample() else { reconcileProProtectionContext(); return }
        reconcileProProtectionContext(at:sample.date)
        let previousBlock = blockedAppID
        enforceLimit(sample)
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
        if sample.uptime - lastSave >= 60 || (blockedAppID != nil && previousBlock != blockedAppID) {
            save()
            lastSave = sample.uptime
        }
    }

    /// Account changes and focus transitions cancel ephemeral exceptions immediately. No
    /// settings from a previous account are carried forward; invalid data loads as disabled.
    private func resolvedProtectionContext(at now:Date, includePaused:Bool=false)->ProProtectionContext? {
        guard var context=proProtectionContext?() else{return nil}
        if context.entitled {
            context.scheduled=(proScheduleProvider?(now) ?? []).filter{
                $0.contains(now) && (includePaused || lastProProtectionContext?.canonicalID != context.canonicalID || !pausedCalendarProtection.contains($0))
            }
        } else {context.scheduled=[]}
        return context
    }

    @discardableResult
    private func reconcileProProtectionContext(at now:Date = .now) -> Bool {
        let previous=lastProProtectionContext
        let raw=proProtectionContext?()
        let accountID=raw?.canonicalID
        let previousMode=previous.flatMap{proProtectionSettings?.activeMode(for:$0)}
        if previous?.canonicalID != accountID || raw?.entitled != true {
            if !pausedCalendarProtection.isEmpty {pausedCalendarProtection=[]}
        } else if !pausedCalendarProtection.isEmpty {
            let existing=Set(proScheduleProvider?(now) ?? [])
            let retained=pausedCalendarProtection.filter{$0.end>now && existing.contains($0)}
            if retained != pausedCalendarProtection {pausedCalendarProtection=retained}
        }
        let context=resolvedProtectionContext(at:now)
        guard previous != context else{return false}
        if accountID != proProtectionSettings?.accountID {
            proProtectionSettings = accountID.flatMap {
                ProProtectionSettings.load(accountID:$0,defaults:defaults,protected:Self.protectedAppIDs)
            }
        }
        lastProProtectionContext=context
        let mode=context.flatMap{proProtectionSettings?.activeMode(for:$0)}
        if previous?.canonicalID != accountID || previousMode != mode ||
            previous?.scheduled != context?.scheduled || context?.entitled != true || context?.focused != true {
            proExceptions.removeAll()
        }
        return true
    }

    /// AppState calls this on plan changes, timer transitions, and account
    /// invalidation. Changed windows immediately reevaluate the frontmost app.
    func refreshProProtection() {
        let changed=reconcileProProtectionContext()
        if changed {
            if enabled && !suspended && !error {refresh(reminders:false)}
            else if proShieldActive {releaseShield()}
        }
        // A newly edited upcoming event may arrive without changing the active
        // context. Always keep its exact start/end in the polling schedule.
        if enabled && !suspended && !error {scheduleRefresh(by:nil)}
    }

    var proProtectionEntitled: Bool {
        guard let context=proProtectionContext?(),let id=context.canonicalID else{return false}
        return context.entitled && id==proProtectionSettings?.accountID
    }
    func calendarWindows(at now:Date = .now,includePaused:Bool=false)->[ProScheduledProtectionWindow] {
        guard enabled,!suspended,!error,let context=resolvedProtectionContext(at:now,includePaused:includePaused),let settings=proProtectionSettings else{return []}
        return settings.scheduledWindows(for:context).filter{window in
            guard let mode=settings.calendarProtectionMode(for:window.category) else{return false}
            return !settings[mode].applications.subtracting(ledger.excluded).isEmpty || !settings[mode].websites.isEmpty
        }
    }
    var activeCalendarProtection:[ProScheduledProtectionWindow] {calendarWindows()}
    var nextCalendarProtection: ProScheduledProtectionWindow? {
        let now=Date()
        guard proProtectionEntitled,let settings=proProtectionSettings else{return nil}
        return (proScheduleProvider?(now) ?? []).first{window in
            guard window.start>now,let mode=settings.calendarProtectionMode(for:window.category) else{return false}
            return !settings[mode].applications.subtracting(ledger.excluded).isEmpty || !settings[mode].websites.isEmpty
        }
    }
    func isCalendarProtectionPaused(_ event:ProScheduledProtectionWindow)->Bool {
        pausedCalendarProtection.contains(event)
    }
    var calendarProtectionPaused:Bool {
        calendarWindows(includePaused:true).contains{pausedCalendarProtection.contains($0)}
    }
    @discardableResult
    func pauseCalendarProtection(at now:Date = .now)->Bool {
        guard proProtectionEntitled,!calendarWindows(at:now).isEmpty else{return false}
        pausedCalendarProtection.formUnion(calendarWindows(at:now))
        reconcileProProtectionContext(at:now)
        refresh(reminders:false)
        return true
    }
    func resumeCalendarProtection() {
        guard proProtectionEntitled,!pausedCalendarProtection.isEmpty else{return}
        pausedCalendarProtection=[]
        if enabled && !suspended && !error {refresh(reminders:false)}
        else {refreshProProtection()}
    }
    var proProtectionActiveMode:ProProtectionMode? {
        guard enabled,!suspended,!error,let context=resolvedProtectionContext(at:.now),let settings=proProtectionSettings else{return nil}
        if let window=calendarWindows().first {return settings.calendarProtectionMode(for:window.category)}
        if let mode=settings.timerActiveMode(for:context),settings[mode].runsOnTimer{return mode}
        return nil
    }
    /// Describe the timer separately. A concurrent calendar window can use
    /// another profile and continues to apply during a timer break.
    struct TimerProtection: Equatable {
        enum Phase: Equatable { case ready, running, paused(until: Date), unavailable }
        let mode: ProProtectionMode
        let phase: Phase
        let applications: Set<String>
        let websites: Set<String>
        let strict: Bool
        let exceptionUntil: Date?
    }

    func timerProtection(at now: Date = .now) -> TimerProtection? {
        guard let context = proProtectionContext?(), context.entitled, let settings = proProtectionSettings,
              context.canonicalID == settings.accountID else { return nil }
        let active = settings.timerActiveMode(for: context)
        let mode = active ?? settings.timerMode
        let rules = settings[mode]
        let apps = rules.applications.subtracting(ledger.excluded)
        guard rules.runsOnTimer, !apps.isEmpty || !rules.websites.isEmpty else { return nil }
        let phase: TimerProtection.Phase
        if !enabled || suspended || error { phase = .unavailable }
        else if active == nil { phase = .ready }
        else if !rules.isStrict, let until = ledger.restrictionsPausedUntil, now < until { phase = .paused(until: until) }
        else { phase = .running }
        // A temporary exception is scoped to an app or a domain. Never
        // display its name or imply that the entire profile was paused.
        let exception = phase == .running && !rules.isStrict
            ? proExceptions.values.filter { $0 > now }.min() : nil
        return TimerProtection(mode: mode, phase: phase, applications: apps, websites: rules.websites,
                               strict: rules.isStrict, exceptionUntil: exception)
    }

    var strictProfileRunning: Bool {
        if !activeCalendarProtection.isEmpty {return true}
        guard enabled,!suspended,!error,let context=resolvedProtectionContext(at:.now),
              let settings=proProtectionSettings,let mode=settings.timerActiveMode(for:context) else{return false}
        let rules=settings[mode]
        return rules.runsOnTimer && rules.isStrict && (!rules.applications.isEmpty || !rules.websites.isEmpty)
    }

    /// Editing an unrelated future mode is safe during an active strict block.
    /// The active mode, its exact rules, and its category assignment cannot be
    /// changed until the user deliberately pauses the active protection.
    func canApplyProProtection(_ candidate:ProProtectionSettings,at now:Date = .now)->Bool {
        guard proProtectionEntitled,let original=proProtectionSettings,
              candidate.accountID==original.accountID,let context=resolvedProtectionContext(at:now) else{return false}
        let proposed=candidate.sanitized(protected:Self.protectedAppIDs)
        if enabled && !suspended && !error {
            for window in calendarWindows(at:now) {
                guard let mode=original.calendarProtectionMode(for:window.category),
                      proposed.calendarProtectionMode(for:window.category)==mode,
                      original[mode]==proposed[mode] else{return false}
            }
            if let mode=original.timerActiveMode(for:context),original[mode].runsOnTimer,original[mode].isStrict,
               !original[mode].applications.isEmpty || !original[mode].websites.isEmpty {
                guard proposed.timerActiveMode(for:context)==mode,proposed[mode]==original[mode] else{return false}
            }
        }
        return true
    }

    @discardableResult
    func updateProProtection(accountID: String, _ change: (inout ProProtectionSettings) -> Void) -> Bool {
        reconcileProProtectionContext()
        guard proProtectionEntitled, let canonical = ProProtectionContext.canonical(accountID),
              var settings = proProtectionSettings, settings.accountID == canonical,
              let key = ProProtectionSettings.defaultsKey(forAccount: canonical) else { return false }
        change(&settings)
        settings = settings.sanitized(protected: Self.protectedAppIDs)
        guard canApplyProProtection(settings) else{return false}
        guard let data = try? JSONEncoder().encode(settings), data.count <= 96_000 else { return false }
        defaults.set(data, forKey: key)
        proProtectionSettings = settings
        proExceptions.removeAll()
        refresh(reminders: false)
        return true
    }

    private func profileMatch(for id: String, at date: Date) -> ProProtectionMatch? {
        ProProtectionPolicy.match(context: resolvedProtectionContext(at:date), settings: proProtectionSettings,
                                   tracked: enabled && !suspended && !error, bundleID: id,
                                   sample: lastProSample, now: date, protected: Self.protectedAppIDs,
                                   excluded: ledger.excluded)
    }

    func restrictionState(for id: String, at date: Date) -> AppRestrictionState {
        guard enabled, !suspended, !error else { return .init(reason: .inactive) }
        guard !Self.protectedAppIDs.contains(id) else { return .init(reason: .available) }
        let base = ledger.restrictionState(for: id, at: date)
        let match = profileMatch(for: id, at: date)
        return ProProtectionPolicy.decision(base: base, match: match, now: date,
                                            pausedUntil: ledger.restrictionsPausedUntil,
                                            proExceptionUntil: match.flatMap { proExceptions[ProExceptionKey(id, $0)] },
                                            strict: match.map{$0.scheduledUntil != nil || proProtectionSettings?[$0.mode].isStrict==true} ?? false)
    }

    func isLimited(_ id: String, at date: Date) -> Bool { restrictionState(for: id, at: date).isBlocked }

    func setRestriction(minutes: Int?, window: AppAllowedWindow?, for id: String) {
        guard !error, !ledger.excluded.contains(id), !Self.protectedAppIDs.contains(id),
              window?.valid != false else { return }
        ledger.dailyLimits[id] = minutes.map { min(1440, max(1, $0)) }
        ledger.allowedWindows[id] = window
        if ledger.dailyLimits[id] == nil && ledger.allowedWindows[id] == nil { ledger.restrictionExceptions.removeValue(forKey: id) }
        clearReminder()
        refresh(reminders: false)
        save(wait: true)
    }

    func allowTemporarily(_ allow: Bool, for id: String, at date: Date = Date()) {
        guard !error, !ledger.excluded.contains(id), !Self.protectedAppIDs.contains(id) else { return }
        reconcileProProtectionContext(at:date)
        let base = ledger.restrictionState(for: id, at: date)
        if allow,let match=profileMatch(for:id,at:date),
           match.scheduledUntil != nil || proProtectionSettings?[match.mode].isStrict==true {return}
        // A configured but unused Free limit must not turn a Pro-only
        // exception into a persisted app-wide permission.
        if base.reason == .available, let match = profileMatch(for: id, at: date) {
            let key = ProExceptionKey(id, match)
            proExceptions = proExceptions.filter { $0.value > date }
            proExceptions[key] = allow ? date.addingTimeInterval(600) : nil
        } else if ledger.dailyLimits[id] != nil || ledger.allowedWindows[id] != nil {
            ledger.restrictionExceptions[id] = allow ? date.addingTimeInterval(600) : nil
            if !allow { proExceptions = proExceptions.filter { $0.key.bundleID != id } }
            clearReminder()
            refresh()
            save(wait: true)
            return
        } else { return }
        clearReminder()
        refresh()
    }

    func pauseRestrictions(_ pause: Bool, at date: Date = Date()) {
        guard !error else { return }
        ledger.restrictionsPausedUntil = pause ? date.addingTimeInterval(600) : nil
        refresh()
        save(wait: true)
    }

    private func enforceLimit(_ sample: ActivitySample) {
        guard let id = sample.bundleID, ["active", "idle"].contains(sample.status) else {
            releaseShield()
            scheduleRefresh(by: nil)
            return
        }
        let decision = restrictionState(for: id, at: sample.date)
        if decision.isBlocked {
            // advance() settled the preceding interval. Never start another behind the shield.
            ledger.stop()
            let pro = decision.reason == .proProfile
            if proShieldActive != pro { proShieldActive = pro }
            let domain: String?
            if pro, case let .website(host)? = profileMatch(for: id, at: sample.date)?.rule { domain = host }
            else { domain = nil }
            if proBlockedDomain != domain { proBlockedDomain = domain }
            blockedAppID = id
            showLimitShield?(id)
        } else {
            releaseShield()
        }
        var boundary = ledger.nextRestrictionCheck(for: sample, decision: decision)
        // A stale browser snapshot must release its Pro-only shield on expiry.
        if proShieldActive, proBlockedDomain != nil, let expires = sample.domainExpires {
            boundary = min(boundary ?? expires, expires)
        }
        scheduleRefresh(by: boundary)
    }

    private func releaseShield() {
        if proShieldActive { proShieldActive = false }
        if proBlockedDomain != nil { proBlockedDomain = nil }
        guard blockedAppID != nil else { return }
        blockedAppID = nil
        showLimitShield?(nil)
    }

    func settleGoalRules() {
        collectSample()
        ledger.stop()
    }

    func exclude(_ id: String) {
        refresh(reminders: false)
        dismissCategoryEdit()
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
        setRestriction(minutes: minutes, window: ledger.allowedWindows[id], for: id)
    }

    /// A single, in-memory edit. Preserve the override itself, not the
    /// current automatic suggestion. Never restore excluded or erased apps.
    struct CategoryEdit {
        let id: String
        fileprivate let previous: ActivityCategory?
        fileprivate let revision: UUID
        fileprivate let workspace: UUID
    }
    @Published private(set) var lastCategoryEdit: CategoryEdit?
    func dismissCategoryEdit() {
        if lastCategoryEdit != nil { lastCategoryEdit = nil }
    }

    @discardableResult
    func editCategory(_ category: ActivityCategory, for id: String, workspace: UUID) -> CategoryEdit? {
        let previous = ledger.categories[id]
        guard !error, !ledger.excluded.contains(id), (previous ?? .unknown) != category else { return nil }
        setCategory(category, for: id)
        let edit = CategoryEdit(id: id, previous: previous, revision: UUID(), workspace: workspace)
        lastCategoryEdit = edit
        return edit
    }

    func canUndoCategory(_ edit: CategoryEdit, workspace: UUID) -> Bool {
        edit.workspace == workspace && edit.revision == lastCategoryEdit?.revision && !error && !ledger.excluded.contains(edit.id)
    }

    @discardableResult
    func undoCategory(_ edit: CategoryEdit, workspace: UUID) -> Bool {
        guard canUndoCategory(edit, workspace: workspace) else { return false }
        setCategory(edit.previous ?? .unknown, for: edit.id)
        return true
    }

    func setCategory(_ category: ActivityCategory, for id: String) {
        dismissCategoryEdit()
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
        dismissCategoryEdit()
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
        lastProSample = nil; proExceptions.removeAll()
        releaseShield()
        clearReminder()
        status = "unavailable"
    }
    // macOS may wake the machine while the display or the session is still inactive.
    func suspend(_ reason: Suspension) {
        if suspended {
            suspensions.insert(reason)
            return
        }
        collectSample()
        suspensions.insert(reason)
        removeSources()
        idleCache = nil
        ledger.stop()
        lastProSample = nil; proExceptions.removeAll()
        releaseShield()
        clearReminder()
        if enabled { status = "sleep"; save(wait: true) }
    }

    func resume(_ reason: Suspension) {
        guard suspensions.remove(reason) != nil, !suspended else { return }
        resumeSources()
    }

    private func removeSources() {
        timer?.invalidate(); timer = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
    }
    private func resumeSources() {
        guard enabled, !error else { return }
        guard !suspended else { status = "sleep"; return }
        removeSources()
        ledger.stop()
        releaseShield()
        refresh()
        guard systemEvents else { return }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func scheduleRefresh(by boundary: Date?) {
        guard systemEvents, enabled, !suspended else { return }
        let now = Date()
        // A missed activation must not leave a protected app uncovered for
        // the normal ten-second sampling interval. Never extend a Free deadline.
        let retry = proProtectionActiveMode == nil ? Date.distantFuture : now.addingTimeInterval(1)
        var calendarBoundary=Date.distantFuture
        if proProtectionEntitled,let settings=proProtectionSettings,
           ProProtectionMode.allCases.contains(where:{settings[$0].runsOnCalendar}) {
            // Midnight is a boundary too: the next day's first slot must
            // become eligible even if the device has been open overnight.
            calendarBoundary=Calendar.current.dateInterval(of:.day,for:now)?.end ?? .distantFuture
            for window in proScheduleProvider?(now) ?? [] where settings.calendarProtectionMode(for:window.category) != nil {
                if window.start>now {calendarBoundary=min(calendarBoundary,window.start)}
                if window.end>now {calendarBoundary=min(calendarBoundary,window.end)}
            }
        }
        let deadline = min(boundary ?? .distantFuture,retry,calendarBoundary)
        // An activation or browser update must not postpone an existing poll.
        if let timer, timer.fireDate.addingTimeInterval(timer.tolerance) <= deadline { return }
        timer?.invalidate()
        let next = min(now.addingTimeInterval(10), max(now.addingTimeInterval(0.05), deadline))
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.refresh()
            }
        }
        timer.tolerance = min(1, max(0, deadline.timeIntervalSince(next)))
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
