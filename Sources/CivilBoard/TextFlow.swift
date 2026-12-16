import UIKit

enum TextFlow {

    /// مقدار إنزال النص (كنسبة من حجم الخط) ليجلس على السطر كالكتابة اليدوية. زد الرقم لإنزال أكثر وقلّله لإنزال أقل.
    static let baselineDropRatio: CGFloat = 0.25

    /// رفع الكتابة للأعلى كنسبة (2%) من ارتفاع السطر. بما أن ارتفاع السطر = حجم الخط × التباعد فالنسبة تبقى ثابتة مهما غيّرت تباعد الأسطر.
    static let baselineRaiseRatio: CGFloat = 0

    /// الإزاحة الكاملة للأسفل: وزن الـ descender + الإنزال الإضافي. تُستخدم في الرسم وفي حقل الكتابة ليتطابقا.
    static func baselineShift(font: UIFont, spacing: CGFloat) -> CGFloat {
        let scaled: UIFont = font.withSize(font.pointSize * spacing / 1.5)
        let lineHeight: CGFloat = font.pointSize * spacing
        return -scaled.descender + scaled.pointSize * baselineDropRatio - lineHeight * baselineRaiseRatio
    }

    // MARK: - Equations (inline)

    /// المعادلة تُخزَّن داخل النص كالتالي: U+FFFC + كود LaTeX + U+E001 (الفراغات تُستبدل بـ NBSP لئلا ينكسر السطر داخلها).
    static let equationStartUnit: unichar = 0xFFFC
    static let equationEndUnit: unichar = 0xE001

    static func equationToken(_ latex: String) -> String {
        var cleaned: String = latex
        cleaned = cleaned.replacingOccurrences(of: "\u{FFFC}", with: "")
        cleaned = cleaned.replacingOccurrences(of: "\u{E001}", with: "")
        cleaned = cleaned.replacingOccurrences(of: "\n", with: " ")
        cleaned = cleaned.replacingOccurrences(of: "\r", with: " ")
        cleaned = cleaned.replacingOccurrences(of: " ", with: "\u{00A0}")
        return "\u{FFFC}" + cleaned + "\u{E001}"
    }

    static func equationRanges(in source: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        let length: Int = source.length
        var index: Int = 0
        while index < length {
            if source.character(at: index) == equationStartUnit {
                var end: Int = index + 1
                while end < length && source.character(at: end) != equationEndUnit && source.character(at: end) != equationStartUnit { end += 1 }
                if end < length && source.character(at: end) == equationEndUnit {
                    ranges.append(NSRange(location: index, length: end - index + 1))
                    index = end + 1
                    continue
                }
            }
            index += 1
        }
        return ranges
    }

    static func latex(in source: NSString, range: NSRange) -> String {
        guard range.length >= 2 else { return "" }
        let inner: NSRange = NSRange(location: range.location + 1, length: range.length - 2)
        return source.substring(with: inner).replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// يحوّل رموز المعادلات في النص المنسَّق إلى صور (مرفقات). الحقل الشفاف يحجز المكان فقط ولا يرسم شيئاً.
    private static func applyEquations(to result: NSMutableAttributedString, source: NSString, font: UIFont, color: UIColor) {
        let ranges: [NSRange] = equationRanges(in: source)
        if ranges.isEmpty { return }
        let visible: Bool = color.cgColor.alpha > 0.01
        let size: CGFloat = font.pointSize
        let hidden: UIFont = UIFont.systemFont(ofSize: 0.01)
        for range in ranges {
            if range.length > 1 {
                let tail = NSRange(location: range.location + 1, length: range.length - 1)
                result.addAttributes([.font: hidden, .foregroundColor: UIColor.clear], range: tail)
            }
            let rendered: MathRendered = MathRenderer.render(latex: latex(in: source, range: range), fontSize: size)
            let attachment = NSTextAttachment()
            attachment.image = visible ? rendered.image : rendered.placeholder
            attachment.bounds = CGRect(x: 0, y: -rendered.descent, width: rendered.size.width, height: rendered.size.height)
            result.addAttribute(.attachment, value: attachment, range: NSRange(location: range.location, length: 1))
        }
    }

    static func attributes(_ line: String, font: UIFont, spacing: CGFloat, color: UIColor, arabic: Bool, alignment: NSTextAlignment? = nil) -> [NSAttributedString.Key: Any] {
        let letter = line.unicodeScalars.first { $0.properties.isAlphabetic }
        let rightToLeft = letter.map { (0x0590...0x08FF).contains($0.value) } ?? arabic
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        style.alignment = alignment ?? (rightToLeft ? .right : .left)
        style.minimumLineHeight = font.pointSize * spacing
        style.maximumLineHeight = font.pointSize * spacing
        let scaledFont: UIFont = font.withSize(font.pointSize * spacing / 1.5)
        return [.font: scaledFont, .foregroundColor: color, .paragraphStyle: style]
    }

    static func attributed(_ text: String, font: UIFont, spacing: CGFloat, color: UIColor, arabic: Bool, alignment: NSTextAlignment? = nil) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: text)
        let source = text as NSString
        var location = 0
        while location < source.length {
            let range = source.paragraphRange(for: NSRange(location: location, length: 0))
            result.setAttributes(attributes(source.substring(with: range), font: font, spacing: spacing, color: color, arabic: arabic, alignment: alignment), range: range)
            location = NSMaxRange(range)
        }
        applyEquations(to: result, source: source, font: font.withSize(font.pointSize * spacing / 1.5), color: color)
        return result
    }
}
