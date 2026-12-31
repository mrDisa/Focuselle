import Foundation
import Security
import CryptoKit
import LocalAuthentication

/// Public, project-scoped configuration. A service-role/secret key is never accepted.
/// Hosted Focuselle projects only: no arbitrary redirects, hosts or HTTP credentials.
enum TelegramLoginProvider: String {
    case official = "custom:telegram"
    case bot = "custom:telegram-bot"

    static func matches(_ provider: String?) -> Bool {
        provider == official.rawValue || provider == bot.rawValue
    }
}

struct SupabaseProject: Equatable {
    let origin: URL
    let publicKey: String
    let telegramEnabled: Bool
    let telegramBotEnabled: Bool
    var primaryTelegramProvider: TelegramLoginProvider { telegramBotEnabled ? .bot : .official }

    func permits(_ provider: TelegramLoginProvider) -> Bool {
        provider == .bot ? telegramBotEnabled : telegramEnabled
    }
    var namespace: String { "dev.focuselle.auth." + origin.host! }

    init?(url: String, key: String, telegramEnabled: Bool = false, telegramBotEnabled: Bool = false) {
        guard let components = URLComponents(string: url),
              components.scheme == "https",
              let host = components.host,
              host.range(of: "^[a-z0-9]{20}\\.supabase\\.co$", options: .regularExpression) != nil,
              components.port == nil, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let canonical = URL(string: "https://" + host),
              Self.isPublic(key, host: host) else { return nil }
        origin = canonical
        publicKey = key
        self.telegramEnabled = telegramEnabled
        self.telegramBotEnabled = telegramBotEnabled
    }

    static func configured(_ environment: [String: String], bundle: Bundle = .main) -> Self? {
        // Intentionally namespaced to Focuselle; do not read generic project env
        // variables that may belong to another application.
        if environment["FOCUSELLE_SUPABASE_URL"] != nil || environment["FOCUSELLE_SUPABASE_PUBLISHABLE_KEY"] != nil {
            return Self(url: environment["FOCUSELLE_SUPABASE_URL"] ?? "",
                        key: environment["FOCUSELLE_SUPABASE_PUBLISHABLE_KEY"] ?? "",
                        telegramEnabled: environment["FOCUSELLE_TELEGRAM_ENABLED"] == "1",
                        telegramBotEnabled: environment["FOCUSELLE_TELEGRAM_BOT_ENABLED"] == "1")
        }
        guard let url = bundle.object(forInfoDictionaryKey: "FocuselleSupabaseURL") as? String,
              let key = bundle.object(forInfoDictionaryKey: "FocuselleSupabasePublishableKey") as? String else { return nil }
        return Self(url: url, key: key, telegramEnabled: bundle.object(forInfoDictionaryKey: "FocuselleTelegramEnabled") as? Bool == true,
                    telegramBotEnabled: bundle.object(forInfoDictionaryKey: "FocuselleTelegramBotEnabled") as? Bool == true)
    }

    private static func isPublic(_ key: String, host: String) -> Bool {
        guard key.utf8.count <= 4096,
              key.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                                  (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 46 }) else { return false }
        if key.hasPrefix("sb_publishable_") {
            return key.utf8.count > "sb_publishable_".count
        }
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              payload["role"] as? String == "anon",
              let ref = payload["ref"] as? String, host == ref + ".supabase.co" else { return false }
        // This is a key-type safety guard, not a local JWT authentication check.
        // Supabase's gateway verifies its signature before accepting it.
        return true
    }
}

struct SupabaseCredentials {
    static func emailValid(_ email: String) -> Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return (3...254).contains(email.utf8.count) && parts.count == 2 &&
            !parts[0].isEmpty && parts[1].contains(".") && !parts[1].hasPrefix(".") &&
            !parts[1].hasSuffix(".") && email.unicodeScalars.allSatisfy {
                !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0)
            }
    }
    static func valid(email: String, password: String, register: Bool) -> Bool {
        emailValid(email) && !password.isEmpty && password.utf8.count <= 72 &&
            (!register || password.unicodeScalars.count >= 12)
    }
    static func otpValid(_ code: String) -> Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
    }
}

