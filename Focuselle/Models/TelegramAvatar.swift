import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Telegram's OIDC profile examples use https://cdn4.telesco.pe/file/… .
/// The profile metadata is user-editable, so strictly constrain where we fetch.
/// Do not extend these rules to arbitrary avatars or use the photo as identity.
enum TelegramAvatarURL {
    static func validated(_ raw: String?) -> URL? {
        guard let raw, raw.utf8.count <= 4096,
              let parts = URLComponents(string: raw), parts.scheme == "https",
              let host = parts.host,
              host.range(of: "^cdn[0-9]{1,3}\\.telesco\\.pe$", options: .regularExpression) != nil,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil,
              parts.path.hasPrefix("/file/"),
              parts.path.utf8.count > "/file/".count,
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !parts.path.contains("\\"),
              parts.path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) &&
                                                    !CharacterSet.whitespacesAndNewlines.contains($0) }),
              parts.percentEncodedPath.range(of: "^/file/[A-Za-z0-9._~%/-]+$", options: .regularExpression) != nil,
              let url = parts.url, url.host == host else { return nil }
        return url
    }
}

final class TelegramAvatarClient {
    static let maxBytes = 1_048_576
    private let network: URLSession

    init(protocolClasses: [AnyClass]? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        if let protocolClasses { config.protocolClasses = protocolClasses }
        network = URLSession(configuration: config, delegate: AccountRedirectGuard(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    /// Download at most one MiB, never attach the Supabase session/apikey, and
    /// downsample a verified static raster to a 256px thumbnail in memory.
    func fetch(_ url: URL) async -> CGImage? {
        guard TelegramAvatarURL.validated(url.absoluteString) == url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("image/jpeg, image/png, image/webp", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        do {
            let (bytes, response) = try await network.bytes(for: request)
            guard let http = response as? HTTPURLResponse,
                  http.url == url, http.statusCode == 200,
                  let mime = http.mimeType?.lowercased(), Self.allowedMIME.contains(mime),
                  response.expectedContentLength < 0 || response.expectedContentLength <= Self.maxBytes
            else { bytes.task.cancel(); return nil }

            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                if Task.isCancelled || data.count == Self.maxBytes {
                    bytes.task.cancel()
                    return nil
                }
                data.append(byte)
            }
            return Self.decode(data, mime: mime)
        } catch { return nil }
    }

    enum BotResult {
        case photo(CGImage)
        case missing, unauthorized, unavailable
    }

    /// Bot identity photo is authorized by our own server. The URL is constructed
    /// exclusively from the validated project, never a profile field or redirect.
    func fetchBot(project: SupabaseProject, session: AccountSession) async -> BotResult {
        guard session.account.provider == TelegramLoginProvider.bot.rawValue,
              UUID(uuidString: session.account.id) != nil, !session.isExpired,
              !session.token.isEmpty, session.token.utf8.count <= 32_768,
              session.token.utf8.allSatisfy({ (33...126).contains($0) }),
              !Task.isCancelled else { return .unauthorized }
        let url = project.origin.appendingPathComponent("functions/v1/telegram-avatar")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        request.setValue(project.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("image/jpeg, image/png, image/webp", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        do {
            let (bytes, response) = try await network.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == url else {
                bytes.task.cancel(); return .unavailable
            }
            switch http.statusCode {
            case 204: bytes.task.cancel(); return .missing
            case 401, 403: bytes.task.cancel(); return .unauthorized
            case 200: break
            default: bytes.task.cancel(); return .unavailable
            }
            guard let contentType = http.value(forHTTPHeaderField: "Content-Type"),
                  let mime = contentType.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  Self.allowedMIME.contains(mime),
                  response.expectedContentLength < 0 || response.expectedContentLength <= Self.maxBytes
            else { bytes.task.cancel(); return .unavailable }
            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                guard !Task.isCancelled, data.count < Self.maxBytes else { bytes.task.cancel(); return .unavailable }
                data.append(byte)
            }
            guard !Task.isCancelled, let image = Self.decode(data, mime: mime) else { return .unavailable }
            return .photo(image)
        } catch { return .unavailable }
    }

    private static let allowedMIME: Set<String> = ["image/jpeg", "image/png", "image/webp"]

    static func decode(_ data: Data, mime: String) -> CGImage? {
        guard !data.isEmpty, data.count <= maxBytes,
              let expected = ["image/jpeg": UTType.jpeg.identifier,
                              "image/png": UTType.png.identifier,
                              "image/webp": UTType.webP.identifier][mime],
              let source = CGImageSourceCreateWithData(data as CFData,
                       [kCGImageSourceShouldCache: false] as CFDictionary),
              let actual = CGImageSourceGetType(source) as String?, actual == expected,
              CGImageSourceGetCount(source) == 1,
              let attributes = CGImageSourceCopyPropertiesAtIndex(source, 0,
                        [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
              let width = attributes[kCGImagePropertyPixelWidth] as? Int,
              let height = attributes[kCGImagePropertyPixelHeight] as? Int,
              (1...4096).contains(width), (1...4096).contains(height),
              width * height <= 16_777_216 else { return nil }

        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}
