import Foundation
import AppKit
import Darwin

@main
struct BrowserHost {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 6, args[1] == "--browser", args[3] == "--origin", args[4].trimmingCharacters(in: CharacterSet(charactersIn: "/")) == args[5].trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              args[2].range(of: "^[a-zA-Z0-9.-]+$", options: .regularExpression) != nil,
              args[4].range(of: "^chrome-extension://[a-p]{32}/$", options: .regularExpression) != nil else { exit(2) }
        let supportRoot = ProcessInfo.processInfo.environment["FOCUSELLE_BROWSER_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Focuselle")
        let root = supportRoot.appendingPathComponent("BrowserSessions")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let session = UUID().uuidString.lowercased()
        let file = root.appendingPathComponent(session + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        var state = BridgeState(session: session)
        func write(_ value: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: value)
            var size = UInt32(data.count)
            try withUnsafeBytes(of: &size) { try FileHandle.standardOutput.write(contentsOf: Data($0)) }
            try FileHandle.standardOutput.write(contentsOf: data)
        }
        func read(_ count: Int) throws -> Data? {
            var bytes = Data()
            while bytes.count < count {
                let part = try FileHandle.standardInput.read(upToCount: count - bytes.count) ?? Data()
                if part.isEmpty { return nil }
                bytes.append(part)
            }
            return bytes
        }
        let consent = root.deletingLastPathComponent().appendingPathComponent("browser-consent")
        func allowed() -> Bool { (try? String(contentsOf: consent, encoding: .utf8)) == args[2] }
        try write(["version":1,"type":"hello","session":session,"maxAgeMs":10000,"allowed":allowed()])
        while let header = try read(4) {
            let size = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            guard size > 0, size <= 4096, let data = try read(Int(size)) else { exit(2) }
            let status = try state.accept(data, wallMilliseconds: Date().timeIntervalSince1970 * 1000, monotonic: ProcessInfo.processInfo.systemUptime)
            let observed = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["observedAt"] as? Double ?? 0
            let permitsCollection = allowed()
            var snapshot: [String: Any] = ["browserID": args[2], "status": permitsCollection ? status : "disabled", "observedAt": observed / 1000]
            if permitsCollection, let domain = state.domain { snapshot["domain"] = domain }
            try JSONSerialization.data(withJSONObject: snapshot).write(to: file, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.focuselle.browser.updated"), object: nil, userInfo: nil, deliverImmediately: true)
            try write(["version":1,"type":"ack","sequence":state.sequence,"status":status,"allowed":allowed()])
        }
    }
}
