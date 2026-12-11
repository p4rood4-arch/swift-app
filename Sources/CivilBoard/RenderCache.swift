import UIKit

// MARK: - Render cache

/// Cache for decoded images and thumbnails so they are not decoded or redrawn on every frame.
final class RenderCache: @unchecked Sendable {

    static let shared = RenderCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 600 * 1024 * 1024
    }

    func image(_ key: String, make: () -> UIImage?) -> UIImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let made = make() else { return nil }
        let ready = made.preparingForDisplay() ?? made
        let cost = Int(ready.size.width * ready.size.height * ready.scale * ready.scale * 4)
        cache.setObject(ready, forKey: key as NSString, cost: cost)
        return ready
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
