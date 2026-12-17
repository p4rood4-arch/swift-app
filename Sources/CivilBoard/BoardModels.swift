import Foundation
import UIKit
import PencilKit

extension Notification.Name {
    /// زر الجدول في الكيبورد يطلب جدولاً حقيقياً (لا نصاً مرسوماً).
    static let civilBoardInsertTable = Notification.Name("CivilBoard.InsertTable")
}

// MARK: - Crash guards (حواجز انهيار)

/// تثبيت دفاعي لكل قيمة هندسية/عددية قادمة من ملف محفوظ أو MCP أو
/// حساب واجهة: NaN/inf/قيم ضخمة في frame أو خط أو Int(...) تنهار
/// فوراً في UIKit/Swift، فتُستبدل هنا بقيمة آمنة دون أي تغيير
/// للقيم الطبيعية (المجالات أوسع بكثير من أي صفحة/عنصر حقيقي).
enum BoardSafe {
    static func finite(_ value: CGFloat, fallback: CGFloat,
                       min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
    /// إحداثي موضع داخل/حول صفحة.
    static func coord(_ value: CGFloat, fallback: CGFloat = 0) -> CGFloat {
        finite(value, fallback: fallback, min: -20_000, max: 20_000)
    }
    /// بُعد (عرض/ارتفاع) موجب بسقف آمن للرسم والتخطيط.
    static func extent(_ value: CGFloat, fallback: CGFloat, min lower: CGFloat = 1) -> CGFloat {
        finite(value, fallback: fallback, min: lower, max: 20_000)
    }
    static func fontSize(_ value: CGFloat, fallback: CGFloat = PageMetrics.fontSize) -> CGFloat {
        finite(value, fallback: fallback, min: 4, max: 200)
    }
    static func spacing(_ value: CGFloat, fallback: CGFloat = 1.5) -> CGFloat {
        finite(value, fallback: fallback, min: 0.5, max: 4)
    }
    static func rect(_ rect: CGRect, minWidth: CGFloat = 1, minHeight: CGFloat = 1) -> CGRect {
        let s = rect.standardized
        return CGRect(x: coord(s.minX), y: coord(s.minY),
                      width: extent(s.width, fallback: minWidth, min: minWidth),
                      height: extent(s.height, fallback: minHeight, min: minHeight))
    }
    /// عدد صحيح آمن من أي CGFloat/Double (بديل Int(...) الذي ينهار مع NaN/inf/الفائض).
    static func int(_ value: CGFloat, fallback: Int = 0,
                    min lower: Int = -1_000_000, max upper: Int = 1_000_000) -> Int {
        guard value.isFinite else { return fallback }
        let clamped = Swift.min(Swift.max(value, CGFloat(lower)), CGFloat(upper))
        return Swift.min(Swift.max(Int(clamped), lower), upper)
    }
}


enum BoardTool: String, Codable, CaseIterable, Identifiable {
    case none
    case select
    case pen
    case highlighter
    case mouse
    
    var id: String { rawValue }
    
    var systemImage: String {
        switch self {
        case .none: return "xmark"
        case .select: return "selection.pin.in.out"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .mouse: return "cursorarrow"
        }
    }
    
    var displayName: String {
        switch self {
        case .none: return "لا شيء"
        case .select: return "التحديد"
        case .pen: return "القلم"
        case .highlighter: return "التظليل"
        case .mouse: return "الماوس"
        }
    }
}

// MARK: - Page margins

struct PageMargins: Codable, Equatable {
    var top: CGFloat
    var bottom: CGFloat
    var left: CGFloat
    var right: CGFloat
    
    init(top: CGFloat = PageMetrics.marginTop,
         bottom: CGFloat = PageMetrics.marginBottom,
         left: CGFloat = PageMetrics.marginLeft,
         right: CGFloat = PageMetrics.marginRight) {
        self.top = BoardSafe.finite(top, fallback: PageMetrics.marginTop, min: 0, max: 2_000)
        self.bottom = BoardSafe.finite(bottom, fallback: PageMetrics.marginBottom, min: 0, max: 2_000)
        self.left = BoardSafe.finite(left, fallback: PageMetrics.marginLeft, min: 0, max: 2_000)
        self.right = BoardSafe.finite(right, fallback: PageMetrics.marginRight, min: 0, max: 2_000)
    }

    private enum CodingKeys: String, CodingKey { case top, bottom, left, right }

    // فك الترميز الاصطناعي كان يتجاوز init فيدخل هامش سالب/ضخم يفسد
    // writableRect؛ هنا نفس تثبيت init تماماً (توافق رجعي كامل).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(top: try c.decodeIfPresent(CGFloat.self, forKey: .top) ?? PageMetrics.marginTop,
                  bottom: try c.decodeIfPresent(CGFloat.self, forKey: .bottom) ?? PageMetrics.marginBottom,
                  left: try c.decodeIfPresent(CGFloat.self, forKey: .left) ?? PageMetrics.marginLeft,
                  right: try c.decodeIfPresent(CGFloat.self, forKey: .right) ?? PageMetrics.marginRight)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(top, forKey: .top)
        try c.encode(bottom, forKey: .bottom)
        try c.encode(left, forKey: .left)
        try c.encode(right, forKey: .right)
    }

    static let `default` = PageMargins()
    
    var horizontalInsets: CGFloat { left + right }
    var verticalInsets: CGFloat { top + bottom }
}

struct PageGuides: Codable, Equatable {
    var showEdgeGuides: Bool
    var showCenterGuides: Bool
    var showSpacingGuides: Bool

    init(showEdgeGuides: Bool = true,
         showCenterGuides: Bool = true,
         showSpacingGuides: Bool = true) {
        self.showEdgeGuides = showEdgeGuides
        self.showCenterGuides = showCenterGuides
        self.showSpacingGuides = showSpacingGuides
    }

    static let `default` = PageGuides()

    private enum CodingKeys: String, CodingKey {
        case showEdgeGuides, showCenterGuides, showSpacingGuides, guidesConfigured
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // ترحيل: الواجهة لم توجد أصلاً، فقيم false المحفوظة قديماً ليست
        // اختياراً من عمر. غياب علامة guidesConfigured يعني ملفاً قديماً
        // فتُفعَّل الثلاثة؛ ووجودها يعني أن القيم المحفوظة اختيار صريح
        // يُحترم حتى لا يعيد التفعيل بعد إيقافه بنفسه.
        if try c.decodeIfPresent(Bool.self, forKey: .guidesConfigured) == nil {
            showEdgeGuides = true
            showCenterGuides = true
            showSpacingGuides = true
        } else {
            showEdgeGuides = try c.decodeIfPresent(Bool.self, forKey: .showEdgeGuides) ?? true
            showCenterGuides = try c.decodeIfPresent(Bool.self, forKey: .showCenterGuides) ?? true
            showSpacingGuides = try c.decodeIfPresent(Bool.self, forKey: .showSpacingGuides) ?? true
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(showEdgeGuides, forKey: .showEdgeGuides)
        try c.encode(showCenterGuides, forKey: .showCenterGuides)
        try c.encode(showSpacingGuides, forKey: .showSpacingGuides)
        try c.encode(true, forKey: .guidesConfigured)
    }
}

// MARK: - Page numbering (ترقيم الصفحات على مستوى المستند)

enum PageNumberFormat: String, Codable, CaseIterable, Identifiable {
    case decimal
    case lowerRoman
    case upperLetter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .decimal: return "1, 2, 3"
        case .lowerRoman: return "i, ii, iii"
        case .upperLetter: return "A, B, C"
        }
    }

    func label(for value: Int) -> String {
        switch self {
        case .decimal:
            return "\(value)"
        case .lowerRoman:
            guard value >= 1 else { return "\(value)" }
            // قيمة ضخمة (ملف تالف/MCP) كانت تبني سلسلة رومانية بملايين
            // الحروف في حلقة while؛ فوق هذا الحد يُعرض الرقم كما هو.
            guard value <= 9999 else { return "\(value)" }
            let table: [(Int, String)] = [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"),
                                          (100, "c"), (90, "xc"), (50, "l"), (40, "xl"),
                                          (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
            var remaining = value
            var result = ""
            for (amount, symbol) in table {
                while remaining >= amount {
                    result += symbol
                    remaining -= amount
                }
            }
            return result
        case .upperLetter:
            guard value >= 1 else { return "\(value)" }
            // A..Z ثم AA..AZ ثم BA.. (قاعدة ٢٦ بلا صفر).
            var remaining = value
            var letters: [Character] = []
            while remaining > 0 {
                remaining -= 1
                letters.append(Character(UnicodeScalar(UInt8(65 + remaining % 26))))
                remaining /= 26
            }
            return String(letters.reversed())
        }
    }
}

struct PageNumberingSettings: Codable, Equatable {
    var isVisible: Bool = true
    var format: PageNumberFormat = .decimal
    var startAt: Int = 1
    var showsOnFirstPage: Bool = true

    init(isVisible: Bool = true,
         format: PageNumberFormat = .decimal,
         startAt: Int = 1,
         showsOnFirstPage: Bool = true) {
        self.isVisible = isVisible
        self.format = format
        self.startAt = min(max(startAt, -100_000), 100_000)
        self.showsOnFirstPage = showsOnFirstPage
    }

    /// تسمية الصفحة ذات الفهرس pageIndex، أو nil إن كان الترقيم مخفياً
    /// أو كانت الصفحة الأولى بلا إظهار.
    func label(pageIndex: Int) -> String? {
        guard isVisible, pageIndex >= 0 else { return nil }
        if pageIndex == 0, !showsOnFirstPage { return nil }
        // startAt مثبّت عند الإنشاء/الفك، والجمع هنا لا يفيض أبداً.
        return format.label(for: min(max(startAt, -100_000), 100_000) + min(pageIndex, 100_000))
    }

    private enum CodingKeys: String, CodingKey {
        case isVisible, format, startAt, showsOnFirstPage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isVisible = try c.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        format = try c.decodeIfPresent(PageNumberFormat.self, forKey: .format) ?? .decimal
        startAt = min(max(try c.decodeIfPresent(Int.self, forKey: .startAt) ?? 1, -100_000), 100_000)
        showsOnFirstPage = try c.decodeIfPresent(Bool.self, forKey: .showsOnFirstPage) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isVisible, forKey: .isVisible)
        try c.encode(format, forKey: .format)
        try c.encode(startAt, forKey: .startAt)
        try c.encode(showsOnFirstPage, forKey: .showsOnFirstPage)
    }
}

struct Highlight: Identifiable, Codable, Equatable {
    var id: UUID
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var colorHex: String
    
    init(id: UUID = UUID(), rawRect: CGRect, color: UIColor) {
        self.id = id
        let s = BoardSafe.rect(rawRect)
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
        colorHex = color.hexString
    }
    
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    var color: UIColor { UIColor(hex: colorHex) ?? .hlYellow }
    
    mutating func setRect(_ newRect: CGRect) {
        let s = BoardSafe.rect(newRect)
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
    }

