import Foundation

/// Wire fields use integral server epoch seconds (not the device wall clock).
enum ProEntitlementStatus: String, Codable, CaseIterable, Equatable {
    case free, active, expired, revoked, pending
}

struct ProEntitlementResponse: Codable, Equatable {
    let accountID: String
    let status: ProEntitlementStatus
    let expiresAt: Int64?
    let checkedAt: Int64

    enum CodingKeys: String, CodingKey {
        case accountID = "account_id"
        case status
        case expiresAt = "expires_at"
        case checkedAt = "checked_at"
    }

    init(accountID: String, status: ProEntitlementStatus, expiresAt: Int64?, checkedAt: Int64) {
        self.accountID = accountID; self.status = status; self.expiresAt = expiresAt; self.checkedAt = checkedAt
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try fields.decode(String.self, forKey: .accountID)
        status = try fields.decode(ProEntitlementStatus.self, forKey: .status)
        guard fields.contains(.expiresAt) else { throw ProEntitlementFailure.invalid }
        expiresAt = try fields.decodeIfPresent(Int64.self, forKey: .expiresAt)
        checkedAt = try fields.decode(Int64.self, forKey: .checkedAt)
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(accountID, forKey: .accountID)
        try fields.encode(status, forKey: .status)
        if let expiresAt { try fields.encode(expiresAt, forKey: .expiresAt) }
        else { try fields.encodeNil(forKey: .expiresAt) }
        try fields.encode(checkedAt, forKey: .checkedAt)
    }
}

enum ProEntitlementFailure: Error, Equatable {
    case invalid, unavailable, authenticationRequired
}

/// A server-proven, account-bound lease. Keep only in memory, never encode the
/// verified result as a durable entitlement. Use monotonic uptime so the
/// device wall clock cannot keep a previously verified entitlement active.
struct ProEntitlement: Equatable {
    static let maximumLease: TimeInterval = 5 * 60
    let accountID: String
    let status: ProEntitlementStatus
    let expiresAt: Date?
    let checkedAt: Date
    let verifiedAt: TimeInterval
    let verifiedUntil: TimeInterval
    let verifiedWallAt: Date
    let verifiedWallUntil: Date

    init(response: ProEntitlementResponse,
         expectedAccountID: String,
         receivedUptime: TimeInterval = ProcessInfo.processInfo.systemUptime,
         receivedWall: Date = Date(),
         elapsed: TimeInterval = 0,
         sessionRemaining: TimeInterval = ProEntitlement.maximumLease) throws {
        guard let expected = UUID(uuidString: expectedAccountID),
              UUID(uuidString: response.accountID) == expected,
              (1...7_258_118_400).contains(response.checkedAt),
              receivedUptime.isFinite, receivedUptime >= 0,
              receivedWall.timeIntervalSince1970.isFinite,
              elapsed.isFinite, elapsed >= 0, sessionRemaining.isFinite, sessionRemaining >= 0 else { throw ProEntitlementFailure.invalid }
        switch response.status {
        case .free, .revoked:
            guard response.expiresAt == nil else { throw ProEntitlementFailure.invalid }
        case .active, .pending, .expired:
            guard let expiry = response.expiresAt, (1...7_258_118_400).contains(expiry),
                  (response.status == .expired ? expiry <= response.checkedAt : expiry > response.checkedAt)
            else { throw ProEntitlementFailure.invalid }
        }
        accountID = expected.uuidString.lowercased()
        status = response.status
        expiresAt = response.expiresAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        checkedAt = Date(timeIntervalSince1970: TimeInterval(response.checkedAt))
        verifiedAt = receivedUptime
        // SQL floors its clock to the whole second. Subtract that second and
        // elapsed request time, erring toward earlier revocation/expiration.
        let remaining = response.status == .active
            ? max(0, min(min(Self.maximumLease, TimeInterval((response.expiresAt ?? 0) - response.checkedAt - 1)) - elapsed, sessionRemaining))
            : 0
        verifiedUntil = receivedUptime + remaining
        verifiedWallAt = receivedWall
        verifiedWallUntil = receivedWall.addingTimeInterval(remaining)
    }

    func isActive(for expectedAccountID: String, atUptime now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                  atWallTime wall: Date = Date()) -> Bool {
        guard let expected = UUID(uuidString: expectedAccountID), expected.uuidString.lowercased() == accountID,
              status == .active, let expiresAt, expiresAt > checkedAt, now.isFinite,
              now >= verifiedAt, now < verifiedUntil, wall >= verifiedWallAt, wall < verifiedWallUntil else { return false }
        return verifiedUntil - verifiedAt <= Self.maximumLease &&
               verifiedUntil - verifiedAt <= expiresAt.timeIntervalSince(checkedAt) - 1
    }
}

final class ProEntitlementClient {
    private let project: SupabaseProject
    private let network: URLSession

