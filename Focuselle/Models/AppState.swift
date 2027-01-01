import AppKit
import AVFoundation
import SwiftUI
import Combine

enum PlanStatus: Equatable {
    case guest, checking, unavailable, pending, free, pro(Date)
}

/// Discrete device-local zoom levels. This is UI preference, not workspace data.
enum InterfaceZoomCommand: Equatable {
    case increase, decrease, reset
    static let levels = Array(stride(from: 80, through: 150, by: 10))
    static func normalized(_ value: Int) -> Int {
        let clamped = max(80, min(150, value))
        return ((clamped + 5) / 10) * 10
    }
    func applying(to percent: Int) -> Int {
        let current = Self.normalized(percent)
        switch self {
        case .increase: return Self.normalized(current + 10)
        case .decrease: return Self.normalized(current - 10)
        case .reset: return 100
        }
    }
    static func resolve(key: String?, modifiers: NSEvent.ModifierFlags) -> Self? {
        guard modifiers.contains(.command), !modifiers.contains(.control), !modifiers.contains(.option) else { return nil }
        switch key {
        case "+", "=": return .increase
        case "-" where !modifiers.contains(.shift): return .decrease
        case "0" where !modifiers.contains(.shift): return .reset
        default: return nil
        }
    }
}

enum Screen: String, CaseIterable, Identifiable {
    case home, planner, focus, activity, settings
    var id: String { rawValue }
    var titleKey: String {
        switch self { case .home: "todayTitle"; case .planner: "calendar"; case .activity: "progressTitle"; default: rawValue }
    }
    static let navigation: [Screen] = [.home, .planner, .activity, .focus]
    // Keep settings and the profile fixed; discard unknown/duplicated entries
    // and append newly introduced navigation destinations after an update.
    static func navigationOrder(_ raw: [String]?) -> [Screen] {
        var result: [Screen] = []
        for value in raw ?? [] {
            if let screen = Screen(rawValue: value), navigation.contains(screen), !result.contains(screen) {
                result.append(screen)
            }
        }
        return result + navigation.filter { !result.contains($0) }
    }
    static func moving(_ screen: Screen, to destination: Int, in order: [Screen]) -> [Screen] {
        guard let original = order.firstIndex(of: screen), navigation.contains(screen) else { return order }
        var result = order
        result.remove(at: original)
        result.insert(screen, at: max(0, min(result.count, destination)))
        return result
    }
    static func navigationDestination(_ screen: Screen, displacement: Double, rowHeight: Double, in order: [Screen]) -> Int? {
        guard let initial = order.firstIndex(of: screen), displacement.isFinite, rowHeight.isFinite, rowHeight > 0 else { return nil }
        let rows = max(-Double(order.count), min(Double(order.count), displacement / rowHeight))
        return max(0, min(order.count - 1, initial + Int(rows.rounded())))
    }
    // Number shortcuts belong to the visible rail slots, not to screen identity.
    // Settings is a separate, fixed command.
    func shortcutKey(in order: [Screen]) -> Character {
        if self == .settings { return "," }
        let index = order.firstIndex(of: self) ?? Self.navigation.firstIndex(of: self)!
        return Character(String(index + 1))
    }
    func shortcut(in order: [Screen]) -> String { "⌘" + String(shortcutKey(in: order)) }
    var shortcutKey: Character { shortcutKey(in: Self.navigation) }
    var shortcut: String { shortcut(in: Self.navigation) }
    var symbol: String {
        switch self { case .home: "sun.max"; case .planner: "calendar"; case .activity: "chart.bar"; case .focus: "timer"; case .settings: "slider.horizontal.3" }
    }
}

enum ProgressSection: String, CaseIterable {
    case focus = "progressSessions"
    case activities = "progressActivities"
    case apps = "progressApps"
    case goals = "progressGoals"
    case analysis = "progressAnalysis"
}

enum Theme: String, CaseIterable { case system, light, dark
    // Resolve the system option explicitly. A nil SwiftUI preferred scheme can
    // retain a previous presentation override when switching back to System.
    func resolved(system: ColorScheme) -> ColorScheme {
        switch self { case .system: system; case .light: .light; case .dark: .dark }
    }