    private enum CodingKeys: String, CodingKey { case id, x, y, w, h, colorHex }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0)
        y = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0)
        w = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 1, fallback: 1)
        h = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 1, fallback: 1)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encode(colorHex, forKey: .colorHex)
    }
}

struct BoardImage: Identifiable, Codable, Equatable {
    var id: UUID
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var pngData: Data
    var rotation: Double
    var cropRect: CGRect?
    
    init(id: UUID = UUID(), x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, pngData: Data, rotation: Double = 0, cropRect: CGRect? = nil) {
        self.id = id
        self.x = BoardSafe.coord(x)
        self.y = BoardSafe.coord(y)
        self.w = BoardSafe.extent(w, fallback: 1)
        self.h = BoardSafe.extent(h, fallback: 1)
        self.pngData = pngData
        self.rotation = rotation.isFinite ? min(max(rotation, -3600), 3600) : 0
        self.cropRect = cropRect.map { Self.sanitizedCrop($0) }
    }

    init(id: UUID = UUID(), rect: CGRect, pngData: Data, rotation: Double = 0, cropRect: CGRect? = nil) {
        let s = BoardSafe.rect(rect)
        self.id = id
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
        self.pngData = pngData
        self.rotation = rotation.isFinite ? min(max(rotation, -3600), 3600) : 0
        self.cropRect = cropRect.map { Self.sanitizedCrop($0) }
    }

    /// قصّ نسبي (٠...١) دائماً: NaN/خارج المجال كان ينتج pixelRect
    /// غير صالح عند القصّ الفعلي.
    static func sanitizedCrop(_ crop: CGRect) -> CGRect {
        let s = crop.standardized
        let x = BoardSafe.finite(s.minX, fallback: 0, min: 0, max: 1)
        let y = BoardSafe.finite(s.minY, fallback: 0, min: 0, max: 1)
        let w = BoardSafe.finite(s.width, fallback: 1, min: 0.001, max: 1)
        let h = BoardSafe.finite(s.height, fallback: 1, min: 0.001, max: 1)
        return CGRect(x: min(x, 1 - w), y: min(y, 1 - h), width: w, height: h)
    }
    
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    private var cacheKey: String { "img-\(id.uuidString)-\(pngData.count)-\(pngData.prefix(64).hashValue)-\(pngData.suffix(64).hashValue)" }
    var image: UIImage? { let data = pngData; return RenderCache.shared.image(cacheKey) { UIImage(data: data) } }
    
    var croppedImage: UIImage? {
        guard let original = image else { return nil }
        guard let cropRect, cropRect != CGRect(x: 0, y: 0, width: 1, height: 1) else { return original }
        let croppedKey = "\(cacheKey)-crop-\(cropRect.minX)-\(cropRect.minY)-\(cropRect.width)-\(cropRect.height)"
        return RenderCache.shared.image(croppedKey) { croppedCopy(of: original, cropRect: cropRect) } ?? original
    }
    
    private func croppedCopy(of original: UIImage, cropRect: CGRect) -> UIImage? {
        guard let cgImage = original.cgImage else { return original }
        let cropRect = Self.sanitizedCrop(cropRect)
        let pixelRect = CGRect(
            x: cropRect.minX * CGFloat(cgImage.width),
            y: cropRect.minY * CGFloat(cgImage.height),
            width: cropRect.width * CGFloat(cgImage.width),
            height: cropRect.height * CGFloat(cgImage.height)
        )
        guard let cropped = cgImage.cropping(to: pixelRect) else { return original }
        return UIImage(cgImage: cropped, scale: original.scale, orientation: original.imageOrientation)
    }
    
    var aspectRatio: CGFloat {
        guard w.isFinite, h.isFinite, h > 0 else { return 1 }
        return min(max(w / h, 0.01), 100)
    }
    
    mutating func setRect(_ newRect: CGRect) {
        let s = BoardSafe.rect(newRect)
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
    }

    private enum CodingKeys: String, CodingKey {
        case id, x, y, w, h, pngData, jpegData, rotation, cropRect
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = BoardSafe.coord(try c.decode(CGFloat.self, forKey: .x))
        y = BoardSafe.coord(try c.decode(CGFloat.self, forKey: .y))
        w = BoardSafe.extent(try c.decode(CGFloat.self, forKey: .w), fallback: 1)
        h = BoardSafe.extent(try c.decode(CGFloat.self, forKey: .h), fallback: 1)
        if let png = try c.decodeIfPresent(Data.self, forKey: .pngData) {
            pngData = png
        } else {
            let legacy = try c.decode(Data.self, forKey: .jpegData)
            pngData = UIImage(data: legacy)?.boardPNGData() ?? legacy
        }
        let rawRotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        rotation = rawRotation.isFinite ? min(max(rawRotation, -3600), 3600) : 0
        cropRect = try c.decodeIfPresent(CGRect.self, forKey: .cropRect).map { Self.sanitizedCrop($0) }
    }
    
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encode(pngData, forKey: .pngData)
        try c.encode(rotation, forKey: .rotation)
        try c.encodeIfPresent(cropRect, forKey: .cropRect)
    }
}

enum BoardTextAlignment: String, Codable, CaseIterable {
    case natural, left, center, right, justified

    init(nstextAlignment: NSTextAlignment) {
        switch nstextAlignment {
        case .left: self = .left
        case .center: self = .center
        case .right: self = .right
        case .justified: self = .justified
        default: self = .natural
        }
    }

    /// nil لـ natural: تُحسم من اتجاه الفقرة نفسها (يمين لـ RTL ويسار لـ LTR).
    var nsAlignment: NSTextAlignment? {
        switch self {
        case .natural: return nil
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case .justified: return .justified
        }
    }

    var next: BoardTextAlignment {
        switch self {
        case .natural: return .left
        case .left: return .center
        case .center: return .right
        case .right: return .justified
        case .justified: return .natural
        }
    }
    
    var systemImage: String {
        switch self {
        case .natural, .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        case .justified: return "text.justify"
        }
    }
}

/// تنسيق جزء محدد من النص (مثل Pages): يُطبَّق على مجال حروف فقط، لا على الصندوق كله.
struct TextStyleRun: Codable, Equatable {
    var location: Int
    var length: Int
    var isBold: Bool?
    var isItalic: Bool?
    var isUnderlined: Bool?
    var isStrikethrough: Bool?
    var colorHex: String?
    var fontName: String?
    var fontSize: CGFloat?

    var range: NSRange {
        // سقف يمنع فيض NSMaxRange مع قيم ملف تالف قريبة من Int.max.
        NSRange(location: min(max(location, 0), 10_000_000),
                length: min(max(length, 0), 10_000_000))
    }

    private enum CodingKeys: String, CodingKey {
        case location, length, isBold, isItalic, isUnderlined, isStrikethrough, colorHex, fontName, fontSize
    }

    init(location: Int, length: Int, isBold: Bool? = nil, isItalic: Bool? = nil,
         isUnderlined: Bool? = nil, isStrikethrough: Bool? = nil,
         colorHex: String? = nil, fontName: String? = nil, fontSize: CGFloat? = nil) {
        self.location = min(max(location, 0), 10_000_000)
        self.length = min(max(length, 0), 10_000_000)
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
        self.isStrikethrough = isStrikethrough
        self.colorHex = colorHex
        self.fontName = fontName
        self.fontSize = fontSize.map { BoardSafe.fontSize($0) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        location = min(max(try c.decodeIfPresent(Int.self, forKey: .location) ?? 0, 0), 10_000_000)
        length = min(max(try c.decodeIfPresent(Int.self, forKey: .length) ?? 0, 0), 10_000_000)
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold)
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic)
        isUnderlined = try c.decodeIfPresent(Bool.self, forKey: .isUnderlined)
        isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName)
        fontSize = try c.decodeIfPresent(CGFloat.self, forKey: .fontSize).map { BoardSafe.fontSize($0) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(location, forKey: .location)
        try c.encode(length, forKey: .length)
        try c.encodeIfPresent(isBold, forKey: .isBold)
        try c.encodeIfPresent(isItalic, forKey: .isItalic)
        try c.encodeIfPresent(isUnderlined, forKey: .isUnderlined)
        try c.encodeIfPresent(isStrikethrough, forKey: .isStrikethrough)
        try c.encodeIfPresent(colorHex, forKey: .colorHex)
        try c.encodeIfPresent(fontName, forKey: .fontName)
        try c.encodeIfPresent(fontSize, forKey: .fontSize)
    }

    /// يزيح المجالات بعد استبدال نص (إدراج/حذف) حتى يبقى التنسيق على حروفه.
    static func adjusted(_ runs: [TextStyleRun], replacing range: NSRange, withLength newLength: Int) -> [TextStyleRun] {
        // مجالات مثبّتة السقف أولاً: location+length الخام قد يفيض.
        let safeRange = NSRange(location: min(max(range.location, 0), 10_000_000),
                                length: min(max(range.length, 0), 10_000_000))
        let delta = min(max(newLength, 0), 10_000_000) - safeRange.length
        var result: [TextStyleRun] = []
        for var run in runs {
            run.location = min(max(run.location, 0), 10_000_000)
            run.length = min(max(run.length, 0), 10_000_000)
            let start = run.location
            let end = run.location + run.length
            if end <= safeRange.location {
                result.append(run)
            } else if start >= NSMaxRange(safeRange) {
                run.location = min(max(start + delta, 0), 10_000_000)
                result.append(run)
            } else {
                // تداخل مع الجزء المستبدَل: نقصّ ما حُذف ونبقي الباقي.
                let keepBefore = max(min(end, safeRange.location) - start, 0)
                let keepAfterStart = max(start, NSMaxRange(safeRange))
                let keepAfter = max(end - keepAfterStart, 0)
                if keepBefore > 0 {
                    var before = run
                    before.length = keepBefore
                    result.append(before)
                }
                if keepAfter > 0 {
                    var after = run
                    after.location = min(max(keepAfterStart + delta, 0), 10_000_000)
                    after.length = keepAfter
                    result.append(after)
                }
            }
        }
        return result.filter { $0.length > 0 }
    }
}

/// اتجاه ومحاذاة فقرة واحدة (سطر مفصول بـ \n) داخل نص الجسم أو
/// صندوق نص: لكل سطر خصوصيته، فتغيير سطر لا يغيّر بقية الأسطر.
/// تُحفظ في BoardText.paragraphStyles مفهرسة برقم الفقرة (٠ = أول
/// سطر)، وغياب العنصر أو nil في أي حقل يعني الافتراضي القديم
/// (محاذاة الصندوق واتجاه أول حرف قوي)، فالملفات القديمة تُقرأ
/// وتُعرض كما كانت تماماً.
struct ParagraphStyle: Codable, Equatable {
    var alignment: BoardTextAlignment?
    var rightToLeft: Bool?

    init(alignment: BoardTextAlignment? = nil, rightToLeft: Bool? = nil) {
        self.alignment = alignment
        self.rightToLeft = rightToLeft
    }

    var isDefault: Bool { alignment == nil && rightToLeft == nil }

