import UIKit

// MARK: - Render cache

/// Bounded in-memory cache; entries are dropped on memory warnings.

/// Cache for decoded images and thumbnails so they are not decoded or redrawn on every frame.
/// الحدّ مقصود صغيراً: حدّ ٦٠٠MB السابق مع معاينات صفحات كاملة كان
/// يدفع النظام لقتل التطبيق بضغط الذاكرة (كراش مجهول عند عمر).
final class RenderCache: @unchecked Sendable {

    static let shared = RenderCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 80
        cache.totalCostLimit = 128 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: nil
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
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
        // حجم NaN/ضخم كان ينهار/يفيض في Int(...)؛ التكلفة مثبّتة.
        let pixels = Double(image.size.width) * Double(image.size.height)
            * Double(image.scale) * Double(image.scale) * 4
        let cost = pixels.isFinite ? Int(min(max(pixels, 0), 512 * 1024 * 1024)) : 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

extension Data {
    /// مفتاح رخيص لبيانات كبيرة (PDF/صورة صفحة): الحجم + عيّنة من
    /// البداية والنهاية. hashValue الكامل على ميغابايتات عند كل تحديث
    /// واجهة كان يبطئ تقليب الصفحات بلا داعٍ.
    var cheapKey: String {
        let n = count
        guard n > 0 else { return "0" }
        // عيّنة موزّعة على البيانات كلها لا البداية والنهاية فقط:
        // صفحات PDF المفردة تتشابه في الترويسة والذيل، فعيّنة الطرفين
        // قد تصطدم بين صفحتين مختلفتين فتُعرض معاينة صفحة مكان أخرى.
        var sample: UInt64 = UInt64(n) &* 1099511628211
        let samples = Swift.min(n, 4096)
        let stride = Swift.max(n / samples, 1)
        withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < n {
                sample = (sample ^ UInt64(bytes[i])) &* 1099511628211
                i += stride
            }
            sample = (sample ^ UInt64(bytes[n - 1])) &* 1099511628211
        }
        return "\(n)-\(sample)"
    }
}
