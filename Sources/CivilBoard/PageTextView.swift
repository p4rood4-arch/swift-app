import UIKit

class CustomTextView: UITextView {
    static var pendingPoint: CGPoint?
    /// حقل الكتابة النشط (لإدراج المعادلات من نافذة أخرى).
    static weak var current: CustomTextView?
    /// أثناء فتح نافذة المعادلات لا نُرجع التركيز تلقائياً لحقل الصفحة.
    static var focusSuspended = false
    var onTextChange: ((String) -> Void)?
    /// تنسيقات الأجزاء المحددة (ألوان/خطوط/عريض...) وتُحفظ مع النص.
    var styleRuns: [TextStyleRun] = []
    var onStyleRunsChange: (([TextStyleRun]) -> Void)?
    /// محاذاة الصندوق الافتراضية القديمة: تسري على الفقرات التي
    /// لا نمط خاصاً بها فقط، ولا تتغير بأزرار المحاذاة/الاتجاه.
    var paragraphAlignment: NSTextAlignment?
    /// اتجاه/محاذاة كل فقرة على حدة مفهرسة برقمها؛ تغيير سطر
    /// واحد لا يمسّ بقية الأسطر.
    var paragraphStyles: [ParagraphStyle] = []
    var onParagraphStylesChange: (([ParagraphStyle]) -> Void)?
    /// ضغطة مطوّلة على سطر فارغ (بإحداثيات الحقل) أثناء أداة التحديد لإدراج صورة.
    var onBlankLongPress: ((CGPoint) -> Void)?
    var baseFont = UIFont.systemFont(ofSize: 16)
    var spacing: CGFloat = 1.5
    private var undoStack: [String] = []
    private var redoStack: [String] = []
    private var undoRunsStack: [[TextStyleRun]] = []
    private var redoRunsStack: [[TextStyleRun]] = []
    private var undoParagraphStack: [[ParagraphStyle]] = []
    private var redoParagraphStack: [[ParagraphStyle]] = []
    private var dictationStart: Int?
    private var dictationLength = 0
    private var selectionPress: UILongPressGestureRecognizer?
    private var caretPan: UIPanGestureRecognizer?
    private var caretDragOrigin: CGPoint?
    private var caretDragScale: CGFloat = 1
    /// عند التفعيل تمر لمسات Apple Pencil عبر الحقل إلى لوحة الكتابة اليدوية تحته.
    var passPencil = false
    private var selectionAnchor: NSRange?

    // MARK: - Dictation (يكتب مباشرة في الأسطر)

    /// يستبدل النص المؤقت للإملاء الحالي بالنص الجديد في موضع المؤشر.
    func setDictation(_ value: String) {
        let current: NSString = (text ?? "") as NSString
        let start: Int
        var replaced: Int
        if let existing = dictationStart {
            start = min(existing, current.length)
            replaced = dictationLength
        } else {
            start = min(selectedRange.location, current.length)
            replaced = selectedRange.length
        }
        replaced = min(replaced, current.length - start)
        let result: String = current.replacingCharacters(in: NSRange(location: start, length: replaced), with: value)
        if measure(result) > bounds.height.rounded(.up) {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        if dictationStart == nil {
            pushUndo(text)
            redoStack.removeAll(); redoRunsStack.removeAll(); redoParagraphStack.removeAll()
        }
        let length: Int = (value as NSString).length
        dictationStart = start
        dictationLength = length
        paragraphStyles = ParagraphStyle.adjusted(
            paragraphStyles, oldText: current as String,
            replacing: NSRange(location: start, length: replaced), with: value)
        text = result
        selectedRange = NSRange(location: start + length, length: 0)
        restyle()
        onTextChange?(result)
        onParagraphStylesChange?(paragraphStyles)
    }

    /// يثبّت النص الحالي ويبدأ مقطع إملاء جديد بعده.
    func commitDictation() {
        dictationStart = nil
        dictationLength = 0
    }

    private func interruptDictation() {
        guard dictationStart != nil else { return }
        commitDictation()
        NotificationCenter.default.post(name: .dictationInterrupted, object: nil)
    }

    func undoTyping() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(text)
        redoRunsStack.append(styleRuns)
        redoParagraphStack.append(paragraphStyles)
        styleRuns = undoRunsStack.popLast() ?? styleRuns
        paragraphStyles = undoParagraphStack.popLast() ?? paragraphStyles
        apply(previous)
        onStyleRunsChange?(styleRuns)
        onParagraphStylesChange?(paragraphStyles)
    }