enum SupabaseSignupResult {
    case confirmationRequired
    case session(AccountSession)
}

/// GoTrue HTTP API on the Supabase project's hosted /auth/v1 endpoint.
/// A freshly generated PKCE challenge protects browser email links from
/// exposing bearer/refresh tokens. Focuselle does not consume callbacks;
/// after following a link the user signs in with their password.
final class SupabaseAuthClient {
    let project: SupabaseProject
    private let network: URLSession

    init(project: SupabaseProject, protocolClasses: [AnyClass]? = nil) {
        self.project = project
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        if let protocolClasses { config.protocolClasses = protocolClasses }
        network = URLSession(configuration: config, delegate: AccountRedirectGuard(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    private func verifier() throws -> String {
        var random = Data(count: 32)
        let result = random.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!)
        }
        guard result == errSecSuccess else { throw AccountFailure.unavailable }
        func url64(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return url64(random)
    }

    private func challenge(for verifier: String? = nil) throws -> String {
        let value = try verifier ?? self.verifier()
        return Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    struct OAuthAttempt {
        let authorizationURL: URL
        fileprivate let verifier: String
        fileprivate let provider: TelegramLoginProvider
        static let callbackScheme = "dev.focuselle.auth"
        static let callbackURL = URL(string: "dev.focuselle.auth://signin/callback")!
        static func code(from callback: URL) throws -> String {
            guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                  parts.scheme == callbackScheme, parts.host == "signin", parts.path == "/callback",
                  parts.port == nil, parts.user == nil, parts.password == nil, parts.fragment == nil,
                  let fields = parts.queryItems, fields.count == 1, fields.first?.name == "code",
                  let code = fields.first?.value, !code.isEmpty, code.utf8.count <= 1024,
                  code.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                                        (48...57).contains($0) || $0 == 45 || $0 == 95 }) else {
                throw AccountFailure.oauthCallback
            }
            return code
        }
    }

    func startTelegram(provider requested: TelegramLoginProvider? = nil) throws -> OAuthAttempt {
        let provider = requested ?? project.primaryTelegramProvider
        guard project.permits(provider) else { throw AccountFailure.registrationUnavailable }
        let verifier = try self.verifier()
        guard var url = URLComponents(url: project.origin.appendingPathComponent("auth/v1/authorize"),
                                      resolvingAgainstBaseURL: false) else { throw AccountFailure.unavailable }
        // Supabase controls provider state, nonce, issuer, audience and signature
        // validation; the native browser session accepts only its callback and
        // exchanges the code with the secret verifier held in this attempt.
        url.queryItems = [
            .init(name: "provider", value: provider.rawValue),
            .init(name: "scopes", value: provider == .bot ? "profile" : "openid profile"),
            .init(name: "redirect_to", value: OAuthAttempt.callbackURL.absoluteString),
            .init(name: "code_challenge", value: try challenge(for: verifier)),
            .init(name: "code_challenge_method", value: "s256")
        ]
        guard let endpoint = url.url else { throw AccountFailure.unavailable }
        return OAuthAttempt(authorizationURL: endpoint, verifier: verifier, provider: provider)
    }

    /// Bot OAuth2 only: the browser displays pairing instructions, while native
    /// code retains the broker capabilities and outer Supabase PKCE verifier.
    @MainActor
    func pollTelegramBot(_ attempt: OAuthAttempt, timeout: Duration = .seconds(300),
                         interval: Duration = .seconds(2), openBrowser: (URL) -> Bool) async throws -> URL {
        guard attempt.provider == .bot else { throw AccountFailure.oauthCallback }
        let stop = ContinuousClock.now.advanced(by: timeout)
        let service = project.origin.absoluteString + "/functions/v1/telegram-broker"
        let page = "https://focuselle-auth.netlify.app/telegram-login.html"
        let origin = "https://focuselle-auth.netlify.app"
        let nativeCallback = OAuthAttempt.callbackURL.absoluteString
        let providerCallback = project.origin.absoluteString + "/auth/v1/callback"
        func valid(_ value: String?, _ pattern: String) -> Bool {
            guard let value, let match = value.range(of: pattern, options: .regularExpression) else { return false }
            return match == value.startIndex..<value.endIndex
        }
        func fields(_ items: [URLQueryItem]?) throws -> [String: String] {
            guard let items else { throw AccountFailure.oauthCallback }
            var result: [String: String] = [:]
            for item in items {
                guard result[item.name] == nil, let value = item.value else { throw AccountFailure.oauthCallback }
                result[item.name] = value
            }
            return result
        }
        func parts(_ url: URL, exact: String, hasQuery: Bool, hasFragment: Bool = false) throws -> URLComponents {
            guard url.absoluteString.utf8.count <= 8192,
                  var parsed = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  (parsed.query != nil) == hasQuery, (parsed.fragment != nil) == hasFragment else { throw AccountFailure.oauthCallback }
            let original = parsed
            parsed.query = nil; parsed.fragment = nil
            guard parsed.url?.absoluteString == exact else { throw AccountFailure.oauthCallback }
            return original
        }
        func request(_ url: URL, method: String = "GET", browser: String? = nil, csrf: String? = nil,
                     publicKey: Bool = false) async throws -> (Data, HTTPURLResponse) {
            try Task.checkCancellation()
            guard ContinuousClock.now < stop else { throw AccountFailure.oauthExpired }
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if publicKey { req.setValue(project.publicKey, forHTTPHeaderField: "apikey") }
            if let browser {
                req.setValue(origin, forHTTPHeaderField: "Origin")
                req.setValue("Bearer " + browser, forHTTPHeaderField: "Authorization")
            }
            if let csrf { req.setValue(csrf, forHTTPHeaderField: "X-Focuselle-CSRF") }
            // Bound the entire request, not just each network read, by remaining
            // pairing lifetime. Cancellation also cancels URLSession's data task.
            let result: (Data, URLResponse)
            do {
                result = try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
                    group.addTask { [network] in try await network.data(for: req) }
                    group.addTask {
                        try await Task.sleep(until: stop, clock: .continuous)
                        throw AccountFailure.oauthExpired
                    }
                    defer { group.cancelAll() }
                    guard let next = try await group.next() else { throw AccountFailure.unavailable }
                    return next
                }
            } catch is CancellationError { throw CancellationError() }
            catch let failure as AccountFailure { throw failure }
            catch { if Task.isCancelled { throw CancellationError() }; throw AccountFailure.unavailable }
            guard let response = result.1 as? HTTPURLResponse, response.url == url,
                  result.0.count <= 32_768 else { throw AccountFailure.oauthCallback }
            if response.statusCode == 404 { throw AccountFailure.oauthExpired }
            if response.statusCode == 429 { throw AccountFailure.tryLater }
            if (500...599).contains(response.statusCode) { throw AccountFailure.unavailable }
            return (result.0, response)
        }
        func location(_ response: HTTPURLResponse, expectedStatus: Int, alternateStatus: Int? = nil) throws -> URL {
            guard response.statusCode == expectedStatus || response.statusCode == alternateStatus,
                  let value = response.value(forHTTPHeaderField: "Location"),
                  value.utf8.count <= 8192, let target = URL(string: value) else { throw AccountFailure.oauthCallback }
            return target
        }
        func json(_ data: Data, _ response: HTTPURLResponse, key: String) throws -> String {
            guard response.statusCode == 200,
                  response.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("application/json") == true,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                  object.count == 1, let value = object[key] else { throw AccountFailure.oauthCallback }
            return value
        }
        let first = try await request(attempt.authorizationURL, publicKey: true)
        let brokerURL = try location(first.1, expectedStatus: 302)
        let provider = try fields(parts(brokerURL, exact: service + "/authorize", hasQuery: true).queryItems)
        let required = Set(["client_id", "redirect_uri", "response_type", "scope", "state", "code_challenge", "code_challenge_method"])
        guard Set(provider.keys) == required || Set(provider.keys) == required.union(["redirect_to"]),
              provider["redirect_uri"] == providerCallback, provider["response_type"] == "code",
              provider["scope"] == "profile", provider["code_challenge_method"] == "S256",
              provider["redirect_to"] == nil || provider["redirect_to"] == nativeCallback,
              provider["client_id"] == "focuselle-telegram-chat",
              valid(provider["code_challenge"], "^[A-Za-z0-9_-]{43}$"),
              let state = provider["state"], valid(state, "^[A-Za-z0-9._~-]{1,4096}$") else { throw AccountFailure.oauthCallback }
        let second = try await request(brokerURL)
        let fullPage = try location(second.1, expectedStatus: 303)
        let fragment = try parts(fullPage, exact: page, hasQuery: false, hasFragment: true)
        guard let encoded = fragment.percentEncodedFragment,
              let query = URLComponents(string: "https://example.invalid/?" + encoded) else { throw AccountFailure.oauthCallback }
        let pairing = try fields(query.queryItems)
        guard Set(pairing.keys) == Set(["browser", "start", "pin", "csrf", "api", "bot"]),
              let browser = pairing["browser"], valid(browser, "^[A-Za-z0-9_-]{43}$"),
              let start = pairing["start"], valid(start, "^[A-Za-z0-9_-]{43}$"),
              let pin = pairing["pin"], valid(pin, "^[0-9]{8}$"),
              let csrf = pairing["csrf"], valid(csrf, "^[a-f0-9]{64}$"),
              pairing["api"] == service, pairing["bot"] == "focuselle_bot",
              let safePage = URL(string: page + "#mode=native&start=" + start + "&pin=" + pin + "&bot=focuselle_bot")
              else { throw AccountFailure.oauthCallback }
        try Task.checkCancellation()
        guard openBrowser(safePage) else { throw AccountFailure.oauthCallback }
        let statusURL = URL(string: service + "/status")!
        let finishURL = URL(string: service + "/finish")!
        while true {
            let status = try await request(statusURL, browser: browser)
            switch try json(status.0, status.1, key: "status") {
            case "pending":
                try await Task.sleep(until: min(stop, ContinuousClock.now.advanced(by: interval)), clock: .continuous)
                continue
            case "denied": throw AccountFailure.oauthDenied
            case "finished": throw AccountFailure.oauthExpired
            case "approved": break
            default: throw AccountFailure.oauthCallback
            }
            break
        }
        let finished = try await request(finishURL, method: "POST", browser: browser, csrf: csrf)
        guard let redirect = URL(string: try json(finished.0, finished.1, key: "redirect")) else { throw AccountFailure.oauthCallback }
        let callback = try fields(parts(redirect, exact: providerCallback, hasQuery: true).queryItems)
        guard callback["state"] == state else { throw AccountFailure.oauthCallback }
        if Set(callback.keys) == Set(["state", "error"]), callback["error"] == "access_denied" { throw AccountFailure.oauthDenied }
        guard Set(callback.keys) == Set(["state", "code"]), valid(callback["code"], "^[A-Za-z0-9_-]{43}$") else { throw AccountFailure.oauthCallback }
        let third = try await request(redirect)
        let appCallback = try location(third.1, expectedStatus: 302, alternateStatus: 303)
        _ = try OAuthAttempt.code(from: appCallback)
        try Task.checkCancellation()
        return appCallback
    }

