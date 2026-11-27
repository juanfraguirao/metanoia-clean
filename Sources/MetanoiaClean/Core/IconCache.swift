import SwiftUI
import AppKit

/// Shared cache of file/app icons. `NSWorkspace.icon(forFile:)` hits disk, so it is fetched off the main actor
/// and kept in an `NSCache` (thread-safe, evicts under memory pressure).
final class IconCache: @unchecked Sendable {
    static let shared = IconCache()

    private let cache = NSCache<NSString, NSImage>()

    init(countLimit: Int = 400) { cache.countLimit = countLimit }

    /// Already cached icon (no I/O), safe to call from `body`.
    func cached(for path: String) -> NSImage? { cache.object(forKey: path as NSString) }

    /// Cached icon, loading it on a background thread the first time.
    func icon(for path: String) async -> NSImage {
        if let hit = cached(for: path) { return hit }
        let image = await Task.detached(priority: .utility) { Self.load(path) }.value
        cache.setObject(image, forKey: path as NSString)
        return image
    }

    func removeAll() { cache.removeAllObjects() }

    nonisolated private static func load(_ path: String) -> NSImage { NSWorkspace.shared.icon(forFile: path) }
}

/// App/file icon that loads through `IconCache` with a neutral placeholder.
struct CachedIcon: View {
    let path: String
    var size: CGFloat = 38
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? IconCache.shared.cached(for: path) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(Theme.line2.opacity(0.4))
            }
        }
        .frame(width: size, height: size)
        .task(id: path) { image = await IconCache.shared.icon(for: path) }
        .accessibilityHidden(true)
    }
}