    init(project: SupabaseProject, protocolClasses: [AnyClass]? = nil) {
        self.project = project
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        if let protocolClasses { config.protocolClasses = protocolClasses }
        network = URLSession(configuration: config, delegate: AccountRedirectGuard(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    /// Caller must discard any existing lease on logout, request failure or
    /// account change, and ignore responses from a superseded account task.
    func fetch(session: AccountSession) async throws -> ProEntitlement {
        guard !session.isExpired, session.expiresAt.isFinite, UUID(uuidString: session.account.id) != nil,
              !session.token.isEmpty, session.token.utf8.count <= 32_768,
              session.token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ProEntitlementFailure.authenticationRequired }
        let url = project.origin.appendingPathComponent("rest/v1/rpc/focuselle_pro_entitlement")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        request.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let started = ProcessInfo.processInfo.systemUptime
        let (bytes, response) = try await network.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url,
              http.statusCode == 200, http.mimeType == "application/json",
              response.expectedContentLength < 0 || response.expectedContentLength <= 8192 else {
            bytes.task.cancel()
            throw ProEntitlementFailure.unavailable
        }
        var data = Data()
        for try await byte in bytes {
            guard !Task.isCancelled, data.count < 8192 else {
                bytes.task.cancel()
                throw ProEntitlementFailure.invalid
            }
            data.append(byte)
        }
        let current = ProcessInfo.processInfo.systemUptime, wall = Date()
        let remaining = session.expiresAt - wall.timeIntervalSince1970
        guard remaining > 0 else { throw ProEntitlementFailure.authenticationRequired }
        let value = try JSONDecoder().decode(ProEntitlementResponse.self, from: data)
        return try ProEntitlement(response: value, expectedAccountID: session.account.id,
                                  receivedUptime: current, receivedWall: wall, elapsed: max(0, current - started),
                                  sessionRemaining: remaining)
    }
}

/// Available only with an explicit test switch. Never grants access to Pro.
struct ProTestCheckout {
    struct Result: Decodable {
        let payment: String
        let status: String
        let test: Bool
        let url: URL?
    }

    static func send(project: SupabaseProject, session: AccountSession, order: UUID,
                     payment: String?, transport: URLSession? = nil) async throws -> Result {
        guard !session.isExpired else { throw ProEntitlementFailure.authenticationRequired }
        let endpoint = project.origin.appendingPathComponent("functions/v1/pro-checkout-test")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        request.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = ["order": order.uuidString.lowercased()]
        body["payment"] = payment
        request.httpBody = try JSONEncoder().encode(body)
        let client = transport ?? URLSession(configuration: .ephemeral, delegate: AccountRedirectGuard(), delegateQueue: nil)
        defer { if transport == nil { client.finishTasksAndInvalidate() } }
        let (data, response) = try await client.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == endpoint, data.count <= 8192
        else { throw ProEntitlementFailure.unavailable }
        let result = try JSONDecoder().decode(Result.self, from: data)
        guard result.test, !result.payment.isEmpty, payment == nil || result.payment == payment,
              ["pending", "succeeded", "canceled", "refunded"].contains(result.status) else {
            throw ProEntitlementFailure.invalid
        }
        if payment == nil && result.status == "pending" {
            guard let url = result.url, url.scheme == "https", url.host == "yoomoney.ru",
                  url.port == nil, url.user == nil, url.password == nil else { throw ProEntitlementFailure.invalid }
        }
        return result
    }
}

/// Live billing contract. The release gate stays false until merchant approval,
/// real server integration including receipts, and signed native QA.
struct ProBillingSnapshot: Codable, Equatable {
    let account: String
    let test: Bool
    let active: Bool
    let expiresAt: Int64?
    let autoRenew: Bool
    let nextCharge: Int64?
    let amount: String
    let currency: String
    let terms: String
    let checkoutAvailable: Bool
    let pending: Bool
    let checkoutURL: URL?
    let reconciliationRequired: Bool?

    var expiryDate: Date? { expiresAt.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    var renewalDate: Date? { nextCharge.map { Date(timeIntervalSince1970: Double($0) / 1000) } }

    func validated(accountID: String) throws -> Self {
        guard UUID(uuidString: accountID) != nil,
              UUID(uuidString: account) == UUID(uuidString: accountID), !test,
              amount == "249.00", currency == "RUB", terms == ProBillingClient.terms,
              expiresAt.map({ (1_577_836_800_000...7_258_118_400_000).contains($0) }) ?? !active,
              !active || expiresAt != nil,
              autoRenew ? (expiresAt != nil && nextCharge == expiresAt) : nextCharge == nil
        else { throw ProEntitlementFailure.invalid }
        if let url = checkoutURL {
            guard checkoutAvailable, pending, url.scheme == "https",
                  ["yoomoney.ru", "yookassa.ru"].contains(url.host ?? ""),
                  url.port == nil, url.user == nil, url.password == nil
            else { throw ProEntitlementFailure.invalid }
        }
        return self
    }
}

struct ProBillingClient {
    static let terms = "focuselle_pro_monthly_v2"
    static let releaseEnabled = false
    enum Action: String { case status, checkout, cancel, refresh }
    static func send(project: SupabaseProject, session: AccountSession, action: Action,
                     consent: Bool = false, transport: URLSession? = nil) async throws -> ProBillingSnapshot {
        guard !session.isExpired, UUID(uuidString: session.account.id) != nil,
              !session.token.isEmpty, session.token.utf8.count <= 32_768,
              session.token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ProEntitlementFailure.authenticationRequired }
        let endpoint = project.origin.appendingPathComponent("functions/v1/pro-billing")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        request.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        var body: [String: Any] = ["action": action.rawValue]
        if action == .checkout { body["consent"] = consent; body["terms"] = Self.terms }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let client = transport ?? URLSession(configuration: .ephemeral, delegate: AccountRedirectGuard(), delegateQueue: nil)
        defer { if transport == nil { client.finishTasksAndInvalidate() } }
        let (data, response) = try await client.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == endpoint, data.count <= 8192
        else { throw ProEntitlementFailure.unavailable }
        return try JSONDecoder().decode(ProBillingSnapshot.self, from: data).validated(accountID: session.account.id)
    }
}
