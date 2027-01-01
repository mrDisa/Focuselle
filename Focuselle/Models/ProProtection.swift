import Foundation

/// Optional overlays for a signed-in Pro account. Existing Free restrictions remain independent.
enum ProProtectionMode: String, Codable, CaseIterable, Identifiable {
    case work, study, rest
    var id: String { rawValue }
    func title(russian:Bool)->String {
        switch self {case .work:return russian ? "Работа":"Work";case .study:return russian ? "Учёба":"Study";case .rest:return russian ? "Отдых":"Rest"}
    }
    static func automatic(for category: String?) -> Self? {
        switch category {
        case "work": return .work
        case "learn", "study": return .study
        case "rest", "move", "fun", "social": return .rest
        default: return nil
        }
    }
}

/// One calendar block, using local civil time resolved to actual dates.
struct ProScheduledProtectionWindow: Hashable {
    let planID: String
    let title: String
    let category: String
    let start: Date
    let end: Date
    func contains(_ now: Date) -> Bool { start <= now && now < end }
    static func ==(lhs:Self,rhs:Self)->Bool {
        lhs.planID==rhs.planID && lhs.category==rhs.category && lhs.start==rhs.start && lhs.end==rhs.end
    }
    func hash(into hasher:inout Hasher) {
        hasher.combine(planID);hasher.combine(category);hasher.combine(start);hasher.combine(end)
    }
}

/// The caller supplies live verified entitlement, actual focus, and current calendar blocks.
struct ProProtectionContext: Equatable {
    let accountID: String
    let entitled: Bool
    let focused: Bool
    var activityCategory: String? = nil
    var scheduled: [ProScheduledProtectionWindow] = []

    var canonicalID: String? { Self.canonical(accountID) }
    static func canonical(_ id: String) -> String? { UUID(uuidString: id)?.uuidString.lowercased() }
}

enum ProProtectionActivation:String,CaseIterable,Identifiable {
    case off, calendar, timer, both
    var id:String {rawValue}
    func title(russian:Bool)->String {
        switch self {
        case .off:return russian ? "Выключено":"Off"
        case .calendar:return russian ? "По календарю":"Calendar"
        case .timer:return russian ? "По таймеру":"Timer"
        case .both:return russian ? "Календарь и таймер":"Calendar and timer"
        }
    }
}

struct ProtectionPanelRoute:Equatable {
    let workspace:UUID
    var day:String
    var planID:String? = nil
    var category:String? = nil
}

struct ProProtectionProfile: Codable, Equatable {
    var enabled = false
    var applications: Set<String> = []
    var websites: Set<String> = []
    // Missing in v1 profiles. Never upgrade a user's protection implicitly.
    var strict: Bool? = nil
    // Opt-in only. Older saved profiles continue to behave exactly as before.
    var calendarEnabled: Bool? = nil
    // Older enabled profiles always applied to the timer. Preserve that as
    // the default, while new users may choose calendar-only protection.
    var timerEnabled: Bool? = nil
    var isStrict: Bool { strict == true }
    var runsOnCalendar: Bool { enabled && calendarEnabled == true }
    var runsOnTimer: Bool { enabled && timerEnabled != false }
    var activation:ProProtectionActivation {
        if runsOnCalendar && runsOnTimer{return .both}
        if runsOnCalendar{return .calendar}
        if runsOnTimer{return .timer}
        return .off
    }
    mutating func setActivation(_ value:ProProtectionActivation) {
        enabled=value != .off
        calendarEnabled=value == .calendar || value == .both
        timerEnabled=value == .timer || value == .both
    }
}

