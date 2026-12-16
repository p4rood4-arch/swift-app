import SwiftUI
import UIKit

extension UIResponder {

    private static weak var captured: UIResponder?

    static var focused: UIResponder? {
        captured = nil
        UIApplication.shared.sendAction(#selector(captureFocus), to: nil, from: nil, for: nil)
        return captured
    }

    @objc private func captureFocus() { UIResponder.captured = self }
}

struct KeySpec: Identifiable {
    let id: Int
    var main: String
    var top = ""
    var width: CGFloat = 158
    var alternates: [String] = []
}


/// رد فعل بصري ولمسي لأزرار الكيبورد غير الحروف (تنسيق/معادلات):
/// تكبير خفيف + تظليل بلون التمييز يبقى ~120ms بعد رفع الإصبع + اهتزاز خفيف.
struct ReactiveKeyButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        ReactiveKeyBody(configuration: configuration, cornerRadius: cornerRadius)
    }
    private struct ReactiveKeyBody: View {
        let configuration: ButtonStyleConfiguration
        let cornerRadius: CGFloat
        @State private var lingering = false
        @State private var releaseTask: Task<Void, Never>?
        private var active: Bool { configuration.isPressed || lingering }
        var body: some View {
            configuration.label
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(PagesTheme.accent.opacity(active ? 0.45 : 0))
                        .allowsHitTesting(false)
                )
                .scaleEffect(active ? 1.08 : 1)
                .animation(.easeOut(duration: 0.08), value: active)
                .onChange(of: configuration.isPressed) { _, isPressed in
                    if isPressed {
                        releaseTask?.cancel()
                        lingering = false
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } else {
                        lingering = true
                        releaseTask?.cancel()
                        releaseTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(120))
                            guard !Task.isCancelled else { return }
                            lingering = false
                        }
                    }
                }
        }
    }
}

struct GlobalKeyboardView: View {

    @Binding var text: String
    var title: String = ""
    /// وضع المحادثة: الكتابة في النص المربوط فقط، لا في صفحة الملف.
    var usesBindingOnly: Bool = false
    var showsFormatBar: Bool = true
    /// حجم ثابت بعرض الشاشة كاملة: لا يصغر ولا يتحرك مهما تغيّر
    /// حجم النافذة العائمة أو الحاوية حوله (طلب عمر).
    var fixedScreenSize: Bool = false
    let onDone: () -> Void

    @AppStorage("CivilBoard.KeyboardArabic") private var isArabic = true
    @State private var isShifted = false
    @State private var activeRow = -1
    @State private var showsSymbols = false
    @StateObject private var dictation = SpeechDictation()
    @State private var fallbackBase: String?

    // وضع المعادلات (الكتابة والمعاينة داخل الكيبورد)
    @State private var equationMode = false
    @State private var latexText = ""
    @State private var latexCaret = 0
    @State private var savedArabic = true

    // أبعاد التصميم (وحدات على عرض 2576). تقليل ارتفاع الأزرار لا يغيّر حجم الحروف.
    private let normalTopHeight: CGFloat = 118
    private let equationTopHeight: CGFloat = 304
    private let firstRowHeight: CGFloat = 84
    private let otherRowHeight: CGFloat = 118

    /// (الرمز الظاهر، كود LaTeX، عدد الخطوات لإرجاع المؤشر إلى داخل الأقواس)
    private let snippets: [(String, String, Int)] = [
        ("×", "\\times ", 0), ("÷", "\\div ", 0), ("^", "^{}", 1), ("½", "\\frac{}{}", 3),
        ("√", "\\sqrt{}", 1), ("±", "\\pm ", 0), ("≠", "\\neq ", 0), ("≤", "\\leq ", 0),
        ("≥", "\\geq ", 0), ("∞", "\\infty ", 0), ("∑", "\\sum_{}^{} ", 4), ("∫", "\\int_{}^{} ", 4),
        ("_", "_{}", 1), ("π", "\\pi ", 0), ("θ", "\\theta ", 0), ("Δ", "\\Delta ", 0)
    ]

