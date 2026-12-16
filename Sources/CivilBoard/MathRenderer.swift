import UIKit
import CoreText

// MARK: - Result

/// نتيجة رسم معادلة: صورة سوداء شفافة الخلفية + صورة فارغة بنفس الحجم (تُستخدم داخل حقل الكتابة الشفاف).
final class MathRendered {
    let image: UIImage
    let placeholder: UIImage
    let size: CGSize
    /// المسافة تحت خط الأساس (لمحاذاة المعادلة مع النص).
    let descent: CGFloat

    init(image: UIImage, placeholder: UIImage, size: CGSize, descent: CGFloat) {
        self.image = image
        self.placeholder = placeholder
        self.size = size
        self.descent = descent
    }
}

enum MathRenderer {

    private static let cache: NSCache<NSString, MathRendered> = {
        let c = NSCache<NSString, MathRendered>()
        c.countLimit = 300
        return c
    }()

    static func render(latex: String, fontSize: CGFloat) -> MathRendered {
        // حجم NaN/ضخم كان ينهار في Int(size*100) وينتج قماشاً عملاقاً.
        let size: CGFloat = BoardSafe.finite(fontSize, fallback: 12, min: 2, max: 200)
        let key: NSString = "\(Int((size * 100).rounded()))|\(latex)" as NSString
        if let hit = cache.object(forKey: key) { return hit }

        let parser = MathParser(source: latex, fontSize: size)
        let box: MathBox = parser.parseAll()

        let pad: CGFloat = size * 0.06
        let rawWidth = ceil(box.width + pad * 2)
        let rawHeight = ceil(box.ascent + box.descent + pad)
        let width: CGFloat = rawWidth.isFinite ? min(max(rawWidth, 1), 4000) : 1
        let height: CGFloat = rawHeight.isFinite ? min(max(rawHeight, 1), 2000) : 1
        let baseline: CGFloat = BoardSafe.finite(box.ascent + pad / 2, fallback: height / 2,
                                                 min: 0, max: height)
        let canvas = CGSize(width: width, height: height)

        let format = UIGraphicsImageRendererFormat.default()
        // أطول ضلع بالبكسل ≤ ٤٠٠٠ (كان scale ثابت ٤ مع قماش
        // ٤٠٠٠×٢٠٠٠ ينتج صورة ١٦٠٠٠×٨٠٠٠).
        format.scale = min(4, max(4000 / max(width, height), 0.1))
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
        let image: UIImage = renderer.image { _ in
            box.paint(pad, baseline)
        }
        let placeholder: UIImage = renderer.image { _ in }

        let result = MathRendered(image: image, placeholder: placeholder, size: canvas, descent: max(height - baseline, 0))
        cache.setObject(result, forKey: key)
        return result
    }
}

// MARK: - Box

final class MathBox {
    var width: CGFloat
    var ascent: CGFloat
    var descent: CGFloat
    /// يرسم الصندوق: (x = بداية الصندوق، y = خط الأساس) بإحداثيات UIKit (y للأسفل).
    var paint: (CGFloat, CGFloat) -> Void

    init(width: CGFloat, ascent: CGFloat, descent: CGFloat, paint: @escaping (CGFloat, CGFloat) -> Void) {
        self.width = width
        self.ascent = ascent
        self.descent = descent
        self.paint = paint
    }

    static func empty(_ width: CGFloat = 0) -> MathBox {
        MathBox(width: width, ascent: 0, descent: 0, paint: { _, _ in })
    }
}

private struct MathStyle {
    var size: CGFloat
    var bold: Bool = false
    var roman: Bool = false

    var scripted: MathStyle {
        var copy = self
        copy.size = max(size * 0.7, 4)
        return copy
    }
}

private enum ItemKind { case ord, bin, rel, open, close, punct }

private struct Item {
    var box: MathBox
    var kind: ItemKind
    var limits: Bool = false
}

// MARK: - Parser + layout

final class MathParser {

    private let chars: [Character]
    private var pos: Int = 0
    private let baseSize: CGFloat
    /// عمق تداخل الأقواس/الكسور الحالي؛ بلا سقف كان LaTeX متداخل
    /// آلاف المرات يفيض مكدس الاستدعاء وينهار التطبيق.
    private var depth: Int = 0

    init(source: String, fontSize: CGFloat) {
        chars = Array(source.replacingOccurrences(of: "\u{00A0}", with: " "))
        baseSize = fontSize
    }

    func parseAll() -> MathBox {
        let style = MathStyle(size: baseSize)
        return parseSequence(style, stopAt: nil, stopAtRight: false)
    }

    // MARK: Tables

