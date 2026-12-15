import Foundation

// Standalone probe protocol. No database and no production AppState dependency.
struct BridgeState {
    let session: String
    private(set) var sequence: Int = 0
    private(set) var domain: String?
    private(set) var deadline: Double?
    static let lifetime: Double = 10
    static let statuses: Set<String> = ["domain", "disabled", "unknown", "inactive", "unavailable",
                                        "noAccess", "navigating", "unsupported", "excluded"]

    mutating func accept(_ data: Data, wallMilliseconds: Double, monotonic: Double) throws -> String {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(value.keys).isSubset(of: ["version", "type", "session", "sequence", "status", "observedAt", "domain"]),
              let version = value["version"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(), version.doubleValue == 1,
              value["type"] as? String == "snapshot", value["session"] as? String == session,
              let number = value["sequence"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue.rounded() == number.doubleValue,
              number.doubleValue > Double(sequence), number.doubleValue <= 9_007_199_254_740_991,
              let status = value["status"] as? String, Self.statuses.contains(status),
              let observed = value["observedAt"] as? NSNumber, CFGetTypeID(observed) != CFBooleanGetTypeID(),
              observed.doubleValue.isFinite else { throw Failure.invalidMessage }
        let age = (wallMilliseconds - observed.doubleValue) / 1000
        guard age >= -2, age < Self.lifetime else { throw Failure.invalidMessage }
        let nextDomain: String?
        if status == "domain" {
            guard let host = value["domain"] as? String, Self.validHostname(host) else { throw Failure.invalidMessage }
            nextDomain = host
        } else {
            guard value["domain"] == nil else { throw Failure.invalidMessage }
            nextDomain = nil
        }
        sequence = number.intValue
        domain = nextDomain
        deadline = nextDomain == nil ? nil : monotonic + Self.lifetime - max(0, age)
        return status
    }

    mutating func expire(monotonic: Double) -> Bool {
        guard let deadline, monotonic >= deadline else { return false }
        clear()
        return true
    }

    mutating func clear() { domain = nil; deadline = nil }

    static func validHostname(_ host: String) -> Bool {
        guard host.utf8.count <= 253, host.contains("."),
              host.range(of: "^[0-9.]+$", options: .regularExpression) == nil else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            $0.range(of: "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil
        }
    }
    enum Failure: Error { case invalidMessage }
}