    func finishTelegram(_ attempt: OAuthAttempt, callback: URL) async throws -> AccountSession {
        let code = try OAuthAttempt.code(from: callback)
        let data = try await request("token", query: [.init(name: "grant_type", value: "pkce")],
                                     body: ["auth_code": code, "code_verifier": attempt.verifier])
        return try decodeSession(data, email: nil, provider: attempt.provider.rawValue)
    }

    func signUp(email: String, password: String) async throws -> SupabaseSignupResult {
        guard SupabaseCredentials.valid(email: email, password: password, register: true) else {
            throw AccountFailure.invalidCredentials
        }
        let data = try await request("signup", body: ["email": email, "password": password,
            "code_challenge": try challenge(), "code_challenge_method": "s256"])
        // Confirm-email may return a user-shaped or deliberately obfuscated response.
        // Never display this as a session; only a verified token response can sign in.
        if let payload = try? JSONDecoder().decode(TokenResponse.self, from: data) {
            return .session(try payload.session(expectedEmail: email, provider: "email"))
        }
        guard let user = try? JSONDecoder().decode(UserResponse.self, from: data), UUID(uuidString: user.id) != nil
        else { throw AccountFailure.unavailable }
        return .confirmationRequired
    }

    func signIn(email: String, password: String) async throws -> AccountSession {
        guard SupabaseCredentials.valid(email: email, password: password, register: false) else {
            throw AccountFailure.invalidCredentials
        }
        let data = try await request("token", query: [URLQueryItem(name: "grant_type", value: "password")],
                                     body: ["email": email, "password": password])
        return try decodeSession(data, email: email, provider: "email")
    }

