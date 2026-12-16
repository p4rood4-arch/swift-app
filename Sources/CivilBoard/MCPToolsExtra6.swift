import SwiftUI
import UIKit
import Vision

/// مؤشر كلمة-كلمة: المؤشر يقف على كل كلمة مدة نطقها ثم ينزلق للكلمة التالية
/// بترتيب القراءة (يمين→يسار للعربية)، بدل مسح السطر كله يميناً ويساراً.
/// الكلمة الحالية مظللة بقوة مع فقاعة باسمها، والكلمات السابقة باهتة.
struct WordPointerItem {
    let text: String
    let rect: CGRect          // إحداثيات الصفحة (نقاط)
    let dwell: Double         // ثواني الوقوف على الكلمة
}

/// مقطع في تتابع شرح: سطر كلمة-كلمة، أو سطر عادي بالمؤشر القديم.
enum WordPointerSegment {
    case words(items: [WordPointerItem], label: String?, rtl: Bool)
    case line(rects: [CGRect], label: String?, seconds: Double, rtl: Bool)
    var seconds: Double {
        switch self {
        // +0.2 وقفة آخر كلمة: محسوبة هنا حتى لا يتأخر المؤشر عن الكلام
        // تراكمياً عبر مقاطع التتابع ولا تعود النافذة قبل انتهائه.
        case .words(let items, _, _): return items.reduce(0) { $0 + $1.dwell } + 0.2
        case .line(_, _, let s, _): return s
        }
    }
}

@MainActor
final class WordPointerState: ObservableObject {
    static let shared = WordPointerState()
    @Published private(set) var items: [WordPointerItem] = []
    @Published private(set) var currentIndex = -1
    @Published private(set) var label: String?
    @Published private(set) var documentID: UUID?
    @Published private(set) var pageIndex = -1
    @Published private(set) var rightToLeft = true
    /// بداية الوقوف على الكلمة الحالية + من أين انزلق المؤشر إليها.
    @Published private(set) var wordStartedAt = Date()
    @Published private(set) var glideFrom: CGPoint?
    private var task: Task<Void, Never>?
    private var lastPoint: CGPoint?
    private init() {}

    /// نقطة وقوف المؤشر على كلمة: عند بدايتها (يمينها للعربية) لا وسطها تماماً.
    static func anchor(for rect: CGRect, rtl: Bool) -> CGPoint {
        let inset = min(6, rect.width / 2)
        return CGPoint(x: rtl ? rect.maxX - inset : rect.minX + inset, y: rect.midY)
    }

    /// أين ينتهي المؤشر فعلياً بعد انجرافه داخل الكلمة (72% من عرضها).
    /// الانزلاق للكلمة التالية يبدأ من هنا، لا من بداية الكلمة السابقة،
    /// فلا يقفز المؤشر للخلف عند كل حدّ كلمة (كان هذا مصدر الاهتزاز).
    static func endAnchor(for rect: CGRect, rtl: Bool) -> CGPoint {
        let start = anchor(for: rect, rtl: rtl)
        let drift = rect.width * 0.72
        let x = rtl ? start.x - drift : start.x + drift
        return CGPoint(x: min(max(x, rect.minX + 2), max(rect.maxX - 2, rect.minX + 2)),
                       y: rect.midY)
    }

