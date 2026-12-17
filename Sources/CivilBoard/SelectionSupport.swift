// Selection support: region selection, handles and floating selection bar for the CivilBoard editor.
// CI retry after macOS runner acquisition failure.
import SwiftUI
import UIKit
import PencilKit

// MARK: - تحديد المنطقة الشامل (أشكال + تحديد مثل Pages)
// التحديد يشمل الأشكال والصور والفيديو والجداول وضربات الحبر ونص الجسم،
// ويُدار من الشريط السفلي وشريط التحديد العائم فقط دون أي زر علوي.
//
// هذا الملف امتدادات/مساعدات فقط: لا يغيّر أي نموذج محفوظ ولا أي توقيع
// قائم، فيبقى التوافق الرجعي وMCP كما هما. عمليات EditorSession هنا
// مبنية على واجهاته الداخلية المتاحة أصلاً (performPageEdit للتراجع
// الموحّد، recordPageEditSnapshot لخطوة تراجع واحدة بعد حركة حية،
// documents/scheduleSave للمعاينة الحية).
//
// قاعدة العضوية في التحديد (موحّدة لكل العمليات: نقل/تحجيم/لون/نسخ/
// حذف/قص): العنصر داخل التحديد إن وقع مركزه داخل المستطيل أو غطّى
// المستطيل نصف مساحته على الأقل — نفس قاعدة ضربات الحبر القائمة.
// الاستثناء: نص جسم الصفحة (الكيبورد/المحوَّل من خط اليد) يُحدَّد
// بالأسطر البصرية المتقاطعة مع المستطيل، لأن صندوقه يغطي الهامش كله.

/// لوحة ألوان موحّدة لشريط التحديد العائم ولقائمة لون الشكل.
enum SelectionPalette {
    static let colors: [(name: String, color: UIColor)] = [
        ("أسود", .black),
        ("أحمر", .systemRed),
        ("برتقالي", PagesTheme.uiAccent),
        ("أزرق", .systemBlue),
        ("أخضر", .systemGreen),
        ("بنفسجي", .systemPurple),
        ("وردي", .systemPink),
        ("بني", .systemBrown),
        ("رمادي", .systemGray),
        ("أبيض", .white)
    ]
}

/// زر لون دائري صغير بأسلوب Pages (حلقة زرقاء عند الاختيار).
/// يُرسم داخل إحداثيات الصفحة، لذلك تُقسم المقاسات على مقياس
/// العرض: المرئي نحو 24pt على الشاشة ومنطقة اللمس 44pt مخفية،
/// فلا يغطي شريط الإجراءات النص المحدد.
struct SelectionColorSwatch: View {
    let color: UIColor
    var selected: Bool = false
    var displayScale: CGFloat = 2
    let action: () -> Void

