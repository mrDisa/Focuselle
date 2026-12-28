import Foundation
import Combine

struct AccountIdentity: Codable, Equatable {
    let id: String
    let username: String
}

struct AccountSession: Codable, Equatable {
    let token: String
    let expiresAt: TimeInterval
    let account: AccountIdentity
    var isExpired: Bool { expiresAt <= Date().timeIntervalSince1970 }
}

enum AccountFailure: Error, Equatable {
    case unavailable, invalidCredentials, usernameUnavailable, invalidSession, tryLater
    var textKey: String {
        switch self {
        case .unavailable: "accountUnavailable"
        case .invalidCredentials: "accountInvalidCredentials"
        case .usernameUnavailable: "accountUsernameUnavailable"
        case .invalidSession: "accountInvalidSession"
        case .tryLater: "accountTryLater"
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

private final class AccountRedirectGuard: NSObject, URLSessionTaskDelegate {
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

/// Test sessions live in memory only. Passwords and tokens are never written to
/// preferences, the activity database, or exported planner records.
@MainActor
final class AccountController: ObservableObject {
    let configuration: AccountConfiguration?
    private let client: AccountClient?
    @Published private(set) var session: AccountSession?
    @Published private(set) var busy = false
    @Published private(set) var failure: AccountFailure?

    init(configuration: AccountConfiguration?) {
        self.configuration = configuration
        client = configuration.map(AccountClient.init)
    }

    func authenticate(username: String, password: String, register: Bool) async {
        guard let client, !busy, session == nil else { return }
        busy = true; failure = nil
        defer { busy = false }
        do { session = try await client.authenticate(.init(username: username, password: password), register: register) }
        catch let error as AccountFailure { failure = error }
        catch { failure = .unavailable }
    }

    func refresh() async {
        guard let client, let current = session, !busy else { return }
        if current.isExpired { session = nil; failure = .invalidSession; return }
        busy = true
        defer { busy = false }
        do {
            let identity = try await client.profile(token: current.token)
            guard identity == current.account else {
                session = nil; failure = .invalidSession; return
            }
            failure = nil
        } catch let error as AccountFailure {
            if error == .invalidSession { session = nil }
            failure = error
        } catch is CancellationError {
            // Leaving settings cancels its refresh task, not the existing session.
        } catch { failure = .unavailable }
    }

    func logout() async {
        guard let client, let current = session, !busy else { return }
        busy = true; failure = nil
        defer { busy = false }
        do {
            try await client.logout(token: current.token)
            session = nil
        } catch let error as AccountFailure {
            if error == .invalidSession { session = nil }
            failure = error
        } catch { failure = .unavailable }
    }

    func clearFailure() { failure = nil }
}
