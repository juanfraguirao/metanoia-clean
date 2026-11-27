import AppKit
import ImageIO

/// Memory cache for the 120 px thumbnails so scrolling back never decodes an image twice.
enum DuplicateThumbnails {
    nonisolated(unsafe) private static let cache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 400
        return c
    }()

    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }
    static func store(_ image: NSImage, for url: URL) { cache.setObject(image, forKey: url as NSURL) }
    static func removeAll() { cache.removeAllObjects() }

    /// Decodes (off the main thread) and caches. Returns nil when the file is not an image.
    static func load(_ url: URL) async -> NSImage? {
        if let hit = cached(url) { return hit }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard !Task.isCancelled, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 120,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: .zero)
        }.value
        if let image { store(image, for: url) }
        return image
    }
}