    func redoTyping() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(text)
        undoRunsStack.append(styleRuns)
        undoParagraphStack.append(paragraphStyles)
        styleRuns = redoRunsStack.popLast() ?? styleRuns
        paragraphStyles = redoParagraphStack.popLast() ?? paragraphStyles
        apply(next)
        onStyleRunsChange?(styleRuns)
        onParagraphStylesChange?(paragraphStyles)
    }

    private func apply(_ value: String) {
        text = value
        restyle()
        onTextChange?(value)
    }

    private var arabic: Bool { UserDefaults.standard.object(forKey: "CivilBoard.KeyboardArabic") as? Bool ?? true }
    private var lineHeight: CGFloat {
        max(BoardSafe.fontSize(baseFont.pointSize) * BoardSafe.spacing(spacing), 1)
    }

    private func measure(_ value: String) -> CGFloat {
        var padded: String = value
        if value.isEmpty || value.hasSuffix("\n") { padded.append(" ") }
        let styled = TextFlow.attributed(padded, font: baseFont, spacing: spacing, color: .clear, arabic: arabic, alignment: paragraphAlignment, paragraphStyles: paragraphStyles)
        return styled.boundingRect(with: CGSize(width: bounds.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height
    }

    private var appliedStyleKey = ""

    private func currentStyleKey() -> String {
        let runsKey = styleRuns.map {
            "\($0.location)-\($0.length)-\($0.colorHex ?? "")-\($0.fontName ?? "")"
        }.joined(separator: ",")
        let paragraphsKey = paragraphStyles.map {
            "\($0.alignment?.rawValue ?? "-")/\($0.rightToLeft.map { $0 ? "rtl" : "ltr" } ?? "-")"
        }.joined(separator: ",")
        return "\(baseFont.pointSize)|\(spacing)|\(arabic)|\(paragraphAlignment?.rawValue ?? -1)|\(text ?? "")|\(runsKey)|\(paragraphsKey)"
    }

    /// يعيد التنسيق فقط عند تغيّر النص أو الخط أو التباعد أو اللغة (أسرع بكثير من إعادة التنسيق عند كل تحديث).
    func restyleIfNeeded() {
        if currentStyleKey() != appliedStyleKey { restyle() }
    }

    /// نمط فقرة المؤشر الحالية (للكتابة الجديدة ووراثة Enter).
    private func paragraphStyleAtCaret() -> ParagraphStyle? {
        let source = (text ?? "") as NSString
        let index = ParagraphStyle.paragraphIndex(
            in: source, at: min(selectedRange.location, source.length))
        return paragraphStyles.indices.contains(index)
            ? paragraphStyles[index] : nil
    }

    func refreshTypingAttributes() {
        let source = (text ?? "") as NSString
        let line = source.substring(with: source.paragraphRange(for: NSRange(location: min(selectedRange.location, source.length), length: 0)))
        typingAttributes = TextFlow.attributes(line, font: baseFont, spacing: spacing, color: .clear, arabic: arabic, alignment: paragraphAlignment, paragraphStyle: paragraphStyleAtCaret())
    }

    func restyle() {
        defer { appliedStyleKey = currentStyleKey() }
        textContainerInset = UIEdgeInsets(top: TextFlow.baselineShift(font: baseFont, spacing: spacing), left: 0, bottom: 0, right: 0)
        let selection = selectedRange
        textStorage.setAttributedString(TextFlow.attributed(text, font: baseFont, spacing: spacing, color: .clear, arabic: arabic, alignment: paragraphAlignment, paragraphStyles: paragraphStyles))
        selectedRange = selection
        contentOffset = .zero
        let source = text as NSString
        let line = source.substring(with: source.paragraphRange(for: NSRange(location: min(selection.location, source.length), length: 0)))
        typingAttributes = TextFlow.attributes(line, font: baseFont, spacing: spacing, color: .clear, arabic: arabic, alignment: paragraphAlignment, paragraphStyle: paragraphStyleAtCaret())
    }

    private func adjustedInput(_ value: String) -> String {
        guard value == " ", let range: UITextRange = selectedTextRange else { return value }
        let caretX: CGFloat = caretRect(for: range.end).midX
        let style: NSParagraphStyle? = typingAttributes[.paragraphStyle] as? NSParagraphStyle
        var remaining: CGFloat = bounds.width - caretX
        if style?.baseWritingDirection == NSWritingDirection.rightToLeft { remaining = caretX }
        let limit: CGFloat = baseFont.pointSize
        if remaining < limit { return "\n" }
        return value
    }

    override func insertText(_ value: String) {
        interruptDictation()
        let input: String = adjustedInput(value)
        let current: NSString = (text ?? "") as NSString
        let selection: NSRange = selectedRange
        var result: String = current.replacingCharacters(in: selection, with: input)
        let inputLength: Int = (input as NSString).length
        let caret: Int = selection.location + inputLength
        let maximumHeight: CGFloat = bounds.height.rounded(.up)

        while measure(result) > maximumHeight {
            let length: Int = (result as NSString).length
            if length <= caret || !result.hasSuffix("\n") { break }
            result.removeLast()
        }

        if measure(result) > maximumHeight {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }

        pushUndo(text)
        redoStack.removeAll()
        redoRunsStack.removeAll()
        redoParagraphStack.removeAll()
        styleRuns = TextStyleRun.adjusted(styleRuns, replacing: selection, withLength: inputLength)
        // Enter وحده يورّث النمط الفعّال المحسوم لسابقه (اتجاهه
        // ومحاذاته كما يظهران)؛ اللصق متعدد الأسطر يرث النمط
        // الصريح لفقرة البداية فقط فلا يفرض اتجاهاً على نص ملصوق.
        var inherited: ParagraphStyle?
        if input == "\n" {
            let lineRange = current.paragraphRange(
                for: NSRange(location: min(selection.location, current.length),
                             length: 0))
            inherited = TextFlow.effectiveParagraphStyle(
                current.substring(with: lineRange), arabic: arabic,
                defaultAlignment: paragraphAlignment,
                style: paragraphStyleAtCaret())
        }
        paragraphStyles = ParagraphStyle.adjusted(
            paragraphStyles, oldText: current as String,
            replacing: selection, with: input, inherited: inherited)
        text = result
        selectedRange = NSRange(location: caret, length: 0)
        restyle()
        onTextChange?(result)
        onStyleRunsChange?(styleRuns)
        onParagraphStylesChange?(paragraphStyles)
    }

    override func deleteBackward() {
        interruptDictation()
        // الضغط على الحذف بعد معادلة يحذفها كاملة.
        let source: NSString = (text ?? "") as NSString
        let selection: NSRange = selectedRange
        if selection.length == 0, selection.location > 0, selection.location <= source.length,
           source.character(at: selection.location - 1) == TextFlow.equationEndUnit {
            let ranges: [NSRange] = TextFlow.equationRanges(in: source)
            if let marker = ranges.first(where: { NSMaxRange($0) == selection.location }) { selectedRange = marker }
        }
        let deleting = selectedRange.length > 0 ? selectedRange
            : NSRange(location: max(selectedRange.location - 1, 0), length: selectedRange.location > 0 ? 1 : 0)
        pushUndo(text)
        redoStack.removeAll()
        redoRunsStack.removeAll()
        redoParagraphStack.removeAll()
        styleRuns = TextStyleRun.adjusted(styleRuns, replacing: deleting, withLength: 0)
        paragraphStyles = ParagraphStyle.adjusted(
            paragraphStyles, oldText: source as String,
            replacing: deleting, with: "")
        super.deleteBackward()
        restyle()
        onTextChange?(text)
        onStyleRunsChange?(styleRuns)
        onParagraphStylesChange?(paragraphStyles)
    }

    private func pushUndo(_ value: String?) {
        undoStack.append(value ?? "")
        undoRunsStack.append(styleRuns)
        undoParagraphStack.append(paragraphStyles)
        if undoStack.count > 200 {
            undoStack.removeFirst(undoStack.count - 200)
            undoRunsStack.removeFirst(max(undoRunsStack.count - 200, 0))
            undoParagraphStack.removeFirst(max(undoParagraphStack.count - 200, 0))
        }
    }

    // MARK: - Focus

    override func becomeFirstResponder() -> Bool {
        let accepted: Bool = super.becomeFirstResponder()
        if accepted { CustomTextView.current = self }
        return accepted
    }

    // MARK: - Equations

    /// يدرج معادلة LaTeX عند موضع المؤشر (أو يستبدل النص المحدد) ضمن السطر ويكمل الكتابة بعدها.
    func insertEquation(_ latex: String) {
        let trimmed: String = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !isFirstResponder { _ = becomeFirstResponder() }
        insertText(TextFlow.equationToken(trimmed))
    }

    /// يمنع وقوف المؤشر أو أطراف التحديد داخل كود المعادلة المخفي.
    func snapSelectionOutOfEquations() {
        let source: NSString = (text ?? "") as NSString
        let ranges: [NSRange] = TextFlow.equationRanges(in: source)
        if ranges.isEmpty { return }
        let current: NSRange = selectedRange
        var start: Int = current.location
        var end: Int = NSMaxRange(current)
        for range in ranges {
            let lower: Int = range.location
            let upper: Int = NSMaxRange(range)
            if current.length == 0 {
                if start > lower && start < upper {
                    let target: Int = (start - lower) < (upper - start) ? lower : upper
                    start = target
                    end = target
                }
            } else {
                if start > lower && start < upper { start = lower }
                if end > lower && end < upper { end = upper }
            }
        }
        let result = NSRange(location: start, length: max(end - start, 0))
        if result != current { selectedRange = result }
    }

    // MARK: - Selection (ضغطة مطوّلة ثم سحب لتحديد نص أكبر)

    func installSelectionGestures() {
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleSelectionPress(_:)))
        press.minimumPressDuration = 0.3
        press.allowableMovement = 12
        selectionPress = press
        addGestureRecognizer(press)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === selectionPress { return true }
        if gestureRecognizer === caretPan {
            let point: CGPoint = gestureRecognizer.location(in: self)
            return selectedRange.length == 0 && isNearCaret(point)
        }
        // نعطّل ضغطة النظام المطوّلة حتى لا تتعارض مع التحديد المخصص.
        if gestureRecognizer is UILongPressGestureRecognizer { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    // MARK: - Pencil pass-through

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if passPencil, let touch = event?.allTouches?.first, touch.type == .pencil { return nil }
        return super.hitTest(point, with: event)
    }

    // MARK: - Caret dragging (بالإصبع، أو بالضغط المطوّل على زر المسافة ثم السحب)

    func installCaretPan() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleCaretPan(_:)))
        pan.maximumNumberOfTouches = 1
        caretPan = pan
        addGestureRecognizer(pan)
    }

    private func isNearCaret(_ point: CGPoint) -> Bool {
        guard let range = selectedTextRange else { return false }
        let rect: CGRect = caretRect(for: range.end)
        let reach: CGFloat = max(lineHeight, 24)
        return abs(point.x - rect.midX) < reach && abs(point.y - rect.midY) < reach
    }

    @objc func handleCaretPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            interruptDictation()
            let point: CGPoint = gesture.location(in: self)
            placeCaret(at: CGPoint(x: min(max(point.x, 0), bounds.width - 1), y: min(max(point.y, 0), bounds.height - 1)), createsLines: false)
        default:
            snapSelectionOutOfEquations()
        }
    }

    private func pageScale() -> CGFloat {
        let origin: CGPoint = convert(CGPoint.zero, to: nil)
        let unit: CGPoint = convert(CGPoint(x: 100, y: 0), to: nil)
        let scale: CGFloat = hypot(unit.x - origin.x, unit.y - origin.y) / 100
        return scale > 0.01 ? scale : 1
    }

    func beginCaretDrag() {
        interruptDictation()
        guard let range = selectedTextRange else { return }
        let rect: CGRect = caretRect(for: range.end)
        caretDragOrigin = CGPoint(x: rect.midX, y: rect.midY)
        caretDragScale = pageScale()
    }

    func dragCaret(by translation: CGSize) {
        guard let origin = caretDragOrigin else { return }
        let target = CGPoint(x: origin.x + translation.width / caretDragScale, y: origin.y + translation.height / caretDragScale)
        placeCaret(at: CGPoint(x: min(max(target.x, 0), bounds.width - 1), y: min(max(target.y, 0), bounds.height - 1)), createsLines: false)
    }

    func endCaretDrag() {
        caretDragOrigin = nil
        snapSelectionOutOfEquations()
    }

    // MARK: - Handwriting → text

    /// يدرج نصاً متعرَّفاً عليه من خط اليد عند النقطة (بإحداثيات الحقل) مع مسافات تفصله عن الكلمات المجاورة.
    func insertRecognized(_ value: String, at point: CGPoint) {
        placeCaret(at: point)
        let source: NSString = (text ?? "") as NSString
        let caret: Int = min(selectedRange.location, source.length)
        var insertion: String = value
        func isBreak(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x0A || unit == 0x09 || unit == 0xA0 }
        if caret > 0, !isBreak(source.character(at: caret - 1)) { insertion = " " + insertion }
        if caret < source.length, !isBreak(source.character(at: caret)) { insertion += " " }
        insertText(insertion)
    }

    @objc func handleSelectionPress(_ gesture: UILongPressGestureRecognizer) {
        let point: CGPoint = gesture.location(in: self)
        switch gesture.state {
        case .began:
            if let forward = onBlankLongPress, isBlankArea(point) {
                selectionAnchor = nil
                forward(point)
                return
            }
            interruptDictation()
            if !isFirstResponder { _ = becomeFirstResponder() }
            guard let position = closestPosition(to: point) else { return }
            let index: Int = offset(from: beginningOfDocument, to: position)
            let range: NSRange = wordRange(around: index)
            selectionAnchor = range
            selectedRange = range
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            guard let anchor = selectionAnchor, let position = closestPosition(to: point) else { return }
            let index: Int = offset(from: beginningOfDocument, to: position)
            let start: Int = min(anchor.location, index)
            let end: Int = max(NSMaxRange(anchor), index)
            let proposed = NSRange(location: start, length: end - start)
            if proposed != selectedRange { selectedRange = proposed }
        default:
            selectionAnchor = nil
            snapSelectionOutOfEquations()
        }
    }

    /// هل النقطة على سطر لا يحتوي نصاً (فارغ أو أسفل آخر سطر مكتوب)؟
    private func isBlankArea(_ point: CGPoint) -> Bool {
        let value: String = text ?? ""
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        let height: CGFloat = lineHeight
        let rawUsed = (measure(value) / height).rounded()
        let usedRows: Int = rawUsed.isFinite
            ? min(max(Int(min(rawUsed, 100_000)), 1), 100_000) : 1
        guard point.y.isFinite else { return true }
        let rawRow = point.y / height
        let row = rawRow.isFinite ? Int(min(max(rawRow, -100_000), 100_000)) : usedRows
        return row >= usedRows
    }

    private func wordRange(around index: Int) -> NSRange {
        let source: NSString = (text ?? "") as NSString
        let length: Int = source.length
        if length == 0 { return NSRange(location: 0, length: 0) }
        let wordSet: CharacterSet = CharacterSet.alphanumerics.union(CharacterSet.nonBaseCharacters)
        func isWordUnit(_ position: Int) -> Bool {
            guard let scalar = Unicode.Scalar(source.character(at: position)) else { return false }
            return wordSet.contains(scalar)
        }
        var start: Int = min(max(index, 0), length)
        var end: Int = start
        while start > 0 && isWordUnit(start - 1) { start -= 1 }
        while end < length && isWordUnit(end) { end += 1 }
        if start == end {
            if index < length { return NSRange(location: index, length: 1) }
            return NSRange(location: length - 1, length: 1)
        }
        return NSRange(location: start, length: end - start)
    }

    @objc func handleLineTap(_ gesture: UITapGestureRecognizer) { placeCaret(at: gesture.location(in: self)) }

    func placeCaret(at point: CGPoint, createsLines: Bool = true) {
        interruptDictation()
        let height: CGFloat = lineHeight
        // نقطة/حدود NaN أو ضخمة كانت تنهار في Int(...) هنا.
        let safeBoundsHeight = BoardSafe.extent(bounds.height, fallback: height)
        let pageRows: CGFloat = safeBoundsHeight / height
        let tappedRow: CGFloat = BoardSafe.coord(point.y, fallback: 0) / height
        let usedRows: CGFloat = measure(text) / height
        func safeInt(_ value: CGFloat, fallback: Int) -> Int {
            value.isFinite ? Int(min(max(value, -100_000), 100_000)) : fallback
        }
        let last: Int = max(safeInt(pageRows, fallback: 1) - 1, 0)
        let target: Int = min(max(safeInt(tappedRow, fallback: 0), 0), last)
        let used: Int = max(safeInt(usedRows.rounded(), fallback: 1), 1)
        if target >= used && !createsLines {
            selectedRange = NSRange(location: (text as NSString).length, length: 0)
        } else if target >= used {
            let missing: Int = used.distance(to: target).advanced(by: 1)
            let breaks: String = String(repeating: "\n", count: missing)
            let oldText = text ?? ""
            // أسطر النقر أسفل النص ترث النمط الصريح لآخر فقرة فقط؛
            // لا نثبّت اتجاهاً ضمنياً فتبقى كلمة خط يد إنجليزية LTR.
            paragraphStyles = ParagraphStyle.adjusted(
                paragraphStyles, oldText: oldText,
                replacing: NSRange(location: (oldText as NSString).length,
                                   length: 0),
                with: breaks)
            text = oldText.appending(breaks)
            selectedRange = NSRange(location: (text as NSString).length, length: 0)
            onTextChange?(text)
            onParagraphStylesChange?(paragraphStyles)
        } else if let position = closestPosition(to: point) {
            selectedTextRange = textRange(from: position, to: position)
        }
        restyle()
        snapSelectionOutOfEquations()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let point = CustomTextView.pendingPoint, bounds.height > 0 else { return }
        CustomTextView.pendingPoint = nil
        DispatchQueue.main.async { self.placeCaret(at: point) }
    }
}

