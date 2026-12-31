import Foundation
import CoreFoundation
#if os(macOS)
import AppKit
import CryptoKit
import SwiftUI
import Darwin
#elseif os(Linux)
import Glibc
#endif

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

/// Decode only the host's small, domain-only snapshot. An invalid or
/// replaced local file must not cause unbounded I/O or follow a symlink.
struct BrowserSnapshotRecord: Equatable {
    let observed: Date
    let status: String
    let domain: String?

    private static let statuses: Set<String> = ["domain", "disabled", "unknown", "inactive", "unavailable",
                                                "noAccess", "navigating", "unsupported", "excluded"]
    static func read(_ file:URL,browserID:String)->BrowserSnapshotRecord? {
        guard file.isFileURL else{return nil}
        let fd=file.path.withCString{open($0,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)}
        guard fd>=0 else{return nil}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer {try? handle.close()}
        var info=stat()
        #if os(macOS)
        let typeMask=mode_t(Darwin.S_IFMT), regular=mode_t(Darwin.S_IFREG)
        #else
        let typeMask=mode_t(Glibc.S_IFMT), regular=mode_t(Glibc.S_IFREG)
        #endif
        guard fstat(fd,&info)==0,(info.st_mode & typeMask)==regular,
              info.st_size>0,info.st_size<=4096,
              let data=try? handle.read(upToCount:4097),data.count<=4096 else{return nil}
        return decode(data,browserID:browserID)
    }

    static func decode(_ data:Data,browserID:String)->BrowserSnapshotRecord? {
        guard data.count<=4096,
              let value=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              value["browserID"] as? String==browserID,
              let number=value["observedAt"] as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              let status=value["status"] as? String,statuses.contains(status) else{return nil}
        let domain: String?
        if status=="domain" {
            guard Set(value.keys)==["browserID","observedAt","status","domain"],
                  let host=value["domain"] as? String,WebsiteHost.normalize(host)==host else{return nil}
            domain=host
        } else {
            guard Set(value.keys)==["browserID","observedAt","status"] else{return nil}
            domain=nil
        }
        return .init(observed:Date(timeIntervalSince1970:number.doubleValue),status:status,domain:domain)
    }

    // A simultaneous private/unavailable signal takes precedence over a
    // domain. Ambiguous equal timestamps for different domains reveal none.
    func mergingLatest(_ other:Self)->Self {
        if observed != other.observed {return observed > other.observed ? self:other}
        if domain==nil {return self}
        if other.domain==nil {return other}
        if domain != other.domain {return .init(observed:observed,status:"unknown",domain:nil)}
        return self
    }
}

#if os(macOS)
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
        var latest:BrowserSnapshotRecord?
        status = "waiting"
        for file in files where file.pathExtension == "json" {
            guard let record=BrowserSnapshotRecord.read(file,browserID:id) else{continue}
            let age=date.timeIntervalSince(record.observed)
            if age>=86400 {try? FileManager.default.removeItem(at:file);continue}
            guard age>=(-2),age<10 else{continue}
            status = "connected"
            latest=latest.map{$0.mergingLatest(record)} ?? record
        }
        guard let latest,let host=latest.domain else{return nil}
        return BrowserDomainSnapshot(domain:host,expires:latest.observed.addingTimeInterval(10))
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
#endif