    func verify(email: String, code: String) async throws -> AccountSession {
        guard SupabaseCredentials.emailValid(email), SupabaseCredentials.otpValid(code) else {
            throw AccountFailure.invalidCode
        }
        let data = try await request("verify", body: ["type": "signup", "email": email, "token": code])
        return try decodeSession(data, email: email, provider: "email")
    }

    func resend(email: String) async throws {
        guard SupabaseCredentials.emailValid(email) else { throw AccountFailure.invalidCredentials }
        _ = try await request("resend", body: ["type": "signup", "email": email,
            "code_challenge": try challenge(), "code_challenge_method": "s256"])
    }

    func refresh(_ current: AccountSession) async throws -> AccountSession {
        guard let refresh = current.refreshToken, !refresh.isEmpty else { throw AccountFailure.invalidSession }
        let data = try await request("token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                     body: ["refresh_token": refresh], refreshing: true)
        let next = try decodeSession(data, email: nil, provider: current.account.provider ?? "email")
        guard next.account.id == current.account.id else { throw AccountFailure.invalidSession }
        return next
    }

    func profile(token: String, provider: String) async throws -> AccountIdentity {
        let data = try await request("user", method: "GET", token: token)
        guard let user = try? JSONDecoder().decode(UserResponse.self, from: data) else { throw AccountFailure.unavailable }
        return try user.identity(provider: provider)
    }

    func logout(token: String) async throws {
        // Only revoke this device's session; do not sign out a user's other devices.
        _ = try await request("logout", query: [URLQueryItem(name: "scope", value: "local")], token: token)
    }

    private func decodeSession(_ data: Data, email: String?, provider: String) throws -> AccountSession {
        guard let payload = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw AccountFailure.unavailable
        }
        return try payload.session(expectedEmail: email, provider: provider)
    }

