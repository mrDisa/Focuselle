import Foundation

@main
struct ProProtectionTests {
    static let a = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    static let b = "11111111-2222-4333-8444-555555555555"
    static let app = "com.example.game"
    static let chrome = "com.google.Chrome"
    static let now = Date(timeIntervalSince1970: 2_000_000_000)
    static let context = ProProtectionContext(accountID: a.uppercased(), entitled: true, focused: true)
    static let available = AppRestrictionState(reason: .available)
    static func testSchedulePresentation() {
        var settings = ProProtectionSettings(accountID: a)
        let event = ProScheduledProtectionWindow(planID: "math", title: "Geometry", category: "learn",
                                                 start: now, end: now.addingTimeInterval(3600))
        func status(_ at: Date = now, tracking: Bool = true, failed: Bool = false,
                    live: Bool = false, paused: Bool = false) -> ProProtectionSettings.ScheduleState {
            settings.scheduleState(event, at: at, excluded: [app], tracking: tracking,
                                   unavailable: failed, live: live, paused: paused)
        }
        precondition(status() == .calendarOff)
        settings.study.setActivation(.calendar)
        settings.study.applications = [app]
        precondition(status() == .empty)
        settings.study.applications.insert("dev.example.messaging")
        precondition(status(tracking: false) == .trackingOff)
        precondition(status(failed: true) == .unavailable)
        precondition(status(now.addingTimeInterval(-1)) == .scheduled)
        precondition(status() == .configured)
        precondition(status(live: true) == .active)
        precondition(status(paused: true) == .paused)
        precondition(status(event.end) == .ended)
        settings.assignCalendarCategory("learn", to: nil)
        precondition(status() == .unassigned)
        print("PASS schedule preview: gaps in setup, opt-in, exclusions, draft, pause, active and boundaries")
    }