// MARK: - Rich text formatting (تنسيق الجزء المحدد فقط، مثل Pages)

extension CustomTextView {

    /// المجال المستهدف: التحديد الحالي، أو الكلمة عند المؤشر إن لم يوجد تحديد.
    private var formattingRange: NSRange {
        if selectedRange.length > 0 { return selectedRange }
        let length = (text as NSString).length
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        return wordRangePublic(around: min(selectedRange.location, length - 1))
    }

    private func wordRangePublic(around index: Int) -> NSRange {
        let source = text as NSString
        var start = min(max(index, 0), source.length)
        var end = start
        func isWord(_ position: Int) -> Bool {
            guard position >= 0, position < source.length,
                  let scalar = Unicode.Scalar(source.character(at: position)) else { return false }
            return CharacterSet.alphanumerics.union(CharacterSet.nonBaseCharacters).contains(scalar)
        }
        while start > 0 && isWord(start - 1) { start -= 1 }
        while end < source.length && isWord(end) { end += 1 }
        if start == end { return NSRange(location: min(index, max(source.length - 1, 0)), length: source.length > 0 ? 1 : 0) }
        return NSRange(location: start, length: end - start)
    }

    private func mutateRuns(_ mutate: (inout TextStyleRun) -> Void) {
        let range = formattingRange
        guard range.length > 0 else { return }
        pushUndo(text)
        redoStack.removeAll()
        redoRunsStack.removeAll()
        redoParagraphStack.removeAll()
        var run = TextStyleRun(location: range.location, length: range.length)
        // وراثة التنسيق الحالي على المجال حتى لا يلغي تغييرٌ واحد بقية التنسيقات.
        if let existing = styleRuns.last(where: { $0.range.intersection(range) != nil }) {
            run.isBold = existing.isBold
            run.isItalic = existing.isItalic
            run.isUnderlined = existing.isUnderlined
            run.isStrikethrough = existing.isStrikethrough
            run.colorHex = existing.colorHex
            run.fontName = existing.fontName
            run.fontSize = existing.fontSize
        }
        mutate(&run)
        styleRuns.append(run)
        restyle()
        onStyleRunsChange?(styleRuns)
    }