    /// سقف دفاعي لعدد الفقرات المحفوظة من ملف تالف.
    static let maxParagraphs = 100_000

    private enum CodingKeys: String, CodingKey { case alignment, rightToLeft }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alignment = try c.decodeIfPresent(BoardTextAlignment.self, forKey: .alignment)
        rightToLeft = try c.decodeIfPresent(Bool.self, forKey: .rightToLeft)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(alignment, forKey: .alignment)
        try c.encodeIfPresent(rightToLeft, forKey: .rightToLeft)
    }

    /// رقم الفقرة التي يقع فيها موضع حرفي (عدد فواصل \n قبله).
    static func paragraphIndex(in source: NSString, at location: Int) -> Int {
        let end = min(max(location, 0), source.length)
        var index = 0
        var position = 0
        while position < end {
            if source.character(at: position) == 0x0A { index += 1 }
            position += 1
        }
        return index
    }

    static func paragraphCount(in text: String) -> Int {
        text.unicodeScalars.reduce(1) { $0 + ($1.value == 0x0A ? 1 : 0) }
    }

    /// يقصّ العناصر الافتراضية الأخيرة: غيابها = افتراضي أصلاً،
    /// فلا يتضخم الملف مع كل سطر فارغ في آخر النص.
    static func trimmed(_ styles: [ParagraphStyle]) -> [ParagraphStyle] {
        var result = Array(styles.prefix(maxParagraphs))
        while let last = result.last, last.isDefault { result.removeLast() }
        return result
    }

    /// يزيح أنماط الفقرات بعد استبدال نص (إدراج/حذف/لصق) حتى يبقى
    /// كل نمط على فقرته: ما قبل التعديل ثابت، وما بعده ينزاح بعدد
    /// الفقرات المضافة/المحذوفة، والفقرات الجديدة التي ينشئها
    /// الإدراج ترث نمط فقرة بدايته (Enter يرث اتجاه ومحاذاة سابقه؛
    /// inherited يمرّر النمط الفعّال المحسوم عند Enter وحده).
    /// حذف فاصل بين فقرتين يدمجهما بنمط الأولى، وحذف فقرة
    /// كاملة يبقي نمط الفقرة التي تصعد مكانها كما هو.
    static func adjusted(_ styles: [ParagraphStyle], oldText: String,
                         replacing range: NSRange, with inserted: String,
                         inherited: ParagraphStyle? = nil) -> [ParagraphStyle] {
        let source = oldText as NSString
        let location = min(max(range.location, 0), source.length)
        let length = min(max(range.length, 0), source.length - location)
        let startParagraph = paragraphIndex(in: source, at: location)
        let endParagraph = paragraphIndex(in: source, at: location + length)
        let insertedBreaks = inserted.unicodeScalars.reduce(0) {
            $0 + ($1.value == 0x0A ? 1 : 0)
        }
        let oldCount = paragraphCount(in: oldText)
        let newCount = min(max(oldCount - (endParagraph - startParagraph)
                               + insertedBreaks, 1), maxParagraphs)
        func styleAt(_ index: Int) -> ParagraphStyle {
            styles.indices.contains(index) ? styles[index] : ParagraphStyle()
        }
        var result = Array(repeating: ParagraphStyle(), count: newCount)
        for index in 0..<min(startParagraph, newCount) {
            result[index] = styleAt(index)
        }
        // باقي فقرة نهاية التعديل بعد المجال المحذوف: إن بقي منه
        // نص ففقرته الأخيرة تحتفظ بنمطها هي، لا بنمط فقرة البداية
        // (حذف سطر كامل لا يفرض نمطه على السطر الذي يصعد مكانه).
        let endLocation = location + length
        let remainderRemains = endParagraph > startParagraph
            && endLocation < source.length
            && source.character(at: endLocation) != 0x0A
        let startsAtParagraphStart = location == 0
            || source.character(at: location - 1) == 0x0A
        if startParagraph < newCount {
            result[startParagraph] = insertedBreaks == 0 && remainderRemains
                && startsAtParagraphStart
                ? styleAt(endParagraph) : styleAt(startParagraph)
        }
        if insertedBreaks > 0 {
            let inherit = inherited ?? styleAt(startParagraph)
            let lastNew = min(startParagraph + insertedBreaks, newCount - 1)
            if lastNew > startParagraph {
                for index in (startParagraph + 1)...lastNew {
                    result[index] = inherit
                }
                if remainderRemains {
                    result[lastNew] = styleAt(endParagraph)
                }
            }
        }
        var oldIndex = endParagraph + 1
        while oldIndex < oldCount {
            let newIndex = startParagraph + insertedBreaks + 1
                + (oldIndex - endParagraph - 1)
            if newIndex < newCount { result[newIndex] = styleAt(oldIndex) }
            oldIndex += 1
        }
        return trimmed(result)
    }

    /// يزيح الأنماط عند تغيّر نص كامل (ربط كيبورد الخلية/حقل محرر
    /// الجدول) باستنتاج موضع التعديل من أطول بادئة ولاحقة مشتركتين،
    /// فالكتابة والحذف واللصق والإملاء كلها تبقي كل نمط على فقرته.
    /// إدراج سطر جديد وحده (Enter) يورّث النمط الفعّال المحسوم
    /// لفقرة البداية كما يظهر فعلاً، مثل نص الجسم تماماً.
    static func adjusted(_ styles: [ParagraphStyle], from oldText: String,
                         to newText: String, arabic: Bool = true,
                         defaultAlignment: NSTextAlignment? = nil) -> [ParagraphStyle] {
        guard oldText != newText else { return trimmed(styles) }
        let old = oldText as NSString
        let new = newText as NSString
        var prefix = 0
        let shared = min(old.length, new.length)
        while prefix < shared,
              old.character(at: prefix) == new.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < shared - prefix,
              old.character(at: old.length - 1 - suffix)
                == new.character(at: new.length - 1 - suffix) {
            suffix += 1
        }
        let replaced = NSRange(location: prefix,
                               length: old.length - prefix - suffix)
        let inserted = new.substring(
            with: NSRange(location: prefix,
                          length: new.length - prefix - suffix))
        var inherited: ParagraphStyle?
        if inserted == "\n" {
            let lineRange = old.paragraphRange(
                for: NSRange(location: min(prefix, old.length), length: 0))
            let index = paragraphIndex(in: old, at: prefix)
            inherited = TextFlow.effectiveParagraphStyle(
                old.substring(with: lineRange), arabic: arabic,
                defaultAlignment: defaultAlignment,
                style: styles.indices.contains(index) ? styles[index] : nil)
        }
        return adjusted(styles, oldText: oldText, replacing: replaced,
                        with: inserted, inherited: inherited)
    }

    /// محاذاة فقرة واحدة وحدها دون مسّ اتجاهها ولا بقية الفقرات.
    static func applying(alignment: BoardTextAlignment,
                         to styles: [ParagraphStyle],
                         paragraph index: Int) -> [ParagraphStyle] {
        guard index >= 0, index < maxParagraphs else { return trimmed(styles) }
        var result = styles
        if result.count <= index {
            result += Array(repeating: ParagraphStyle(),
                            count: index - result.count + 1)
        }
        result[index].alignment = alignment
        return trimmed(result)
    }

    /// اتجاه فقرة واحدة وحدها: تنتقل لمحاذاة جهتها الطبيعية، إلا
    /// إن كانت وسطاً/ضبطاً فتبقى محاذاتها ويتغير اتجاهها فقط
    /// (نفس سلوك أزرار RTL/LTR في نص الجسم).
    static func applyingDirection(rightToLeft: Bool,
                                  to styles: [ParagraphStyle],
                                  paragraph index: Int, line: String,
                                  arabic: Bool = true,
                                  defaultAlignment: NSTextAlignment? = nil)
        -> [ParagraphStyle] {
        guard index >= 0, index < maxParagraphs else { return trimmed(styles) }
        var result = styles
        if result.count <= index {
            result += Array(repeating: ParagraphStyle(),
                            count: index - result.count + 1)
        }
        let effective = TextFlow.effectiveParagraphStyle(
            line, arabic: arabic, defaultAlignment: defaultAlignment,
            style: result[index])
        result[index].rightToLeft = rightToLeft
        if effective.alignment == .center
            || effective.alignment == .justified {
            result[index].alignment = effective.alignment
        } else {
            result[index].alignment = rightToLeft ? .right : .left
        }
        return trimmed(result)
    }
}

/// مرساة تسجيل صوتي موضوعة على سطر معين في الصفحة؛ النقر عليها يشغّل/يوقف التسجيل.
struct AudioAnchor: Identifiable, Codable, Equatable {
    var id: UUID
    var fileName: String
    var x: CGFloat
    var y: CGFloat
    var createdAt: Date

    init(id: UUID = UUID(), fileName: String, x: CGFloat, y: CGFloat, createdAt: Date = Date()) {
        self.id = id
        self.fileName = fileName
        self.x = BoardSafe.coord(x)
        self.y = BoardSafe.coord(y)
        self.createdAt = createdAt
    }

    var point: CGPoint { CGPoint(x: BoardSafe.coord(x), y: BoardSafe.coord(y)) }

    private enum CodingKeys: String, CodingKey { case id, fileName, x, y, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        x = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0)
        y = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

/// فيديو مضمّن في الصفحة: الملف نفسه في Documents/CivilBoard/Videos
/// ويُحفظ اسمه فقط هنا (لا Data داخل JSON).
struct BoardVideo: Identifiable, Codable, Equatable {
    var id: UUID
    var fileName: String
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var createdAt: Date

    init(id: UUID = UUID(), fileName: String, rect: CGRect, createdAt: Date = Date()) {
        let s = BoardSafe.rect(rect, minWidth: 30, minHeight: 30)
        self.id = id
        self.fileName = fileName
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
        self.createdAt = createdAt
    }

    init(id: UUID = UUID(), fileName: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, createdAt: Date = Date()) {
        self.id = id
        self.fileName = fileName
        self.x = BoardSafe.coord(x)
        self.y = BoardSafe.coord(y)
        self.w = BoardSafe.extent(w, fallback: 30, min: 30)
        self.h = BoardSafe.extent(h, fallback: 30, min: 30)
        self.createdAt = createdAt
    }

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }

    mutating func setRect(_ newRect: CGRect) {
        let s = BoardSafe.rect(newRect, minWidth: 30, minHeight: 30)
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
    }

    private enum CodingKeys: String, CodingKey {
        case id, fileName, x, y, w, h, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        x = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0)
        y = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0)
        w = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 30, fallback: 30, min: 30)
        h = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 30, fallback: 30, min: 30)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

struct BoardText: Identifiable, Codable, Equatable {
    var id: UUID
    var text: String
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var languageCode: String
    var fontSize: CGFloat
    var isBold: Bool
    var isItalic: Bool
    var isUnderlined: Bool
    var isStrikethrough: Bool
    var alignment: BoardTextAlignment
    var forceRightToLeft: Bool?
    var styleRuns: [TextStyleRun] = []
    var fontName: String? = nil
    /// اتجاه/محاذاة كل فقرة على حدة مفهرسة برقمها؛ فارغة في
    /// الملفات القديمة فتسري محاذاة الصندوق والاتجاه التلقائي.
    var paragraphStyles: [ParagraphStyle] = []

