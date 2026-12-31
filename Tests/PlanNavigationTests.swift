import AppKit
import SwiftUI

// Only this in-process transport can answer entitlement and sync requests.
final class PlanMock: URLProtocol {
    static var leaseSeconds: Int64 = 30 * 86400
    static var status: ProEntitlementStatus? = .free
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == SupabaseAuthMock.project.origin.host)
        let data: Data
        switch url.lastPathComponent {
        case "focuselle_profile_v1":
            client?.urlProtocol(self,didFailWithError:URLError(.unsupportedURL))
            return
        case "focuselle_pro_entitlement":
            guard let status = Self.status else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let now = Int64(Date().timeIntervalSince1970)
            let expiry: Int64? = switch status {
            case .pending, .active: now + Self.leaseSeconds
            case .expired: now - 60
            default: nil
            }
            data = try! JSONEncoder().encode(ProEntitlementResponse(accountID: SupabaseAuthMock.id,
                status: status, expiresAt: expiry, checkedAt: now))
        case "focuselle_workspace_exchange_v3":
            let day = LocalDay.string(Date())
            let visit = SyncRecord(kind: .visit, id: day, payload: try! SyncCodec.encode(day), revision: 1)
            data = try! JSONEncoder().encode(WorkspaceExchange(focus: .init(records:[visit], conflicts:[]),
                                                             day: .init(records:[], conflicts:[])))
        default: fatalError("Unexpected endpoint")
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

#if !PRO_FLOW_TESTS
@main
#endif
@MainActor struct PlanNavigationTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        precondition(ProcessInfo.processInfo.environment["FOCUSELLE_TEST_CHECKOUT"] != "1")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/plan-previews")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for folder in [output, temp] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let suite = "focuselle.plans." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let project = SupabaseAuthMock.project
        let state = AppState(defaults: defaults, storageURL: temp.appendingPathComponent("guest.sqlite"),
            resourceBundle: Bundle(url: root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration: nil, supabaseProject: project,
            cloudClient: SupabaseAuthClient(project: project, protocolClasses: [SupabaseAuthMock.self]),
            accountSessionStore: MemoryAccountSessionStore(),
            accountSyncClient: AccountSyncClient(project: project, protocolClasses: [PlanMock.self]),
            proEntitlementClient: ProEntitlementClient(project: project, protocolClasses: [PlanMock.self]))
        state.closeOnboarding()
        state.language = "ru"
        ProfileMenuEntry.profile.open(in: state)
        precondition(state.planStatus == .guest && state.showsAccountProfile)
        state.openPro(.plan)
        precondition(state.showsPlanComparison && state.proSheet == nil)
        state.closePlanComparison()
        await state.account.authenticate(username: SupabaseAuthMock.email, password: "tested-password", register: false)
        try await wait { state.planStatus == .free }
        precondition(state.enableAccountSync(importExisting: false))
        try await wait { state.accountSyncStatus == .synced }
        for page in ProPage.allCases {
            state.openPro(page)
            precondition(state.showsPlanComparison && state.proSheet == nil && !state.hasPro)
            state.closePlanComparison()
        }
        do { try state.saveProTemplate(name: "No access", date: Date()); preconditionFailure() }
        catch ProWorkspaceFailure.access {}
        do { _ = try state.buildProPlan(date: Date(), budget: 60, energy: nil, adaptive: false); preconditionFailure() }
        catch ProWorkspaceFailure.access {}
        state.openPlanner()
        state.openPro(.adapt)
        state.closePlanComparison()
        precondition(!state.showsAccountProfile && state.screen == .planner)
        try await render(state, output, "free")
        for (status, expected) in [(nil, PlanStatus.unavailable), (.pending, .pending), (.expired, .free), (.revoked, .free)] as [(ProEntitlementStatus?, PlanStatus)] {
            PlanMock.status = status
            await state.refreshProEntitlement(force:true)
            precondition(state.planStatus == expected && !state.hasPro)
        }
        PlanMock.status = .active
        await state.refreshProEntitlement(force: true)
        guard case .pro = state.planStatus else { preconditionFailure() }
        precondition(state.hasPro)
        for page in ProPage.allCases {
            let previousScreen=state.screen
            state.openPro(page)
            precondition(!state.showsPlanComparison)
            switch page {
            case .overview:precondition(state.screen == .home && state.proSheet == nil)
            case .report:precondition(state.screen == .activity && state.proSheet == nil)
            case .protect:
                guard case .protection?=state.workspaceModal else{preconditionFailure("Missing protection modal")}
                precondition(state.screen==previousScreen && state.proSheet==nil)
            default:precondition(state.proSheet==page && state.screen == .planner)
            }
            state.proSheet=nil;state.workspaceModal=nil
        }
        try await render(state, output, "pro")
        state.disableAccountSync()
        precondition(state.proVerified && !state.hasPro)
        state.openPro(.templates)
        precondition(state.showsPlanComparison && state.proSheet == nil)
        state.screen = .home
        precondition(!state.showsPlanComparison)
        await state.account.logout()
        precondition(state.planStatus == .guest && !state.hasPro)
        print("PASS profile, plan comparison, back, shortcuts, checkout off, guest, Free, Pro, pending, expired, revoked, unavailable, sync off, sign-out")
    }
    static func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<120 { if ready() { return }; try await Task.sleep(for: .milliseconds(50)) }
        precondition(ready())
    }
    static func render(_ state: AppState, _ output: URL, _ tier: String) async throws {
        for (width, language) in [(980, "ru"), (540, "ru"), (540, "en")] {
            for dark in [false, true] {
                state.language = language
                ProfileMenuEntry.profile.open(in: state)
                let size = CGSize(width: width, height: 760)
                let host = NSHostingView(rootView: WorkspaceView(state: state)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height))
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderFront(nil)
                defer { window.orderOut(nil) }
                for name in ["profile", "plans"] {
                    try await Task.sleep(for: .milliseconds(240))
                    host.layoutSubtreeIfNeeded()
                    let path = [name, tier, language, String(width), dark ? "dark" : "light"].joined(separator:"-") + ".png"
                    guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
                    host.cacheDisplay(in: host.bounds, to: image)
                    try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(path))
                    // Send events only to this test window. The profile button
                    // is trailing and Back is leading inside the 836pt column.
                    let inset = max(0, (width - 56 - 836) / 2)
                    let point = name == "profile"
                        ? NSPoint(x: width - inset - 60, y: 760 - 181)
                        : NSPoint(x: 56 + inset + 60, y: 760 - 28)
                    click(window, at: point)
                    try await wait { state.showsPlanComparison == (name == "profile") }
                }
                precondition(state.showsAccountProfile && !state.showsPlanComparison && state.proSheet == nil)
            }
        }
    }
    static func click(_ window: NSWindow, at point: NSPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type, location:point, modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            window.sendEvent(event)
        }
    }
}