    private static let greekItalic: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ", "rho": "ρ",
        "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "φ",
        "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω"
    ]

    private static let ordSymbols: [String: String] = [
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ",
        "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "infty": "∞", "partial": "∂", "nabla": "∇", "hbar": "ℏ", "ell": "ℓ", "degree": "°",
        "prime": "′", "angle": "∠", "triangle": "△", "forall": "∀", "exists": "∃", "neg": "¬",
        "emptyset": "∅", "Re": "ℜ", "Im": "ℑ", "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮",
        "ddots": "⋱", "therefore": "∴", "because": "∵", "aleph": "ℵ", "surd": "√", "top": "⊤", "bot": "⊥",
        "%": "%", "$": "$", "#": "#", "&": "&", "_": "_", "{": "{", "}": "}", "|": "‖", "lbrace": "{", "rbrace": "}",
        "langle": "⟨", "rangle": "⟩"
    ]

    private static let binSymbols: [String: String] = [
        "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓", "ast": "∗", "star": "⋆",
        "circ": "∘", "bullet": "•", "cup": "∪", "cap": "∩", "oplus": "⊕", "otimes": "⊗",
        "wedge": "∧", "vee": "∨", "setminus": "∖"
    ]

    private static let relSymbols: [String: String] = [
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠", "approx": "≈",
        "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "supset": "⊃", "subseteq": "⊆",
        "supseteq": "⊇", "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "implies": "⇒", "iff": "⇔",
        "mapsto": "↦", "uparrow": "↑", "downarrow": "↓", "perp": "⊥", "parallel": "∥"
    ]

    private static let functionNames: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "exp", "det", "dim", "ker", "gcd", "lim", "max", "min", "sup", "inf", "deg", "arg"
    ]

    private static let limitFunctions: Set<String> = ["lim", "max", "min", "sup", "inf"]

    // MARK: Fonts + text boxes

    private func font(_ size: CGFloat, italic: Bool, bold: Bool) -> UIFont {
        let name: String
        if bold && italic { name = "TimesNewRomanPS-BoldItalicMT" }
        else if bold { name = "TimesNewRomanPS-BoldMT" }
        else if italic { name = "TimesNewRomanPS-ItalicMT" }
        else { name = "TimesNewRomanPSMT" }
        return UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size)
    }

    private func textBox(_ string: String, size: CGFloat, italic: Bool, bold: Bool) -> MathBox {
        let uiFont: UIFont = font(size, italic: italic, bold: bold)
        let attributed = NSAttributedString(string: string, attributes: [.font: uiFont])
        let line: CTLine = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let advance: CGFloat = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let bounds: CGRect = CTLineGetBoundsWithOptions(line, CTLineBoundsOptions.useGlyphPathBounds)
        let isBlank: Bool = string.trimmingCharacters(in: .whitespaces).isEmpty
        let up: CGFloat = isBlank ? 0 : max(bounds.maxY, 0)
        let down: CGFloat = isBlank ? 0 : max(-bounds.minY, 0)
        return MathBox(width: advance, ascent: up, descent: down, paint: { x, y in
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.saveGState()
            context.setFillColor(UIColor.black.cgColor)
            context.textMatrix = CGAffineTransform.identity
            context.translateBy(x: x, y: y)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = CGPoint.zero
            CTLineDraw(line, context)
            context.restoreGState()
        })
    }

    private func symbolBox(_ string: String, _ style: MathStyle, italic: Bool = false) -> MathBox {
        textBox(string, size: style.size, italic: italic, bold: style.bold)
    }

    // MARK: Sequence

    private func lookingAt(_ word: String) -> Bool {
        let target: [Character] = Array(word)
        guard pos + target.count <= chars.count else { return false }
        for index in 0..<target.count {
            if chars[pos + index] != target[index] { return false }
        }
        return true
    }

    private func atRightDelimiter() -> Bool {
        guard lookingAt("\\right") else { return false }
        let after: Int = pos + 6
        return after >= chars.count || !chars[after].isLetter
    }

    private func skipSpaces() {
        while pos < chars.count, chars[pos] == " " || chars[pos] == "\n" || chars[pos] == "\t" { pos += 1 }
    }

    private func parseSequence(_ style: MathStyle, stopAt close: Character?, stopAtRight: Bool) -> MathBox {
        guard depth < 64 else {
            // تجاوز العمق: تخطّي بقية المدخل بدل التكرار الأعمق.
            pos = chars.count
            return MathBox.empty()
        }
        depth += 1
        defer { depth -= 1 }
        var items: [Item] = []
        var safety: Int = 0
        while pos < chars.count && safety < 20000 {
            safety += 1
            let c: Character = chars[pos]
            if let close = close, c == close { break }
            if stopAtRight && atRightDelimiter() { break }
            if c == "}" { pos += 1; continue }
            let before: Int = pos
            var item: Item = parseAtom(style, previous: items.last?.kind)
            item = parseScripts(item, style)
            items.append(item)
            if pos == before { pos += 1 }
        }
        return assemble(items, style)
    }

    private func assemble(_ items: [Item], _ style: MathStyle) -> MathBox {
        let fs: CGFloat = style.size
        var x: CGFloat = 0
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var placements: [(MathBox, CGFloat)] = []
        for (index, item) in items.enumerated() {
            var before: CGFloat = 0
            var after: CGFloat = 0
            switch item.kind {
            case .bin: before = 0.22 * fs; after = 0.22 * fs
            case .rel: before = 0.28 * fs; after = 0.28 * fs
            case .punct: after = 0.17 * fs
            default: break
            }
            if index == 0 { before = 0 }
            if index == items.count - 1 { after = 0 }
            x += before
            placements.append((item.box, x))
            x += item.box.width + after
            ascent = max(ascent, item.box.ascent)
            descent = max(descent, item.box.descent)
        }
        let total: CGFloat = x
        return MathBox(width: total, ascent: ascent, descent: descent, paint: { originX, originY in
            for (box, dx) in placements { box.paint(originX + dx, originY) }
        })
    }

    // MARK: Atoms

    private func parseArgument(_ style: MathStyle) -> MathBox {
        skipSpaces()
        guard pos < chars.count else { return MathBox.empty() }
        if chars[pos] == "{" {
            pos += 1
            let box: MathBox = parseSequence(style, stopAt: "}", stopAtRight: false)
            if pos < chars.count, chars[pos] == "}" { pos += 1 }
            return box
        }
        let before: Int = pos
        let item: Item = parseAtom(style, previous: nil)
        if pos == before { pos += 1 }
        return item.box
    }

    private func readRawGroup() -> String {
        skipSpaces()
        guard pos < chars.count else { return "" }
        if chars[pos] != "{" {
            let single: String = String(chars[pos])
            pos += 1
            return single
        }
        pos += 1
        var depth: Int = 1
        var result: String = ""
        while pos < chars.count {
            let c: Character = chars[pos]
            pos += 1
            if c == "{" { depth += 1 }
            if c == "}" {
                depth -= 1
                if depth == 0 { break }
            }
            result.append(c)
        }
        return result
    }

    private func isUnaryContext(_ previous: ItemKind?) -> Bool {
        guard let previous = previous else { return true }
        switch previous {
        case .bin, .rel, .open, .punct: return true
        default: return false
        }
    }

    private func parseAtom(_ style: MathStyle, previous: ItemKind?) -> Item {
        guard pos < chars.count else { return Item(box: MathBox.empty(), kind: .ord) }
        let c: Character = chars[pos]
        switch c {
        case "{":
            pos += 1
            let box: MathBox = parseSequence(style, stopAt: "}", stopAtRight: false)
            if pos < chars.count, chars[pos] == "}" { pos += 1 }
            return Item(box: box, kind: .ord)
        case "\\":
            return parseCommand(style, previous: previous)
        case " ", "\n", "\t":
            pos += 1
            return Item(box: MathBox.empty(), kind: .ord)
        case "^", "_":
            return Item(box: MathBox.empty(), kind: .ord)
        case "~":
            pos += 1
            return Item(box: MathBox.empty(0.25 * style.size), kind: .ord)
        case "&":
            pos += 1
            return Item(box: MathBox.empty(0.5 * style.size), kind: .ord)
        case "+":
            pos += 1
            return Item(box: symbolBox("+", style), kind: isUnaryContext(previous) ? .ord : .bin)
        case "-":
            pos += 1
            return Item(box: symbolBox("\u{2212}", style), kind: isUnaryContext(previous) ? .ord : .bin)
        case "*":
            pos += 1
            return Item(box: symbolBox("\u{2217}", style), kind: .bin)
        case "=", "<", ">":
            pos += 1
            return Item(box: symbolBox(String(c), style), kind: .rel)
        case "(", "[":
            pos += 1
            return Item(box: symbolBox(String(c), style), kind: .open)
        case ")", "]":
            pos += 1
            return Item(box: symbolBox(String(c), style), kind: .close)
        case ",", ";":
            pos += 1
            return Item(box: symbolBox(String(c), style), kind: .punct)
        case "'":
            pos += 1
            return Item(box: symbolBox("\u{2032}", style), kind: .ord)
        default:
            pos += 1
            let text: String = String(c)
            let isLatinLetter: Bool = c.isASCII && c.isLetter
            let italic: Bool = isLatinLetter && !style.roman
            return Item(box: symbolBox(text, style, italic: italic), kind: .ord)
        }
    }

    // MARK: Scripts

    private func parseScripts(_ item: Item, _ style: MathStyle) -> Item {
        var sub: MathBox? = nil
        var sup: MathBox? = nil
        var safety: Int = 0
        while pos < chars.count && safety < 8 {
            safety += 1
            let c: Character = chars[pos]
            if c == "^" {
                pos += 1
                sup = parseArgument(style.scripted)
            } else if c == "_" {
                pos += 1
                sub = parseArgument(style.scripted)
            } else {
                break
            }
        }
        if sub == nil && sup == nil { return item }
        var result = item
        if item.limits {
            result.box = attachLimits(base: item.box, sub: sub, sup: sup, style: style)
        } else {
            result.box = attachScripts(base: item.box, sub: sub, sup: sup, style: style)
        }
        result.limits = false
        return result
    }

    private func attachScripts(base: MathBox, sub: MathBox?, sup: MathBox?, style: MathStyle) -> MathBox {
        let fs: CGFloat = style.size
        var supShift: CGFloat = 0
        var subShift: CGFloat = 0
        if let sup = sup {
            supShift = max(0.38 * fs, base.ascent - 0.45 * fs)
            supShift = max(supShift, sup.descent + 0.2 * fs)
        }
        if let sub = sub {
            subShift = max(0.2 * fs, base.descent + 0.1 * fs)
            subShift = max(subShift, sub.ascent - 0.5 * fs)
        }
        if let sup = sup, let sub = sub {
            let gap: CGFloat = (supShift - sup.descent) - (sub.ascent - subShift)
            if gap < 0.15 * fs { subShift += 0.15 * fs - gap }
        }
        let scriptWidth: CGFloat = max(sup?.width ?? 0, sub?.width ?? 0)
        let ascent: CGFloat = max(base.ascent, supShift + (sup?.ascent ?? 0))
        let descent: CGFloat = max(base.descent, subShift + (sub?.descent ?? 0))
        let pad: CGFloat = 0.04 * fs
        let baseWidth: CGFloat = base.width
        return MathBox(width: baseWidth + scriptWidth + pad, ascent: ascent, descent: descent, paint: { x, y in
            base.paint(x, y)
            if let sup = sup { sup.paint(x + baseWidth + pad / 2, y - supShift) }
            if let sub = sub { sub.paint(x + baseWidth + pad / 2, y + subShift) }
        })
    }

    private func attachLimits(base: MathBox, sub: MathBox?, sup: MathBox?, style: MathStyle) -> MathBox {
        let fs: CGFloat = style.size
        let gap: CGFloat = 0.12 * fs
        let width: CGFloat = max(base.width, max(sub?.width ?? 0, sup?.width ?? 0))
        var ascent: CGFloat = base.ascent
        var descent: CGFloat = base.descent
        if let sup = sup { ascent += gap + sup.descent + sup.ascent }
        if let sub = sub { descent += gap + sub.ascent + sub.descent }
        let baseAscent: CGFloat = base.ascent
        let baseDescent: CGFloat = base.descent
        return MathBox(width: width, ascent: ascent, descent: descent, paint: { x, y in
            base.paint(x + (width - base.width) / 2, y)
            if let sup = sup { sup.paint(x + (width - sup.width) / 2, y - baseAscent - gap - sup.descent) }
            if let sub = sub { sub.paint(x + (width - sub.width) / 2, y + baseDescent + gap + sub.ascent) }
        })
    }

    // MARK: Commands

    private func parseCommand(_ style: MathStyle, previous: ItemKind?) -> Item {
        pos += 1
        guard pos < chars.count else { return Item(box: MathBox.empty(), kind: .ord) }
        var name: String = ""
        if chars[pos].isASCII && chars[pos].isLetter {
            while pos < chars.count, chars[pos].isASCII, chars[pos].isLetter {
                name.append(chars[pos])
                pos += 1
            }
        } else {
            name = String(chars[pos])
            pos += 1
        }
        let fs: CGFloat = style.size

        switch name {
        case "frac", "dfrac", "tfrac":
            let numerator: MathBox = parseArgument(style)
            let denominator: MathBox = parseArgument(style)
            return Item(box: fractionBox(numerator, denominator, style), kind: .ord)

        case "sqrt":
            var index: MathBox? = nil
            skipSpaces()
            if pos < chars.count, chars[pos] == "[" {
                pos += 1
                index = parseSequence(style.scripted, stopAt: "]", stopAtRight: false)
                if pos < chars.count, chars[pos] == "]" { pos += 1 }
            }
            let radicand: MathBox = parseArgument(style)
            return Item(box: radicalBox(radicand, index: index, style), kind: .ord)

        case "left":
            let opening: String = readDelimiter()
            let inner: MathBox = parseSequence(style, stopAt: nil, stopAtRight: true)
            var closing: String = "."
            if atRightDelimiter() {
                pos += 6
                closing = readDelimiter()
            }
            return Item(box: delimited(opening, inner, closing, style), kind: .ord)

        case "right":
            _ = readDelimiter()
            return Item(box: MathBox.empty(), kind: .ord)

        case "text", "textrm", "mbox", "operatorname", "mathrm", "textit":
            let raw: String = readRawGroup()
            let italic: Bool = name == "textit"
            return Item(box: textBox(raw, size: fs, italic: italic, bold: style.bold), kind: .ord)

        case "mathbf", "textbf", "boldsymbol", "bm":
            var bold = style
            bold.bold = true
            return Item(box: parseArgument(bold), kind: .ord)

        case "mathit":
            return Item(box: parseArgument(style), kind: .ord)

        case "vec", "hat", "bar", "overline", "underline", "dot", "ddot", "tilde", "widehat", "overrightarrow", "widetilde":
            let argument: MathBox = parseArgument(style)
            return Item(box: accentBox(name, argument, style), kind: .ord)

        case "sum", "prod":
            let glyph: String = name == "sum" ? "∑" : "∏"
            let big: MathBox = centeredOnAxis(textBox(glyph, size: fs * 1.35, italic: false, bold: false), style)
            return Item(box: big, kind: .ord, limits: true)

        case "int", "oint", "iint", "iiint":
            let glyph: String = name == "oint" ? "∮" : (name == "iint" ? "∬" : (name == "iiint" ? "∭" : "∫"))
            let big: MathBox = centeredOnAxis(textBox(glyph, size: fs * 1.6, italic: false, bold: false), style)
            return Item(box: big, kind: .ord)

        case ",":
            return Item(box: MathBox.empty(0.17 * fs), kind: .ord)
        case ":", ">":
            return Item(box: MathBox.empty(0.22 * fs), kind: .ord)
        case ";":
            return Item(box: MathBox.empty(0.28 * fs), kind: .ord)
        case "!":
            return Item(box: MathBox.empty(), kind: .ord)
        case " ":
            return Item(box: MathBox.empty(0.25 * fs), kind: .ord)
        case "quad":
            return Item(box: MathBox.empty(fs), kind: .ord)
        case "qquad":
            return Item(box: MathBox.empty(2 * fs), kind: .ord)
        case "\\":
            return Item(box: MathBox.empty(fs), kind: .ord)

        case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "big", "Big", "bigg", "Bigg":
            return Item(box: MathBox.empty(), kind: .ord)

        case "begin", "end":
            _ = readRawGroup()
            return Item(box: MathBox.empty(), kind: .ord)

        default:
            break
        }

        if let greek = MathParser.greekItalic[name] {
            return Item(box: symbolBox(greek, style, italic: !style.roman), kind: .ord)
        }
        if let symbol = MathParser.binSymbols[name] {
            return Item(box: symbolBox(symbol, style), kind: .bin)
        }
        if let symbol = MathParser.relSymbols[name] {
            return Item(box: symbolBox(symbol, style), kind: .rel)
        }
        if let symbol = MathParser.ordSymbols[name] {
            return Item(box: symbolBox(symbol, style), kind: .ord)
        }
        if MathParser.functionNames.contains(name) {
            let word: MathBox = textBox(name, size: fs, italic: false, bold: false)
            let spaced = MathBox(width: word.width + 0.14 * fs, ascent: word.ascent, descent: word.descent, paint: word.paint)
            return Item(box: spaced, kind: .ord, limits: MathParser.limitFunctions.contains(name))
        }
        return Item(box: textBox(name, size: fs, italic: false, bold: false), kind: .ord)
    }

    // MARK: Delimiters

    private func readDelimiter() -> String {
        skipSpaces()
        guard pos < chars.count else { return "." }
        let c: Character = chars[pos]
        if c == "\\" {
            pos += 1
            guard pos < chars.count else { return "." }
            if chars[pos].isASCII && chars[pos].isLetter {
                var name: String = ""
                while pos < chars.count, chars[pos].isASCII, chars[pos].isLetter {
                    name.append(chars[pos])
                    pos += 1
                }
                switch name {
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lbrace": return "{"
                case "rbrace": return "}"
                case "vert", "lvert", "rvert": return "|"
                case "Vert", "lVert", "rVert": return "‖"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil": return "⌈"
                case "rceil": return "⌉"
                default: return "."
                }
            }
            let escaped: String = String(chars[pos])
            pos += 1
            return escaped == "|" ? "‖" : escaped
        }
        pos += 1
        return String(c)
    }

    private func delimited(_ opening: String, _ inner: MathBox, _ closing: String, _ style: MathStyle) -> MathBox {
        let left: MathBox = delimiterBox(opening, content: inner, style: style)
        let right: MathBox = delimiterBox(closing, content: inner, style: style)
        let ascent: CGFloat = max(inner.ascent, max(left.ascent, right.ascent))
        let descent: CGFloat = max(inner.descent, max(left.descent, right.descent))
        let width: CGFloat = left.width + inner.width + right.width
        return MathBox(width: width, ascent: ascent, descent: descent, paint: { x, y in
            left.paint(x, y)
            inner.paint(x + left.width, y)
            right.paint(x + left.width + inner.width, y)
        })
    }

    private func delimiterBox(_ symbol: String, content: MathBox, style: MathStyle) -> MathBox {
        if symbol == "." || symbol.isEmpty { return MathBox.empty() }
        let fs: CGFloat = style.size
        let totalHeight: CGFloat = content.ascent + content.descent
        if totalHeight <= fs * 1.25 {
            return textBox(symbol, size: fs, italic: false, bold: false)
        }
        let top: CGFloat = content.ascent + 0.08 * fs
        let bottom: CGFloat = content.descent + 0.08 * fs
        let w: CGFloat
        switch symbol {
        case "(", ")": w = 0.3 * fs
        case "[", "]": w = 0.28 * fs
        case "{", "}": w = 0.36 * fs
        case "|": w = 0.14 * fs
        case "‖": w = 0.26 * fs
        default: w = 0.3 * fs
        }
        let pad: CGFloat = 0.05 * fs
        let lineWidth: CGFloat = max(fs * 0.05, 0.6)
        return MathBox(width: w + pad * 2, ascent: top, descent: bottom, paint: { x, y in
            guard let context = UIGraphicsGetCurrentContext() else { return }
            let yTop: CGFloat = y - top
            let yBottom: CGFloat = y + bottom
            let yMid: CGFloat = (yTop + yBottom) / 2
            let x0: CGFloat = x + pad
            let x1: CGFloat = x0 + w
            let xm: CGFloat = (x0 + x1) / 2
            context.saveGState()
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch symbol {
            case "(":
                context.move(to: CGPoint(x: x1, y: yTop))
                context.addQuadCurve(to: CGPoint(x: x1, y: yBottom), control: CGPoint(x: 2 * x0 - x1, y: yMid))
            case ")":
                context.move(to: CGPoint(x: x0, y: yTop))
                context.addQuadCurve(to: CGPoint(x: x0, y: yBottom), control: CGPoint(x: 2 * x1 - x0, y: yMid))
            case "[":
                context.move(to: CGPoint(x: x1, y: yTop))
                context.addLine(to: CGPoint(x: x0, y: yTop))
                context.addLine(to: CGPoint(x: x0, y: yBottom))
                context.addLine(to: CGPoint(x: x1, y: yBottom))
            case "]":
                context.move(to: CGPoint(x: x0, y: yTop))
                context.addLine(to: CGPoint(x: x1, y: yTop))
                context.addLine(to: CGPoint(x: x1, y: yBottom))
                context.addLine(to: CGPoint(x: x0, y: yBottom))
            case "{", "}":
                let startX: CGFloat = symbol == "{" ? x1 : x0
                let tipX: CGFloat = symbol == "{" ? x0 : x1
                let q: CGFloat = min(0.25 * fs, (yBottom - yTop) / 4)
                context.move(to: CGPoint(x: startX, y: yTop))
                context.addQuadCurve(to: CGPoint(x: xm, y: yTop + q), control: CGPoint(x: xm, y: yTop))
                context.addLine(to: CGPoint(x: xm, y: yMid - q))
                context.addQuadCurve(to: CGPoint(x: tipX, y: yMid), control: CGPoint(x: xm, y: yMid))
                context.addQuadCurve(to: CGPoint(x: xm, y: yMid + q), control: CGPoint(x: xm, y: yMid))
                context.addLine(to: CGPoint(x: xm, y: yBottom - q))
                context.addQuadCurve(to: CGPoint(x: startX, y: yBottom), control: CGPoint(x: xm, y: yBottom))
            case "|":
                context.move(to: CGPoint(x: xm, y: yTop))
                context.addLine(to: CGPoint(x: xm, y: yBottom))
            case "‖":
                context.move(to: CGPoint(x: xm - w * 0.25, y: yTop))
                context.addLine(to: CGPoint(x: xm - w * 0.25, y: yBottom))
                context.move(to: CGPoint(x: xm + w * 0.25, y: yTop))
                context.addLine(to: CGPoint(x: xm + w * 0.25, y: yBottom))
            case "⟨":
                context.move(to: CGPoint(x: x1, y: yTop))
                context.addLine(to: CGPoint(x: x0, y: yMid))
                context.addLine(to: CGPoint(x: x1, y: yBottom))
            case "⟩":
                context.move(to: CGPoint(x: x0, y: yTop))
                context.addLine(to: CGPoint(x: x1, y: yMid))
                context.addLine(to: CGPoint(x: x0, y: yBottom))
            case "⌊":
                context.move(to: CGPoint(x: x0, y: yTop))
                context.addLine(to: CGPoint(x: x0, y: yBottom))
                context.addLine(to: CGPoint(x: x1, y: yBottom))
            case "⌋":
                context.move(to: CGPoint(x: x1, y: yTop))
                context.addLine(to: CGPoint(x: x1, y: yBottom))
                context.addLine(to: CGPoint(x: x0, y: yBottom))
            case "⌈":
                context.move(to: CGPoint(x: x1, y: yTop))
                context.addLine(to: CGPoint(x: x0, y: yTop))
                context.addLine(to: CGPoint(x: x0, y: yBottom))
            case "⌉":
                context.move(to: CGPoint(x: x0, y: yTop))
                context.addLine(to: CGPoint(x: x1, y: yTop))
                context.addLine(to: CGPoint(x: x1, y: yBottom))
            default:
                break
            }
            context.strokePath()
            context.restoreGState()
        })
    }

    // MARK: Fraction / radical / accents

    private func fractionBox(_ numerator: MathBox, _ denominator: MathBox, _ style: MathStyle) -> MathBox {
        let fs: CGFloat = style.size
        let axis: CGFloat = 0.25 * fs
        let thickness: CGFloat = max(fs * 0.045, 0.5)
        let gap: CGFloat = 0.1 * fs
        let padX: CGFloat = 0.1 * fs
        let denominatorAscent: CGFloat = max(denominator.ascent, 0.45 * fs)
        let numeratorBase: CGFloat = axis + thickness / 2 + gap + numerator.descent
        let denominatorDepth: CGFloat = denominatorAscent + gap + thickness / 2 - axis
        let width: CGFloat = max(numerator.width, denominator.width) + 2 * padX
        let ascent: CGFloat = numeratorBase + numerator.ascent
        let descent: CGFloat = denominatorDepth + denominator.descent
        return MathBox(width: width, ascent: ascent, descent: descent, paint: { x, y in
            numerator.paint(x + (width - numerator.width) / 2, y - numeratorBase)
            denominator.paint(x + (width - denominator.width) / 2, y + denominatorDepth)
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.saveGState()
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(thickness)
            context.move(to: CGPoint(x: x + padX / 2, y: y - axis))
            context.addLine(to: CGPoint(x: x + width - padX / 2, y: y - axis))
            context.strokePath()
            context.restoreGState()
        })
    }

    private func radicalBox(_ radicand: MathBox, index: MathBox?, _ style: MathStyle) -> MathBox {
        let fs: CGFloat = style.size
        let thickness: CGFloat = max(fs * 0.05, 0.6)
        let signWidth: CGFloat = 0.5 * fs
        let topGap: CGFloat = 0.14 * fs
        let top: CGFloat = max(radicand.ascent, 0.5 * fs) + topGap
        let bottom: CGFloat = radicand.descent
        let indexWidth: CGFloat = index.map { max($0.width - 0.15 * fs, 0) } ?? 0
        let width: CGFloat = indexWidth + signWidth + radicand.width + 0.12 * fs
        let ascent: CGFloat = top + thickness
        return MathBox(width: width, ascent: ascent, descent: bottom, paint: { x, y in
            guard let context = UIGraphicsGetCurrentContext() else { return }
            let x0: CGFloat = x + indexWidth
            let yTop: CGFloat = y - top
            let yBottom: CGFloat = y + bottom
            let yMid: CGFloat = yTop + 0.6 * (yBottom - yTop)
            context.saveGState()
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(thickness)
            context.setLineJoin(.miter)
            context.move(to: CGPoint(x: x0, y: yMid))
            context.addLine(to: CGPoint(x: x0 + 0.15 * fs, y: yMid - 0.05 * fs))
            context.addLine(to: CGPoint(x: x0 + 0.3 * fs, y: yBottom))
            context.addLine(to: CGPoint(x: x0 + signWidth, y: yTop))
            context.addLine(to: CGPoint(x: x0 + signWidth + radicand.width + 0.1 * fs, y: yTop))
            context.strokePath()
            context.restoreGState()
            radicand.paint(x0 + signWidth + 0.04 * fs, y)
            if let index = index { index.paint(x, y - top * 0.55) }
        })
    }

    private func centeredOnAxis(_ box: MathBox, _ style: MathStyle) -> MathBox {
        let axis: CGFloat = 0.25 * style.size
        let center: CGFloat = (box.ascent - box.descent) / 2
        let shift: CGFloat = center - axis
        return MathBox(width: box.width, ascent: box.ascent - shift, descent: box.descent + shift, paint: { x, y in
            box.paint(x, y + shift)
        })
    }

    private func accentBox(_ kind: String, _ argument: MathBox, _ style: MathStyle) -> MathBox {
        let fs: CGFloat = style.size
        let gap: CGFloat = 0.1 * fs
        let thickness: CGFloat = max(fs * 0.045, 0.5)
        let width: CGFloat = argument.width
        switch kind {
        case "underline":
            let depth: CGFloat = argument.descent + gap
            return MathBox(width: width, ascent: argument.ascent, descent: depth + thickness, paint: { x, y in
                argument.paint(x, y)
                guard let context = UIGraphicsGetCurrentContext() else { return }
                context.saveGState()
                context.setStrokeColor(UIColor.black.cgColor)
                context.setLineWidth(thickness)
                context.move(to: CGPoint(x: x, y: y + depth))
                context.addLine(to: CGPoint(x: x + width, y: y + depth))
                context.strokePath()
                context.restoreGState()
            })
        default:
            let rise: CGFloat = max(argument.ascent, 0.45 * fs) + gap
            let extra: CGFloat = (kind == "ddot" || kind == "dot") ? 0.08 * fs : 0.12 * fs
            return MathBox(width: width, ascent: rise + extra, descent: argument.descent, paint: { x, y in
                argument.paint(x, y)
                guard let context = UIGraphicsGetCurrentContext() else { return }
                let yLine: CGFloat = y - rise
                let cx: CGFloat = x + width / 2 + (width < fs ? 0.05 * fs : 0)
                context.saveGState()
                context.setStrokeColor(UIColor.black.cgColor)
                context.setFillColor(UIColor.black.cgColor)
                context.setLineWidth(thickness)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                switch kind {
                case "overline", "bar":
                    context.move(to: CGPoint(x: x, y: yLine))
                    context.addLine(to: CGPoint(x: x + width, y: yLine))
                    context.strokePath()
                case "vec", "overrightarrow":
                    let head: CGFloat = 0.12 * fs
                    context.move(to: CGPoint(x: x, y: yLine))
                    context.addLine(to: CGPoint(x: x + width, y: yLine))
                    context.move(to: CGPoint(x: x + width - head, y: yLine - head * 0.7))
                    context.addLine(to: CGPoint(x: x + width, y: yLine))
                    context.addLine(to: CGPoint(x: x + width - head, y: yLine + head * 0.7))
                    context.strokePath()
                case "hat", "widehat":
                    let half: CGFloat = max(min(width / 2, 0.3 * fs), 0.12 * fs)
                    context.move(to: CGPoint(x: cx - half, y: yLine + 0.08 * fs))
                    context.addLine(to: CGPoint(x: cx, y: yLine - 0.04 * fs))
                    context.addLine(to: CGPoint(x: cx + half, y: yLine + 0.08 * fs))
                    context.strokePath()
                case "tilde", "widetilde":
                    let half: CGFloat = max(min(width / 2, 0.3 * fs), 0.14 * fs)
                    context.move(to: CGPoint(x: cx - half, y: yLine + 0.04 * fs))
                    context.addQuadCurve(to: CGPoint(x: cx, y: yLine + 0.02 * fs), control: CGPoint(x: cx - half / 2, y: yLine - 0.08 * fs))
                    context.addQuadCurve(to: CGPoint(x: cx + half, y: yLine - 0.02 * fs), control: CGPoint(x: cx + half / 2, y: yLine + 0.12 * fs))
                    context.strokePath()
                case "dot":
                    let r: CGFloat = 0.045 * fs
                    context.fillEllipse(in: CGRect(x: cx - r, y: yLine - r, width: 2 * r, height: 2 * r))
                case "ddot":
                    let r: CGFloat = 0.045 * fs
                    context.fillEllipse(in: CGRect(x: cx - 0.1 * fs - r, y: yLine - r, width: 2 * r, height: 2 * r))
                    context.fillEllipse(in: CGRect(x: cx + 0.1 * fs - r, y: yLine - r, width: 2 * r, height: 2 * r))
                default:
                    break
                }
                context.restoreGState()
            })
        }
    }
}