    init(id: UUID = UUID(), text: String, rect: CGRect, languageCode: String, fontSize: CGFloat = PageMetrics.fontSize,
         isBold: Bool = false, isItalic: Bool = false, isUnderlined: Bool = false, isStrikethrough: Bool = false,
         alignment: BoardTextAlignment = .natural, forceRightToLeft: Bool? = nil, styleRuns: [TextStyleRun] = [], fontName: String? = nil, paragraphStyles: [ParagraphStyle] = []) {
        let s = BoardSafe.rect(rect)
        self.id = id
        self.text = text
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
        self.languageCode = languageCode
        self.fontSize = BoardSafe.fontSize(fontSize)
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
        self.isStrikethrough = isStrikethrough
        self.alignment = alignment
        self.forceRightToLeft = forceRightToLeft
        self.styleRuns = styleRuns
        self.fontName = fontName
        self.paragraphStyles = ParagraphStyle.trimmed(paragraphStyles)
    }
    
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    
    var isArabic: Bool {
        if let forceRightToLeft { return forceRightToLeft }
        if text.unicodeScalars.contains(where: { $0.value == 0x061C }) { return true }
        if text.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }) { return true }
        if text.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) { return false }
        return languageCode.lowercased().hasPrefix("ar")
    }
    
    var textAlignment: NSTextAlignment {
        switch alignment {
        case .natural: return isArabic ? .right : .left
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case .justified: return .justified
        }
    }
    
    var baseWritingDirection: NSWritingDirection { isArabic ? .rightToLeft : .leftToRight }
    
    /// الخط الافتراضي: خط Apple النظامي (SF، ويقع تلقائياً على SF Arabic
    /// للحروف العربية في تخطيط النص) بدل Times. يُستخدم فقط عند غياب
    /// fontName صريح محفوظ؛ الخط الصريح القديم يبقى كما هو تماماً.
    /// الحجم هو fontSize نفسه بلا أي معامل تصحيح، فلا يتغيّر موضع
    /// الصندوق ولا قياساته؛ العريض بالوزن والمائل بـ symbolic traits.
    static func defaultSystemFont(size: CGFloat, isBold: Bool, isItalic: Bool) -> UIFont {
        let size = BoardSafe.fontSize(size)
        let base = UIFont.systemFont(ofSize: size, weight: isBold ? .bold : .regular)
        guard isItalic else { return base }
        return applyingTraits(to: base, size: size, isBold: isBold, isItalic: true)
    }

    /// يطبّق/يزيل سمتي العريض والمائل على خط قائم مع تثبيت الحجم.
    /// إن لم يدعم الخط التركيبة المطلوبة يرجع الخط نفسه بالحجم المطلوب
    /// (لا خط بديل آخر) حتى يبقى الشكل والحجم ثابتين قدر الإمكان.
    static func applyingTraits(to base: UIFont, size: CGFloat, isBold: Bool, isItalic: Bool) -> UIFont {
        let size = BoardSafe.fontSize(size)
        var traits = base.fontDescriptor.symbolicTraits
        if isBold { traits.insert(.traitBold) } else { traits.remove(.traitBold) }
        if isItalic { traits.insert(.traitItalic) } else { traits.remove(.traitItalic) }
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else {
            return base.withSize(size)
        }
        return UIFont(descriptor: descriptor, size: size)
    }

    var font: UIFont {
        let size = BoardSafe.fontSize(fontSize)
        if let fontName, let named = UIFont(name: fontName, size: size) { return named }
        return Self.defaultSystemFont(size: size, isBold: isBold, isItalic: isItalic)
    }
    
    func draw(lineSpacing: CGFloat = 1.5) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let styled = TextFlow.attributed(text, font: font, spacing: lineSpacing, color: .black, arabic: isArabic, alignment: textAlignment, paragraphStyles: paragraphStyles)
        let full = NSRange(location: 0, length: styled.length)
        if isUnderlined { styled.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: full) }
        if isStrikethrough { styled.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: full) }
        // تنسيق الأجزاء المحددة فقط (ألوان/خطوط/عريض/مائل/تسطير) فوق تنسيق الصندوق.
        for run in styleRuns {
            let range = NSIntersectionRange(run.range, full)
            guard range.length > 0 else { continue }
            let bold = run.isBold ?? isBold
            let italic = run.isItalic ?? isItalic
            let size = BoardSafe.fontSize(
                BoardSafe.fontSize(run.fontSize ?? fontSize) * BoardSafe.spacing(lineSpacing) / 1.5)
            if let fontName = run.fontName, let named = UIFont(name: fontName, size: size) {
                // خط صريح للجزء: يبقى كما هو.
                styled.addAttribute(.font, value: named, range: range)
            } else if run.isBold != nil || run.isItalic != nil || run.fontSize != nil {
                if let fontName, let named = UIFont(name: fontName, size: size) {
                    // خط صريح للصندوق: نفس العائلة، وتُعدَّل السمات/الحجم فقط.
                    styled.addAttribute(.font, value: Self.applyingTraits(to: named, size: size, isBold: bold, isItalic: italic), range: range)
                } else {
                    styled.addAttribute(.font, value: Self.defaultSystemFont(size: size, isBold: bold, isItalic: italic), range: range)
                }
            }
            if let colorHex = run.colorHex, let color = UIColor(hex: colorHex) {
                styled.addAttribute(.foregroundColor, value: color, range: range)
            }
            if let underlined = run.isUnderlined {
                styled.addAttribute(.underlineStyle, value: underlined ? NSUnderlineStyle.single.rawValue : 0, range: range)
            }
            if let strikethrough = run.isStrikethrough {
                styled.addAttribute(.strikethroughStyle, value: strikethrough ? NSUnderlineStyle.single.rawValue : 0, range: range)
            }
        }
        let baselineShift: CGFloat = TextFlow.baselineShift(font: font, spacing: lineSpacing)
        styled.draw(in: rect.offsetBy(dx: 0, dy: baselineShift))
    }
    
    mutating func setRect(_ newRect: CGRect) {
        let s = BoardSafe.rect(newRect)
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, x, y, w, h, languageCode, fontSize, isBold, isItalic, isUnderlined, isStrikethrough, alignment, forceRightToLeft, styleRuns, fontName, paragraphStyles
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        x = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0)
        y = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0)
        w = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 200, fallback: 200)
        h = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 40, fallback: 40)
        languageCode = try c.decodeIfPresent(String.self, forKey: .languageCode) ?? "en-US"
        fontSize = BoardSafe.fontSize(try c.decodeIfPresent(CGFloat.self, forKey: .fontSize) ?? PageMetrics.fontSize)
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isUnderlined = try c.decodeIfPresent(Bool.self, forKey: .isUnderlined) ?? false
        isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
        alignment = try c.decodeIfPresent(BoardTextAlignment.self, forKey: .alignment) ?? .natural
        forceRightToLeft = try c.decodeIfPresent(Bool.self, forKey: .forceRightToLeft)
        styleRuns = try c.decodeIfPresent([TextStyleRun].self, forKey: .styleRuns) ?? []
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName)
        paragraphStyles = ParagraphStyle.trimmed(
            try c.decodeIfPresent([ParagraphStyle].self, forKey: .paragraphStyles) ?? [])
    }
    
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encode(languageCode, forKey: .languageCode)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(isBold, forKey: .isBold)
        try c.encode(isItalic, forKey: .isItalic)
        try c.encode(isUnderlined, forKey: .isUnderlined)
        try c.encode(isStrikethrough, forKey: .isStrikethrough)
        try c.encode(alignment, forKey: .alignment)
        try c.encodeIfPresent(forceRightToLeft, forKey: .forceRightToLeft)
        if !styleRuns.isEmpty { try c.encode(styleRuns, forKey: .styleRuns) }
        try c.encodeIfPresent(fontName, forKey: .fontName)
        let savedParagraphStyles = ParagraphStyle.trimmed(paragraphStyles)
        if !savedParagraphStyles.isEmpty {
            try c.encode(savedParagraphStyles, forKey: .paragraphStyles)
        }
    }
}

enum BoardPageBackgroundKind: String, Codable {
    case plain
    case importedImage
    case importedPDFPage
}

struct BoardPageBackground: Codable, Equatable {
    var kind: BoardPageBackgroundKind
    var imageData: Data?
    var sourceName: String?
    /// أصل PDF المتجهي (صفحة واحدة) لإعادة الرسم بأي دقة؛ اختياري لتوافق الملفات القديمة.
    var pdfData: Data?
    
    init(kind: BoardPageBackgroundKind = .plain, imageData: Data? = nil, sourceName: String? = nil, pdfData: Data? = nil) {
        self.kind = kind
        self.imageData = imageData
        self.sourceName = sourceName
        self.pdfData = pdfData
    }
    
    static let plain = BoardPageBackground()
    
    static func importedImage(data: Data, sourceName: String?) -> BoardPageBackground {
        BoardPageBackground(kind: .importedImage, imageData: data, sourceName: sourceName)
    }
    
    static func importedPDFPage(data: Data, sourceName: String?, pdfData: Data? = nil) -> BoardPageBackground {
        BoardPageBackground(kind: .importedPDFPage, imageData: data, sourceName: sourceName, pdfData: pdfData)
    }
    
    var image: UIImage? {
        guard let imageData else { return nil }
        // كانت تُفكّ كاملة عند كل بناء واجهة (قائمة صفحات/مكتبة)؛
        // الكاش بمفتاح رخيص من محتوى البيانات نفسها فلا تعرض قديمة.
        let data = imageData
        return RenderCache.shared.image("bg-\(data.cheapKey)") { UIImage(data: data) }
    }
}


// MARK: - Pages shapes & tables (أشكال هندسية وجداول مثل Pages)