    static func systemScheme(for appearance: NSAppearance) -> ColorScheme {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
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
    let calendarReminders: CalendarReminderController
    let browser: BrowserActivity
    let updates: UpdateController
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

    private var protectionCalendarCache: (key:String, windows:[ProScheduledProtectionWindow])?
    @Published var dayError = false { didSet { if oldValue != dayError {
        protectionCalendarCache=nil; activity.refreshProProtection(); refreshCalendarReminders()
    } } }
    @Published var day: DayBook {
        didSet {
            protectionCalendarCache=nil
            guard !dayError else { activity.refreshProProtection(); refreshCalendarReminders(); return }
            do {
                try saveDayWorkspace()
                if activeSyncScope != nil { queueAccountSync() }
            } catch { dayError = true }
            activity.refreshProProtection()
            refreshCalendarReminders()
        }
    }

    /// Reuse precisely the same wall-clock conversion as calendar reminders.
    /// No time is inferred for undated, skipped, completed or all-day markers.
    func scheduledProtectionWindows(on now:Date, calendar:Calendar = .current) -> [ProScheduledProtectionWindow] {
        guard !dayError,storageReady,hasPro else{return []}
        let local=LocalDay.string(now,timeZone:calendar.timeZone)
        let key=local+"|"+calendar.timeZone.identifier+"|"+language
        if let cached=protectionCalendarCache,cached.key==key{return cached.windows}
        let windows=day.scheduledPlans.compactMap {plan -> ProScheduledProtectionWindow? in
            guard plan.isOpen,plan.day==local,let minute=plan.startMinute,
                  (0..<1440).contains(minute),(1...1440-minute).contains(plan.item.minutes) else{return nil}
            let event=CalendarReminderEvent(id:plan.id,day:plan.day,startMinute:minute,duration:plan.item.minutes,name:title(plan.item))
            guard let start=CalendarReminderPlanner.start(event,calendar:calendar) else{return nil}
            let end=CalendarReminderPlanner.end(event,start:start,calendar:calendar)
            guard end>start else{return nil}
            return .init(planID:plan.id,title:title(plan.item),category:plan.item.category,start:start,end:end)
        }.sorted{($0.start,$0.end,$0.planID)<($1.start,$1.end,$1.planID)}
        protectionCalendarCache=(key,windows)
        return windows
    }

    /// A timetable notification belongs to exactly the current workspace and
    /// one still-open, timed activity; an active/already logged event is not a reminder.
    func refreshCalendarReminders() {
        let recorded = Set(day.history.compactMap(\.planID)).union((day.focusLinks ?? [:]).values.compactMap(\.planID))
        let events: [CalendarReminderEvent] = dayError ? [] : day.scheduledPlans.compactMap { plan in
            guard plan.isOpen, day.active?.planID != plan.id, !recorded.contains(plan.id), let start = plan.startMinute else { return nil }
            return CalendarReminderEvent(id: plan.id, day: plan.day, startMinute: start, duration: plan.item.minutes, name: title(plan.item))
        }
        calendarReminders.update(workspace: activeSyncScope?.identifier ?? "guest", events: events, language: language)
    }

    @Published private(set) var navigationOrder: [Screen] = Screen.navigation
    func moveNavigation(_ screen: Screen, to position: Int) {
        let next = Screen.moving(screen, to: position, in: navigationOrder)
        guard next != navigationOrder else { return }
        navigationOrder = next
        defaults.set(next.map(\.rawValue), forKey: "navigationOrder.v1")
    }

    enum WorkspaceModal: Equatable {
        case daySummary, calendarImport, calendarCopy, protection(ProtectionPanelRoute)
        var requiresPro:Bool {switch self {case .calendarCopy,.protection:return true;default:return false}}
    }
    @Published var workspaceModal: WorkspaceModal?

    @Published var screen: Screen = .home {
        didSet {
            workspaceModal = nil
            proSheet = nil
            showsPlanComparison = false
            showsAccountAuth = false
            showsAccountProfile = false
            if screen != .planner { plannerCatalogOpen = false; plannerCreateRequested=false }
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
        if let scope = activeSyncScope {
            do { try store?.recordSyncVisit(key, scope: scope) }
            catch { accountSyncStatus = .localFailure; return }
        }
        profileVisitDays.insert(key)
        if activeSyncScope == nil { defaults.set(profileVisitDays.sorted(), forKey: "profileVisitDays.v1") }
        queueAccountSync()
        if storageReady && !goals.isEmpty {
            perform { try refreshDailyGoalPlans(now: date) }
        }
    }

    var profileActivity: ProfileActivitySummary {
        let now = Date()
        return ProfileActivitySummary(visits: profileVisitDays, plans: dailyGoalPlans, now: now)
    }

    func openAccountProfile() {
        proSheet = nil
        showsPlanComparison = false
        recordProfileVisit()
        guard !showsAccountProfile || showsAccountAuth else { return }
        showsAccountAuth = false
        showsAccountProfile = true
    }

    func openAccountAuth() {
        proSheet = nil
        showsPlanComparison = false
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
    @Published private(set) var plannerCreateRequested = false

    var canNavigateWorkspace:Bool {
        !showsOnboarding && !showsAccountAuth && !showsInitialAccountAuth
    }
    var canTransferPlan:Bool {canNavigateWorkspace && !dayError}
    var canRequestNewActivity:Bool {storageReady && canTransferPlan}

    func canContinuePlanTransfer(workspace:UUID)->Bool {
        canTransferPlan && workspace==proWorkspaceGeneration
    }

    /// Cmd-N has a predictable target: the selected current/future calendar
    /// day if already on Calendar, otherwise today. Never create a past event.
    func requestNewActivity(now:Date = .now) {
        guard canRequestNewActivity else{return}
        if screen != .planner || showsAccountProfile || showsPlanComparison ||
            LocalDay.string(plannerDate)<LocalDay.string(now) {plannerDate=now}
        openPlanner()
        plannerCreateRequested=true
    }

    @discardableResult
    func consumePlannerCreateRequest()->Bool {
        guard plannerCreateRequested else{return false}
        plannerCreateRequested=false
        return canRequestNewActivity && screen == .planner
    }

    func openPlanner(catalog: Bool = false) {
        screen = .planner
        plannerCatalogOpen = catalog
        if catalog { catalogFocusRequest += 1 }
    }

    @Published var plannerDate = Date()
    @Published var highlightedPlanID: String?
    @Published var highlightedGoalID: String?
    struct ActivityLaunchNotice:Identifiable,Equatable {let id=UUID();let key:String}
    @Published var activityLaunchNotice:ActivityLaunchNotice?
    @Published var lastActivityResult: DayEntry?
    @Published var progressSection: ProgressSection?
    @Published var timer = FocusTimer()
    @Published var visualStyle: VisualStyle { didSet { defaults.set(visualStyle.rawValue, forKey: "visualStyle") } }
    @Published var timerFace: TimerFace { didSet { defaults.set(timerFace.rawValue, forKey: "timerFace") } }
    @Published var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    @Published private(set) var interfaceScalePercent: Int
    // Ephemeral feedback only: never stored or synced with the zoom preference.
    @Published private(set) var interfaceZoomNoticeID: UUID?
    func setInterfaceScale(_ percent: Int) {
        let next = InterfaceZoomCommand.normalized(percent)
        guard next != interfaceScalePercent else { return }
        interfaceScalePercent = next
        defaults.set(next, forKey: "interfaceScalePercent")
    }
    func applyInterfaceZoom(_ command: InterfaceZoomCommand) {
        setInterfaceScale(command.applying(to: interfaceScalePercent))
        interfaceZoomNoticeID = UUID()
    }
    func dismissInterfaceZoomNotice(_ id: UUID) {
        guard interfaceZoomNoticeID == id else { return }
        interfaceZoomNoticeID = nil
    }

    @Published private(set) var systemColorScheme: ColorScheme = .light
    var resolvedColorScheme: ColorScheme { theme.resolved(system: systemColorScheme) }

    func refreshSystemAppearance() {
        let current = Theme.systemScheme(for: NSApplication.shared.effectiveAppearance)
        if systemColorScheme != current { systemColorScheme = current }
    }
    @Published var language: String { didSet { defaults.set(language, forKey: "language"); refreshCalendarReminders() } }
    @Published var soundEnabled: Bool { didSet { defaults.set(soundEnabled, forKey: "soundEnabled") } }
    @Published var quickCaptureShortcutEnabled: Bool { didSet { defaults.set(quickCaptureShortcutEnabled, forKey: "quickCaptureShortcutEnabled") } }
    /// Runtime-only availability; a preference is not proof of registration.
    @Published private(set) var quickCaptureShortcutRegistered = false
    func updateQuickCaptureShortcutRegistration(_ available: Bool) {
        if available != quickCaptureShortcutRegistered { quickCaptureShortcutRegistered = available }
    }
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
    private var appearanceObservation: NSKeyValueObservation?
    private var nativeTransitionPlayer:AVAudioPlayer?
    private var automaticGoalSelection = true

    @Published private(set) var proEntitlement: ProEntitlement?
    @Published private(set) var proLoading = false
    @Published private(set) var proVerificationFailed = false
    @Published var proSheet: ProPage?
    private var proClient: ProEntitlementClient?
    private var proRefreshGeneration = 0
    private var proRequestedToken: String?
    private var proLastChecked = Date.distantPast

    var proVerified: Bool {
        guard account.isCloud, !account.offline, let session=account.session, !session.isExpired else { return false }
        return proEntitlement?.isActive(for:session.account.id) == true
    }
    var hasPro: Bool {
        guard proVerified, accountSyncEnabled, let session=account.session else { return false }
        return activeSyncScope?.accountID == session.account.id.lowercased()
    }
    @Published private(set) var proUsageRevision=0
    @Published private(set) var proUsageError=false
    private var proUsageBoundary=Date()
    private var proUsageKey:String? {activeSyncScope.map{"proUsage.capture.v1."+$0.identifier}}
    var proUsageCaptureEnabled:Bool {
        guard hasPro,let key=proUsageKey else{return false}
        return defaults.bool(forKey:key)
    }
    var proUsageRecording:Bool {proUsageCaptureEnabled && activity.enabled && !activity.error && !proUsageError}

    /// Additional precision is explicitly opt-in per account and device,
    /// separate from ordinary app totals and already configured goal rules.
    @discardableResult
    func setProUsageCapture(_ enabled:Bool)->Bool {
        guard hasPro,let key=proUsageKey,storageReady,(!enabled || (activity.enabled && !activity.error)) else{return false}
        activity.settleGoalRules()
        defaults.set(enabled,forKey:key)
        proUsageBoundary=Date();proUsageRevision += 1;proUsageError=false
        return true
    }

    private func recordProUsage(_ intervals:[ActivityAccrual]) {
        guard proUsageRecording,activeSyncScope != nil,let store,storageReady else{return}
        let now=Date()
        let rows=intervals.compactMap{ value -> ProUsageSpan? in
            let start=max(value.start,proUsageBoundary),end=min(value.end,now)
            guard end>start,!ActivityLedger.ignoredAppIDs.contains(value.bundleID),!activity.ledger.excluded.contains(value.bundleID) else{return nil}
            return .init(bundleID:value.bundleID,start:start,end:end)
        }
        guard !rows.isEmpty else{return}
        do {try store.appendProUsage(rows,now:now);proUsageRevision += 1}
        catch {proUsageError=true}
    }

    func proTimeReview(on date:Date,now:Date = .now)->ProTimeReview? {
        guard hasPro,activeSyncScope != nil,storageReady,!dayError,let store else{return nil}
        do {
            return ProTimeReview.make(day:date,now:now,usage:try store.proUsage(on:date,now:now),
                book:day,sessions:goalSessions,automatic:goalActivity,goals:goals,excluded:activity.ledger.excluded)
        } catch{return nil}
    }

    /// Read by absolute bounds, not report labels. A focus session can
    /// retain a different source-local day after travel.
    func proWeekSamples(_ intervals:[ProWeekDetail.Slice],now:Date = .now)->[ProUsageSpan]? {
        guard hasPro,activeSyncScope != nil,storageReady,!dayError,let store else{return nil}
        let calendar=Calendar.current
        guard let first=intervals.first,let last=intervals.last,
              let cutoff=calendar.date(byAdding:.day,value:-14,to:now) else{return []}
        let lower=max(cutoff,first.span.start),upper=min(now,last.span.end)
        guard upper>lower else{return []}
        var day=calendar.startOfDay(for:lower),result=[ProUsageSpan]()
        do {
            while day<upper {
                guard let next=calendar.date(byAdding:.day,value:1,to:day),next>day else{return nil}
                for sample in try store.proUsage(on:day,now:now) where sample.valid {
                    let start=max(lower,day,sample.start),end=min(upper,next,sample.end)
                    if start<end {result.append(.init(bundleID:sample.bundleID,start:start,end:end))}
                }
                day=next
            }
            return result
        } catch {return nil}
    }

    func proAttentionInsight(range:ReportRange,now:Date = .now)->ProAttentionInsight? {
        guard hasPro,activeSyncScope != nil,storageReady,!dayError,let store else{return nil}
        let cal=range.calendar
        let oldest=cal.date(byAdding:.day,value:-13,to:cal.startOfDay(for:now)) ?? now
        let start=cal.startOfDay(for:range.start)
        let end=min(cal.date(byAdding:.day,value:1,to:cal.startOfDay(for:range.end)) ?? now,now)
        guard end>start else{return nil}
        do {
            let recent=range.days.filter{$0>=oldest && $0<end}
            let raw=try recent.flatMap{try store.proUsage(on:$0,now:now)}
            return ProAttentionInsight.make(range:DateInterval(start:start,end:end),usage:raw,sessions:sessions,
                categories:activity.ledger.categories,excluded:activity.ledger.excluded)
        } catch {return nil}
    }

    @discardableResult
    func clearProUsage()->Bool {
        guard hasPro,let store,activeSyncScope != nil else{return false}
        activity.settleGoalRules()
        do{try store.deleteProUsage();proUsageRevision += 1;proUsageBoundary=Date();return true}
        catch{proUsageError=true;return false}
    }

    /// Convert only explicitly selected, previously unaccounted intervals
    /// into normal synced activity records; raw app identifiers stay local.
    @discardableResult
    func acceptProUsage(_ expected:ProTimeReview.Group,date:Date,goalID:String,workspace:UUID,
                        confirmedUntimed:Bool,now:Date = .now)->Bool {
        guard hasPro,workspace==proWorkspaceGeneration,storageReady,!dayError,
            !hasOpenInterval,day.active==nil,let goal=goals.first(where:{$0.id==goalID}) else{return false}
        activity.settleGoalRules()
        guard let fresh=proTimeReview(on:date,now:now),
            (!fresh.hasUntimedRecords || confirmedUntimed),
            let row=fresh.groups.first(where:{$0.id==expected.id}),row==expected,
            !row.spans.isEmpty,row.spans.count<=500 else{return false}
        var book=day
        let category=pastimes.first{day.goalAssignments?[$0.id]==goalID}?.category ?? "work"
        for span in row.spans {
            let item=Pastime(id:"pro-reviewed-"+goal.id,category:category,
                minutes:max(1,min(1440,Int(ceil(span.end.timeIntervalSince(span.start)/60)))),energy:1,resource:"screen",name:goal.title)
            book.history.append(DayEntry(item:item,start:span.start,end:span.end,goalID:goalID))
        }
        guard hasPro,workspace==proWorkspaceGeneration,commitActivityChange(book,checkSyncRecords:true) else{return false}
        proUsageRevision += 1
        refreshGoalPlanAfterActivity(on:date)
        return true
    }

    @discardableResult
    func rememberProUsageRule(bundleID:String,goalID:String,workspace:UUID)->Bool {
        guard hasPro,workspace==proWorkspaceGeneration,storageReady,!hasOpenInterval,day.active==nil,
              !ActivityLedger.ignoredAppIDs.contains(bundleID),!activity.ledger.excluded.contains(bundleID),
              let row=goals.first(where:{$0.id==goalID}),
              !goals.contains(where:{$0.id != goalID && $0.applicationIDs.contains(bundleID)}) else{return false}
        guard !row.applicationIDs.contains(bundleID) else{return true}
        var goal=row;goal.applicationIDs.insert(bundleID)
        return saveGoal(goal)
    }

    /// Revoke a future automatic mapping without altering any credited time.
    /// The caller's account and selected goal must still match at confirmation.
    @discardableResult
    func removeProUsageRule(bundleID:String,goalID:String,workspace:UUID)->Bool {
        guard hasPro,workspace==proWorkspaceGeneration,storageReady,
              !hasOpenInterval,day.active==nil,
              var goal=goals.first(where:{$0.id==goalID && $0.applicationIDs.contains(bundleID)}) else{return false}
        goal.applicationIDs.remove(bundleID)
        return saveGoal(goal)
    }

    #if PRO_FLOW_TESTS
    /// Only compiled in the isolated mock-review executable and native tests.
    func seedProUsageFixture(_ rows:[ProUsageSpan],now:Date = .now)throws {
        guard hasPro,let store,activeSyncScope != nil else{throw DatabaseError.invalidData}
        try store.appendProUsage(rows,now:now);proUsageRevision += 1
    }
    #endif

    @Published private(set) var showsPlanComparison = false
    var planStatus: PlanStatus {
        guard let session = account.session else { return .guest }
        guard account.isCloud, !account.offline, !session.isExpired else { return .unavailable }
        if proLoading { return .checking }
        guard !proVerificationFailed else { return .unavailable }
        guard let value = proEntitlement, value.accountID == session.account.id.lowercased() else { return .checking }
        switch value.status {
        case .free, .expired, .revoked: return .free
        case .pending: return .pending
        case .active:
            guard proVerified, let expiry = value.expiresAt else { return .unavailable }
            return .pro(expiry)
        }
    }

    func openPlanComparison() { proSheet = nil; showsPlanComparison = true }
    func closePlanComparison() { showsPlanComparison = false }

    func openProtection(on date:Date?=nil,plan:ActivityPlan?=nil) {
        guard hasPro else {openPlanComparison();return}
        let dayKey=plan?.day ?? LocalDay.string(date ?? (screen == .planner ? plannerDate:.now))
        let route=ProtectionPanelRoute(workspace:proWorkspaceGeneration,day:dayKey,planID:plan?.id,category:plan?.item.category)
        proSheet=nil
        workspaceModal = .protection(route)
    }

    func openPro(_ page: ProPage = .overview) {
        guard hasPro else { openPlanComparison(); return }
        // Pro extends each workspace, rather than opening a separate product.
        let wasOpen = proSheet == page && !showsPlanComparison && !showsAccountProfile
        switch page {
        case .overview:
            screen = .home
            return
        case .plan, .adapt, .templates:
            if screen != .planner || showsPlanComparison || showsAccountProfile { openPlanner() }
            plannerCatalogOpen = false
        case .report:
            if screen != .activity || showsPlanComparison || showsAccountProfile { screen = .activity }
            progressSection = .analysis
            proSheet = nil
            return
        case .protect:
            openProtection()
            return
        }
        proSheet = wasOpen ? nil : page
    }
    private func invalidateProVerification() {
        proRefreshGeneration += 1
        proRequestedToken = nil
        proEntitlement = nil
        protectionCalendarCache=nil
        proUsageBoundary=Date()
        proLoading = false
        proVerificationFailed = account.session != nil
        proSheet = nil
        activity.refreshProProtection()
    }

    func refreshProEntitlement(force: Bool = false) async {
        guard account.isCloud, !account.offline, let session=account.session, !session.isExpired, let proClient else {
            invalidateProVerification()
            return
        }
        let id=session.account.id.lowercased()
        if proEntitlement?.accountID != id { proEntitlement=nil; proLastChecked = .distantPast }
        if proLoading && proRequestedToken==session.token {return}
        if !force && proRequestedToken==session.token && Date().timeIntervalSince(proLastChecked)<60 {return}
        proRefreshGeneration += 1
        let generation=proRefreshGeneration
        proRequestedToken=session.token; proLoading=true;proVerificationFailed=false
        defer {
            if proRefreshGeneration == generation {
                proLoading = false
                if !hasPro { proSheet = nil }
                activity.refreshProProtection()
            }
        }
        do {
            let result=try await proClient.fetch(session:session)
            guard proRefreshGeneration == generation,account.session?.token==session.token,account.session?.account.id.lowercased()==id else {return}
            if !hasPro {activity.settleGoalRules();proUsageBoundary=Date()}
            proEntitlement=result;proVerificationFailed=false;proLastChecked = .now
        } catch {
            guard proRefreshGeneration == generation,account.session?.token==session.token else {return}
            proEntitlement=nil;proUsageBoundary=Date();proVerificationFailed=true;proLastChecked = .now
        }
    }

    @Published private(set) var accountSyncEnabled = false
    @Published private(set) var accountSyncStatus: AccountSyncStatus = .disabled
    @Published private(set) var accountSyncLastSync: Date?
    @Published private(set) var accountSyncConflictCount = 0
    // Unknown until this account has received a validated response.
    @Published private(set) var accountCalendarSyncAvailable: Bool?
    // A reopened workspace must never accept drafts from its previous lifetime.
    @Published private(set) var proWorkspaceGeneration = UUID()
    private var activeSyncScope: SyncScope? {
        didSet {
            guard oldValue != activeSyncScope else { return }
            cancelProfileSync()
            accountCalendarSyncAvailable = nil
            // Cancel old-scope requests before the replacement DayBook is published.
            calendarReminders.update(workspace: activeSyncScope?.identifier ?? "guest", events: [], language: language)
            proWorkspaceGeneration = UUID()
            proUsageBoundary=Date();proUsageRevision += 1;proUsageError=false
            proSheet = nil
        }
    }
    struct ProfileSnapshot: Equatable {
        let scope: SyncScope
        let cache: ProfileCache
    }
    @Published private var loadedProfile: ProfileSnapshot?
    @Published private(set) var profileCacheIssue=false
    private var profileTask: Task<Void,Never>?
    private var profileGeneration = UUID()
    private var profileScope: SyncScope? {
        guard let session = account.session, let project = account.project else { return nil }
        return SyncScope(project:project,session:session)
    }
    var profileSnapshot: ProfileSnapshot? {
        guard let loadedProfile, loadedProfile.scope == profileScope else { return nil }
        return loadedProfile
    }
    private(set) var profilePhoto: CGImage?
    var displayedPhoto: CGImage? { (profileSnapshot == nil ? nil : profilePhoto) ?? account.avatar }
    var displayedName: String? {
        guard let identity = account.session?.account else { return nil }
        return (profileSnapshot?.cache.local.value ?? ProfileCustomization()).displayed(using:identity).name
    }
    var displayedNickname: String? {
        guard let identity=account.session?.account else{return nil}
        let nick=(profileSnapshot?.cache.local.value ?? ProfileCustomization()).displayed(using:identity).nickname
        return nick.isEmpty ? nil:"@"+nick
    }
    private func cancelProfileSync() {
        profileGeneration = UUID()
        profileTask?.cancel()
        profileTask = nil
    }
    private func loadProfile() {
        // A refresh token is not a new account. Cancel a request tied to the
        // old session, but retain the canonical in-memory cache and image for
        // the same scope instead of decoding/re-publishing it on every refresh.
        cancelProfileSync()
        if let scope=profileScope,loadedProfile?.scope==scope {return}
        guard let scope=profileScope else {
            profilePhoto=nil
            if loadedProfile != nil {loadedProfile=nil}
            if profileCacheIssue {profileCacheIssue=false}
            return
        }
        guard let cache=ProfileCache.load(defaults,scope:scope) else {
            profilePhoto=nil
            if loadedProfile != nil {loadedProfile=nil}
            if !profileCacheIssue {profileCacheIssue=true}
            return
        }
        if profileCacheIssue {profileCacheIssue=false}
        profilePhoto = cache.local.value.image
        loadedProfile = ProfileSnapshot(scope:scope,cache:cache)
    }
    func retryProfileCache() {
        guard profileCacheIssue else{return}
        loadProfile()
        if !profileCacheIssue {syncProfile()}
    }
    private func persistProfile(_ cache: ProfileCache, scope: SyncScope) -> Bool {
        guard scope == profileScope, (try? cache.save(defaults,scope:scope)) != nil else { return false }
        if loadedProfile?.scope != scope || loadedProfile?.cache.local.value.photo != cache.local.value.photo ||
            (cache.local.value.photo != nil && profilePhoto==nil) {
            profilePhoto=cache.local.value.image
        }
        let next=ProfileSnapshot(scope:scope,cache:cache)
        if loadedProfile != next {loadedProfile=next}
        return true
    }
    func saveProfile(_ value: ProfileCustomization, from original: ProfileSnapshot) -> Bool {
        guard value.valid, profileSnapshot == original, original.cache.conflict == nil else { return false }
        if value == original.cache.local.value { return true }
        var cache = original.cache
        cache.local.value = value
        cache.dirty = true
        guard persistProfile(cache,scope:original.scope) else { return false }
        syncProfile()
        return true
    }
    func resolveProfile(_ original: ProfileSnapshot, keepingLocal: Bool) -> Bool {
        guard original == profileSnapshot, let remote = original.cache.conflict else { return false }
        var cache = ProfileCache(local:remote)
        if keepingLocal {
            cache.local.value = original.cache.local.value
            cache.dirty = true
        }
        guard persistProfile(cache,scope:original.scope) else { return false }
        syncProfile()
        return true
    }
    private func syncProfile() {
        guard profileTask == nil, let sent = profileSnapshot, sent.cache.conflict == nil,
              accountSyncEnabled, activeSyncScope == sent.scope, let client = syncClient,
              let session = account.session, !account.offline, !account.busy, !session.isExpired else { return }
        let generation = profileGeneration
        profileTask = Task { [weak self] in
            let response = try? await client.exchangeProfile(sent.cache,session:session)
            guard let self, self.profileGeneration == generation else { return }
            self.profileTask = nil
            guard self.account.session?.token == session.token, self.activeSyncScope == sent.scope,
                  self.accountSyncEnabled, let response, let current = self.profileSnapshot,
                  current.scope == sent.scope else { return }
            if current != sent && !sent.cache.dirty && response == sent.cache.local { self.syncProfile(); return }
            var cache = current.cache
            if current != sent && sent.cache.dirty && response.value == sent.cache.local.value {
                // A second local edit arrived while the server acknowledged the first.
                cache.local.revision = response.revision
            } else {
                do { try cache.receive(response) } catch { return }
            }
            if cache != current.cache { _ = self.persistProfile(cache,scope:sent.scope) }
            if current != sent && cache.dirty && cache.conflict == nil { self.syncProfile() }
        }
    }

    private var syncClient: AccountSyncClient?
    private var syncTask: Task<Void, Never>?
    private var syncGeneration = 0
    private var syncDirty = false
    private var syncObservers = Set<AnyCancellable>()
    private var pendingSyncConflict: (remote: [SyncKey: SyncRecord], keys: Set<SyncKey>, dayRemote: [SyncKey: SyncRecord], dayKeys: Set<SyncKey>)?
    private var syncDayBase: [SyncKey:SyncRecord] = [:]
    private func dayEnvelopeKey(_ scope: SyncScope) -> String { "dayBook.workspace.v2." + scope.identifier }
    // A value of the wrong type is damaged storage, not a missing workspace.
    private func workspaceData(forKey key: String) throws -> Data? {
        guard let value = defaults.object(forKey: key) else { return nil }
        guard let bytes = value as? Data else { throw SyncFailure.invalid }
        return bytes
    }

    private func readDayWorkspace(_ scope: SyncScope?) throws -> (DayBook,[SyncKey:SyncRecord]) {
        let key = scope.map { "dayBook.v1.sync." + $0.identifier } ?? "dayBook.v1"
        // Validate the original key too; do not silently discard a damaged
        // local database on migration or switching identities.
        let legacy = try workspaceData(forKey: key).map { try JSONDecoder().decode(DayBook.self,from:$0) }
        guard legacy?.hasSafeLocalValues ?? true else {throw SyncFailure.invalid}
        if let scope, let bytes = try workspaceData(forKey: dayEnvelopeKey(scope)) {
            guard bytes.count <= DayCloudEnvelope.maxBytes else { throw SyncFailure.invalid }
            let value=try JSONDecoder().decode(DayCloudEnvelope.self,from:bytes)
            guard value.scope==scope.identifier,value.day.hasSafeLocalValues,
                  value.base.allSatisfy({ $0.kind.isDay }) else { throw SyncFailure.invalid }
            return (value.day,try SyncCodec.map(value.base,remote:true))
        }
        return (legacy ?? DayBook(),[:])
    }
    private func installDayWorkspace(_ payload:DayWorkspacePayload,scope:SyncScope?) {
        if let scope,let bytes=payload.envelope {
            defaults.set(bytes,forKey:dayEnvelopeKey(scope))
            defaults.set(payload.legacy,forKey:"dayBook.v1.sync."+scope.identifier)
        } else if scope==nil {defaults.set(payload.legacy,forKey:"dayBook.v1")}
    }
    private func persistDayWorkspace(_ book: DayBook, base: [SyncKey:SyncRecord], scope: SyncScope?) throws {
        let payload=try DayWorkspacePayload(book:book,base:base,scope:scope?.identifier)
        installDayWorkspace(payload,scope:scope)
    }
    private func saveDayWorkspace() throws { try persistDayWorkspace(day,base:syncDayBase,scope:activeSyncScope) }
    private func prepareDayWorkspace(_ desired:[SyncKey:SyncRecord],remote:[SyncKey:SyncRecord],scope:SyncScope) throws -> (book:DayBook,payload:DayWorkspacePayload) {
        let book=try DayCloudCodec.apply(desired,to:day)
        return (book,try DayWorkspacePayload(book:book,base:remote,scope:scope.identifier))
    }
    private func applyDayWorkspace(_ prepared:(book:DayBook,payload:DayWorkspacePayload),remote:[SyncKey:SyncRecord],scope:SyncScope) {
        // All throwing validation/encoding happened before the SQLite write.
        // The envelope holds both the day records and their server revisions.
        installDayWorkspace(prepared.payload,scope:scope)
        syncDayBase=remote
        day=prepared.book
    }
    /// Onboarding may make both a SQLite goal and a calendar/habit plan.
    /// Validate and encode the entire day first, then save the goal, then
    /// publish the prepared day. No goal is created when a bad draft fails.
    func commitWelcomeDay(_ book:DayBook,goal:PersonalGoal?,workspace:UUID)->Bool {
        guard storageReady,!dayError,workspace==proWorkspaceGeneration else{return false}
        let scope=activeSyncScope
        let payload:DayWorkspacePayload
        do {
            if scope != nil {_ = try DayCloudCodec.snapshot(book)}
            payload=try DayWorkspacePayload(book:book,base:syncDayBase,scope:scope?.identifier)
        } catch {return false}
        if let goal,!saveGoal(goal) {return false}
        installDayWorkspace(payload,scope:scope)
        day=book
        return !dayError
    }

    private var syncTimer: Timer?
    private var guestStorageURL: URL? { databaseURL ?? (try? FocusStore.defaultURL()) }

    init(defaults: UserDefaults = .standard, storageURL: URL? = nil, resourceBundle: Bundle = .main,
         accountConfiguration: AccountConfiguration? = .development(ProcessInfo.processInfo.environment),
         supabaseProject: SupabaseProject? = .configured(ProcessInfo.processInfo.environment),
         cloudClient: SupabaseAuthClient? = nil, accountSessionStore: AccountSessionStore? = nil,
         accountAvatarClient: TelegramAvatarClient? = nil, accountSyncClient: AccountSyncClient? = nil,
         proEntitlementClient: ProEntitlementClient? = nil, activityTracker: ActivityTracker? = nil,
         updateController: UpdateController? = nil, allowBrowserHostInstallation: Bool = true) {
        updates = updateController ?? UpdateController(defaults: defaults)
        account = AccountController(configuration: accountConfiguration, project: supabaseProject,
                                    cloudClient: cloudClient, sessionStore: accountSessionStore, avatarClient: accountAvatarClient)
        self.resourceBundle = resourceBundle
        self.syncClient = supabaseProject.map { accountSyncClient ?? AccountSyncClient(project: $0) }
        // Test/preview authentication transport must never hit a real project.
        self.proClient = proEntitlementClient ?? (cloudClient == nil ? supabaseProject.map { ProEntitlementClient(project:$0) } : nil)
        accountBrandImage = resourceBundle.url(forResource: "AppIconLight", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
        self.databaseURL = storageURL
        self.defaults = defaults
        self.navigationOrder = Screen.navigationOrder(defaults.stringArray(forKey: "navigationOrder.v1"))
        self.calendarReminders = CalendarReminderController(defaults: defaults)
        let decoder = JSONDecoder()
        let data = resourceBundle.url(forResource: "day", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        let catalog = data.flatMap { try? decoder.decode(DayCatalog.self, from: $0) }
            .flatMap { $0.items.allSatisfy(DayBook.safeItem) ? $0:nil }
        self.catalog = catalog ?? DayCatalog(labels: [:], items: [])
        let saved = defaults.object(forKey: "dayBook.v1")
        let book = (saved as? Data).flatMap { try? decoder.decode(DayBook.self, from: $0) }
            .flatMap { $0.hasSafeLocalValues ? $0:nil }
        self.day = book ?? DayBook()
        self.dayError = catalog == nil || (saved != nil && book == nil)
        let activityURL = (storageURL ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Focuselle/focuselle.sqlite"))
            .deletingLastPathComponent().appendingPathComponent("activity-summary.json")
        browser = BrowserActivity(defaults: defaults, root: activityURL.deletingLastPathComponent(),
                                  allowHostInstallation: allowBrowserHostInstallation)
        activity = activityTracker ?? ActivityTracker(defaults: defaults, url: activityURL)
        soundEnabled = defaults.object(forKey: "soundEnabled") as? Bool ?? true
        quickCaptureShortcutEnabled = defaults.object(forKey: "quickCaptureShortcutEnabled") as? Bool ?? true
        autoAdvance = defaults.object(forKey: "autoAdvance") as? Bool ?? true
        let savedStyle = defaults.string(forKey: "visualStyle") ?? "focuselle"
        visualStyle = VisualStyle(rawValue: savedStyle == "olive" ? "classic" : savedStyle) ?? .focuselle
        timerFace = TimerFace(rawValue: defaults.string(forKey: "timerFace") ?? "") ?? (savedStyle == "focuselle" ? .scale : .ring)
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "system") ?? .system
        interfaceScalePercent = InterfaceZoomCommand.normalized(defaults.object(forKey: "interfaceScalePercent") as? Int ?? 100)
        systemColorScheme = Theme.systemScheme(for: NSApplication.shared.effectiveAppearance)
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
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshSystemAppearance() }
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
        activity.proProtectionContext = { [weak self] in
            guard let self, let session=self.account.session else { return nil }
            let now = Date()
            let activityFocused = self.day.active.map { $0.start <= now && now < $0.end } ?? false
            return ProProtectionContext(accountID:session.account.id,entitled:self.hasPro,
                 focused:(self.timer.isRunning && self.timer.phase == .focus) || activityFocused,
                 activityCategory:activityFocused ? self.day.active?.item.category : nil)
        }
        activity.proScheduleProvider = { [weak self] now in self?.scheduledProtectionWindows(on:now) ?? [] }
        activity.trackingChanged = { [weak self] value in self?.browser.setActivityEnabled(value) }
        activity.goalAccrual = { [weak self] intervals in
            self?.recordGoalActivity(intervals)
            self?.recordProUsage(intervals)
        }
        activity.goalDataRemoval = { [weak self] id in
            guard let self else { return }
            self.perform {
                try self.store?.deleteGoalActivity(bundleID:id)
                try self.store?.deleteProUsage(bundleID:id)
                self.goalActivity=try self.store?.goalActivity() ?? []
                self.proUsageRevision += 1
            }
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
        // Invalidate synchronously so reconnecting with the same token cannot
        // revive a pre-disconnect grant or accept a late response.
        account.$offline.removeDuplicates().dropFirst().sink { [weak self] offline in
            if offline {
                self?.invalidateProVerification()
            } else {
                Task { @MainActor in
                    guard let self, self.account.session != nil else { return }
                    await self.refreshProEntitlement(force: true)
                }
            }
        }.store(in: &syncObservers)
        loadProfile()
        account.$session.sink { [weak self] _ in Task { @MainActor in
            guard let self else { return }
            self.loadProfile()
            self.reconcileAccountSync()
            await self.refreshProEntitlement(force:true)
        } }.store(in: &syncObservers)
        account.$busy.sink { [weak self] _ in Task { @MainActor in self?.reconcileAccountSync() } }.store(in: &syncObservers)
        let syncPoll = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else {return}
                self.calendarReminders.refresh()
                self.syncAccountNow()
                await self.refreshProEntitlement()
            }
        }
        syncTimer = syncPoll
        RunLoop.main.add(syncPoll, forMode: .common)
        refreshCalendarReminders()
    }

    var locale: Locale { Locale(identifier: language) }
    var digits:String {timer.displayDigits}
    var intervalSubject:String {
        FocusTimer.subject(phase:timer.phase,task:currentTaskTitle,goal:currentGoalTitle,
                           free:text("workspaceFreeFocus"),breakTitle:text(phaseTitle))
    }
    var menuIntervalCaption:String {
        let status=text(timer.remaining==0 ? "completed":hasOpenInterval ? intervalStatus:phaseTitle)
        guard timer.phase == .focus,currentTaskTitle != nil || currentGoalTitle != nil else{return status}
        return status+" · "+intervalSubject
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
        if key == "reviewed" { return language == "ru" ? "Отмечено" : "Reviewed" }
        if key == "dayMissed" { return language == "ru" ? "Не отмечено" : "Unmarked" }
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
    var periodTasks: [FocusTask] {
        let keys = reportRange.dayKeys
        return tasks.filter { keys.contains($0.plannedDay) }
    }
    var periodSessions: [FocusSession] {
        let keys = reportRange.dayKeys
        return sessions.filter { !$0.isManualGoalTime && keys.contains($0.localDay) }
    }
    func reportInsights(in range: ReportRange) -> FocusInsights {
        FocusInsights(sessions: sessions.filter { !$0.isManualGoalTime }, endingAt: range.end,
                      count: range.count, calendar: range.calendar)
    }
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

    /// All timer transports, including the native menu command, share the
    /// same eligibility. A running/paused session can still be controlled
    /// during account UI, but a new session cannot bypass onboarding or an activity.
    var canToggleTimer:Bool {
        storageReady && (hasOpenInterval || (day.active==nil && canNavigateWorkspace)) &&
            (timer.remaining>0 || (autoAdvance && hasOpenInterval))
    }

    func toggleTimer() {
        guard canToggleTimer else { return }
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
        // Expiration must also update idle windows between network polls.
        if proEntitlement?.status == .active && !proVerified {
            proEntitlement = nil
            proVerificationFailed = true
            proSheet = nil
            activity.refreshProProtection()
        }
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
        nativeTransitionPlayer?.stop(); nativeTransitionPlayer = nil
        let nativeURL = URL(fileURLWithPath: "/System/Library/Sounds").appendingPathComponent(phase.systemTransitionCueName + ".aiff")
        // The only cues are macOS Glass; if unavailable, fail quietly rather
        // than reviving the old bundled sound or an unexpected loud alert.
        guard let player = try? AVAudioPlayer(contentsOf: nativeURL) else { return }
        player.enableRate = true
        player.rate = phase.systemTransitionCueRate
        player.volume = phase.systemTransitionCueVolume
        nativeTransitionPlayer = player
        if !player.play() { nativeTransitionPlayer = nil }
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

    /// Persist the complete candidate before publishing any activity change.
    /// A failed preflight must not replace the only valid in-memory workspace.
    /// Unlike a corrupted workspace on launch, this failure can be retried.
    private func commitActivityChange(_ next:DayBook,checkSyncRecords:Bool) -> Bool {
        guard !dayError,next.hasSafeLocalValues else{return false}
        do {
            if checkSyncRecords,activeSyncScope != nil { _ = try DayCloudCodec.snapshot(next) }
            try persistDayWorkspace(next,base:syncDayBase,scope:activeSyncScope)
        } catch {
            activityLaunchNotice = .init(key:"failed")
            return false
        }
        day=next
        return !dayError
    }

    /// A calendar sheet/drag belongs to the account workspace in which it
    /// opened. Validate current data and persist before changing visible state.
    @discardableResult
    func commitCalendarEdit(_ next:DayBook,workspace:UUID)->Bool {
        guard workspace==proWorkspaceGeneration else{return false}
        return commitActivityChange(next,checkSyncRecords:true)
    }

    @discardableResult
    func saveCalendarPlan(_ proposed:ActivityPlan,replacing expected:ActivityPlan?=nil,
                          dayLimit:Int?=nil,workspace:UUID,now:Date = .now)->Bool {
        guard workspace==proWorkspaceGeneration,!dayError,
              let next=day.editingFuturePlan(proposed,replacing:expected,dayLimit:dayLimit,now:now) else{return false}
        return commitCalendarEdit(next,workspace:workspace)
    }

    @discardableResult
    func removeCalendarPlan(_ expected:ActivityPlan,workspace:UUID)->Bool {
        guard workspace==proWorkspaceGeneration,!dayError,
              let next=day.removingPlan(expected) else{return false}
        return commitCalendarEdit(next,workspace:workspace)
    }

    @discardableResult
    func beginActivity(_ item:Pastime,now:Date,goalID:String?,planID:String?,alignToMinute:Bool)->Bool {
        guard !dayError,!hasOpenInterval,day.active==nil else{return false}
        var next=day
        guard next.beginTodayChoice(item,now:now,goalID:goalID,planID:planID,alignToMinute:alignToMinute) else{return false}
        // Active interval is local until completed; the queue is also local.
        return commitActivityChange(next,checkSyncRecords:false)
    }

    @discardableResult
    func finishActivity(expectedID: String) -> Bool {
        guard !dayError, let entry = day.active,
              let finished = day.finishing(expectedID: expectedID, now: .now),
              commitActivityChange(finished,checkSyncRecords:true) else{return false}
        lastActivityResult=finished.history.last
        if entry.goalID != nil { refreshGoalPlanAfterActivity(on: entry.start) }
        return true
    }

    /// The confirmation is linked to the active ID; a newly started different
    /// activity must never be discarded by an old dialog.
    @discardableResult
    func discardActivity(expectedID:String)->Bool {
        guard !dayError,day.active?.id==expectedID else{return false}
        var next=day;next.active=nil
        return commitActivityChange(next,checkSyncRecords:false)
    }

    @discardableResult
    func recordPlannedActivity(_ plan: ActivityPlan, minutes: Int, now: Date = .now) -> Bool {
        guard !dayError,day.activityPlans?.contains(plan)==true else{return false}
        let goalID = day.goalAssignments?[plan.item.id]
        var next=day
        guard next.recordPlan(plan.id, minutes: minutes, goalID: goalID, now: now),
              commitActivityChange(next,checkSyncRecords:true) else { return false }
        lastActivityResult=next.history.last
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
        var next=day; next.history.append(entry)
        guard commitActivityChange(next,checkSyncRecords:true) else{return false}
        lastActivityResult=entry
        if goalID != nil { refreshGoalPlanAfterActivity(on: now) }
        return true
    }

    @discardableResult
    func reviewActivities(_ changes: [ReviewChange], workspace: UUID, now: Date = .now) -> Bool {
        guard workspace == proWorkspaceGeneration, storageReady, !dayError, pendingSyncConflict == nil,
              let next = day.reviewing(changes, now: now),
              let first = changes.first, let date = LocalDay.date(first.plan.day) else { return false }
        do {
            if activeSyncScope != nil { _ = try DayCloudCodec.snapshot(next) }
            try persistDayWorkspace(next, base: syncDayBase, scope: activeSyncScope)
        } catch { return false }
        day = next
        if let planID = lastActivityResult?.planID, changes.contains(where: { $0.plan.id == planID }) {
            lastActivityResult = nil
        }
        refreshGoalPlanAfterActivity(on: date)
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

    func pauseAndSave() {
        guard controller != nil else { return }
        perform { try controller?.pause(now: ProcessInfo.processInfo.systemUptime, date: Date()); try refreshDailyGoalPlans() }
    }

    private func openStorage() {
        perform {
            let guest = try databaseURL ?? FocusStore.defaultURL()
            let opened = try FocusStore(url: activeSyncScope?.databaseURL(near: guest) ?? guest)
            if let scope = activeSyncScope { try opened.prepareAccountSync(scope) }
            try opened.pruneGoalActivity(now: Date())
            let restored = try SessionController(store: opened)
            if controller == nil && storageError != nil {
                let recovered = try? readDayWorkspace(activeSyncScope)
                dayError = catalog.items.isEmpty || recovered == nil
                syncDayBase = recovered?.1 ?? [:]
                day = recovered?.0 ?? DayBook()
                profileVisitDays = try activeSyncScope.map { try opened.syncVisits($0) } ?? Set(defaults.stringArray(forKey: "profileVisitDays.v1") ?? [])
            }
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
        queueAccountSync()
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

    // MARK: - Explicit private account sync

    private func syncEnabledKey(_ scope: SyncScope) -> String { "accountSync.enabled." + scope.identifier }

    /// This is deliberately not called by login. The UI must ask whether to copy
    /// local productivity records or start with an independent account workspace.
    @discardableResult
    func enableAccountSync(importExisting: Bool) -> Bool {
        guard storageReady, !hasOpenInterval, day.active == nil, !account.busy, !account.offline,
              let session = account.session, let project = account.project,
              let scope = SyncScope(project: project, session: session), let guestURL = guestStorageURL,
              let localStore = store, syncClient != nil else { return false }
        if activeSyncScope == scope { syncProfile(); queueAccountSync(); return true }
        guard activeSyncScope == nil else { return false }
        do {
            // Reject a corrupted account-local DayBook before even copying
            // guest records into its cache (which remains untouched).
            let (accountDay, dayBase) = try readDayWorkspace(scope)
            let importedDay = importExisting ? try DayCloudCodec.union(day, accountDay) : accountDay
            let target = try FocusStore(url: scope.databaseURL(near: guestURL))
            try target.prepareAccountSync(scope)
            if importExisting {
                let guestRecords = try localStore.syncSnapshot(visits: profileVisitDays)
                var targetRecords = try target.syncSnapshot(visits: target.syncVisits(scope))
                // Copy, never delete/move, and never overwrite a previously owned
                // record if the two local copies differ.
                for (id, value) in guestRecords {
                    if let present = targetRecords[id], present.payload != value.payload { throw SyncFailure.invalid }
                    targetRecords[id] = value
                }
                try target.applyAccountSync(targetRecords, remote: target.syncBase(scope), scope: scope)
            }
            if importExisting { try persistDayWorkspace(importedDay,base:dayBase,scope:scope) }
            try switchAccountStorage(scope: scope, opened: target)
            defaults.set(true, forKey: syncEnabledKey(scope))
            accountSyncEnabled = true; accountSyncStatus = .idle
            recordProfileVisit(); syncProfile(); queueAccountSync()
            return true
        } catch { accountSyncStatus = .localFailure; return false }
    }

    /// Stop sync and return to the original guest workspace, without deleting
    /// either the account cache or the guest data on disk.
    func disableAccountSync() {
        guard let scope = activeSyncScope else { return }
        defaults.set(false, forKey: syncEnabledKey(scope))
        leaveAccountStorage()
    }
    func syncAccountNow() {
        guard accountSyncEnabled, activeSyncScope != nil else { return }
        if account.offline && !account.busy {
            Task { [weak self] in
                guard let self else { return }
                await self.account.restoreOrRefresh()
                self.syncProfile()
                self.queueAccountSync(delay: .zero)
            }
        } else {
            // Profile must not wait for an idle/compatible productivity sync.
            // That RPC may remain pending while a new calendar schema is absent.
            syncProfile()
            queueAccountSync(delay: .zero)
        }
    }

    private func reconcileAccountSync() {
        // Never allow an account workspace to survive sign-out or identity change,
        // even while the remote logout request is still in flight.
        guard let session = account.session, let project = account.project,
              let scope = SyncScope(project: project, session: session) else {
            if activeSyncScope != nil { leaveAccountStorage() }
            return
        }
        if let active = activeSyncScope, active != scope { leaveAccountStorage() }
        guard !account.busy, defaults.bool(forKey: syncEnabledKey(scope)) else { return }
        if activeSyncScope == nil {
            // A Keychain-restored session with prior explicit enable may reopen
            // its own offline cache. A new account is never enabled implicitly.
            do {
                guard let guest = guestStorageURL else { throw SyncFailure.invalid }
                let opened = try FocusStore(url: scope.databaseURL(near: guest))
                try opened.prepareAccountSync(scope)
                try switchAccountStorage(scope: scope, opened: opened)
                accountSyncEnabled = true; accountSyncStatus = .idle
                recordProfileVisit()
            } catch { accountSyncStatus = .localFailure; return }
        }
        if account.offline { accountSyncStatus = .offline }
        else { syncProfile(); queueAccountSync() }
    }

    private func switchAccountStorage(scope: SyncScope?, opened: FocusStore) throws {
        // Prepare the next scope before touching the current one. Pause and save
        // the previous timer so logout never moves it across identities.
        let nextController = try SessionController(store: opened)
        let (nextDay, nextDayBase) = try readDayWorkspace(scope)
        let nextVisits = try scope.map { try opened.syncVisits($0) } ?? Set(defaults.stringArray(forKey: "profileVisitDays.v1") ?? [])
        let nextTasks = try opened.tasks(), nextGoals = try opened.goals(), nextSessions = try opened.sessions()
        let nextPresets = try opened.presets(), nextActivity = try opened.goalActivity(), nextPlans = try opened.dailyGoalPlans()
        activity.settleGoalRules()
        if let controller { try controller.pause(now: ProcessInfo.processInfo.systemUptime, date: Date()) }
        cancelAccountExchange()
        activeSyncScope = scope
        syncDayBase = nextDayBase
        accountSyncEnabled = scope != nil; accountSyncLastSync = nil; accountSyncConflictCount = 0
        store = opened; controller = nextController
        // day.didSet writes to the new scoped key only.
        dayError = catalog.items.isEmpty; day = nextDay
        profileVisitDays = nextVisits; lastFinishedFocus = nil
        // All potentially throwing reads and the old-scope checkpoint succeeded
        // above. Publish the new scope without a partially applied reload.
        tasks = nextTasks; goals = nextGoals; sessions = nextSessions; presets = nextPresets
        goalActivity = nextActivity; dailyGoalPlans = nextPlans
        lastPlanUpdate = .distantPast
        sync(); storageError = nil
        // Today's aggregate is derived from these newly loaded records. Failure
        // to persist that derivative should not undo or mix two valid scopes.
        do { try refreshDailyGoalPlans() } catch { storageError = error.localizedDescription }
    }
    private func leaveAccountStorage() {
        cancelAccountExchange()
        do {
            guard let guest = guestStorageURL else { throw SyncFailure.invalid }
            try switchAccountStorage(scope: nil, opened: FocusStore(url: guest))
            accountSyncStatus = .disabled
        } catch {
            // Fail closed after sign-out instead of leaving private account data
            // visible. The account cache and guest file remain untouched on disk.
            activeSyncScope = nil; syncDayBase = [:]; accountSyncEnabled = false; accountSyncStatus = .localFailure
            store = nil; controller = nil; dayError = true; day = DayBook()
            goals = []; tasks = []; sessions = []; presets = []; goalActivity = []; dailyGoalPlans = []; profileVisitDays = []
            currentTaskID = nil; currentTaskTitle = nil; currentGoalID = nil; currentGoalTitle = nil
            timer = FocusTimer(); lastFinishedFocus = nil; accountSyncLastSync = nil; accountSyncConflictCount = 0
            storageError = error.localizedDescription
        }
    }
    private func cancelAccountExchange() {
        syncGeneration += 1; syncTask?.cancel(); syncTask = nil; syncDirty = false; pendingSyncConflict = nil
    }
    private func queueAccountSync(delay: Duration = .milliseconds(500)) {
        guard let scope = activeSyncScope, accountSyncEnabled,
              scope.accountID == account.session?.account.id.lowercased(), !account.offline,
              !account.busy, !dayError, !hasOpenInterval, day.active == nil, pendingSyncConflict == nil, syncClient != nil else { return }
        syncDirty = true
        guard syncTask == nil else { return }
        // Debounced edits are pending, not already synchronized.
        accountSyncStatus = .syncing
        let generation = syncGeneration
        syncTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.syncGeneration == generation else { return }
            self.syncDirty = false
            await self.exchangeAccountRecords(scope: scope, generation: generation)
            guard self.syncGeneration == generation else { return }
            self.syncTask = nil
            if self.syncDirty && self.accountSyncStatus == .syncing { self.queueAccountSync() }
        }
    }
    private func exchangeAccountRecords(scope: SyncScope, generation: Int) async {
        guard activeSyncScope == scope, let store, let client = syncClient, let session = account.session,
              scope.accountID == session.account.id.lowercased(), !account.offline, !hasOpenInterval, day.active == nil else {
            if activeSyncScope == scope && syncGeneration == generation { accountSyncStatus = account.offline ? .offline : .idle }
            return
        }
        accountSyncStatus = .syncing
        let sent: [SyncKey: SyncRecord]
        let base: [SyncKey: SyncRecord]
        let daySent: [SyncKey:SyncRecord], dayBase: [SyncKey:SyncRecord]
        do {
            sent = try store.syncSnapshot(visits: store.syncVisits(scope)); base = try store.syncBase(scope)
            daySent = try DayCloudCodec.snapshot(day); dayBase = syncDayBase
        }
        catch { accountSyncStatus = .localFailure; return }
        do {
            let (response, version) = try await client.exchangeWorkspace(focus:SyncMerge.changes(local:sent,base:base),day:SyncMerge.changes(local:daySent,base:dayBase),session:session)
            guard !Task.isCancelled, syncGeneration == generation, activeSyncScope == scope,
                  account.session?.account.id.lowercased() == scope.accountID else { return }
            // The server may have committed; if a timer/activity started while
            // awaiting it, leave the base/local rows intact. A later idempotent
            // retry sees the same payload and safely advances the checkpoint.
            guard !hasOpenInterval, day.active == nil else { accountSyncStatus = .idle; return }
            let remote = try SyncCodec.map(response.focus.records, remote: true)
            var dayRemote = try SyncCodec.map(response.day.records, remote:true)
            guard dayRemote.keys.allSatisfy(version.supports) else { throw SyncFailure.invalid }
            // Older RPCs cannot acknowledge newer kinds. Preserve both the last
            // revision and edits made offline until a capable server responds.
            for (key, row) in dayBase where !version.supports(key) { dayRemote[key] = row }
            // Refuse a truncated/rolled-back snapshot; every previously observed
            // tombstone is durable and revisions must never move backward.
            for (key, previous) in base {
                guard let next = remote[key], next.revision >= previous.revision,
                      next.revision != previous.revision || SyncCodec.same(next.payload, previous.payload) else { throw SyncFailure.invalid }
            }
            for (key, previous) in dayBase {
                guard let next=dayRemote[key], next.revision>=previous.revision,
                      next.revision != previous.revision || SyncCodec.same(next.payload,previous.payload) else { throw SyncFailure.invalid }
            }
            accountCalendarSyncAvailable = version.supports(SyncKey(kind: .plan, id: ""))
            let current = try store.syncSnapshot(visits: store.syncVisits(scope))
            let dayCurrent=try DayCloudCodec.snapshot(day)
            var dayDesired=SyncMerge.merge(sent:daySent,current:dayCurrent,latest:dayRemote)
            for key in Set(dayRemote.keys).union(dayCurrent.keys) where !version.supports(key) {
                dayDesired[key] = dayCurrent[key]
            }
            let desired = SyncMerge.merge(sent: sent, current: current, latest: remote)
            let dependency = try SyncMerge.dependencyConflicts(base: base, current: current, desired: desired)
            let conflicts = Set(response.focus.conflicts).union(SyncMerge.concurrentConflicts(sent: sent, current: current, latest: remote)).union(dependency)
            let dayConflicts = Set(response.day.conflicts).union(SyncMerge.concurrentConflicts(sent:daySent,current:dayCurrent,latest:dayRemote).filter(version.supports))
            if !conflicts.isEmpty || !dayConflicts.isEmpty {
                pendingSyncConflict = (remote, conflicts,dayRemote,dayConflicts); accountSyncConflictCount = conflicts.count+dayConflicts.count
                accountSyncStatus = .conflict; return
            }
            let prepared=try prepareDayWorkspace(dayDesired,remote:dayRemote,scope:scope)
            try store.applyAccountSync(desired, remote: remote, scope: scope)
            applyDayWorkspace(prepared,remote:dayRemote,scope:scope)
            profileVisitDays = try store.syncVisits(scope)
            try reload(); sync()
            // Only another exchange when edits were made while we awaited the
            // server or FK normalization produced new local edits.
            let pendingDay = try SyncMerge.changes(local: DayCloudCodec.snapshot(day), base: dayRemote)
            syncDirty = try (!SyncMerge.changes(local: store.syncSnapshot(visits: profileVisitDays), base: remote).isEmpty ||
                pendingDay.contains { version.supports($0.key) })
            if syncDirty {
                accountSyncStatus = .syncing
            } else if !pendingDay.isEmpty {
                // Older servers cannot acknowledge these changes. Retry on
                // the next scheduled exchange, without a tight retry loop.
                accountSyncStatus = .idle
            } else {
                accountSyncLastSync = .now
                accountSyncStatus = .synced
                syncProfile()
            }
        } catch is CancellationError { return }
        catch {
            guard syncGeneration == generation, activeSyncScope == scope else { return }
            accountSyncStatus = account.offline || error is URLError ? .offline : .unavailable
        }
    }

    /// Explicit conflict choice. Unrelated unsent local edits are preserved; the
    /// remote revision base is rebased only after the user picks a side.
    @discardableResult
    func resolveAccountSyncConflict(keepingLocal: Bool) -> Bool {
        guard let scope = activeSyncScope, let store, let conflict = pendingSyncConflict,
              scope.accountID == account.session?.account.id.lowercased(), !hasOpenInterval, day.active == nil else { return false }
        do {
            let local = try store.syncSnapshot(visits: store.syncVisits(scope)), base = try store.syncBase(scope)
            var desired = local
            for key in Set(local.keys).union(base.keys).union(conflict.remote.keys) {
                let edited = !SyncCodec.same(local[key]?.payload, base[key]?.payload)
                if conflict.keys.contains(key) ? keepingLocal : edited { continue }
                if let row = conflict.remote[key], row.payload != nil { desired[key] = row }
                else { desired.removeValue(forKey: key) }
            }
            let dayLocal=try DayCloudCodec.snapshot(day)
            let related = try DayCloudCodec.completionKeys(for: conflict.dayKeys, local: dayLocal, remote: conflict.dayRemote)
            var dayDesired=dayLocal
            for key in Set(dayLocal.keys).union(syncDayBase.keys).union(conflict.dayRemote.keys) {
                let edited = !SyncCodec.same(dayLocal[key]?.payload,syncDayBase[key]?.payload)
                if related.contains(key) ? keepingLocal : edited { continue }
                if let row=conflict.dayRemote[key], row.payload != nil { dayDesired[key]=row } else { dayDesired.removeValue(forKey:key) }
            }
            let prepared=try prepareDayWorkspace(dayDesired,remote:conflict.dayRemote,scope:scope)
            try store.applyAccountSync(desired, remote: conflict.remote, scope: scope)
            applyDayWorkspace(prepared,remote:conflict.dayRemote,scope:scope)
            pendingSyncConflict = nil; accountSyncConflictCount = 0; accountSyncStatus = .idle
            profileVisitDays = try store.syncVisits(scope); try reload(); sync(); queueAccountSync(delay: .zero)
            return true
        } catch { accountSyncStatus = .localFailure; return false }
    }

    private func sync() {
        guard let controller else { return }
        // The ticker refreshes at 4 Hz. Publishing eight unchanged fields
        // used to invalidate every observer even when only remaining time moved.
        // Keep the precise timer (including pause/resume and deadline) intact.
        if timer != controller.timer { timer = controller.timer }
        // Refresh on pause/resume and phase changes, including expiration
        // between polls. Unchanged contexts do not sample the foreground app.
        activity.refreshProProtection()
        let active=controller.active
        if workMinutes != active.workMinutes { workMinutes = active.workMinutes }
        if restMinutes != active.restMinutes { restMinutes = active.restMinutes }
        if restoredSession != controller.wasRestored { restoredSession = controller.wasRestored }
        if currentTaskID != active.taskID { currentTaskID = active.taskID }
        if currentGoalID != active.goalID { currentGoalID = active.goalID }
        let goalTitle=goals.first { $0.id == active.goalID }?.title ?? active.goalTitle
        let taskTitle=tasks.first { $0.id == active.taskID }?.title ?? active.taskTitle
        if currentGoalTitle != goalTitle { currentGoalTitle = goalTitle }
        if currentTaskTitle != taskTitle { currentTaskTitle = taskTitle }
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
            if storageError != nil { storageError = nil }
        } catch {
            controller?.freezeAfterFailure(now: ProcessInfo.processInfo.systemUptime)
            storageError = error.localizedDescription
        }
        sync()
    }
}
