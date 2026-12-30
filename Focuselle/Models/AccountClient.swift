import Foundation
import Combine
import CoreGraphics

struct AccountIdentity: Codable, Equatable {
    let id: String
    let username: String
    let provider: String?
    let pictureURL: URL?
    /// Supabase Auth account creation time, not the most recent sign-in.
    let registeredAt: Date?
    // Display-only provider handle. Never a login credential or account key.
    let providerNickname: String?
    init(id: String, username: String, provider: String? = nil, pictureURL: URL? = nil, registeredAt: Date? = nil, providerNickname:String? = nil) {
        self.id = id; self.username = username; self.provider = provider
        self.pictureURL = provider == TelegramLoginProvider.official.rawValue ? TelegramAvatarURL.validated(pictureURL?.absoluteString) : nil
        self.registeredAt = registeredAt
        let nick=providerNickname?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        self.providerNickname = TelegramLoginProvider.matches(provider) && (1...32).contains(nick.utf8.count)
            && nick.utf8.allSatisfy{(65...90).contains($0)||(97...122).contains($0)||(48...57).contains($0)||$0==95} ? nick:nil
    }
}

struct AccountSession: Codable, Equatable {
    let token: String
    let expiresAt: TimeInterval
    let account: AccountIdentity
    let refreshToken: String?
    init(token: String, expiresAt: TimeInterval, account: AccountIdentity, refreshToken: String? = nil) {
        self.token = token; self.expiresAt = expiresAt; self.account = account; self.refreshToken = refreshToken
    }
    var isExpired: Bool { expiresAt <= Date().timeIntervalSince1970 }
}

enum AccountFailure: Error, Equatable {
    case unavailable, invalidCredentials, usernameUnavailable, invalidSession, tryLater
    case emailNotConfirmed, invalidCode, weakPassword, registrationUnavailable, secureStore, logoutOffline, oauthCallback, oauthDenied, oauthExpired
    var textKey: String {
        switch self {
        case .unavailable: "accountUnavailable"
        case .invalidCredentials: "accountInvalidCredentials"
        case .usernameUnavailable: "accountUsernameUnavailable"
        case .invalidSession: "accountInvalidSession"
        case .tryLater: "accountTryLater"
        case .emailNotConfirmed: "accountEmailNotConfirmed"
        case .invalidCode: "accountInvalidCode"
        case .weakPassword: "accountWeakPassword"
        case .registrationUnavailable: "accountRegistrationUnavailable"
        case .secureStore: "accountSecureStoreFailure"
        case .logoutOffline: "accountLogoutOffline"
        case .oauthCallback: "accountOAuthFailure"
        case .oauthDenied: "accountOAuthDenied"
        case .oauthExpired: "accountOAuthExpired"
        }
    }
}

struct AccountCredentials: Encodable {
    let username: String
    let password: String
    static func valid(username: String, password: String) -> Bool {
        (3...32).contains(username.utf8.count) &&
        username.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 } &&
        password.unicodeScalars.count >= 12 && password.utf8.count <= 128
    }
}

/// Deliberately limited to an explicitly enabled test server. No endpoint is
/// configured in release builds. Never send credentials to a configurable URL.
struct AccountConfiguration: Equatable {
    let port: UInt16
    static func development(_ environment: [String: String]) -> Self? {
        guard let raw = environment["FOCUS_ACCOUNT_TEST_PORT"], let port = UInt16(raw), port != 0 else { return nil }
        return Self(port: port)
    }
    var origin: URL { URL(string: "http://127.0.0.1:\(port)")! }
}

final class AccountRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class AccountClient {
    let configuration: AccountConfiguration
    private let network: URLSession

