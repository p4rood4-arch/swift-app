import Foundation
import UIKit
import PencilKit

extension Notification.Name {
    /// زر الجدول في الكيبورد يطلب جدولاً حقيقياً (لا نصاً مرسوماً).
    static let civilBoardInsertTable = Notification.Name("CivilBoard.InsertTable")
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
        self.top = max(top, 0)
        self.bottom = max(bottom, 0)
        self.left = max(left, 0)
        self.right = max(right, 0)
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
        self.startAt = startAt
        self.showsOnFirstPage = showsOnFirstPage
    }

    /// تسمية الصفحة ذات الفهرس pageIndex، أو nil إن كان الترقيم مخفياً
    /// أو كانت الصفحة الأولى بلا إظهار.
    func label(pageIndex: Int) -> String? {
        guard isVisible, pageIndex >= 0 else { return nil }
        if pageIndex == 0, !showsOnFirstPage { return nil }
        return format.label(for: startAt + pageIndex)
    }

    private enum CodingKeys: String, CodingKey {
        case isVisible, format, startAt, showsOnFirstPage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isVisible = try c.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        format = try c.decodeIfPresent(PageNumberFormat.self, forKey: .format) ?? .decimal
        startAt = try c.decodeIfPresent(Int.self, forKey: .startAt) ?? 1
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
        let s = rawRect.standardized
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
        colorHex = color.hexString
    }
    
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    var color: UIColor { UIColor(hex: colorHex) ?? .hlYellow }
    
    mutating func setRect(_ newRect: CGRect) {
        let s = newRect.standardized
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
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
        self.x = x
        self.y = y
        self.w = max(w, 1)
        self.h = max(h, 1)
        self.pngData = pngData
        self.rotation = rotation
        self.cropRect = cropRect
    }
    
    init(id: UUID = UUID(), rect: CGRect, pngData: Data, rotation: Double = 0, cropRect: CGRect? = nil) {
        let s = rect.standardized
        self.id = id
        x = s.minX
        y = s.minY
        w = max(s.width, 1)
        h = max(s.height, 1)
        self.pngData = pngData
        self.rotation = rotation
        self.cropRect = cropRect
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
        let pixelRect = CGRect(
            x: cropRect.minX * CGFloat(cgImage.width),
            y: cropRect.minY * CGFloat(cgImage.height),
            width: cropRect.width * CGFloat(cgImage.width),
            height: cropRect.height * CGFloat(cgImage.height)
        )
        guard let cropped = cgImage.cropping(to: pixelRect) else { return original }
        return UIImage(cgImage: cropped, scale: original.scale, orientation: original.imageOrientation)
    }
    
    var aspectRatio: CGFloat { h > 0 ? w / h : 1 }
    
    mutating func setRect(_ newRect: CGRect) {
        let s = newRect.standardized
        x = s.minX
        y = s.minY
        w = max(s.width, 1)
        h = max(s.height, 1)
    }
    
    private enum CodingKeys: String, CodingKey {
        case id, x, y, w, h, pngData, jpegData, rotation, cropRect
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = try c.decode(CGFloat.self, forKey: .x)
        y = try c.decode(CGFloat.self, forKey: .y)
        w = max(try c.decode(CGFloat.self, forKey: .w), 1)
        h = max(try c.decode(CGFloat.self, forKey: .h), 1)
        if let png = try c.decodeIfPresent(Data.self, forKey: .pngData) {
            pngData = png
        } else {
            let legacy = try c.decode(Data.self, forKey: .jpegData)
            pngData = UIImage(data: legacy)?.boardPNGData() ?? legacy
        }
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        cropRect = try c.decodeIfPresent(CGRect.self, forKey: .cropRect)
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

    var range: NSRange { NSRange(location: max(location, 0), length: max(length, 0)) }

    /// يزيح المجالات بعد استبدال نص (إدراج/حذف) حتى يبقى التنسيق على حروفه.
    static func adjusted(_ runs: [TextStyleRun], replacing range: NSRange, withLength newLength: Int) -> [TextStyleRun] {
        let delta = newLength - range.length
        var result: [TextStyleRun] = []
        for var run in runs {
            let start = run.location
            let end = run.location + run.length
            if end <= range.location {
                result.append(run)
            } else if start >= NSMaxRange(range) {
                run.location += delta
                result.append(run)
            } else {
                // تداخل مع الجزء المستبدَل: نقصّ ما حُذف ونبقي الباقي.
                let keepBefore = max(min(end, range.location) - start, 0)
                let keepAfterStart = max(start, NSMaxRange(range))
                let keepAfter = max(end - keepAfterStart, 0)
                if keepBefore > 0 {
                    var before = run
                    before.length = keepBefore
                    result.append(before)
                }
                if keepAfter > 0 {
                    var after = run
                    after.location = keepAfterStart + delta
                    after.length = keepAfter
                    result.append(after)
                }
            }
        }
        return result.filter { $0.length > 0 }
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
        self.x = x
        self.y = y
        self.createdAt = createdAt
    }

    var point: CGPoint { CGPoint(x: x, y: y) }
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
        let s = rect.standardized
        self.id = id
        self.fileName = fileName
        x = s.minX
        y = s.minY
        w = max(s.width, 30)
        h = max(s.height, 30)
        self.createdAt = createdAt
    }

    init(id: UUID = UUID(), fileName: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, createdAt: Date = Date()) {
        self.id = id
        self.fileName = fileName
        self.x = x
        self.y = y
        self.w = max(w, 30)
        self.h = max(h, 30)
        self.createdAt = createdAt
    }

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }

    mutating func setRect(_ newRect: CGRect) {
        let s = newRect.standardized
        x = s.minX
        y = s.minY
        w = max(s.width, 30)
        h = max(s.height, 30)
    }

    private enum CodingKeys: String, CodingKey {
        case id, fileName, x, y, w, h, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        x = try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0
        w = max(try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 30, 30)
        h = max(try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 30, 30)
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

    init(id: UUID = UUID(), text: String, rect: CGRect, languageCode: String, fontSize: CGFloat = PageMetrics.fontSize,
         isBold: Bool = false, isItalic: Bool = false, isUnderlined: Bool = false, isStrikethrough: Bool = false,
         alignment: BoardTextAlignment = .natural, forceRightToLeft: Bool? = nil, styleRuns: [TextStyleRun] = [], fontName: String? = nil) {
        let s = rect.standardized
        self.id = id
        self.text = text
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
        self.languageCode = languageCode
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
        self.isStrikethrough = isStrikethrough
        self.alignment = alignment
        self.forceRightToLeft = forceRightToLeft
        self.styleRuns = styleRuns
        self.fontName = fontName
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
        let base = UIFont.systemFont(ofSize: size, weight: isBold ? .bold : .regular)
        guard isItalic else { return base }
        return applyingTraits(to: base, size: size, isBold: isBold, isItalic: true)
    }

    /// يطبّق/يزيل سمتي العريض والمائل على خط قائم مع تثبيت الحجم.
    /// إن لم يدعم الخط التركيبة المطلوبة يرجع الخط نفسه بالحجم المطلوب
    /// (لا خط بديل آخر) حتى يبقى الشكل والحجم ثابتين قدر الإمكان.
    static func applyingTraits(to base: UIFont, size: CGFloat, isBold: Bool, isItalic: Bool) -> UIFont {
        var traits = base.fontDescriptor.symbolicTraits
        if isBold { traits.insert(.traitBold) } else { traits.remove(.traitBold) }
        if isItalic { traits.insert(.traitItalic) } else { traits.remove(.traitItalic) }
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else {
            return base.withSize(size)
        }
        return UIFont(descriptor: descriptor, size: size)
    }

    var font: UIFont {
        if let fontName, let named = UIFont(name: fontName, size: fontSize) { return named }
        return Self.defaultSystemFont(size: fontSize, isBold: isBold, isItalic: isItalic)
    }
    
    func draw(lineSpacing: CGFloat = 1.5) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let styled = TextFlow.attributed(text, font: font, spacing: lineSpacing, color: .black, arabic: isArabic, alignment: textAlignment)
        let full = NSRange(location: 0, length: styled.length)
        if isUnderlined { styled.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: full) }
        if isStrikethrough { styled.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: full) }
        // تنسيق الأجزاء المحددة فقط (ألوان/خطوط/عريض/مائل/تسطير) فوق تنسيق الصندوق.
        for run in styleRuns {
            let range = NSIntersectionRange(run.range, full)
            guard range.length > 0 else { continue }
            let bold = run.isBold ?? isBold
            let italic = run.isItalic ?? isItalic
            let size = (run.fontSize ?? fontSize) * lineSpacing / 1.5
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
        let s = newRect.standardized
        x = s.minX
        y = s.minY
        w = s.width
        h = s.height
    }
    
    private enum CodingKeys: String, CodingKey {
        case id, text, x, y, w, h, languageCode, fontSize, isBold, isItalic, isUnderlined, isStrikethrough, alignment, forceRightToLeft, styleRuns, fontName
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        x = try c.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0
        w = try c.decodeIfPresent(CGFloat.self, forKey: .w) ?? 200
        h = try c.decodeIfPresent(CGFloat.self, forKey: .h) ?? 40
        languageCode = try c.decodeIfPresent(String.self, forKey: .languageCode) ?? "en-US"
        fontSize = try c.decodeIfPresent(CGFloat.self, forKey: .fontSize) ?? PageMetrics.fontSize
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isUnderlined = try c.decodeIfPresent(Bool.self, forKey: .isUnderlined) ?? false
        isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
        alignment = try c.decodeIfPresent(BoardTextAlignment.self, forKey: .alignment) ?? .natural
        forceRightToLeft = try c.decodeIfPresent(Bool.self, forKey: .forceRightToLeft)
        styleRuns = try c.decodeIfPresent([TextStyleRun].self, forKey: .styleRuns) ?? []
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName)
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
        return UIImage(data: imageData)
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
        let r = rect.standardized
        x = r.minX; y = r.minY; w = r.width; h = r.height
        self.strokeHex = strokeHex; self.fillHex = fillHex
    }
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    mutating func setRect(_ rect: CGRect) {
        let r = rect.standardized
        x = r.minX; y = r.minY; w = max(r.width, 12); h = max(r.height, 12)
    }
}

