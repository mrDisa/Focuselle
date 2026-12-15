import Foundation
import Darwin

// The staged launcher pins the expected extension origin. Chrome supplies the caller origin.
let args = CommandLine.arguments
guard args.count == 4, args[1] == "--allowed-origin", args[2] == args[3],
      args[2].range(of: "^chrome-extension://[a-p]{32}/$", options: .regularExpression) != nil else {
    fputs("Native probe origin rejected.\n", stderr)
    exit(2)
}
signal(SIGPIPE, SIG_IGN)
var state = BridgeState(session: UUID().uuidString.lowercased())
var expiry: DispatchSourceTimer?
func writeMessage(_ value: [String: Any]) {
    do {
        let data = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
        var length = UInt32(data.count) // Native byte order, as required by Chrome.
        try withUnsafeBytes(of: &length) { try FileHandle.standardOutput.write(contentsOf: Data($0)) }
        try FileHandle.standardOutput.write(contentsOf: data)
    } catch { state.clear(); exit(1) }
}
func stop(_ error: Bool = false) -> Never {
    state.clear()
    expiry?.cancel()
    if error { writeMessage(["version": 1, "type": "error", "code": "invalidMessage"]) }
    exit(error ? 1 : 0)
}
func scheduleExpiry() {
    expiry?.cancel()
    expiry = nil
    guard let deadline = state.deadline else { return }
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now() + max(0, deadline - ProcessInfo.processInfo.systemUptime), leeway: .milliseconds(100))
    timer.setEventHandler {
        if state.expire(monotonic: ProcessInfo.processInfo.systemUptime) {
            writeMessage(["version": 1, "type": "expired", "hasDomain": false])
        }
        expiry?.cancel()
        expiry = nil
    }
    expiry = timer
    timer.resume()
}
func readExactly(_ count: Int) throws -> Data? {
    var data = Data(count: count)
    var offset = 0
    while offset < count {
        let received = data.withUnsafeMutableBytes { raw in
            Darwin.read(STDIN_FILENO, raw.baseAddress!.advanced(by: offset), count - offset)
        }
        if received < 0 && errno == EINTR { continue }
        guard received >= 0 else { throw BridgeState.Failure.invalidMessage }
        if received == 0 {
            if offset == 0 { return nil }
            throw BridgeState.Failure.invalidMessage
        }
        offset += received
    }
    return data
}
writeMessage(["version": 1, "type": "hello", "session": state.session, "maxAgeMs": 10_000])
DispatchQueue.global(qos: .utility).async {
    do {
        while let header = try readExactly(4) {
            let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            guard length > 0, length <= 4096, let data = try readExactly(Int(length)) else {
                throw BridgeState.Failure.invalidMessage
            }
            // Backpressure: at most one bounded frame awaits validation on main.
            DispatchQueue.main.sync {
                do {
                    let status = try state.accept(data, wallMilliseconds: Date().timeIntervalSince1970 * 1000,
                                                  monotonic: ProcessInfo.processInfo.systemUptime)
                    scheduleExpiry()
                    writeMessage(["version": 1, "type": "ack", "sequence": state.sequence,
                                  "status": status, "hasDomain": state.domain != nil])
                } catch { stop(true) }
            }
        }
        DispatchQueue.main.sync { stop() }
    } catch { DispatchQueue.main.sync { stop(true) } }
}
RunLoop.main.run()
