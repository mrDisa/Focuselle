import Foundation

@main struct ProEntitlementTests {
    private static let a = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private static let b = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    private static let checked: Int64 = 1_800_000_000
    private static let wall = Date(timeIntervalSince1970: 1_800_000_000)
    private static func fail(_ name: String) -> Never { fatalError("FAIL " + name) }
    private static func value(_ status: ProEntitlementStatus, _ expiry: Int64?,
                              account: String = a, elapsed: TimeInterval = 0.1,
                              sessionRemaining: TimeInterval = 300) throws -> ProEntitlement {
        let response = ProEntitlementResponse(accountID: account, status: status, expiresAt: expiry, checkedAt: checked)
        return try ProEntitlement(response: response, expectedAccountID: a,
                                  receivedUptime: 10, receivedWall: wall, elapsed: elapsed,
                                  sessionRemaining: sessionRemaining)
    }

    static func main() throws {
        let active = try value(.active, checked + 3600)
        precondition(active.isActive(for: a, atUptime: 11, atWallTime: wall.addingTimeInterval(1)))
        precondition(active.isActive(for: a.uppercased(), atUptime: 11, atWallTime: wall.addingTimeInterval(1)))
        precondition(!active.isActive(for: b, atUptime: 11, atWallTime: wall.addingTimeInterval(1)))
        precondition(!active.isActive(for: a, atUptime: 310, atWallTime: wall.addingTimeInterval(1)))
        precondition(!active.isActive(for: a, atUptime: 11, atWallTime: wall.addingTimeInterval(300))) // suspend
        precondition(!active.isActive(for: a, atUptime: 9, atWallTime: wall.addingTimeInterval(1)))
        precondition(!active.isActive(for: a, atUptime: 11, atWallTime: wall.addingTimeInterval(-1)))
        let near = try value(.active, checked + 2)
        precondition(near.isActive(for: a, atUptime: 10.5, atWallTime: wall.addingTimeInterval(0.5)))
        precondition(!near.isActive(for: a, atUptime: 11, atWallTime: wall.addingTimeInterval(1)))
        let auth = try value(.active, checked + 3600, sessionRemaining: 0.2)
        precondition(!auth.isActive(for: a, atUptime: 10.3, atWallTime: wall.addingTimeInterval(0.3)))
        let inactiveStates: [(ProEntitlementStatus, Int64?)] =
            [(.free, nil), (.revoked, nil), (.expired, checked), (.pending, checked + 10)]
        for (state, expiry) in inactiveStates {
            let item = try value(state, expiry)
            precondition(!item.isActive(for: a, atUptime: 11, atWallTime: wall.addingTimeInterval(1)))
        }
        let invalidStates: [(ProEntitlementStatus, Int64?)] =
            [(.free, checked + 1), (.revoked, checked + 1), (.expired, checked + 1),
             (.pending, checked), (.active, nil), (.active, checked)]
        for (state, expiry) in invalidStates {
            do { _ = try value(state, expiry); fail("invalid status/expiry") } catch ProEntitlementFailure.invalid {}
        }
        do { _ = try value(.active, checked + 3600, account: b); fail("cross-account") } catch ProEntitlementFailure.invalid {}
        let response = ProEntitlementResponse(accountID: a, status: .free, expiresAt: nil, checkedAt: checked)
        let bytes = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(ProEntitlementResponse.self, from: bytes)
        precondition(decoded == response)
        let malformed = Data("{\"account_id\":\"\(a)\",\"status\":\"free\",\"checked_at\":\(checked)}".utf8)
        do { _ = try JSONDecoder().decode(ProEntitlementResponse.self, from: malformed); fail("missing expiry") } catch ProEntitlementFailure.invalid {}
        print("PASS native entitlement: account binding, expiry/current generation lease, sleep and clock, incomplete wire response")
    }
}