    /// فقرات التحديد الحالي، أو فقرة المؤشر وحدها بلا تحديد.
    /// تحديد ينتهي عند أول حرف من فقرة لا يشمل تلك الفقرة.
    private var selectedParagraphRange: ClosedRange<Int> {
        let source = (text ?? "") as NSString
        let location = min(max(selectedRange.location, 0), source.length)
        let start = ParagraphStyle.paragraphIndex(in: source, at: location)
        guard selectedRange.length > 0 else { return start...start }
        let endLocation = min(max(NSMaxRange(selectedRange) - 1, location),
                              source.length)
        let end = ParagraphStyle.paragraphIndex(in: source, at: endLocation)
        return start...max(end, start)
    }

    /// يعدّل أنماط فقرات المؤشر/التحديد وحدها ويحفظها، دون مسّ
    /// محاذاة الصندوق الافتراضية ولا بقية الأسطر.
    private func mutateParagraphStyles(
        _ mutate: (inout ParagraphStyle, ParagraphStyle) -> Void
    ) {
        let source = (text ?? "") as NSString
        let paragraphs = selectedParagraphRange
        pushUndo(text)
        redoStack.removeAll()
        redoRunsStack.removeAll()
        redoParagraphStack.removeAll()
        var styles = paragraphStyles
        if styles.count <= paragraphs.upperBound {
            styles += Array(repeating: ParagraphStyle(),
                            count: paragraphs.upperBound - styles.count + 1)
        }
        // نص كل فقرة لحساب نمطها الفعّال قبل التعديل.
        var lines: [String] = []
        var location = 0
        while location < source.length {
            let range = source.paragraphRange(
                for: NSRange(location: location, length: 0))
            guard range.length > 0, NSMaxRange(range) > location else { break }
            lines.append(source.substring(with: range))
            location = NSMaxRange(range)
        }
        for index in paragraphs {
            let line = lines.indices.contains(index) ? lines[index] : ""
            let effective = TextFlow.effectiveParagraphStyle(
                line, arabic: arabic, defaultAlignment: paragraphAlignment,
                style: styles[index])
            mutate(&styles[index], effective)
        }
        paragraphStyles = ParagraphStyle.trimmed(styles)
        restyle()
        onParagraphStylesChange?(paragraphStyles)
    }

