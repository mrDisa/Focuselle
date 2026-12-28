import AppKit
import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case home, planner, focus, activity, settings
    var id: String { rawValue }
    var titleKey: String {
        switch self { case .home: "todayTitle"; case .planner: "desktopPlanner"; case .activity: "progressTitle"; default: rawValue }
    }
    static let navigation = allCases.filter { $0 != .settings }
    var shortcutKey: Character {
        switch self {
        case .home: "1"
        case .planner: "2"
        case .focus: "3"
        case .activity: "4"
        case .settings: ","
        }
    }
    var shortcut: String { "⌘" + String(shortcutKey) }
    var symbol: String {
        switch self { case .home: "sun.max"; case .planner: "calendar"; case .activity: "chart.bar"; case .focus: "timer"; case .settings: "slider.horizontal.3" }
    }
}

enum ProgressSection: String, CaseIterable {
    case focus = "progressSessions"
    case activities = "progressActivities"
    case apps = "progressApps"
    case goals = "progressGoals"
}

enum Theme: String, CaseIterable { case system, light, dark
    var scheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

enum VisualStyle: String, CaseIterable {
    // Keep stored identifiers stable when renaming the styles in the interface.
    case focuselle, classic, midnight

    var title: String {
        switch self {
        case .focuselle: "Classic"
        case .classic: "Olive"
        case .midnight: "Midnight"
        }
    }
}

enum TimerFace: String, CaseIterable {
    case ring, scale, minimal
    var title: String {
        switch self {
        case .ring: "Ring"
        case .scale: "Wave"
        case .minimal: "Minimal"
        }
    }
    func title(language: String) -> String {
        guard language == "ru" else { return title }
        switch self {
        case .ring: return "Кольцо"
        case .scale: return "Волна"
        case .minimal: return "Минимал"
        }
    }
}

enum AppLanguage: String, CaseIterable {
    case ru, en, ja, chinese = "zh-Hans", ko, de, fr, es, portuguese = "pt-BR"
    var title: String {
        switch self {
        case .ru: "Русский"
        case .en: "English"
        case .ja: "日本語"
        case .chinese: "简体中文"
        case .ko: "한국어"
        case .de: "Deutsch"
        case .fr: "Français"
        case .es: "Español"
        case .portuguese: "Português (Brasil)"
        }
    }
    static func preferred(_ languages: [String]) -> String {
        for identifier in languages {
            if let match = allCases.first(where: { identifier == $0.rawValue }) { return match.rawValue }
            let base = identifier.split(separator: "-").first.map(String.init)
            if base == "zh" { return chinese.rawValue }
            if base == "pt" { return portuguese.rawValue }
            if let match = allCases.first(where: { $0.rawValue == base }) { return match.rawValue }
        }
        return "en"
    }
}

@MainActor
final class AppState: ObservableObject {
    let activity: ActivityTracker
    let browser: BrowserActivity
    let updates = UpdateController()
    let account: AccountController
    let catalog: DayCatalog
    let accountBrandImage: NSImage?
    @Published var showsOnboarding = false
    @Published private(set) var showsInitialAccountAuth = false

    /// A separate persisted first-launch gate: closing/skipping account creation
    /// advances to onboarding, not past it. Existing installations are untouched.
    func completeInitialAccountPrompt() {
        guard showsInitialAccountAuth else { return }
        defaults.set(false, forKey: "initialAccountPromptPending")
        showsInitialAccountAuth = false
    }

    func closeOnboarding() {
        defaults.set(false, forKey: "onboardingPending")
        defaults.set(false, forKey: "initialAccountPromptPending")
        showsInitialAccountAuth = false
        showsOnboarding = false
    }

    @Published var dayError = false
    @Published var day: DayBook {
        didSet {
            guard !dayError else { return }
            do { defaults.set(try JSONEncoder().encode(day), forKey: "dayBook.v1") }
            catch { dayError = true }
        }
    }

    @Published var screen: Screen = .home {
        didSet {
            showsAccountAuth = false
            showsAccountProfile = false
            if screen != .planner { plannerCatalogOpen = false }
        }
    }
    @Published private(set) var showsAccountAuth = false
    @Published private(set) var showsAccountProfile = false
    @Published private(set) var profileVisitDays: Set<String> = []

