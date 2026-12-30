import AppKit
import CryptoKit
import SwiftUI

struct BrowserDomainSnapshot {
    var domain: String
    var expires: Date
}

enum WebsiteHost {
    static func normalize(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, let url = URL(string: text.contains("://") ? text : "https://" + text),
              ["https", "http"].contains(url.scheme ?? ""), var host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        guard host.utf8.count <= 253, host.contains("."), host.range(of: "^[0-9.]+$", options: .regularExpression) == nil,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ $0.range(of: "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil }) else { return nil }
        return host
    }
    static func matches(_ host: String, rule: String) -> Bool { host == rule || host.hasSuffix("." + rule) }
}

@MainActor
final class BrowserActivity: ObservableObject {
    struct Browser: Identifiable {
        var id: String; var name: String; var profile: String; var extensionsURL: String
    }
    static let browsers = [
        Browser(id: "com.google.Chrome", name: "Google Chrome", profile: "Google/Chrome", extensionsURL: "chrome://extensions"),
        Browser(id: "com.google.Chrome.canary", name: "Chrome Canary", profile: "Google/Chrome Canary", extensionsURL: "chrome://extensions"),
        Browser(id: "com.microsoft.edgemac", name: "Microsoft Edge", profile: "Microsoft Edge", extensionsURL: "edge://extensions"),
        Browser(id: "com.brave.Browser", name: "Brave", profile: "BraveSoftware/Brave-Browser", extensionsURL: "brave://extensions")
    ]
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "siteTrackingEnabled"); updateConsent() } }
    @Published var selectedID: String? { didSet { defaults.set(selectedID, forKey: "siteTrackingBrowser"); updateConsent() } }
    @Published private(set) var status = "off"
    @Published private(set) var setupError: String?
    private let defaults: UserDefaults
    private let root: URL
    private let allowHostInstallation: Bool
    private var activityEnabled = false
    init(defaults: UserDefaults = .standard, root: URL? = nil, allowHostInstallation: Bool = true) {
        self.defaults = defaults
        self.allowHostInstallation = allowHostInstallation
        self.root = root ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Focuselle")
        enabled = defaults.bool(forKey: "siteTrackingEnabled")
        selectedID = defaults.string(forKey: "siteTrackingBrowser")
    }
    var browserID: String? {
        selectedID ?? NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }
    var browser: Browser? { Self.browsers.first { $0.id == browserID } }
    var browserName: String {
        browser?.name ?? browserID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? "Browser"
    }
    var extensionFolder: URL? { Bundle.main.resourceURL?.appendingPathComponent("BrowserExtension") }
    private var sessions: URL { root.appendingPathComponent("BrowserSessions") }
    func setActivityEnabled(_ value: Bool) { activityEnabled = value; updateConsent() }
    private func updateConsent() {
        guard FileManager.default.fileExists(atPath: root.path) else { status = "off"; return }
        let marker = root.appendingPathComponent("browser-consent")
        if enabled && activityEnabled, let id = browserID {
            try? Data(id.utf8).write(to: marker, options: [.atomic])
            status = browser == nil ? "unsupported" : "waiting"
        } else {
            try? FileManager.default.removeItem(at: marker)
            status = "off"
        }
    }
    func snapshot(for id: String, at date: Date) -> BrowserDomainSnapshot? {
        guard enabled, activityEnabled, browser != nil, id == browserID else { return nil }
        let files = (try? FileManager.default.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil)) ?? []
        var latest: (Date, String, String?)?
        status = "waiting"
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), data.count <= 4096,
                  let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  value["browserID"] as? String == id, let timestamp = value["observedAt"] as? Double else { continue }
            let observed = Date(timeIntervalSince1970: timestamp)
            if date.timeIntervalSince(observed) >= 86400 { try? FileManager.default.removeItem(at: file); continue }
            guard date.timeIntervalSince(observed) >= -2, date.timeIntervalSince(observed) < 10 else { continue }
            status = "connected"
            if latest == nil || observed > latest!.0 { latest = (observed, value["status"] as? String ?? "unknown", value["domain"] as? String) }
        }
        guard let latest, latest.1 == "domain", let host = latest.2, WebsiteHost.normalize(host) == host else { return nil }
        return BrowserDomainSnapshot(domain: host, expires: latest.0.addingTimeInterval(10))
    }

    func installConnection() {
        setupError = nil
        // An isolated UI review must never replace a real browser's native
        // host registration, even if someone clicks the install button.
        guard allowHostInstallation, let browser, let folder = extensionFolder else { status = "unsupported"; return }
        do {
            let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json"))) as! [String: Any]
            guard let key = manifest["key"] as? String, let data = Data(base64Encoded: key) else { throw CocoaError(.fileReadCorruptFile) }
            let extensionID = SHA256.hash(data: data).prefix(16).flatMap { [Character(UnicodeScalar(97 + Int($0 >> 4))!), Character(UnicodeScalar(97 + Int($0 & 15))!)] }.map(String.init).joined()
            let origin = "chrome-extension://" + extensionID + "/"
            let fm = FileManager.default
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let launcher = root.appendingPathComponent("browser-host-" + browser.id)
            let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/FocuselleBrowserHost").path
            let script = Self.launcherScript(executable: executable, browserID: browser.id, origin: origin)
            try Data(script.utf8).write(to: launcher, options: [.atomic])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
            let hosts = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/" + browser.profile + "/NativeMessagingHosts")
            try fm.createDirectory(at: hosts, withIntermediateDirectories: true)
            let value: [String: Any] = ["name":"dev.focuselle.sites", "description":"Local Focuselle website tracking", "type":"stdio", "path":launcher.path, "allowed_origins":[origin]]
            try JSONSerialization.data(withJSONObject: value).write(to: hosts.appendingPathComponent("dev.focuselle.sites.json"), options: [.atomic])
            enabled = true; updateConsent(); status = "waiting"
        } catch { setupError = error.localizedDescription }
    }
    static func launcherScript(executable: String, browserID: String, origin: String) -> String {
        func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return "#!/bin/sh\nexec " + quote(executable) + " --browser " + quote(browserID) + " --origin " + quote(origin) + " \"$@\"\n"
    }
    func showExtensionFiles() { if let folder = extensionFolder { NSWorkspace.shared.activateFileViewerSelecting([folder]) } }
    func openExtensions() {
        guard allowHostInstallation, let browser, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.id), let url = URL(string: browser.extensionsURL) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