    init(configuration: AccountConfiguration) {
        self.configuration = configuration
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        network = URLSession(configuration: config, delegate: AccountRedirectGuard(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    func authenticate(_ credentials: AccountCredentials, register: Bool) async throws -> AccountSession {
        guard AccountCredentials.valid(username: credentials.username, password: credentials.password) else {
            throw AccountFailure.invalidCredentials
        }
        let data = try await request(register ? "register" : "login", body: JSONEncoder().encode(credentials))
        guard let result = try? JSONDecoder().decode(AccountSession.self, from: data),
              !result.isExpired, !result.account.id.isEmpty,
              result.account.username == credentials.username, result.token.utf8.count == 43,
              result.token.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw AccountFailure.unavailable
        }
        return result
    }

    func profile(token: String) async throws -> AccountIdentity {
        let data = try await request("account", method: "GET", token: token)
        guard let account = try? JSONDecoder().decode(AccountIdentity.self, from: data) else {
            throw AccountFailure.unavailable
        }
        return account
    }

    func logout(token: String) async throws {
        struct Response: Decodable { let ok: Bool }
        let data = try await request("logout", token: token)
        guard (try? JSONDecoder().decode(Response.self, from: data))?.ok == true else {
            throw AccountFailure.unavailable
        }
    }

    private func request(_ path: String, method: String = "POST", body: Data? = nil, token: String? = nil) async throws -> Data {
        var request = URLRequest(url: configuration.origin.appendingPathComponent("v1").appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let response: (Data, URLResponse)
        do { response = try await network.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw AccountFailure.unavailable
        }
        guard let http = response.1 as? HTTPURLResponse, http.url == request.url,
              response.0.count <= 16_384 else { throw AccountFailure.unavailable }
        switch http.statusCode {
        case 200...201: return response.0
        case 400: throw AccountFailure.invalidCredentials
        case 401: throw token == nil ? AccountFailure.invalidCredentials : AccountFailure.invalidSession
        case 409: throw AccountFailure.usernameUnavailable
        case 429: throw AccountFailure.tryLater
        default: throw AccountFailure.unavailable
        }
    }
}

/// Local test accounts use in-memory tokens only; configured cloud accounts
/// persist server sessions in a project-specific macOS Keychain item.
@MainActor
final class AccountController: ObservableObject {
    let configuration: AccountConfiguration?
    let project: SupabaseProject?
    private let client: AccountClient?
    private let cloud: SupabaseAuthClient?
    private let store: AccountSessionStore?
    private let avatarClient: TelegramAvatarClient?
    private struct AvatarSource: Equatable {
        enum Kind: Equatable { case cdn(URL), bot }
        let accountID: String
        let kind: Kind
    }
    private var avatarRequestToken: String?
    private let avatarCooldown: TimeInterval
    private var avatarSource: AvatarSource?
    private var avatarTask: Task<Void, Never>?
    private var avatarGeneration = 0
    private var avatarLastAttempt = Date.distantPast
    @Published private(set) var avatar: CGImage?
    private var restored = false
    @Published private(set) var session: AccountSession?
    @Published private(set) var busy = false
    @Published private(set) var failure: AccountFailure?
    @Published private(set) var confirmationEmail: String?
    @Published private(set) var offline = false
    @Published private(set) var persistent = true
    @Published private(set) var resendNotice = false

    var isCloud: Bool { project != nil }
    var telegramAvailable: Bool { project?.telegramEnabled == true || project?.telegramBotEnabled == true }
    var telegramBotAvailable: Bool { project?.telegramBotEnabled == true }
    var officialTelegramAvailable: Bool { project?.telegramEnabled == true }
    var available: Bool { isCloud || configuration != nil }
    var menuDetailKey: String {
        guard session != nil else { return "accountLocal" }
        if offline { return "accountOffline" }
        return isCloud ? "accountCloudSignedIn" : "accountTestMode"
    }

    init(configuration: AccountConfiguration?, project: SupabaseProject? = nil,
         cloudClient: SupabaseAuthClient? = nil, sessionStore: AccountSessionStore? = nil,
         avatarClient: TelegramAvatarClient? = nil, avatarCooldown: TimeInterval = 60) {
        self.project = project
        self.configuration = project == nil ? configuration : nil
        client = self.configuration.map(AccountClient.init)
        cloud = project.map { cloudClient ?? SupabaseAuthClient(project: $0) }
        store = project.map { sessionStore ?? KeychainAccountSessionStore(namespace: $0.namespace) }
        self.avatarClient = project.map { _ in avatarClient ?? TelegramAvatarClient() }
        self.avatarCooldown = avatarCooldown
    }

    func restore() async {
        guard !restored, let store, !busy else { return }
        restored = true
        do {
            session = try store.load()
            if session != nil {
                offline = true // not yet verified by the server
                await refresh()
            }
        } catch { failure = .secureStore; persistent = false; restored = false }
    }

    func restoreOrRefresh() async {
        if restored || !isCloud { await refresh() }
        else { await restore() }
    }

    func authenticate(username: String, password: String, register: Bool) async {
        guard available, !busy, session == nil else { return }
        busy = true; failure = nil; resendNotice = false
        defer { busy = false }
        let identity = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let cloud {
                if register {
                    let registration = try await cloud.signUp(email: identity, password: password)
                    try Task.checkCancellation()
                    switch registration {
                    case .confirmationRequired: confirmationEmail = identity
                    case .session(let new): accept(new)
                    }
                } else {
                    let new = try await cloud.signIn(email: identity, password: password)
                    try Task.checkCancellation(); accept(new)
                }
            } else if let client {
                let new = try await client.authenticate(.init(username: identity, password: password), register: register)
                try Task.checkCancellation(); session = new
            }
        } catch is CancellationError {
            // The user left the sign-in page; do not activate a late session.
        } catch let error as AccountFailure {
            if Task.isCancelled { return }
            if isCloud && error == .emailNotConfirmed { confirmationEmail = identity }
            failure = error
        } catch { failure = .unavailable }
    }

    func signInWithTelegram(provider: TelegramLoginProvider? = nil, openNativeBrowser: (URL) -> Bool = { _ in false }, openBrowser: (URL, String) async throws -> URL) async {
        guard let cloud, telegramAvailable, !busy, session == nil else { return }
        busy = true; failure = nil
        defer { busy = false }
        do {
            let attempt = try cloud.startTelegram(provider: provider)
            let selected = provider ?? project?.primaryTelegramProvider
            let callback: URL
            if selected == .bot {
                callback = try await cloud.pollTelegramBot(attempt, openBrowser: openNativeBrowser)
            } else {
                callback = try await openBrowser(attempt.authorizationURL, SupabaseAuthClient.OAuthAttempt.callbackScheme)
            }
            try Task.checkCancellation()
            let new = try await cloud.finishTelegram(attempt, callback: callback)
            try Task.checkCancellation(); accept(new)
        } catch is CancellationError {
            // User canceled the system authentication session.
        } catch let error as AccountFailure { if !Task.isCancelled { failure = error } }
        catch { if !Task.isCancelled { failure = .oauthCallback } }
    }

    func confirm(code: String) async {
        guard let cloud, let email = confirmationEmail, !busy else { return }
        busy = true; failure = nil; resendNotice = false
        defer { busy = false }
        do {
            let new = try await cloud.verify(email: email, code: code)
            try Task.checkCancellation(); accept(new)
        } catch is CancellationError {}
        catch let error as AccountFailure { if !Task.isCancelled { failure = error } }
        catch { failure = .unavailable }
    }

    func resendConfirmation() async {
        guard let cloud, let email = confirmationEmail, !busy else { return }
        busy = true; failure = nil; resendNotice = false
        defer { busy = false }
        do { try await cloud.resend(email: email); try Task.checkCancellation(); resendNotice = true }
        catch is CancellationError {}
        catch let error as AccountFailure { if !Task.isCancelled { failure = error } }
        catch { failure = .unavailable }
    }

    func cancelConfirmation() {
        confirmationEmail = nil; resendNotice = false; failure = nil
    }

    private func accept(_ new: AccountSession) {
        session = new; offline = false; confirmationEmail = nil; failure = nil; restored = true
        if let store {
            do { try store.save(new); persistent = true }
            catch {
                // Refuse to fall back to preferences. Remove stale rotating refresh
                // credentials if possible; current verified session can work in RAM.
                try? store.clear()
                persistent = false; failure = .secureStore
            }
        }
        updateAvatar(new)
    }

    private func clearAvatar() {
        avatarGeneration += 1
        avatarTask?.cancel(); avatarTask = nil
        avatarSource = nil; avatarRequestToken = nil; avatarLastAttempt = .distantPast; avatar = nil
    }

    /// Only call after a server-verified session/profile. Photos remain an
    /// in-memory decoration, never a credential or a productivity export.
    private func updateAvatar(_ verified: AccountSession) {
        let identity = verified.account
        guard let client = avatarClient else { clearAvatar(); return }
        let source: AvatarSource
        if identity.provider == TelegramLoginProvider.bot.rawValue, project != nil {
            source = AvatarSource(accountID: identity.id, kind: .bot)
        } else if identity.provider == TelegramLoginProvider.official.rawValue,
                  let url = TelegramAvatarURL.validated(identity.pictureURL?.absoluteString) {
            source = AvatarSource(accountID: identity.id, kind: .cdn(url))
        } else { clearAvatar(); return }
        if avatarSource != source {
            clearAvatar()
            avatarSource = source
        }
        // Refresh-token rotation can invalidate the in-flight avatar request.
        // Keep only the same identity's existing photo; discard older responses.
        if source.kind == .bot && avatarRequestToken != nil && avatarRequestToken != verified.token {
            avatarGeneration += 1
            avatarTask?.cancel(); avatarTask = nil; avatarRequestToken = nil
            avatarLastAttempt = .distantPast
        }
        // Debounce duplicate UI activation/profile requests; use no disk cache.
        guard avatarTask == nil, Date().timeIntervalSince(avatarLastAttempt) >= avatarCooldown else { return }
        avatarLastAttempt = Date()
        let generation = avatarGeneration
        let project = self.project
        if source.kind == .bot { avatarRequestToken = verified.token }
        avatarTask = Task { [weak self] in
            let result: TelegramAvatarClient.BotResult
            switch source.kind {
            case .cdn(let url):
                // A failed CDN fetch keeps the same previously validated URL.
                if let image = await client.fetch(url) { result = .photo(image) }
                else { result = .unavailable }
            case .bot:
                guard let project else { return }
                result = await client.fetchBot(project: project, session: verified)
            }
            guard !Task.isCancelled, let self,
                  self.avatarGeneration == generation, self.avatarSource == source else { return }
            self.avatarTask = nil
            // The token is checked against the currently verified session before
            // applying a bot result; no late request can restore a signed-out photo.
            if source.kind == .bot && self.session?.token != verified.token { return }
            switch result {
            case .photo(let image): self.avatar = image
            case .missing, .unauthorized: self.avatar = nil
            case .unavailable: break // same account/source only, including offline
            }
        }
    }

    func refresh() async {
        guard let current = session, !busy else { return }
        if !isCloud && current.isExpired { session = nil; failure = .invalidSession; return }
        busy = true
        defer { busy = false }
        do {
            if let cloud {
                if current.expiresAt <= Date().timeIntervalSince1970 + 60 {
                    accept(try await cloud.refresh(current))
                } else {
                    do {
                        let identity = try await cloud.profile(token: current.token, provider: current.account.provider ?? "email")
                        guard identity.id == current.account.id else { throw AccountFailure.invalidSession }
                        if identity != current.account {
                            accept(AccountSession(token: current.token, expiresAt: current.expiresAt,
                                                  account: identity, refreshToken: current.refreshToken))
                        } else {
                            updateAvatar(current)
                        }
                        offline = false
                        if persistent { failure = nil }
                    } catch AccountFailure.invalidSession {
                        // An access token may have expired or been revoked server-side.
                        // Exactly one refresh attempt, serialized by busy.
                        accept(try await cloud.refresh(current))
                    }
                }
            } else if let client {
                let identity = try await client.profile(token: current.token)
                guard identity == current.account else { throw AccountFailure.invalidSession }
                failure = nil
            }
        } catch let error as AccountFailure {
            if error == .invalidSession || error == .emailNotConfirmed {
                do { try store?.clear(); session = nil; clearAvatar(); offline = false; failure = .invalidSession }
                catch { offline = true; failure = .secureStore; persistent = false }
            } else {
                if isCloud { offline = true }
                failure = error
            }
        } catch is CancellationError {
            // Leaving settings cancels its refresh task, not the existing session.
        } catch { if isCloud { offline = true }; failure = .unavailable }
    }

    func logout() async {
        guard let current = session, !busy else { return }
        busy = true; failure = nil
        defer { busy = false }
        if let cloud {
            // Clear secure local storage before claiming sign-out. Do not silently
            // restore a cached credential after a failed deletion.
            do { try store?.clear() }
            catch { failure = .secureStore; persistent = false; return }
            session = nil; clearAvatar(); offline = false; confirmationEmail = nil; persistent = true
            do {
                if current.isExpired {
                    let renewed = try await cloud.refresh(current)
                    try await cloud.logout(token: renewed.token)
                } else {
                    do { try await cloud.logout(token: current.token) }
                    catch AccountFailure.invalidSession {
                        // An access token rejection alone does not establish that
                        // its refresh token was revoked. Try it once before saying
                        // the server session is gone.
                        let renewed = try await cloud.refresh(current)
                        try await cloud.logout(token: renewed.token)
                    }
                }
            } catch AccountFailure.invalidSession {
                // Refresh credential no longer valid; local storage is gone.
            } catch { failure = .logoutOffline }
        } else if let client {
            do { try await client.logout(token: current.token); session = nil }
            catch let error as AccountFailure {
                if error == .invalidSession { session = nil }
                failure = error
            } catch { failure = .unavailable }
        }
    }

    func clearFailure() { failure = nil }
}