    private struct UserResponse: Decodable {
        struct AppMetadata: Decodable { let provider: String?; let providers: [String]? }
        struct UserMetadata: Decodable {
            let preferred_username: String?
            let name: String?
            let picture: String?
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                preferred_username = try? values.decode(String.self, forKey: .preferred_username)
                name = try? values.decode(String.self, forKey: .name)
                picture = try? values.decode(String.self, forKey: .picture)
            }
            enum CodingKeys: String, CodingKey { case preferred_username, name, picture }
        }
        let id: String
        let email: String?
        let email_confirmed_at: String?
        let app_metadata: AppMetadata?
        let user_metadata: UserMetadata?
        let created_at: String?

        enum CodingKeys: String, CodingKey { case id, email, email_confirmed_at, app_metadata, user_metadata, created_at }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            email = try values.decodeIfPresent(String.self, forKey: .email)
            email_confirmed_at = try values.decodeIfPresent(String.self, forKey: .email_confirmed_at)
            app_metadata = try values.decodeIfPresent(AppMetadata.self, forKey: .app_metadata)
            user_metadata = try values.decodeIfPresent(UserMetadata.self, forKey: .user_metadata)
            // An optional display timestamp must not prevent valid authentication.
            created_at = try? values.decode(String.self, forKey: .created_at)
        }

        private var registeredAt: Date? {
            guard let raw = created_at, raw.utf8.count <= 64 else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let fractional = formatter.date(from: raw)
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = fractional ?? formatter.date(from: raw),
                  date <= Date().addingTimeInterval(300) else { return nil }
            return date
        }

        func identity(provider: String) throws -> AccountIdentity {
            guard UUID(uuidString: id) != nil else { throw AccountFailure.invalidSession }
            if TelegramLoginProvider.matches(provider) {
                // App metadata is managed by Auth, unlike editable user metadata.
                guard app_metadata?.provider == provider || app_metadata?.providers?.contains(provider) == true
                else { throw AccountFailure.invalidSession }
                let candidate = user_metadata?.name ?? user_metadata?.preferred_username ?? "Telegram"
                let safe = String(candidate.unicodeScalars.filter {
                    !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0)
                }.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
                return AccountIdentity(id: id.lowercased(), username: safe.isEmpty ? "Telegram" : safe,
                                       provider: provider, pictureURL: TelegramAvatarURL.validated(user_metadata?.picture), registeredAt: registeredAt,
                                       providerNickname:user_metadata?.preferred_username)
            }
            guard provider == "email", let email, SupabaseCredentials.emailValid(email),
                  let confirmed = email_confirmed_at, !confirmed.isEmpty else { throw AccountFailure.emailNotConfirmed }
            return AccountIdentity(id: id.lowercased(), username: email.lowercased(), provider: "email", registeredAt: registeredAt)
        }
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String
        let token_type: String
        let expires_at: TimeInterval?
        let expires_in: TimeInterval?
        let user: UserResponse
        func session(expectedEmail: String?, provider: String) throws -> AccountSession {
            let identity = try user.identity(provider: provider)
            let now = Date().timeIntervalSince1970
            let expiry = expires_at ?? now + (expires_in ?? 0)
            guard (expectedEmail == nil || identity.username == expectedEmail?.lowercased()), token_type.lowercased() == "bearer",
                  Self.tokenValid(access_token), Self.tokenValid(refresh_token),
                  expiry.isFinite, expiry > now else { throw AccountFailure.invalidSession }
            return AccountSession(token: access_token, expiresAt: expiry, account: identity, refreshToken: refresh_token)
        }
        static func tokenValid(_ value: String) -> Bool {
            !value.isEmpty && value.utf8.count <= 32_768 &&
            value.utf8.allSatisfy { (33...126).contains($0) }
        }
    }

    private struct APIError: Decodable {
        let error_code: String?
        let code: String?
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            error_code = try? values.decode(String.self, forKey: .error_code)
            code = try? values.decode(String.self, forKey: .code)
        }
        enum CodingKeys: String, CodingKey { case error_code, code }
    }

    private func request(_ path: String, method: String = "POST", query: [URLQueryItem] = [],
                         body: [String: String]? = nil, token: String? = nil,
                         refreshing: Bool = false) async throws -> Data {
        guard var url = URLComponents(url: project.origin.appendingPathComponent("auth/v1").appendingPathComponent(path),
                                      resolvingAgainstBaseURL: false) else { throw AccountFailure.unavailable }
        if !query.isEmpty { url.queryItems = query }
        guard let endpoint = url.url else { throw AccountFailure.unavailable }
        var req = URLRequest(url: endpoint)
        req.httpMethod = method
        req.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let token {
            guard TokenResponse.tokenValid(token) else { throw AccountFailure.invalidSession }
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let received: (Data, URLResponse)
        do { received = try await network.data(for: req) }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw AccountFailure.unavailable
        }
        guard let http = received.1 as? HTTPURLResponse, http.url == endpoint,
              received.0.count <= 131_072 else { throw AccountFailure.unavailable }
        if (200...299).contains(http.statusCode) { return received.0 }
        let decoded = try? JSONDecoder().decode(APIError.self, from: received.0)
        let errorCode = decoded?.error_code ?? decoded?.code ?? ""
        if http.statusCode == 429 || errorCode.hasPrefix("over_") { throw AccountFailure.tryLater }
        switch errorCode {
        case "email_not_confirmed": throw AccountFailure.emailNotConfirmed
        case "otp_expired", "otp_disabled": throw AccountFailure.invalidCode
        case "bad_code_verifier", "flow_state_expired", "flow_state_not_found": throw AccountFailure.oauthCallback
        case "weak_password": throw AccountFailure.weakPassword
        case "user_already_exists", "email_exists": throw AccountFailure.registrationUnavailable
        case "email_address_not_authorized", "email_provider_disabled", "signup_disabled", "captcha_failed":
            throw AccountFailure.registrationUnavailable
        case "refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired",
             "user_not_found", "user_banned", "bad_jwt": throw AccountFailure.invalidSession
        default:
            if refreshing && (http.statusCode == 400 || http.statusCode == 401 || http.statusCode == 403) {
                throw AccountFailure.invalidSession
            }
            if token != nil && (http.statusCode == 401 || http.statusCode == 403) { throw AccountFailure.invalidSession }
            if path == "verify" && (400...499).contains(http.statusCode) { throw AccountFailure.invalidCode }
            if path == "signup" || path == "resend", (400...499).contains(http.statusCode) {
                throw AccountFailure.registrationUnavailable
            }
            if path == "token" && http.statusCode == 400 { throw AccountFailure.invalidCredentials }
            throw AccountFailure.unavailable
        }
    }
}

