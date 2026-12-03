import Foundation
import UserNotifications

@MainActor
final class FakeNotifications: ActivityNotificationClient {
    var current = NotificationAccess(authorization: .authorized, banners: true, notificationCenter: true)
    var requested = 0
    var identifiers: [String] = []
    var delivered = true
    var shouldFail = false
    func access() async -> NotificationAccess { current }
    func request() async throws -> Bool {
        requested += 1
        current.authorization = .authorized
        return true
    }
    func sendTest(id: String, title: String, body: String) async throws {
        if shouldFail { throw CocoaError(.fileReadNoPermission) }
        identifiers.append(id)
    }
    func wasDelivered(id: String) async -> Bool { delivered }
}

@main
struct NotificationTests {
    @MainActor static func main() async throws {
        let suite = "dev.focuselle.notification-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let fake = FakeNotifications()
        let tracker = ActivityTracker(defaults: defaults, url: dir.appendingPathComponent("activity.json"), systemEvents: false,
                                      notificationClient: fake, notificationWait: {})
        tracker.notificationTestText = { ("Focuselle", "Test") }
        func test(_ expected: String) async {
            tracker.testNotification()
            for _ in 0..<100 where tracker.notificationTestState == "pending" { await Task.yield() }
            precondition(tracker.notificationTestState == expected, "Expected \(expected), got \(tracker.notificationTestState ?? "nil")")
        }
        // Test delivery is independent of collection, reminder toggles, quiet hours and daily caps.
        await test("delivered")
        await test("delivered")
        precondition(Set(fake.identifiers).count == 2, "Repeated tests must not replace the previous notification")
        fake.current.authorization = .notDetermined
        await test("delivered")
        precondition(fake.requested == 1, "First use requests permission instead of silently reporting denial")
        fake.current.authorization = .denied
        let before = fake.identifiers.count
        await test("denied")
        precondition(fake.identifiers.count == before, "Denied notifications must not be sent")
        fake.current.authorization = .authorized; fake.current.banners = false
        await test("centerOnly")
        fake.current.notificationCenter = false
        await test("disabled")
        fake.current.banners = true; fake.current.notificationCenter = true; fake.delivered = false
        await test("unconfirmed")
        fake.shouldFail = true
        await test("failed")
        precondition(tracker.notificationTestError != nil, "Show actual submission errors")
        print("PASS: test notifications request first permission, survive repeated clicks, report denial, center-only, disabled, unconfirmed delivery and actual errors")
    }
}
