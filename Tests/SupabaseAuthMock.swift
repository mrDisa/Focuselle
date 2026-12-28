import Foundation
import CryptoKit

/// All HTTPS requests from the test client are intercepted locally. No real
/// provider, key, credential, email delivery or network access is involved.
final class SupabaseAuthMock: URLProtocol {
    static let project = SupabaseProject(url: "https://abcdefghijklmnopqrst.supabase.co",
                                         key: "sb_publishable_fake_test_key", telegramEnabled: true)!
    static let email = "focuselle-test@example.invalid"
    static let id = "40b9848d-ad4f-4d7b-b3e8-69f2e21ff72b"
    static var handler: ((URLRequest, [String: String]) -> (Int, Data))?
    static var networkUnavailable = false
    static var provider = "email"
    static var lastRefresh = "refresh_test_1"
    static var accessToken = "test_access_token"
    static var expiry: TimeInterval = 3600
    static var revoked = false
    static var expectedChallenge: String?
    static var oauthResponseProvider = "custom:telegram"
    static var botFault = ""
    static var botStatus = "approved"
    static var botPollCount = 0
    static let brokerBrowser = String(repeating: "b", count: 43)
    static let brokerStart = String(repeating: "s", count: 43)
    static let brokerCSRF = String(repeating: "c", count: 64)
    static let brokerPIN = "12345678"
    static let botID = "675f97fc-95ad-45c1-8a67-238a45f88357"
    static var pictureURL: String?
    static var createdAt: Any? = "2025-11-15T12:34:56.123456Z"

