import SwiftUI
import UIKit

// MARK: - Page size

/// Page size and metrics helpers (documentation only; no behavior change).

struct BoardPageSize: Codable, Equatable, Hashable {
    
    var width: CGFloat
    var height: CGFloat
    
    init(width: CGFloat, height: CGFloat) {
        // سقف دفاعي: مقاس ضخم/غير منتهٍ (ملف تالف/MCP) كان ينتج
        // renderer وحلقات تسطير عملاقة. ١٠٠٠٠pt أكبر من أي ورقة.
        self.width = BoardSafe.extent(width, fallback: 595.28)
        self.height = BoardSafe.extent(height, fallback: 841.89)
        self.width = min(self.width, 10_000)
        self.height = min(self.height, 10_000)
    }

    private enum CodingKeys: String, CodingKey { case width, height }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(width: try c.decodeIfPresent(CGFloat.self, forKey: .width) ?? 595.28,
                  height: try c.decodeIfPresent(CGFloat.self, forKey: .height) ?? 841.89)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
    }
    
    init(_ size: CGSize) {
        self.init(width: size.width, height: size.height)
    }
    
    var cgSize: CGSize {
        CGSize(width: width, height: height)
    }
    
    var rect: CGRect {
        CGRect(origin: .zero, size: cgSize)
    }
    
    var isLandscape: Bool {
        width > height
    }
    
    static let a3 = BoardPageSize(width: 841.89, height: 1190.55)
    static let a4 = BoardPageSize(width: 595.28, height: 841.89)
    static let a5 = BoardPageSize(width: 419.53, height: 595.28)
    static let letter = BoardPageSize(width: 612, height: 792)
    static let legal = BoardPageSize(width: 612, height: 1008)
}

// MARK: - Page metrics

enum PageMetrics {
    
    static let defaultSize = BoardPageSize.a4
    static let size = defaultSize.cgSize
    
    static let pointsPerCentimetre: CGFloat = 72 / 2.54
    
    static let marginLeft: CGFloat = 2.5 * pointsPerCentimetre
    static let marginRight: CGFloat = 2.5 * pointsPerCentimetre
    static let marginTop: CGFloat = 2.5 * pointsPerCentimetre
    static let marginBottom: CGFloat = 2.5 * pointsPerCentimetre
    
    static let fontSize: CGFloat = 12
    static let lineSpacingMultiplier: CGFloat = 1.5
    static let lineHeight: CGFloat = fontSize * lineSpacingMultiplier
    static let pageNumberHeight: CGFloat = 24
    
    static var pageRect: CGRect { defaultSize.rect }
    static var writableRect: CGRect { writableRect(for: defaultSize) }
    static var pageNumberRect: CGRect { pageNumberRect(for: defaultSize) }
    static var lineCount: Int { lineCount(for: defaultSize) }
    
    static func pageRect(for pageSize: BoardPageSize) -> CGRect {
        pageSize.rect
    }
    
    static func writableRect(for pageSize: BoardPageSize, margins: PageMargins = .default) -> CGRect {
        // هوامش/مقاس غير منتهية أو سالبة (تجاوزت init) لا تدخل الحساب.
        let safe = PageMargins(top: margins.top, bottom: margins.bottom,
                               left: margins.left, right: margins.right)
        let width = BoardSafe.extent(pageSize.width, fallback: 595.28)
        let height = BoardSafe.extent(pageSize.height, fallback: 841.89)
        guard width > safe.horizontalInsets,
              height > safe.verticalInsets else {
            let inset = min(max(min(width, height) * 0.05, 4), 28)
            return CGRect(x: 0, y: 0, width: width, height: height)
                .insetBy(dx: inset, dy: inset)
        }

        return CGRect(
            x: safe.left,
            y: safe.top,
            width: width - safe.horizontalInsets,
            height: height - safe.verticalInsets
        )
    }
    
    static func pageNumberRect(for pageSize: BoardPageSize, margins: PageMargins = .default) -> CGRect {
        let writable = writableRect(for: pageSize, margins: margins)
        let height = BoardSafe.extent(pageSize.height, fallback: 841.89)
        let bottom = BoardSafe.finite(margins.bottom, fallback: marginBottom, min: 0, max: 2_000)
        let proposedY = max(writable.maxY + 8, height - bottom + 8)
        let maximumY = max(height - pageNumberHeight, 0)

        return CGRect(
            x: writable.minX,
            y: min(proposedY, maximumY),
            width: writable.width,
            height: min(pageNumberHeight, height)
        )
    }
    
    static func lineCount(for pageSize: BoardPageSize, margins: PageMargins = .default) -> Int {
        let raw = floor(writableRect(for: pageSize, margins: margins).height / lineHeight)
        guard raw.isFinite else { return 1 }
        return min(max(Int(min(raw, 100_000)), 1), 100_000)
    }
    
    static func lineY(at index: Int) -> CGFloat {
        lineY(at: index, pageSize: defaultSize)
    }
    
