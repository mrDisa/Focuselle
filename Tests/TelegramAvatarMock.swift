import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// A purely synthetic raster fixture; no real person or external image was used.
final class TelegramAvatarMock: URLProtocol {
    static let first = URL(string: "https://cdn4.telesco.pe/file/avatar-a.png")!
    static let second = URL(string: "https://cdn2.telesco.pe/file/avatar-b.png")!
    static var requests: [URL] = []
    static var responseMIME = "image/png"
    static var bodyOverride: Data?
    static var declaredLength: Int?
    static var unavailable = false
    static let botURL = SupabaseAuthMock.project.origin.appendingPathComponent("functions/v1/telegram-avatar")
    static var botStatus = 200
    static var botExpectedToken = "test_access_token"
    static var botWidth = 100
    static var botRedirect: String?
    static var botDelay = false
    private var delayed: DispatchWorkItem?

    static func reset() {
        requests = []; responseMIME = "image/png"; bodyOverride = nil; declaredLength = nil; unavailable = false
        botStatus = 200; botExpectedToken = "test_access_token"; botWidth = 100; botRedirect = nil; botDelay = false
    }

    static func fixture(width: Int = 96, height: Int = 96) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.12, green: 0.27, blue: 0.42, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.95, green: 0.71, blue: 0.50, alpha: 1)
        context.fillEllipse(in: CGRect(x: CGFloat(width) * 0.25, y: CGFloat(height) * 0.35,
                                      width: CGFloat(width) * 0.5, height: CGFloat(height) * 0.5))
        context.setFillColor(red: 0.55, green: 0.76, blue: 0.78, alpha: 1)
        context.fillEllipse(in: CGRect(x: CGFloat(width) * 0.13, y: -CGFloat(height) * 0.45,
                                      width: CGFloat(width) * 0.74, height: CGFloat(height) * 0.83))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { delayed?.cancel(); delayed = nil }
    override func startLoading() {
        guard let url = request.url, url == Self.first || url == Self.second || url == Self.botURL else {
            fatalError("Unexpected avatar network destination")
        }
        if url == Self.botURL {
            precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + Self.botExpectedToken)
            precondition(request.value(forHTTPHeaderField: "apikey") == SupabaseAuthMock.project.publicKey)
        } else {
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(request.value(forHTTPHeaderField: "apikey") == nil)
        }
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        precondition(request.value(forHTTPHeaderField: "Referer") == nil)
        Self.requests.append(url)
        if Self.unavailable {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let status = url == Self.botURL ? Self.botStatus : 200
        let data = status == 200 ? Self.bodyOverride ?? Self.fixture(width: url == Self.botURL ? Self.botWidth : url == Self.first ? 96 : 72, height: 96) : Data()
        var headers = ["Content-Type": Self.responseMIME, "Content-Length": String(Self.declaredLength ?? data.count)]
        if url == Self.botURL { headers["Location"] = Self.botRedirect }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        let complete = { [weak self] in
            guard let self else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if url == Self.botURL && Self.botDelay {
            let item = DispatchWorkItem(block: complete); delayed = item
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2, execute: item)
        } else { complete() }
    }
}