    func play(segments: [WordPointerSegment], documentID: UUID, pageIndex: Int,
              startDelay: Double = 0, pageSize: BoardPageSize? = nil) {
        // النافذة تبتعد عن سطر الشرح وحدها وتعود بعده؛ عمر يتفرج فقط.
        if let pageSize, let first = segments.first {
            let rect: CGRect?
            switch first {
            case .words(let items, _, _): rect = items.first?.rect
            case .line(let rects, _, _, _): rect = rects.first
            }
            if let rect {
                let total = segments.reduce(0) { $0 + $1.seconds }
                ClaudeWindowState.shared.avoidFocus(
                    fractionX: Double(rect.midX / max(pageSize.width, 1)),
                    fractionY: Double(rect.midY / max(pageSize.height, 1)),
                    seconds: total + startDelay)
            }
        }
        task?.cancel()
        ClaudePointerState.shared.clear()
        self.documentID = documentID
        self.pageIndex = pageIndex
        // شرح جديد يبدأ من كلمته الأولى مباشرة: نقطة نهاية شرح سابق
        // (ربما صفحة أخرى) كانت تجعل المؤشر يطير عبر الصفحة إليها.
        lastPoint = nil
        glideFrom = nil
        task = Task { @MainActor in
            if startDelay > 0 { try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(startDelay)) }
            for (segmentIndex, segment) in segments.enumerated() {
                if Task.isCancelled { return }
                // النافذة تبتعد عن سطر كل مقطع لا الأول فقط: تتابع ينزل
                // لسطر سفلي كانت النافذة تغطيه وهي مبتعدة عن السطر الأول.
                if segmentIndex > 0, let pageSize {
                    let rect: CGRect?
                    switch segment {
                    case .words(let segItems, _, _): rect = segItems.first?.rect
                    case .line(let rects, _, _, _): rect = rects.first
                    }
                    if let rect {
                        let remaining = segments[segmentIndex...]
                            .reduce(0) { $0 + $1.seconds }
                        ClaudeWindowState.shared.avoidFocus(
                            fractionX: Double(rect.midX / max(pageSize.width, 1)),
                            fractionY: Double(rect.midY / max(pageSize.height, 1)),
                            seconds: remaining)
                    }
                }
                switch segment {
                case .words(let wordItems, let segLabel, let rtl):
                    ClaudePointerState.shared.clear()
                    items = wordItems
                    label = segLabel
                    rightToLeft = rtl
                    // جدولة بمواعيد مطلقة من بداية المقطع: تأخّر استيقاظ
                    // مهمة واحدة لا يتراكم فيسبق المؤشرُ الكلامَ أو يتأخر عنه.
                    let segmentStart = Date()
                    var cumulative = 0.0
                    for (i, item) in wordItems.enumerated() {
                        if Task.isCancelled { return }
                        glideFrom = lastPoint
                        currentIndex = i
                        wordStartedAt = segmentStart.addingTimeInterval(cumulative)
                        lastPoint = Self.endAnchor(for: item.rect, rtl: rtl)
                        cumulative += item.dwell
                        let wait = segmentStart.addingTimeInterval(cumulative)
                            .timeIntervalSinceNow
                        if wait > 0 {
                            try? await Task.sleep(
                                nanoseconds: boardSafeSleepNanoseconds(wait))
                        }
                    }
                    // وقفة قصيرة على آخر كلمة قبل الانتقال/الاختفاء
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    items = []
                    currentIndex = -1
                    label = nil
                case .line(let rects, let segLabel, let seconds, let rtl):
                    items = []
                    currentIndex = -1
                    label = nil
                    ClaudePointerState.shared.show(rects: rects, label: segLabel,
                                                   documentID: documentID, pageIndex: pageIndex,
                                                   persistent: false, seconds: seconds + 0.4,
                                                   rightToLeft: rtl)
                    if let last = rects.last {
                        lastPoint = CGPoint(x: rtl ? last.minX : last.maxX, y: last.midY)
                    }
                    try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(seconds))
                }
            }
            if !Task.isCancelled { reset() }
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        reset()
    }

    private func reset() {
        items = []
        currentIndex = -1
        label = nil
        documentID = nil
        pageIndex = -1
        glideFrom = nil
        lastPoint = nil
    }
}

/// طبقة مؤشر الكلمات: تُرسم بإحداثيات الصفحة بجانب ClaudePointerOverlay.
struct WordPointerOverlay: View {
    @ObservedObject private var state = WordPointerState.shared
    let documentID: UUID
    let pageIndex: Int
    let pageSize: BoardPageSize

