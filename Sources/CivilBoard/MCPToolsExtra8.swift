import SwiftUI
import UIKit
import CoreText

/// الكتابة الحية أمام عمر: قلم يتحرك فعلاً والحروف تتشكّل بالحبر
/// حرفاً حرفاً (مسارات الحروف الحقيقية من CoreText تُملأ تدريجياً
/// باتجاه الكتابة)، والنص المطبوع يمشي بإيقاع النطق مع مؤشر كتابة.
/// لا يظهر أي نص جاهز دفعة واحدة بعد الآن في أدوات كتابة Muse.
enum LiveWriteMode {
    case pen
    case typed
}

struct LiveGlyph {
    let path: Path
    let bbox: CGRect
    let rtl: Bool
    let isSpace: Bool
    let penStart: CGPoint
    let penEnd: CGPoint
    var start: Double = 0
    var duration: Double = 0.15
}

@MainActor
final class LiveWriteState: ObservableObject {
    static let shared = LiveWriteState()
    @Published private(set) var glyphs: [LiveGlyph] = []
    @Published private(set) var documentID: UUID?
    @Published private(set) var pageIndex: Int = -1
    @Published private(set) var startedAt = Date()
    @Published private(set) var totalDuration: Double = 0
    @Published private(set) var mode: LiveWriteMode = .pen
    @Published private(set) var colorHex: String = "#1A3FA0"
    @Published private(set) var fontSize: CGFloat = 15
    private var sessionID = UUID()
    private init() {}

    var isWriting: Bool { !glyphs.isEmpty }

    func begin(glyphs: [LiveGlyph], documentID: UUID, pageIndex: Int,
               mode: LiveWriteMode, colorHex: String, fontSize: CGFloat,
               totalDuration: Double) {
        sessionID = UUID()
        self.glyphs = glyphs
        self.documentID = documentID
        self.pageIndex = pageIndex
        self.mode = mode
        self.colorHex = colorHex
        self.fontSize = fontSize
        self.totalDuration = totalDuration
        startedAt = Date()
    }

    /// رفع القلم: تبقى الحروف لحظة ثم تختفي الطبقة لأن النص الحقيقي ظهر تحتها.
    func endSoon() {
        let id = sessionID
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            if self.sessionID == id { self.clear() }
        }
    }

    func clear() {
        sessionID = UUID()
        glyphs = []
        documentID = nil
        pageIndex = -1
    }
}

// MARK: - نافذة Muse الذكية: تبتعد عن موضع الشرح وتعود وحدها

@MainActor
private enum WindowAutoState {
    static var token = UUID()
    static var returnFrame: (x: Double, y: Double, w: Double, h: Double)?
    static var movedFrame: (x: Double, y: Double, w: Double, h: Double)?
}

extension ClaudeWindowState {
    /// هل تبتعد النافذة تلقائياً عن موضع الكتابة/الإشارة؟ (افتراضياً نعم)
    var autoAvoidEnabled: Bool {
        get {
            let d = UserDefaults.standard
            return d.object(forKey: "CivilBoard.Claude.AutoAvoid") as? Bool ?? true
        }
        set { UserDefaults.standard.set(newValue, forKey: "CivilBoard.Claude.AutoAvoid") }
    }