    /// محاذاة فقرة المؤشر وحدها (يمين/وسط/يسار/ضبط) مثل Pages،
    /// تُحفظ مع النص ولا تغيّر اتجاه الفقرة ولا بقية الأسطر.
    func applyAlignment(_ alignment: NSTextAlignment) {
        mutateParagraphStyles { style, _ in
            style.alignment = BoardTextAlignment(nstextAlignment: alignment)
        }
    }

    /// اتجاه فقرة المؤشر وحدها (RTL/LTR): تنتقل لمحاذاة جهتها
    /// الطبيعية، إلا إن كانت وسطاً/ضبطاً فتبقى محاذاتها ويتغير
    /// اتجاهها فقط. بقية الأسطر لا تتغير.
    func applyDirection(rightToLeft: Bool) {
        mutateParagraphStyles { style, effective in
            style.rightToLeft = rightToLeft
            if effective.alignment == .center
                || effective.alignment == .justified {
                style.alignment = effective.alignment
            } else {
                style.alignment = rightToLeft ? .right : .left
            }
        }
    }

    func toggleBold() { mutateRuns { $0.isBold = !($0.isBold ?? false) } }
    func toggleItalic() { mutateRuns { $0.isItalic = !($0.isItalic ?? false) } }
    func toggleUnderline() { mutateRuns { $0.isUnderlined = !($0.isUnderlined ?? false) } }
    func toggleStrikethrough() { mutateRuns { $0.isStrikethrough = !($0.isStrikethrough ?? false) } }
    func applyTextColor(_ color: UIColor) { mutateRuns { $0.colorHex = color.hexString } }
    func applyFontName(_ name: String?) { mutateRuns { $0.fontName = name } }
    func applyFontSize(_ size: CGFloat) {
        mutateRuns { $0.fontSize = min(max(size, 8), 48) }
    }
    func adjustFontSize(by delta: CGFloat) {
        mutateRuns { run in
            let current = run.fontSize ?? baseFont.pointSize
            run.fontSize = min(max(current + delta, 8), 48)
        }
    }
    func clearFormatting() {
        let range = formattingRange
        pushUndo(text)
        redoStack.removeAll()
        redoRunsStack.removeAll()
        redoParagraphStack.removeAll()
        if range.length > 0 {
            styleRuns.removeAll { $0.range.intersection(range) != nil }
        }
        // مسح التنسيق يعيد فقرة المؤشر أيضاً للافتراضي (اتجاه
        // تلقائي ومحاذاة الصندوق)، دون مسّ بقية الأسطر.
        var styles = paragraphStyles
        for index in selectedParagraphRange
        where styles.indices.contains(index) {
            styles[index] = ParagraphStyle()
        }
        paragraphStyles = ParagraphStyle.trimmed(styles)
        restyle()
        onStyleRunsChange?(styleRuns)
        onParagraphStylesChange?(paragraphStyles)
    }