    private var canInsertEquation: Bool { !latexText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private let variants: [String: [String]] = [
        "ا": ["ا", "أ", "إ", "آ", "ٱ"], "و": ["و", "ؤ"], "ي": ["ي", "ئ", "ى"], "ه": ["ه", "ة", "ﻫ"],
        "ل": ["ل", "لا", "لأ", "لإ", "لآ"], "ك": ["ك", "گ"], "ف": ["ف", "ڤ"], "ب": ["ب", "پ"],
        "ج": ["ج", "چ"], "ز": ["ز", "ژ"], "a": ["a", "à", "á", "â", "ä"], "e": ["e", "è", "é", "ê", "ë"],
        "i": ["i", "î", "ï", "í"], "o": ["o", "ô", "ö", "ó"], "u": ["u", "û", "ü", "ú"], "c": ["c", "ç"]
    ]

    private func keys(_ mains: String, _ tops: String) -> [KeySpec] {
        let m = mains.unicodeScalars.split(separator: " ").map { String(String.UnicodeScalarView($0)) }
        let t = tops.unicodeScalars.split(separator: " ").map { String(String.UnicodeScalarView($0)) }
        return m.indices.map { KeySpec(id: $0 + 1, main: m[$0], top: t[$0] == "•" ? "" : t[$0]) }
    }

    private func symbolRow(_ names: String, leading: (String, CGFloat), trailing: String) -> [KeySpec] {
        var row: [KeySpec] = [KeySpec(id: 0, main: leading.0, width: leading.1)]
        for name in names.split(separator: " ") { row.append(KeySpec(id: row.count, main: String(name))) }
        row.append(KeySpec(id: row.count, main: trailing, width: 0))
        return row
    }

    private var symbolRows: [[KeySpec]] {
        var first: [KeySpec] = symbolRow("1 2 3 4 5 6 7 8 9 0 ، ,", leading: ("§", 158), trailing: "delete.left")
        first[0].width = 158
        let second = symbolRow("[ ] { } # % ^ * + = \\ |", leading: ("arrow.right.to.line", 253), trailing: "")
        let third = symbolRow("- / : ؛ ( ) $ & @ € ﷼ ~", leading: ("arrow.uturn.backward", 295), trailing: "return")
        var fourth = symbolRow("gap … . ، ؟ ! ' \" _ £", leading: ("arrow.uturn.forward", 383), trailing: "gap")
        fourth[1].width = 178
        let back: String = isArabic ? "ابج" : "abc"
        var fifth = symbolRow("", leading: ("globe", 233), trailing: "keyboard.chevron.compact.down")
        fifth.removeLast()
        let items: [(String, CGFloat)] = [(back, 233), ("mic", 233), (" ", 1040), (back, 361), ("keyboard.chevron.compact.down", 0)]
        for item in items { fifth.append(KeySpec(id: fifth.count, main: item.0, width: item.1)) }
        return [first, second, third, fourth, fifth]
    }

    private var rows: [[KeySpec]] {
        if showsSymbols { return symbolRows }
        let numbers = keys("§ 1 2 3 4 5 6 7 8 9 0 - =", isArabic ? "± ! @ # $ % ^ & * ( ) _ +" : "± ! @ $ £ % ^ & * ( ) _ +")
        let upper = isArabic ? keys("ض ص ث ق ف غ ع ه خ ح ج ة", "\u{64E} \u{64B} \u{650} \u{64D} \u{64F} \u{64C} \u{652} \u{651} [ ] { }")
            : keys("q w e r t y u i o p [ ]", "• • • • • • • • • • { }")
        let middle = isArabic ? keys("ش س ي ب ل ا ت ن م ك ؛ \\", "« » ى • • آ • ، , : \" |")
            : keys("a s d f g h j k l ; ' \\", "• • • • • • • • • : \" |")
        let lower = isArabic ? keys("- ظ ط ذ د ز ر و ، . /", "• ' • ئ ء أ إ ؤ > < ؟")
            : keys("` z x c v b n m , . /", "~ • • • • • • • < > ?")
        func key(_ id: Int, _ name: String, _ width: CGFloat) -> KeySpec { KeySpec(id: id, main: name, width: width) }
        var first: [KeySpec] = numbers
        first.append(key(99, "delete.left", 0))

        var second: [KeySpec] = [key(0, "arrow.right.to.line", 253)]
        second.append(contentsOf: upper)
        second.append(key(99, "", 0))

        let languageLabel: String = isArabic ? "abc" : "ابج"
        var third: [KeySpec] = [key(0, languageLabel, 295)]
        third.append(contentsOf: middle)
        third.append(key(99, "return", 0))

        var fourth: [KeySpec] = [key(0, "shift", 206)]
        fourth.append(contentsOf: lower)
        fourth.append(key(99, "shift", 0))

        var fifth: [KeySpec] = []
        fifth.append(key(0, "globe", 233))
        fifth.append(key(1, ".?123", 233))
        fifth.append(key(2, "mic", 233))
        fifth.append(key(3, " ", 1040))
        fifth.append(key(4, ".?123", 361))
        fifth.append(key(5, "keyboard.chevron.compact.down", 0))

        return [first, second, third, fourth, fifth]
    }

    private var designHeight: CGFloat {
        let top: CGFloat = equationMode ? equationTopHeight : (showsFormatBar ? normalTopHeight : 60)
        return top + firstRowHeight + 4 * otherRowHeight + 5 * 18 + 12
    }

    var body: some View {
        GeometryReader { proxy in
            let s: CGFloat = (fixedScreenSize ? UIScreen.main.bounds.width : proxy.size.width) / 2576
            VStack(spacing: 18 * s) {
                if equationMode {
                    equationPanel(s)
                } else {
                    VStack(spacing: 4 * s) {
                        ZStack {
                            Text((dictation.isListening ? "🎙 " : "") + title).lineLimit(1).font(.system(size: 36 * s))
                            HStack {
                                EquationKeyButton(scale: s, action: { startEquation() })
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10 * s)
                        }
                        .frame(height: 60 * s)
                        if showsFormatBar { formatBar(s) }
                    }
                    .frame(height: (showsFormatBar ? normalTopHeight : 60) * s)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 18 * s) {
                        ForEach(row) { spec in
                            KeyCap(spec: spec, scale: s, height: rowHeight(index, s),
                                   shifted: isShifted, alternates: alternates(spec),
                                   highlighted: spec.main == "mic" && dictation.isListening,
                                   caretDragEnabled: !equationMode,
                                   onPress: { activeRow = index }, onInput: handle)
                                .opacity(spec.main == "gap" ? 0 : 1)
                        }
                    }
                    .zIndex(activeRow == index ? 1 : 0)
                }
            }
        }
        .frame(width: fixedScreenSize ? UIScreen.main.bounds.width : nil,
               height: fixedScreenSize ? UIScreen.main.bounds.width * designHeight / 2576 : nil)
        .aspectRatio(fixedScreenSize ? nil : 2576.0 / designHeight, contentMode: .fit)
        .background(PagesTheme.keyboardBackground)
        .ignoresSafeArea(.container, edges: .horizontal)
        .environment(\.layoutDirection, .leftToRight)
        .layoutPriority(1)
        .onDisappear { dictation.stop() }
    }