    /// عمر يتفرج فقط: إن غطّت النافذة شريط السطر المشروح (السطر يمتد
    /// بعرض الصفحة كله، لا نقطة وسطه فقط) تنزلق لأقرب ركن لا يغطيه،
    /// ثم تعود لمكانها بعد انتهاء الشرح إن لم يحرّكها عمر بيده.
    /// كل شرح جديد يمدّد مهلة العودة حتى لا ترجع النافذة وسط الكلام.
    func avoidFocus(fractionX fx: Double, fractionY fy: Double, seconds: Double) {
        guard autoAvoidEnabled, isVisible else { return }
        let bandTop = fy - 0.09
        let bandBottom = fy + 0.09
        let coversBand = y < bandBottom && y + h > bandTop
        if !coversBand {
            // لا تغطية الآن، لكن إن كنا في وضع الابتعاد نمدّد العودة
            // حتى نهاية هذا الشرح بدل الرجوع في منتصفه.
            if WindowAutoState.returnFrame != nil {
                let token = UUID()
                WindowAutoState.token = token
                scheduleWindowReturn(token: token, seconds: seconds)
            }
            return
        }
        let token = UUID()
        WindowAutoState.token = token
        if WindowAutoState.returnFrame == nil {
            WindowAutoState.returnFrame = (x, y, w, h)
        }
        // المصغّرة تبقى بحجمها؛ الكبيرة تُصغّر قليلاً لتفسح الصفحة.
        let newW = minimized ? w : min(w, 0.62)
        var newH = minimized ? h : min(h, 0.44)
        // سطر في المنتصف: نصغّر الارتفاع ليدخل كاملاً في الشريط الحر
        // فوق السطر أو تحته بدل تغطية جزء منه من أي ركن.
        if !minimized {
            let freeStrip = max(bandTop - 0.03, 1 - bandBottom - 0.03)
            if newH > freeStrip, freeStrip >= 0.28 { newH = freeStrip }
        }
        // الأركان الأربعة مرشحة؛ نختار الأقرب لموضعها الحالي بشرط
        // ألا يغطي شريط السطر، فإن غطّته كلها اخترنا الأقل تغطية.
        let corners: [(Double, Double)] = [
            (0.01, 0.015), (max(0.01, 0.99 - newW), 0.015),
            (0.01, max(0.012, 1 - newH - 0.015)),
            (max(0.01, 0.99 - newW), max(0.012, 1 - newH - 0.015))
        ]
        var best = corners[0]
        var bestScore = Double.greatestFiniteMagnitude
        for corner in corners {
            let overlap = max(0, min(corner.1 + newH, bandBottom)
                - max(corner.1, bandTop))
            let travel = abs(corner.0 - x) + abs(corner.1 - y)
            // تغطية السطر عقوبة ثقيلة، ثم أقصر سفر حتى لا تقفز بعيداً.
            let score = overlap * 20 + travel
            if score < bestScore { bestScore = score; best = corner }
        }
        // نسجّل الإطار بعد التقييد الفعلي (حد أدنى 300x320pt) حتى
        // ينجح فحص «ما زالت حيث وضعناها» على الشاشات الصغيرة أيضاً.
        let size = screenSize.width > 1 ? screenSize : UIScreen.main.bounds.size
        let placed = Self.clampedValues(x: best.0, y: best.1, w: newW, h: newH,
                                        width: size.width, height: size.height)
        WindowAutoState.movedFrame = placed
        apply(x: placed.x, y: placed.y, w: placed.w, h: placed.h, animated: true)
        scheduleWindowReturn(token: token, seconds: seconds)
    }

    private func scheduleWindowReturn(token: UUID, seconds: Double) {
        let wait = max(seconds, 1) + 1.4
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(wait))
            guard WindowAutoState.token == token,
                  let back = WindowAutoState.returnFrame,
                  let moved = WindowAutoState.movedFrame else { return }
            WindowAutoState.returnFrame = nil
            WindowAutoState.movedFrame = nil
            // إن حرّكها عمر بيده لا نزاحمه؛ نعود فقط إن بقيت حيث وضعناها.
            let stillThere = abs(self.x - moved.x) < 0.03
                && abs(self.y - moved.y) < 0.03
                && abs(self.w - moved.w) < 0.03
                && abs(self.h - moved.h) < 0.03
            if stillThere, self.isVisible {
                self.apply(x: back.x, y: back.y, w: back.w, h: back.h, animated: true)
            }
        }
    }
}

// MARK: - محرك الكتابة الحية

extension MCPTools {

    static let extraToolNames8: [String] = ["live_write", "set_window_auto"] + studyToolNames + focusToolNames + mapToolNames + planToolNames + recallToolNames + hubToolNames + civilToolNames + curriculumToolNames + glossaryToolNames + academicToolNames