    static func reset() {
        handler = nil; networkUnavailable = false; provider = "email"
        createdAt = "2025-11-15T12:34:56.123456Z"
        lastRefresh = "refresh_test_1"; accessToken = "test_access_token"; expiry = 3600; revoked = false; expectedChallenge = nil; pictureURL = nil; oauthResponseProvider = "custom:telegram"; botFault = ""; botStatus = "approved"; botPollCount = 0
    }
    static func json(_ value: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: value)
    }
    static func user(provider: String) -> [String: Any] {
        var user: [String: Any] = ["id": provider == "custom:telegram-bot" ? botID : id, "app_metadata": ["provider": provider, "providers": [provider]]]
        user["created_at"] = createdAt
        if provider == "email" {
            user["email"] = email
            user["email_confirmed_at"] = "2026-12-28T15:00:00Z"
        } else {
            user["email"] = ""
            var metadata = ["preferred_username": "testtelegram", "name": "Test Profile"]
            metadata["picture"] = pictureURL
            user["user_metadata"] = metadata
        }
        return user
    }
    static func session(provider: String) -> Data {
        json(["access_token": accessToken, "refresh_token": lastRefresh, "token_type": "bearer",
              "expires_at": Date().timeIntervalSince1970 + expiry, "user": user(provider: provider)])
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.scheme == "https", url.host == Self.project.origin.host,
              url.path.hasPrefix("/auth/v1/") || url.path.hasPrefix("/functions/v1/telegram-broker/")
        else { fatalError("Unexpected network destination in mock") }
        if Self.networkUnavailable {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        }
        let broker = Self.project.origin.absoluteString + "/functions/v1/telegram-broker"
        let callback = Self.project.origin.absoluteString + "/auth/v1/callback"
        let page = "https://focuselle-auth.netlify.app/telegram-login.html"
        func reply(_ code: Int, _ data: Data = Data(), location: String? = nil) {
            var headers = ["Content-Type":"application/json"]
            headers["Location"] = location
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        if url.path == "/auth/v1/authorize" {
            precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField: "apikey") == Self.project.publicKey)
            let query = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name,$0.value!) })
            precondition(query["provider"] == "custom:telegram-bot" && query["scopes"] == "profile" && query["code_challenge"]?.count == 43)
            Self.expectedChallenge = query["code_challenge"]
            var target = URLComponents(string: Self.botFault == "evil-broker" ? "https://evil.invalid/authorize" : broker + "/authorize")!
            target.queryItems = [URLQueryItem(name:"client_id",value:"focuselle-telegram-chat"),.init(name:"redirect_uri",value:callback),.init(name:"response_type",value:"code"),.init(name:"scope",value:"profile"),.init(name:"state",value:"test-state"),.init(name:"code_challenge",value:String(repeating:"p",count:43)),.init(name:"code_challenge_method",value:"S256")]
            reply(302, location: target.url!.absoluteString);return
        }
        if url.path == "/functions/v1/telegram-broker/authorize" {
            precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField:"Authorization") == nil && request.value(forHTTPHeaderField:"apikey") == nil)
            var frag = URLComponents()
            frag.queryItems = [.init(name:"browser",value:Self.brokerBrowser),.init(name:"start",value:Self.brokerStart),.init(name:"pin",value:Self.brokerPIN),.init(name:"csrf",value:Self.brokerCSRF),.init(name:"api",value:broker),.init(name:"bot",value:"focuselle_bot")]
            if Self.botFault == "duplicate" { frag.queryItems!.append(.init(name:"pin",value:Self.brokerPIN)) }
            reply(303, location: (Self.botFault == "evil-page" ? "https://evil.invalid/telegram-login.html" : page) + "#" + frag.percentEncodedQuery!);return
        }
        if url.path == "/functions/v1/telegram-broker/status" || url.path == "/functions/v1/telegram-broker/finish" {
            precondition(url.query == nil && request.value(forHTTPHeaderField:"Origin") == "https://focuselle-auth.netlify.app" && request.value(forHTTPHeaderField:"Authorization") == "Bearer " + Self.brokerBrowser && request.value(forHTTPHeaderField:"apikey") == nil)
            if url.lastPathComponent == "status" {
                precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField:"X-Focuselle-CSRF") == nil)
                Self.botPollCount += 1
                if Self.botFault == "expired" { reply(404);return }
                reply(200,Self.json(["status":Self.botStatus == "pending-then-approved" ? (Self.botPollCount == 1 ? "pending" : "approved") : Self.botStatus]));return
            }
            precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"X-Focuselle-CSRF") == Self.brokerCSRF)
            let target = (Self.botFault == "evil-finish" ? "https://evil.invalid/auth/v1/callback" : callback) + "?state=" + (Self.botFault == "wrong-state" ? "other" : "test-state") + "&code=" + String(repeating:"a",count:43)
            reply(200,Self.json(["redirect":target]));return
        }
        if url.path == "/auth/v1/callback" {
            precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField:"Authorization") == nil && request.value(forHTTPHeaderField:"X-Focuselle-CSRF") == nil)
            reply(302,location:Self.botFault == "evil-callback" ? "dev.focuselle.auth://evil/callback?code=mock-oauth-code" : "dev.focuselle.auth://signin/callback?code=mock-oauth-code");return
        }
        precondition(request.value(forHTTPHeaderField:"apikey") == Self.project.publicKey)
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: 4096)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
        }
        let fields = (try? JSONSerialization.jsonObject(with: body) as? [String: String]) ?? [:]
        let result: (Int, Data)
        if let custom = Self.handler {
            result = custom(request, fields)
        } else {
            switch url.lastPathComponent {
            case "signup":
                precondition(Set(fields.keys) == Set(["email","password","code_challenge","code_challenge_method"]))
                precondition(fields["code_challenge"]?.count == 43 && fields["code_challenge_method"] == "s256")
                result = (200, Self.json(["id": Self.id, "email": Self.email]))
            case "resend":
                precondition(fields["email"] == Self.email && fields["type"] == "signup" &&
                             fields["code_challenge_method"] == "s256")
                result = (200, Self.json([:]))
            case "verify":
                precondition(Set(fields.keys) == Set(["email","token","type"]))
                precondition(fields["email"] == Self.email && fields["type"] == "signup")
                result = fields["token"] == "123456" ? (200, Self.session(provider: "email")) :
                    (422, Self.json(["error_code": "otp_expired", "code": 422]))
            case "token":
                let grant = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
                if grant == "pkce" {
                    precondition(fields["auth_code"] == "mock-oauth-code")
                    let verifier = fields["code_verifier"]!
                    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
                        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: "=", with: "")
                    precondition(challenge == Self.expectedChallenge, "PKCE verifier must match the browser attempt")
                    Self.provider = Self.oauthResponseProvider
                    result = (200, Self.session(provider: Self.provider))
                } else if grant == "refresh_token" {
                    precondition(Set(fields.keys) == ["refresh_token"])
                    if Self.revoked || fields["refresh_token"] != Self.lastRefresh {
                        result = (400, Self.json(["error_code":"refresh_token_not_found"]))
                    } else {
                        Self.lastRefresh += "_rotated"
                        result = (200, Self.session(provider: Self.provider))
                    }
                } else {
                    precondition(grant == "password" && Set(fields.keys) == Set(["email","password"]))
                    if fields["password"] == "wrong-password" {
                        result = (400, Self.json(["error_code":"invalid_credentials"]))
                    } else if fields["password"] == "unconfirmed-password" {
                        result = (400, Self.json(["error_code":"email_not_confirmed"]))
                    } else { Self.provider = "email"; result = (200, Self.session(provider: "email")) }
                }
            case "user":
                precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + Self.accessToken)
                result = Self.revoked ? (401, Self.json(["error_code":"bad_jwt"])) : (200, Self.json(Self.user(provider: Self.provider)))
            case "logout":
                precondition(url.query == "scope=local" && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + Self.accessToken)
                Self.revoked = true
                result = (204, Data())
            default: fatalError("Unexpected Auth route")
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: result.0, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type":"application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.1)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class MemoryAccountSessionStore: AccountSessionStore {
    var value: AccountSession?
    var failWrite = false
    var failClear = false
    func load() throws -> AccountSession? { value }
    func save(_ session: AccountSession) throws {
        if failWrite { throw AccountFailure.secureStore }
        value = session
    }
    func clear() throws {
        if failClear { throw AccountFailure.secureStore }
        value = nil
    }
}