    /// قائمة نقطية/مرقمة على أسطر التحديد (تبديل: إضافتها أو إزالتها).
    func toggleList(numbered: Bool) {
        let source = text as NSString
        guard source.length > 0 else { return }
        let paragraph = source.paragraphRange(for: formattingRange)
        let block = source.substring(with: paragraph)
        var lines = block.components(separatedBy: "\n")
        let bulletPrefix = "• "
        func numberPrefix(_ line: String) -> String? {
            let trimmed = line
            var digits = ""
            for character in trimmed {
                if character.isNumber { digits.append(character) } else { break }
            }
            guard !digits.isEmpty, trimmed.dropFirst(digits.count).hasPrefix(". ") else { return nil }
            return digits + ". "
        }
        let alreadyListed = lines.contains { $0.hasPrefix(bulletPrefix) || numberPrefix($0) != nil }
        if alreadyListed {
            lines = lines.map { line in
                if line.hasPrefix(bulletPrefix) { return String(line.dropFirst(bulletPrefix.count)) }
                if let prefix = numberPrefix(line) { return String(line.dropFirst(prefix.count)) }
                return line
            }
        } else {
            var number = 1
            lines = lines.map { line in
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
                defer { number += 1 }
                return numbered ? "\(number). \(line)" : bulletPrefix + line
            }
        }
        let replacement = lines.joined(separator: "\n")
        pushUndo(text)
        redoStack.removeAll()
        redoRunsStack.removeAll()
        redoParagraphStack.removeAll()
        styleRuns = TextStyleRun.adjusted(styleRuns, replacing: paragraph, withLength: (replacement as NSString).length)
        text = source.replacingCharacters(in: paragraph, with: replacement)
        selectedRange = NSRange(location: paragraph.location, length: (replacement as NSString).length)
        restyle()
        onTextChange?(text)
        onStyleRunsChange?(styleRuns)
    }

    /// إدراج جدول قابل للتحرير كنص منسّق عند المؤشر.
    func insertTable(rows: Int = 3, columns: Int = 3) {
        let cell = "        "
        let separator = "+" + Array(repeating: "--------", count: columns).joined(separator: "+") + "+"
        var lines: [String] = [separator]
        for _ in 0..<rows {
            lines.append("|" + Array(repeating: cell, count: columns).joined(separator: "|") + "|")
            lines.append(separator)
        }
        insertText("\n" + lines.joined(separator: "\n") + "\n")
    }
}