    /// شريط تنسيق مثل Pages: يُطبَّق على الجزء المحدد من النص فقط.
    private func formatBar(_ s: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14 * s) {
                formatButton("bold", s) { CustomTextView.current?.toggleBold() }
                formatButton("italic", s) { CustomTextView.current?.toggleItalic() }
                formatButton("underline", s) { CustomTextView.current?.toggleUnderline() }
                formatButton("strikethrough", s) { CustomTextView.current?.toggleStrikethrough() }
                Menu {
                    Button("أسود") { CustomTextView.current?.applyTextColor(.black) }
                    Button("أحمر") { CustomTextView.current?.applyTextColor(.systemRed) }
                    Button("أزرق") { CustomTextView.current?.applyTextColor(.systemBlue) }
                    Button("أخضر") { CustomTextView.current?.applyTextColor(.systemGreen) }
                    Button("برتقالي") { CustomTextView.current?.applyTextColor(.systemOrange) }
                    Button("بنفسجي") { CustomTextView.current?.applyTextColor(.systemPurple) }
                } label: {
                    Image(systemName: "paintpalette").font(.system(size: 34 * s, weight: .medium)).frame(width: 64 * s, height: 48 * s).contentShape(Rectangle())
                }
                .buttonStyle(ReactiveKeyButtonStyle())
                Menu {
                    Button("Times New Roman (الافتراضي)") { CustomTextView.current?.applyFontName("TimesNewRomanPSMT") }
                    Button("Arial") { CustomTextView.current?.applyFontName("ArialMT") }
                    Button("Georgia") { CustomTextView.current?.applyFontName("Georgia") }
                    Button("Courier") { CustomTextView.current?.applyFontName("CourierNewPSMT") }
                    Button("Helvetica") { CustomTextView.current?.applyFontName("HelveticaNeue") }
                    Button("الافتراضي") { CustomTextView.current?.applyFontName(nil) }
                } label: {
                    Image(systemName: "textformat").font(.system(size: 34 * s, weight: .medium)).frame(width: 64 * s, height: 48 * s).contentShape(Rectangle())
                }
                .buttonStyle(ReactiveKeyButtonStyle())
                Menu {
                    ForEach([8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36], id: \.self) { size in
                        Button(size == 12 ? "12 (الافتراضي)" : "\(size)") { CustomTextView.current?.applyFontSize(CGFloat(size)) }
                    }
                } label: {
                    Text("12").font(.system(size: 30 * s, weight: .semibold)).frame(width: 64 * s, height: 48 * s).contentShape(Rectangle())
                }
                .buttonStyle(ReactiveKeyButtonStyle())
                formatButton("textformat.size.smaller", s) { CustomTextView.current?.adjustFontSize(by: -2) }
                formatButton("textformat.size.larger", s) { CustomTextView.current?.adjustFontSize(by: 2) }
                formatButton("text.alignright", s) { CustomTextView.current?.applyAlignment(.right) }
                formatButton("text.aligncenter", s) { CustomTextView.current?.applyAlignment(.center) }
                formatButton("text.alignleft", s) { CustomTextView.current?.applyAlignment(.left) }
                formatButton("text.justify", s) { CustomTextView.current?.applyAlignment(.justified) }
                formatButton("list.bullet", s) { CustomTextView.current?.toggleList(numbered: false) }
                formatButton("list.number", s) { CustomTextView.current?.toggleList(numbered: true) }
                formatButton("tablecells", s) { NotificationCenter.default.post(name: .civilBoardInsertTable, object: nil) }
                formatButton("eraser", s) { CustomTextView.current?.clearFormatting() }
            }
            .padding(.horizontal, 16 * s)
            .foregroundStyle(Color.primary)
        }
        .frame(height: 52 * s)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func formatButton(_ icon: String, _ s: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 34 * s, weight: .medium)).frame(width: 64 * s, height: 48 * s).contentShape(Rectangle())
        }
        .buttonStyle(ReactiveKeyButtonStyle())
    }

    private func rowHeight(_ index: Int, _ scale: CGFloat) -> CGFloat {
        (index == 0 ? firstRowHeight : otherRowHeight) * scale
    }

    private func alternates(_ spec: KeySpec) -> [String] {
        if let list = variants[spec.main] { return isShifted ? list.map { $0.uppercased() } : list }
        return spec.top.isEmpty ? [] : [spec.main, spec.top]
    }

    // MARK: - Equation panel

    private func equationPanel(_ s: CGFloat) -> some View {
        VStack(spacing: 10 * s) {
            HStack(spacing: 14 * s) {
                Button { finishEquation(insert: true) } label: {
                    Text("إدراج")
                        .font(.system(size: 40 * s, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 230 * s, height: 100 * s)
                        .background(RoundedRectangle(cornerRadius: 18 * s).fill(canInsertEquation ? PagesTheme.accent : PagesTheme.accent.opacity(0.4)))
                }
                .buttonStyle(ReactiveKeyButtonStyle())

                ZStack {
                    RoundedRectangle(cornerRadius: 16 * s).fill(Color.white)
                    if canInsertEquation {
                        let rendered: MathRendered = MathRenderer.render(latex: latexText, fontSize: 60 * s)
                        Image(uiImage: rendered.image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: rendered.size.width, maxHeight: rendered.size.height)
                            .padding(10 * s)
                    } else {
                        Text("المعادلة").font(.system(size: 34 * s)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150 * s)

                Button { finishEquation(insert: false) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 40 * s, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 130 * s, height: 100 * s)
                        .background(RoundedRectangle(cornerRadius: 18 * s).fill(Color.white))
                }
                .buttonStyle(ReactiveKeyButtonStyle())
            }
            .padding(.horizontal, 10 * s)

            HStack(spacing: 10 * s) {
                Text(latexDisplay)
                    .font(.system(size: 38 * s, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16 * s)
                    .frame(height: 70 * s)
                    .background(RoundedRectangle(cornerRadius: 14 * s).fill(Color.white))
                caretButton("chevron.left", s) { latexMove(-1) }
                caretButton("chevron.right", s) { latexMove(1) }
            }
            .padding(.horizontal, 10 * s)

            HStack(spacing: 8 * s) {
                ForEach(snippets.indices, id: \.self) { index in
                    Button {
                        latexInsert(snippets[index].1)
                        latexMove(-snippets[index].2)
                    } label: {
                        Text(snippets[index].0)
                            .font(.system(size: 38 * s))
                            .foregroundStyle(Color.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 64 * s)
                            .background(RoundedRectangle(cornerRadius: 12 * s).fill(Color.white))
                    }
                    .buttonStyle(ReactiveKeyButtonStyle())
                }
            }
            .padding(.horizontal, 10 * s)
        }
        .frame(height: equationTopHeight * s)
    }

    private func caretButton(_ icon: String, _ s: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 34 * s, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 110 * s, height: 70 * s)
                .background(RoundedRectangle(cornerRadius: 14 * s).fill(Color.white))
        }
        .buttonStyle(ReactiveKeyButtonStyle())
    }

    private var latexDisplay: String {
        let chars: [Character] = Array(latexText)
        let caret: Int = min(max(latexCaret, 0), chars.count)
        return String(chars[..<caret]) + "│" + String(chars[caret...])
    }

    private func latexInsert(_ value: String) {
        var chars: [Character] = Array(latexText)
        let caret: Int = min(max(latexCaret, 0), chars.count)
        let added: [Character] = Array(value)
        chars.insert(contentsOf: added, at: caret)
        latexText = String(chars)
        latexCaret = caret + added.count
    }

    private func latexDelete() {
        var chars: [Character] = Array(latexText)
        let caret: Int = min(max(latexCaret, 0), chars.count)
        guard caret > 0 else { return }
        chars.remove(at: caret - 1)
        latexText = String(chars)
        latexCaret = caret - 1
    }

    private func latexMove(_ delta: Int) {
        latexCaret = min(max(latexCaret + delta, 0), latexText.count)
    }

    private func startEquation() {
        savedArabic = isArabic
        isArabic = false
        showsSymbols = false
        isShifted = false
        equationMode = true
    }

    private func finishEquation(insert: Bool) {
        if insert, canInsertEquation {
            let trimmed: String = latexText.trimmingCharacters(in: .whitespacesAndNewlines)
            if usesBindingOnly {
                text.append(trimmed)
            } else if let view = (UIResponder.focused as? CustomTextView) ?? CustomTextView.current {
                view.insertEquation(trimmed)
            }
        }
        equationMode = false
        latexText = ""
        latexCaret = 0
        showsSymbols = false
        isArabic = savedArabic
    }

    private func handleEquationKey(_ value: String) {
        switch value {
        case "delete.left": latexDelete()
        case "shift": isShifted.toggle()
        case "globe": isArabic.toggle()
        case "abc", "ابج":
            if showsSymbols { showsSymbols = false } else { isArabic.toggle() }
        case ".?123": showsSymbols = true
        case "keyboard.chevron.compact.down":
            finishEquation(insert: false)
            onDone()
        case "return": finishEquation(insert: true)
        case "arrow.right.to.line", "arrow.uturn.backward", "arrow.uturn.forward", "mic", "", "gap": break
        default:
            latexInsert(value)
            isShifted = false
        }
    }

    // MARK: - Page typing

    private func handle(_ value: String) {
        if equationMode { handleEquationKey(value); return }
        switch value {
        case "delete.left":
            if !usesBindingOnly, let input = UIResponder.focused as? UIKeyInput { input.deleteBackward() }
            else if !text.isEmpty { text.removeLast() }
        case "shift": isShifted.toggle()
        case "globe": isArabic.toggle()
        case "abc", "ابج":
            if showsSymbols { showsSymbols = false } else { isArabic.toggle() }
        case ".?123": showsSymbols = true
        case "mic": dictation.toggle(arabic: isArabic) { applyDictation($0, final: $1) }
        case "arrow.uturn.backward": (UIResponder.focused as? CustomTextView)?.undoTyping()
        case "arrow.uturn.forward": (UIResponder.focused as? CustomTextView)?.redoTyping()
        case "return": insert("\n")
        case "arrow.right.to.line": insert("\t")
        case "keyboard.chevron.compact.down": onDone()
        case "", "gap": break
        default:
            insert(value)
            isShifted = false
        }
    }

    /// الإملاء الصوتي: يُكتب مباشرة في الأسطر (وليس داخل الكيبورد) ويُحدَّث أثناء الكلام.
    private func applyDictation(_ value: String, final: Bool) {
        if !usesBindingOnly, let view = UIResponder.focused as? CustomTextView {
            view.setDictation(value)
            if final { view.commitDictation() }
        } else {
            let base = fallbackBase ?? text
            fallbackBase = final ? nil : base
            text = base + value
        }
    }

    private func insert(_ value: String) {
        if !usesBindingOnly, let input = UIResponder.focused as? UIKeyInput { input.insertText(value) }
        else { text.append(value) }
    }
}

