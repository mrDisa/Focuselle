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

    static func reset() {
        requests = []; responseMIME = "image/png"; bodyOverride = nil; declaredLength = nil; unavailable = false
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
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url == Self.first || url == Self.second else {
            fatalError("Unexpected avatar network destination")
        }
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        precondition(request.value(forHTTPHeaderField: "apikey") == nil)
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        precondition(request.value(forHTTPHeaderField: "Referer") == nil)
        Self.requests.append(url)
        if Self.unavailable {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let data = Self.bodyOverride ?? Self.fixture(width: url == Self.first ? 96 : 72, height: 96)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": Self.responseMIME,
                                                      "Content-Length": String(Self.declaredLength ?? data.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
