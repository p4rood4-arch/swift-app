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
        if let hit = peek(key) { return hit }
        guard let made = make() else { return nil }
        let ready = made.preparingForDisplay() ?? made
        store(ready, key: key)
        return ready
    }

    /// قراءة فورية من الذاكرة فقط، بلا أي فكّ أو رسم على الخيط الحالي.
    func peek(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