    var body: some View {
        let scale = max(displayScale, 0.25)
        Button(action: action) {
            Circle()
                .fill(Color(uiColor: color))
                .overlay(Circle().stroke(Color.primary.opacity(0.25),
                                         lineWidth: 1 / scale))
                .overlay {
                    if selected {
                        Circle().stroke(PagesTheme.selection,
                                        lineWidth: 2 / scale)
                            .padding(-2.5 / scale)
                    }
                }
                .frame(width: 24 / scale, height: 24 / scale)
                .frame(width: 44 / scale, height: 44 / scale)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// مقبض تحديد أنيق موحّد: دائرة بيضاء صغيرة (16pt مرئياً على
/// الشاشة) بحافة زرقاء رفيعة، داخل منطقة لمس 44pt غير مرئية.
/// displayScale هو نسبة عرض الصفحة على الشاشة إلى عرضها
/// بإحداثيات الصفحة؛ في الأوراق (نقاط شاشة مباشرة) يكون 1.
struct SelectionHandleView: View {
    var displayScale: CGFloat = 2
    var visibleDiameter: CGFloat = 16
    var hitDiameter: CGFloat = 44

    var body: some View {
        let scale = max(displayScale, 0.25)
        let visible = min(max(visibleDiameter, 12), 18) / scale
        let hit = max(hitDiameter, visibleDiameter) / scale
        Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(PagesTheme.selection,
                                     lineWidth: 1.5 / scale))
            .shadow(color: Color.black.opacity(0.18),
                    radius: 1.5 / scale, y: 0.5 / scale)
            .frame(width: visible, height: visible)
            .frame(width: hit, height: hit)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

/// حسابات كروم التحديد المشتركة (إطار رفيع + شريط إجراءات لا
/// يحجب المحتوى المحدد).
enum SelectionChromeLayout {
    /// مواضع المقابض الثمانية: زوايا ثم منتصفات أضلاع.
    static let handleFractions: [(CGFloat, CGFloat)] = [
        (0, 0), (0.5, 0), (1, 0), (1, 0.5),
        (1, 1), (0.5, 1), (0, 1), (0, 0.5)
    ]

    /// مركز شريط الإجراءات عمودياً: فوق التحديد إن اتسع المكان،
    /// وإلا تحته، ولا يُزاح فوق السطر المحدد إلا إذا كان التحديد
    /// يملأ الصفحة كلها تقريباً فلا مكان خالٍ أصلاً.
    static func actionBarCenterY(selection: CGRect,
                                 pageHeight: CGFloat,
                                 barHeight: CGFloat,
                                 gap: CGFloat = 10,
                                 margin: CGFloat = 4) -> CGFloat {
        let half = max(barHeight, 1) / 2
        let above = selection.minY - gap - half
        if above - half >= margin { return above }
        let below = selection.maxY + gap + half
        if below + half <= pageHeight - margin { return below }
        // لا مكان كاملاً في أي جهة: اختر الجهة الأوسع والزم حدود
        // الصفحة، فيبقى الشريط أبعد ما يمكن عن التحديد.
        let spaceAbove = selection.minY - margin
        let spaceBelow = pageHeight - margin - selection.maxY
        let preferred = spaceAbove >= spaceBelow ? above : below
        return min(max(preferred, half + margin),
                   max(pageHeight - half - margin, half + margin))
    }
}

/// حواف مستطيل التحديد المتحركة أثناء التحجيم؛ فارغة تعني نقل الكل.
enum RegionSelectionEdge: Hashable {
    case left, right, top, bottom
}

/// ملخص ما داخل مستطيل التحديد من كل الأنواع (لشريط الإجراءات).
struct RegionSelectionSummary: Equatable {
    var strokes = 0
    var textBoxes = 0
    var bodyLines = 0
    /// أسطر محددة جزئياً داخل صناديق نص عائمة (محوَّلة/كيبورد).
    var partialTextLines = 0
    /// أسطر نص مطبوع (OCR الخلفية المستوردة) داخل التحديد.
    /// لا تدخل total: المطبوع جزء من صورة الخلفية، يُترجم ويُنسخ
    /// ولا يُنقل ولا يُلوَّن.
    var printedLines = 0
    var hasTableText = false
    var images = 0
    var shapes = 0
    var tables = 0
    var videos = 0
    var highlights = 0
    var anchors = 0
    var singleImageID: UUID?

    var total: Int {
        strokes + textBoxes + bodyLines + partialTextLines + images
            + shapes + tables + videos + highlights + anchors
    }
    var isEmpty: Bool { total == 0 }
    /// ما يمكن تلوينه: حبر/نص/شكل/جدول/هايلايتر (لا صورة/فيديو/مرساة).
    var hasColorable: Bool {
        strokes + textBoxes + bodyLines + partialTextLines + shapes
            + tables + highlights > 0
    }
    /// نص قابل للترجمة داخل التحديد: مطبوع/محوَّل/كيبورد/جسم/جدول.
    var hasTranslatableText: Bool {
        textBoxes + bodyLines + partialTextLines + printedLines > 0
            || hasTableText
    }
}

/// محتوى التحديد ملتقطاً مرة واحدة من حالة الصفحة عند بدء العملية،
/// حتى لا تتغيّر العضوية أثناء الحركة الحية نفسها.
struct RegionSelectionContents {
    var strokeIndices: Set<Int> = []
    var textIDs: Set<UUID> = []
    var imageIDs: Set<UUID> = []
    var shapeIDs: Set<UUID> = []
    var tableIDs: Set<UUID> = []
    var videoIDs: Set<UUID> = []
    var highlightIDs: Set<UUID> = []
    var anchorIDs: Set<UUID> = []
    /// أسطر نص جسم الصفحة المحددة (مجالات حروف + صندوق مستخرج جاهز).
    var bodyTextID: UUID?
    var bodyLineRanges: [NSRange] = []
    var bodyExtractedBox: BoardText?
    /// أسطر محددة جزئياً داخل صناديق عائمة لم يغطِّ التحديد مركزها
    /// ولا نصفها (صندوق محوَّل/كيبورد متعدد الأسطر حُدّد سطر منه):
    /// مجالات الحروف لكل صندوق + صناديق مستخرجة جاهزة، فتعمل
    /// الترجمة واللون والنقل والحذف والنسخ على الجزء المحدد وحده
    /// كما تعمل على أسطر الجسم تماماً.
    var partialTextLineRanges: [UUID: [NSRange]] = [:]
    var partialExtractedBoxes: [BoardText] = []

    var isEmpty: Bool {
        strokeIndices.isEmpty && textIDs.isEmpty && imageIDs.isEmpty
            && shapeIDs.isEmpty && tableIDs.isEmpty && videoIDs.isEmpty
            && highlightIDs.isEmpty && anchorIDs.isEmpty
            && bodyLineRanges.isEmpty && partialTextLineRanges.isEmpty
    }
}

/// لقطة بدء سحب/تحجيم التحديد: كل تحديث حي يُحسب منها من جديد
/// (لا تراكم إزاحات)، وعند الإفلات تُسجَّل خطوة تراجع واحدة.
struct RegionSelectionBaseline {
    let documentID: UUID
    let pageIndex: Int
    let rect: CGRect
    let page: BoardPageData
    let contents: RegionSelectionContents
}

/// حافظة التحديد الشاملة (كل الأنواع). منفصلة عن
/// EditorSession.selectionClipboard القديمة المخصصة للحبر/MCP؛
/// النسخ من الواجهة يملأ الاثنتين معاً (الحبر في القديمة توافقاً).
private struct RegionSelectionClipboardPayload {
    var strokes: [PKStroke] = []
    var texts: [BoardText] = []
    var images: [BoardImage] = []
    var shapes: [BoardShapeObject] = []
    var tables: [BoardTableObject] = []
    var videos: [BoardVideo] = []
    var highlights: [Highlight] = []
    var anchors: [AudioAnchor] = []
    var sourceRect: CGRect = .zero
    var isEmpty: Bool {
        strokes.isEmpty && texts.isEmpty && images.isEmpty && shapes.isEmpty
            && tables.isEmpty && videos.isEmpty && highlights.isEmpty
            && anchors.isEmpty
    }
}

/// تُلمس من طرق EditorSession المعزولة على MainActor فقط.
private final class RegionSelectionClipboardStore {
    static let shared = RegionSelectionClipboardStore()
    var payload: RegionSelectionClipboardPayload?
    var pasteCount = 0
}

extension EditorSession {

    // MARK: التقاط المحتوى

    func regionSelectionSummary(rect: CGRect, documentID: UUID,
                                pageIndex: Int) -> RegionSelectionSummary {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else {
            return RegionSelectionSummary()
        }
        let page = doc.pages[pageIndex]
        let contents = Self.captureRegionContents(page: page, rect: rect)
        var summary = RegionSelectionSummary()
        summary.strokes = contents.strokeIndices.count
        summary.textBoxes = contents.textIDs.count
        summary.bodyLines = contents.bodyLineRanges.count
        summary.images = contents.imageIDs.count
        summary.shapes = contents.shapeIDs.count
        summary.tables = contents.tableIDs.count
        summary.videos = contents.videoIDs.count
        summary.highlights = contents.highlightIDs.count
        summary.anchors = contents.anchorIDs.count
        summary.partialTextLines = contents.partialTextLineRanges.values
            .reduce(0) { $0 + $1.count }
        summary.printedLines = Self.printedTextPieces(
            page: page, rect: rect).count
        summary.hasTableText = !Self.tableTextPieces(
            page: page, rect: rect).isEmpty
        summary.singleImageID = contents.imageIDs.count == 1
            ? contents.imageIDs.first : nil
        return summary
    }

    func regionSelectionBaseline(rect: CGRect, documentID: UUID,
                                 pageIndex: Int) -> RegionSelectionBaseline? {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return nil }
        let page = doc.pages[pageIndex]
        return RegionSelectionBaseline(
            documentID: documentID, pageIndex: pageIndex,
            rect: rect.standardized, page: page,
            contents: Self.captureRegionContents(page: page, rect: rect))
    }

    private static func isRegionSelected(itemRect: CGRect,
                                         by rect: CGRect) -> Bool {
        let item = itemRect.standardized
        guard item.intersects(rect) else { return false }
        if rect.contains(CGPoint(x: item.midX, y: item.midY)) { return true }
        let overlap = item.intersection(rect)
        guard !overlap.isNull else { return false }
        let area = max(item.width * item.height, 0.01)
        return overlap.width * overlap.height >= area * 0.5
    }

    private static func captureRegionContents(
        page: BoardPageData, rect rawRect: CGRect
    ) -> RegionSelectionContents {
        let rect = rawRect.standardized
        var contents = RegionSelectionContents()
        guard rect.width > 0, rect.height > 0 else { return contents }

        for (index, stroke) in page.drawing.strokes.enumerated()
        where isRegionSelected(itemRect: stroke.renderBounds, by: rect) {
            contents.strokeIndices.insert(index)
        }
        let writable = page.writableRect
        for text in page.extras.texts {
            let isBody = text.id == page.id || text.rect == writable
            if isBody {
                let lines = selectedBodyLines(body: text, page: page, rect: rect)
                if !lines.isEmpty {
                    contents.bodyTextID = text.id
                    contents.bodyLineRanges = lines.map { $0.range }
                    contents.bodyExtractedBox = extractedBodyBox(
                        body: text, lines: lines)
                }
            } else if !text.text.trimmingCharacters(
                        in: .whitespacesAndNewlines).isEmpty {
                if isRegionSelected(itemRect: text.rect, by: rect) {
                    contents.textIDs.insert(text.id)
                } else if rect.intersects(text.rect) {
                    // صندوق عائم كبير حُدّد بعض أسطره فقط: الأسطر
                    // البصرية المتقاطعة هي المحددة، لا الصندوق كله
                    // ولا لا شيء (كان اللون والترجمة يفوّتانه كلياً).
                    let lines = selectedBodyLines(
                        body: text, page: page, rect: rect)
                    if !lines.isEmpty {
                        contents.partialTextLineRanges[text.id] =
                            lines.map { $0.range }
                        contents.partialExtractedBoxes.append(
                            extractedBodyBox(body: text, lines: lines))
                    }
                }
            }
        }
        for image in page.extras.images
        where isRegionSelected(itemRect: image.rect, by: rect) {
            contents.imageIDs.insert(image.id)
        }
        for shape in page.extras.shapes
        where isRegionSelected(itemRect: shape.rect, by: rect) {
            contents.shapeIDs.insert(shape.id)
        }
        for table in page.extras.tables
        where isRegionSelected(itemRect: table.rect, by: rect) {
            contents.tableIDs.insert(table.id)
        }
        for video in page.extras.videos
        where isRegionSelected(itemRect: video.rect, by: rect) {
            contents.videoIDs.insert(video.id)
        }
        for highlight in page.extras.highlights
        where isRegionSelected(itemRect: highlight.rect, by: rect) {
            contents.highlightIDs.insert(highlight.id)
        }
        for anchor in page.extras.audioAnchors
        where rect.insetBy(dx: -12, dy: -12).contains(anchor.point) {
            contents.anchorIDs.insert(anchor.id)
        }
        return contents
    }

    /// أسطر جسم الصفحة البصرية (بما فيها الأسطر الملتفّة) المتقاطعة
    /// مع التحديد، بنفس تخطيط الرسم الفعلي (TextFlow + baselineShift).
    private static func selectedBodyLines(
        body: BoardText, page: BoardPageData, rect: CGRect
    ) -> [(range: NSRange, rect: CGRect)] {
        let source = body.text as NSString
        guard source.length > 0,
              !body.text.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty,
              rect.intersects(body.rect) else { return [] }

        let storage = NSTextStorage(attributedString: TextFlow.attributed(
            body.text, font: body.font, spacing: page.lineSpacing,
            color: .black, arabic: body.isArabic,
            alignment: body.textAlignment,
            paragraphStyles: body.paragraphStyles))
        let container = NSTextContainer(
            size: CGSize(width: max(body.rect.width, 1),
                         height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        let shift = TextFlow.baselineShift(font: body.font,
                                           spacing: page.lineSpacing)
        var result: [(range: NSRange, rect: CGRect)] = []
        layout.enumerateLineFragments(
            forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)
        ) { _, usedRect, _, glyphRange, _ in
            let charRange = layout.characterRange(
                forGlyphRange: glyphRange, actualGlyphRange: nil)
            guard charRange.location != NSNotFound, charRange.length > 0,
                  NSMaxRange(charRange) <= source.length else { return }
            let lineText = source.substring(with: charRange)
            guard !lineText.trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty else { return }
            let lineRect = usedRect.offsetBy(
                dx: body.rect.minX, dy: body.rect.minY + shift)
            let overlap = lineRect.intersection(rect)
            guard !overlap.isNull,
                  overlap.height >= min(lineRect.height * 0.4, 8),
                  overlap.width >= min(12, lineRect.width * 0.25)
            else { return }
            // تحديد جزء من السطر أفقياً (كلمة أو عبارة) يقصّ مجال
            // الحروف لحدود كلمات، فلا يُلوَّن/يُترجم السطر كله.
            // اتجاه الفقرة الصريح يسبق اتجاه أول حرف عند قصّ
            // التحديد أفقياً، فيبقى القصّ على الكلمات نفسها.
            let paragraphIndex = ParagraphStyle.paragraphIndex(
                in: source, at: charRange.location)
            let explicitDirection = body.paragraphStyles.indices
                .contains(paragraphIndex)
                ? body.paragraphStyles[paragraphIndex].rightToLeft : nil
            if let clipped = Self.clippedLineRange(
                source: source, range: charRange, lineRect: lineRect,
                selection: rect,
                rightToLeft: explicitDirection
                    ?? TextFlow.isRightToLeft(lineText)
                    ?? body.isArabic) {
                result.append(clipped)
            }
        }
        return result
    }

    /// قصّ مجال سطر بصري على الجزء الواقع داخل التحديد أفقياً،
    /// بتقدير موضع الحروف تناسبياً ثم التوسيع لحدود الكلمات حتى
    /// لا تنقطع كلمة. تغطية شبه كاملة للسطر تعني السطر كله كما كان.
    static func clippedLineRange(
        source: NSString, range: NSRange, lineRect: CGRect,
        selection: CGRect, rightToLeft: Bool
    ) -> (range: NSRange, rect: CGRect)? {
        var base = range
        while base.length > 0,
              source.character(at: NSMaxRange(base) - 1) == 0x0A {
            base.length -= 1
        }
        guard base.length > 0, lineRect.width > 0 else { return nil }
        let overlap = lineRect.intersection(selection)
        guard !overlap.isNull, overlap.width > 0 else { return nil }
        guard overlap.width < lineRect.width * 0.85 else {
            return (range, lineRect)
        }
        let startFraction = min(max(
            (overlap.minX - lineRect.minX) / lineRect.width, 0), 1)
        let endFraction = min(max(
            (overlap.maxX - lineRect.minX) / lineRect.width, 0), 1)
        let length = CGFloat(base.length)
        var start = Int((rightToLeft
            ? (1 - endFraction) * length
            : startFraction * length).rounded(.down))
        var end = Int((rightToLeft
            ? (1 - startFraction) * length
            : endFraction * length).rounded(.up))
        start = min(max(start, 0), base.length)
        end = min(max(end, start), base.length)
        func isSpace(_ offset: Int) -> Bool {
            guard let scalar = UnicodeScalar(
                source.character(at: base.location + offset))
            else { return true }
            return CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        while start > 0, !isSpace(start - 1) { start -= 1 }
        while end < base.length, !isSpace(end) { end += 1 }
        while start < end, isSpace(start) { start += 1 }
        while end > start, isSpace(end - 1) { end -= 1 }
        guard end > start else { return nil }
        let clippedRect = CGRect(
            x: overlap.minX, y: lineRect.minY,
            width: overlap.width, height: lineRect.height)
        return (NSRange(location: base.location + start,
                        length: end - start), clippedRect)
    }

    /// صندوق نص عائم يحمل أسطر الجسم المحددة بنفس التنسيق،
    /// بمعرّف ثابت طوال الحركة الحية حتى لا تتكرر النسخ.
    private static func extractedBodyBox(
        body: BoardText, lines: [(range: NSRange, rect: CGRect)]
    ) -> BoardText {
        let source = body.text as NSString
        var pieces: [(text: String, sourceRange: NSRange, offset: Int)] = []
        var joined = ""
        var previousEnd: Int?
        var previousStrippedNewline = false
        var extractedStyles: [ParagraphStyle] = []
        var extractedParagraph = 0
        for line in lines {
            var range = line.range
            // إسقاط فاصل السطر الأخير من القطعة؛ الفواصل بين القطع
            // تُبنى هنا صراحة حتى لا تتضاعف ولا تضيع فقرة.
            var strippedNewline = false
            while range.length > 0,
                  source.character(at: NSMaxRange(range) - 1) == 0x0A {
                range.length -= 1
                strippedNewline = true
            }
            guard range.length > 0 else { continue }
            if let previousEnd {
                // سطر ملتفّ متصل بلا فاصل يلتحم مباشرة؛ فقرة جديدة
                // أو قفزة فوق أسطر غير محددة تفصلها \n.
                let wrappedContinuation = range.location == previousEnd
                    && !previousStrippedNewline
                joined += wrappedContinuation ? "" : "\n"
                if !wrappedContinuation { extractedParagraph += 1 }
            }
            // نمط فقرة القطعة الأصلية ينتقل لفقرتها في الصندوق.
            let sourceParagraph = ParagraphStyle.paragraphIndex(
                in: source, at: range.location)
            if extractedStyles.count <= extractedParagraph {
                extractedStyles += Array(
                    repeating: ParagraphStyle(),
                    count: extractedParagraph - extractedStyles.count + 1)
            }
            extractedStyles[extractedParagraph] =
                body.paragraphStyles.indices.contains(sourceParagraph)
                ? body.paragraphStyles[sourceParagraph] : ParagraphStyle()
            pieces.append((source.substring(with: range), range,
                           (joined as NSString).length))
            joined += source.substring(with: range)
            previousEnd = NSMaxRange(line.range)
            previousStrippedNewline = strippedNewline
        }
        var runs: [TextStyleRun] = []
        for piece in pieces {
            for var run in body.styleRuns {
                guard let overlap = run.range.intersection(piece.sourceRange)
                else { continue }
                run.location = piece.offset
                    + (overlap.location - piece.sourceRange.location)
                run.length = overlap.length
                runs.append(run)
            }
        }
        let union = lines.map { $0.rect }.reduce(CGRect.null) { $0.union($1) }
        // عرض الصندوق لا يقل عن عرض النص المقاس كما يُرسم: قصّ
        // كلمة من وسط سطر يجعل اتحاد الأسطر أضيق من الكلمة نفسها،
        // وبدون هذا يلتف النص داخل صندوقه ويقفز لسطر ثانٍ.
        let measured = TextFlow.measuredSize(
            joined, font: body.font, spacing: 1.5,
            arabic: body.isArabic, maxWidth: 10_000,
            paragraphStyles: extractedStyles)
        let boxWidth = max(union.isNull ? 60 : union.width,
                           measured.width + 2, 60)
        let boxX = body.isArabic && !union.isNull
            ? union.maxX - boxWidth : union.minX
        let boxRect = union.isNull
            ? body.rect
            : CGRect(x: boxX, y: union.minY,
                     width: boxWidth,
                     height: max(union.height, body.fontSize))
        return BoardText(
            text: joined, rect: boxRect, languageCode: body.languageCode,
            fontSize: body.fontSize, isBold: body.isBold,
            isItalic: body.isItalic, isUnderlined: body.isUnderlined,
            isStrikethrough: body.isStrikethrough,
            alignment: body.alignment,
            forceRightToLeft: body.forceRightToLeft,
            styleRuns: runs, fontName: body.fontName,
            paragraphStyles: extractedStyles)
    }

    /// تفريغ أسطر الجسم المحددة بمسافات بنفس الطول: يبقى تخطيط
    /// بقية النص ثابتاً (لا انسياب مفاجئ) ويظهر مكانها فارغاً.
    private static func blankBodyLines(in page: inout BoardPageData,
                                       contents: RegionSelectionContents) {
        var rangesByID = contents.partialTextLineRanges
        if let bodyID = contents.bodyTextID,
           !contents.bodyLineRanges.isEmpty {
            rangesByID[bodyID, default: []] += contents.bodyLineRanges
        }
        for (textID, ranges) in rangesByID {
            guard let index = page.extras.texts.firstIndex(
                where: { $0.id == textID }) else { continue }
            let source = page.extras.texts[index].text as NSString
            let mutable = NSMutableString(
                string: page.extras.texts[index].text)
            for range in ranges where NSMaxRange(range) <= source.length {
                for location in range.location..<NSMaxRange(range)
                where source.character(at: location) != 0x0A {
                    mutable.replaceCharacters(
                        in: NSRange(location: location, length: 1),
                        with: " ")
                }
            }
            page.extras.texts[index].text = mutable as String
        }
    }
}

// MARK: - النقل والتحجيم الحيّان

extension EditorSession {

    /// تطبيق تحويل التحديد (من مستطيل البداية إلى المستطيل الحالي)
    /// على نسخة من صفحة البداية وكتابتها حياً بلا خطوة تراجع؛
    /// التراجع يُسجَّل مرة واحدة عند الإفلات في regionSelectionFinish.
    func regionSelectionApplyLive(baseline: RegionSelectionBaseline,
                                  to newRect: CGRect) {
        guard !baseline.contents.isEmpty else { return }
        guard let di = documents.firstIndex(
                where: { $0.id == baseline.documentID }),
              documents[di].pages.indices.contains(baseline.pageIndex)
        else { return }
        documents[di].pages[baseline.pageIndex] = Self.transformedRegionPage(
            baseline: baseline, to: newRect.standardized)
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// خطوة تراجع/حفظ واحدة بعد انتهاء سحب النقل أو التحجيم.
    func regionSelectionFinish(baseline: RegionSelectionBaseline,
                               actionName: String) {
        recordPageEditSnapshot(
            documentID: baseline.documentID, pageIndex: baseline.pageIndex,
            beforeExtras: baseline.page.extras,
            beforeDrawingData: baseline.page.drawingData,
            actionName: actionName)
    }

    /// تقييد مستطيل النقل: داخل الصفحة دائماً، وإن ضمّ جدولاً بقي
    /// الجدول داخل الهامش تماماً (القاعدة لا تُكسر بالنقل الجماعي).
    func regionSelectionClampedMoveRect(
        baseline: RegionSelectionBaseline, proposed: CGRect
    ) -> CGRect {
        let pageRect = baseline.page.pageSize.rect
        let writable = baseline.page.writableRect
        var dx = proposed.minX - baseline.rect.minX
        var dy = proposed.minY - baseline.rect.minY
        dx = min(max(dx, pageRect.minX - baseline.rect.minX),
                 max(pageRect.maxX - baseline.rect.maxX,
                     pageRect.minX - baseline.rect.minX))
        dy = min(max(dy, pageRect.minY - baseline.rect.minY),
                 max(pageRect.maxY - baseline.rect.maxY,
                     pageRect.minY - baseline.rect.minY))
        for table in baseline.page.extras.tables
        where baseline.contents.tableIDs.contains(table.id) {
            dx = min(max(dx, writable.minX - table.rect.minX),
                     max(writable.maxX - table.rect.maxX,
                         writable.minX - table.rect.minX))
            dy = min(max(dy, writable.minY - table.rect.minY),
                     max(writable.maxY - table.rect.maxY,
                         writable.minY - table.rect.minY))
        }
        return baseline.rect.offsetBy(dx: dx, dy: dy)
    }

    /// تقييد مستطيل التحجيم داخل الصفحة مع حد أدنى، والجهة المقابلة ثابتة.
    func regionSelectionClampedResizeRect(
        baseline: RegionSelectionBaseline, proposed: CGRect
    ) -> CGRect {
        let pageRect = baseline.page.pageSize.rect
        var rect = proposed.standardized
        rect.size.width = max(rect.width, 24)
        rect.size.height = max(rect.height, 24)
        // الجهة التي لم تتحرك عن الأصل تبقى مثبّتة عند التقييد.
        if abs(rect.minX - baseline.rect.minX) < 0.5 {
            rect.size.width = min(rect.width, pageRect.maxX - rect.minX)
        } else if abs(rect.maxX - baseline.rect.maxX) < 0.5 {
            let maxX = rect.maxX
            rect.origin.x = max(rect.minX, pageRect.minX)
            rect.size.width = maxX - rect.minX
        } else {
            rect.origin.x = min(max(rect.minX, pageRect.minX),
                                max(pageRect.maxX - rect.width, pageRect.minX))
        }
        if abs(rect.minY - baseline.rect.minY) < 0.5 {
            rect.size.height = min(rect.height, pageRect.maxY - rect.minY)
        } else if abs(rect.maxY - baseline.rect.maxY) < 0.5 {
            let maxY = rect.maxY
            rect.origin.y = max(rect.minY, pageRect.minY)
            rect.size.height = maxY - rect.minY
        } else {
            rect.origin.y = min(max(rect.minY, pageRect.minY),
                                max(pageRect.maxY - rect.height, pageRect.minY))
        }
        rect.size.width = max(rect.width, 1)
        rect.size.height = max(rect.height, 1)
        return rect
    }

    /// التصاق Pages عند القرب فقط (عتبة ٨): حواف/وسط الهامش والصفحة
    /// والعناصر غير المحددة. تُرجع المستطيل وخطوط الإرشاد الصفراء
    /// (عمودية/أفقية) لعرضها أثناء السحب فقط. تباعد متساوٍ غير
    /// مشمول للتحديد الجماعي (موثّق في التقرير).
    func regionSelectionSnappedRect(
        proposed: CGRect, baseline: RegionSelectionBaseline,
        movingEdges: Set<RegionSelectionEdge>
    ) -> (rect: CGRect, verticalGuides: [CGFloat],
          horizontalGuides: [CGFloat]) {
        let page = baseline.page
        let writable = page.writableRect
        let pageRect = page.pageSize.rect
        let threshold: CGFloat = 8
        let contents = baseline.contents

        var others: [CGRect] = []
        others += page.extras.images
            .filter { !contents.imageIDs.contains($0.id) }.map(\.rect)
        others += page.extras.shapes
            .filter { !contents.shapeIDs.contains($0.id) }.map(\.rect)
        others += page.extras.tables
            .filter { !contents.tableIDs.contains($0.id) }.map(\.rect)
        others += page.extras.videos
            .filter { !contents.videoIDs.contains($0.id) }.map(\.rect)

        // (القيمة، هل هي وسط؟) — يُحترم إعداد خطوط الإرشاد في الصفحة.
        func targets(isX: Bool) -> [(CGFloat, Bool)] {
            var list: [(CGFloat, Bool)] = []
            func lo(_ r: CGRect) -> CGFloat { isX ? r.minX : r.minY }
            func hi(_ r: CGRect) -> CGFloat { isX ? r.maxX : r.maxY }
            func mid(_ r: CGRect) -> CGFloat { isX ? r.midX : r.midY }
            if page.guides.showEdgeGuides {
                list += [(lo(writable), false), (hi(writable), false)]
                for other in others {
                    list += [(lo(other), false), (hi(other), false)]
                }
            }
            if page.guides.showCenterGuides {
                list += [(mid(pageRect), true), (mid(writable), true)]
                for other in others { list.append((mid(other), true)) }
            }
            return list
        }

        var rect = proposed.standardized
        var vertical: [CGFloat] = []
        var horizontal: [CGFloat] = []

        func snapAxis(isX: Bool) -> (delta: CGFloat, guide: CGFloat)? {
            let minEdge: RegionSelectionEdge = isX ? .left : .top
            let maxEdge: RegionSelectionEdge = isX ? .right : .bottom
            let resizing = !movingEdges.isEmpty
            let minMoving = movingEdges.contains(minEdge)
            let maxMoving = movingEdges.contains(maxEdge)
            if resizing && !minMoving && !maxMoving { return nil }
            func lo(_ r: CGRect) -> CGFloat { isX ? r.minX : r.minY }
            func hi(_ r: CGRect) -> CGFloat { isX ? r.maxX : r.maxY }
            func mid(_ r: CGRect) -> CGFloat { isX ? r.midX : r.midY }
            func size(_ r: CGRect) -> CGFloat { isX ? r.width : r.height }
            let anchors: [CGFloat] = resizing
                ? [minMoving ? lo(rect) : hi(rect)]
                : [lo(rect), mid(rect), hi(rect)]
            var best: (delta: CGFloat, guide: CGFloat)?
            for (target, _) in targets(isX: isX) {
                for anchor in anchors {
                    let delta = target - anchor
                    guard abs(delta) <= threshold else { continue }
                    if resizing {
                        let newSize = minMoving
                            ? size(rect) - delta : size(rect) + delta
                        guard newSize >= 24 else { continue }
                    }
                    if best == nil || abs(delta) < abs(best!.delta) {
                        best = (delta, target)
                    }
                }
            }
            return best
        }

        if let snap = snapAxis(isX: true) {
            if movingEdges.isEmpty {
                rect.origin.x += snap.delta
            } else if movingEdges.contains(.left) {
                rect.origin.x += snap.delta
                rect.size.width -= snap.delta
            } else if movingEdges.contains(.right) {
                rect.size.width += snap.delta
            }
            vertical.append(snap.guide)
        }
        if let snap = snapAxis(isX: false) {
            if movingEdges.isEmpty {
                rect.origin.y += snap.delta
            } else if movingEdges.contains(.top) {
                rect.origin.y += snap.delta
                rect.size.height -= snap.delta
            } else if movingEdges.contains(.bottom) {
                rect.size.height += snap.delta
            }
            horizontal.append(snap.guide)
        }
        return (rect, vertical, horizontal)
    }

    /// بناء الصفحة بعد تحويل التحديد من مستطيل البداية إلى الحالي:
    /// مواضع وأحجام العناصر تناسبياً، خط النص بمعامل الارتفاع،
    /// وضربات الحبر بتحويل نقاطها وحجمها عند التحجيم.
    private static func transformedRegionPage(
        baseline: RegionSelectionBaseline, to newRect: CGRect
    ) -> BoardPageData {
        var page = baseline.page
        let from = baseline.rect
        let contents = baseline.contents
        // inf كان يجتاز فحص > 0 فينتج sx/sy غير منتهية تنتشر
        // NaN في كل العناصر والخطوط وضربات الحبر.
        guard from.width.isFinite, from.height.isFinite,
              newRect.width.isFinite, newRect.height.isFinite,
              from.minX.isFinite, from.minY.isFinite,
              newRect.minX.isFinite, newRect.minY.isFinite,
              from.width > 0, from.height > 0,
              newRect.width > 0, newRect.height > 0 else { return page }
        let sx = min(max(newRect.width / from.width, 0.01), 20)
        let sy = min(max(newRect.height / from.height, 0.01), 20)
        let moved = abs(newRect.minX - from.minX) > 0.5
            || abs(newRect.minY - from.minY) > 0.5
        let scaled = abs(sx - 1) > 0.001 || abs(sy - 1) > 0.001
        guard moved || scaled else { return page }

        func mapPoint(_ point: CGPoint) -> CGPoint {
            CGPoint(x: BoardSafe.coord(newRect.minX + (BoardSafe.coord(point.x) - from.minX) * sx),
                    y: BoardSafe.coord(newRect.minY + (BoardSafe.coord(point.y) - from.minY) * sy))
        }
        func mapRect(_ rect: CGRect) -> CGRect {
            let origin = mapPoint(rect.origin)
            return BoardSafe.rect(CGRect(x: origin.x, y: origin.y,
                                         width: rect.width * sx,
                                         height: rect.height * sy))
        }
        func scaleFont(_ size: CGFloat) -> CGFloat {
            BoardSafe.finite(BoardSafe.fontSize(size) * sy, fallback: 12, min: 6, max: 120)
        }

        if !contents.strokeIndices.isEmpty {
            var drawing = page.drawing
            for index in contents.strokeIndices
            where drawing.strokes.indices.contains(index) {
                drawing.strokes[index] = transformedRegionStroke(
                    drawing.strokes[index], from: from, to: newRect,
                    sx: sx, sy: sy)
            }
            page.drawing = drawing
        }

        for index in page.extras.texts.indices
        where contents.textIDs.contains(page.extras.texts[index].id) {
            page.extras.texts[index].setRect(
                mapRect(page.extras.texts[index].rect))
            page.extras.texts[index].fontSize = scaleFont(
                page.extras.texts[index].fontSize)
            for runIndex in page.extras.texts[index].styleRuns.indices {
                if let size = page.extras.texts[index]
                    .styleRuns[runIndex].fontSize {
                    page.extras.texts[index].styleRuns[runIndex]
                        .fontSize = scaleFont(size)
                }
            }
        }

        // أسطر الجسم والصناديق الجزئية تخرج صناديق عائمة عند أول
        // حركة فعلية، ويُفرَّغ مكانها في أصلها حتى لا يتضاعف النص.
        var extractedBoxes: [BoardText] = []
        if let box = contents.bodyExtractedBox,
           !contents.bodyLineRanges.isEmpty {
            extractedBoxes.append(box)
        }
        extractedBoxes += contents.partialExtractedBoxes
        if !extractedBoxes.isEmpty {
            blankBodyLines(in: &page, contents: contents)
            for box in extractedBoxes {
                var movedBox = box
                movedBox.setRect(mapRect(box.rect))
                movedBox.fontSize = scaleFont(box.fontSize)
                for runIndex in movedBox.styleRuns.indices {
                    if let size = movedBox.styleRuns[runIndex].fontSize {
                        movedBox.styleRuns[runIndex].fontSize =
                            scaleFont(size)
                    }
                }
                page.extras.texts.append(movedBox)
            }
        }

        for index in page.extras.images.indices
        where contents.imageIDs.contains(page.extras.images[index].id) {
            var rect = mapRect(page.extras.images[index].rect)
            rect.size.width = max(rect.width, 12)
            rect.size.height = max(rect.height, 12)
            page.extras.images[index].setRect(rect)
        }
        for index in page.extras.shapes.indices
        where contents.shapeIDs.contains(page.extras.shapes[index].id) {
            page.extras.shapes[index].setRect(
                mapRect(page.extras.shapes[index].rect))
        }
        let writable = page.writableRect
        for index in page.extras.tables.indices
        where contents.tableIDs.contains(page.extras.tables[index].id) {
            var rect = mapRect(page.extras.tables[index].rect)
            // الجدول داخل الهامش دائماً ولو تجاوز مستطيل التحديد.
            rect.size.width = min(max(rect.width, min(80, writable.width)),
                                  writable.width)
            rect.size.height = min(max(rect.height, min(50, writable.height)),
                                   writable.height)
            rect.origin.x = min(max(rect.minX, writable.minX),
                                max(writable.maxX - rect.width, writable.minX))
            rect.origin.y = min(max(rect.minY, writable.minY),
                                max(writable.maxY - rect.height, writable.minY))
            page.extras.tables[index].x = rect.minX
            page.extras.tables[index].y = rect.minY
            page.extras.tables[index].w = rect.width
            page.extras.tables[index].h = rect.height
            page.extras.tables[index].fontSize = BoardSafe.finite(
                page.extras.tables[index].fontSize * sy, fallback: 12, min: 8, max: 48)
        }
        for index in page.extras.videos.indices
        where contents.videoIDs.contains(page.extras.videos[index].id) {
            page.extras.videos[index].setRect(
                mapRect(page.extras.videos[index].rect))
        }
        for index in page.extras.highlights.indices
        where contents.highlightIDs.contains(page.extras.highlights[index].id) {
            page.extras.highlights[index].setRect(
                mapRect(page.extras.highlights[index].rect))
        }
        let pageRect = page.pageSize.rect
        for index in page.extras.audioAnchors.indices
        where contents.anchorIDs.contains(page.extras.audioAnchors[index].id) {
            let point = mapPoint(page.extras.audioAnchors[index].point)
            page.extras.audioAnchors[index].x = min(
                max(BoardSafe.coord(point.x), pageRect.minX), pageRect.maxX)
            page.extras.audioAnchors[index].y = min(
                max(BoardSafe.coord(point.y), pageRect.minY), pageRect.maxY)
        }
        return page
    }

    /// تحويل ضربة حبر: نقل صرف عبر transform (المسار القائم)،
    /// وتحجيم بإعادة بناء النقاط بمقاسات متناسبة حتى يكبر سمك
    /// الخط مع الشكل كما في لاسو Notes/Pages.
    private static func transformedRegionStroke(
        _ stroke: PKStroke, from: CGRect, to newRect: CGRect,
        sx: CGFloat, sy: CGFloat
    ) -> PKStroke {
        guard sx.isFinite, sy.isFinite, sx > 0, sy > 0,
              from.minX.isFinite, from.minY.isFinite,
              newRect.minX.isFinite, newRect.minY.isFinite else { return stroke }
        if abs(sx - 1) < 0.001, abs(sy - 1) < 0.001 {
            var moved = stroke
            moved.transform = stroke.transform.concatenating(
                CGAffineTransform(
                    translationX: newRect.minX - from.minX,
                    y: newRect.minY - from.minY))
            return moved
        }
        // ضربة ذات قناع (أجزاء ممحوّة جزئياً): التحويل الأفيني يحفظ
        // القناع ومحاذاته، بينما إعادة بناء النقاط قد تُظهر الممحوّ.
        if stroke.mask != nil {
            var scaled = stroke
            let affine = CGAffineTransform(
                translationX: -from.minX, y: -from.minY)
                .concatenating(CGAffineTransform(scaleX: sx, y: sy))
                .concatenating(CGAffineTransform(
                    translationX: newRect.minX, y: newRect.minY))
            scaled.transform = stroke.transform.concatenating(affine)
            return scaled
        }
        let path = stroke.path
        guard path.count > 0 else { return stroke }
        let sizeScale = BoardSafe.finite((sx + sy) / 2, fallback: 1, min: 0.2, max: 5)
        func mapped(_ point: PKStrokePoint) -> PKStrokePoint {
            let location = point.location.applying(stroke.transform)
            return PKStrokePoint(
                location: CGPoint(
                    x: BoardSafe.coord(newRect.minX + (BoardSafe.coord(location.x) - from.minX) * sx),
                    y: BoardSafe.coord(newRect.minY + (BoardSafe.coord(location.y) - from.minY) * sy)),
                timeOffset: point.timeOffset.isFinite ? point.timeOffset : 0,
                size: CGSize(width: BoardSafe.extent(point.size.width * sizeScale, fallback: 1, min: 0.5),
                             height: BoardSafe.extent(point.size.height * sizeScale, fallback: 1, min: 0.5)),
                opacity: point.opacity, force: point.force,
                azimuth: point.azimuth, altitude: point.altitude)
        }
        var points: [PKStrokePoint] = []
        points.reserveCapacity(path.count)
        var previous: PKStrokePoint?
        for index in 0..<path.count {
            let point = mapped(path[index])
            // تكثيف عند التكبير حتى لا تتقطع الضربة.
            if let previous, max(sx, sy) > 1.2 {
                let distance = hypot(point.location.x - previous.location.x,
                                     point.location.y - previous.location.y)
                // Int(NaN/inf) هنا كان ينهار قبل التثبيت.
                let steps = distance.isFinite
                    ? min(max(Int(min(distance / 4, 24)), 1), 24) : 1
                if steps > 1 {
                    for step in 1..<steps {
                        let t = CGFloat(step) / CGFloat(steps)
                        points.append(PKStrokePoint(
                            location: CGPoint(
                                x: previous.location.x
                                    + (point.location.x - previous.location.x) * t,
                                y: previous.location.y
                                    + (point.location.y - previous.location.y) * t),
                            timeOffset: previous.timeOffset
                                + (point.timeOffset - previous.timeOffset)
                                * TimeInterval(t),
                            size: point.size, opacity: point.opacity,
                            force: point.force, azimuth: point.azimuth,
                            altitude: point.altitude))
                    }
                }
            }
            points.append(point)
            previous = point
        }
        guard points.count >= 2 else { return stroke }
        return PKStroke(
            ink: stroke.ink,
            path: PKStrokePath(controlPoints: points,
                               creationDate: path.creationDate))
    }
}

// MARK: - لون/نسخ/قص/حذف/لصق التحديد الشامل

extension EditorSession {

    /// تغيير لون الحبر والنص (صندوق/أسطر جسم) وحد الشكل ونص الجدول
    /// والهايلايتر داخل التحديد، خطوة تراجع واحدة.
    func regionSelectionRecolor(rect: CGRect, color: UIColor,
                                documentID: UUID, pageIndex: Int) {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return }
        let contents = Self.captureRegionContents(
            page: doc.pages[pageIndex], rect: rect)
        guard !contents.isEmpty else { return }
        let hex = color.hexString
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "تغيير لون التحديد") { page in
            if !contents.strokeIndices.isEmpty {
                var drawing = page.drawing
                for index in contents.strokeIndices
                where drawing.strokes.indices.contains(index) {
                    let stroke = drawing.strokes[index]
                    var recolored = stroke
                    recolored.ink = PKInk(stroke.ink.inkType, color: color)
                    drawing.strokes[index] = recolored
                }
                page.drawing = drawing
            }
            for index in page.extras.texts.indices
            where contents.textIDs.contains(page.extras.texts[index].id) {
                let length = (page.extras.texts[index].text as NSString).length
                guard length > 0 else { continue }
                Self.applyRegionTextColor(
                    &page.extras.texts[index],
                    range: NSRange(location: 0, length: length), hex: hex)
            }
            if let bodyID = contents.bodyTextID,
               let index = page.extras.texts.firstIndex(
                where: { $0.id == bodyID }) {
                for range in contents.bodyLineRanges {
                    Self.applyRegionTextColor(
                        &page.extras.texts[index], range: range, hex: hex)
                }
            }
            // أسطر جزئية داخل صناديق عائمة: اللون على المجالات
            // المحددة وحدها، بلا لمس موضع الصندوق ولا حجمه.
            for (textID, ranges) in contents.partialTextLineRanges {
                guard let index = page.extras.texts.firstIndex(
                    where: { $0.id == textID }) else { continue }
                for range in ranges {
                    Self.applyRegionTextColor(
                        &page.extras.texts[index], range: range, hex: hex)
                }
            }
            for index in page.extras.shapes.indices
            where contents.shapeIDs.contains(page.extras.shapes[index].id) {
                page.extras.shapes[index].strokeHex = hex
            }
            for index in page.extras.tables.indices
            where contents.tableIDs.contains(page.extras.tables[index].id) {
                page.extras.tables[index].textColorHex = hex
            }
            for index in page.extras.highlights.indices
            where contents.highlightIDs.contains(
                page.extras.highlights[index].id) {
                page.extras.highlights[index].colorHex = hex
            }
        }
    }

    /// لون جزء نص عبر styleRun أخير يفوز عند الرسم، مع حذف ألوان
    /// سابقة لنفس المجال حتى لا تتراكم المجالات عند تكرار التلوين.
    private static func applyRegionTextColor(_ text: inout BoardText,
                                             range: NSRange, hex: String) {
        let length = (text.text as NSString).length
        let clipped = NSIntersectionRange(
            range, NSRange(location: 0, length: length))
        guard clipped.length > 0 else { return }
        text.styleRuns.removeAll {
            $0.range == clipped && $0.isBold == nil && $0.isItalic == nil
                && $0.isUnderlined == nil && $0.isStrikethrough == nil
                && $0.fontName == nil && $0.fontSize == nil
        }
        text.styleRuns.append(TextStyleRun(
            location: clipped.location, length: clipped.length,
            colorHex: hex))
    }

    // MARK: نص التحديد للترجمة + إدراج الترجمة

    /// قطعة نص داخل التحديد مع موضعها، لترتيب القراءة.
    private struct SelectionTextPiece {
        let text: String
        let rect: CGRect
        let printed: Bool
    }

    /// أسطر النص المطبوع (OCR خلفية مستوردة) المتقاطعة مع التحديد،
    /// مقصوصة لحدود الكلمات عند تحديد جزء من السطر. فارغة إن لم
    /// يكتمل OCR الصفحة بعد (المستدعي يشغّله عند الطلب).
    private static func printedTextPieces(
        page: BoardPageData, rect: CGRect
    ) -> [SelectionTextPiece] {
        guard let key = HiddenOCRStore.key(for: page.background),
              let lines = HiddenOCRStore.shared.lines(forKey: key)
        else { return [] }
        let pageWidth = page.pageSize.width
        let pageHeight = page.pageSize.height
        var pieces: [SelectionTextPiece] = []
        for line in lines {
            let lineRect = CGRect(
                x: line.box.minX * pageWidth,
                y: (1 - line.box.maxY) * pageHeight,
                width: line.box.width * pageWidth,
                height: line.box.height * pageHeight)
                .insetBy(dx: -3, dy: -2)
            let overlap = lineRect.intersection(rect.standardized)
            guard !overlap.isNull,
                  overlap.height >= min(lineRect.height * 0.4, 8),
                  overlap.width >= min(12, lineRect.width * 0.25)
            else { continue }
            let source = line.text as NSString
            guard let clipped = clippedLineRange(
                source: source,
                range: NSRange(location: 0, length: source.length),
                lineRect: lineRect, selection: rect.standardized,
                rightToLeft: TextFlow.isRightToLeft(line.text) ?? false)
            else { continue }
            let text = source.substring(with: clipped.range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            pieces.append(SelectionTextPiece(
                text: text, rect: clipped.rect, printed: true))
        }
        return pieces
    }

    /// خلايا الجداول المتقاطعة مع التحديد، صفاً صفاً (حتى لو حُدّد
    /// جزء من الجدول فقط؛ الجدول بعرض الهامش فلا يغطيه تحديد صغير).
    private static func tableTextPieces(
        page: BoardPageData, rect: CGRect
    ) -> [SelectionTextPiece] {
        let selection = rect.standardized
        var pieces: [SelectionTextPiece] = []
        for table in page.extras.tables {
            let full = table.fullWidthRect(writable: page.writableRect)
            guard full.intersects(selection),
                  table.rowCount > 0, table.columnCount > 0
            else { continue }
            func edges(_ fractions: [CGFloat]?, count: Int,
                       start: CGFloat, length: CGFloat) -> [CGFloat] {
                var weights = (fractions?.count == count)
                    ? fractions! : [CGFloat](repeating: 1, count: count)
                weights = weights.map {
                    $0.isFinite && $0 > 0 ? $0 : 1
                }
                let total = max(weights.reduce(0, +), 0.0001)
                var result = [start]
                var acc: CGFloat = 0
                for weight in weights {
                    acc += weight / total
                    result.append(start + length * acc)
                }
                return result
            }
            let xs = edges(table.columnFractions,
                           count: table.columnCount,
                           start: full.minX, length: full.width)
            let ys = edges(table.rowFractions, count: table.rowCount,
                           start: full.minY, length: full.height)
            for row in 0..<table.rowCount {
                var cells: [String] = []
                var rowRect = CGRect.null
                for col in 0..<table.columnCount {
                    let cellRect = CGRect(
                        x: xs[col], y: ys[row],
                        width: xs[col + 1] - xs[col],
                        height: ys[row + 1] - ys[row])
                    let overlap = cellRect.intersection(selection)
                    guard !overlap.isNull, overlap.width > 2,
                          overlap.height > 2,
                          row < table.cells.count,
                          col < table.cells[row].count
                    else { continue }
                    let value = table.cells[row][col]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { continue }
                    cells.append(value)
                    rowRect = rowRect.union(cellRect)
                }
                if !cells.isEmpty, !rowRect.isNull {
                    pieces.append(SelectionTextPiece(
                        text: cells.joined(separator: "\t"),
                        rect: rowRect, printed: false))
                }
            }
        }
        return pieces
    }

    /// كل نص داخل مستطيل التحديد بترتيب قراءة صحيح: مطبوع OCR
    /// ومحوَّل وكيبورد وأسطر جسم وخلايا جدول، مجمّعة في صفوف
    /// بصرية (أعلى لأسفل، وداخل الصف باتجاه لغة الصف).
    func regionSelectionText(rect: CGRect, documentID: UUID,
                             pageIndex: Int) -> String {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return "" }
        let page = doc.pages[pageIndex]
        let contents = Self.captureRegionContents(page: page, rect: rect)
        var pieces: [SelectionTextPiece] = []
        // أسطر الجسم والصناديق الجزئية قطعاً بسطر بصري واحد،
        // حتى يصح ترتيب القراءة مع ما يجاورها في الصف نفسه.
        var lineSourceIDs: [UUID] = []
        if let bodyID = contents.bodyTextID { lineSourceIDs.append(bodyID) }
        lineSourceIDs += contents.partialTextLineRanges.keys
        for textID in lineSourceIDs {
            guard let text = page.extras.texts.first(
                where: { $0.id == textID }) else { continue }
            let source = text.text as NSString
            for line in Self.selectedBodyLines(
                body: text, page: page, rect: rect)
            where NSMaxRange(line.range) <= source.length {
                pieces.append(SelectionTextPiece(
                    text: source.substring(with: line.range),
                    rect: line.rect, printed: false))
            }
        }
        for text in page.extras.texts
        where contents.textIDs.contains(text.id) {
            pieces.append(SelectionTextPiece(
                text: text.text, rect: text.rect, printed: false))
        }
        pieces += Self.tableTextPieces(page: page, rect: rect)
        // المطبوع المطابق تماماً لنص محوَّل/مكتوب فوقه لا يتكرر.
        let ownTexts = Set(pieces.map {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
        })
        pieces += Self.printedTextPieces(page: page, rect: rect)
            .filter { !ownTexts.contains($0.text) }

        let cleaned = pieces.compactMap { piece -> SelectionTextPiece? in
            let text = piece.text
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return SelectionTextPiece(
                text: text, rect: piece.rect, printed: piece.printed)
        }
        // تجميع في صفوف بصرية متداخلة عمودياً.
        var rows: [[SelectionTextPiece]] = []
        for piece in cleaned.sorted(by: {
            $0.rect.minY != $1.rect.minY
                ? $0.rect.minY < $1.rect.minY
                : $0.rect.minX < $1.rect.minX
        }) {
            if var last = rows.last,
               let band = last.map(\.rect).reduce(
                   Optional<CGRect>.none, { acc, r in
                       acc.map { $0.union(r) } ?? r }),
               piece.rect.midY >= band.minY
                   && piece.rect.midY <= band.maxY {
                last.append(piece)
                rows[rows.count - 1] = last
            } else {
                rows.append([piece])
            }
        }
        var ordered: [String] = []
        for row in rows {
            let arabicCount = row.reduce(0) { sum, piece in
                sum + piece.text.unicodeScalars.filter {
                    (0x0600...0x06FF).contains($0.value)
                }.count
            }
            let latinCount = row.reduce(0) { sum, piece in
                sum + piece.text.unicodeScalars.filter {
                    (0x41...0x5A).contains($0.value)
                        || (0x61...0x7A).contains($0.value)
                }.count
            }
            let sortedRow = arabicCount > latinCount
                ? row.sorted { $0.rect.minX > $1.rect.minX }
                : row.sorted { $0.rect.minX < $1.rect.minX }
            ordered += sortedRow.map(\.text)
        }
        return ordered.joined(separator: "\n")
    }

    /// إدراج نص مترجم صندوقاً مستقلاً مركزه عند نقطة الإفلات
    /// بالضبط (مقيّداً بحدود الورقة)، خط Apple النظامي، تراجع
    /// واحد، بلا أي إعادة تدفق لنص الصفحة. يُرجع مستطيل الصندوق.
    @discardableResult
    func insertTranslatedText(_ value: String, centeredAt center: CGPoint,
                              documentID: UUID,
                              pageIndex: Int) -> CGRect? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return nil }
        let page = doc.pages[pageIndex]
        let pageRect = page.pageSize.rect
        let arabicCount = clean.unicodeScalars.filter {
            (0x0600...0x06FF).contains($0.value)
        }.count
        let latinCount = clean.unicodeScalars.filter {
            (0x41...0x5A).contains($0.value)
                || (0x61...0x7A).contains($0.value)
        }.count
        let arabic = arabicCount >= latinCount
        let body = page.extras.texts.first { $0.id == page.id }
        let fontSize = body?.fontSize ?? PageMetrics.fontSize
        let spacing = BoardSafe.spacing(page.lineSpacing)
        let maxWidth = max(min(pageRect.width - 16,
                               max(page.writableRect.width, 120)), 40)
        let measured = TextFlow.measuredSize(
            clean, font: TextFlow.appleFont(size: fontSize),
            spacing: spacing, arabic: arabic, maxWidth: maxWidth)
        let width = min(max(measured.width + 4, 40), maxWidth)
        let height = max(measured.height + 4, fontSize * spacing)
        let safeCenter = CGPoint(
            x: BoardSafe.coord(center.x, fallback: pageRect.midX),
            y: BoardSafe.coord(center.y, fallback: pageRect.midY))
        var rect = CGRect(x: safeCenter.x - width / 2,
                          y: safeCenter.y - height / 2,
                          width: width, height: height)
        rect.origin.x = min(max(rect.origin.x, pageRect.minX + 4),
                            max(pageRect.maxX - 4 - width,
                                pageRect.minX + 4))
        rect.origin.y = min(max(rect.origin.y, pageRect.minY + 4),
                            max(pageRect.maxY - 4 - height,
                                pageRect.minY + 4))
        let box = BoardText(
            text: clean, rect: rect,
            languageCode: arabic ? "ar" : "en-US",
            fontSize: fontSize,
            alignment: arabic ? .right : .left,
            forceRightToLeft: arabic,
            fontName: nil)
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "إدراج الترجمة") { page in
            page.extras.texts.append(box)
        }
        return rect
    }

    var regionSelectionClipboardAvailable: Bool {
        RegionSelectionClipboardStore.shared.payload != nil
            || selectionClipboard != nil
    }

    /// نسخ كل ما داخل التحديد (كل الأنواع) إلى حافظة التحديد،
    /// والنص/الصورة المفردة إلى حافظة النظام أيضاً.
    @discardableResult
    func regionSelectionCopy(rect: CGRect, documentID: UUID,
                             pageIndex: Int) -> Bool {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return false }
        let page = doc.pages[pageIndex]
        let contents = Self.captureRegionContents(page: page, rect: rect)
        guard !contents.isEmpty else { return false }

        var payload = RegionSelectionClipboardPayload()
        payload.sourceRect = rect.standardized
        let drawing = page.drawing
        payload.strokes = contents.strokeIndices.sorted().compactMap {
            drawing.strokes.indices.contains($0)
                ? drawing.strokes[$0] : nil
        }
        payload.texts = page.extras.texts.filter {
            contents.textIDs.contains($0.id)
        }
        if let box = contents.bodyExtractedBox { payload.texts.append(box) }
        payload.texts += contents.partialExtractedBoxes
        payload.images = page.extras.images.filter {
            contents.imageIDs.contains($0.id)
        }
        payload.shapes = page.extras.shapes.filter {
            contents.shapeIDs.contains($0.id)
        }
        payload.tables = page.extras.tables.filter {
            contents.tableIDs.contains($0.id)
        }
        payload.videos = page.extras.videos.filter {
            contents.videoIDs.contains($0.id)
        }
        payload.highlights = page.extras.highlights.filter {
            contents.highlightIDs.contains($0.id)
        }
        payload.anchors = page.extras.audioAnchors.filter {
            contents.anchorIDs.contains($0.id)
        }
        guard !payload.isEmpty else { return false }
        RegionSelectionClipboardStore.shared.payload = payload
        RegionSelectionClipboardStore.shared.pasteCount = 0
        // توافق MCP/المسار القديم: الحبر وحده في الحافظة القديمة،
        // وتُفرَّغ إن لم يكن في النسخ حبر حتى لا يُلصق حبر قديم خطأ.
        selectionClipboard = payload.strokes.isEmpty
            ? nil
            : SelectionClipboard(texts: payload.texts,
                                 highlights: payload.highlights,
                                 images: payload.images,
                                 strokes: payload.strokes,
                                 audioAnchors: payload.anchors)
        let plainText = payload.texts.map(\.text)
            .filter { !$0.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        if !plainText.isEmpty {
            UIPasteboard.general.string = plainText
        } else if payload.images.count == 1,
                  let image = payload.images[0].croppedImage {
            UIPasteboard.general.image = image
        }
        return true
    }

    /// حذف كل ما داخل التحديد خطوة تراجع واحدة؛ أسطر الجسم تُفرَّغ
    /// بمسافات فيبقى تخطيط بقية النص ثابتاً.
    func regionSelectionDelete(rect: CGRect, documentID: UUID,
                               pageIndex: Int) {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return }
        let contents = Self.captureRegionContents(
            page: doc.pages[pageIndex], rect: rect)
        guard !contents.isEmpty else { return }
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "حذف التحديد") { page in
            if !contents.strokeIndices.isEmpty {
                page.drawing = PKDrawing(strokes: page.drawing.strokes
                    .enumerated()
                    .filter { !contents.strokeIndices.contains($0.offset) }
                    .map(\.element))
            }
            Self.blankBodyLines(in: &page, contents: contents)
            page.extras.texts.removeAll { contents.textIDs.contains($0.id) }
            page.extras.images.removeAll { contents.imageIDs.contains($0.id) }
            page.extras.shapes.removeAll { contents.shapeIDs.contains($0.id) }
            page.extras.tables.removeAll { contents.tableIDs.contains($0.id) }
            page.extras.videos.removeAll { contents.videoIDs.contains($0.id) }
            page.extras.highlights.removeAll {
                contents.highlightIDs.contains($0.id)
            }
            page.extras.audioAnchors.removeAll {
                contents.anchorIDs.contains($0.id)
            }
        }
        // فيديو محذوف بالتحديد لا يبقى مشغّله يعمل/محتفظاً به في المركز.
        for videoID in contents.videoIDs {
            BoardVideoPlaybackCenter.shared.stop(videoID: videoID)
        }
    }

    /// قص = نسخ شامل ثم حذف شامل (تراجع واحد للحذف).
    @discardableResult
    func regionSelectionCut(rect: CGRect, documentID: UUID,
                            pageIndex: Int) -> Bool {
        guard regionSelectionCopy(rect: rect, documentID: documentID,
                                  pageIndex: pageIndex) else { return false }
        regionSelectionDelete(rect: rect, documentID: documentID,
                              pageIndex: pageIndex)
        return true
    }

    /// نسخ جدول وحده (شريط Pages السياقي أسفل الجدول) إلى حافظة
    /// التحديد نفسها فيُلصق باللصق المعتاد، ونصه المفصول بعلامات
    /// جدولة إلى حافظة النظام أيضاً. لا يلتقط ما حول الجدول أبداً.
    @discardableResult
    func copyTable(id: UUID, documentID: UUID, pageIndex: Int) -> Bool {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex),
              let table = doc.pages[pageIndex].extras.tables
                  .first(where: { $0.id == id }) else { return false }
        var payload = RegionSelectionClipboardPayload()
        payload.tables = [table]
        payload.sourceRect = table.fullWidthRect(
            writable: doc.pages[pageIndex].writableRect)
        RegionSelectionClipboardStore.shared.payload = payload
        RegionSelectionClipboardStore.shared.pasteCount = 0
        selectionClipboard = nil
        let tsv = table.cells.map { $0.joined(separator: "\t") }
            .joined(separator: "\n")
        if !tsv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UIPasteboard.general.string = tsv
        }
        return true
    }

    /// قص جدول وحده: نسخ ثم حذف (تراجع واحد للحذف).
    @discardableResult
    func cutTable(id: UUID, documentID: UUID, pageIndex: Int) -> Bool {
        guard copyTable(id: id, documentID: documentID,
                        pageIndex: pageIndex) else { return false }
        deleteTable(id: id, documentID: documentID, pageIndex: pageIndex)
        return true
    }

    /// لصق حافظة التحديد الشاملة بمعرّفات جديدة وإزاحة متزايدة،
    /// مقيَّدة بالصفحة (والجدول بعرض الهامش الكامل). تُرجع مستطيل الملصوق
    /// لتحديده فوراً، أو nil عند الرجوع لحافظة الحبر القديمة (MCP).
    @discardableResult
    func regionSelectionPaste(documentID: UUID, pageIndex: Int) -> CGRect? {
        let store = RegionSelectionClipboardStore.shared
        guard let payload = store.payload, !payload.isEmpty else {
            _ = pasteSelection(documentID: documentID, pageIndex: pageIndex)
            return nil
        }
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex) else { return nil }
        let page = doc.pages[pageIndex]
        let pageRect = page.pageSize.rect
        let writable = page.writableRect
        store.pasteCount += 1
        let step = CGFloat(store.pasteCount) * 24
        var target = payload.sourceRect.offsetBy(dx: step, dy: step)
        target.origin.x = min(max(target.minX, pageRect.minX),
                              max(pageRect.maxX - target.width, pageRect.minX))
        target.origin.y = min(max(target.minY, pageRect.minY),
                              max(pageRect.maxY - target.height, pageRect.minY))
        let dx = target.minX - payload.sourceRect.minX
        let dy = target.minY - payload.sourceRect.minY

        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "لصق التحديد") { page in
            if !payload.strokes.isEmpty {
                var drawing = page.drawing
                for var stroke in payload.strokes {
                    stroke.transform = stroke.transform.concatenating(
                        CGAffineTransform(translationX: dx, y: dy))
                    drawing.strokes.append(stroke)
                }
                page.drawing = drawing
            }
            for var text in payload.texts {
                text.id = UUID()
                text.setRect(text.rect.offsetBy(dx: dx, dy: dy))
                page.extras.texts.append(text)
            }
            for var image in payload.images {
                image.id = UUID()
                image.setRect(image.rect.offsetBy(dx: dx, dy: dy))
                page.extras.images.append(image)
            }
            for var shape in payload.shapes {
                shape.id = UUID()
                shape.setRect(shape.rect.offsetBy(dx: dx, dy: dy))
                page.extras.shapes.append(shape)
            }
            for var table in payload.tables {
                table.id = UUID()
                // الملصوق أيضاً بعرض الهامش الكامل دائماً، ومرساة
                // جديدة تُشتق من موضعه الملصوق حتى تدفعه الأسطر
                // من هناك لا من موضع الجدول الأصلي.
                table.y += dy
                table.stretchToMargins(writable)
                table.anchorOffset = nil
                table.anchorYOffset = nil
                page.extras.tables.append(table)
            }
            for var video in payload.videos {
                // نفس ملف الفيديو بمرجع جديد؛ حذف أحدهما من الصفحة
                // لا يحذف الملف (deleteVideo يزيل المرجع فقط).
                video.id = UUID()
                video.setRect(video.rect.offsetBy(dx: dx, dy: dy))
                page.extras.videos.append(video)
            }
            for var highlight in payload.highlights {
                highlight.id = UUID()
                highlight.setRect(highlight.rect.offsetBy(dx: dx, dy: dy))
                page.extras.highlights.append(highlight)
            }
            for var anchor in payload.anchors {
                anchor.id = UUID()
                anchor.x += dx
                anchor.y += dy
                page.extras.audioAnchors.append(anchor)
            }
        }
        return target
    }
}

