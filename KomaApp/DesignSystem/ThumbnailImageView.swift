import ImageIO
import SwiftUI
import UIKit

/// Thread-safe in-memory thumbnail cache keyed by file path and edit revision.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 240
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    static func cacheKey(url: URL, revision: Int, maxPixelSize: Int) -> String {
        "\(url.path)#r\(revision)#p\(maxPixelSize)"
    }

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func setImage(_ image: UIImage, forKey key: String) {
        let cost: Int
        if let cg = image.cgImage {
            cost = cg.bytesPerRow * cg.height
        } else {
            cost = Int(image.size.width * image.size.height * 4)
        }
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func invalidate(url: URL, revision: Int) {
        for size in [200, 480, 600, 900] {
            let key = Self.cacheKey(url: url, revision: revision, maxPixelSize: size)
            cache.removeObject(forKey: key as NSString)
        }
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

/// Asynchronous, off-main-thread thumbnail view backed by `ThumbnailCache` and `ImageIO`.
/// Never blocks the main thread with synchronous disk image decoding during scrolling.
struct ThumbnailImageView: View {
    let url: URL
    var revision: Int = 0
    var maxPixelSize: Int = 480
    var contentMode: ContentMode = .fill
    var placeholderColor: Color = Color.gray.opacity(0.14)

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var cacheKey: String {
        ThumbnailCache.cacheKey(url: url, revision: revision, maxPixelSize: maxPixelSize)
    }

    var body: some View {
        let cached = ThumbnailCache.shared.image(forKey: cacheKey)
        let sameFileFallback = loadedKey.hasPrefix(url.path + "#") ? loadedImage : nil
        let displayImage = cached ?? sameFileFallback

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholderColor
            }
        }
        .task(id: cacheKey) {
            let key = cacheKey
            if let hit = ThumbnailCache.shared.image(forKey: key) {
                loadedImage = hit
                loadedKey = key
                return
            }

            // Clear stale image only if switching to a completely different file URL.
            if !loadedKey.hasPrefix(url.path + "#") {
                loadedImage = nil
            }

            let targetURL = url
            let maxSize = maxPixelSize
            let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                Self.decodeThumbnail(at: targetURL, maxPixelSize: maxSize)
            }.value

            guard !Task.isCancelled else { return }
            if let decoded {
                ThumbnailCache.shared.setImage(decoded, forKey: key)
                loadedImage = decoded
                loadedKey = key
            } else {
                loadedImage = nil
                loadedKey = key
            }
        }
    }

    nonisolated private static func decodeThumbnail(at url: URL, maxPixelSize: Int) -> UIImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