/// Device-specific choices are scoped by authenticated account UUID, never synced or shared.
/// There is no default blocking or automatic tracking consent.
struct ProProtectionSettings: Codable, Equatable {
    let accountID: String
    var timerMode: ProProtectionMode = .work
    var work = ProProtectionProfile()
    var study = ProProtectionProfile()
    var rest = ProProtectionProfile()
    // Nil migrates to the existing category associations. An empty map means
    // the user explicitly removed all calendar assignments.
    var calendarCategoryModes: [String:ProProtectionMode]? = nil
    static let defaultCalendarModes: [String:ProProtectionMode] = [
        "work":.work, "learn":.study, "study":.study, "rest":.rest,
        "move":.rest, "fun":.rest, "social":.rest
    ]
    var calendarModes: [String:ProProtectionMode] { calendarCategoryModes ?? Self.defaultCalendarModes }
    func calendarMode(for category:String) -> ProProtectionMode? { calendarModes[category] }
    mutating func assignCalendarCategory(_ category:String, to mode:ProProtectionMode?) {
        var modes=calendarModes
        modes[category]=mode
        calendarCategoryModes=modes
    }
    func calendarProtectionMode(for category:String) -> ProProtectionMode? {
        guard let mode=calendarMode(for:category), self[mode].runsOnCalendar else{return nil}
        return mode
    }

    // Presentation only. A matching rule alone does not establish live enforcement.
    enum ScheduleState: Equatable {
        case ended, unassigned, calendarOff, empty, trackingOff, unavailable, scheduled, active, paused, configured
    }

    func scheduleState(_ event: ProScheduledProtectionWindow, at now: Date, excluded: Set<String>,
                       tracking: Bool, unavailable: Bool, live: Bool, paused: Bool) -> ScheduleState {
        guard event.end > now else { return .ended }
        guard let mode = calendarMode(for: event.category) else { return .unassigned }
        let profile = self[mode]
        guard profile.runsOnCalendar else { return .calendarOff }
        guard !profile.applications.subtracting(excluded).isEmpty || !profile.websites.isEmpty else { return .empty }
        guard tracking else { return .trackingOff }
        guard !unavailable else { return .unavailable }
        guard event.contains(now) else { return .scheduled }
        if paused { return .paused }
        return live ? .active : .configured
    }

    init(accountID: String) { self.accountID = accountID }

    subscript(mode: ProProtectionMode) -> ProProtectionProfile {
        get {
            switch mode {
            case .work: return work
            case .study: return study
            case .rest: return rest
            }
        }
        set {
            switch mode {
            case .work: work = newValue
            case .study: study = newValue
            case .rest: rest = newValue
            }
        }
    }

    func scheduledWindows(for context:ProProtectionContext) -> [ProScheduledProtectionWindow] {
        guard context.entitled,context.canonicalID==accountID else{return []}
        return context.scheduled.filter { calendarProtectionMode(for:$0.category) != nil }
            .sorted{($0.start,$0.end,$0.planID)<($1.start,$1.end,$1.planID)}
    }
    func timerActiveMode(for context:ProProtectionContext) -> ProProtectionMode? {
        guard context.entitled, context.focused, context.canonicalID == accountID else { return nil }
        return ProProtectionMode.automatic(for: context.activityCategory) ?? timerMode
    }
    // Calendar protection takes precedence for the displayed status. Enforcement
    // below combines calendar modes and the running timer, without changing either.
    func activeMode(for context: ProProtectionContext) -> ProProtectionMode? {
        if let window=scheduledWindows(for:context).first { return calendarProtectionMode(for:window.category) }
        return timerActiveMode(for:context)
    }

    static func defaultsKey(forAccount id: String) -> String? {
        ProProtectionContext.canonical(id).map { "focuselle.proProtection.v1." + $0 }
    }

    static func load(accountID: String, defaults: UserDefaults, protected: Set<String>) -> Self? {
        guard let canonical = ProProtectionContext.canonical(accountID), let key = defaultsKey(forAccount: canonical) else { return nil }
        guard let data = defaults.data(forKey: key), data.count <= 96_000,
              let result = try? JSONDecoder().decode(Self.self, from: data), result.accountID == canonical else {
            return Self(accountID: canonical)
        }
        return result.sanitized(protected: protected)
    }

    func sanitized(protected: Set<String>) -> Self {
        var result = self
        let lower = Set(protected.map { $0.lowercased() })
        for mode in ProProtectionMode.allCases {
            var profile = self[mode]
            profile.applications = Set(profile.applications.sorted().compactMap(ProProtectionPolicy.bundleIdentifier)
                .filter { !lower.contains($0.lowercased()) }.prefix(50))
            profile.websites = Set(profile.websites.sorted().compactMap(ProProtectionPolicy.websiteHost).prefix(50))
            result[mode] = profile
        }
        if let modes=calendarCategoryModes {
            result.calendarCategoryModes=Dictionary(uniqueKeysWithValues:modes.keys.sorted().filter {
                !$0.isEmpty && $0.utf8.count<=64
            }.prefix(100).compactMap{key in modes[key].map{(key,$0)}})
        }
        return result
    }
}