// MARK: - اقتصاص صورة داخل التحديد + لون/تكرار الشكل

extension EditorSession {

    /// اقتصاص صورة إلى تقاطعها مع مستطيل التحديد (غير مدمّر:
    /// cropRect + تصغير الإطار). الصور المدوّرة تُرفض هنا لأن
    /// التقاطع المحوري لا يطابق مظهرها؛ ورقة الاقتصاص تتولاها.
    @discardableResult
    func regionSelectionCropImageToRect(imageID: UUID, rect: CGRect,
                                        documentID: UUID,
                                        pageIndex: Int) -> Bool {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex),
              let image = doc.pages[pageIndex].extras.images.first(
                where: { $0.id == imageID }),
              abs(sin(image.rotation)) < 0.01 else { return false }
        let intersection = image.rect.intersection(rect.standardized)
        guard !intersection.isNull,
              intersection.width >= 12, intersection.height >= 12,
              intersection.width < image.rect.width - 1
                || intersection.height < image.rect.height - 1
        else { return false }
        let current = image.cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let newCrop = CGRect(
            x: current.minX + (intersection.minX - image.rect.minX)
                / max(image.rect.width, 1) * current.width,
            y: current.minY + (intersection.minY - image.rect.minY)
                / max(image.rect.height, 1) * current.height,
            width: intersection.width / max(image.rect.width, 1)
                * current.width,
            height: intersection.height / max(image.rect.height, 1)
                * current.height)
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "اقتصاص صورة لمنطقة التحديد") { page in
            if let index = page.extras.images.firstIndex(
                where: { $0.id == imageID }) {
                page.extras.images[index].setRect(intersection)
                page.extras.images[index].cropRect = newCrop
            }
        }
        return true
    }

    /// اقتصاص حر: يُخبز قناع المسار في بيانات الصورة الأصلية نفسها
    /// بشفافية (النموذج لا يحمل قناعاً)، فيبقى متوافقاً مع كل
    /// العارضات ويبقى cropRect القائم كما هو. النقاط معيّرة ٠...١
    /// نسبة إلى الصورة الأصلية كما تظهر في ورقة الاقتصاص.
    @discardableResult
    func regionSelectionApplyFreeformCrop(
        imageID: UUID, normalizedPoints: [CGPoint],
        documentID: UUID, pageIndex: Int
    ) -> Bool {
        guard normalizedPoints.count >= 3,
              let doc = document(documentID),
              doc.pages.indices.contains(pageIndex),
              let image = doc.pages[pageIndex].extras.images.first(
                where: { $0.id == imageID }),
              let source = image.image ?? image.croppedImage else { return false }
        let points = normalizedPoints.filter { $0.x.isFinite && $0.y.isFinite }
        guard points.count >= 3,
              source.size.width.isFinite, source.size.height.isFinite,
              source.size.width > 0, source.size.height > 0 else { return false }
        // سقف أطول ضلع ٣٠٠٠px: صورة قديمة ضخمة كانت تُرسم كاملة
        // بحجمها وscaleها في الذاكرة عند الاقتصاص الحر.
        let pixelLongest = max(source.size.width, source.size.height)
            * BoardSafe.finite(source.scale, fallback: 1, min: 0.1, max: 4)
        let ratio = min(1, 3000 / max(pixelLongest, 1))
        let targetSize = CGSize(
            width: max((source.size.width * source.scale * ratio).rounded(), 1),
            height: max((source.size.height * source.scale * ratio).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize,
                                               format: format)
        let masked = renderer.image { _ in
            let path = UIBezierPath()
            for (index, point) in points.enumerated() {
                let scaled = CGPoint(
                    x: min(max(point.x, -0.5), 1.5) * targetSize.width,
                    y: min(max(point.y, -0.5), 1.5) * targetSize.height)
                if index == 0 { path.move(to: scaled) }
                else { path.addLine(to: scaled) }
            }
            path.close()
            path.addClip()
            source.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let data = masked.boardPNGData() ?? masked.pngData()
        else { return false }
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "اقتصاص حر لصورة") { page in
            if let index = page.extras.images.firstIndex(
                where: { $0.id == imageID }) {
                page.extras.images[index].pngData = data
            }
        }
        return true
    }

    /// لون حد الشكل المحدد (خطوة تراجع واحدة).
    func shapeSetStrokeColor(id: UUID, color: UIColor,
                             documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "لون حد الشكل") { page in
            if let index = page.extras.shapes.firstIndex(
                where: { $0.id == id }) {
                page.extras.shapes[index].strokeHex = color.hexString
            }
        }
    }

    /// لون تعبئة الشكل بشفافية Pages؛ nil = بلا تعبئة (ألفا صفر،
    /// يقرؤها العارض والتصدير شفافة وتبقى صالحة في MCP كـ hex).
    func shapeSetFillColor(id: UUID, color: UIColor?,
                           documentID: UUID, pageIndex: Int) {
        let hex = color?.withAlphaComponent(0.35).hexString
            ?? UIColor.clear.hexString
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "لون تعبئة الشكل") { page in
            if let index = page.extras.shapes.firstIndex(
                where: { $0.id == id }) {
                page.extras.shapes[index].fillHex = hex
            }
        }
    }

    /// تكرار الشكل المحدد بإزاحة صغيرة داخل الصفحة.
    @discardableResult
    func shapeDuplicate(id: UUID, documentID: UUID,
                        pageIndex: Int) -> UUID? {
        guard let doc = document(documentID),
              doc.pages.indices.contains(pageIndex),
              let shape = doc.pages[pageIndex].extras.shapes.first(
                where: { $0.id == id }) else { return nil }
        let pageRect = doc.pages[pageIndex].pageSize.rect
        var copy = shape
        copy.id = UUID()
        var rect = shape.rect.offsetBy(dx: 24, dy: 24)
        rect.origin.x = min(max(rect.minX, pageRect.minX),
                            max(pageRect.maxX - rect.width, pageRect.minX))
        rect.origin.y = min(max(rect.minY, pageRect.minY),
                            max(pageRect.maxY - rect.height, pageRect.minY))
        copy.setRect(rect)
        performPageEdit(documentID: documentID, pageIndex: pageIndex,
                        actionName: "تكرار شكل") { page in
            page.extras.shapes.append(copy)
        }
        return copy.id
    }
}