    private var isVisible: Bool {
        state.documentID == documentID && state.pageIndex == pageIndex
            && state.currentIndex >= 0 && state.currentIndex < state.items.count
    }

    var body: some View {
        Group {
            if isVisible {
                TimelineView(.animation) { timeline in
                    content(date: timeline.date)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    /// موضع المؤشر: انزلاق قصير من الكلمة السابقة ثم انجراف بطيء داخل
    /// الكلمة الحالية باتجاه القراءة مدة نطقها، مع اهتزاز خفيف حي.
    private func cursorPoint(at date: Date) -> CGPoint? {
        guard state.currentIndex >= 0, state.currentIndex < state.items.count else { return nil }
        let item = state.items[state.currentIndex]
        let rect = item.rect
        let elapsed = max(date.timeIntervalSince(state.wordStartedAt), 0)
        let start = WordPointerState.anchor(for: rect, rtl: state.rightToLeft)
        // مدة الانزلاق بحسب المسافة: كلمة مجاورة انزلاق قصير، وانتقال
        // لسطر جديد أطول قليلاً، وبسقف من مدة نطق الكلمة حتى لا يسبق الصوت.
        // سقف أقصر: التظليل ينتقل فوراً، فانزلاق طويل يجعل السهم
        // متأخراً عن الكلمة المنطوقة رغم صحة الجدولة.
        var glide = min(0.20, item.dwell * 0.35)
        if let from = state.glideFrom {
            let distance = hypot(start.x - from.x, start.y - from.y)
            glide = min(glide, max(0.12, Double(distance) / 1400))
        }
        if elapsed < glide, let from = state.glideFrom {
            let t = elapsed / max(glide, 0.01)
            // smootherstep: سرعة وتسارع صفريان عند الطرفين، بلا نفضة.
            let eased = CGFloat(t * t * t * (t * (t * 6 - 15) + 10))
            // قوس فقط عند تغيير السطر؛ على نفس السطر يمشي مستقيماً كالقلم.
            let lift = min(abs(start.y - from.y) * 0.25, 10)
            let arc = CGFloat(sin(t * .pi)) * -lift
            return CGPoint(x: from.x + (start.x - from.x) * eased,
                           y: from.y + (start.y - from.y) * eased + arc)
        }
        let span = max(item.dwell - glide, 0.1)
        let raw = min(max((elapsed - glide) / span, 0), 1)
        // انجراف داخل الكلمة بتسارع وتباطؤ ناعمين لا سرعة ثابتة تنقطع فجأة.
        let progress = raw * raw * (3 - 2 * raw)
        let drift = rect.width * 0.72 * CGFloat(progress)
        let x = state.rightToLeft ? start.x - drift : start.x + drift
        return CGPoint(x: x, y: rect.midY)
    }

    private func content(date: Date) -> some View {
        let cursor = cursorPoint(at: date)
        return ZStack {
            wordHighlights
            cursorArrow(cursor: cursor)
            wordBubble
            labelBubble
        }
        .frame(width: pageSize.width, height: pageSize.height)
    }

    // تظليل ثابت بلا نبض: النبض كل إطار كان يعيد رسم الطبقة ويبدو اهتزازاً.
    private var wordHighlights: some View {
        ForEach(Array(state.items.enumerated()), id: \.offset) { index, item in
            let isCurrent = index == state.currentIndex
            let isPast = index < state.currentIndex
            if isCurrent || isPast {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.yellow.opacity(isCurrent ? 0.45 : 0.13))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.orange.opacity(isCurrent ? 1 : 0.35),
                                    lineWidth: isCurrent ? 2.2 : 1)
                    )
                    .frame(width: item.rect.width, height: item.rect.height)
                    .position(x: item.rect.midX, y: item.rect.midY)
            }
        }
    }

    @ViewBuilder
    private func cursorArrow(cursor: CGPoint?) -> some View {
        if let cursor {
            Circle()
                .stroke(Color.orange.opacity(0.65), lineWidth: 2)
                .frame(width: 26, height: 26)
                .position(x: cursor.x, y: cursor.y)
            Image(systemName: "cursorarrow.fill")
                .font(.system(size: 30))
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.55), radius: 2, x: 1, y: 1)
                .overlay(
                    Image(systemName: "cursorarrow")
                        .font(.system(size: 30))
                        .foregroundStyle(Color.black)
                )
                .rotationEffect(.degrees(-6))
                .position(x: cursor.x - 4, y: cursor.y + 15)
        }
    }

    /// فقاعة الكلمة الحالية نفسها فوقها مباشرة.
    @ViewBuilder
    private var wordBubble: some View {
        if state.currentIndex >= 0, state.currentIndex < state.items.count {
            let item = state.items[state.currentIndex]
            Text(item.text)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.orange))
                .shadow(radius: 3)
                // قرب أعلى الصفحة تنقلب الفقاعة تحت السطر بدل أن
                // تُقصّ فوقه وتغطي فقاعة الشرح.
                .position(x: min(max(item.rect.midX, 60), max(pageSize.width - 60, 60)),
                          y: item.rect.minY < 76
                              ? item.rect.maxY + 20
                              : item.rect.minY - 20)
                .environment(\.layoutDirection, state.rightToLeft ? .rightToLeft : .leftToRight)
        }
    }

    /// فقاعة شرح اختياري (explain_line) فوق السطر كله.
    @ViewBuilder
    private var labelBubble: some View {
        if let label = state.label, !label.isEmpty, let first = state.items.first {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.blue))
                .shadow(radius: 3)
                .position(x: min(max(first.rect.midX, 80), max(pageSize.width - 80, 80)),
                          y: first.rect.minY < 76
                              ? first.rect.maxY + 52
                              : first.rect.minY - 52)
                .environment(\.layoutDirection, .rightToLeft)
        }
    }
}