    /// يبني حروف النص بمساراتها الحقيقية في إحداثيات الصفحة،
    /// بترتيب الكتابة الفعلي (العربية من اليمين) وبنفس خط الصندوق ومحاذاته.
    static func buildLiveGlyphs(text: String, box: BoardText,
                                lineSpacing: CGFloat) -> [LiveGlyph] {
        let color = UIColor.black
        let attributed = TextFlow.attributed(text, font: box.font,
                                             spacing: lineSpacing,
                                             color: color, arabic: box.isArabic)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let frameHeight: CGFloat = 4000
        let pathRect = CGRect(x: 0, y: 0, width: max(box.rect.width, 40),
                              height: frameHeight)
        let framePath = CGPath(rect: pathRect, transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter, CFRange(location: 0, length: 0), framePath, nil)
        let drawRect = box.rect.offsetBy(
            dx: 0, dy: TextFlow.baselineShift(font: box.font, spacing: lineSpacing))
        let cfLines = CTFrameGetLines(frame)
        let lineCount = CFArrayGetCount(cfLines)
        guard lineCount > 0 else { return [] }
        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lineCount), &origins)
        var glyphs: [LiveGlyph] = []
        for lineIndex in 0..<lineCount {
            let line = unsafeBitCast(CFArrayGetValueAtIndex(cfLines, lineIndex),
                                     to: CTLine.self)
            let origin = origins[lineIndex]
            let baselineY = drawRect.minY + (frameHeight - origin.y)
            let cfRuns = CTLineGetGlyphRuns(line)
            let runCount = CFArrayGetCount(cfRuns)
            for runIndex in 0..<runCount {
                let run = unsafeBitCast(CFArrayGetValueAtIndex(cfRuns, runIndex),
                                        to: CTRun.self)
                appendRunGlyphs(run: run, origin: origin, baselineY: baselineY,
                                drawRect: drawRect, box: box, into: &glyphs)
            }
        }
        return glyphs
    }

    private static func appendRunGlyphs(run: CTRun, origin: CGPoint,
                                        baselineY: CGFloat, drawRect: CGRect,
                                        box: BoardText, into glyphs: inout [LiveGlyph]) {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { return }
        var runGlyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        let full = CFRange(location: 0, length: count)
        CTRunGetGlyphs(run, full, &runGlyphs)
        CTRunGetPositions(run, full, &positions)
        CTRunGetAdvances(run, full, &advances)
        let attrs = CTRunGetAttributes(run) as NSDictionary
        let runFont: CTFont
        if let value = attrs[kCTFontAttributeName as String],
           CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() {
            runFont = value as! CTFont
        } else {
            runFont = CTFontCreateWithName(box.font.fontName as CFString,
                                           box.font.pointSize, nil)
        }
        let rtl = CTRunGetStatus(run).contains(.rightToLeft)
        let order: [Int] = rtl ? Array((0..<count).reversed()) : Array(0..<count)
        let midY = baselineY - box.fontSize * 0.35
        for i in order {
            let baseX = drawRect.minX + origin.x + positions[i].x
            let advance = max(advances[i].width, 2)
            var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                              tx: baseX, ty: baselineY)
            let cgPath = CTFontCreatePathForGlyph(runFont, runGlyphs[i], nil)
            let moved = cgPath?.copy(using: &transform)
            let isSpace = moved == nil || moved!.isEmpty
            let bbox: CGRect
            if let moved, !moved.isEmpty {
                bbox = moved.boundingBoxOfPath
            } else {
                bbox = CGRect(x: baseX, y: midY - box.fontSize * 0.3,
                              width: advance, height: box.fontSize * 0.6)
            }
            let startX = rtl ? bbox.maxX : bbox.minX
            let endX = rtl ? baseX : baseX + advance
            glyphs.append(LiveGlyph(
                path: moved.map { Path($0) } ?? Path(),
                bbox: bbox, rtl: rtl, isSpace: isSpace,
                penStart: CGPoint(x: startX, y: bbox.midY),
                penEnd: CGPoint(x: endX, y: midY)))
        }
    }

    /// توقيت طبيعي: القلم يمشي بسرعة يد حقيقية، والمطبوع بإيقاع النطق
    /// (وقفة عند المسافة وعند علامات الترقيم). seconds يفرض المدة الكلية.
    static func timeLiveGlyphs(_ glyphs: inout [LiveGlyph], mode: LiveWriteMode,
                               seconds: Double?, pace: Double) -> Double {
        let speed = max(pace, 0.2)
        var total = 0.0
        for i in glyphs.indices {
            let g = glyphs[i]
            let duration: Double
            if g.isSpace {
                duration = (mode == .pen ? 0.07 : 0.16) / speed
            } else if mode == .pen {
                let travel = Double(g.bbox.width * 2.4 + g.bbox.height * 1.5)
                duration = min(max(travel, 16), 110) / 250 / speed
            } else {
                duration = 0.085 / speed
            }
            // إيقاع يد بشرية: تفاوت خفيف حتمي بين الحروف، ورفعة أطول
            // بين الكلمات منها داخل الكلمة، فلا تبدو الكتابة آلية.
            let human = mode == .pen && !g.isSpace
                ? 1 + 0.08 * sin(Double(i) * 2.39) : 1
            glyphs[i].duration = duration * human
            glyphs[i].start = total
            let lift = mode == .pen ? (g.isSpace ? 0.055 : 0.022) / speed : 0
            total += glyphs[i].duration + lift
        }
        let target: Double?
        if let seconds, seconds > 0.3 {
            target = seconds
        } else if total > 26 {
            target = 26
        } else {
            target = nil
        }
        if let target, total > 0 {
            let scale = target / total
            for i in glyphs.indices {
                glyphs[i].start *= scale
                glyphs[i].duration *= scale
            }
            total = target
        }
        return total
    }

    /// يكتب صندوقاً أُضيف فارغاً أمام عمر حرفاً حرفاً ثم يثبّت النص الحقيقي.
    /// النافذة تبتعد عن موضع الكتابة وحدها وتعود بعدها.
    static func liveWriteBox(session: EditorSession, documentID: UUID,
                             pageIndex: Int, box: BoardText, fullText: String,
                             mode: LiveWriteMode, seconds: Double?,
                             pace: Double, lineSpacing: CGFloat,
                             pageSize: BoardPageSize) async {
        var glyphs = buildLiveGlyphs(text: fullText, box: box,
                                     lineSpacing: lineSpacing)
        let colorHex = box.styleRuns.compactMap(\.colorHex).first
            ?? (mode == .pen ? "#1A3FA0" : "#111111")
        if glyphs.isEmpty {
            await prefixReveal(session: session, documentID: documentID,
                               pageIndex: pageIndex, boxID: box.id,
                               fullText: fullText, seconds: seconds)
            return
        }
        let total = timeLiveGlyphs(&glyphs, mode: mode,
                                   seconds: seconds, pace: pace)
        ClaudeWindowState.shared.avoidFocus(
            fractionX: Double(box.rect.midX / max(pageSize.width, 1)),
            fractionY: Double(box.rect.midY / max(pageSize.height, 1)),
            seconds: total)
        LiveWriteState.shared.begin(
            glyphs: glyphs, documentID: documentID, pageIndex: pageIndex,
            mode: mode, colorHex: colorHex, fontSize: box.fontSize,
            totalDuration: total)
        try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(total + 0.3))
        setBoxText(session: session, documentID: documentID,
                   pageIndex: pageIndex, boxID: box.id, text: fullText)
        session.save()
        LiveWriteState.shared.endSoon()
    }

    static func setBoxText(session: EditorSession, documentID: UUID,
                           pageIndex: Int, boxID: UUID, text: String) {
        guard let di = session.documents.firstIndex(where: { $0.id == documentID }),
              session.documents[di].pages.indices.contains(pageIndex),
              let bi = session.documents[di].pages[pageIndex].extras.texts
                  .firstIndex(where: { $0.id == boxID }) else { return }
        session.documents[di].pages[pageIndex].extras.texts[bi].text = text
        // استبدال كامل للنص: أنماط فقرات النص القديم لا تنطبق عليه.
        session.documents[di].pages[pageIndex].extras.texts[bi].paragraphStyles = []
    }

    /// احتياط إن تعذّر بناء مسارات الحروف: إظهار تدريجي بإيقاع النطق.
    private static func prefixReveal(session: EditorSession, documentID: UUID,
                                     pageIndex: Int, boxID: UUID,
                                     fullText: String, seconds: Double?) async {
        let chars = Array(fullText)
        guard chars.count > 1 else {
            setBoxText(session: session, documentID: documentID,
                       pageIndex: pageIndex, boxID: boxID, text: fullText)
            session.save()
            return
        }
        let total = seconds ?? min(max(Double(chars.count) * 0.085, 0.8), 26)
        let steps = min(chars.count, 160)
        let started = Date()
        for step in 1...steps {
            let count = max(1, chars.count * step / steps)
            setBoxText(session: session, documentID: documentID,
                       pageIndex: pageIndex, boxID: boxID,
                       text: String(chars.prefix(count)))
            let deadline = started.addingTimeInterval(total * Double(step) / Double(steps))
            let wait = deadline.timeIntervalSinceNow
            if wait > 0 {
                try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(wait))
            }
        }
        setBoxText(session: session, documentID: documentID,
                   pageIndex: pageIndex, boxID: boxID, text: fullText)
        session.save()
    }

    // MARK: - أدوات جديدة

    static func extraTool8(name: String, args: [String: Any],
                           session: EditorSession) async throws -> String? {
        guard extraToolNames8.contains(name) else { return nil }
        if let study = try studyTool(name: name, args: args) { return study }
        if let focus = try focusTool(name: name, args: args) { return focus }
        if let map = try mapTool(name: name, args: args) { return map }
        if let plan = try planTool(name: name, args: args) { return plan }
        if let recall = try recallTool(name: name, args: args, session: session) { return recall }
        if let hub = hubTool(name: name) { return hub }
        if let civil = civilTool(name: name, args: args) { return civil }
        if let curriculum = curriculumTool(name: name, args: args) { return curriculum }
        if let glossary = glossaryTool(name: name, args: args) { return glossary }
        if let academic = academicTool(name: name, args: args, session: session) { return academic }
        if name == "set_window_auto" {
            let enabled = boolArg(args, "enabled") ?? true
            ClaudeWindowState.shared.autoAvoidEnabled = enabled
            return enabled
                ? "نافذة Muse صارت ذكية: تبتعد وحدها عن موضع الكتابة والشرح وتعود لمكانها، وعمر يتفرج فقط."
                : "أُوقف ابتعاد النافذة التلقائي؛ تبقى حيث تضعها أو يضعها عمر."
        }
        // live_write: كتابة حية بقلم أو مطبوع في أي موضع
        guard let text = stringArg(args, "text"), !text.isEmpty else {
            throw MCPToolError(message: "الوسيط text مطلوب.")
        }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        let mode: LiveWriteMode = (stringArg(args, "mode") ?? "pen").lowercased() == "typed"
            ? .typed : .pen
        let fontSize = CGFloat(doubleArg(args, "fontSize")
            ?? Double(mode == .pen ? 15 : PageMetrics.fontSize))
        let writable = page.writableRect
        let spacing = rulingSpacing(page: page)
        let rawY: CGFloat
        if let lineIndex = intArg(args, "line_index") {
            rawY = writable.minY + CGFloat(max(lineIndex, 0)) * spacing
        } else if let yFrac = doubleArg(args, "y") {
            rawY = CGFloat(min(max(yFrac, 0), 1)) * page.pageSize.height
        } else {
            rawY = writable.minY
        }
        let y = snappedLineY(page: page, y: rawY)
        let x: CGFloat
        let width: CGFloat
        if let xFrac = doubleArg(args, "x") {
            x = CGFloat(min(max(xFrac, 0), 1)) * page.pageSize.width
            width = max(min(writable.maxX - x, writable.width), 80)
        } else {
            x = writable.minX
            width = writable.width
        }
        let lines = max(text.components(separatedBy: "\n").count, 1)
        let height = min(spacing * CGFloat(lines) + spacing,
                         max(writable.maxY - y, spacing))
        let arabic = isArabicText(text)
        var box = BoardText(text: "", rect: CGRect(x: x, y: y, width: width,
                                                   height: height),
                            languageCode: arabic ? "ar" : "en",
                            fontSize: fontSize)
        if mode == .pen {
            box.fontName = handwritingFontName(arabic: arabic, size: fontSize)
        }
        let colorHex = stringArg(args, "colorHex")
            ?? (mode == .pen ? "#1A3FA0" : nil)
        if let colorHex {
            box.styleRuns.append(TextStyleRun(
                location: 0, length: (text as NSString).length,
                colorHex: colorHex, fontName: box.fontName, fontSize: fontSize))
        }
        session.performPageEdit(documentID: doc.id, pageIndex: index,
                                actionName: mode == .pen ? "قلم حي Muse" : "كتابة حية Muse") { p in
            p.extras.texts.append(box)
        }
        session.save()
        if boolArg(args, "animate") ?? true {
            await liveWriteBox(session: session, documentID: doc.id,
                               pageIndex: index, box: box, fullText: text,
                               mode: mode, seconds: doubleArg(args, "seconds"),
                               pace: doubleArg(args, "pace") ?? 1,
                               lineSpacing: page.lineSpacing,
                               pageSize: page.pageSize)
        } else {
            setBoxText(session: session, documentID: doc.id, pageIndex: index,
                       boxID: box.id, text: text)
            session.save()
        }
        return "كُتب \(mode == .pen ? "بالقلم حياً حرفاً حرفاً" : "مطبوعاً بإيقاع النطق") "
            + "أمام عمر في صفحة \(index + 1)، والنافذة ابتعدت عن موضع الكتابة وعادت. قابل للتراجع بـ undo."
    }
}