// MARK: - ورقة اقتصاص الصورة (مستطيل بمقابض + حر بالرسم)

/// اقتصاص متقن بمقابض زرقاء تُسحب مباشرة على الصورة (بدل منزلقات)،
/// مع نسب جاهزة، ووضع حر يُرسم فيه المسار بالإصبع/القلم. كل الأزرار
/// في الأسفل؛ لا زر علوي. المستطيل غير مدمّر (cropRect)، والحر
/// يُخبز بشفافية في بيانات الصورة عند التطبيق.
struct RegionImageCropView: View {
    let image: UIImage
    let initialCropRect: CGRect?
    let onCancel: () -> Void
    let onConfirmRect: (CGRect?) -> Void
    let onConfirmFreeform: ([CGPoint]) -> Void

    private enum Mode: String, CaseIterable {
        case rectangle = "مستطيل"
        case freeform = "حر"
    }

    @State private var mode: Mode = .rectangle
    @State private var crop: CGRect
    @State private var dragStartCrop: CGRect?
    @State private var freeformPoints: [CGPoint] = [] // معيّرة ٠...١

    init(image: UIImage, initialCropRect: CGRect?,
         onCancel: @escaping () -> Void,
         onConfirmRect: @escaping (CGRect?) -> Void,
         onConfirmFreeform: @escaping ([CGPoint]) -> Void) {
        self.image = image
        self.initialCropRect = initialCropRect
        self.onCancel = onCancel
        self.onConfirmRect = onConfirmRect
        self.onConfirmFreeform = onConfirmFreeform
        let initial = (initialCropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        _crop = State(initialValue: initial.isNull || initial.isEmpty
            ? CGRect(x: 0, y: 0, width: 1, height: 1) : initial)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("اقتصاص الصورة")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            cropCanvas
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PagesTheme.groupedBackground)
        // كل عناصر التحكم في الأسفل فقط، بارتفاع ثابت حتى لا
        // يقفز موضع الصورة عند تبديل الوضع أو فتح الورقة.
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomControls }
        .environment(\.layoutDirection, .rightToLeft)
        .onChange(of: mode) { _, _ in dragStartCrop = nil }
        .onDisappear { dragStartCrop = nil }
    }

    private var cropCanvas: some View {
        GeometryReader { geo in
            let fitted = fittedRect(for: image.size, in: geo.size)
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fitted.width, height: fitted.height)
                    .position(x: fitted.midX, y: fitted.midY)
                if mode == .rectangle {
                    rectangleOverlay(fitted: fitted)
                } else {
                    freeformOverlay(fitted: fitted)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(PagesTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var bottomControls: some View {
        VStack(spacing: 10) {
            Picker("وضع الاقتصاص", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            modeControls
                .frame(height: 36)
            HStack(spacing: 12) {
                Button("إلغاء") { onCancel() }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                Button("تطبيق") { apply() }
                    .buttonStyle(.borderedProminent)
                    .tint(PagesTheme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .disabled(mode == .freeform && freeformPoints.count < 3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(PagesTheme.groupedBackground)
    }

    @ViewBuilder
    private var modeControls: some View {
        if mode == .rectangle {
            HStack(spacing: 8) {
                aspectButton(title: "حر") {
                    crop = CGRect(x: 0, y: 0, width: 1, height: 1)
                }
                aspectButton(title: "1:1") { applyAspect(1) }
                aspectButton(title: "4:3") { applyAspect(4.0 / 3.0) }
                aspectButton(title: "3:2") { applyAspect(3.0 / 2.0) }
                aspectButton(title: "16:9") { applyAspect(16.0 / 9.0) }
                Spacer()
                Text("\(Int(crop.width * 100))٪ × \(Int(crop.height * 100))٪")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .environment(\.layoutDirection, .leftToRight)
        } else {
            HStack(spacing: 8) {
                Text(freeformPoints.count >= 3
                     ? "أغلق المسار ثم طبّق؛ ما خارجه يصبح شفافاً."
                     : "ارسم حول الجزء المطلوب بالإصبع أو القلم.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("إعادة الرسم") { freeformPoints = [] }
                    .buttonStyle(.bordered)
                    .disabled(freeformPoints.isEmpty)
            }
        }
    }

    private func apply() {
        switch mode {
        case .rectangle:
            let isFull = crop.minX <= 0.001 && crop.minY <= 0.001
                && crop.maxX >= 0.999 && crop.maxY >= 0.999
            onConfirmRect(isFull ? nil : crop)
        case .freeform:
            onConfirmFreeform(freeformPoints)
        }
    }

    private func aspectButton(title: String,
                              action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
            .tint(PagesTheme.accent)
    }

    /// نسبة عرض/ارتفاع بالبكسل حول مركز الاقتصاص الحالي.
    private func applyAspect(_ aspect: CGFloat) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        // crop.width/crop.height اللازمة لنسبة بكسل aspect.
        let normalizedRatio = aspect * image.size.height / image.size.width
        var width = crop.width
        var height = width / max(normalizedRatio, 0.01)
        if height > 1 {
            height = 1
            width = height * normalizedRatio
        }
        if width > 1 {
            width = 1
            height = width / max(normalizedRatio, 0.01)
        }
        let center = CGPoint(x: crop.midX, y: crop.midY)
        crop = CGRect(
            x: min(max(center.x - width / 2, 0), 1 - width),
            y: min(max(center.y - height / 2, 0), 1 - height),
            width: width, height: height)
    }

    private func fittedRect(for imageSize: CGSize,
                            in bounds: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: bounds)
        }
        let scale = min(bounds.width / imageSize.width,
                        bounds.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: (bounds.width - width) / 2,
                      y: (bounds.height - height) / 2,
                      width: width, height: height)
    }

    // MARK: مستطيل

    @ViewBuilder
    private func rectangleOverlay(fitted: CGRect) -> some View {
        let inner = CGRect(
            x: fitted.minX + fitted.width * crop.minX,
            y: fitted.minY + fitted.height * crop.minY,
            width: fitted.width * crop.width,
            height: fitted.height * crop.height)
        Path { path in
            path.addRect(fitted)
            path.addRect(inner)
        }
        .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
        // شبكة أثلاث داخل الاقتصاص.
        Path { path in
            for fraction in [1.0 / 3.0, 2.0 / 3.0] {
                path.move(to: CGPoint(
                    x: inner.minX + inner.width * CGFloat(fraction),
                    y: inner.minY))
                path.addLine(to: CGPoint(
                    x: inner.minX + inner.width * CGFloat(fraction),
                    y: inner.maxY))
                path.move(to: CGPoint(
                    x: inner.minX,
                    y: inner.minY + inner.height * CGFloat(fraction)))
                path.addLine(to: CGPoint(
                    x: inner.maxX,
                    y: inner.minY + inner.height * CGFloat(fraction)))
            }
        }
        .stroke(Color.white.opacity(0.55), lineWidth: 0.75)
        .allowsHitTesting(false)
        Rectangle()
            .stroke(PagesTheme.selection, lineWidth: 1.25)
            .frame(width: inner.width, height: inner.height)
            .position(x: inner.midX, y: inner.midY)
            .allowsHitTesting(false)
        // سحب جسم الاقتصاص لنقله، والمقابض الثمانية لتحجيمه.
        Color.clear
            .frame(width: inner.width, height: inner.height)
            .contentShape(Rectangle())
            .position(x: inner.midX, y: inner.midY)
            .gesture(cropDragGesture(fitted: fitted, handle: nil))
        ForEach(0..<8, id: \.self) { handle in
            let fraction = SelectionChromeLayout.handleFractions[handle]
            // 16pt مرئياً ومنطقة لمس 44pt مخفية: لا تغطي الصورة
            // ولا تتداخل بصرياً حتى في الاقتصاصات الصغيرة.
            SelectionHandleView(displayScale: 1)
                .position(x: inner.minX + fraction.0 * inner.width,
                          y: inner.minY + fraction.1 * inner.height)
                .highPriorityGesture(
                    cropDragGesture(fitted: fitted, handle: handle))
                .accessibilityLabel("مقبض اقتصاص")
        }
    }

    /// handle nil = نقل الجسم؛ غير ذلك مقبض زاوية/منتصف ضلع
    /// والجهة المقابلة ثابتة وحد أدنى ٥٪ من الصورة.
    private func cropDragGesture(fitted: CGRect,
                                 handle: Int?) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if dragStartCrop == nil { dragStartCrop = crop }
                guard let start = dragStartCrop,
                      fitted.width > 0, fitted.height > 0 else { return }
                let dx = value.translation.width / fitted.width
                let dy = value.translation.height / fitted.height
                let minimum: CGFloat = 0.05
                guard let handle else {
                    crop = CGRect(
                        x: min(max(start.minX + dx, 0), 1 - start.width),
                        y: min(max(start.minY + dy, 0), 1 - start.height),
                        width: start.width, height: start.height)
                    return
                }
                let fraction =
                    SelectionChromeLayout.handleFractions[handle]
                var minX = start.minX, maxX = start.maxX
                var minY = start.minY, maxY = start.maxY
                if fraction.0 == 0 { minX = min(max(start.minX + dx, 0),
                                                 start.maxX - minimum) }
                if fraction.0 == 1 { maxX = max(min(start.maxX + dx, 1),
                                                 start.minX + minimum) }
                if fraction.1 == 0 { minY = min(max(start.minY + dy, 0),
                                                 start.maxY - minimum) }
                if fraction.1 == 1 { maxY = max(min(start.maxY + dy, 1),
                                                 start.minY + minimum) }
                crop = CGRect(x: minX, y: minY,
                              width: maxX - minX, height: maxY - minY)
            }
            .onEnded { _ in dragStartCrop = nil }
    }

    // MARK: حر

    @ViewBuilder
    private func freeformOverlay(fitted: CGRect) -> some View {
        if freeformPoints.count >= 2 {
            Path { path in
                for (index, point) in freeformPoints.enumerated() {
                    let scaled = CGPoint(
                        x: fitted.minX + point.x * fitted.width,
                        y: fitted.minY + point.y * fitted.height)
                    if index == 0 { path.move(to: scaled) }
                    else { path.addLine(to: scaled) }
                }
                if freeformPoints.count >= 3 { path.closeSubpath() }
            }
            .fill(PagesTheme.selection.opacity(0.18))
            .overlay {
                Path { path in
                    for (index, point) in freeformPoints.enumerated() {
                        let scaled = CGPoint(
                            x: fitted.minX + point.x * fitted.width,
                            y: fitted.minY + point.y * fitted.height)
                        if index == 0 { path.move(to: scaled) }
                        else { path.addLine(to: scaled) }
                    }
                    if freeformPoints.count >= 3 { path.closeSubpath() }
                }
                .stroke(PagesTheme.selection,
                        style: StrokeStyle(lineWidth: 1.25, dash: [6, 4]))
            }
            .allowsHitTesting(false)
        }
        Color.clear
            .frame(width: fitted.width, height: fitted.height)
            .contentShape(Rectangle())
            .position(x: fitted.midX, y: fitted.midY)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        // location نسبة إلى إطار اللمس نفسه (حجم fitted).
                        let normalized = CGPoint(
                            x: min(max(value.location.x
                                       / max(fitted.width, 1), 0), 1),
                            y: min(max(value.location.y
                                       / max(fitted.height, 1), 0), 1))
                        if let last = freeformPoints.last,
                           hypot(normalized.x - last.x,
                                 normalized.y - last.y) < 0.004 {
                            return
                        }
                        if value.translation == .zero {
                            freeformPoints = [normalized]
                        } else {
                            freeformPoints.append(normalized)
                        }
                    })
    }
}