    /// Count a real visit once per local calendar day. Preview renders and
    /// background timers do not invent older visits.
    func recordProfileVisit(at date: Date = Date()) {
        let key = LocalDay.string(date)
        guard !profileVisitDays.contains(key) else { return }
        profileVisitDays.insert(key)
        defaults.set(profileVisitDays.sorted(), forKey: "profileVisitDays.v1")
        if storageReady && !goals.isEmpty {
            perform { try refreshDailyGoalPlans(now: date) }
        }
    }

    var profileActivity: ProfileActivitySummary {
        let now = Date()
        return ProfileActivitySummary(visits: profileVisitDays, plans: dailyGoalPlans, now: now)
    }

    func openAccountProfile() {
        recordProfileVisit()
        guard !showsAccountProfile || showsAccountAuth else { return }
        showsAccountAuth = false
        showsAccountProfile = true
    }

    func openAccountAuth() {
        showsAccountProfile = true
        showsAccountAuth = true
    }

    func finishAccountAuth(initial: Bool) {
        if initial { completeInitialAccountPrompt() }
        else { showsAccountAuth = false }
    }

    @Published private(set) var settingsArea: SettingsView.Area = .general
    @Published private(set) var settingsRequest = 0

    func openSettings(_ area: SettingsView.Area = .general) {
        showsAccountAuth = false
        settingsArea = area
        settingsRequest += 1
        screen = .settings
    }

    @Published var plannerCatalogOpen = false
    @Published private(set) var catalogFocusRequest = 0

    func openPlanner(catalog: Bool = false) {
        screen = .planner
        plannerCatalogOpen = catalog
        if catalog { catalogFocusRequest += 1 }
    }

    @Published var plannerDate = Date()
    @Published var highlightedPlanID: String?
    @Published var highlightedGoalID: String?
    @Published var lastActivityResult: DayEntry?
    @Published var progressSection: ProgressSection?
    @Published var timer = FocusTimer()
    @Published var visualStyle: VisualStyle { didSet { defaults.set(visualStyle.rawValue, forKey: "visualStyle") } }
    @Published var timerFace: TimerFace { didSet { defaults.set(timerFace.rawValue, forKey: "timerFace") } }
    @Published var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    @Published var language: String { didSet { defaults.set(language, forKey: "language") } }
    @Published var soundEnabled: Bool { didSet { defaults.set(soundEnabled, forKey: "soundEnabled") } }
    @Published var autoAdvance: Bool { didSet { defaults.set(autoAdvance, forKey: "autoAdvance") } }
    @Published var workMinutes = 25
    @Published var restMinutes = 5
    @Published var selectedDate = Date()
    @Published var reportPeriod: ReportPeriod = .today
    @Published var customStart = Date()
    @Published var customEnd = Date()
    @Published var editingTask: FocusTask?
    @Published private(set) var commandHeld = false
    @Published private(set) var goals: [PersonalGoal] = []
    @Published private(set) var tasks: [FocusTask] = []
    @Published private(set) var lastFinishedFocus: FocusSession?
    @Published private(set) var sessions: [FocusSession] = []
    @Published private(set) var presets: [TimerPreset] = []
    @Published private(set) var storageError: String?
    @Published private(set) var restoredSession = false
    @Published private(set) var currentTaskTitle: String?
    @Published private(set) var currentTaskID: String?
    @Published private(set) var currentGoalID: String?
    @Published private(set) var currentGoalTitle: String?
    @Published private(set) var dailyGoalPlans: [DailyGoalPlan] = []
    private var lastPlanUpdate = Date.distantPast
    @Published private(set) var goalActivity: [GoalActivitySegment] = []
    private let resourceBundle: Bundle
    private let databaseURL: URL?
    private let defaults: UserDefaults
    private var store: FocusStore?
    private var controller: SessionController?
    private var ticker: Timer?
    private var sleepObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    private var modifierMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var transitionSound: NSSound?
    private var automaticGoalSelection = true