// MARK: - طبقة عرض الكتابة الحية (داخل إحداثيات الصفحة)

struct LiveWriteOverlay: View {
    @ObservedObject private var state = LiveWriteState.shared
    let documentID: UUID
    let pageIndex: Int
    let pageSize: BoardPageSize

    private var isVisible: Bool {
        state.documentID == documentID && state.pageIndex == pageIndex
            && !state.glyphs.isEmpty
    }

    var body: some View {
        Group {
            if isVisible {
                TimelineView(.animation) { timeline in
                    content(elapsed: timeline.date.timeIntervalSince(state.startedAt))
                }
                .allowsHitTesting(false)
            }
        }
    }

    private var inkColor: Color {
        Color(uiColor: UIColor(hex: state.colorHex) ?? .systemBlue)
    }

    private func content(elapsed: Double) -> some View {
        ZStack {
            Canvas { context, _ in
                drawGlyphs(context: &context, elapsed: elapsed)
            }
            .frame(width: pageSize.width, height: pageSize.height)
            penOrCaret(elapsed: elapsed)
        }
        .frame(width: pageSize.width, height: pageSize.height)
    }

    private func drawGlyphs(context: inout GraphicsContext, elapsed: Double) {
        let color = inkColor
        for glyph in state.glyphs {
            if glyph.isSpace { continue }
            if elapsed >= glyph.start + glyph.duration {
                // حبر رطب يجف تدريجياً: شفافية وهالة تتلاشى بسلاسة
                // خلال 0.6 ثانية، بلا قفزة مفاجئة للون النهائي.
                let age = elapsed - glyph.start - glyph.duration
                if age < 0.6 {
                    let dry = age / 0.6
                    context.stroke(glyph.path,
                                   with: .color(color.opacity(0.16 * (1 - dry))),
                                   lineWidth: 2.2)
                    context.fill(glyph.path,
                                 with: .color(color.opacity(0.78 + 0.22 * dry)))
                } else {
                    context.fill(glyph.path, with: .color(color))
                }
            } else if elapsed > glyph.start {
                let fraction = CGFloat((elapsed - glyph.start)
                    / max(glyph.duration, 0.001))
                if state.mode == .pen {
                    // فيزياء يد حقيقية: تسارع ثم تباطؤ داخل الحرف
                    // (smoothstep)، والحبر يغمق ويثخن حيث يبطئ القلم
                    // عند الأطراف ويخف حيث يسرع في الوسط.
                    let eased = Self.inkProgress(fraction)
                    let velocity = Double(6 * fraction * (1 - fraction)) / 1.5
                    var clipped = context
                    let w = glyph.bbox.width * eased
                    let clipRect = glyph.rtl
                        ? CGRect(x: glyph.bbox.maxX - w, y: glyph.bbox.minY - 2,
                                 width: w, height: glyph.bbox.height + 4)
                        : CGRect(x: glyph.bbox.minX, y: glyph.bbox.minY - 2,
                                 width: w, height: glyph.bbox.height + 4)
                    clipped.clip(to: Path(clipRect))
                    clipped.fill(glyph.path, with: .color(color))
                    context.stroke(glyph.path.trimmedPath(from: 0, to: eased),
                                   with: .color(color.opacity(0.85 - 0.35 * velocity)),
                                   lineWidth: CGFloat(1.7 - 0.8 * velocity))
                } else {
                    context.fill(glyph.path,
                                 with: .color(color.opacity(Double(fraction))))
                }
            }
        }
    }