/// آخر تعديل لعمر على حجم نص الجدول وتباعد أسطره: يُحفظ ويُطبّق
/// تلقائياً على الجداول والخلايا الجديدة، ويبقى بعد إغلاق التطبيق.
enum BoardTableFormatPreferences {
    private static let fontSizeKey = "CivilBoard.Table.FontSize"
    private static let lineSpacingKey = "CivilBoard.Table.LineSpacing"
    static var fontSize: CGFloat {
        let saved = UserDefaults.standard.double(forKey: fontSizeKey)
        return saved > 0 ? min(max(CGFloat(saved), 8), 36) : PageMetrics.fontSize
    }
    static var lineSpacing: CGFloat {
        let saved = UserDefaults.standard.double(forKey: lineSpacingKey)
        return saved > 0 ? min(max(CGFloat(saved), 1), 2.5) : PageMetrics.lineSpacingMultiplier
    }
    static func save(fontSize: CGFloat, lineSpacing: CGFloat) {
        UserDefaults.standard.set(Double(min(max(fontSize, 8), 36)), forKey: fontSizeKey)
        UserDefaults.standard.set(Double(min(max(lineSpacing, 1), 2.5)), forKey: lineSpacingKey)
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
    init(fileName: String, aspectRatio: CGFloat, widthFraction: CGFloat = 0.92, textAbove: String = "") {
        self.fileName = fileName
        self.aspectRatio = max(aspectRatio, 0.05)
        self.widthFraction = min(max(widthFraction, 0.3), 1)
        self.textAbove = textAbove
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
        guard size.width > 0, size.height > 0 else { return nil }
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
        return (fileName, size.width / size.height)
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
    /// مرساة الجدول داخل تدفق نص الصفحة (مثل Pages): موضع حرفي في نص
    /// الصفحة الأساسي يقع الجدول عنده، فإضافة أسطر فارغة (Enter) قبله
    /// تدفعه لأسفل بمقدار سطر وحذفها ترفعه. nil في الملفات القديمة،
    /// وتُشتق تلقائياً عند أول تعديل نص أو سحب دون أن يقفز الجدول.
    var anchorOffset: Int? = nil
    /// إزاحة عمودية ثابتة من نهاية النص قبل المرساة إلى أعلى الجدول
    /// (مسافة الجدول عن النص الذي فوقه). السحب باللمس يحدّثها.
    var anchorYOffset: CGFloat? = nil
    init(id: UUID = UUID(), rect: CGRect, rows: Int = 4, columns: Int = 4, style: Int = 0) {
        self.id = id
        let r = rect.standardized
        x = r.minX; y = r.minY; w = r.width; h = r.height
        cells = Array(repeating: Array(repeating: "", count: max(columns, 1)), count: max(rows, 1))
        // الشكل الموحد دائماً مهما طلب المستدعي (توافق MCP دون أنماط).
        self.style = 3
        fontSize = BoardTableFormatPreferences.fontSize
        lineSpacing = BoardTableFormatPreferences.lineSpacing
        textColorHex = nil
    }
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h).standardized }
    var rowCount: Int { max(cells.count, 1) }
    var columnCount: Int { max(cells.map(\.count).max() ?? 1, 1) }
    mutating func setRect(_ rect: CGRect) {
        let r = rect.standardized
        x = r.minX; y = r.minY; w = max(r.width, 60); h = max(r.height, 40)
    }
    mutating func normalizeCells() {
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
            cellImages = images
        }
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
        guard cellImages!.indices.contains(row), cellImages![row].indices.contains(col) else { return }
        cellImages![row][col] = image
        if cellImages!.allSatisfy({ $0.allSatisfy { $0 == nil } }) { cellImages = nil }
    }
    /// نسب صالحة دائماً: العدد الصحيح، كل نسبة ≥ ٠٫٠٥، والمجموع ١.
    static func resolvedFractions(_ fractions: [CGFloat]?, count: Int) -> [CGFloat] {
        let n = max(count, 1)
        guard let fractions, fractions.count == n else {
            return Array(repeating: 1 / CGFloat(n), count: n)
        }
        let clamped = fractions.map { max($0, 0.05) }
        let total = clamped.reduce(0, +)
        guard total > 0 else { return Array(repeating: 1 / CGFloat(n), count: n) }
        return clamped.map { $0 / total }
    }
    var resolvedColumnFractions: [CGFloat] { Self.resolvedFractions(columnFractions, count: columnCount) }
    var resolvedRowFractions: [CGFloat] { Self.resolvedFractions(rowFractions, count: rowCount) }
    mutating func normalizeFractions() {
        if columnFractions != nil { columnFractions = resolvedColumnFractions }
        if rowFractions != nil { rowFractions = resolvedRowFractions }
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
        self.lineSpacing = lineSpacing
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
        lineSpacing = try c.decodeIfPresent(CGFloat.self, forKey: .lineSpacing) ?? 1.5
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
    /// JPEG بأعلى جودة (للصور الملتقطة بالكاميرا) مع تصحيح الاتجاه؛ أسرع وأصغر بكثير من PNG.
    func boardJPEGData(quality: CGFloat = 0.98) -> Data? {
        if imageOrientation == .up { return jpegData(compressionQuality: quality) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: quality)
    }
    
    func boardPNGData() -> Data? {
        if imageOrientation == .up, cgImage != nil { return pngData() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: size)) }.pngData()
    }
}