    init(defaults: UserDefaults = .standard, storageURL: URL? = nil, resourceBundle: Bundle = .main,
         accountConfiguration: AccountConfiguration? = .development(ProcessInfo.processInfo.environment),
         supabaseProject: SupabaseProject? = .configured(ProcessInfo.processInfo.environment),
         cloudClient: SupabaseAuthClient? = nil, accountSessionStore: AccountSessionStore? = nil,
         accountAvatarClient: TelegramAvatarClient? = nil) {
        account = AccountController(configuration: accountConfiguration, project: supabaseProject,
                                    cloudClient: cloudClient, sessionStore: accountSessionStore, avatarClient: accountAvatarClient)
        self.resourceBundle = resourceBundle
        accountBrandImage = resourceBundle.url(forResource: "AppIconLight", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
        self.databaseURL = storageURL
        self.defaults = defaults
        let decoder = JSONDecoder()
        let data = resourceBundle.url(forResource: "day", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        let catalog = data.flatMap { try? decoder.decode(DayCatalog.self, from: $0) }
        self.catalog = catalog ?? DayCatalog(labels: [:], items: [])
        let saved = defaults.data(forKey: "dayBook.v1")
        let book = saved.flatMap { try? decoder.decode(DayBook.self, from: $0) }
        self.day = book ?? DayBook()
        self.dayError = catalog == nil || (saved != nil && book == nil)
        let activityURL = (storageURL ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Focuselle/focuselle.sqlite"))
            .deletingLastPathComponent().appendingPathComponent("activity-summary.json")
        browser = BrowserActivity(defaults: defaults, root: activityURL.deletingLastPathComponent())
        activity = ActivityTracker(defaults: defaults, url: activityURL)
        soundEnabled = defaults.object(forKey: "soundEnabled") as? Bool ?? true
        autoAdvance = defaults.object(forKey: "autoAdvance") as? Bool ?? true
        let savedStyle = defaults.string(forKey: "visualStyle") ?? "focuselle"
        visualStyle = VisualStyle(rawValue: savedStyle == "olive" ? "classic" : savedStyle) ?? .focuselle
        timerFace = TimerFace(rawValue: defaults.string(forKey: "timerFace") ?? "") ?? (savedStyle == "focuselle" ? .scale : .ring)
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "system") ?? .system
        language = AppLanguage.preferred([defaults.string(forKey: "language")].compactMap { $0 } + Locale.preferredLanguages)
        profileVisitDays = Set(defaults.stringArray(forKey: "profileVisitDays.v1") ?? [])
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.commandHeld = event.modifierFlags.contains(.command) }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.commandHeld = false }
        }
        // Migration writes a day book even on first launch. Remember an unfinished
        // setup separately, without treating existing installations as new.
        let url = storageURL ?? (try? FocusStore.defaultURL())
        let fresh = saved == nil && url.map { !FileManager.default.fileExists(atPath: $0.path) } == true
        let pending = defaults.object(forKey: "onboardingPending") as? Bool ?? fresh
        let firstAccountPending = defaults.object(forKey: "initialAccountPromptPending") as? Bool ?? fresh
        openStorage()
        if pending && storageReady && !dayError && !day.configured && goals.isEmpty &&
            tasks.isEmpty && sessions.isEmpty && day.active == nil && !hasOpenInterval {
            defaults.set(true, forKey: "onboardingPending")
            showsOnboarding = true
            if firstAccountPending {
                defaults.set(true, forKey: "initialAccountPromptPending")
                showsInitialAccountAuth = true
            }
        }
        browser.setActivityEnabled(activity.enabled)
        activity.browserSnapshot = { [weak self] id, date in self?.browser.snapshot(for: id, at: date) }
        activity.trackingChanged = { [weak self] value in self?.browser.setActivityEnabled(value) }
        activity.goalAccrual = { [weak self] intervals in self?.recordGoalActivity(intervals) }
        activity.goalDataRemoval = { [weak self] id in
            guard let self else { return }
            self.perform { try self.store?.deleteGoalActivity(bundleID: id); self.goalActivity = try self.store?.goalActivity() ?? [] }
        }
        ticker = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if let ticker { RunLoop.main.add(ticker, forMode: .common) }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pauseAndSave()
            }
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.pauseAndSave() } }
        activity.notificationText = { [weak self] reminder in
            guard let self else { return ("Focuselle", "") }
            return (self.text("activityReminderTitle"),
                    String(format: self.text(reminder.bodyKey), locale: self.locale,
                           ActivityView.name(reminder.bundleID), max(1, Int(reminder.seconds / 60))))
        }
        activity.notificationTestText = { [weak self] in
            ("Focuselle", self?.text("activityNotificationTestBody") ?? "Focuselle")
        }
    }

    var locale: Locale { Locale(identifier: language) }
    var digits: String {
        let seconds = Int(ceil(timer.remaining))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    var phaseTitle: String {
        switch timer.phase { case .focus: "focus"; case .shortBreak: "shortBreak"; case .longBreak: "longBreak" }
    }
    var progress: Double { timer.remaining / timer.duration }
    var hasProgress: Bool { timer.remaining < timer.duration }
    var hasOpenInterval: Bool { timer.isRunning || hasProgress }
    var intervalStatus: String {
        if timer.remaining == 0 { return "completed" }
        return timer.isRunning ? "sessionRunning" : "sessionPaused"
    }
    var transportTitle: String { timer.isRunning ? "pause" : (hasProgress ? "resume" : "start") }

    func text(_ key: String) -> String {
        if catalog.labels[key] != nil { return catalog.text(key, language) }
        guard let path = resourceBundle.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            guard let fallbackPath = resourceBundle.path(forResource: "en", ofType: "lproj"),
                  let fallback = Bundle(path: fallbackPath) else { return key }
            return fallback.localizedString(forKey: key, value: key, table: nil)
        }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
    var reportRange: ReportRange { ReportRange.make(period: reportPeriod, now: Date(), customStart: customStart, customEnd: customEnd) }
    var periodTasks: [FocusTask] { tasks.filter { reportRange.contains(day: $0.plannedDay) } }
    var periodSessions: [FocusSession] { sessions.filter { !$0.isManualGoalTime && reportRange.contains(day: $0.localDay) } }
    var reportInsights: FocusInsights { FocusInsights(sessions: sessions.filter { !$0.isManualGoalTime }, endingAt: reportRange.end, count: reportRange.count) }
    func selectReportPeriod(_ period: ReportPeriod) {
        reportPeriod = period
        selectedDate = reportRange.end
    }
    func selectReportRange(start: Date, end: Date) {
        customStart = start; customEnd = end; reportPeriod = .custom
        selectedDate = reportRange.end
    }

    var selectedDay: String { LocalDay.string(selectedDate) }
    var dayTasks: [FocusTask] { tasks.filter { $0.plannedDay == selectedDay } }
    var storageReady: Bool { controller != nil && storageError == nil }

    func toggleTimer() {
        guard storageReady, day.active == nil || hasOpenInterval else { return }
        perform {
            lastFinishedFocus = nil
            let previousPhase = controller?.timer.phase
            if automaticGoalSelection && !timer.isRunning && !hasProgress && timer.phase == .focus && controller?.active.goalID == nil {
                let selected = controller?.active.taskID.flatMap { id in tasks.first { $0.id == id } }
                if let goal = inferredGoal(for: selected) { try controller?.selectTask(selected, goal: goal) }
            }
            try controller?.toggle(now: ProcessInfo.processInfo.systemUptime, date: Date(), autoAdvance: autoAdvance)
            if previousPhase != controller?.timer.phase || controller?.timer.remaining == 0 {
                playTransitionSound()
                try reload()
            }
        }
    }
    func finishInterval() {
        guard storageReady, hasOpenInterval, let id = controller?.active.id else { return }
        perform {
            try controller?.reset(now: ProcessInfo.processInfo.systemUptime, date: Date())
            try reload()
            lastFinishedFocus = sessions.first { $0.id == id }
        }
    }

    func selectPhase(_ phase: FocusTimer.Phase) {
        guard storageReady else { return }
        lastFinishedFocus = nil
        perform { try controller?.select(phase: phase, work: workMinutes, rest: restMinutes) }
    }
    func selectPreset(work: Int, rest: Int) {
        guard storageReady else { return }
        lastFinishedFocus = nil
        perform { try controller?.select(phase: .focus, work: work, rest: rest) }
    }
    func saveCustomPreset(work: Int, rest: Int, editingID: String? = nil) {
        guard storageReady, !timer.isRunning, !hasProgress,
              (1...240).contains(work), (1...120).contains(rest) else { return }
        perform {
            let id = editingID.flatMap { $0.hasPrefix("custom-") ? $0 : nil }
                ?? presets.first { $0.focusMinutes == work && $0.shortBreakMinutes == rest }?.id
                ?? "custom-" + UUID().uuidString
            if id.hasPrefix("custom-") {
                try store?.savePreset(TimerPreset(id: id, focusMinutes: work, shortBreakMinutes: rest))
            }
            try controller?.select(phase: .focus, work: work, rest: rest)
            try reload()
        }
    }

    func removeCustomPreset(_ preset: TimerPreset) {
        guard storageReady, !timer.isRunning, !hasProgress, preset.id.hasPrefix("custom-") else { return }
        perform {
            if workMinutes == preset.focusMinutes && restMinutes == preset.shortBreakMinutes {
                try controller?.select(phase: .focus, work: 25, rest: 5)
            }
            try store?.deleteCustomPreset(id: preset.id)
            try reload()
        }
    }

    private func tick() {
        guard timer.isRunning, storageReady else { return }
        perform {
            if try controller?.refresh(now: ProcessInfo.processInfo.systemUptime, date: Date(), autoAdvance: autoAdvance) == true {
                playTransitionSound()
                try reload()
            }
            if Date().timeIntervalSince(lastPlanUpdate) >= 10 { try refreshDailyGoalPlans() }
        }
    }

    func previewTransitionSound(for phase: FocusTimer.Phase) {
        transitionSound?.stop()
        transitionSound = NSSound(named: NSSound.Name(phase == .focus ? "Glass" : "Ping"))
        if let transitionSound { transitionSound.play() } else { NSSound.beep() }
    }

    private func playTransitionSound() {
        guard soundEnabled, let phase = controller?.timer.phase else { return }
        let destination: FocusTimer.Phase = autoAdvance ? phase : (phase == .focus ? .shortBreak : .focus)
        previewTransitionSound(for: destination)
    }

    var goalSessions: [FocusSession] {
        guard let active = controller?.active, active.phase == .focus,
              let start = active.startedAt, !sessions.contains(where: { $0.id == active.id }) else { return sessions }
        let seconds = active.duration - (controller?.timer.remaining ?? timer.remaining)
        guard seconds > 0 else { return sessions }
        return sessions + [FocusSession(id: active.id, taskID: active.taskID, taskTitle: active.taskTitle,
                                       startedAt: start, endedAt: Date(), focusSeconds: seconds,
                                       status: "interrupted", localDay: active.localDay, timeZoneID: active.timeZoneID,
                                       goalID: active.goalID, goalTitle: active.goalTitle, focusSpans: active.focusSpans, legacyFocusSeconds: active.legacyFocusSeconds)]
    }

    var focusTimelineSessions: [FocusSession] { goalSessions.filter { !$0.isManualGoalTime } }

    var goalProgressSessions: [FocusSession] {
        goalSessions + day.history.compactMap { entry in
            guard let goalID = entry.goalID, entry.duration > 0 else { return nil }
            let prefix = entry.loggedMinutes == nil ? "activity-" : "manual-activity-"
            return FocusSession(id: prefix + entry.id, startedAt: entry.start, endedAt: entry.end,
                                focusSeconds: entry.duration, status: "completed",
                                localDay: LocalDay.string(entry.start), timeZoneID: TimeZone.current.identifier,
                                goalID: goalID, focusSpans: entry.loggedMinutes == nil ? [FocusSpan(start: entry.start, end: entry.end)] : nil)
        }
    }

    func finishActivity() {
        guard let entry = day.active else { return }
        day.finish(.now)
        lastActivityResult = day.history.last
        if entry.goalID != nil { refreshGoalPlanAfterActivity(on: entry.start) }
    }

    @discardableResult
    func recordPlannedActivity(_ plan: ActivityPlan, minutes: Int, now: Date = .now) -> Bool {
        let goalID = day.goalAssignments?[plan.item.id]
        guard !dayError, day.recordPlan(plan.id, minutes: minutes, goalID: goalID, now: now) else { return false }
        lastActivityResult = day.history.last
        if goalID != nil, minutes > 0, let date = LocalDay.date(plan.day) {
            refreshGoalPlanAfterActivity(on: date)
        }
        return true
    }

    @discardableResult
    func recordUnplannedActivity(_ item: Pastime, minutes: Int, entryID: String, now: Date = .now) -> Bool {
        guard !dayError, (1...1440).contains(minutes),
              !day.history.contains(where: { $0.id == entryID }) else { return false }
        let goalID = day.goalAssignments?[item.id]
        let entry = DayEntry(id: entryID, item: item, start: now, end: now, goalID: goalID, loggedMinutes: minutes)
        day.history.append(entry)
        guard !dayError else { return false }
        lastActivityResult = entry
        if goalID != nil { refreshGoalPlanAfterActivity(on: now) }
        return true
    }

    private func refreshGoalPlanAfterActivity(on date: Date) {
        if storageReady {
            perform {
                if !Calendar.current.isDateInToday(date) { try refreshDailyGoalPlans(now: date) }
                try refreshDailyGoalPlans()
            }
        }
    }

    func recordGoalTime(id: String, goal: PersonalGoal, minutes: Int, date: Date) -> String? {
        guard storageReady else { return storageError ?? text("storageErrorTitle") }
        guard (1...1440).contains(minutes) else { return text("desktopGoalTimeInvalid") }
        perform {
            try store?.recordGoalTime(id: id, goalID: goal.id, minutes: minutes, date: date)
            try reload()
        }
        return storageError
    }

    func deleteGoalTime(_ entry: FocusSession, for goal: PersonalGoal) -> String? {
        guard storageReady else { return storageError ?? text("storageErrorTitle") }
        perform {
            try store?.deleteGoalTime(id: entry.id, goalID: goal.id)
            try reload()
        }
        return storageError
    }

    @discardableResult
    func saveGoal(_ goal: PersonalGoal) -> Bool {
        guard storageReady else { return false }
        var cleaned = goal
        cleaned.title = cleaned.title.trimmingCharacters(in: .whitespacesAndNewlines)
        activity.settleGoalRules()
        perform { try store?.saveGoal(cleaned); try reload() }
        return storageError == nil
    }

    func deleteGoal(_ goal: PersonalGoal) {
        guard storageReady else { return }
        activity.settleGoalRules()
        perform { try store?.deleteGoal(id: goal.id); try reload() }
    }

    @discardableResult
    func addTask(title: String, on day: Date? = nil, linkSuggestedGoal: Bool = true) -> Bool {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, storageReady else { return false }
        perform {
            let task = FocusTask(title: cleaned, plannedDay: day.map { LocalDay.string($0) } ?? selectedDay, sortOrder: tasks.count)
            if linkSuggestedGoal, let goal = suggestedTaskGoal { try store?.saveTask(task, goalIDs: [goal.id]) }
            else { try store?.saveTask(task) }
            try reload()
        }
        return storageError == nil
    }

    @discardableResult
    func saveTask(_ task: FocusTask, goalIDs: Set<String>? = nil) -> Bool {
        guard storageReady else { return false }
        var updated = task
        updated.title = updated.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updated.title.isEmpty else { return false }
        perform {
            if let goalIDs { try store?.saveTask(updated, goalIDs: goalIDs) }
            else { try store?.saveTask(updated) }
            try controller?.reconcileCompletedTask()
            try reload()
        }
        return storageError == nil
    }

    func deleteTask(_ task: FocusTask) {
        guard storageReady else { return }
        perform { try store?.deleteTask(id: task.id); try controller?.reconcileCompletedTask(); try reload() }
    }

    func newTask(on day: Date? = nil, title: String = "") {
        editingTask = FocusTask(title: title, plannedDay: day.map { LocalDay.string($0) } ?? selectedDay, sortOrder: tasks.count)
    }

    func toggleTask(_ task: FocusTask) {
        guard storageReady else { return }
        perform {
            var updated = task
            updated.isCompleted.toggle()
            updated.completedAt = updated.isCompleted ? Date() : nil
            try store?.saveTask(updated)
            try controller?.reconcileCompletedTask()
            try reload()
        }
    }

    func taskFocusSeconds(_ task: FocusTask, includeManual: Bool = true) -> Double {
        goalSessions.filter { $0.taskID == task.id && (includeManual || !$0.isManual) }.reduce(0) { $0 + $1.focusSeconds }
    }

    /// Returns a localized validation/storage error, without clearing the input.
    func recordTaskTime(_ task: FocusTask, totalMinutes: Double?, complete: Bool) -> String? {
        guard storageReady else { return storageError ?? text("storageErrorTitle") }
        if let totalMinutes {
            guard totalMinutes.isFinite, totalMinutes >= 0, totalMinutes <= 1_000_000 else { return text("taskTimeInvalid") }
            let recorded = taskFocusSeconds(task, includeManual: false)
            guard totalMinutes * 60 >= recorded - 1 else {
                return String(format: text("taskTimeBelowRecorded"), locale: locale, Int(ceil(recorded / 60)))
            }
        }
        let goal = inferredGoal(for: task)
        perform {
            if currentTaskID == task.id && (timer.isRunning || hasProgress) {
                try controller?.pause(now: ProcessInfo.processInfo.systemUptime, date: Date())
                try controller?.reset(now: ProcessInfo.processInfo.systemUptime, date: Date())
            }
            try store?.recordTaskTime(taskID: task.id, totalSeconds: totalMinutes.map { $0 * 60 }, goal: goal, complete: complete)
            try controller?.reconcileCompletedTask()
            try reload()
        }
        return storageError
    }

    func chooseTask(_ task: FocusTask?, forFocus: Bool = false) {
        guard storageReady else { return }
        if hasOpenInterval {
            if currentTaskID == task?.id { screen = .focus }
            return
        }
        let goal = task == nil ? goals.first { $0.id == currentGoalID } : inferredGoal(for: task)
        perform {
            if forFocus && timer.phase != .focus {
                try controller?.select(phase: .focus, work: workMinutes, rest: restMinutes)
            }
            try controller?.selectTask(task, goal: goal)
            lastFinishedFocus = nil
            screen = .focus
        }
    }

    func startTask(_ task: FocusTask, goal: PersonalGoal? = nil) {
        guard storageReady, !task.isCompleted else { return }
        let destination = goal ?? inferredGoal(for: task)
        if currentTaskID == task.id && currentGoalID == destination?.id && timer.phase == .focus && (timer.isRunning || hasProgress) {
            toggleTimer(); return
        }
        activity.settleGoalRules()
        perform {
            try prepareFocus(task: task, goal: destination)
            screen = .focus
            try controller?.toggle(now: ProcessInfo.processInfo.systemUptime, date: Date(), autoAdvance: autoAdvance)
            try reload()
        }
    }

    private func prepareFocus(task: FocusTask?, goal: PersonalGoal?) throws {
        lastFinishedFocus = nil
        if timer.isRunning || hasProgress {
            try controller?.pause(now: ProcessInfo.processInfo.systemUptime, date: Date())
            try controller?.reset(now: ProcessInfo.processInfo.systemUptime, date: Date())
        }
        try controller?.select(phase: .focus, work: workMinutes, rest: restMinutes)
        try controller?.selectTask(task, goal: goal)
    }

    var suggestedTaskGoal: PersonalGoal? {
        automaticGoalSelection ? inferredGoal(for: nil) : nil
    }

    func inferredGoal(for task: FocusTask?) -> PersonalGoal? {
        let linked = task.map { task in goals.filter { $0.taskIDs.contains(task.id) } } ?? []
        let eligible = linked.isEmpty ? goals : linked
        if eligible.count == 1 { return eligible.first }
        return eligible.first { $0.id == currentGoalID }
    }

    func selectGoal(_ goal: PersonalGoal?, keepingTask: Bool = false) {
        guard storageReady else { return }
        automaticGoalSelection = goal != nil
        guard currentGoalID != goal?.id else { return }
        if keepingTask && !hasOpenInterval {
            let task = tasks.first { $0.id == currentTaskID && !$0.isCompleted }
            perform { try controller?.selectTask(task, goal: goal) }
            return
        }
        let wasRunning = timer.isRunning
        activity.settleGoalRules()
        perform {
            try prepareFocus(task: nil, goal: goal)
            if wasRunning { try controller?.toggle(now: ProcessInfo.processInfo.systemUptime, date: Date(), autoAdvance: autoAdvance) }
            try reload()
        }
    }

    func startGoal(_ goal: PersonalGoal) {
        guard storageReady, day.active == nil else { return }
        if currentGoalID == goal.id && timer.phase == .focus && (timer.isRunning || hasProgress) { toggleTimer(); return }
        activity.settleGoalRules()
        perform {
            try prepareFocus(task: nil, goal: goal)
            screen = .focus
            try controller?.toggle(now: ProcessInfo.processInfo.systemUptime, date: Date(), autoAdvance: autoAdvance)
            try reload()
        }
    }

    private func recordGoalActivity(_ intervals: [ActivityAccrual]) {
        guard storageReady else { return }
        let mapped = intervals.flatMap { value -> [GoalActivitySegment] in
            let appGoal = goals.first { $0.applicationIDs.contains(value.bundleID) }
            let siteGoal: PersonalGoal? = value.domain.flatMap { domain in
                goals.flatMap { goal in goal.siteHosts.filter { WebsiteHost.matches(domain, rule: $0) }.map { (goal, $0.count) } }.max { $0.1 < $1.1 }?.0
            }
            var result: [GoalActivitySegment] = []
            var remainingStart = value.start
            if let siteGoal, let domain = value.domain, let end = value.domainEnd, end > value.start {
                let clipped = min(value.end, end)
                result.append(GoalActivitySegment(goalID: siteGoal.id, bundleID: "site:" + value.bundleID + ":" + domain, start: value.start, end: clipped))
                remainingStart = clipped
            }
            if let appGoal, remainingStart < value.end { result.append(GoalActivitySegment(goalID: appGoal.id, bundleID: value.bundleID, start: remainingStart, end: value.end)) }
            return result
        }
        guard !mapped.isEmpty else { return }
        perform {
            for segment in mapped { try store?.recordGoalActivity(segment) }
            goalActivity = try store?.goalActivity() ?? []
            try refreshDailyGoalPlans()
        }
    }

    func retryStorage() {
        if controller == nil { openStorage(); return }
        perform {
            if try controller?.refresh(now: ProcessInfo.processInfo.systemUptime, date: Date(), forceSave: true, autoAdvance: autoAdvance) == true {
                playTransitionSound()
            }
            try reload()
        }
    }

    private func pauseAndSave() {
        guard controller != nil else { return }
        perform { try controller?.pause(now: ProcessInfo.processInfo.systemUptime, date: Date()); try refreshDailyGoalPlans() }
    }

    private func openStorage() {
        perform {
            let opened = try FocusStore(url: databaseURL ?? FocusStore.defaultURL())
            try opened.pruneGoalActivity(now: Date())
            let restored = try SessionController(store: opened)
            store = opened
            controller = restored
            try reload()
            if !dayError, day.migratedActivityPlanner != true {
                var migrated = day
                migrated.migratePlanner(tasks: tasks, goals: goals)
                day = migrated
            }
        }
    }

    private func reload() throws {
        tasks = try store?.tasks() ?? []
        goals = try store?.goals() ?? []
        goalActivity = try store?.goalActivity() ?? []
        sessions = try store?.sessions() ?? []
        presets = try store?.presets() ?? []
        dailyGoalPlans = try store?.dailyGoalPlans() ?? []
        try refreshDailyGoalPlans()
    }

    func goalPlansForToday(now: Date) -> [DailyGoalPlan] {
        let key = LocalDay.string(now)
        let range = ReportRange.make(period: .today, now: now, customStart: now, customEnd: now)
        let entries = goalProgressSessions
        return goals.map { goal in
            let progress = GoalProgress(goal: goal, tasks: tasks, sessions: entries, activity: goalActivity, now: now, reporting: range)
            return DailyGoalPlan(day: key, goalID: goal.id, title: goal.title,
                                 targetSeconds: Double(goal.targetMinutes) * 60 / (goal.period == .day ? 1 : 7), seconds: progress.seconds)
        }.sorted { $0.goalID < $1.goalID }
    }

    private func refreshDailyGoalPlans(now: Date = Date()) throws {
        let key = LocalDay.string(now)
        let plans = goalPlansForToday(now: now)
        if plans != dailyGoalPlans.filter({ $0.day == key }).sorted(by: { $0.goalID < $1.goalID }) {
            try store?.saveDailyGoalPlans(plans, day: key)
            dailyGoalPlans = dailyGoalPlans.filter { $0.day != key } + plans
        }
        lastPlanUpdate = now
    }

    private func sync() {
        guard let controller else { return }
        timer = controller.timer
        workMinutes = controller.active.workMinutes
        restMinutes = controller.active.restMinutes
        restoredSession = controller.wasRestored
        currentTaskID = controller.active.taskID
        currentGoalID = controller.active.goalID
        currentGoalTitle = goals.first { $0.id == currentGoalID }?.title ?? controller.active.goalTitle
        currentTaskTitle = tasks.first { $0.id == controller.active.taskID }?.title ?? controller.active.taskTitle
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
            storageError = nil
        } catch {
            controller?.freezeAfterFailure(now: ProcessInfo.processInfo.systemUptime)
            storageError = error.localizedDescription
        }
        sync()
    }
}