struct ProProtectionMatch: Equatable {
    enum Rule: Equatable { case application, website(String) }
    var mode: ProProtectionMode
    var rule: Rule
    var scheduledUntil: Date? = nil
}

/// Deterministic, local policy. It neither records activity nor touches Free limits.
enum ProProtectionPolicy {
    static let supportedBrowserIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser"
    ]

    static func bundleIdentifier(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 255, value.contains("."),
              value.range(of: "^[A-Za-z0-9_-]+(?:\\.[A-Za-z0-9_-]+)+$", options: .regularExpression) != nil else { return nil }
        return value
    }

    /// Accept DNS host names only. No path, credentials, wildcard, scheme, IP, or port.
    static func websiteHost(_ input: String) -> String? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard host.utf8.count <= 253, host.contains("."),
              host.range(of: "^[0-9.]+$", options: .regularExpression) == nil else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ $0.range(of: "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil }) else { return nil }
        return host
    }

    /// A verified browser snapshot is supplied by ActivityTracker; refuse stale, other-app,
    /// unsupported-browser and self-reported strings that are not canonical host names.
    static func match(context: ProProtectionContext?, settings: ProProtectionSettings?, tracked: Bool,
                      bundleID: String, sample: ActivitySample?, now: Date,
                      protected: Set<String>, excluded: Set<String>) -> ProProtectionMatch? {
        guard tracked, let context, let settings, context.entitled,context.canonicalID==settings.accountID,
              !protected.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }),
              !excluded.contains(bundleID) else { return nil }
        let domain: String? = {
            guard supportedBrowserIDs.contains(bundleID),let sample,sample.bundleID==bundleID,
                  ["active","idle"].contains(sample.status),now.timeIntervalSince(sample.date)>=(-1),
                  now.timeIntervalSince(sample.date)<10,let expiry=sample.domainExpires,now<expiry,
                  let domain=sample.domain,websiteHost(domain)==domain else{return nil}
            return domain
        }()
        func rule(_ mode:ProProtectionMode)->ProProtectionMatch.Rule? {
            let profile=settings[mode]
            guard profile.enabled else{return nil}
            if profile.applications.contains(bundleID){return .application}
            if let domain,profile.websites.contains(where:{domain==$0 || domain.hasSuffix("."+$0)}){return .website(domain)}
            return nil
        }
        // Overlapping imported events are conservative: take the union of
        // their restrictions. A scheduled match is always strict, and its
        // latest matching end explains when this calendar rule expires.
        var scheduled:ProProtectionMatch?
        for window in settings.scheduledWindows(for:context) where window.contains(now) {
            guard let mode=settings.calendarProtectionMode(for:window.category),let matched=rule(mode) else{continue}
            if scheduled==nil || window.end>(scheduled?.scheduledUntil ?? .distantPast) {
                scheduled = .init(mode:mode,rule:matched,scheduledUntil:window.end)
            }
        }
        if let scheduled {return scheduled}
        guard let mode=settings.timerActiveMode(for:context),settings[mode].runsOnTimer,let matched=rule(mode) else{return nil}
        return .init(mode:mode,rule:matched)
    }

    /// Strict protection is independent of Free. A Free pause or exception stays
    /// intact and resumes its normal effect as soon as the focus match ends.
    static func decision(base: AppRestrictionState, match: ProProtectionMatch?, now: Date,
                         pausedUntil: Date?, proExceptionUntil: Date?, strict: Bool = false) -> AppRestrictionState {
        if let end=match?.scheduledUntil,now<end {return .init(reason:.proProfile,until:end)}
        if strict, match != nil { return .init(reason: .proProfile) }
        guard base.reason == .available, match != nil else { return base }
        if let until = pausedUntil, now < until { return .init(reason: .paused, until: until) }
        if let until = proExceptionUntil, now < until { return .init(reason: .temporaryException, until: until) }
        return .init(reason: .proProfile)
    }
}
