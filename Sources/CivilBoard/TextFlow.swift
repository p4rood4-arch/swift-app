// Text flow helpers; CI retry after hosted macOS runner acquisition failure, documentation only.
import UIKit

enum TextFlow {

    // MARK: - Apple system font (خط Apple النظامي)

    /// خط Apple النظامي (SF للنص اللاتيني، والخط العربي النظامي تلقائياً
    /// للحروف العربية عبر fallback النظام) بدل Times. هذا هو الافتراضي
    /// الجديد للنصوص التي لم يُحفظ لها خط صريح؛ الخطوط الصريحة المحفوظة
    /// (fontName / styleRuns) تبقى كما هي ولا تُمسّ.
    /// عقد الدمج: BoardText.font في BoardModels يجب أن يستخدم هذه الدالة
    /// عند غياب fontName بدل أسماء TimesNewRomanPS*، مع تمرير isBold/isItalic.
    static func appleFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> UIFont {
        let size = BoardSafe.fontSize(size)
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        guard italic, let descriptor = base.fontDescriptor.withSymbolicTraits(
            bold ? [.traitBold, .traitItalic] : [.traitItalic]) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    /// مقدار إنزال النص (كنسبة من حجم الخط) ليجلس على السطر كالكتابة اليدوية. زد الرقم لإنزال أكثر وقلّله لإنزال أقل.
    static let baselineDropRatio: CGFloat = 0.25

    /// رفع الكتابة للأعلى كنسبة (2%) من ارتفاع السطر. بما أن ارتفاع السطر = حجم الخط × التباعد فالنسبة تبقى ثابتة مهما غيّرت تباعد الأسطر.
    static let baselineRaiseRatio: CGFloat = 0

    /// الإزاحة الكاملة للأسفل: وزن الـ descender + الإنزال الإضافي. تُستخدم في الرسم وفي حقل الكتابة ليتطابقا.
    static func baselineShift(font: UIFont, spacing: CGFloat) -> CGFloat {
        let spacing = BoardSafe.spacing(spacing)
        let pointSize = BoardSafe.fontSize(font.pointSize)
        let scaled: UIFont = font.withSize(BoardSafe.fontSize(pointSize * spacing / 1.5))
        let lineHeight: CGFloat = pointSize * spacing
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
        guard range.location >= 0, range.length >= 2,
              range.location + range.length <= source.length else { return "" }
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

    /// الاتجاه التلقائي لفقرة بلا نمط صريح: علامة اتجاه صريحة
    /// (تتركها الممحاة مكان الكلمة المحذوفة) تحسم قبل أول حرف،
    /// فحذف أول كلمة عربية من سطر مختلط لا يقلب اتجاه بقية السطر.
    private static func autoRightToLeft(_ line: String, arabic: Bool) -> Bool {
        var mark: UnicodeScalar?
        for scalar in line.unicodeScalars {
            if scalar.properties.isAlphabetic { break }
            if scalar.value == 0x061C || scalar.value == 0x200F || scalar.value == 0x200E {
                mark = scalar
                break
            }
        }
        if let mark { return mark.value != 0x200E }
        let letter = line.unicodeScalars.first { $0.properties.isAlphabetic }
        return letter.map { (0x0590...0x08FF).contains($0.value) } ?? arabic
    }

    /// النمط الفعّال المحسوم لفقرة: نمطها الصريح أولاً، ثم محاذاة
    /// الصندوق الافتراضية، ثم اتجاه أول حرف قوي. يُستخدم عند Enter
    /// ليرث السطر الجديد اتجاه ومحاذاة سابقه كما يظهران فعلاً.
    static func effectiveParagraphStyle(_ line: String, arabic: Bool,
                                        defaultAlignment: NSTextAlignment?,
                                        style: ParagraphStyle?) -> ParagraphStyle {
        let rightToLeft = style?.rightToLeft ?? autoRightToLeft(line, arabic: arabic)
        let naturalSide: BoardTextAlignment = rightToLeft ? .right : .left
        let alignment: BoardTextAlignment
        if let explicit = style?.alignment {
            alignment = explicit == .natural ? naturalSide : explicit
        } else if let defaultAlignment {
            let fallback = BoardTextAlignment(nstextAlignment: defaultAlignment)
            alignment = fallback == .natural ? naturalSide : fallback
        } else {
            alignment = naturalSide
        }
        return ParagraphStyle(alignment: alignment, rightToLeft: rightToLeft)
    }

    static func attributes(_ line: String, font: UIFont, spacing: CGFloat, color: UIColor, arabic: Bool, alignment: NSTextAlignment? = nil, paragraphStyle: ParagraphStyle? = nil) -> [NSAttributedString.Key: Any] {
        // نمط الفقرة الصريح (اتجاه/محاذاة هذا السطر وحده) يسبق
        // محاذاة الصندوق والاتجاه التلقائي؛ غيابه = السلوك القديم.
        let effective = effectiveParagraphStyle(line, arabic: arabic,
                                                defaultAlignment: alignment,
                                                style: paragraphStyle)
        let rightToLeft = effective.rightToLeft ?? arabic
        // تباعد/حجم NaN كان ينتج paragraphStyle وخطاً غير صالحين.
        let spacing = BoardSafe.spacing(spacing)
        let pointSize = BoardSafe.fontSize(font.pointSize)
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        style.alignment = effective.alignment?.nsAlignment
            ?? (rightToLeft ? .right : .left)
        style.minimumLineHeight = pointSize * spacing
        style.maximumLineHeight = pointSize * spacing
        let scaledFont: UIFont = font.withSize(BoardSafe.fontSize(pointSize * spacing / 1.5))
        return [.font: scaledFont, .foregroundColor: color, .paragraphStyle: style]
    }

    /// نص خلية جدول منسَّق فقرةً فقرة: لكل سطر اتجاهه ومحاذاته
    /// المستقلان، وغياب النمط = سلوك الخلية القديم تماماً (وسط
    /// واتجاه أول حرف قوي). حجم الخط هو حجم الجدول المحفوظ نفسه
    /// بلا معامل تصغير نص الجسم، وارتفاع السطر = قيادة الخط +
    /// الحجم×(التباعد−١) كما كان يرسمه SwiftUI Text قبلاً، فلا
    /// يتغير الحجم ولا التباعد المحفوظان. يُستخدم في عرض الجدول
    /// وفي PDF معاً لأنهما يرسمان BoardTableView نفسه.
    static func tableCellAttributed(_ text: String, font: UIFont,
                                    lineSpacing: CGFloat, color: UIColor,
                                    paragraphStyles: [ParagraphStyle] = [])
        -> NSAttributedString {
        let result = NSMutableAttributedString(string: text)
        let source = text as NSString
        let spacing = BoardSafe.finite(lineSpacing, fallback: 1.5,
                                       min: 0.5, max: 4)
        let lineHeight = font.lineHeight
            + BoardSafe.fontSize(font.pointSize) * (spacing - 1)
        var location = 0
        var paragraphIndex = 0
        while location < source.length {
            let range = source.paragraphRange(
                for: NSRange(location: location, length: 0))
            guard range.length > 0, NSMaxRange(range) > location else { break }
            let style = paragraphStyles.indices.contains(paragraphIndex)
                ? paragraphStyles[paragraphIndex] : nil
            // الجدول عربي الاتجاه (العمود الأول أقصى اليمين):
            // سطر بلا حرف قوي يأخذ RTL افتراضياً، ومحاذاته الوسطى
            // القديمة لا تتغير إلا بنمط صريح لهذا السطر وحده.
            let effective = effectiveParagraphStyle(
                source.substring(with: range), arabic: true,
                defaultAlignment: .center, style: style)
            let paragraph = NSMutableParagraphStyle()
            paragraph.baseWritingDirection = effective.rightToLeft == true
                ? .rightToLeft : .leftToRight
            paragraph.alignment = effective.alignment?.nsAlignment ?? .center
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            paragraph.lineBreakMode = .byWordWrapping
            result.setAttributes(
                [.font: font, .foregroundColor: color,
                 .paragraphStyle: paragraph], range: range)
            location = NSMaxRange(range)
            paragraphIndex += 1
        }
        return result
    }

    /// اتجاه نص محوَّل من أول حرف قوي فيه وحده، لا من لغة الصفحة ولا
    /// من نص حوله: كلمة إنجليزية وسط صفحة عربية تبقى LTR والعكس.
    /// بلا حرف قوي (أرقام/رموز) يُرجع nil فيقرر المستدعي.
    static func isRightToLeft(_ text: String) -> Bool? {
        for scalar in text.unicodeScalars {
            if (0x0590...0x08FF).contains(scalar.value) { return true }
            if scalar.properties.isAlphabetic { return false }
        }
        return nil
    }

    /// قياس نص كما يُرسم فعلياً (نفس attributes والخط المُصغَّر
    /// بمعامل التباعد)، لصندوق مستقل بعرض الكلمة نفسها لا بعرض
    /// الصفحة: المحاذاة داخل صندوق بعرض النص لا تنقله لأي هامش.
    static func measuredSize(_ text: String, font: UIFont, spacing: CGFloat,
                             arabic: Bool, maxWidth: CGFloat,
                             paragraphStyles: [ParagraphStyle] = []) -> CGSize {
        let width = maxWidth.isFinite ? min(max(maxWidth, 1), 100_000) : 100_000
        let styled = attributed(text, font: font, spacing: spacing, color: .black,
                                arabic: arabic, alignment: arabic ? .right : .left,
                                paragraphStyles: paragraphStyles)
        let rect = styled.boundingRect(
            with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        guard rect.width.isFinite, rect.height.isFinite else { return .zero }
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    static func attributed(_ text: String, font: UIFont, spacing: CGFloat, color: UIColor, arabic: Bool, alignment: NSTextAlignment? = nil, paragraphStyles: [ParagraphStyle] = []) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: text)
        let source = text as NSString
        var location = 0
        var paragraphIndex = 0
        while location < source.length {
            let range = source.paragraphRange(for: NSRange(location: location, length: 0))
            // حارس تقدم: مجال فارغ كان يدور للأبد.
            guard range.length > 0, NSMaxRange(range) > location else { break }
            // لكل فقرة نمطها برقمها؛ الفقرة الأخيرة الفارغة بعد \n
            // بلا حروف فلا تحتاج سمات، والمؤشر يأخذ نمطها من
            // typingAttributes في المحرر.
            let paragraphStyle = paragraphStyles.indices.contains(paragraphIndex)
                ? paragraphStyles[paragraphIndex] : nil
            result.setAttributes(attributes(source.substring(with: range), font: font, spacing: spacing, color: color, arabic: arabic, alignment: alignment, paragraphStyle: paragraphStyle), range: range)
            location = NSMaxRange(range)
            paragraphIndex += 1
        }
        let safeSpacing = BoardSafe.spacing(spacing)
        applyEquations(to: result, source: source,
                       font: font.withSize(BoardSafe.fontSize(
                           BoardSafe.fontSize(font.pointSize) * safeSpacing / 1.5)),
                       color: color)
        return result
    }

    // MARK: - Word ranges & eraser placeholder (ممحاة النص)

    /// مجالات الكلمات في النص (حروف/أرقام وعلامات تشكيل ملحقة وكشيدة)،
    /// بترتيب ظهورها. المساحات والترقيم والأسطر فواصل لا تُحذف بالممحاة.
    static func wordRanges(in source: NSString) -> [NSRange] {
        let wordSet = CharacterSet.alphanumerics.union(.nonBaseCharacters)
        func isWordUnit(_ position: Int) -> Bool {
            let unit = source.character(at: position)
            if unit == 0x0640 || unit == 0x200D { return true } // كشيدة / ZWJ داخل الكلمة
            guard let scalar = UnicodeScalar(unit) else { return false }
            return wordSet.contains(scalar)
        }
        var ranges: [NSRange] = []
        var index = 0
        while index < source.length {
            guard isWordUnit(index) else { index += 1; continue }
            var end = index
            while end < source.length && isWordUnit(end) { end += 1 }
            ranges.append(NSRange(location: index, length: end - index))
            index = end
        }
        return ranges
    }

    /// بديل غير مرئي بنفس عرض الكلمة المحذوفة بالممحاة: مساحات غير
    /// قابلة للكسر (مربوطة بـ word joiner) مجموع عرضها = عرض الكلمة
    /// المقاس فعلياً، مسبوقة بعلامة اتجاه لغتها. بهذا تختفي الكلمة
    /// وحدها ويبقى حجم الخط وشكله وموضع كل ما حولها ثابتاً تماماً:
    /// لا إعادة تدفق ولا انكماش ولا قلب اتجاه. الحروف نفسها تُحذف من
    /// النص (لا تبقى مخفية)، والمساحات تُقاس بخط الرسم الفعلي المُصغَّر
    /// بمعامل التباعد كما في attributes.
    static func eraserPlaceholder(width: CGFloat, font: UIFont, arabic: Bool) -> String {
        let mark = arabic ? "\u{200D}\u{061C}" : "\u{200E}"
        guard width.isFinite, width > 0.5 else { return arabic ? mark + "\u{200D}" : mark }
        let width = min(width, 100_000)
        // (حرف مساحة، عرضه المقاس بالخط نفسه) من الأوسع إلى الأضيق.
        let candidates: [(String, CGFloat)] = ["\u{2003}", "\u{2007}", "\u{2002}", "\u{00A0}", "\u{202F}", "\u{2009}", "\u{200A}"]
            .map { space in
                (space, (space as NSString).size(withAttributes: [.font: font]).width)
            }
            .filter { $0.1 > 0.1 }
            .sorted { $0.1 > $1.1 }
        guard let narrowest = candidates.last else { return arabic ? mark + "\u{200D}" : mark }
        var remaining = width
        var pieces: [String] = []
        while remaining > narrowest.1 * 0.5, pieces.count < 96 {
            // أوسع مساحة لا تتجاوز الباقي بأكثر من نصف عرضها، وإلا الأضيق.
            let pick = candidates.first { $0.1 <= remaining + $0.1 * 0.5 } ?? narrowest
            pieces.append(pick.0)
            remaining -= pick.1
        }
        if pieces.isEmpty { pieces = [narrowest.0] }
        // word joiner بين المساحات: الكتلة لا تنكسر عبر الأسطر كالكلمة
        // الأصلية، فلا تسحب كلمة من السطر التالي إلى هذا السطر.
        // عربياً يُحاط البديل بـ ZWJ من الجهتين: مسح حرف من وسط كلمة
        // يبقي شكل وصل جاريه (ابتدائي/انتهائي) كما كان بدل أن ينفصلا
        // فيتغير شكلهما وموضعهما.
        if arabic {
            return mark + pieces.joined(separator: "\u{2060}") + "\u{200D}"
        }
        return mark + pieces.joined(separator: "\u{2060}")
    }
}