struct KeyCap: View {

    let spec: KeySpec
    let scale: CGFloat
    let height: CGFloat
    let shifted: Bool
    let alternates: [String]
    var highlighted: Bool = false
    var caretDragEnabled: Bool = true
    let onPress: () -> Void
    let onInput: (String) -> Void

    @State private var pressed = false
    @State private var lingering = false
    @State private var releaseTask: Task<Void, Never>?
    @State private var showsAlternates = false
    @State private var selection = 0
    @State private var holdTask: Task<Void, Never>?
    @State private var caretMode = false

    private var isSpace: Bool { spec.main == " " }
    private var isDelete: Bool { spec.main == "delete.left" }

    private var isSymbol: Bool { spec.main.count > 2 && spec.main.first?.isASCII == true && spec.main != "abc" && spec.main != ".?123" }

    private var output: String {
        if shifted && !spec.top.isEmpty { return spec.top }
        return shifted && spec.main.count == 1 ? spec.main.uppercased() : spec.main
    }

    /// التظليل يبقى ظاهراً أثناء الضغط و~120ms بعد رفع الإصبع ليرى عمر أين ضغط.
    private var isActive: Bool { (pressed || lingering) && spec.main != "gap" && !spec.main.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if !spec.top.isEmpty { Text(spec.top).font(.system(size: 36 * scale)) }
            if isSymbol { Image(systemName: spec.main).font(.system(size: 44 * scale)) }
            else { Text(spec.top.isEmpty ? spec.main.uppercased() : spec.main).font(.system(size: 46 * scale)) }
        }
        .foregroundStyle(isActive ? Color.white : Color.primary)
        .frame(maxWidth: keyWidth)
        .frame(height: height)
        .background(fill)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .overlay(
            RoundedRectangle(cornerRadius: corner)
                .stroke(isActive ? PagesTheme.accent : Color.clear, lineWidth: 3 * scale)
        )
        .scaleEffect(isActive ? 1.07 : 1)
        .shadow(color: isActive ? PagesTheme.accent.opacity(0.45) : Color.clear, radius: 10 * scale, y: 3 * scale)
        .animation(.easeOut(duration: 0.08), value: isActive)
        .overlay(alignment: .top) { popup }
        .zIndex(isActive ? 2 : 0)
        .gesture(pressGesture)
    }

    private var keyWidth: CGFloat {
        if spec.width == 0 { return CGFloat.infinity }
        return spec.width * scale
    }

    private var fill: Color { isActive ? PagesTheme.accent : (highlighted ? Color.red.opacity(0.35) : Color.white) }

    private var corner: CGFloat { scale * 16 }

    /// بالون معاينة مثل كيبورد iOS: الحرف كبيراً فوق المفتاح أثناء الضغط.
    @ViewBuilder private var previewBalloon: some View {
        if pressed && !showsAlternates && !caretMode && spec.main != "gap" && !spec.main.isEmpty {
            VStack(spacing: 0) {
                if isSymbol {
                    Image(systemName: spec.main).font(.system(size: 64 * scale, weight: .medium))
                } else if isSpace {
                    Text("مسافة").font(.system(size: 52 * scale, weight: .semibold))
                } else {
                    Text(output).font(.system(size: 84 * scale, weight: .semibold))
                }
            }
            .foregroundStyle(Color.primary)
            .frame(minWidth: 150 * scale)
            .frame(height: 170 * scale)
            .padding(.horizontal, 24 * scale)
            .background(
                RoundedRectangle(cornerRadius: 28 * scale)
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.28), radius: 10 * scale, y: 4 * scale)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28 * scale)
                    .stroke(PagesTheme.accent, lineWidth: 3 * scale)
            )
            .fixedSize()
            .offset(y: -(height + 14 * scale))
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder private var popup: some View {
        ZStack {
            previewBalloon
            if showsAlternates {
            HStack(spacing: 0) {
                ForEach(alternates.indices, id: \.self) { i in
                    Text(alternates[i]).font(.system(size: 56 * scale))
                        .frame(width: 130 * scale, height: 140 * scale)
                        .background(i == selection ? PagesTheme.accent : Color.white)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20 * scale))
            .shadow(radius: 6)
            .fixedSize()
            .offset(y: -(height + 12 * scale))
            }
        }
    }

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in changed(value.translation) }
            .onEnded { value in ended(value.translation) }
    }

    private func changed(_ translation: CGSize) {
        if !pressed { begin() }
        if caretMode {
            (UIResponder.focused as? CustomTextView)?.dragCaret(by: translation)
            return
        }
        guard showsAlternates else { return }
        let unit: CGFloat = scale * 80
        let ratio: CGFloat = translation.width / unit
        let middle: Int = alternates.count / 2
        let proposed: Int = middle.advanced(by: Int(ratio.rounded()))
        let last: Int = alternates.count.advanced(by: -1)
        selection = min(max(proposed, 0), last)
    }

    private func ended(_ translation: CGSize) {
        holdTask?.cancel()
        holdTask = nil
        if caretMode {
            (UIResponder.focused as? CustomTextView)?.endCaretDrag()
            caretMode = false
            pressed = false
            lingerHighlight()
            return
        }
        if isDelete {
            pressed = false
            lingerHighlight()
            return
        }
        let flicked: Bool = translation.height > 20 && !spec.top.isEmpty
        if showsAlternates { onInput(alternates[selection]) }
        else if flicked { onInput(spec.top) }
        else { onInput(output) }
        pressed = false
        showsAlternates = false
        lingerHighlight()
    }

    /// يُبقي تظليل المفتاح ~120ms بعد رفع الإصبع.
    private func lingerHighlight() {
        lingering = true
        releaseTask?.cancel()
        releaseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            lingering = false
        }
    }

    private func begin() {
        releaseTask?.cancel()
        lingering = false
        pressed = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onPress()
        if isDelete {
            // الحذف: يحذف فوراً، وعند الاستمرار بالضغط يتكرر الحذف ويتسارع.
            onInput("delete.left")
            holdTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(380))
                var count: Int = 0
                while !Task.isCancelled {
                    onInput("delete.left")
                    count += 1
                    let delay: Int = count > 12 ? 35 : 70
                    try? await Task.sleep(for: .milliseconds(delay))
                }
            }
            return
        }
        if isSpace && caretDragEnabled {
            // ضغطة مطوّلة على المسافة ثم سحب = تحريك موضع الكتابة في أي مكان من الصفحة
            holdTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                caretMode = true
                (UIResponder.focused as? CustomTextView)?.beginCaretDrag()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
            return
        }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, !alternates.isEmpty else { return }
            selection = alternates.count / 2
            showsAlternates = true
        }
    }
}

struct EquationKeyButton: View {

    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * scale) {
                Image(systemName: "function").font(.system(size: 36 * scale, weight: .medium))
                Text("معادلة").font(.system(size: 32 * scale, weight: .medium))
            }
            .padding(.horizontal, 22 * scale)
            .frame(height: 50 * scale)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14 * scale))
            .foregroundStyle(Color.primary)
        }
        .buttonStyle(ReactiveKeyButtonStyle())
    }
}