    static func main() throws {
        testSchedulePresentation()
        var settings = ProProtectionSettings(accountID: a)
        let protected = Set(["com.apple.finder", "dev.focuselle.local"])
        func sample(_ id: String = ProProtectionTests.chrome, domain: String? = "www.example.com",
                    age: Double = 0, expiry: Double = 20, status: String = "active") -> ActivitySample {
            ActivitySample(date: now.addingTimeInterval(-age), uptime: 100, status: status,
                           bundleID: id, domain: domain, domainExpires: now.addingTimeInterval(expiry))
        }
        func match(_ id: String = ProProtectionTests.app, _ suppliedContext: ProProtectionContext? = ProProtectionTests.context,
                   tracked: Bool = true, observation: ActivitySample? = nil,
                   excluded: Set<String> = []) -> ProProtectionMatch? {
            ProProtectionPolicy.match(context: suppliedContext, settings: settings, tracked: tracked,
                bundleID: id, sample: observation, now: now, protected: protected, excluded: excluded)
        }
        let older = try JSONDecoder().decode(ProProtectionProfile.self,from:Data(#"{"enabled":true,"applications":[],"websites":[]}"#.utf8))
        precondition(!older.isStrict)
        let strictMatch = ProProtectionMatch(mode:.work,rule:.application)
        for reason in [AppRestrictionState.Reason.available, .temporaryException, .paused, .dailyLimit] {
            let base = AppRestrictionState(reason:reason)
            let until = now.addingTimeInterval(600)
            precondition(ProProtectionPolicy.decision(base:base,match:strictMatch,now:now,pausedUntil:until,proExceptionUntil:until,strict:true).reason == .proProfile)
            precondition(ProProtectionPolicy.decision(base:base,match:nil,now:now,pausedUntil:until,proExceptionUntil:until,strict:true) == base)
        }
        settings.work.applications = [app]
        precondition(match() == nil, "Default profiles never block")
        settings.work.enabled = true
        precondition(match() == .init(mode: .work, rule: .application))
        precondition(match(app, nil) == nil)
        precondition(match(app, context, tracked: false) == nil)
        precondition(match(app, .init(accountID: a, entitled: false, focused: true)) == nil)
        precondition(match(app, .init(accountID: a, entitled: true, focused: false)) == nil)
        precondition(match(app, .init(accountID: b, entitled: true, focused: true)) == nil)
        precondition(match(app, context, excluded: [app]) == nil)
        settings.work.applications.insert("com.apple.finder")
        precondition(match("com.apple.finder") == nil)
        settings.work.applications.insert("DEV.FOCUSELLE.LOCAL")
        precondition(match("DEV.FOCUSELLE.LOCAL") == nil)
        settings.study.enabled = true
        settings.study.applications = [app]
        settings.timerMode = .study
        precondition(match() == .init(mode: .study, rule: .application))
        precondition(match(app, .init(accountID: a, entitled: true, focused: true, activityCategory: "work")) == .init(mode: .work, rule: .application))
        precondition(match(app, .init(accountID: a, entitled: true, focused: true, activityCategory: "rest")) == nil)
        settings.timerMode = .work
        settings.work.websites = ["example.com"]
        precondition(match(chrome, context, observation: sample()) == .init(mode: .work, rule: .website("www.example.com")))
        precondition(match(chrome, context, observation: sample(domain: "example.com")) != nil)
        precondition(match(chrome, context, observation: sample(domain: "notexample.com")) == nil)
        precondition(match(chrome, context, observation: sample(age: 10)) == nil)
        precondition(match(chrome, context, observation: sample(age: -2)) == nil)
        precondition(match(chrome, context, observation: sample(expiry: 0)) == nil)
        precondition(match(chrome, context, observation: sample(domain: "https://example.com")) == nil)
        precondition(match(chrome, context, observation: sample(status: "unknown")) == nil)
        precondition(match("com.apple.Safari", context, observation: sample("com.apple.Safari")) == nil)
        precondition(match(chrome, context, observation: sample("com.microsoft.edgemac")) == nil)
        precondition(match(chrome, context, observation: nil) == nil)
        precondition(ProProtectionPolicy.websiteHost(" EXAMPLE.com. ") == "example.com")
        for value in ["example", "*.example.com", "example.com/path", "https://example.com", "user@example.com", "example.com:80", "127.0.0.1", "a..com", "-a.com", "a-.com"] {
            precondition(ProProtectionPolicy.websiteHost(value) == nil, value)
        }
        let rule = match()
        let future = now.addingTimeInterval(100)
        func decide(_ base: AppRestrictionState = ProProtectionTests.available, paused: Date? = nil, except: Date? = nil) -> AppRestrictionState {
            ProProtectionPolicy.decision(base: base, match: rule, now: now, pausedUntil: paused, proExceptionUntil: except)
        }
        precondition(decide().reason == .proProfile && decide().isBlocked)
        precondition(decide(paused: future).reason == .paused)
        precondition(decide(except: future).reason == .temporaryException)
        precondition(decide(paused: now, except: now).reason == .proProfile)
        for reason in [AppRestrictionState.Reason.inactive, .dailyLimit, .outsideWindow, .paused, .temporaryException] {
            let free = AppRestrictionState(reason: reason, until: future)
            precondition(decide(free, paused: future, except: future) == free, "Free decisions stay intact")
        }
        precondition(ProProtectionPolicy.decision(base: available, match: nil, now: now, pausedUntil: future, proExceptionUntil: future) == available)
        let suite = "FocuselleProProtectionTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Could not create disposable settings") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = ProProtectionSettings.defaultsKey(forAccount: a)!
        defaults.set(try JSONEncoder().encode(settings), forKey: key)
        let loaded = ProProtectionSettings.load(accountID: a.uppercased(), defaults: defaults, protected: protected)!
        precondition(loaded.work.enabled && loaded.work.applications == [app])
        precondition(loaded.work.websites == ["example.com"])
        precondition(ProProtectionSettings.load(accountID: b, defaults: defaults, protected: protected)!.work.enabled == false)
        defaults.set(try JSONEncoder().encode(ProProtectionSettings(accountID: b)), forKey: key)
        precondition(ProProtectionSettings.load(accountID: a, defaults: defaults, protected: protected)!.accountID == a)
        defaults.set(Data("invalid".utf8), forKey: key)
        precondition(!ProProtectionSettings.load(accountID: a, defaults: defaults, protected: protected)!.work.enabled)
        precondition(ProProtectionSettings.load(accountID: "../guest", defaults: defaults, protected: protected) == nil)
        settings.work.applications = Set((0..<60).map { "com.example.app\($0)" })
        settings.work.websites = Set((0..<60).map { "example\($0).com" })
        let bounded = settings.sanitized(protected: protected)
        precondition(bounded.work.applications.count == 50 && bounded.work.websites.count == 50)
        // A traditional timer profile never silently starts calendar protection.
        settings=ProProtectionSettings(accountID:a)
        settings.study.enabled=true;settings.study.applications=[app];settings.study.websites=["tiktok.com"]
        let block=ProScheduledProtectionWindow(planID:"english",title:"English",category:"learn",start:now,end:now.addingTimeInterval(80*60))
        let scheduled=ProProtectionContext(accountID:a,entitled:true,focused:false,scheduled:[block])
        precondition(match(app,scheduled)==nil)
        settings.study.calendarEnabled=true
        let hit=match(app,scheduled)
        precondition(hit == .init(mode:.study,rule:.application,scheduledUntil:block.end))
        precondition(ProProtectionPolicy.decision(base:.init(reason:.paused,until:now.addingTimeInterval(600)),
            match:hit,now:now,pausedUntil:now.addingTimeInterval(600),proExceptionUntil:now.addingTimeInterval(600)).until==block.end)
        precondition(match(app,scheduled,tracked:false)==nil)
        precondition(match(app,.init(accountID:b,entitled:true,focused:false,scheduled:[block]))==nil)
        precondition(match(app,.init(accountID:a,entitled:false,focused:false,scheduled:[block]))==nil)
        let web=match(chrome,scheduled,observation:sample(domain:"www.tiktok.com"))
        precondition(web?.rule == .website("www.tiktok.com") && web?.scheduledUntil==block.end)
        precondition(match(chrome,scheduled,observation:sample(domain:"tiktok.com",expiry:0))==nil)
        let finished=ProScheduledProtectionWindow(planID:"old",title:"Old",category:"learn",start:now.addingTimeInterval(-3600),end:now)
        let futureBlock=ProScheduledProtectionWindow(planID:"future",title:"Future",category:"learn",start:now.addingTimeInterval(1),end:now.addingTimeInterval(3600))
        precondition(match(app,.init(accountID:a,entitled:true,focused:false,scheduled:[finished,futureBlock]))==nil)
        settings.work.enabled=true;settings.work.calendarEnabled=true;settings.work.applications=["com.example.work"]
        let overlap=ProScheduledProtectionWindow(planID:"work",title:"Work",category:"work",start:now,end:now.addingTimeInterval(120*60))
        let concurrent=ProProtectionContext(accountID:a,entitled:true,focused:false,scheduled:[block,overlap])
        precondition(match(app,concurrent)?.mode == .study)
        precondition(match("com.example.work",concurrent)?.scheduledUntil==overlap.end)
        settings.work.applications.insert(app)
        precondition(match(app,concurrent)?.scheduledUntil==overlap.end)
        settings.assignCalendarCategory("learn",to:.rest)
        precondition(match(app,scheduled)==nil)
        settings.assignCalendarCategory("learn",to:.study)
        precondition(match(app,scheduled)?.mode == .study)
        settings.assignCalendarCategory("learn",to:nil)
        precondition(match(app,scheduled)==nil)
        settings.assignCalendarCategory("learn",to:.study)
        settings.study.setActivation(.calendar)
        settings.timerMode = .study
        precondition(settings.study.activation == .calendar && !settings.study.runsOnTimer)
        precondition(match(app,context)==nil)
        precondition(match(app,scheduled)?.mode == .study)
        settings.study.setActivation(.both);precondition(match(app,context)?.mode == .study)
        let legacy=try JSONDecoder().decode(ProProtectionProfile.self,from:Data(#"{"enabled":true,"applications":[],"websites":[]}"#.utf8))
        precondition(legacy.activation == .timer && legacy.runsOnTimer)
        settings.study.setActivation(.off);precondition(match(app,scheduled)==nil && settings.study.applications.contains(app))
        print("PASS calendar opt-in, category mapping, overlap union, strict time bounds, website and entitlement")
        print("Pro protection policy tests passed")
    }
}