/// Storage contains only the cloud session (including the rotating refresh token),
/// never passwords, OTP codes or productivity records.
protocol AccountSessionStore {
    func load() throws -> AccountSession?
    func save(_ session: AccountSession) throws
    func clear() throws
}

struct KeychainAccountSessionStore: AccountSessionStore {
    let namespace: String
    // Optional isolated keychain for native tests. Production uses macOS's
    // existing protected login keychain (no change to ACLs or access groups).
    private let keychain: SecKeychain?
    init(namespace: String, keychain: SecKeychain? = nil) {
        self.namespace = namespace
        self.keychain = keychain
    }

    // Keep service stable and friendly; scope each account item to its project.
    // The full old service is used only to find and atomically migrate v1.
    static let service = "Focuselle"
    var accountKey: String {
        "session-v2-" + SHA256.hash(data: Data(namespace.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static var displayLabel: String {
        Locale.preferredLanguages.first?.hasPrefix("ru") == true
            ? "Focuselle — вход в аккаунт" : "Focuselle — account sign-in"
    }

    private func query(legacy: Bool, adding: Bool = false) -> [String: Any] {
        var params: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacy ? namespace : Self.service,
            kSecAttrAccount as String: legacy ? "session-v1" : accountKey,
            kSecAttrSynchronizable as String: false
        ]
        if let keychain {
            if adding { params[kSecUseKeychain as String] = keychain }
            else { params[kSecMatchSearchList as String] = [keychain] }
        }
        let context = LAContext(); context.interactionNotAllowed = true
        params[kSecUseAuthenticationContext as String] = context
        return params
    }

    private func read(legacy: Bool) throws -> AccountSession? {
        var params = query(legacy: legacy)
        params[kSecReturnData as String] = true
        params[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(params as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data,
              let session = try? JSONDecoder().decode(AccountSession.self, from: bytes),
              let refresh = session.refreshToken, !refresh.isEmpty else { throw AccountFailure.secureStore }
        return session
    }

    private var migrationAttributes: [String: Any] {
        [kSecAttrService as String: Self.service,
         kSecAttrAccount as String: accountKey,
         kSecAttrLabel as String: Self.displayLabel]
    }

    func load() throws -> AccountSession? {
        if let current = try read(legacy: false) { return current }
        guard let old = try read(legacy: true) else { return nil }
        // Rename the existing item in one Keychain operation. No copied tokens,
        // new ACL, or deletion of the only valid session. If macOS refuses the
        // rename, keep the old session usable and retry at the next save/load.
        let status = SecItemUpdate(query(legacy: true) as CFDictionary, migrationAttributes as CFDictionary)
        if status == errSecDuplicateItem || status == errSecItemNotFound {
            // Another instance may have migrated/rotated the session while
            // this one read the legacy item. Prefer the verified new record.
            if let current = try read(legacy: false) { return current }
        }
        return old
    }

    func save(_ session: AccountSession) throws {
        let bytes = try JSONEncoder().encode(session)
        let attributes: [String: Any] = [kSecValueData as String: bytes,
                                         kSecAttrLabel as String: Self.displayLabel]
        var status = SecItemUpdate(query(legacy: false) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            // Save and rename the old item atomically, including rotating tokens.
            let migration = migrationAttributes.merging(attributes) { _, value in value }
            status = SecItemUpdate(query(legacy: true) as CFDictionary, migration as CFDictionary)
            if status == errSecItemNotFound {
                var params = query(legacy: false, adding: true)
                params.merge(attributes) { _, value in value }
                status = SecItemAdd(params as CFDictionary, nil)
            } else if status != errSecSuccess {
                // A concurrent migration may have won. Prefer the new item;
                // do not overwrite an existing legacy copy if it has moved.
                let current = SecItemUpdate(query(legacy: false) as CFDictionary, attributes as CFDictionary)
                if current == errSecItemNotFound {
                    status = SecItemUpdate(query(legacy: true) as CFDictionary, attributes as CFDictionary)
                } else { status = current }
            }
        }
        guard status == errSecSuccess else { throw AccountFailure.secureStore }
    }

    func clear() throws {
        // Remove the old location first so a partial logout cannot restore
        // a legacy session after deleting the current item.
        for legacy in [true, false] {
            let status = SecItemDelete(query(legacy: legacy) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw AccountFailure.secureStore }
        }
    }
}


/// One app-process external OAuth attempt. No callback or verifier is written to
/// disk or logs; Supabase PKCE binds the returned code to its specific attempt.
/// Only an active request may accept a callback, and malformed URLs leave it pending.
@MainActor
final class ExternalOAuthCallback {
    static let shared = ExternalOAuthCallback()
    private var pending: (id: UUID, continuation: CheckedContinuation<URL, Error>)?
    private var deadline: Task<Void, Never>?

    var isPending: Bool { pending != nil }

    func authenticate(_ url: URL, timeout: Duration = .seconds(300),
                      open: (URL) -> Bool) async throws -> URL {
        try Task.checkCancellation()
        guard pending == nil else { throw AccountFailure.oauthCallback }
        let id = UUID()
        let callback = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                pending = (id, continuation)
                deadline = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) }
                    catch { return }
                    self?.finish(id: id, .failure(AccountFailure.oauthCallback))
                }
                if !open(url) { finish(id: id, .failure(AccountFailure.oauthCallback)) }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.finish(id: id, .failure(CancellationError())) }
        })
        try Task.checkCancellation()
        return callback
    }

    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard let id = pending?.id,
              (try? SupabaseAuthClient.OAuthAttempt.code(from: url)) != nil else { return false }
        finish(id: id, .success(url))
        return true
    }

    private func finish(id: UUID, _ result: Result<URL, Error>) {
        guard let active = pending, active.id == id else { return }
        pending = nil; deadline?.cancel(); deadline = nil
        active.continuation.resume(with: result)
    }
}