    /// موضع سن القلم الآن: على حافة الحبر داخل الحرف الحالي،
    /// وينزلق بين الحروف كيد حقيقية ترفع القلم قليلاً.
    /// تقدّم الحبر داخل الحرف: تسارع وتباطؤ كيد حقيقية.
    /// يستخدمه رسم الحبر وسن القلم معاً حتى يبقيا متزامنين تماماً.
    static func inkProgress(_ fraction: CGFloat) -> CGFloat {
        let f = min(max(fraction, 0), 1)
        return f * f * (3 - 2 * f)
    }

    private func penTip(elapsed: Double) -> (point: CGPoint, lift: CGFloat)? {
        let glyphs = state.glyphs
        guard let first = glyphs.first else { return nil }
        if elapsed <= 0 { return (first.penStart, 0) }
        for i in glyphs.indices {
            let g = glyphs[i]
            if elapsed < g.start {
                let prev = glyphs[i - 1]
                let gap = max(g.start - (prev.start + prev.duration), 0.001)
                let t = CGFloat(min(max((elapsed - prev.start - prev.duration) / gap, 0), 1))
                let eased = t * t * (3 - 2 * t)
                let lift = CGFloat(sin(Double(t) * .pi) * 5)
                let point = CGPoint(
                    x: prev.penEnd.x + (g.penStart.x - prev.penEnd.x) * eased,
                    y: prev.penEnd.y + (g.penStart.y - prev.penEnd.y) * eased
                        - lift)
                return (point, lift)
            }
            if elapsed <= g.start + g.duration {
                let fraction = CGFloat((elapsed - g.start) / max(g.duration, 0.001))
                if g.isSpace {
                    let lift = CGFloat(sin(Double(fraction) * .pi) * 4)
                    let point = CGPoint(
                        x: g.penStart.x + (g.penEnd.x - g.penStart.x) * fraction,
                        y: g.penEnd.y - lift)
                    return (point, lift)
                }
                // سن القلم على حافة الحبر نفسها (نفس التقدّم المُيسَّر)
                let eased = Self.inkProgress(fraction)
                let edgeX = g.rtl
                    ? g.bbox.maxX - g.bbox.width * eased
                    : g.bbox.minX + g.bbox.width * eased
                let bob = sin(Double(eased) * .pi * 2) * Double(g.bbox.height) * 0.12
                return (CGPoint(x: edgeX, y: g.bbox.midY + CGFloat(bob)), 0)
            }
        }
        guard let last = glyphs.last else { return nil }
        return (last.penEnd, 0)
    }