extension MCPTools {

    static let wordToolNames: [String] = ["point_words", "explain_line"]

    // MARK: - Word boxes (صناديق كل كلمة من Vision)

    struct OCRWordBox {
        let text: String
        /// صندوق Vision المطبّع (الأصل أسفل-يسار).
        let box: CGRect
    }

    struct OCRWordLine {
        let text: String
        let box: CGRect
        let words: [OCRWordBox]   // بترتيب القراءة المنطقي
    }

    /// OCR مع صندوق لكل كلمة: candidate.boundingBox(for: range) لكل كلمة،
    /// وعند فشله تقسيم صندوق السطر تناسبياً بأطوال الكلمات وباتجاه القراءة.
    nonisolated static func recogniseWords(in cgImage: CGImage) async -> [OCRWordLine] {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        var languages: [String] = []
        for wanted in ["ar-SA", "en-US"] {
            if let match = supported.first(where: { $0.lowercased() == wanted.lowercased() })
                ?? supported.first(where: { $0.lowercased().hasPrefix(String(wanted.prefix(2))) }) {
                if !languages.contains(match) { languages.append(match) }
            }
        }
        if languages.isEmpty { languages = ["en-US"] }
        return await withCheckedContinuation { continuation in
            let box = WordOCRResumeBox()
            let request = VNRecognizeTextRequest { request, _ in
                guard box.claim() else { return }
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let lines: [OCRWordLine] = observations.compactMap { observation in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    let text = candidate.string.trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { return nil }
                    return wordLine(candidate: candidate, lineBox: observation.boundingBox)
                }.sorted { $0.box.midY > $1.box.midY }
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = languages
            request.minimumTextHeight = 0
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            let safeHandler = UncheckedSendable(value: handler)
            let safeRequest = UncheckedSendable(value: request)
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try safeHandler.value.perform([safeRequest.value])
                } catch {
                    if box.claim() { continuation.resume(returning: []) }
                }
            }
        }
    }

    private final class WordOCRResumeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            return true
        }
    }

    /// كلمات سطر واحد: نطاقات الكلمات في نص المرشّح، صندوق Vision لكل نطاق،
    /// واحتياطي تناسبي RTL-aware عند غياب صندوق كلمة.
    nonisolated private static func wordLine(candidate: VNRecognizedText,
                                             lineBox: CGRect) -> OCRWordLine {
        let full = candidate.string
        var ranges: [(String, Range<String.Index>)] = []
        full.enumerateSubstrings(in: full.startIndex..<full.endIndex,
                                 options: [.byWords, .localized]) { substring, range, _, _ in
            if let substring, !substring.isEmpty { ranges.append((substring, range)) }
        }
        if ranges.isEmpty {
            var searchFrom = full.startIndex
            for part in full.split(separator: " ") {
                let word = String(part)
                if let range = full.range(of: word, range: searchFrom..<full.endIndex) {
                    ranges.append((word, range))
                    searchFrom = range.upperBound
                }
            }
        }
        // byWords يحذف الترقيم: نلصقه بالكلمة السابقة حتى تحسب
        // وقفة نطقه (فاصلة/نقطة) في مدة وقوف المؤشر عليها.
        let trailingPunctuation: Set<Character> = [".", ",", "،", "؟", "?", "!", ";", "؛", ":"]
        ranges = ranges.map { entry in
            var end = entry.1.upperBound
            while end < full.endIndex, trailingPunctuation.contains(full[end]) {
                end = full.index(after: end)
            }
            if end == entry.1.upperBound { return entry }
            let range = entry.1.lowerBound..<end
            return (String(full[range]), range)
        }
        let rtl = full.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        let fallback = proportionalBoxes(words: ranges.map(\.0), lineBox: lineBox, rtl: rtl)
        var words: [OCRWordBox] = []
        for (i, entry) in ranges.enumerated() {
            var wordBox = fallback[i]
            if let observed = try? candidate.boundingBox(for: entry.1) {
                let rect = observed.boundingBox
                if rect.width > 0.001, rect.height > 0.001 { wordBox = rect }
            }
            words.append(OCRWordBox(text: entry.0, box: wordBox))
        }
        return OCRWordLine(text: full.trimmingCharacters(in: .whitespaces),
                           box: lineBox, words: words)
    }

    /// تقسيم صندوق السطر على الكلمات بأوزان أطوالها (+فراغ)، أول كلمة عربية
    /// عند أقصى اليمين ثم تتجه يساراً، وأول كلمة لاتينية عند أقصى اليسار.
    nonisolated private static func proportionalBoxes(words: [String], lineBox: CGRect,
                                                      rtl: Bool) -> [CGRect] {
        let weights = words.map { Double(max($0.unicodeScalars.count, 1)) + 0.7 }
        let total = max(weights.reduce(0, +), 0.001)
        var boxes: [CGRect] = []
        var cursor = rtl ? lineBox.maxX : lineBox.minX
        for weight in weights {
            let width = lineBox.width * CGFloat(weight / total)
            let x = rtl ? cursor - width : cursor
            boxes.append(CGRect(x: x, y: lineBox.minY,
                                width: max(width * 0.92, 0.002), height: lineBox.height))
            cursor += rtl ? -width : width
        }
        return boxes
    }

    // MARK: - Dwell (مدة الوقوف على كل كلمة بحسب نطقها)

    /// مدة طبيعية لنطق كلمة: أساس + لكل حرف (التشكيل يُحسب نصف حرف لأنه
    /// يطيل النطق قليلاً لا كحرف كامل).
    static func naturalWordDwell(_ word: String) -> Double {
        var chars = 0.0
        var pause = 0.0
        for scalar in word.unicodeScalars {
            let v = scalar.value
            let isDiacritic = (0x064B...0x0652).contains(v) || v == 0x0670
            // رقم أو رمز هندسي يُنطق كلمة كاملة (600، σ، ٪) لا حرفاً.
            let isDigit = (0x30...0x39).contains(v) || (0x660...0x669).contains(v)
            let isSymbol = v == 0x3C3 || v == 0x3C4 || v == 0x25 || v == 0xB0
            if isDiacritic {
                chars += 0.5
            } else if isDigit || isSymbol {
                chars += 2.2
            } else {
                chars += 1
            }
            // وقفة النطق بعد الترقيم جزء من زمن الكلمة، وإلا سبق
            // المؤشرُ الصوتَ عند كل فاصلة ونقطة.
            if v == 0x2E || v == 0x61F || v == 0x3F || v == 0x21 {
                pause = max(pause, 0.32)
            } else if v == 0x60C || v == 0x2C || v == 0x61B || v == 0x3A {
                pause = max(pause, 0.16)
            }
        }
        return 0.35 + max(chars, 1) * 0.045 + pause
    }

    /// يوزّع مدة كلية (seconds أو زمن كلام الشرح) على الكلمات تناسبياً مع
    /// مددها الطبيعية، أو يبقي الطبيعية مقسومة على pace.
    static func wordDwells(words: [String], totalSeconds: Double?, pace: Double?) -> [Double] {
        let natural = words.map(naturalWordDwell)
        let naturalTotal = max(natural.reduce(0, +), 0.001)
        if let totalSeconds, totalSeconds > 0 {
            let total = min(max(totalSeconds, 0.8), 180)
            // حد أدنى لكل كلمة ثم إعادة تطبيع: المجموع يساوي زمن
            // الكلام تماماً، فلا يتجاوزه المؤشر في سطر طويل قصير المدة
            // (كان حد 0.12 وحده يضيف ثوانٍ فوق الكلام).
            let floor = min(0.10, total / Double(max(words.count, 1)) * 0.5)
            let raised = natural.map { max($0 / naturalTotal * total, floor) }
            let raisedTotal = max(raised.reduce(0, +), 0.001)
            return raised.map { $0 / raisedTotal * total }
        }
        let divisor = min(max(pace ?? 1, 0.2), 2)
        return natural.map { min(max($0 / divisor, 0.22), 2.5) }
    }

    /// زمن نطق شرح منطوق (نفس معادلة point_sequence): كلمات/2.2 على pace.
    static func spokenSeconds(text: String, pace: Double) -> Double {
        let words = max(text.split(whereSeparator: { $0.isWhitespace }).count, 1)
        return max(2.5, Double(words) / 2.2) / min(max(pace, 0.2), 2)
    }

    // MARK: - Line finding

    /// يجد سطر كلمات في الصفحة الحالية بـ text أو line_index (0-based بترتيب
    /// القراءة من أعلى الصفحة، كما في ocr_current_page).
    static func matchedWordLine(session: EditorSession, args: [String: Any])
        async throws -> (doc: BoardDocument, index: Int, line: OCRWordLine, pageSize: BoardPageSize) {
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        guard let image = session.renderPageImage(documentID: doc.id, pageIndex: index, scale: 3),
              let cgImage = image.cgImage else {
            throw MCPToolError(message: "تعذّر رسم الصفحة.")
        }
        let lines = await recogniseWords(in: cgImage).filter { !$0.words.isEmpty }
        guard !lines.isEmpty else {
            throw MCPToolError(message: "لا نص مقروءاً في صفحة \(index + 1).")
        }
        if let lineIndex = intArg(args, "line_index") {
            guard lines.indices.contains(lineIndex) else {
                throw MCPToolError(message: "line_index \(lineIndex) خارج النطاق: الصفحة فيها \(lines.count) سطراً (0..\(lines.count - 1)).")
            }
            return (doc, index, lines[lineIndex], page.pageSize)
        }
        guard let query = stringArg(args, "text")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
            throw MCPToolError(message: "الوسيط text أو line_index مطلوب.")
        }
        let normalizedQuery = normalizeForMatch(query)
        var matched = lines.filter { normalizeForMatch($0.text).contains(normalizedQuery) }
        if matched.isEmpty {
            let queryWords = Set(normalizedQuery.split(separator: " ").map(String.init))
            let scored: [(OCRWordLine, Double)] = lines.map { line in
                let lineWords = Set(normalizeForMatch(line.text).split(separator: " ").map(String.init))
                let overlap = queryWords.intersection(lineWords).count
                return (line, queryWords.isEmpty ? 0 : Double(overlap) / Double(queryWords.count))
            }.filter { $0.1 >= 0.5 }
            if let best = scored.map(\.1).max() {
                matched = scored.filter { $0.1 == best }.map(\.0)
            }
        }
        guard let line = matched.first else {
            let available = lines.prefix(40).enumerated()
                .map { "[\($0.offset)] \($0.element.text)" }.joined(separator: "\n")
            throw MCPToolError(message: "لم أجد «\(query)» في صفحة \(index + 1). سطور OCR:\n" + available)
        }
        return (doc, index, line, page.pageSize)
    }

    /// يحوّل سطر كلمات OCR إلى عناصر مؤشر بإحداثيات الصفحة مع مدد الوقوف.
    static func wordItems(line: OCRWordLine, pageSize: BoardPageSize,
                          totalSeconds: Double?, pace: Double?) -> [WordPointerItem] {
        let dwells = wordDwells(words: line.words.map(\.text),
                                totalSeconds: totalSeconds, pace: pace)
        return line.words.enumerated().map { i, word in
            let box = word.box
            let rect = CGRect(x: box.minX * pageSize.width - 3,
                              y: (1 - box.maxY) * pageSize.height - 3,
                              width: box.width * pageSize.width + 6,
                              height: box.height * pageSize.height + 6)
            return WordPointerItem(text: word.text, rect: rect, dwell: dwells[i])
        }
    }

    // MARK: - Tools

    static func wordTool(name: String, args: [String: Any],
                         session: EditorSession) async throws -> String? {
        guard wordToolNames.contains(name) else { return nil }
        let found = try await matchedWordLine(session: session, args: args)
        let speech = stringArg(args, "speech")
        let pace = doubleArg(args, "pace")
        // الأولوية: seconds صريحة، ثم زمن نطق speech، ثم المدد الطبيعية/pace.
        var total = doubleArg(args, "seconds")
        if total == nil, let speech, !speech.isEmpty {
            total = spokenSeconds(text: speech, pace: pace ?? 0.55)
        }
        let items = wordItems(line: found.line, pageSize: found.pageSize,
                              totalSeconds: total, pace: pace)
        var label = stringArg(args, "label")
        if label == nil, name == "explain_line", let speech, speech.count <= 60 {
            label = speech
        }
        let delay = max(doubleArg(args, "start_delay_ms") ?? 400, 0) / 1000
        WordPointerState.shared.play(
            segments: [.words(items: items, label: label, rtl: isArabicText(found.line.text))],
            documentID: found.doc.id, pageIndex: found.index, startDelay: delay,
            pageSize: found.pageSize)
        let totalSeconds = items.reduce(0) { $0 + $1.dwell }
        return "المؤشر يمشي كلمة-كلمة على: «\(found.line.text)» في صفحة \(found.index + 1) "
            + "(\(items.count) كلمة، ~\(String(format: "%.1f", totalSeconds)) ثانية، "
            + "وقوف كل كلمة بحسب طول نطقها"
            + (total != nil ? " وموزّع على مدة الكلام كاملة" : "") + ")."
    }

    /// point_sequence مع words:true في أي خطوة: تلك الخطوة كلمة-كلمة،
    /// وبقية الخطوات بالمؤشر العادي، كلها متتابعة بلا سبق للصوت.
    static func wordPointSequence(session: EditorSession, args: [String: Any]) async throws -> String {
        let rawInput = (args["steps"] as? [Any]) ?? (args["segments"] as? [Any]) ?? []
        guard !rawInput.isEmpty else {
            throw MCPToolError(message: "الوسيط steps مطلوب: مصفوفة {text, words?, label?, speech?, seconds?}.")
        }
        let pace = doubleArg(args, "pace") ?? 0.55
        let startDelay = max(doubleArg(args, "start_delay_ms") ?? 600, 0) / 1000
        var segments: [WordPointerSegment] = []
        var summaries: [String] = []
        var failures: [String] = []
        var docID: UUID?
        var pageIndex = 0
        var seqPageSize: BoardPageSize?
        for raw in rawInput.prefix(30) {
            guard let stepArgs = raw as? [String: Any] else { continue }
            do {
                var findArgs = stepArgs
                if findArgs["text"] == nil, let pt = stringArg(stepArgs, "point_text") {
                    findArgs["text"] = pt
                }
                let spoken = stringArg(stepArgs, "speech") ?? stringArg(stepArgs, "label")
                if boolArg(stepArgs, "words") == true {
                    let found = try await matchedWordLine(session: session, args: findArgs)
                    var total = doubleArg(stepArgs, "seconds")
                    if total == nil, let spoken, !spoken.isEmpty {
                        total = spokenSeconds(text: spoken, pace: pace)
                    }
                    let items = wordItems(line: found.line, pageSize: found.pageSize,
                                          totalSeconds: total,
                                          pace: doubleArg(stepArgs, "pace"))
                    segments.append(.words(items: items,
                                           label: stringArg(stepArgs, "label"),
                                           rtl: isArabicText(found.line.text)))
                    summaries.append("«\(found.line.text)» (\(items.count) كلمة)")
                    docID = found.doc.id
                    pageIndex = found.index
                    seqPageSize = found.pageSize
                } else {
                    let found = try await matchedTextRects(session: session, args: findArgs)
                    let seconds = min(max(doubleArg(stepArgs, "seconds")
                        ?? spokenSeconds(text: spoken ?? found.matchedText, pace: pace), 2.5), 120)
                    segments.append(.line(rects: found.rects,
                                          label: stringArg(stepArgs, "label"),
                                          seconds: seconds,
                                          rtl: isArabicText(found.matchedText)))
                    summaries.append("«\(found.matchedText)»")
                    docID = found.doc.id
                    pageIndex = found.index
                    seqPageSize = found.doc.pages[found.index].pageSize
                }
            } catch let error as MCPToolError {
                failures.append(error.message.components(separatedBy: "\n").first ?? error.message)
            }
        }
        guard !segments.isEmpty, let docID else {
            throw MCPToolError(message: "لم تنجح أي خطوة. " + failures.joined(separator: " | "))
        }
        WordPointerState.shared.play(segments: segments, documentID: docID,
                                     pageIndex: pageIndex, startDelay: startDelay,
                                     pageSize: seqPageSize)
        let total = segments.reduce(0) { $0 + $1.seconds }
        var out = "بدأ تتابع الشرح كلمة-كلمة: \(segments.count) خطوة، المدة الكلية ~\(Int(total.rounded())) ثانية. الخطوات: "
            + summaries.joined(separator: " ← ")
        if !failures.isEmpty { out += "\nخطوات لم تُوجد: " + failures.joined(separator: " | ") }
        return out
    }

    /// هل أي خطوة في point_sequence تطلب وضع الكلمات؟
    static func sequenceWantsWords(args: [String: Any]) -> Bool {
        let rawInput = (args["steps"] as? [Any]) ?? (args["segments"] as? [Any]) ?? []
        return rawInput.contains { raw in
            guard let step = raw as? [String: Any] else { return false }
            return boolArg(step, "words") == true
        }
    }
}