enum BoardShapeKind: String, Codable, CaseIterable, Identifiable {
    case line, rectangle, roundedRectangle, circle, ellipse, triangle, rightTriangle
    case diamond, pentagon, hexagon, star, arrowRight, arrowLeft, arrowUp, arrowDown
    case cube, cylinder, cone, pyramid, sphere, trapezoid, parallelogram
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .line: return "خط"
        case .rectangle: return "مستطيل"
        case .roundedRectangle: return "مستطيل مدوّر"
        case .circle: return "دائرة"
        case .ellipse: return "بيضاوي"
        case .triangle: return "مثلث"
        case .rightTriangle: return "مثلث قائم"
        case .diamond: return "معيّن"
        case .pentagon: return "خماسي"
        case .hexagon: return "سداسي"
        case .star: return "نجمة"
        case .arrowRight: return "سهم يمين"
        case .arrowLeft: return "سهم يسار"
        case .arrowUp: return "سهم أعلى"
        case .arrowDown: return "سهم أسفل"
        case .cube: return "مكعب"
        case .cylinder: return "أسطوانة"
        case .cone: return "مخروط"
        case .pyramid: return "هرم"
        case .sphere: return "كرة"
        case .trapezoid: return "شبه منحرف"
        case .parallelogram: return "متوازي أضلاع"
        }
    }
    var systemImage: String {
        switch self {
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "rectangle.roundedtop"
        case .circle: return "circle"
        case .ellipse: return "oval"
        case .triangle, .rightTriangle, .pyramid: return "triangle"
        case .diamond: return "diamond"
        case .pentagon: return "pentagon"
        case .hexagon: return "hexagon"
        case .star: return "star"
        case .arrowRight: return "arrow.right"
        case .arrowLeft: return "arrow.left"
        case .arrowUp: return "arrow.up"
        case .arrowDown: return "arrow.down"
        case .cube: return "cube"
        case .cylinder: return "cylinder"
        case .cone: return "cone"
        case .sphere: return "globe"
        case .trapezoid: return "trapezoid"
        case .parallelogram: return "parallelogram"
        }
    }
    var isGeometry: Bool {
        switch self {
        case .cube, .cylinder, .cone, .pyramid, .sphere, .trapezoid, .parallelogram: return true
        default: return false
        }
    }
}

struct BoardShapeObject: Identifiable, Codable, Equatable {
    var id: UUID
    var kind: BoardShapeKind
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var strokeHex: String?
    var fillHex: String?
    init(id: UUID = UUID(), kind: BoardShapeKind, rect: CGRect, strokeHex: String? = nil, fillHex: String? = nil) {
        self.id = id; self.kind = kind
        let r = BoardSafe.rect(rect)
        x = r.minX; y = r.minY; w = r.width; h = r.height
        self.strokeHex = strokeHex; self.fillHex = fillHex
    }
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    mutating func setRect(_ rect: CGRect) {
        let r = BoardSafe.rect(rect, minWidth: 12, minHeight: 12)
        x = r.minX; y = r.minY; w = r.width; h = r.height
    }

    private enum CodingKeys: String, CodingKey { case id, kind, x, y, w, h, strokeHex, fillHex }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(BoardShapeKind.self, forKey: .kind) ?? .rectangle
        x = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0)
        y = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0)
        w = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 12, fallback: 12)
        h = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 12, fallback: 12)
        strokeHex = try c.decodeIfPresent(String.self, forKey: .strokeHex)
        fillHex = try c.decodeIfPresent(String.self, forKey: .fillHex)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encodeIfPresent(strokeHex, forKey: .strokeHex)
        try c.encodeIfPresent(fillHex, forKey: .fillHex)
    }
}

/// آخر تعديل لعمر على حجم نص الجدول وتباعد أسطره: يُحفظ ويُطبّق
/// تلقائياً على الجداول والخلايا الجديدة، ويبقى بعد إغلاق التطبيق.
enum BoardTableFormatPreferences {
    private static let fontSizeKey = "CivilBoard.Table.FontSize"
    private static let lineSpacingKey = "CivilBoard.Table.LineSpacing"
    static var fontSize: CGFloat {
        let saved = UserDefaults.standard.double(forKey: fontSizeKey)
        return saved.isFinite && saved > 0 ? min(max(CGFloat(saved), 8), 36) : PageMetrics.fontSize
    }
    static var lineSpacing: CGFloat {
        let saved = UserDefaults.standard.double(forKey: lineSpacingKey)
        return saved.isFinite && saved > 0 ? min(max(CGFloat(saved), 1), 2.5) : PageMetrics.lineSpacingMultiplier
    }
    static func save(fontSize: CGFloat, lineSpacing: CGFloat) {
        UserDefaults.standard.set(Double(BoardSafe.finite(fontSize, fallback: PageMetrics.fontSize, min: 8, max: 36)), forKey: fontSizeKey)
        UserDefaults.standard.set(Double(BoardSafe.finite(lineSpacing, fallback: PageMetrics.lineSpacingMultiplier, min: 1, max: 2.5)), forKey: lineSpacingKey)
    }
}

/// صورة داخل خلية جدول: الملف في Documents/CivilBoard/TableImages
/// ولا يُحفظ في JSON إلا اسمه ونسبته، مثل فيديوهات الصفحة.
/// نص الخلية الأساسي (cells) يظهر تحت الصورة، وtextAbove فوقها.
struct BoardTableCellImage: Codable, Equatable {
    var fileName: String
    var aspectRatio: CGFloat
    /// عرض الصورة كنسبة من عرض الخلية (٠٫٣...١) لتغيير حجمها.
    var widthFraction: CGFloat
    var textAbove: String
    /// اتجاه/محاذاة كل فقرة في textAbove على حدة، مفهرسة برقمها.
    /// اختياري: غيابه في الملفات القديمة = الافتراضي القديم
    /// (وسط واتجاه أول حرف قوي)، ولا يُكتب إن كان كله افتراضياً.
    var textAboveParagraphStyles: [ParagraphStyle]?
    init(fileName: String, aspectRatio: CGFloat, widthFraction: CGFloat = 0.92, textAbove: String = "",
         textAboveParagraphStyles: [ParagraphStyle]? = nil) {
        self.fileName = fileName
        self.aspectRatio = BoardSafe.finite(aspectRatio, fallback: 1, min: 0.05, max: 20)
        self.widthFraction = BoardSafe.finite(widthFraction, fallback: 0.92, min: 0.3, max: 1)
        self.textAbove = textAbove
        let trimmed = ParagraphStyle.trimmed(textAboveParagraphStyles ?? [])
        self.textAboveParagraphStyles = trimmed.isEmpty ? nil : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case fileName, aspectRatio, widthFraction, textAbove, textAboveParagraphStyles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        aspectRatio = BoardSafe.finite(try c.decodeIfPresent(CGFloat.self, forKey: .aspectRatio) ?? 1,
                                       fallback: 1, min: 0.05, max: 20)
        widthFraction = BoardSafe.finite(try c.decodeIfPresent(CGFloat.self, forKey: .widthFraction) ?? 0.92,
                                         fallback: 0.92, min: 0.3, max: 1)
        textAbove = try c.decodeIfPresent(String.self, forKey: .textAbove) ?? ""
        let trimmed = ParagraphStyle.trimmed(
            try c.decodeIfPresent([ParagraphStyle].self,
                                  forKey: .textAboveParagraphStyles) ?? [])
        textAboveParagraphStyles = trimmed.isEmpty ? nil : trimmed
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(aspectRatio, forKey: .aspectRatio)
        try c.encode(widthFraction, forKey: .widthFraction)
        try c.encode(textAbove, forKey: .textAbove)
        let trimmed = ParagraphStyle.trimmed(textAboveParagraphStyles ?? [])
        if !trimmed.isEmpty {
            try c.encode(trimmed, forKey: .textAboveParagraphStyles)
        }
    }
    var image: UIImage? {
        let name = fileName
        return RenderCache.shared.image("table-cell-\(name)") {
            UIImage(contentsOfFile: BoardTableImageStore.fileURL(for: name).path)
        }
    }
}

enum BoardTableImageStore {
    static var folderURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CivilBoard/TableImages", isDirectory: true)
    }
    static func fileURL(for fileName: String) -> URL {
        folderURL.appendingPathComponent(URL(fileURLWithPath: fileName).lastPathComponent)
    }
    /// يصغّر الصورة (حد ١٦٠٠) ويحفظها JPEG، ويعيد اسم الملف ونسبة أبعادها.
    static func save(_ image: UIImage) -> (fileName: String, aspectRatio: CGFloat)? {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 1600 / max(size.width, size.height))
        let target = CGSize(width: max((size.width * scale).rounded(), 1),
                            height: max((size.height * scale).rounded(), 1))
        let renderer = UIGraphicsImageRenderer(size: target)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = normalized.jpegData(compressionQuality: 0.85) else { return nil }
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let fileName = "\(UUID().uuidString).jpg"
        do {
            try data.write(to: fileURL(for: fileName), options: .atomic)
        } catch {
            return nil
        }
        return (fileName, BoardSafe.finite(size.width / size.height, fallback: 1, min: 0.05, max: 20))
    }
}

struct BoardTableObject: Identifiable, Codable, Equatable {
    var id: UUID
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var cells: [[String]]
    /// شكل موحد واحد فقط (أبيض بحدود رمادية، بلا صفوف متناوبة وبلا
    /// صف رأس ملوّن). الحقل باقٍ لتوافق الملفات القديمة وMCP ويُتجاهل بصرياً.
    var style: Int
    var fontSize: CGFloat
    var lineSpacing: CGFloat
    var textColorHex: String?
    /// نسب عرض الأعمدة وارتفاع الصفوف (مجموعها ١)؛ nil = متساوية. اختيارية لتوافق الملفات القديمة.
    var columnFractions: [CGFloat]?
    var rowFractions: [CGFloat]?
    /// صور الخلايا بنفس شبكة cells؛ nil في الملفات القديمة.
    var cellImages: [[BoardTableCellImage?]]?
    /// اتجاه/محاذاة كل فقرة داخل كل خلية على حدة: شبكة بنفس أبعاد
    /// cells، وكل عنصر أنماط فقرات نص خليته مفهرسة برقم الفقرة.
    /// اختيارية: nil في الملفات القديمة = الافتراضي القديم لكل
    /// سطر (وسط واتجاه أول حرف قوي)، ولا تُكتب إن كانت كلها
    /// افتراضية فيبقى شكل الملف كما كان.
    var cellParagraphStyles: [[[ParagraphStyle]]]? = nil
    /// لون نص كل خلية على حدة بنفس شبكة cells؛ nil للخلية يعني
    /// لون الجدول كله textColorHex (أو الأسود إن غاب). اختيارية:
    /// nil في الملفات القديمة، ولا تُكتب إن كانت كلها nil فيبقى
    /// شكل الملف كما كان قبل وجودها.
    var cellTextColorHexes: [[String?]]? = nil
    /// مرساة الجدول داخل تدفق نص الصفحة (مثل Pages): موضع حرفي في نص
    /// الصفحة الأساسي يقع الجدول عنده، فإضافة أسطر فارغة (Enter) قبله
    /// تدفعه لأسفل بمقدار سطر وحذفها ترفعه. nil في الملفات القديمة،
    /// وتُشتق تلقائياً عند أول تعديل نص أو سحب دون أن يقفز الجدول.
    var anchorOffset: Int? = nil
    /// إزاحة عمودية ثابتة من نهاية النص قبل المرساة إلى أعلى الجدول
    /// (مسافة الجدول عن النص الذي فوقه). السحب باللمس يحدّثها.
    var anchorYOffset: CGFloat? = nil
    /// سقف دفاعي لشبكة الجدول: عدد ضخم (MCP/ملف تالف) كان يخصّص
    /// ملايين الخلايا ويرسم ForEach لا نهائياً عملياً فينهار التطبيق.
    /// ٢٠٠×٢٠٠ أوسع بكثير من أي جدول صفحة حقيقي.
    static let maxRows = 200
    static let maxColumns = 200