    @ViewBuilder
    private func penOrCaret(elapsed: Double) -> some View {
        if let pen = penTip(elapsed: elapsed) {
            let tip = pen.point
            if state.mode == .pen {
                // عند رفع القلم بين الحروف/الكلمات: نقطة التلامس
                // تصغر وتختفي، والظل ينفصل عن الورقة ويبهت.
                let contact = max(1 - pen.lift / 5, 0)
                ZStack {
                    Ellipse()
                        .fill(Color.black.opacity(0.16 * Double(contact) + 0.04))
                        .frame(width: 18 + pen.lift * 1.6, height: 5)
                        .blur(radius: 2.5)
                        .offset(y: 3 + pen.lift * 1.4)
                    Circle()
                        .fill(inkColor.opacity(0.25 * Double(contact)))
                        .frame(width: 16, height: 16)
                        .blur(radius: 4)
                    Circle()
                        .fill(inkColor.opacity(Double(contact)))
                        .frame(width: 4.5 * contact, height: 4.5 * contact)
                    Image(systemName: "pencil")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(colors: [.indigo, .blue, .cyan],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing))
                        .shadow(color: .black.opacity(0.3), radius: 3, x: 2, y: 3)
                        .rotationEffect(.degrees(8 - Double(pen.lift) * 1.2))
                        .offset(x: 15, y: -15 - pen.lift * 1.6)
                }
                .position(x: tip.x, y: tip.y)
            } else {
                let blink = (elapsed.truncatingRemainder(dividingBy: 1.0)) < 0.62
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(inkColor.opacity(blink ? 0.95 : 0.25))
                    .frame(width: 2.6, height: state.fontSize * 1.25)
                    .position(x: tip.x, y: tip.y)
            }
        }
    }
}
