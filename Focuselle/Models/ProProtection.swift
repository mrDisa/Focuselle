import Foundation

/// Optional overlays for a signed-in Pro account. Existing Free restrictions remain independent.
enum ProProtectionMode: String, Codable, CaseIterable, Identifiable {
    case work, study, rest
    var id: String { rawValue }

    static func automatic(for category: String?) -> Self? {
        switch category {
        case "work": return .work
        case "learn", "study": return .study
        case "rest", "move", "fun", "social": return .rest
        default: return nil
        }
    }
}

/// The caller supplies live, verified entitlement and actual focus activity, not mere screen state.
struct ProProtectionContext: Equatable {
    let accountID: String
    let entitled: Bool
    let focused: Bool
    var activityCategory: String? = nil

    var canonicalID: String? { Self.canonical(accountID) }
    static func canonical(_ id: String) -> String? { UUID(uuidString: id)?.uuidString.lowercased() }
}

struct ProProtectionProfile: Codable, Equatable {
    var enabled = false
    var applications: Set<String> = []
    var websites: Set<String> = []
    // Missing in v1 profiles. Never upgrade a user's protection implicitly.
    var strict: Bool? = nil
    var isStrict: Bool { strict == true }
}

/// Device-specific choices are scoped by authenticated account UUID, never synced or shared.
/// There is no default blocking or automatic tracking consent.
struct ProProtectionSettings: Codable, Equatable {
    let accountID: String
    var timerMode: ProProtectionMode = .work
    var work = ProProtectionProfile()
    var study = ProProtectionProfile()
    var rest = ProProtectionProfile()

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

    func activeMode(for context: ProProtectionContext) -> ProProtectionMode? {
        guard context.entitled, context.focused, context.canonicalID == accountID else { return nil }
        return ProProtectionMode.automatic(for: context.activityCategory) ?? timerMode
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
        return result
    }
}

struct ProProtectionMatch: Equatable {
    enum Rule: Equatable { case application, website(String) }
    var mode: ProProtectionMode
    var rule: Rule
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
        guard tracked, let context, let settings, let mode = settings.activeMode(for: context),
              !protected.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }),
              !excluded.contains(bundleID) else { return nil }
        let profile = settings[mode]
        guard profile.enabled else { return nil }
        if profile.applications.contains(bundleID) { return .init(mode: mode, rule: .application) }
        guard supportedBrowserIDs.contains(bundleID), let sample, sample.bundleID == bundleID,
              ["active", "idle"].contains(sample.status), now.timeIntervalSince(sample.date) >= -1,
              now.timeIntervalSince(sample.date) < 10, let expiry = sample.domainExpires, now < expiry,
              let domain = sample.domain, websiteHost(domain) == domain else { return nil }
        let matches = profile.websites.contains { domain == $0 || domain.hasSuffix("." + $0) }
        return matches ? .init(mode: mode, rule: .website(domain)) : nil
    }

    /// Strict protection is independent of Free. A Free pause or exception stays
    /// intact and resumes its normal effect as soon as the focus match ends.
    static func decision(base: AppRestrictionState, match: ProProtectionMatch?, now: Date,
                         pausedUntil: Date?, proExceptionUntil: Date?, strict: Bool = false) -> AppRestrictionState {
        if strict, match != nil { return .init(reason: .proProfile) }
        guard base.reason == .available, match != nil else { return base }
        if let until = pausedUntil, now < until { return .init(reason: .paused, until: until) }
        if let until = proExceptionUntil, now < until { return .init(reason: .temporaryException, until: until) }
        return .init(reason: .proProfile)
    }
}
