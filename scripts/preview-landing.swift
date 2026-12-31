import AppKit
import SwiftUI

// Real SwiftUI screens, rendered offscreen against disposable demo data.
@main struct LandingPreview {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/landing-previews")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("focuselle-landing-preview-" + UUID().uuidString)
        let suite = "dev.focuselle.landing-preview." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(false, forKey: "activityEnabled")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let calendar = Calendar.current
        let visits = (0..<84).filter { $0 < 5 || $0 % 9 != 0 }.compactMap { calendar.date(byAdding: .day, value: -$0, to: .now) }.map { LocalDay.string($0) }
        defaults.set(visits, forKey: "profileVisitDays.v1")
        SupabaseAuthMock.reset()
        SupabaseAuthMock.provider = "custom:telegram"
        SupabaseAuthMock.createdAt = ISO8601DateFormatter().string(from: calendar.date(byAdding: .day, value: -84, to: .now)!)
        SupabaseAuthMock.handler = { request, _ in
            guard request.url?.lastPathComponent == "user" else { return (400, SupabaseAuthMock.json([:])) }
            var user = SupabaseAuthMock.user(provider: "custom:telegram")
            user["user_metadata"] = ["name": "Алекс М.", "preferred_username": "demo_profile"]
            return (200, SupabaseAuthMock.json(user))
        }
        let project = SupabaseAuthMock.project
        let memory = MemoryAccountSessionStore()
        memory.value = AccountSession(token: SupabaseAuthMock.accessToken, expiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970,
            account: AccountIdentity(id: SupabaseAuthMock.id, username: "Алекс М.", provider: "custom:telegram", registeredAt: calendar.date(byAdding: .day, value: -84, to: .now)), refreshToken: nil)
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("fixture.sqlite"), resourceBundle: Bundle(path: root.appendingPathComponent(".build/Focuselle.app").path)!, accountConfiguration: nil, supabaseProject: project, cloudClient: SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self]), accountSessionStore: memory)
        state.finishAccountAuth(initial:true); state.closeOnboarding(); state.language = "ru"; state.theme = .dark; state.visualStyle = .focuselle
        state.day.dayEndMinutes = 1440
        precondition(state.storageReady && state.tasks.isEmpty && state.goals.isEmpty)
        let now = Date(), cal = Calendar.current
        let design = Pastime(id: "demo-design", category: "work", minutes: 45, energy: 1, resource: "screen", name: "Работа над проектом", detail: nil)
        let reading = Pastime(id: "demo-read", category: "learn", minutes: 30, energy: 0, resource: "book", name: "Чтение", detail: nil)
        let walk = Pastime(id: "demo-walk", category: "move", minutes: 20, energy: 1, resource: "outside", name: "Прогулка", detail: nil)
        let english = Pastime(id: "demo-english", category: "learn", minutes: 25, energy: 1, resource: "screen", name: "Английский", detail: nil)
        let rest = Pastime(id: "demo-rest", category: "rest", minutes: 5, energy: 0, resource: "paper", name: "Время без экрана", detail: nil)
        state.day.own = [design, reading, walk, english, rest]
        let goal = PersonalGoal(title: "Работа над проектом", targetMinutes: 60)
        let goal2 = PersonalGoal(title: "Учиться каждый день", targetMinutes: 30)
        precondition(state.saveGoal(goal) && state.saveGoal(goal2))
        precondition(state.link(design,to:goal.id,replacing:nil,workspace:state.proWorkspaceGeneration))
        precondition(state.link(reading,to:goal2.id,replacing:nil,workspace:state.proWorkspaceGeneration))
        precondition(state.link(english,to:goal2.id,replacing:nil,workspace:state.proWorkspaceGeneration))
        for i in 0..<84 {
            if i > 6 && i % 9 == 0 { continue }
            let minutes = i == 0 ? 65 : 20 + (i * 17) % 70
            let date = cal.date(byAdding: .day, value: -i, to: now)!
            precondition(state.recordGoalTime(id: FocusSession.newGoalTimeID(), goal: goal, minutes: minutes, date: date) == nil)
            if i != 3 && i % 7 != 5 { precondition(state.recordGoalTime(id: FocusSession.newGoalTimeID(), goal: goal2, minutes: i.isMultiple(of: 2) ? 25 : 35, date: date) == nil) }
        }
        for item in [reading, walk, english] { state.day.setHabit(item.id, enabled: true) }
        for offset in 0..<7 {
            let date = cal.date(byAdding: .day, value: -offset, to: now)!
            for (i,item) in [reading, walk, english].enumerated() where (offset+i)%4 != 2 { state.day.toggleHabitCheck(item.id, on: date) }
        }
        let today = LocalDay.string(now), tomorrow = cal.date(byAdding: .day, value: 1, to: now)!, next = LocalDay.string(tomorrow)
        let plans = [ActivityPlan(item: design, day: today, startMinute: 600, completedAt: now), ActivityPlan(item: walk, day: today, startMinute: 780, completedAt: now), ActivityPlan(item: reading, day: today, startMinute: nil), ActivityPlan(item: rest, day: today, startMinute: nil), ActivityPlan(item: english, day: today, startMinute: nil), ActivityPlan(item: design, day: next, startMinute: 540), ActivityPlan(item: reading, day: next, startMinute: 660), ActivityPlan(item: walk, day: next, startMinute: 780), ActivityPlan(item: english, day: next, startMinute: 900), ActivityPlan(item: rest, day: next, startMinute: nil)]
        let minute=cal.component(.hour,from:now)*60+cal.component(.minute,from:now)
        let upcoming=min(1410,((minute+44)/15)*15)
        var demoPlans=plans
        if upcoming>minute && !plans.contains(where:{$0.day==today && $0.startMinute.map{abs($0-upcoming)<45}==true}) {
            demoPlans.append(ActivityPlan(item:english,day:today,startMinute:upcoming))
        }
        state.day.activityPlans = demoPlans
        state.screen = .home
        try await render(state, name: "today", size: CGSize(width: 1160, height: 840), output: output)
        try await render(state, name: "today-compact", size: CGSize(width: 440, height: 780), output: output)
        // Fill the calendar with synthetic activities over a representative week.
        if let week=cal.dateInterval(of:.weekOfYear,for:tomorrow) {
            for offset in 0..<7 {
                let date=cal.date(byAdding:.day,value:offset,to:week.start)!
                let day=LocalDay.string(date)
                if day==today || day==next {continue}
                let earlier=date<cal.startOfDay(for:now)
                demoPlans += [ActivityPlan(item:design,day:day,startMinute:555,completedAt:earlier ? date:nil),
                              ActivityPlan(item:reading,day:day,startMinute:690,completedAt:earlier ? date:nil),
                              ActivityPlan(item:walk,day:day,startMinute:810,completedAt:nil)]
            }
            state.day.activityPlans=demoPlans
        }
        state.openPlanner(); state.plannerDate = tomorrow
        try await render(state, name: "plan", size: CGSize(width: 1160, height: 800), output: output)
        try await render(state, name: "plan-compact", size: CGSize(width: 440, height: 740), output: output)
        state.screen = .activity; state.progressSection = .goals; state.selectReportRange(start: cal.date(byAdding: .day, value: -6, to: now)!, end: now)
        try await render(state, name: "progress", size: CGSize(width: 1160, height: 810), output: output)
        try await render(state, name: "progress-compact", size: CGSize(width: 440, height: 770), output: output)
        state.screen = .home
        state.addTask(title: "Работа над проектом")
        state.chooseTask(state.dayTasks.first, forFocus: true)
        try await render(state, name: "focus", size: CGSize(width: 940, height: 720), output: output)
        await state.account.restore()
        state.openAccountProfile()
        precondition(state.account.session != nil && state.showsAccountProfile)
        try await render(state, name: "profile", size: CGSize(width: 940, height: 860), output: output)
        try await render(state, name: "profile-compact", size: CGSize(width: 440, height: 860), output: output)
        print("PASS: authentic latest SwiftUI screens rendered from private disposable fixtures")
    }
    @MainActor static func render(_ state: AppState, name: String, size: CGSize, output: URL) async throws {
        let host = NSHostingView(rootView: WorkspaceView(state: state).environment(\.colorScheme, .dark).environment(\.locale, state.locale).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000)); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds), let png = ({host.cacheDisplay(in: host.bounds, to: bitmap); return bitmap.representation(using: .png, properties: [:])})() else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: output.appendingPathComponent(name + ".png")); window.orderOut(nil)
    }
}
