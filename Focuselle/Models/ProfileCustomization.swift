import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

struct ProfileCustomization: Codable, Equatable {
    var name = ""
    var nickname = ""
    var photo: Data?
    static let maxPhoto = 65536
    static let maxSource = 5 * 1024 * 1024

    // The form always edits the effective values. Storing empty overrides
    // preserves provider defaults instead of freezing a Telegram name/handle.
    func displayed(using identity:AccountIdentity?) -> Self {
        var result=self
        if result.name.isEmpty {result.name=identity?.username ?? ""}
        if result.nickname.isEmpty {result.nickname=identity?.providerNickname ?? ""}
        return result
    }
    func stored(against defaults:Self) -> Self {
        var result=self
        result.name=result.name.trimmingCharacters(in:.whitespacesAndNewlines)
        result.nickname=result.nickname.trimmingCharacters(in:.whitespacesAndNewlines)
        if result.name==defaults.name {result.name=""}
        if result.nickname==defaults.nickname {result.nickname=""}
        return result
    }

    var validText: Bool {
        name.unicodeScalars.count <= 60 && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.properties.isBidiControl }
            && nickname.utf8.count <= 32 && nickname.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
            }
    }
    var valid: Bool { validText && (photo == nil || image != nil) }
    var image: CGImage? {
        guard let photo, photo.count <= Self.maxPhoto else { return nil }
        return Self.raster(photo, normalized: true)
    }
    private static func raster(_ data: Data, normalized: Bool) -> CGImage? {
        guard !data.isEmpty, data.count <= maxSource,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache:false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              type == UTType.jpeg.identifier || (!normalized && type == UTType.png.identifier),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w*h <= 32_000_000,
              !normalized || (w == 256 && h == 256) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceThumbnailMaxPixelSize:768,
            kCGImageSourceCreateThumbnailWithTransform:true, kCGImageSourceShouldCacheImmediately:true
        ] as CFDictionary)
    }
    static func photo(from url: URL) throws -> Data {
        guard url.isFileURL, try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { throw SyncFailure.invalid }
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount:maxSource+1), let image = raster(data,normalized:false),
              let context = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:0,
                                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw SyncFailure.invalid }
        let scale = 256 / CGFloat(min(image.width,image.height))
        let w = CGFloat(image.width)*scale, h = CGFloat(image.height)*scale
        context.setFillColor(gray:1,alpha:1)
        context.fill(CGRect(x:0,y:0,width:256,height:256))
        context.interpolationQuality = .high
        context.draw(image,in:CGRect(x:(256-w)/2,y:(256-h)/2,width:w,height:h))
        let dataOut = NSMutableData()
        guard let crop = context.makeImage(),
              let dest = CGImageDestinationCreateWithData(dataOut,UTType.jpeg.identifier as CFString,1,nil)
        else { throw SyncFailure.invalid }
        CGImageDestinationAddImage(dest,crop,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
        guard CGImageDestinationFinalize(dest), dataOut.length <= maxPhoto else { throw SyncFailure.invalid }
        return dataOut as Data
    }
}

struct ProfileVersion: Codable, Equatable {
    var revision = 0
    var value = ProfileCustomization()
}

struct ProfileCache: Codable, Equatable {
    var local = ProfileVersion()
    var dirty = false
    var conflict: ProfileVersion?
    mutating func receive(_ remote: ProfileVersion) throws {
        guard remote.revision >= local.revision, remote.value.valid else { throw SyncFailure.invalid }
        if dirty && remote.value != local.value {
            guard remote.revision > local.revision else { throw SyncFailure.invalid }
            conflict = remote
        } else {
            local = remote
            dirty = false
            conflict = nil
        }
    }
    private static let maxCacheBytes=256_000
    var valid:Bool {
        guard (0...2_000_000_000).contains(local.revision),local.value.valid else{return false}
        if let conflict {
            return dirty && conflict.revision>local.revision && conflict.revision<=2_000_000_000 && conflict.value.valid
        }
        return true
    }
    static func load(_ defaults: UserDefaults, scope: SyncScope) -> Self? {
        // Missing and malformed are not the same. Never turn damaged account
        // overrides (including a wrong property-list type) into an empty profile.
        guard let stored=defaults.object(forKey:"profile.v1."+scope.identifier) else{return Self()}
        guard let data=stored as? Data,data.count<=maxCacheBytes,
              let cache=try? JSONDecoder().decode(Self.self,from:data),cache.valid else{return nil}
        return cache
    }
    func save(_ defaults: UserDefaults, scope: SyncScope) throws {
        guard valid else{throw SyncFailure.invalid}
        let data = try JSONEncoder().encode(self)
        guard data.count<=Self.maxCacheBytes else{throw SyncFailure.invalid}
        defaults.set(data,forKey:"profile.v1."+scope.identifier)
    }
}