    init(id: UUID = UUID(), rect: CGRect, rows: Int = 4, columns: Int = 4, style: Int = 0) {
        self.id = id
        let r = BoardSafe.rect(rect)
        x = r.minX; y = r.minY; w = r.width; h = r.height
        cells = Array(repeating: Array(repeating: "", count: min(max(columns, 1), Self.maxColumns)),
                      count: min(max(rows, 1), Self.maxRows))
        // الشكل الموحد دائماً مهما طلب المستدعي (توافق MCP دون أنماط).
        self.style = 3
        fontSize = BoardTableFormatPreferences.fontSize
        lineSpacing = BoardTableFormatPreferences.lineSpacing
        textColorHex = nil
    }
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    /// جدول Pages دائماً من الهامش إلى الهامش: العرض الكامل ثابت
    /// مهما تغيّر عدد الأعمدة (الخلايا تتوزع عليه بالتساوي)،
    /// والارتفاع/الموضع العمودي وحدهما يتكيفان داخل الهامش.
    /// الجداول القديمة الأضيق تُمدّ بهذا للعرض الكامل دون مسّ محتواها.
    func fullWidthRect(writable: CGRect) -> CGRect {
        let height = min(max(h.isFinite ? h : 50, min(50, writable.height)),
                         max(writable.height, 1))
        let top = min(max(y.isFinite ? y : writable.minY, writable.minY),
                      max(writable.maxY - height, writable.minY))
        return CGRect(x: writable.minX, y: top,
                      width: max(writable.width, 1), height: height)
    }
    mutating func stretchToMargins(_ writable: CGRect) {
        let r = fullWidthRect(writable: writable)
        x = r.minX; y = r.minY; w = r.width; h = r.height
    }
    var rowCount: Int { min(max(cells.count, 1), Self.maxRows) }
    var columnCount: Int { min(max(cells.map(\.count).max() ?? 1, 1), Self.maxColumns) }
    mutating func setRect(_ rect: CGRect) {
        let r = BoardSafe.rect(rect, minWidth: 60, minHeight: 40)
        x = r.minX; y = r.minY; w = r.width; h = r.height
    }
    mutating func normalizeCells() {
        // قصّ الشبكة الفائضة أولاً حتى لا يوسّع التطبيع جدولاً ضخماً
        // مفكوكاً من ملف تالف إلى كل الصفوف×الأعمدة.
        if cells.count > Self.maxRows { cells = Array(cells.prefix(Self.maxRows)) }
        cells = cells.map { Array($0.prefix(Self.maxColumns)) }
        let cols = columnCount
        cells = cells.map { row in row + Array(repeating: "", count: max(cols - row.count, 0)) }
        if cells.isEmpty { cells = [[""]] }
        if var images = cellImages {
            let rows = cells.count
            if images.count < rows {
                images += Array(repeating: Array<BoardTableCellImage?>(repeating: nil, count: cols), count: rows - images.count)
            } else if images.count > rows {
                images = Array(images.prefix(rows))
            }
            images = images.map { row in
                if row.count < cols {
                    return row + Array<BoardTableCellImage?>(repeating: nil, count: cols - row.count)
                }
                return Array(row.prefix(cols))
            }
            // كلها فارغة = لا حقل أصلاً، مثل الأنماط والألوان:
            // ملف أنظف ومساواة ثابتة بعد حذف آخر صورة/صف/عمود.
            cellImages = images.allSatisfy {
                $0.allSatisfy { $0 == nil }
            } ? nil : images
        }
        if var styles = cellParagraphStyles {
            // شبكة الأنماط تتبع شبكة الخلايا دائماً: زيادة/نقصان
            // الصفوف والأعمدة من المقابض أو المحرر يمدّها/يقصّها
            // من الأخير مثل الصور، فلا ينزاح نمط لخلية أخرى.
            let rows = cells.count
            if styles.count < rows {
                styles += Array(repeating: Array(repeating: [ParagraphStyle](), count: cols),
                                count: rows - styles.count)
            } else if styles.count > rows {
                styles = Array(styles.prefix(rows))
            }
            styles = styles.map { row in
                let fitted = row.count < cols
                    ? row + Array(repeating: [ParagraphStyle](), count: cols - row.count)
                    : Array(row.prefix(cols))
                return fitted.map { ParagraphStyle.trimmed($0) }
            }
            // كلها افتراضية = لا حقل أصلاً: ملف أنظف ومساواة ثابتة
            // فلا تبدو معاينة المقبض مختلفة عن الجدول بلا تغيير.
            cellParagraphStyles = styles.allSatisfy {
                $0.allSatisfy { $0.isEmpty }
            } ? nil : styles
        }
        if var colors = cellTextColorHexes {
            // شبكة الألوان تتبع شبكة الخلايا مثل الصور والأنماط:
            // تُمدّ بـ nil وتُقصّ من الأخير، فلا ينزاح لون لخلية
            // أخرى عند تغيير الصفوف/الأعمدة من الأخير. الإدراج/
            // الحذف من المنتصف يزاح صراحة في دوال insert/remove
            // أدناه قبل أن يصل التطبيع إلى هنا.
            let rows = cells.count
            if colors.count < rows {
                colors += Array(repeating: Array<String?>(repeating: nil, count: cols),
                                count: rows - colors.count)
            } else if colors.count > rows {
                colors = Array(colors.prefix(rows))
            }
            colors = colors.map { row in
                if row.count < cols {
                    return row + Array<String?>(repeating: nil, count: cols - row.count)
                }
                return Array(row.prefix(cols))
            }
            cellTextColorHexes = colors.allSatisfy {
                $0.allSatisfy { $0 == nil }
            } ? nil : colors
        }
    }
    /// أنماط فقرات نص خلية (فارغة = كل سطر على الافتراضي القديم).
    func paragraphStyles(row: Int, col: Int) -> [ParagraphStyle] {
        guard let cellParagraphStyles,
              cellParagraphStyles.indices.contains(row),
              cellParagraphStyles[row].indices.contains(col) else { return [] }
        return cellParagraphStyles[row][col]
    }
    mutating func setCellParagraphStyles(_ styles: [ParagraphStyle],
                                         row: Int, col: Int) {
        normalizeCells()
        guard cells.indices.contains(row), cells[row].indices.contains(col)
        else { return }
        if cellParagraphStyles == nil {
            cellParagraphStyles = Array(
                repeating: Array(repeating: [ParagraphStyle](),
                                 count: columnCount),
                count: rowCount)
        }
        guard var grid = cellParagraphStyles,
              grid.indices.contains(row),
              grid[row].indices.contains(col) else { return }
        grid[row][col] = ParagraphStyle.trimmed(styles)
        cellParagraphStyles = grid
        normalizeCells()
    }
    func cellImage(row: Int, col: Int) -> BoardTableCellImage? {
        guard let cellImages, cellImages.indices.contains(row),
              cellImages[row].indices.contains(col) else { return nil }
        return cellImages[row][col]
    }
    mutating func setCellImage(_ image: BoardTableCellImage?, row: Int, col: Int) {
        normalizeCells()
        if cellImages == nil {
            cellImages = Array(repeating: Array<BoardTableCellImage?>(repeating: nil, count: columnCount), count: rowCount)
        }
        guard var images = cellImages, images.indices.contains(row),
              images[row].indices.contains(col) else { return }
        images[row][col] = image
        cellImages = images.allSatisfy { $0.allSatisfy { $0 == nil } } ? nil : images
    }
    /// لون نص خلية وحدها؛ nil = لون الجدول كله textColorHex.
    func cellTextColorHex(row: Int, col: Int) -> String? {
        guard let cellTextColorHexes,
              cellTextColorHexes.indices.contains(row),
              cellTextColorHexes[row].indices.contains(col)
        else { return nil }
        return cellTextColorHexes[row][col]
    }
    mutating func setCellTextColorHex(_ hex: String?, row: Int, col: Int) {
        normalizeCells()
        guard cells.indices.contains(row), cells[row].indices.contains(col)
        else { return }
        if cellTextColorHexes == nil {
            cellTextColorHexes = Array(
                repeating: Array<String?>(repeating: nil, count: columnCount),
                count: rowCount)
        }
        guard var grid = cellTextColorHexes,
              grid.indices.contains(row),
              grid[row].indices.contains(col) else { return }
        grid[row][col] = hex
        cellTextColorHexes = grid
        normalizeCells()
    }
    /// إدراج صف فارغ عند موضع (يُثبَّت داخل النطاق): الصور
    /// والأنماط والألوان تُزاح مع صفوفها فلا ينتقل أيٌّ منها
    /// لخلية أخرى، بدل أن يقصّها normalizeCells من الأخير.
    mutating func insertTableRow(at index: Int) {
        normalizeCells()
        guard cells.count < Self.maxRows else { return }
        let at = min(max(index, 0), cells.count)
        cells.insert(Array(repeating: "", count: columnCount), at: at)
        if var images = cellImages {
            images.insert(Array<BoardTableCellImage?>(
                repeating: nil, count: columnCount), at: min(at, images.count))
            cellImages = images
        }
        if var styles = cellParagraphStyles {
            styles.insert(Array(repeating: [ParagraphStyle](),
                                count: columnCount),
                          at: min(at, styles.count))
            cellParagraphStyles = styles
        }
        if var colors = cellTextColorHexes {
            colors.insert(Array<String?>(repeating: nil, count: columnCount),
                          at: min(at, colors.count))
            cellTextColorHexes = colors
        }
        normalizeCells()
    }
    /// حذف صف بموضعه مع صوره وأنماطه وألوانه؛ حد أدنى صف واحد.
    mutating func removeTableRow(at index: Int) {
        normalizeCells()
        guard cells.count > 1, cells.indices.contains(index) else { return }
        cells.remove(at: index)
        if var images = cellImages, images.indices.contains(index) {
            images.remove(at: index)
            cellImages = images
        }
        if var styles = cellParagraphStyles, styles.indices.contains(index) {
            styles.remove(at: index)
            cellParagraphStyles = styles
        }
        if var colors = cellTextColorHexes, colors.indices.contains(index) {
            colors.remove(at: index)
            cellTextColorHexes = colors
        }
        normalizeCells()
    }
    /// إدراج عمود فارغ عند موضع: كل الشبكات تُزاح معه.
    mutating func insertTableColumn(at index: Int) {
        normalizeCells()
        guard columnCount < Self.maxColumns else { return }
        let at = min(max(index, 0), columnCount)
        for row in cells.indices {
            cells[row].insert("", at: min(at, cells[row].count))
        }
        if var images = cellImages {
            for row in images.indices {
                images[row].insert(nil, at: min(at, images[row].count))
            }
            cellImages = images
        }
        if var styles = cellParagraphStyles {
            for row in styles.indices {
                styles[row].insert([ParagraphStyle](),
                                   at: min(at, styles[row].count))
            }
            cellParagraphStyles = styles
        }
        if var colors = cellTextColorHexes {
            for row in colors.indices {
                colors[row].insert(nil, at: min(at, colors[row].count))
            }
            cellTextColorHexes = colors
        }
        normalizeCells()
    }
    /// حذف عمود بموضعه مع صوره وأنماطه وألوانه؛ حد أدنى عمود واحد.
    mutating func removeTableColumn(at index: Int) {
        normalizeCells()
        guard columnCount > 1, index >= 0, index < columnCount else { return }
        for row in cells.indices where cells[row].indices.contains(index) {
            cells[row].remove(at: index)
        }
        if var images = cellImages {
            for row in images.indices where images[row].indices.contains(index) {
                images[row].remove(at: index)
            }
            cellImages = images
        }
        if var styles = cellParagraphStyles {
            for row in styles.indices where styles[row].indices.contains(index) {
                styles[row].remove(at: index)
            }
            cellParagraphStyles = styles
        }
        if var colors = cellTextColorHexes {
            for row in colors.indices where colors[row].indices.contains(index) {
                colors[row].remove(at: index)
            }
            cellTextColorHexes = colors
        }
        normalizeCells()
    }
    /// نسب صالحة دائماً: العدد الصحيح، كل نسبة ≥ ٠٫٠٥، والمجموع ١.
    static func resolvedFractions(_ fractions: [CGFloat]?, count: Int) -> [CGFloat] {
        let n = min(max(count, 1), maxRows)
        guard let fractions, fractions.count == n else {
            return Array(repeating: 1 / CGFloat(n), count: n)
        }
        // inf كان يجعل المجموع inf ثم inf/inf = NaN في كل إطار خلية.
        let clamped = fractions.map { BoardSafe.finite($0, fallback: 1 / CGFloat(n), min: 0.05, max: 10) }
        let total = clamped.reduce(0, +)
        guard total.isFinite, total > 0 else { return Array(repeating: 1 / CGFloat(n), count: n) }
        return clamped.map { $0 / total }
    }
    var resolvedColumnFractions: [CGFloat] { Self.resolvedFractions(columnFractions, count: columnCount) }
    var resolvedRowFractions: [CGFloat] { Self.resolvedFractions(rowFractions, count: rowCount) }
    mutating func normalizeFractions() {
        if columnFractions != nil { columnFractions = resolvedColumnFractions }
        if rowFractions != nil { rowFractions = resolvedRowFractions }
    }