    static func lineY(at index: Int, pageSize: BoardPageSize, margins: PageMargins = .default) -> CGFloat {
        writableRect(for: pageSize, margins: margins).minY
            + CGFloat(min(max(index, 0), 100_000)) * lineHeight
    }
    
    static func nearestLineY(for y: CGFloat) -> CGFloat {
        nearestLineY(for: y, pageSize: defaultSize)
    }
    
    static func nearestLineY(for y: CGFloat, pageSize: BoardPageSize, margins: PageMargins = .default) -> CGFloat {
        let writable = writableRect(for: pageSize, margins: margins)
        guard y.isFinite else { return writable.minY }
        let relative = y - writable.minY
        let index = round(relative / lineHeight)
        let result = writable.minY + index * lineHeight
        return min(max(result, writable.minY), writable.maxY)
    }
    
    static func clampToWritable(_ rect: CGRect) -> CGRect {
        clampToWritable(rect, pageSize: defaultSize)
    }
    
    static func clampToWritable(_ rect: CGRect, pageSize: BoardPageSize, margins: PageMargins = .default) -> CGRect {
        rect.standardized.intersection(writableRect(for: pageSize, margins: margins))
    }
    
    static func clampToPage(_ rect: CGRect) -> CGRect {
        clampToPage(rect, pageSize: defaultSize)
    }
    
    static func clampToPage(_ rect: CGRect, pageSize: BoardPageSize) -> CGRect {
        rect.standardized.intersection(pageRect(for: pageSize))
    }
    
    static func fitWidthScale(
        pageSize: BoardPageSize,
        availableWidth: CGFloat,
        horizontalPadding: CGFloat = 12
    ) -> CGFloat {
        guard pageSize.width.isFinite, pageSize.width > 0,
              availableWidth.isFinite else { return 1 }
        let padding = BoardSafe.finite(horizontalPadding, fallback: 12, min: 0, max: 10_000)
        let usableWidth = max(availableWidth - padding * 2, 1)
        return BoardSafe.finite(usableWidth / pageSize.width, fallback: 1, min: 0.01, max: 100)
    }

    static func displayedHeight(pageSize: BoardPageSize, scale: CGFloat) -> CGFloat {
        BoardSafe.extent(pageSize.height, fallback: 841.89)
            * BoardSafe.finite(scale, fallback: 1, min: 0.01, max: 100)
    }
}

// MARK: - UIColor helpers

extension UIColor {
    
    static let penBlue = UIColor(red: 0.05, green: 0.24, blue: 0.72, alpha: 1)
    static let penRed = UIColor(red: 0.78, green: 0.08, blue: 0.10, alpha: 1)
    
    static let hlYellow = UIColor(red: 1, green: 0.90, blue: 0.12, alpha: 1)
    static let hlGreen = UIColor(red: 0.38, green: 0.91, blue: 0.43, alpha: 1)
    static let hlBlue = UIColor(red: 0.28, green: 0.70, blue: 1, alpha: 1)
    static let hlPink = UIColor(red: 1, green: 0.43, blue: 0.69, alpha: 1)
    
    var rgbaComponents: [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        
        if getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            return [red, green, blue, alpha]
        }
        
        var white: CGFloat = 0
        if getWhite(&white, alpha: &alpha) {
            return [white, white, white, alpha]
        }
        
        guard let converted = cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
              let components = converted.components else {
            return [0, 0, 0, 1]
        }
        
        if components.count >= 4 { return [components[0], components[1], components[2], components[3]] }
        if components.count >= 2 { return [components[0], components[0], components[0], components[1]] }
        return [0, 0, 0, 1]
    }
    
    var hexString: String {
        let components = rgbaComponents
        // مكوّن NaN كان ينهار في Int(round(...)).
        func byte(_ value: CGFloat) -> Int {
            Int(round(BoardSafe.finite(value, fallback: 0, min: 0, max: 1) * 255))
        }
        let red = byte(components[0])
        let green = byte(components[1])
        let blue = byte(components[2])
        let alpha = byte(components[3])
        return String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
    }
    
    convenience init?(hex value: String) {
        var string = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if string.hasPrefix("#") { string.removeFirst() }
        
        guard string.count == 6 || string.count == 8,
              let number = UInt64(string, radix: 16) else { return nil }
        
        let red, green, blue, alpha: CGFloat
        
        if string.count == 8 {
            red = CGFloat((number >> 24) & 0xFF) / 255
            green = CGFloat((number >> 16) & 0xFF) / 255
            blue = CGFloat((number >> 8) & 0xFF) / 255
            alpha = CGFloat(number & 0xFF) / 255
        } else {
            red = CGFloat((number >> 16) & 0xFF) / 255
            green = CGFloat((number >> 8) & 0xFF) / 255
            blue = CGFloat(number & 0xFF) / 255
            alpha = 1
        }
        
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}
