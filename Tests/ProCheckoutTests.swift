import Foundation

private final class CheckoutFixture: URLProtocol {
    static var fixture = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.path == "/functions/v1/pro-checkout-test" && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.fixture.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct ProCheckoutTests {
    static func main() async throws {
        let project = SupabaseProject(url: "https://abcdefghijklmnopqrst.supabase.co", key: "sb_publishable_fake_test_key")!
        let auth = AccountSession(token: "fixture", expiresAt: Date().timeIntervalSince1970 + 300,
                                  account: AccountIdentity(id: UUID().uuidString, username: "test"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CheckoutFixture.self]
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel() }
        let order = UUID()
        func send(_ fixture: String, payment: String? = nil) async throws -> ProTestCheckout.Result {
            CheckoutFixture.fixture = fixture
            return try await ProTestCheckout.send(project: project, session: auth, order: order, payment: payment, transport: client)
        }
        let pending = #"{"payment":"example","status":"pending","test":true,"url":"https://yoomoney.ru/test"}"#
        let ok = #"{"payment":"example","status":"succeeded","test":true}"#
        let first = try await send(pending)
        let second = try await send(ok, payment: first.payment)
        precondition(second.status == "succeeded")
        for (response, id) in [(pending.replacingOccurrences(of: "yoomoney.ru", with: "yoomoney.ru.invalid"), nil),
                               (ok.replacingOccurrences(of: "true", with: "false"), nil), (ok, "someone-else")] {
            do {
                _ = try await send(response, payment: id)
                fatalError("Unexpected payment accepted")
            } catch ProEntitlementFailure.invalid {}
        }
        print("PASS macOS test checkout, payment matching, live exclusion and redirect validation")
    }
}