    private enum CodingKeys: String, CodingKey {
        case id, x, y, w, h, cells, style, fontSize, lineSpacing, textColorHex
        case columnFractions, rowFractions, cellImages, cellParagraphStyles
        case cellTextColorHexes, anchorOffset, anchorYOffset
    }

    // فك اصطناعي كان يدخل هندسة/خطاً/شبكة بلا أي سقف من ملف تالف؛
    // هنا نفس الحقول ونفس التوافق، مع تثبيت دفاعي فقط.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0)
        y = BoardSafe.coord(try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0)
        w = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 200, fallback: 200)
        h = BoardSafe.extent(try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 100, fallback: 100)
        let rawCells = try c.decodeIfPresent([[String]].self, forKey: .cells) ?? [[""]]
        cells = rawCells.prefix(Self.maxRows).map { Array($0.prefix(Self.maxColumns)) }
        if cells.isEmpty { cells = [[""]] }
        style = try c.decodeIfPresent(Int.self, forKey: .style) ?? 3
        fontSize = BoardSafe.finite(try c.decodeIfPresent(CGFloat.self, forKey: .fontSize)
                                        ?? BoardTableFormatPreferences.fontSize,
                                    fallback: BoardTableFormatPreferences.fontSize, min: 8, max: 72)
        lineSpacing = BoardSafe.finite(try c.decodeIfPresent(CGFloat.self, forKey: .lineSpacing)
                                           ?? BoardTableFormatPreferences.lineSpacing,
                                       fallback: BoardTableFormatPreferences.lineSpacing, min: 0.5, max: 4)
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex)
        columnFractions = try c.decodeIfPresent([CGFloat].self, forKey: .columnFractions)
        rowFractions = try c.decodeIfPresent([CGFloat].self, forKey: .rowFractions)
        cellImages = try c.decodeIfPresent([[BoardTableCellImage?]].self, forKey: .cellImages)
        // شبكة أنماط مقصوصة بسقف الشبكة نفسه من ملف تالف، وكل
        // خلية مقصوصة العناصر الافتراضية الأخيرة؛ كلها فارغة = nil.
        let rawStyles = try c.decodeIfPresent(
            [[[ParagraphStyle]]].self, forKey: .cellParagraphStyles)
        let cappedStyles = rawStyles?.prefix(Self.maxRows).map { row in
            row.prefix(Self.maxColumns).map { ParagraphStyle.trimmed($0) }
        }
        cellParagraphStyles = cappedStyles.flatMap { grid in
            grid.allSatisfy { $0.allSatisfy { $0.isEmpty } } ? nil : grid
        }
        // شبكة ألوان مقصوصة بسقف الشبكة نفسه من ملف تالف؛ كلها
        // nil = nil، وnormalizeCells يزامنها مع cells عند الحاجة.
        let rawColors = try c.decodeIfPresent(
            [[String?]].self, forKey: .cellTextColorHexes)
        let cappedColors = rawColors?.prefix(Self.maxRows).map { row in
            Array(row.prefix(Self.maxColumns))
        }
        cellTextColorHexes = cappedColors.flatMap { grid in
            grid.allSatisfy { $0.allSatisfy { $0 == nil } } ? nil : grid
        }
        anchorOffset = try c.decodeIfPresent(Int.self, forKey: .anchorOffset)
            .map { min(max($0, 0), 10_000_000) }
        anchorYOffset = try c.decodeIfPresent(CGFloat.self, forKey: .anchorYOffset)
            .map { BoardSafe.coord($0) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encode(cells, forKey: .cells)
        try c.encode(style, forKey: .style)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(lineSpacing, forKey: .lineSpacing)
        try c.encodeIfPresent(textColorHex, forKey: .textColorHex)
        try c.encodeIfPresent(columnFractions, forKey: .columnFractions)
        try c.encodeIfPresent(rowFractions, forKey: .rowFractions)
        try c.encodeIfPresent(cellImages, forKey: .cellImages)
        if let cellParagraphStyles,
           !cellParagraphStyles.allSatisfy({ $0.allSatisfy { $0.isEmpty } }) {
            try c.encode(cellParagraphStyles, forKey: .cellParagraphStyles)
        }
        if let cellTextColorHexes,
           !cellTextColorHexes.allSatisfy({ $0.allSatisfy { $0 == nil } }) {
            try c.encode(cellTextColorHexes, forKey: .cellTextColorHexes)
        }
        try c.encodeIfPresent(anchorOffset, forKey: .anchorOffset)
        try c.encodeIfPresent(anchorYOffset, forKey: .anchorYOffset)
    }
}

struct PageExtras: Codable, Equatable {
    var highlights: [Highlight]
    var images: [BoardImage]
    var texts: [BoardText]
    var pageNumber: Int
    var audioAnchors: [AudioAnchor] = []
    var shapes: [BoardShapeObject] = []
    var tables: [BoardTableObject] = []
    var videos: [BoardVideo] = []

    init(highlights: [Highlight] = [], images: [BoardImage] = [], texts: [BoardText] = [], pageNumber: Int = 1, audioAnchors: [AudioAnchor] = [], shapes: [BoardShapeObject] = [], tables: [BoardTableObject] = [], videos: [BoardVideo] = []) {
        self.highlights = highlights
        self.images = images
        self.texts = texts
        self.pageNumber = max(pageNumber, 1)
        self.audioAnchors = audioAnchors
        self.shapes = shapes
        self.tables = tables
        self.videos = videos
    }

    var isEmpty: Bool { highlights.isEmpty && images.isEmpty && texts.isEmpty && audioAnchors.isEmpty && shapes.isEmpty && tables.isEmpty && videos.isEmpty }

    private enum CodingKeys: String, CodingKey { case highlights, images, texts, pageNumber, audioAnchors, shapes, tables, videos }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        highlights = try c.decodeIfPresent([Highlight].self, forKey: .highlights) ?? []
        images = try c.decodeIfPresent([BoardImage].self, forKey: .images) ?? []
        texts = try c.decodeIfPresent([BoardText].self, forKey: .texts) ?? []
        pageNumber = max(try c.decodeIfPresent(Int.self, forKey: .pageNumber) ?? 1, 1)
        audioAnchors = try c.decodeIfPresent([AudioAnchor].self, forKey: .audioAnchors) ?? []
        shapes = try c.decodeIfPresent([BoardShapeObject].self, forKey: .shapes) ?? []
        tables = try c.decodeIfPresent([BoardTableObject].self, forKey: .tables) ?? []
        videos = try c.decodeIfPresent([BoardVideo].self, forKey: .videos) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(highlights, forKey: .highlights)
        try c.encode(images, forKey: .images)
        try c.encode(texts, forKey: .texts)
        try c.encode(pageNumber, forKey: .pageNumber)
        if !audioAnchors.isEmpty { try c.encode(audioAnchors, forKey: .audioAnchors) }
        if !shapes.isEmpty { try c.encode(shapes, forKey: .shapes) }
        if !tables.isEmpty { try c.encode(tables, forKey: .tables) }
        if !videos.isEmpty { try c.encode(videos, forKey: .videos) }
    }
}

/// قوالب جاهزة للصفحات: تصبح خلفية/محتوى عادياً قابلاً للتحرير والبحث والتحديد.
enum PageTemplate: String, Codable, CaseIterable, Identifiable {
    case blank, lined, grid, dotted, cornell, lecture, meeting, planner, diary, todo
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .blank: return "فارغة"
        case .lined: return "مسطّرة"
        case .grid: return "مربعات"
        case .dotted: return "منقّطة"
        case .cornell: return "كورنيل"
        case .lecture: return "محاضرة"
        case .meeting: return "اجتماع"
        case .planner: return "مخطط يومي"
        case .diary: return "يوميات"
        case .todo: return "مهام"
        }
    }
    var systemImage: String {
        switch self {
        case .blank: return "doc"
        case .lined: return "line.3.horizontal"
        case .grid: return "grid"
        case .dotted: return "circle.grid.3x3"
        case .cornell: return "rectangle.split.2x1"
        case .lecture: return "graduationcap"
        case .meeting: return "person.2"
        case .planner: return "calendar.day.timeline.left"
        case .diary: return "book.closed"
        case .todo: return "checklist"
        }
    }
    var seedText: String {
        switch self {
        case .lecture: return "المحاضرة:\nالتاريخ:\n\nالنقاط الرئيسية:\n• \n• \n\nملخص:\n"
        case .meeting: return "الاجتماع:\nالحضور:\nالتاريخ:\n\nجدول الأعمال:\n1. \n2. \n\nقرارات ومهام:\n• \n"
        case .planner: return "اليوم:\n\nالأولويات:\n1. \n2. \n3. \n\nالمواعيد:\n\nملاحظات:\n"
        case .diary: return "التاريخ:\n\nماذا حدث اليوم؟\n\n\nممتن لـ:\n• \n"
        case .todo: return "مهام اليوم:\n☐ \n☐ \n☐ \n☐ \n☐ \n"
        case .cornell: return "العنوان:\n\n\n\n\nالملخص:\n"
        case .blank, .lined, .grid, .dotted: return ""
        }
    }
    func makePage() -> BoardPageData {
        var page = BoardPageData()
        page.template = self
        page.showsWritingGuides = (self != .blank && self != .grid && self != .dotted)
        let seed = seedText
        if !seed.isEmpty {
            let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
            page.extras.texts = [BoardText(id: page.id, text: seed, rect: writable, languageCode: "ar", fontSize: PageMetrics.fontSize)]
        }
        return page
    }
}

