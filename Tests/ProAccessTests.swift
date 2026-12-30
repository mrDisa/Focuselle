import AppKit
import SwiftUI

@main @MainActor struct ProAccessTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        precondition(ProcessInfo.processInfo.environment["FOCUSELLE_TEST_CHECKOUT"] != "1")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/access-tests")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for folder in [output, temp] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let suite = "focuselle.flow." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let project = SupabaseAuthMock.project
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("guest.sqlite"),
            resourceBundle: Bundle(url: root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration: nil, supabaseProject: project,
            cloudClient: SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self]),
            accountSessionStore: MemoryAccountSessionStore(),
            accountSyncClient: AccountSyncClient(project: project, protocolClasses: [AccountSyncMock.self]),
            proEntitlementClient: ProEntitlementClient(project: project, protocolClasses: [PlanMock.self]))
        state.closeOnboarding()
        state.language = "ru"
        SupabaseAuthMock.reset()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        func addFree(_ name: String, _ start: Int) -> String {
            state.openPlanner()
            state.plannerDate = tomorrow
            precondition(state.screen == .planner && !state.showsPlanComparison && !state.hasPro)
            for mode in PlannerCalendarMode.allCases {
                let days = PlannerCalendarGeometry.days(tomorrow, mode: mode, calendar: .current)
                precondition(days.contains { Calendar.current.isDate($0, inSameDayAs: tomorrow) })
            }
            let created = CalendarQuickPlan.make(name: name, selectedID: nil, start: start, end: start + 30,
                date: tomorrow, book: state.day, items: state.pastimes, now: .now, title: state.title)!
            state.day = created.book
            precondition(!state.dayError && state.day.plans(on: tomorrow).contains { $0.id == created.plan.id })
            return created.plan.id
        }
        func denied() throws {
            for page in ProPage.allCases {
                state.openPro(page)
                precondition(state.showsPlanComparison && state.proSheet == nil)
                state.closePlanComparison()
            }
            do { try state.saveProTemplate(name: "Denied", date: tomorrow); preconditionFailure() }
            catch ProWorkspaceFailure.access {}
            do { _ = try state.buildProPlan(date: tomorrow, budget: 60, energy: nil, adaptive: false); preconditionFailure() }
            catch ProWorkspaceFailure.access {}
        }
        let guest = addFree("Guest", 540)
        try denied()
        PlanMock.status = .free
        await state.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
        try await PlanNavigationTests.wait { state.planStatus == .free }
        precondition(state.enableAccountSync(importExisting: false))
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        let free = addFree("Free", 600)
        try denied()
        var failures: [String] = []
        func checkDismissed(_ reason: String) {
            if state.proSheet != nil { failures.append(reason); state.proSheet = nil }
        }
        func activate(_ seconds: Int64 = 3600) async {
            PlanMock.status = .active
            PlanMock.leaseSeconds = seconds
            await state.refreshProEntitlement(force: true)
            precondition(state.hasPro)
            state.openPro(.templates)
            precondition(state.proSheet == .templates)
        }
        await activate()
        try state.saveProTemplate(name: "Keep", date: tomorrow)
        state.syncAccountNow()
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        PlanMock.status = .revoked
        await state.refreshProEntitlement(force: true)
        precondition(state.planStatus == .free && !state.hasPro)
        checkDismissed("revocation")
        try denied()
        let revoked = addFree("Revoked", 660)
        await activate(2)
        PlanMock.status = nil
        precondition(state.hasPro && !state.timer.isRunning)
        try await Task.sleep(for: .milliseconds(1600))
        precondition(!state.hasPro)
        checkDismissed("idle expiry")
        try denied()
        await activate()
        PlanMock.status = nil
        await state.refreshProEntitlement(force: true)
        precondition(state.planStatus == .unavailable && !state.hasPro)
        checkDismissed("failed verification")
        try denied()
        await activate()
        SupabaseAuthMock.networkUnavailable = true
        await state.account.refresh()
        try await PlanNavigationTests.wait { state.account.offline && state.accountSyncStatus == .offline }
        precondition(!state.hasPro)
        checkDismissed("offline")
        let offline = addFree("Offline", 720)
        try denied()
        PlanMock.status = .revoked
        SupabaseAuthMock.networkUnavailable = false
        await state.account.refresh()
        if state.hasPro { failures.append("stale grant after reconnect") }
        try await PlanNavigationTests.wait { state.planStatus == .free && !state.proLoading }
        precondition(!state.hasPro && state.day.proTemplates?.count == 1)
        let expected = Set([free,revoked,offline])
        precondition(Set(state.day.plans(on: tomorrow).map(\.id)) == expected)
        state.syncAccountNow()
        try await PlanNavigationTests.wait { state.accountSyncStatus == .synced }
        await activate()
        await state.account.logout()
        try await PlanNavigationTests.wait { !state.accountSyncEnabled }
        precondition(state.day.plans(on: tomorrow).map(\.id) == [guest] && !state.hasPro)
        checkDismissed("logout")
        try denied()
        await state.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
        try await PlanNavigationTests.wait { state.hasPro && state.accountSyncStatus == .synced }
        precondition(Set(state.day.plans(on: tomorrow).map(\.id)) == expected && state.day.proTemplates?.count == 1)
        precondition(failures.isEmpty, "Access regressions: \(failures)")
        print("PASS guest/Free calendar and quick entry, idle expiry, revoke, offline, reconnect, logout and account data")
    }
}