struct BoardPageData: Identifiable, Codable, Equatable {
    var id: UUID
    var drawingData: Data
    var extras: PageExtras
    var pageSize: BoardPageSize
    var background: BoardPageBackground
    var showsWritingGuides: Bool
    var margins: PageMargins
    var guides: PageGuides
    var lineSpacing: CGFloat
    var template: PageTemplate? = nil
    /// نص خط اليد المتعرَّف عليه (فهرس للبحث) وبصمة الرسم الذي جاء منه.
    var recognizedHandwritingText: String? = nil
    var recognizedHandwritingStamp: String? = nil
    
    init(id: UUID = UUID(), drawing: PKDrawing = PKDrawing(), extras: PageExtras = PageExtras(), pageSize: BoardPageSize = .a4, background: BoardPageBackground = .plain, showsWritingGuides: Bool = true, margins: PageMargins = .default, guides: PageGuides = .default, lineSpacing: CGFloat = 1.5) {
        self.id = id
        drawingData = drawing.dataRepresentation()
        self.extras = extras
        self.pageSize = pageSize
        self.background = background
        self.showsWritingGuides = showsWritingGuides
        self.margins = margins
        self.guides = guides
        self.lineSpacing = BoardSafe.spacing(lineSpacing)
    }
    
    var drawing: PKDrawing {
        get { (try? PKDrawing(data: drawingData)) ?? PKDrawing() }
        set { drawingData = newValue.dataRepresentation() }
    }
    
    var pageRect: CGRect { pageSize.rect }
    var writableRect: CGRect { PageMetrics.writableRect(for: pageSize, margins: margins) }
    var backgroundImage: UIImage? { background.image }
    var hasImportedBackground: Bool { background.kind != .plain && background.imageData != nil }
    var hasContent: Bool { !drawing.strokes.isEmpty || !extras.isEmpty || hasImportedBackground }
    
    mutating func replaceDrawing(_ newDrawing: PKDrawing) { drawingData = newDrawing.dataRepresentation() }
    
    private enum CodingKeys: String, CodingKey {
        case id, drawingData, extras, pageSize, background, showsWritingGuides, margins, guides, lineSpacing, template, recognizedHandwritingText, recognizedHandwritingStamp
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        drawingData = try c.decodeIfPresent(Data.self, forKey: .drawingData) ?? PKDrawing().dataRepresentation()
        extras = try c.decodeIfPresent(PageExtras.self, forKey: .extras) ?? PageExtras()
        pageSize = try c.decodeIfPresent(BoardPageSize.self, forKey: .pageSize) ?? .a4
        background = try c.decodeIfPresent(BoardPageBackground.self, forKey: .background) ?? .plain
        showsWritingGuides = try c.decodeIfPresent(Bool.self, forKey: .showsWritingGuides) ?? (background.kind == .plain)
        margins = try c.decodeIfPresent(PageMargins.self, forKey: .margins) ?? .default
        guides = try c.decodeIfPresent(PageGuides.self, forKey: .guides) ?? .default
        lineSpacing = BoardSafe.spacing(try c.decodeIfPresent(CGFloat.self, forKey: .lineSpacing) ?? 1.5)
        template = try c.decodeIfPresent(PageTemplate.self, forKey: .template)
        recognizedHandwritingText = try c.decodeIfPresent(String.self, forKey: .recognizedHandwritingText)
        recognizedHandwritingStamp = try c.decodeIfPresent(String.self, forKey: .recognizedHandwritingStamp)
    }
    
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(drawingData, forKey: .drawingData)
        try c.encode(extras, forKey: .extras)
        try c.encode(pageSize, forKey: .pageSize)
        try c.encode(background, forKey: .background)
        try c.encode(showsWritingGuides, forKey: .showsWritingGuides)
        try c.encode(margins, forKey: .margins)
        try c.encode(guides, forKey: .guides)
        try c.encode(lineSpacing, forKey: .lineSpacing)
        try c.encodeIfPresent(template, forKey: .template)
        try c.encodeIfPresent(recognizedHandwritingText, forKey: .recognizedHandwritingText)
        try c.encodeIfPresent(recognizedHandwritingStamp, forKey: .recognizedHandwritingStamp)
    }
}

/// صفحة في سلة المحذوفات: الصفحة كاملة كما كانت، مع موضعها الأصلي
/// وتاريخ حذفها. تُحفظ داخل المستند نفسه فتبقى بعد إغلاق التطبيق،
/// ولا تدخل في ترقيم الصفحات ولا في التصدير حتى تُسترجع.
struct TrashedPage: Identifiable, Codable, Equatable {
    var id: UUID
    var page: BoardPageData
    var originalIndex: Int
    var deletedAt: Date

    init(id: UUID = UUID(), page: BoardPageData, originalIndex: Int, deletedAt: Date = Date()) {
        self.id = id
        self.page = page
        self.originalIndex = max(originalIndex, 0)
        self.deletedAt = deletedAt
    }

    private enum CodingKeys: String, CodingKey { case id, page, originalIndex, deletedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        page = try c.decode(BoardPageData.self, forKey: .page)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? page.id
        originalIndex = max(try c.decodeIfPresent(Int.self, forKey: .originalIndex) ?? 0, 0)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(page, forKey: .page)
        try c.encode(originalIndex, forKey: .originalIndex)
        try c.encode(deletedAt, forKey: .deletedAt)
    }
}

struct BoardDocument: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var pages: [BoardPageData]
    var createdAt: Date
    var modifiedAt: Date
    var pageNumbering: PageNumberingSettings = PageNumberingSettings()
    /// سلة الصفحات المحذوفة (الأحدث أولاً). اختيارية في الترميز:
    /// الملفات القديمة بلا هذا الحقل تُفكّ بسلة فارغة، والسلة الفارغة
    /// لا تُكتب أصلاً فيبقى شكل الملف كما كان.
    var trashedPages: [TrashedPage] = []

    init(id: UUID = UUID(), name: String, pages: [BoardPageData] = [BoardPageData()], createdAt: Date = Date(), modifiedAt: Date = Date(), pageNumbering: PageNumberingSettings = PageNumberingSettings(), trashedPages: [TrashedPage] = []) {
        self.id = id
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed.isEmpty ? "ملف بدون عنوان" : trimmed
        self.pages = pages.isEmpty ? [BoardPageData()] : pages
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.pageNumbering = pageNumbering
        self.trashedPages = trashedPages
        renumberPages()
    }
    
    var firstPage: BoardPageData? { pages.first }
    var pageCount: Int { pages.count }
    
    mutating func renumberPages() {
        for index in pages.indices { pages[index].extras.pageNumber = index + 1 }
    }
    
    mutating func markModified(at date: Date = Date()) { modifiedAt = date }
    
    mutating func ensureAtLeastOnePage() {
        if pages.isEmpty { pages = [BoardPageData()] }
        renumberPages()
    }
    
    private enum CodingKeys: String, CodingKey { case id, name, pages, createdAt, modifiedAt, pageNumbering, trashedPages }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "ملف بدون عنوان"
        pages = try c.decodeIfPresent([BoardPageData].self, forKey: .pages) ?? [BoardPageData()]
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? createdAt
        pageNumbering = try c.decodeIfPresent(PageNumberingSettings.self, forKey: .pageNumbering) ?? PageNumberingSettings()
        trashedPages = try c.decodeIfPresent([TrashedPage].self, forKey: .trashedPages) ?? []
        
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = trimmed.isEmpty ? "ملف بدون عنوان" : trimmed
        if pages.isEmpty { pages = [BoardPageData()] }
        renumberPages()
    }
    
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(pages, forKey: .pages)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(modifiedAt, forKey: .modifiedAt)
        try c.encode(pageNumbering, forKey: .pageNumbering)
        if !trashedPages.isEmpty { try c.encode(trashedPages, forKey: .trashedPages) }
    }
}

extension UIImage {
    /// سقف أطول ضلع بالبكسل لما يُحفظ داخل JSON المستندات: صورة
    /// ٤٨MP كاملة base64 كانت تضخّم ملف الحفظ وذاكرة الترميز/الفك
    /// حتى قتل النظام للتطبيق. ٣٠٠٠px أوضح من أي عرض صفحة/تصدير.
    static let boardMaxStoredPixels: CGFloat = 3000

    /// نسخة مصغّرة للسقف أعلاه مع تصحيح الاتجاه، أو nil إن كانت
    /// الصورة ضمن السقف أصلاً (فتُحفظ كما هي بلا إعادة رسم).
    private func boardDownscaledIfNeeded(opaque: Bool) -> UIImage? {
        let pixelSize = CGSize(width: size.width * scale, height: size.height * scale)
        let longest = max(pixelSize.width, pixelSize.height)
        guard longest.isFinite, longest > Self.boardMaxStoredPixels,
              pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        let ratio = Self.boardMaxStoredPixels / longest
        let target = CGSize(width: max((pixelSize.width * ratio).rounded(), 1),
                            height: max((pixelSize.height * ratio).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// نسخة ضمن سقف التخزين (أطول ضلع ٣٠٠٠px) أو الصورة نفسها إن
    /// كانت ضمنه؛ لتصغير صور المعرض قبل تجميعها في الذاكرة.
    func boardCappedForStorage() -> UIImage {
        boardDownscaledIfNeeded(opaque: false) ?? self
    }

    /// JPEG بأعلى جودة (للصور الملتقطة بالكاميرا) مع تصحيح الاتجاه؛ أسرع وأصغر بكثير من PNG.
    func boardJPEGData(quality: CGFloat = 0.98) -> Data? {
        let safeQuality = BoardSafe.finite(quality, fallback: 0.98, min: 0.1, max: 1)
        if let downscaled = boardDownscaledIfNeeded(opaque: true) {
            return downscaled.jpegData(compressionQuality: safeQuality)
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        if imageOrientation == .up { return jpegData(compressionQuality: safeQuality) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = BoardSafe.finite(scale, fallback: 1, min: 0.1, max: 4)
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: safeQuality)
    }

    func boardPNGData() -> Data? {
        if let downscaled = boardDownscaledIfNeeded(opaque: false) {
            return downscaled.pngData()
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        if imageOrientation == .up, cgImage != nil { return pngData() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = BoardSafe.finite(scale, fallback: 1, min: 0.1, max: 4)
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: size)) }.pngData()
    }
}
