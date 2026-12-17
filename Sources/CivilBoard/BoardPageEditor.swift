import SwiftUI
import UIKit
import PencilKit
import Translation

private enum AlignmentGuide: Equatable, Identifiable {
    case vertical(x: CGFloat)
    case horizontal(y: CGFloat)
    var id: String {
        switch self {
        case .vertical(let x): return "v_\(x)"
        case .horizontal(let y): return "h_\(y)"
        }
    }
}

private enum MarginEdge { case top, bottom, left, right }

/// الحواف المتحركة أثناء التحجيم؛ فارغة تعني تحريك المستطيل كله.
/// عند التحجيم تلتصق الحافة المتحركة فقط ويبقى الأصل المثبّت مكانه.
private struct SnapEdges: OptionSet {
    let rawValue: Int
    static let left = SnapEdges(rawValue: 1 << 0)
    static let right = SnapEdges(rawValue: 1 << 1)
    static let top = SnapEdges(rawValue: 1 << 2)
    static let bottom = SnapEdges(rawValue: 1 << 3)
}

enum BoardPageSpace { static let name = "boardPage" }

/// صندوق مرجعي لإطار الصفحة المعروضة: يُحدَّث أثناء التمرير دون
/// إعادة رسم المحرر (ليس @State)، ويُقرأ عند إفلات الترجمة فقط.
private final class PageFrameBox { var frame: CGRect = .zero }

struct BoardEmptyState: View {
    let title: String
    let systemImage: String
    var message: String? = nil
    
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage).font(.system(size: 42)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            if let message { Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// هندسة «كروم» جدول Pages حول الجدول نفسه: شريط حروف فوقه،
/// أرقام صفوف يمينه، وشريط سياقي أسفله. الحاوية أوسع من الجدول
/// حتى تصل اللمسات للمقابض والشريط خارج إطار الجدول (لمس SwiftUI
/// لا يصل خارج إطار الأب)، والفراغات فيها لا تعترض لمس الصفحة.
private struct TableChromeLayout {
    let liveRect: CGRect
    let barAbove: Bool
    /// مساحة جانبية 44 لكل جهة: يميناً أرقام الصفوف ومقبضها،
    /// ويساراً مقبض الأعمدة، وكل منطقة لمس فيهما 44×44 كاملة.
    var side: CGFloat { 44 }
    var lettersHeight: CGFloat { 22 }
    var barArea: CGFloat { 64 }
    var topExtra: CGFloat { 12 + lettersHeight + (barAbove ? barArea : 0) }
    var containerWidth: CGFloat { liveRect.width + side * 2 }
    var containerHeight: CGFloat {
        topExtra + liveRect.height + (barAbove ? 0 : barArea)
    }
    var origin: CGPoint {
        CGPoint(x: liveRect.minX - side, y: liveRect.minY - topExtra)
    }
    var tableCenter: CGPoint {
        CGPoint(x: side + liveRect.width / 2,
                y: topExtra + liveRect.height / 2)
    }
}

struct BoardPageEditor: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    @Binding var pageIndex: Int
    @Binding var tool: BoardTool
    @Binding var activeTextId: UUID?
    @Binding var activeTextString: String
    
    let penColor: UIColor
    let highlighterColor: UIColor
    let highlighterWidth: CGFloat
    let eraseHighlighterWithEraser: Bool
    /// «الكتابة بالقلم فقط»: الإصبع يمرّر وينقر ويسحب ويحدّد ولا
    /// يكتب/يرسم/يظلّل أبداً (drawingPolicy وgesture الهايلايتر في
    /// BoardCanvas يستقبلان fingerDrawing = عكسها).
    let pencilOnlyWriting: Bool
    private var fingerDrawing: Bool { !pencilOnlyWriting }
    let shapeRecognitionEnabled: Bool
    let handwritingEnabled: Bool
    let recognitionLanguage: String
    @ObservedObject var pointerController: PointerController
    var mousePointerSize: CGFloat = 30
    let deleteSelectionRequest: Int
    let reportMessage: (String) -> Void
    var onTextTap: ((CGRect, UUID) -> Void)? = nil
    var onDoneEditing: (() -> Void)? = nil
    var isActivePage: Bool = true
    var onInteraction: (() -> Void)? = nil
    
    @AppStorage("CivilBoard.PageZoom") private var pageZoom: Double = 1
    @State private var selectedImageIDs: Set<UUID> = []
    @State private var lastDeleteSelectionRequest = 0
    @State private var committedSelectionRect: CGRect?
    @State private var capturedImage: CapturedImage?
    @State private var cropTarget: BoardImage?
    @State private var selectionRectStart: CGPoint?
    @State private var selectionRectCurrent: CGPoint?
    @State private var currentAlignmentGuides: [AlignmentGuide] = []
    @State private var activeMarginEdge: MarginEdge? = nil
    @State private var initialMargins: PageMargins? = nil
    @State private var showMarginGuides = false
    @State private var showPhotoPicker = false
    /// لقطة بدء نقل/تحجيم التحديد الشامل وملخص محتواه لشريط الإجراءات.
    @State private var regionBaseline: RegionSelectionBaseline?
    @State private var regionSummary: RegionSelectionSummary?
    @State private var showRegionPalette = false
    /// قائمة لون الشكل: false لون الحد، true لون التعبئة.
    @State private var shapeFillColorTarget = false
    @State private var anchorDragOffsets: [UUID: CGSize] = [:]
    @StateObject private var audioAnchors = AudioAnchorRecorder.shared
    @State private var pendingImagePoint: CGPoint?
    @State private var objectDragOffsets: [UUID: CGSize] = [:]
    @State private var objectResizeOffsets: [UUID: CGSize] = [:]
    @State private var selectedShapeID: UUID?
    @State private var selectedVideoID: UUID?
    /// معاينة حية للجدول أثناء سحب مقبضي زيادة الصفوف/الأعمدة (تُحفظ عند الإفلات فقط).
    @State private var tableLivePreviews: [UUID: BoardTableObject] = [:]
    @State private var tableRowBadges: [UUID: Int] = [:]
    @State private var tableColumnBadges: [UUID: Int] = [:]
    /// الجدول المحدد (مثل Pages): تظهر حروف الأعمدة وأرقام الصفوف
    /// والمقابض والشريط السياقي أسفله عند تحديده فقط.
    @State private var selectedTableID: UUID?
    @State private var shapeLiveRects: [UUID: CGRect] = [:]
    @State private var editingTable: BoardTableObject?
    // تحرير خلية مباشرة داخل الجدول (بدون نافذة): الخلية + المسودة + لقطة ما قبل الكتابة.
    @State private var translateSourceText: String?
    @State private var translatedText: String?
    /// بطاقة الترجمة السفلية: موضع التحديد الأصلي للإدراج الاحتياطي،
    /// وحالات القراءة/الفشل داخل البطاقة نفسها (لا تنبيه منبثق أبداً).
    @State private var translateAnchorRect: CGRect?
    @State private var translationFailed = false
    @State private var translationNotice: String?
    @State private var translationReadingPrinted = false
    @State private var translateRequestID = 0
    /// موضع إصبع/قلم سحب الترجمة بإحداثيات الشاشة العامة.
    @State private var translationDragLocation: CGPoint?
    /// إطار الصفحة كما تُعرض فعلاً على الشاشة (بعد المقياس
    /// والتمرير الخارجي)، لتحويل نقطة إفلات الترجمة بدقة.
    @State private var pageFrameBox = PageFrameBox()
    @State private var editingCellTableID: UUID?
    @State private var editingCellRow = 0
    @State private var editingCellCol = 0
    @State private var cellDraft = ""
    /// آخر نص مسودة حُسبت أنماط فقراته: يميّز كتابة المستخدم من
    /// تعيين المسودة برمجياً عند فتح خلية/التنقل بين الخلايا، فلا
    /// تُزاح الأنماط عند مجرد الانتقال لخلية أخرى.
    @State private var cellDraftAccountedText = ""
    @State private var cellEditBeforeExtras: PageExtras?
    
    private let horizontalPagePadding: CGFloat = 0
    private let verticalPagePadding: CGFloat = 0
    private let minimumImageSide: CGFloat = 30
    
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let document = session.document(documentID), document.pages.indices.contains(pageIndex) {
                    pageBody(page: document.pages[pageIndex], availableSize: geometry.size)
                } else {
                    BoardEmptyState(title: "تعذّر فتح الصفحة", systemImage: "doc.badge.exclamationmark")
                }
                translationDragPreview(editorFrame: geometry.frame(in: .global))
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    translationCard(editorFrame: geometry.frame(in: .global),
                                    availableSize: geometry.size)
                    cellEditBar
                }
            }
        }
        .clipped()
        .background {
            if #available(iOS 18.0, *), let source = translateSourceText,
               !source.isEmpty {
                TranslationRunner(source: source, result: $translatedText,
                                  failed: $translationFailed)
                    .id(translateRequestID)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: cellDraft) { _, newValue in
            guard let tableID = editingCellTableID,
                  newValue != cellDraftAccountedText else { return }
            // أنماط فقرات الخلية تُزاح مع النص نفسه (Enter يرث
            // اتجاه ومحاذاة سابقه) وتُحفظ حياً مثل النص، ولقطة
            // التراجع الواحدة عند الإنهاء تشملهما معاً.
            let oldValue = cellDraftAccountedText
            cellDraftAccountedText = newValue
            mutateEditingCellParagraphStyles { styles in
                ParagraphStyle.adjusted(styles, from: oldValue,
                                        to: newValue,
                                        defaultAlignment: .center)
            }
            session.updateTableCellLive(tableID: tableID, row: editingCellRow, col: editingCellCol, text: newValue, documentID: documentID, pageIndex: pageIndex)
        }
        .sheet(item: $capturedImage) { captured in CapturedImageSheet(captured: captured) { capturedImage = nil } }
        .onAppear { normalizePageIndex(); lastDeleteSelectionRequest = deleteSelectionRequest; showMarginGuides = false; prefetchAdjacentPages() }
        .onChange(of: tool) {
            if !imagesInteractive { selectedImageIDs.removeAll() }
            if tool != .select { clearRegionSelection(); selectionRectStart = nil; selectionRectCurrent = nil }
            selectedShapeID = nil; shapeLiveRects = [:]
            selectedVideoID = nil
            tableLivePreviews = [:]; tableRowBadges = [:]; tableColumnBadges = [:]; selectedTableID = nil
            currentAlignmentGuides = []
            if activeTextId != nil { onDoneEditing?() }
            showMarginGuides = false
        }
        .onChange(of: pageIndex) { dismissTranslation(); finishCellEditing(); normalizePageIndex(); selectedImageIDs.removeAll(); selectedVideoID = nil; selectedShapeID = nil; shapeLiveRects = [:]; tableLivePreviews = [:]; tableRowBadges = [:]; tableColumnBadges = [:]; selectedTableID = nil; clearRegionSelection(); currentAlignmentGuides = []; if activeTextId != nil { onDoneEditing?() }; showMarginGuides = false; prefetchAdjacentPages() }
        .onChange(of: documentID) { dismissTranslation(); normalizePageIndex(); selectedImageIDs.removeAll(); selectedVideoID = nil; selectedShapeID = nil; shapeLiveRects = [:]; tableLivePreviews = [:]; tableRowBadges = [:]; tableColumnBadges = [:]; selectedTableID = nil; clearRegionSelection(); currentAlignmentGuides = []; if activeTextId != nil { onDoneEditing?() }; showMarginGuides = false }
        .onChange(of: deleteSelectionRequest) { handleDeleteSelectionRequest() }
        .sheet(isPresented: $showPhotoPicker) {
            BoardPhotoImporter(onPick: { image in
                session.addImage(image, documentID: documentID, pageIndex: pageIndex, center: pendingImagePoint)
                pendingImagePoint = nil
                showPhotoPicker = false
            }, onReject: { reportMessage("تعذّر تحميل الصورة المحددة."); showPhotoPicker = false })
        }
        .sheet(item: $editingTable) { table in
            BoardTableEditorView(table: table) { updated in
                session.updateTable(updated, documentID: documentID, pageIndex: pageIndex)
            }
        }
        .sheet(item: $cropTarget) { target in
            if let uiImage = target.image ?? target.croppedImage {
                // اقتصاص متقن بمقابض سحب + وضع حر؛ أزراره في الأسفل فقط.
                RegionImageCropView(
                    image: uiImage, initialCropRect: target.cropRect,
                    onCancel: { cropTarget = nil },
                    onConfirmRect: { newCrop in
                        session.updateImageCrop(target.id, cropRect: newCrop, documentID: documentID, pageIndex: pageIndex)
                        cropTarget = nil
                        refreshRegionSummaryForCurrentPage()
                    },
                    onConfirmFreeform: { points in
                        _ = session.regionSelectionApplyFreeformCrop(imageID: target.id, normalizedPoints: points, documentID: documentID, pageIndex: pageIndex)
                        cropTarget = nil
                        refreshRegionSummaryForCurrentPage()
                    })
            }
        }
    }
    
    @ViewBuilder
    private var cellEditBar: some View {
            if editingCellTableID != nil {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Button { moveCellEditing(by: -1) } label: { Label("الخلية السابقة", systemImage: "chevron.up") }
                        Button { moveCellEditing(by: 1) } label: { Label("الخلية التالية", systemImage: "chevron.down") }
                        Spacer()
                        Text("صف \(editingCellRow + 1) · عمود \(editingCellCol + 1)")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("تم") { finishCellEditing() }.font(.body.bold())
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color(uiColor: .secondarySystemBackground))
                    cellParagraphStyleBar
                    GlobalKeyboardView(text: $cellDraft, title: "خلية الجدول", usesBindingOnly: true, showsFormatBar: false, fixedScreenSize: true) {
                        finishCellEditing()
                    }
                }
                .transition(.move(edge: .bottom))
            }
    }
    
    /// جدول الخلية الجارية تحريرها كما هو محفوظ الآن.
    private var editingCellTable: BoardTableObject? {
        guard let tableID = editingCellTableID,
              let document = session.document(documentID),
              document.pages.indices.contains(pageIndex) else { return nil }
        return document.pages[pageIndex].extras.tables
            .first { $0.id == tableID }
    }

    /// فقرة موضع الكتابة: كيبورد الخلية يكتب عند نهاية النص
    /// دائماً، فهي الفقرة الأخيرة (Enter ينشئ فقرة جديدة ترث
    /// نمط سابقها ثم تُعدَّل من هنا قبل الكتابة فيها).
    private var editingCellParagraphIndex: Int {
        ParagraphStyle.paragraphCount(in: cellDraft) - 1
    }

    private var editingCellParagraphLine: String {
        let source = cellDraft as NSString
        let range = source.paragraphRange(
            for: NSRange(location: source.length, length: 0))
        return source.substring(with: range)
    }

    private var editingCellEffectiveStyle: ParagraphStyle {
        let styles = editingCellTable?.paragraphStyles(
            row: editingCellRow, col: editingCellCol) ?? []
        let index = editingCellParagraphIndex
        return TextFlow.effectiveParagraphStyle(
            editingCellParagraphLine, arabic: true,
            defaultAlignment: .center,
            style: styles.indices.contains(index) ? styles[index] : nil)
    }

    /// يعدّل أنماط فقرات الخلية الجارية في المستند مباشرة ويحفظ،
    /// مثل كتابة النص الحي: بلا لقطة تراجع لكل ضغطة، ولقطة
    /// إنهاء التحرير الواحدة تشمل النص والأنماط معاً.
    private func mutateEditingCellParagraphStyles(
        _ mutate: ([ParagraphStyle]) -> [ParagraphStyle]
    ) {
        guard let tableID = editingCellTableID,
              let di = session.documents.firstIndex(
                where: { $0.id == documentID }),
              session.documents[di].pages.indices.contains(pageIndex),
              let ti = session.documents[di].pages[pageIndex]
                .extras.tables.firstIndex(where: { $0.id == tableID })
        else { return }
        var table = session.documents[di].pages[pageIndex]
            .extras.tables[ti]
        let current = table.paragraphStyles(row: editingCellRow,
                                            col: editingCellCol)
        let updated = mutate(current)
        guard updated != current else { return }
        table.setCellParagraphStyles(updated, row: editingCellRow,
                                     col: editingCellCol)
        session.documents[di].pages[pageIndex].extras.tables[ti] = table
        session.documents[di].modifiedAt = Date()
        session.scheduleSave()
    }

    /// شريط سفلي لاتجاه ومحاذاة سطر الكتابة وحده داخل الخلية:
    /// تغييره لا يمسّ بقية أسطر الخلية ولا بقية الخلايا.
    private var cellParagraphStyleBar: some View {
        let effective = editingCellEffectiveStyle
        let index = editingCellParagraphIndex
        return HStack(spacing: 8) {
            Text("سطر \(index + 1)")
                .font(.caption).foregroundStyle(.secondary)
            cellStyleButton(title: "RTL",
                            active: effective.rightToLeft == true) {
                mutateEditingCellParagraphStyles { styles in
                    ParagraphStyle.applyingDirection(
                        rightToLeft: true, to: styles, paragraph: index,
                        line: editingCellParagraphLine,
                        defaultAlignment: .center)
                }
            }
            cellStyleButton(title: "LTR",
                            active: effective.rightToLeft == false) {
                mutateEditingCellParagraphStyles { styles in
                    ParagraphStyle.applyingDirection(
                        rightToLeft: false, to: styles, paragraph: index,
                        line: editingCellParagraphLine,
                        defaultAlignment: .center)
                }
            }
            Divider().frame(height: 22)
            cellStyleButton(systemImage: "text.alignright",
                            active: effective.alignment == .right) {
                mutateEditingCellParagraphStyles {
                    ParagraphStyle.applying(alignment: .right, to: $0,
                                            paragraph: index)
                }
            }
            cellStyleButton(systemImage: "text.aligncenter",
                            active: effective.alignment == .center) {
                mutateEditingCellParagraphStyles {
                    ParagraphStyle.applying(alignment: .center, to: $0,
                                            paragraph: index)
                }
            }
            cellStyleButton(systemImage: "text.alignleft",
                            active: effective.alignment == .left) {
                mutateEditingCellParagraphStyles {
                    ParagraphStyle.applying(alignment: .left, to: $0,
                                            paragraph: index)
                }
            }
            cellStyleButton(systemImage: "text.justify",
                            active: effective.alignment == .justified) {
                mutateEditingCellParagraphStyles {
                    ParagraphStyle.applying(alignment: .justified, to: $0,
                                            paragraph: index)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func cellStyleButton(title: String? = nil,
                                 systemImage: String? = nil,
                                 active: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                } else {
                    Text(title ?? "").font(.caption.bold())
                }
            }
            .frame(minWidth: 40, minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .tint(active ? PagesTheme.accent : Color.secondary)
        .accessibilityLabel(title ?? systemImage ?? "")
    }

    private func beginCellEditing(table: BoardTableObject, row: Int, col: Int, page: BoardPageData) {
        guard editingTable == nil else { return }
        if activeTextId != nil { onDoneEditing?() }
        if editingCellTableID == table.id && editingCellRow == row && editingCellCol == col { return }
        finishCellEditing()
        selectedVideoID = nil
        selectedTableID = table.id
        cellEditBeforeExtras = page.extras
        editingCellTableID = table.id
        editingCellRow = row
        editingCellCol = col
        cellDraft = (row >= 0 && col >= 0 && row < table.cells.count && col < table.cells[row].count) ? table.cells[row][col] : ""
        cellDraftAccountedText = cellDraft
    }

    private func finishCellEditing() {
        guard editingCellTableID != nil else { return }
        if let before = cellEditBeforeExtras {
            session.finishTableCellEdit(documentID: documentID, pageIndex: pageIndex, beforeExtras: before)
        }
        editingCellTableID = nil
        cellEditBeforeExtras = nil
        cellDraft = ""
        cellDraftAccountedText = ""
    }

    /// التنقل بين خلايا الجدول أثناء الكتابة (التالي يلف لبداية الصف التالي).
    private func moveCellEditing(by delta: Int) {
        guard let tableID = editingCellTableID,
              let document = session.document(documentID),
              document.pages.indices.contains(pageIndex),
              let table = document.pages[pageIndex].extras.tables.first(where: { $0.id == tableID }) else { return }
        let cols = max(table.columnCount, 1)
        let total = max(table.rowCount * cols, 1)
        let current = editingCellRow * cols + editingCellCol
        let next = min(max(current + delta, 0), total - 1)
        guard next != current else { return }
        // حفظ مسودة الخلية الحالية قبل الانتقال (الكتابة الحية حدّثتها أصلاً).
        session.updateTableCellLive(tableID: tableID, row: editingCellRow, col: editingCellCol,
                                    text: cellDraft, documentID: documentID, pageIndex: pageIndex)
        editingCellRow = next / cols
        editingCellCol = next % cols
        let r = editingCellRow, c = editingCellCol
        cellDraft = (r >= 0 && c >= 0 && r < table.cells.count && c < table.cells[r].count) ? table.cells[r][c] : ""
        cellDraftAccountedText = cellDraft
    }

    /// زر X أحمر واضح لحذف شكل مباشرة بمنطقة لمس 44×44 (قابل للتراجع).
    private func deleteXButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(Color.white, Color.red)
                .background(Circle().fill(Color.white))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("حذف الشكل")
    }

    /// مواضع المقابض الثمانية كنسب من إطار الشكل (زوايا + منتصفات أضلاع).
    private static let shapeHandleFractions: [(CGFloat, CGFloat)] = [
        (0, 0), (0.5, 0), (1, 0), (1, 0.5), (1, 1), (0.5, 1), (0, 1), (0, 0.5)
    ]
    
    /// مستطيل الشكل بعد سحب مقبض: الضلع المقابل ثابت، حد أدنى 24،
    /// والسحب الزائد يعكس الاتجاه بسلاسة بدل أن يعلق.
    private func resizedShapeRect(_ original: CGRect, handle: Int, translation: CGSize) -> CGRect {
        var minX = original.minX, maxX = original.maxX
        var minY = original.minY, maxY = original.maxY
        guard Self.shapeHandleFractions.indices.contains(handle) else { return original }
        let fraction = Self.shapeHandleFractions[handle]
        if fraction.0 == 0 { minX += translation.width }
        if fraction.0 == 1 { maxX += translation.width }
        if fraction.1 == 0 { minY += translation.height }
        if fraction.1 == 1 { maxY += translation.height }
        var rect = CGRect(x: min(minX, maxX), y: min(minY, maxY),
                          width: abs(maxX - minX), height: abs(maxY - minY))
        if rect.width < 24 {
            rect.origin.x = fraction.0 == 0 ? maxX - 24 : minX
            rect.size.width = 24
        }
        if rect.height < 24 {
            rect.origin.y = fraction.1 == 0 ? maxY - 24 : minY
            rect.size.height = 24
        }
        return rect
    }
    
    /// ترجمة نص محدد (منطقة أو تحديد مباشر بالضغط المطوّل) عربياً
    /// ↔ إنجليزياً تلقائياً على الجهاز، في بطاقة سفلية لا تحجب
    /// الصفحة ولا تنبيه منبثق فيها.
    private func startTranslation(_ text: String,
                                  anchorRect: CGRect? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        translateRequestID += 1
        translatedText = nil
        translationFailed = false
        translationNotice = nil
        translationReadingPrinted = false
        translationDragLocation = nil
        translateAnchorRect = anchorRect
        translateSourceText = clean
        if #available(iOS 18.0, *) {
            // TranslationRunner في الخلفية يتولى الترجمة.
        } else {
            translationFailed = true
            translationNotice =
                "الترجمة على الجهاز تحتاج iPadOS 18 أو أحدث."
        }
    }

    /// ترجمة كل نص داخل مستطيل التحديد الشامل. إن كان النص مطبوعاً
    /// ولم يكتمل OCR الصفحة بعد، يُقرأ الآن عند الطلب وتظهر
    /// الترجمة في البطاقة نفسها فور جاهزيتها.
    private func startRegionTranslation(rect: CGRect,
                                        page: BoardPageData) {
        let text = session.regionSelectionText(
            rect: rect, documentID: documentID, pageIndex: pageIndex)
        if !text.isEmpty {
            startTranslation(text, anchorRect: rect)
            return
        }
        guard page.background.kind != .plain,
              let key = HiddenOCRStore.key(for: page.background),
              HiddenOCRStore.shared.lines(forKey: key) == nil else {
            translateRequestID += 1
            translatedText = nil
            translateSourceText = nil
            translateAnchorRect = rect
            translationFailed = false
            translationReadingPrinted = false
            translationNotice = "لا نص مقروء داخل التحديد."
            return
        }
        translateRequestID += 1
        let requestID = translateRequestID
        let background = page.background
        let pageSize = page.pageSize
        let docID = documentID
        let index = pageIndex
        translatedText = nil
        translateSourceText = nil
        translateAnchorRect = rect
        translationFailed = false
        translationNotice = nil
        translationReadingPrinted = true
        HiddenOCRRecognizer.ocrQueue.async {
            guard let cg = HiddenOCRRecognizer.renderForOCR(
                background: background, pageSize: pageSize) else {
                Task { @MainActor in
                    guard translateRequestID == requestID else { return }
                    translationReadingPrinted = false
                    translationNotice = "لا نص مقروء داخل التحديد."
                }
                return
            }
            HiddenOCRRecognizer.recognise(cgImage: cg) { lines in
                HiddenOCRStore.shared.store(lines, forKey: key)
                Task { @MainActor in
                    guard translateRequestID == requestID,
                          docID == documentID, index == pageIndex else {
                        return
                    }
                    translationReadingPrinted = false
                    let gathered = session.regionSelectionText(
                        rect: rect, documentID: docID, pageIndex: index)
                    if gathered.isEmpty {
                        translationNotice = "لا نص مقروء داخل التحديد."
                    } else {
                        startTranslation(gathered, anchorRect: rect)
                    }
                }
            }
        }
    }

    private func dismissTranslation() {
        translateRequestID += 1
        translateSourceText = nil
        translatedText = nil
        translateAnchorRect = nil
        translationFailed = false
        translationNotice = nil
        translationReadingPrinted = false
        translationDragLocation = nil
    }

    /// تحويل إحداثيات الشاشة العامة إلى إحداثيات الصفحة: أصل
    /// الصفحة المعروضة ومقياسها كما يحسبهما pageBody تماماً
    /// (ملاءمة العرض × الزوم، تمرير الصفحة الداخلي معطّل فالأصل
    /// أعلى المحرر، والتوسيط الأفقي من إطار المحرر العام).
    private func pageDisplayMapping(
        editorFrame: CGRect, availableSize: CGSize
    ) -> (origin: CGPoint, scale: CGFloat, pageRect: CGRect)? {
        guard let document = session.document(documentID),
              document.pages.indices.contains(pageIndex) else {
            return nil
        }
        let pageSize = document.pages[pageIndex].pageSize
        // الإطار المقاس فعلياً أدق: يشمل التمرير الخارجي بين
        // الصفحات وأي إزاحة من التخطيط المحيط.
        let measuredFrame = pageFrameBox.frame
        if measuredFrame.width > 1, pageSize.width > 0 {
            let measuredScale = measuredFrame.width / pageSize.width
            if measuredScale.isFinite, measuredScale > 0 {
                return (measuredFrame.origin, measuredScale,
                        pageSize.rect)
            }
        }
        let scale = PageMetrics.fitWidthScale(
            pageSize: pageSize, availableWidth: availableSize.width,
            horizontalPadding: horizontalPagePadding)
            * CGFloat(min(max(pageZoom, 0.4), 3))
        guard scale > 0, scale.isFinite else { return nil }
        let origin = CGPoint(
            x: editorFrame.minX
                + (availableSize.width - pageSize.width * scale) / 2,
            y: editorFrame.minY + verticalPagePadding)
        return (origin, scale, pageSize.rect)
    }

    /// إدراج الترجمة الحالية عند مركز نقطة صفحة (إفلات أو زر
    /// احتياطي): صندوق واحد وتراجع واحد، ثم إغلاق البطاقة
    /// وتحديد الصندوق الجديد إن كانت أداة التحديد فعالة.
    private func insertTranslation(atPagePoint point: CGPoint) {
        guard let translatedText,
              let rect = session.insertTranslatedText(
                translatedText, centeredAt: point,
                documentID: documentID, pageIndex: pageIndex)
        else { return }
        dismissTranslation()
        if tool == .select {
            committedSelectionRect = rect
            showRegionPalette = false
            refreshRegionSummary(rect: rect)
        }
        reportMessage("أُدرجت الترجمة في الصفحة.")
    }

    private func insertTranslationFallback() {
        if let anchor = translateAnchorRect {
            insertTranslation(atPagePoint: CGPoint(
                x: anchor.midX, y: anchor.maxY + 36))
        } else if let document = session.document(documentID),
                  document.pages.indices.contains(pageIndex) {
            let writable = document.pages[pageIndex].writableRect
            insertTranslation(atPagePoint: CGPoint(
                x: writable.midX, y: writable.midY))
        }
    }

    static func isMostlyArabic(_ text: String) -> Bool {
        let arabic = text.unicodeScalars.filter {
            (0x0600...0x06FF).contains($0.value)
        }.count
        let latin = text.unicodeScalars.filter {
            (0x41...0x5A).contains($0.value)
                || (0x61...0x7A).contains($0.value)
        }.count
        return arabic >= latin
    }

    /// بطاقة الترجمة السفلية: النص المترجم نفسه يُسحب منها
    /// بالإصبع أو القلم ويُفلت في أي موقع على الصفحة.
    @ViewBuilder
    private func translationCard(editorFrame: CGRect,
                                 availableSize: CGSize) -> some View {
        if translateSourceText != nil || translationReadingPrinted
            || translationNotice != nil {
            VStack(alignment: .leading, spacing: 8) {
                translationCardHeader
                translationCardText(editorFrame: editorFrame,
                                    availableSize: availableSize)
                translationCardButtons
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 640)
            .background(RoundedRectangle(cornerRadius: 16)
                .fill(Color(uiColor: .systemBackground))
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4))
            .padding(.horizontal, 12).padding(.bottom, 10)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var translationCardHeader: some View {
        HStack(spacing: 8) {
            Label("ترجمة", systemImage: "character.book.closed")
                .font(.headline)
            if let source = translateSourceText, !source.isEmpty {
                Text(Self.isMostlyArabic(source)
                     ? "عربي ← إنجليزي" : "إنجليزي ← عربي")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { dismissTranslation() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إغلاق الترجمة")
        }
    }

    @ViewBuilder
    private func translationCardText(editorFrame: CGRect,
                                     availableSize: CGSize) -> some View {
        if translationReadingPrinted {
            HStack(spacing: 10) {
                ProgressView()
                Text("جارٍ قراءة النص المطبوع…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let translatedText {
            let arabic = Self.isMostlyArabic(translatedText)
            VStack(alignment: .leading, spacing: 6) {
                Text(translatedText)
                    .font(.title3)
                    .lineLimit(8)
                    .environment(\.layoutDirection,
                                 arabic ? .rightToLeft : .leftToRight)
                    .frame(maxWidth: .infinity,
                           alignment: arabic ? .trailing : .leading)
                Label("اسحب النص المترجم وضعه في أي موقع على الصفحة",
                      systemImage: "hand.draw")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(PagesTheme.card,
                        in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .highPriorityGesture(
                translationDragGesture(editorFrame: editorFrame,
                                       availableSize: availableSize))
            .accessibilityLabel("النص المترجم، قابل للسحب إلى الصفحة")
        } else if translationFailed || translationNotice != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text(translationNotice
                     ?? "تعذّرت الترجمة على الجهاز.")
                    .foregroundStyle(.secondary)
                if let source = translateSourceText, !source.isEmpty {
                    Text(source)
                        .lineLimit(4)
                        .environment(
                            \.layoutDirection,
                            Self.isMostlyArabic(source)
                                ? .rightToLeft : .leftToRight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("جارٍ الترجمة…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var translationCardButtons: some View {
        HStack(spacing: 10) {
            Button { insertTranslationFallback() } label: {
                Label("إدراج في الصفحة", systemImage: "plus.square")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(PagesTheme.accent)
            .disabled(translatedText == nil)
            Button {
                UIPasteboard.general.string =
                    translatedText ?? translateSourceText
                reportMessage("نُسخ النص.")
            } label: {
                Label("نسخ", systemImage: "doc.on.doc")
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(PagesTheme.accent)
            .disabled(translatedText == nil
                      && (translateSourceText ?? "").isEmpty)
            Spacer()
        }
    }

    /// سحب الترجمة من البطاقة: معاينة تتبع الإصبع/القلم، والإفلات
    /// داخل الصفحة يُدرج الصندوق مركزه عند نقطة الإفلات بالضبط،
    /// والإفلات خارجها يلغي بلا أي تغيير.
    private func translationDragGesture(
        editorFrame: CGRect, availableSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                guard translatedText != nil else { return }
                translationDragLocation = value.location
            }
            .onEnded { value in
                translationDragLocation = nil
                guard translatedText != nil,
                      let mapping = pageDisplayMapping(
                        editorFrame: editorFrame,
                        availableSize: availableSize)
                else { return }
                let point = CGPoint(
                    x: (value.location.x - mapping.origin.x)
                        / mapping.scale,
                    y: (value.location.y - mapping.origin.y)
                        / mapping.scale)
                guard mapping.pageRect.insetBy(dx: -12, dy: -12)
                    .contains(point) else { return }
                insertTranslation(atPagePoint: point)
            }
    }

    /// معاينة النص المترجم أثناء سحبه، مركزها عند الإصبع/القلم
    /// نفسه فموضع الإفلات هو موضع الصندوق.
    @ViewBuilder
    private func translationDragPreview(editorFrame: CGRect) -> some View {
        if let location = translationDragLocation,
           let translatedText {
            Text(translatedText)
                .font(.body)
                .lineLimit(4)
                .environment(\.layoutDirection,
                             Self.isMostlyArabic(translatedText)
                                ? .rightToLeft : .leftToRight)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: 300)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(Color(uiColor: .systemBackground)
                        .opacity(0.92))
                    .shadow(color: .black.opacity(0.25),
                            radius: 8, y: 3))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(PagesTheme.selection, lineWidth: 1.5))
                .position(x: location.x - editorFrame.minX,
                          y: location.y - editorFrame.minY)
                .allowsHitTesting(false)
                .zIndex(2000)
        }
    }

    /// تجهيز الصفحتين المجاورتين قبل التقليب إليهما.
    private func prefetchAdjacentPages() {
        guard let document = session.document(documentID) else { return }
        for index in [pageIndex - 1, pageIndex + 1] where document.pages.indices.contains(index) {
            let page = document.pages[index]
            HiddenOCRRecognizer.prefetch(background: page.background, pageSize: page.pageSize)
        }
    }

    private func pageBody(page: BoardPageData, availableSize: CGSize) -> some View {
        let scale = PageMetrics.fitWidthScale(pageSize: page.pageSize, availableWidth: availableSize.width, horizontalPadding: horizontalPagePadding) * CGFloat(min(max(pageZoom, 0.4), 3))
        let displayedWidth = page.pageSize.width * scale
        let displayedHeight = page.pageSize.height * scale
        
        return ScrollView(.vertical, showsIndicators: false) {
            pageContainer(page: page, displayScale: scale)
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: page.pageSize.width, height: page.pageSize.height)
                .background(Color.white)
                .clipShape(Rectangle())
                .scaleEffect(scale, anchor: .top)
                .frame(width: displayedWidth, height: displayedHeight, alignment: .top)
                .onGeometryChange(for: CGRect.self,
                                  of: { $0.frame(in: .global) }) { frame in
                    pageFrameBox.frame = frame
                }
                .padding(.vertical, verticalPagePadding)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color.white)
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
        .scrollDisabled(true) // التمرير العمودي بين الصفحات يديره المحرر الخارجي
    }
    
    @ViewBuilder
    private func pageContainer(page: BoardPageData, displayScale: CGFloat) -> some View {
        // لا يوجد DragGesture هنا: السحب بالإصبع يمرّر الصفحة، والنقرة الواحدة فقط تبدأ الكتابة.
        pageLayers(page: page, displayScale: displayScale)
            .contentShape(Rectangle())
            .onTapGesture { location in handleTap(location: location, page: page) }
    }
    
    private func marginAndTapGesture(page: BoardPageData) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in handleMarginDragChanged(value: value, page: page) }
            .onEnded { value in
                let distance = hypot(value.translation.width, value.translation.height)
                if distance < 5 { handleTap(location: value.location, page: page) }
                else if activeMarginEdge != nil {
                    activeMarginEdge = nil; initialMargins = nil; showMarginGuides = false
                    // الهوامش محفوظة لكل ملف: نفس التغيير يُطبَّق على كل صفحات هذا الملف
                    if let current = session.document(documentID), current.pages.indices.contains(pageIndex) {
                        session.setMargins(current.pages[pageIndex].margins, documentID: documentID)
                    }
                    session.scheduleSave()
                }
            }
    }
    
    private func handleMarginDragChanged(value: DragGesture.Value, page: BoardPageData) {
        guard UserDefaults.standard.bool(forKey: "CivilBoard.DragMargins"), tool == .select else { return }
        let loc = value.startLocation
        let pageRect = page.pageSize.rect
        let threshold: CGFloat = 30
        
        if activeMarginEdge == nil && initialMargins == nil {
            if abs(loc.x - page.margins.left) < threshold { activeMarginEdge = .left }
            else if abs(loc.x - (pageRect.width - page.margins.right)) < threshold { activeMarginEdge = .right }
            else if abs(loc.y - page.margins.top) < threshold { activeMarginEdge = .top }
            else if abs(loc.y - (pageRect.height - page.margins.bottom)) < threshold { activeMarginEdge = .bottom }
            
            if activeMarginEdge != nil { initialMargins = page.margins; showMarginGuides = true }
        }
        
        if let edge = activeMarginEdge, let initial = initialMargins {
            var newMargins = initial
            switch edge {
            case .left: newMargins.left = max(10, min(initial.left + value.translation.width, pageRect.width * 0.8))
            case .right: newMargins.right = max(10, min(initial.right - value.translation.width, pageRect.width * 0.8))
            case .top: newMargins.top = max(10, min(initial.top + value.translation.height, pageRect.height * 0.8))
            case .bottom: newMargins.bottom = max(10, min(initial.bottom - value.translation.height, pageRect.height * 0.8))
            }
            if let di = session.documents.firstIndex(where: { $0.id == documentID }), session.documents[di].pages.indices.contains(pageIndex) {
                session.documents[di].pages[pageIndex].margins = newMargins
            }
        }
    }
    
    private func handleTap(location: CGPoint, page: BoardPageData) {
        onInteraction?()
        // أداة التحديد تمنع الكتابة: الكتابة بالكيبورد تتطلب إيقاف الأداة بالنقر عليها.
        if tool == .select { clearRegionSelection(); selectedImageIDs.removeAll(); return }
        guard tool == .none || tool == .mouse else { return }
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        guard writable.contains(location) else { return }
        
        // 1. البحث عن صندوق نص موجود
        for textItem in page.extras.texts where textItem.id != page.id && textItem.rect != writable {
            let used = (textItem.text as NSString).boundingRect(with: CGSize(width: textItem.rect.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: textItem.font], context: nil).height * page.lineSpacing
            if CGRect(x: textItem.rect.minX, y: textItem.rect.minY, width: textItem.rect.width, height: max(used, textItem.font.pointSize * page.lineSpacing)).contains(location) {
                activeTextId = textItem.id
                activeTextString = textItem.text
                onTextTap?(textItem.rect, textItem.id)
                selectedImageIDs.removeAll(); selectedVideoID = nil; clearRegionSelection(); currentAlignmentGuides = []; showMarginGuides = false
                return
            }
        }
        
        // 2. إنشاء نص جديد على السطر المطلوب
        guard let di = session.documents.firstIndex(where: { $0.id == documentID }),
              session.documents[di].pages.indices.contains(pageIndex) else { return }
        var texts = session.documents[di].pages[pageIndex].extras.texts
        let index: Int
        if let found = texts.firstIndex(where: { $0.id == page.id || $0.rect == writable }) {
            index = found
            texts[found].setRect(writable)
        } else {
            let isArabic = UserDefaults.standard.object(forKey: "CivilBoard.KeyboardArabic") as? Bool ?? true
            texts.append(BoardText(id: page.id, text: "", rect: writable, languageCode: isArabic ? "ar" : "en-US", fontSize: PageMetrics.fontSize))
            index = texts.count - 1
        }
        let body = texts[index]
        guard activeTextId != body.id else { return }
        CustomTextView.pendingPoint = CGPoint(x: location.x - writable.minX, y: location.y - writable.minY)
        session.documents[di].pages[pageIndex].extras.texts = texts
        activeTextId = body.id
        activeTextString = body.text
        onTextTap?(writable, body.id)
        
        selectedImageIDs.removeAll(); selectedVideoID = nil; clearRegionSelection(); currentAlignmentGuides = []; showMarginGuides = false
    }
    
    private func pageLayers(page: BoardPageData, displayScale: CGFloat) -> some View {
        ZStack {
            canvasLayer(page: page, displayScale: displayScale)
            textsLayer(page: page)
            imagesLayer(page: page)
            videosLayer(page: page)
            selectionLayer(page: page, displayScale: displayScale)
            // الأشكال تُنقر وتُحدَّد في كل الأدوات بما فيها أداة التحديد
            // نفسها (كان حجب اللمس فيها يخفي زر الحذف عن عمر)؛ سحب
            // جسمها معطّل في أداة التحديد وحدها حتى لا يسرق سحب المنطقة.
            shapesLayer(page: page, displayScale: displayScale)
            tablesLayer(page: page).allowsHitTesting(tool != .select)
            anchorsLayer(page: page).allowsHitTesting(tool != .select)
            guidesAndOverlaysLayer(page: page)
        }
        .frame(width: page.pageSize.width, height: page.pageSize.height)
        .coordinateSpace(name: BoardPageSpace.name)
        .contentShape(Rectangle())
        .onChange(of: page.extras.shapes.map(\.id)) { oldIDs, newIDs in
            // شكل أُدرج/كُرّر للتو في هذه الصفحة: يُحدَّد فوراً فيظهر
            // شريط إجراءاته وزر حذفه دون أن يبحث عنه عمر. تبديل
            // الصفحة لا يطابق شرط الاحتواء فلا تحديد وهمي.
            guard isActivePage, Set(oldIDs).isSubset(of: Set(newIDs)) else { return }
            let added = newIDs.filter { !oldIDs.contains($0) }
            if added.count == 1, let newID = added.first {
                selectedShapeID = newID
                selectedVideoID = nil
                selectedImageIDs.removeAll()
            }
        }
    }

    @ViewBuilder
    private func canvasLayer(page: BoardPageData, displayScale: CGFloat) -> some View {
            BoardCanvasRepresentable(
                drawingData: page.drawingData, extras: page.extras, pageSize: page.pageSize,
                pageBackground: page.background, showsWritingGuides: page.showsWritingGuides,
                margins: page.margins, guides: page.guides, lineSpacing: page.lineSpacing,
                showsMarginGuides: showMarginGuides, displayScale: displayScale, template: page.template,
                pageNumberLabel: session.document(documentID)?.pageNumbering.label(pageIndex: pageIndex),
                tool: tool, inkColor: penColor, highlighterColor: highlighterColor,
                highlighterWidth: highlighterWidth, eraserSide: max(highlighterWidth, 18),
                eraseHighlighterWithEraser: eraseHighlighterWithEraser, fingerDrawing: fingerDrawing,
                shapeRecognitionEnabled: shapeRecognitionEnabled, handwritingEnabled: handwritingEnabled,
                recognitionLanguage: recognitionLanguage,
                onDrawingDataChange: { data, recordUndo in
                    onInteraction?()
                    session.replaceDrawingData(documentID: documentID, pageIndex: pageIndex,
                                               drawingData: data, recordUndo: recordUndo)
                },
                onExtrasChange: { extras, recordUndo in
                    onInteraction?()
                    session.replaceExtras(documentID: documentID, pageIndex: pageIndex,
                                          extras: extras, recordUndo: recordUndo)
                },
                onPageUndoSnapshot: { beforeExtras, beforeDrawingData, afterDrawingData in
                    session.recordPageEditSnapshot(documentID: documentID, pageIndex: pageIndex,
                                                   beforeExtras: beforeExtras,
                                                   beforeDrawingData: beforeDrawingData,
                                                   afterDrawingData: afterDrawingData,
                                                   actionName: "ممحاة")
                },
                onRecognizedText: { text, point in insertRecognizedText(text, at: point, page: page) },
                inkWhileTyping: activeTextId != nil,
                onSelectionDrag: { start, current, ended in handleSelectionDrag(start: start, current: current, ended: ended, page: page) },
                onTranslateRequest: { text in startTranslation(text) }
            )
            
    }

    @ViewBuilder
    private func textsLayer(page: BoardPageData) -> some View {
            ForEach(page.extras.texts) { textItem in
                if activeTextId == textItem.id {
                    CustomUITextView(text: $activeTextString, font: textItem.font, alignment: textItem.textAlignment, isFirstResponder: true, lineSpacing: page.lineSpacing, passPencil: handwritingEnabled, onBlankLongPress: blankLongPressHandler(for: textItem), styleRuns: textItem.styleRuns, onStyleRunsChange: { runs in session.updateTextStyleRuns(id: textItem.id, runs: runs, documentID: documentID, pageIndex: pageIndex) }, paragraphStyles: textItem.paragraphStyles, onParagraphStylesChange: { styles in session.updateTextParagraphStyles(id: textItem.id, styles: styles, documentID: documentID, pageIndex: pageIndex) })
                        .frame(width: textItem.rect.width, height: textItem.rect.height)
                        .position(x: textItem.rect.midX, y: textItem.rect.midY)
                        .onChange(of: activeTextString) { _, newValue in session.updateText(id: textItem.id, text: newValue, documentID: documentID, pageIndex: pageIndex) }
                        .zIndex(10)
                } else {
                    Text(textItem.text)
                        .font(Font(textItem.font))
                        .foregroundStyle(Color.black)
                        .multilineTextAlignment(TextAlignment(textItem.alignment))
                        .frame(width: textItem.rect.width, height: textItem.rect.height, alignment: Alignment(textItem.alignment))
                        .environment(\.layoutDirection, textItem.isArabic ? .rightToLeft : .leftToRight)
                        .position(x: textItem.rect.midX, y: textItem.rect.midY)
                        .allowsHitTesting(false)
                        .opacity(0)
                }
            }
            
    }

    @ViewBuilder
    private func imagesLayer(page: BoardPageData) -> some View {
            ForEach(page.extras.images) { boardImage in
                InteractiveBoardImageView(image: boardImage, selected: selectedImageIDs.contains(boardImage.id), editable: imagesInteractive, onSelect: { guard imagesInteractive else { return }; selectedImageIDs = [boardImage.id]; selectedVideoID = nil; selectedTableID = nil; clearRegionSelection() }, onCommit: { rect, committing in
                    let area = page.writableRect
                    // التحجيم من مقبض الزاوية السفلية: تغيّر الحجم يعني أن
                    // الحافتين اليمنى والسفلى وحدهما تلتصقان، والأصل ثابت.
                    let resizing = abs(rect.width - boardImage.rect.width) > 0.01
                        || abs(rect.height - boardImage.rect.height) > 0.01
                    let (snapped, guides) = snapRect(rect, page: page, excludeID: boardImage.id,
                                                     movingEdges: resizing ? [.right, .bottom] : [],
                                                     minimumSize: CGSize(width: minimumImageSide, height: minimumImageSide))
                    let constrained = constrainedImageRect(snapped, area: area)
                    // خطوط الهوامش/الإرشاد تظهر فقط أثناء السحب والقرب، وتختفي عند الإفلات.
                    let nearMargin = [constrained.minX - area.minX, constrained.maxX - area.maxX,
                                      constrained.minY - area.minY, constrained.maxY - area.maxY]
                        .contains { abs($0) < 8 }
                    showMarginGuides = !committing && nearMargin && page.guides.showEdgeGuides
                    let keptSnap = abs(constrained.minX - snapped.minX) < 0.5
                        && abs(constrained.minY - snapped.minY) < 0.5
                        && abs(constrained.width - snapped.width) < 0.5
                        && abs(constrained.height - snapped.height) < 0.5
                    currentAlignmentGuides = (committing || !keptSnap) ? [] : guides
                    session.updateImage(boardImage.id, rect: constrained, documentID: documentID, pageIndex: pageIndex, committing: committing)
                }, onRotationChange: { rotation, committing in session.updateImageRotation(boardImage.id, rotation: rotation, documentID: documentID, pageIndex: pageIndex, committing: committing) })
                .zIndex(Double(page.extras.images.firstIndex(where: { $0.id == boardImage.id }) ?? 0))
                .allowsHitTesting(imagesInteractive)
            }
            
    }

    @ViewBuilder
    private func videosLayer(page: BoardPageData) -> some View {
            // فيديو مضمّن مثل Pages: المشغّل وإدارته (بما فيها بقاؤه مشغَّلاً
            // عند التمرير والمشغّل المصغّر) داخل InteractiveBoardVideoView؛
            // هنا التحديد والالتصاق والحفظ والحذف فقط، ولا إيقاف عند الاختفاء.
            ForEach(page.extras.videos) { video in
                InteractiveBoardVideoView(
                    video: video,
                    selected: selectedVideoID == video.id,
                    editable: imagesInteractive,
                    onSelect: {
                        guard imagesInteractive else { return }
                        selectedVideoID = video.id
                        selectedImageIDs.removeAll()
                        selectedShapeID = nil
                        selectedTableID = nil
                        clearRegionSelection()
                    },
                    onCommit: { rect, committing in
                        let resizing = abs(rect.width - video.rect.width) > 0.01
                            || abs(rect.height - video.rect.height) > 0.01
                        let (snapped, guides) = snapRect(rect, page: page, excludeID: video.id,
                                                         movingEdges: resizing ? [.right, .bottom] : [],
                                                         minimumSize: CGSize(width: 48, height: 36))
                        currentAlignmentGuides = committing ? [] : guides
                        if committing { showMarginGuides = false }
                        session.updateVideo(id: video.id, rect: snapped,
                                            documentID: documentID, pageIndex: pageIndex,
                                            committing: committing)
                    },
                    onDelete: {
                        BoardVideoPlaybackCenter.shared.stop(videoID: video.id)
                        if selectedVideoID == video.id { selectedVideoID = nil }
                        currentAlignmentGuides = []
                        session.deleteVideo(id: video.id, documentID: documentID, pageIndex: pageIndex)
                    })
                .zIndex(selectedVideoID == video.id ? 936 : 935)
                // في أداة التحديد لا يعترض الفيديو سحب المنطقة فوقه؛
                // يدخل التحديد الشامل بمحتواه ويتحرك/يتحجّم معه.
                .allowsHitTesting(tool != .select)
            }

    }

    @ViewBuilder
    private func selectionLayer(page: BoardPageData, displayScale: CGFloat) -> some View {
            if let rect = liveSelectionRect {
                Rectangle().fill(PagesTheme.selection.opacity(0.12)).overlay(Rectangle().stroke(PagesTheme.selection, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
            }

            if let rect = committedSelectionRect, tool == .select, liveSelectionRect == nil {
                // تحديد شامل مثل Pages: سحب الجسم ينقل كل ما داخل
                // المنطقة معاً حياً (حبر/نص/صور/أشكال/جداول/فيديو)،
                // والمقابض الزرقاء الثمانية تحجّم المحتوى تناسبياً،
                // والحفظ/التراجع خطوة واحدة عند الإفلات.
                Rectangle().fill(PagesTheme.selection.opacity(0.10))
                    .overlay(Rectangle().stroke(PagesTheme.selection, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { value in
                            updateRegionMove(translation: value.translation, page: page)
                        }
                        .onEnded { value in
                            updateRegionMove(translation: value.translation, page: page)
                            endRegionTransform(actionName: "نقل التحديد", page: page)
                        })
                    .zIndex(900)
                ForEach(0..<8, id: \.self) { handle in
                    let fraction = Self.shapeHandleFractions[handle]
                    SelectionHandleView(displayScale: displayScale)
                        .contentShape(Rectangle())
                        .position(x: rect.minX + fraction.0 * rect.width,
                                  y: rect.minY + fraction.1 * rect.height)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named(BoardPageSpace.name))
                                .onChanged { value in
                                    updateRegionResize(handle: handle, translation: value.translation, page: page)
                                }
                                .onEnded { value in
                                    updateRegionResize(handle: handle, translation: value.translation, page: page)
                                    endRegionTransform(actionName: "تحجيم التحديد", page: page)
                                })
                        .accessibilityLabel("مقبض تحجيم التحديد")
                        .zIndex(1002)
                }
                if regionBaseline == nil {
                    let barHalfHeight: CGFloat = showRegionPalette ? 54 : 30
                    let barY = SelectionChromeLayout.actionBarCenterY(
                        selection: rect, pageHeight: page.pageSize.height,
                        barHeight: barHalfHeight * 2)
                    let barHalfWidth = min(246, max(page.pageSize.width / 2 - 8, 60))
                    regionActionBar(rect: rect, page: page)
                        .position(x: min(max(rect.midX, barHalfWidth), max(page.pageSize.width - barHalfWidth, barHalfWidth)),
                                  y: max(barY, barHalfHeight + 4))
                        .zIndex(1001)
                }
            }


    }

    /// إلغاء التحديد الشامل وكل حالته المرافقة.
    private func clearRegionSelection() {
        committedSelectionRect = nil
        regionBaseline = nil
        regionSummary = nil
        showRegionPalette = false
    }

    private func refreshRegionSummary(rect: CGRect) {
        regionSummary = session.regionSelectionSummary(
            rect: rect, documentID: documentID, pageIndex: pageIndex)
    }

    private func refreshRegionSummaryForCurrentPage() {
        guard let rect = committedSelectionRect else { return }
        refreshRegionSummary(rect: rect)
    }

    private func beginRegionTransform() -> RegionSelectionBaseline? {
        if let regionBaseline { return regionBaseline }
        guard let rect = committedSelectionRect,
              let baseline = session.regionSelectionBaseline(
                rect: rect, documentID: documentID, pageIndex: pageIndex)
        else { return nil }
        regionBaseline = baseline
        showRegionPalette = false
        return baseline
    }

    /// نقل التحديد الشامل حياً: تقييد بالصفحة وبقاء الجدول داخل
    /// الهامش، والتصاق وإرشاد أصفر عند القرب فقط.
    private func updateRegionMove(translation: CGSize, page: BoardPageData) {
        guard let baseline = beginRegionTransform() else { return }
        let proposed = baseline.rect.offsetBy(dx: translation.width,
                                              dy: translation.height)
        let clamped = session.regionSelectionClampedMoveRect(
            baseline: baseline, proposed: proposed)
        let snapped = session.regionSelectionSnappedRect(
            proposed: clamped, baseline: baseline, movingEdges: [])
        let final = session.regionSelectionClampedMoveRect(
            baseline: baseline, proposed: snapped.rect)
        applyRegionGuides(snapped: snapped, final: final, page: page)
        committedSelectionRect = final
        session.regionSelectionApplyLive(baseline: baseline, to: final)
    }

    /// تحجيم التحديد الشامل من أي مقبض: الجهة المقابلة ثابتة
    /// (مع انعكاس سلس عند التجاوز) وحد أدنى ٢٤، والمحتوى يتحجّم
    /// تناسبياً مع المستطيل.
    private func updateRegionResize(handle: Int, translation: CGSize,
                                    page: BoardPageData) {
        guard let baseline = beginRegionTransform() else { return }
        let raw = resizedShapeRect(baseline.rect, handle: handle,
                                   translation: translation)
        let edges = shapeSnapEdges(handle: handle, original: baseline.rect,
                                   translation: translation)
        var movingEdges: Set<RegionSelectionEdge> = []
        if edges.contains(.left) { movingEdges.insert(.left) }
        if edges.contains(.right) { movingEdges.insert(.right) }
        if edges.contains(.top) { movingEdges.insert(.top) }
        if edges.contains(.bottom) { movingEdges.insert(.bottom) }
        let snapped = session.regionSelectionSnappedRect(
            proposed: raw, baseline: baseline, movingEdges: movingEdges)
        let final = session.regionSelectionClampedResizeRect(
            baseline: baseline, proposed: snapped.rect)
        applyRegionGuides(snapped: snapped, final: final, page: page)
        committedSelectionRect = final
        session.regionSelectionApplyLive(baseline: baseline, to: final)
    }

    private func applyRegionGuides(
        snapped: (rect: CGRect, verticalGuides: [CGFloat],
                  horizontalGuides: [CGFloat]),
        final: CGRect, page: BoardPageData
    ) {
        let keptSnap = abs(final.minX - snapped.rect.minX) < 0.5
            && abs(final.minY - snapped.rect.minY) < 0.5
            && abs(final.width - snapped.rect.width) < 0.5
            && abs(final.height - snapped.rect.height) < 0.5
        currentAlignmentGuides = keptSnap
            ? snapped.verticalGuides.map { AlignmentGuide.vertical(x: $0) }
                + snapped.horizontalGuides.map { AlignmentGuide.horizontal(y: $0) }
            : []
        updateMarginGuides(for: final, page: page)
    }

    /// خطوط الهامش تظهر فقط أثناء السحب وعند القرب من الحافة.
    private func updateMarginGuides(for rect: CGRect,
                                    page: BoardPageData) {
        let writable = page.writableRect
        let nearMargin = [rect.minX - writable.minX,
                          rect.maxX - writable.maxX,
                          rect.minY - writable.minY,
                          rect.maxY - writable.maxY]
            .contains { abs($0) < 8 }
        showMarginGuides = nearMargin && page.guides.showEdgeGuides
    }

    private func endRegionTransform(actionName: String, page: BoardPageData) {
        guard let baseline = regionBaseline else { return }
        session.regionSelectionFinish(baseline: baseline,
                                     actionName: actionName)
        regionBaseline = nil
        currentAlignmentGuides = []
        showMarginGuides = false
        if let rect = committedSelectionRect {
            refreshRegionSummary(rect: rect)
        }
    }

    @ViewBuilder
    private func shapesLayer(page: BoardPageData, displayScale: CGFloat) -> some View {
            // أشكال هندسية مثل Pages: نقرة للتحديد، ٨ مقابض (زوايا +
            // منتصفات أضلاع) للتحجيم الحي، سحب الجسم للتحريك.
            ForEach(page.extras.shapes) { shape in
                let drag = objectDragOffsets[shape.id] ?? .zero
                let baseRect = shapeLiveRects[shape.id] ?? shape.rect
                let liveRect = baseRect.offsetBy(dx: drag.width, dy: drag.height)
                let isSelected = selectedShapeID == shape.id
                BoardShapeView(shape: shape)
                    .frame(width: liveRect.width, height: liveRect.height)
                    .overlay {
                        if isSelected {
                            GeometryReader { geo in
                                ZStack {
                                    Rectangle().stroke(PagesTheme.selection,
                                                       style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                                    ForEach(0..<8, id: \.self) { handle in
                                        let fraction = Self.shapeHandleFractions[handle]
                                        SelectionHandleView(displayScale: displayScale)
                                            .contentShape(Rectangle())
                                            .position(x: fraction.0 * geo.size.width,
                                                      y: fraction.1 * geo.size.height)
                                            .highPriorityGesture(
                                                DragGesture(minimumDistance: 1,
                                                            coordinateSpace: .named(BoardPageSpace.name))
                                                    .onChanged { value in
                                                        let raw = resizedShapeRect(
                                                            shape.rect, handle: handle,
                                                            translation: value.translation)
                                                        let (snapped, guides) = snapRect(
                                                            raw, page: page, excludeID: shape.id,
                                                            movingEdges: shapeSnapEdges(handle: handle,
                                                                                        original: shape.rect,
                                                                                        translation: value.translation),
                                                            minimumSize: CGSize(width: 24, height: 24))
                                                        shapeLiveRects[shape.id] = snapped
                                                        currentAlignmentGuides = guides
                                                        updateMarginGuides(for: snapped, page: page)
                                                    }
                                                    .onEnded { value in
                                                        let raw = resizedShapeRect(
                                                            shape.rect, handle: handle,
                                                            translation: value.translation)
                                                        let (snapped, _) = snapRect(
                                                            raw, page: page, excludeID: shape.id,
                                                            movingEdges: shapeSnapEdges(handle: handle,
                                                                                        original: shape.rect,
                                                                                        translation: value.translation),
                                                            minimumSize: CGSize(width: 24, height: 24))
                                                        shapeLiveRects[shape.id] = nil
                                                        currentAlignmentGuides = []
                                                        showMarginGuides = false
                                                        session.updateShape(id: shape.id, rect: snapped,
                                                                            documentID: documentID,
                                                                            pageIndex: pageIndex)
                                                    })
                                    }
                                }
                            }
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            deleteXButton {
                                session.deleteShape(id: shape.id, documentID: documentID, pageIndex: pageIndex)
                                selectedShapeID = nil
                            }
                                .offset(x: 12, y: -12)
                        }
                    }
                    .contentShape(Rectangle())
                    .position(x: liveRect.midX, y: liveRect.midY)
                    .onTapGesture {
                        selectedShapeID = shape.id
                        selectedVideoID = nil
                        selectedTableID = nil
                        selectedImageIDs.removeAll()
                        clearRegionSelection()
                    }
                    .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { value in
                            selectedShapeID = shape.id
                            let raw = shape.rect.offsetBy(dx: value.translation.width, dy: value.translation.height)
                            let (snapped, guides) = snapRect(raw, page: page, excludeID: shape.id)
                            objectDragOffsets[shape.id] = CGSize(width: snapped.minX - shape.rect.minX,
                                                                 height: snapped.minY - shape.rect.minY)
                            currentAlignmentGuides = guides
                            updateMarginGuides(for: snapped, page: page)
                        }
                        .onEnded { value in
                            let raw = shape.rect.offsetBy(dx: value.translation.width, dy: value.translation.height)
                            let (snapped, _) = snapRect(raw, page: page, excludeID: shape.id)
                            objectDragOffsets[shape.id] = nil
                            currentAlignmentGuides = []
                            showMarginGuides = false
                            session.updateShape(id: shape.id, rect: snapped, documentID: documentID, pageIndex: pageIndex)
                        }, including: tool == .select ? .none : .all)
                    .contextMenu {
                        Button {
                            if let newID = session.shapeDuplicate(id: shape.id, documentID: documentID, pageIndex: pageIndex) {
                                selectedShapeID = newID
                            }
                        } label: { Label("تكرار الشكل", systemImage: "doc.on.doc") }
                        Button(role: .destructive) {
                            session.deleteShape(id: shape.id, documentID: documentID, pageIndex: pageIndex)
                            selectedShapeID = nil
                        } label: { Label("حذف الشكل", systemImage: "trash") }
                    }
                    .zIndex(isSelected ? 950 : 940)
            }
            
    }

    @ViewBuilder
    private func tablesLayer(page: BoardPageData) -> some View {
        // جدول Pages طبق الأصل: عرض كامل من الهامش للهامش دائماً،
        // يُدرج داخل تدفق النص (الأسطر الفارغة قبله تدفعه لأسفل)،
        // وعند تحديده تظهر حروف الأعمدة فوقه وأرقام الصفوف يمينه
        // ومقابض الصفوف/الأعمدة بعدّاد برتقالي حي وشريط سياقي أسفله.
        ForEach(page.extras.tables) { table in
            tableItemView(table: table, page: page)
        }
        .onChange(of: page.extras.tables.map(\.id)) { oldIDs, newIDs in
            // جدول جديد (إدراج/لصق/تراجع حذف) يُحدَّد فوراً مثل
            // Pages فتظهر ترويساته ومقابضه وشريطه السياقي مباشرة.
            let added = newIDs.filter { !oldIDs.contains($0) }
            if added.count == 1, newIDs.count == oldIDs.count + 1 {
                selectedTableID = added[0]
            } else if let selectedTableID,
                      !newIDs.contains(selectedTableID) {
                self.selectedTableID = nil
            }
        }
    }

    private func tableItemView(table: BoardTableObject, page: BoardPageData) -> some View {
        let writable = page.writableRect
        let preview = tableLivePreviews[table.id]
        let liveTable = preview ?? table
        // العرض دائماً كامل من الهامش للهامش: الجدول القديم الأضيق
        // يُعرض ممدوداً فوراً دون مسّ محتواه، والسحب عمودي فقط.
        let baseRect = table.fullWidthRect(writable: writable)
        let liveRect: CGRect
        if let preview {
            liveRect = preview.fullWidthRect(writable: writable)
        } else {
            let dragY = objectDragOffsets[table.id]?.height ?? 0
            let resizeH = objectResizeOffsets[table.id]?.height ?? 0
            liveRect = constrainedTableRect(
                CGRect(x: writable.minX, y: baseRect.minY + dragY,
                       width: writable.width,
                       height: baseRect.height + resizeH),
                writable: writable)
        }
        let isSelected = selectedTableID == table.id
            || editingCellTableID == table.id || preview != nil
        let barAbove = liveRect.maxY + 64 > page.pageSize.height - 2
        let layout = TableChromeLayout(liveRect: liveRect, barAbove: barAbove)
        return ZStack(alignment: .topLeading) {
            tableBodyView(table: table, liveTable: liveTable, page: page,
                          layout: layout, isSelected: isSelected)
            if isSelected {
                tableHeadersView(liveTable: liveTable, layout: layout)
                columnCountHandle(table: table, page: page, layout: layout)
                rowCountHandle(table: table, page: page, layout: layout)
                tableHeightHandle(table: table, page: page,
                                  writable: writable, layout: layout)
                if editingCellTableID != table.id {
                    tableContextBar(table: table, page: page, layout: layout)
                }
                if let badge = tableColumnBadges[table.id] {
                    tableCountBadge(badge)
                        .position(x: 42, y: layout.topExtra + 42)
                }
                if let badge = tableRowBadges[table.id] {
                    tableCountBadge(badge)
                        .position(x: layout.side + liveRect.width - 4,
                                  y: layout.topExtra + liveRect.height - 44)
                }
            }
        }
        .frame(width: layout.containerWidth, height: layout.containerHeight)
        .position(x: layout.origin.x + layout.containerWidth / 2,
                  y: layout.origin.y + layout.containerHeight / 2)
        .zIndex(isSelected ? 960 : 945)
    }

    /// جسم الجدول نفسه: نقرة أولى تحدّده (ترويسات ومقابض وشريط)،
    /// ونقرة خلية وهو محدد تحرّرها بالكيبورد مثل Pages.
    private func tableBodyView(table: BoardTableObject,
                               liveTable: BoardTableObject,
                               page: BoardPageData,
                               layout: TableChromeLayout,
                               isSelected: Bool) -> some View {
        let fractionsHandler: (([CGFloat], [CGFloat]) -> Void)? =
            isSelected ? { cols, rows in
                var updated = table
                updated.columnFractions = cols
                updated.rowFractions = rows
                session.updateTable(updated, documentID: documentID,
                                    pageIndex: pageIndex)
            } : nil
        return BoardTableView(
            table: liveTable,
            editingRow: editingCellTableID == table.id ? editingCellRow : nil,
            editingCol: editingCellTableID == table.id ? editingCellCol : nil,
            editingDraft: cellDraft,
            onTapCell: { row, col in
                handleTableTap(table: table, row: row, col: col, page: page)
            },
            // مقابض حدود الصفوف/الأعمدة عند التحديد فقط حتى لا
            // تسرق نقرات الخلايا والجدول غير محدد.
            onCommitFractions: fractionsHandler)
            .frame(width: layout.liveRect.width,
                   height: layout.liveRect.height)
            .overlay {
                if isSelected {
                    Rectangle().stroke(PagesTheme.selection, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .position(layout.tableCenter)
            .onLongPressGesture { openTableEditor(table: table, page: page) }
            .gesture(tableBodyDragGesture(table: table, page: page,
                                          writable: page.writableRect))
            .contextMenu {
                Button { openTableEditor(table: table, page: page) } label: {
                    Label("التنسيق وصور الخلايا", systemImage: "tablecells")
                }
                Button {
                    if session.copyTable(id: table.id, documentID: documentID,
                                         pageIndex: pageIndex) {
                        reportMessage("نُسخ الجدول.")
                    }
                } label: { Label("نسخ الجدول", systemImage: "doc.on.doc") }
                if session.regionSelectionClipboardAvailable {
                    Button {
                        _ = session.regionSelectionPaste(
                            documentID: documentID, pageIndex: pageIndex)
                    } label: {
                        Label("لصق", systemImage: "doc.on.clipboard")
                    }
                }
                Button(role: .destructive) {
                    deleteTable(table)
                } label: { Label("حذف الجدول", systemImage: "trash") }
            }
    }

    private func handleTableTap(table: BoardTableObject, row: Int, col: Int,
                                page: BoardPageData) {
        if selectedTableID == table.id || editingCellTableID == table.id {
            beginCellEditing(table: table, row: row, col: col, page: page)
            return
        }
        if activeTextId != nil { onDoneEditing?() }
        selectedTableID = table.id
        selectedShapeID = nil
        selectedVideoID = nil
        selectedImageIDs.removeAll()
        clearRegionSelection()
    }

    private func openTableEditor(table: BoardTableObject, page: BoardPageData) {
        finishCellEditing()
        selectedTableID = table.id
        // المحرر يرى العرض الكامل أيضاً حتى لو كان المحفوظ قديماً أضيق.
        var copy = table
        copy.stretchToMargins(page.writableRect)
        editingTable = copy
    }

    private func deleteTable(_ table: BoardTableObject) {
        if editingCellTableID == table.id { finishCellEditing() }
        tableLivePreviews[table.id] = nil
        tableRowBadges[table.id] = nil
        tableColumnBadges[table.id] = nil
        if selectedTableID == table.id { selectedTableID = nil }
        session.deleteTable(id: table.id, documentID: documentID,
                            pageIndex: pageIndex)
    }

    /// ترويسات Pages عند التحديد: حروف الأعمدة A B C فوق الجدول
    /// (A يميناً في RTL) وأرقام الصفوف 1.. يمينه، بشريط رمادي فاتح.
    /// غير قابلة للمس؛ العدد يتبع المعاينة الحية أثناء سحب المقابض.
    private func tableHeadersView(liveTable: BoardTableObject,
                                  layout: TableChromeLayout) -> some View {
        let width = layout.liveRect.width
        let height = layout.liveRect.height
        let colX = cumulativePoints(liveTable.resolvedColumnFractions,
                                    total: width)
        let rowY = cumulativePoints(liveTable.resolvedRowFractions,
                                    total: height)
        let strip = Color(uiColor: .systemGray6)
        let line = Color.gray.opacity(0.35)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(strip)
                .overlay(Rectangle().stroke(line, lineWidth: 0.5))
                .frame(width: width, height: layout.lettersHeight)
                .position(x: layout.side + width / 2,
                          y: layout.topExtra - layout.lettersHeight / 2)
            ForEach(0..<liveTable.columnCount, id: \.self) { col in
                Text(tableColumnLetter(col))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gray)
                    .position(x: layout.side + width
                              - (colX[col] + colX[col + 1]) / 2,
                              y: layout.topExtra - layout.lettersHeight / 2)
            }
            ForEach(0...liveTable.columnCount, id: \.self) { col in
                Rectangle().fill(line)
                    .frame(width: 0.5, height: layout.lettersHeight)
                    .position(x: layout.side + width - colX[col],
                              y: layout.topExtra - layout.lettersHeight / 2)
            }
            Rectangle().fill(strip)
                .overlay(Rectangle().stroke(line, lineWidth: 0.5))
                .frame(width: 26, height: height)
                .position(x: layout.side + width + 13,
                          y: layout.topExtra + height / 2)
            ForEach(0..<liveTable.rowCount, id: \.self) { row in
                Text("\(row + 1)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gray)
                    .position(x: layout.side + width + 13,
                              y: layout.topExtra
                              + (rowY[row] + rowY[row + 1]) / 2)
            }
            ForEach(0...liveTable.rowCount, id: \.self) { row in
                Rectangle().fill(line)
                    .frame(width: 26, height: 0.5)
                    .position(x: layout.side + width + 13,
                              y: layout.topExtra + rowY[row])
            }
        }
        .allowsHitTesting(false)
    }

    private func cumulativePoints(_ fractions: [CGFloat],
                                  total: CGFloat) -> [CGFloat] {
        var points: [CGFloat] = [0]
        for fraction in fractions {
            points.append(points[points.count - 1] + fraction * total)
        }
        if points.count > 1 { points[points.count - 1] = total }
        return points
    }

    private func tableColumnLetter(_ col: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return (col >= 0 && col < letters.count)
            ? String(letters[col]) : "\(col + 1)"
    }

    /// الشريط السياقي الصغير أسفل الجدول مثل Pages تماماً:
    /// قص | نسخ | حذف | التنسيق (وإلغاء تحديد)، لا زر علوي أبداً.
    /// إن ضاق أسفل الصفحة يظهر فوق الترويسة بدل الخروج عنها.
    private func tableContextBar(table: BoardTableObject,
                                 page: BoardPageData,
                                 layout: TableChromeLayout) -> some View {
        HStack(spacing: 0) {
            tableBarButton(title: "قص", systemImage: "scissors",
                           color: .primary) {
                finishCellEditing()
                if session.cutTable(id: table.id, documentID: documentID,
                                    pageIndex: pageIndex) {
                    selectedTableID = nil
                    reportMessage("قُصّ الجدول. الصقه بالضغط المطوّل على جدول أو من تحديد المنطقة.")
                }
            }
            Divider().frame(height: 24)
            tableBarButton(title: "نسخ", systemImage: "doc.on.doc",
                           color: .primary) {
                if session.copyTable(id: table.id, documentID: documentID,
                                     pageIndex: pageIndex) {
                    reportMessage("نُسخ الجدول.")
                }
            }
            Divider().frame(height: 24)
            tableBarButton(title: "حذف", systemImage: "trash",
                           color: .red) {
                deleteTable(table)
            }
            Divider().frame(height: 24)
            tableBarButton(title: "التنسيق",
                           systemImage: "slider.horizontal.3",
                           color: .primary) {
                openTableEditor(table: table, page: page)
            }
            Divider().frame(height: 24)
            Button {
                finishCellEditing()
                selectedTableID = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إلغاء تحديد الجدول")
        }
        .environment(\.layoutDirection, .rightToLeft)
        .background(Capsule().fill(Color(uiColor: .systemBackground))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3))
        .overlay(Capsule().stroke(Color.gray.opacity(0.25), lineWidth: 0.5))
        .position(x: layout.side + layout.liveRect.width / 2,
                  y: layout.barAbove
                      ? layout.barArea / 2 + 4
                      : layout.topExtra + layout.liveRect.height
                          + layout.barArea / 2 + 6)
    }

    private func tableBarButton(title: String, systemImage: String,
                                color: Color,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: 13))
                Text(title).font(.system(size: 15))
            }
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .frame(minWidth: 64, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// مقبض عدد الصفوف أسفل أرقام الصفوف يميناً مثل Pages:
    /// منطقة لمس 44×44، سحب لأسفل/لأعلى يزيد/ينقص الصفوف حياً
    /// بعدّاد برتقالي، والارتفاع يتكيف والعرض الكامل ثابت.
    private func rowCountHandle(table: BoardTableObject,
                                page: BoardPageData,
                                layout: TableChromeLayout) -> some View {
        tableHandleIcon(systemImage: "line.3.horizontal")
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(x: layout.side + layout.liveRect.width + 22,
                      y: layout.barAbove
                          ? layout.topExtra + layout.liveRect.height - 22
                          : layout.topExtra + layout.liveRect.height + 22)
            .accessibilityLabel("زيادة أو إنقاص الصفوف")
            .highPriorityGesture(DragGesture(
                minimumDistance: 2,
                coordinateSpace: .named(BoardPageSpace.name))
                .onChanged { value in
                    if editingCellTableID == table.id { finishCellEditing() }
                    selectedTableID = table.id
                    let live = tableCountPreview(
                        table: table, page: page,
                        translation: value.translation, rows: true)
                    tableLivePreviews[table.id] = live
                    tableRowBadges[table.id] = live.rowCount
                    currentAlignmentGuides = []
                }
                .onEnded { value in
                    let live = tableCountPreview(
                        table: table, page: page,
                        translation: value.translation, rows: true)
                    tableLivePreviews[table.id] = nil
                    tableRowBadges[table.id] = nil
                    if live != table {
                        session.updateTable(live, documentID: documentID,
                                            pageIndex: pageIndex)
                    }
                })
    }

    /// مقبض عدد الأعمدة عند طرف شريط الحروف يساراً مثل Pages:
    /// منطقة لمس 44×44، سحب لليسار يزيد الأعمدة ولليمين ينقصها
    /// حياً بعدّاد برتقالي، والعرض يبقى كاملاً من الهامش للهامش
    /// أبداً لا يصغر؛ الخلايا وحدها تتوزع بالتساوي على العرض.
    private func columnCountHandle(table: BoardTableObject,
                                   page: BoardPageData,
                                   layout: TableChromeLayout) -> some View {
        tableHandleIcon(systemImage: "chevron.left.chevron.right")
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(x: 22,
                      y: layout.topExtra - layout.lettersHeight / 2)
            .accessibilityLabel("زيادة أو إنقاص الأعمدة")
            .highPriorityGesture(DragGesture(
                minimumDistance: 2,
                coordinateSpace: .named(BoardPageSpace.name))
                .onChanged { value in
                    if editingCellTableID == table.id { finishCellEditing() }
                    selectedTableID = table.id
                    let live = tableCountPreview(
                        table: table, page: page,
                        translation: value.translation, rows: false)
                    tableLivePreviews[table.id] = live
                    tableColumnBadges[table.id] = live.columnCount
                    currentAlignmentGuides = []
                }
                .onEnded { value in
                    let live = tableCountPreview(
                        table: table, page: page,
                        translation: value.translation, rows: false)
                    tableLivePreviews[table.id] = nil
                    tableColumnBadges[table.id] = nil
                    if live != table {
                        session.updateTable(live, documentID: documentID,
                                            pageIndex: pageIndex)
                    }
                })
    }

    private func tableHandleIcon(systemImage: String) -> some View {
        ZStack {
            Circle().fill(Color.white)
                .overlay(Circle().stroke(Color.gray.opacity(0.45),
                                         lineWidth: 1))
                .frame(width: 27, height: 27)
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(PagesTheme.accent)
        }
    }

    /// نقطة التحجيم الزرقاء أسفل منتصف الجدول مثل Pages: تغيّر
    /// الارتفاع فقط (العرض كامل ثابت)، بمنطقة لمس 44×44 والحافة
    /// السفلية تلتصق بخطوط الإرشاد ولا تتجاوز الهامش أبداً.
    private func tableHeightHandle(table: BoardTableObject,
                                   page: BoardPageData,
                                   writable: CGRect,
                                   layout: TableChromeLayout) -> some View {
        Circle().fill(PagesTheme.selection)
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            .frame(width: 13, height: 13)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(x: layout.side + layout.liveRect.width / 2,
                      y: layout.topExtra + layout.liveRect.height - 4)
            .accessibilityLabel("تغيير ارتفاع الجدول")
            .highPriorityGesture(DragGesture(
                minimumDistance: 2,
                coordinateSpace: .named(BoardPageSpace.name))
                .onChanged { value in
                    if editingCellTableID == table.id { finishCellEditing() }
                    selectedTableID = table.id
                    let height = tableHeightPreview(
                        table: table, page: page, writable: writable,
                        translation: value.translation, guides: true)
                    objectResizeOffsets[table.id] = CGSize(
                        width: 0,
                        height: height - table.fullWidthRect(
                            writable: writable).height)
                }
                .onEnded { value in
                    let height = tableHeightPreview(
                        table: table, page: page, writable: writable,
                        translation: value.translation, guides: false)
                    objectResizeOffsets[table.id] = nil
                    currentAlignmentGuides = []
                    showMarginGuides = false
                    var updated = table
                    updated.h = height
                    updated.stretchToMargins(writable)
                    if updated != table {
                        session.updateTable(updated, documentID: documentID,
                                            pageIndex: pageIndex)
                    }
                })
    }

    private func tableHeightPreview(table: BoardTableObject,
                                    page: BoardPageData,
                                    writable: CGRect,
                                    translation: CGSize,
                                    guides: Bool) -> CGFloat {
        let base = table.fullWidthRect(writable: writable)
        let raw = CGRect(x: writable.minX, y: base.minY,
                         width: writable.width,
                         height: max(base.height + translation.height, 50))
        let (snapped, alignmentGuides) = snapRect(
            raw, page: page, excludeID: table.id, movingEdges: [.bottom],
            minimumSize: CGSize(width: 80, height: 50))
        let height = min(max(snapped.height, min(50, writable.height)),
                         max(writable.maxY - base.minY, 1))
        if guides {
            currentAlignmentGuides = alignmentGuides.filter {
                if case .horizontal = $0 { return true }
                return false
            }
        }
        return height
    }

    /// سحب جسم الجدول عمودياً فقط (العرض كامل ثابت فلا حركة
    /// أفقية): إيماءة عادية لا highPriority حتى تفوز المقابض ونقر
    /// الخلايا عليها. الحفظ عند الإفلات يحدّث مرساة التدفق فتبقى
    /// أسطر الكيبورد قبل الجدول قادرة على دفعه ورفعه.
    private func tableBodyDragGesture(table: BoardTableObject,
                                      page: BoardPageData,
                                      writable: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 10,
                    coordinateSpace: .named(BoardPageSpace.name))
            .onChanged { value in
                if editingCellTableID == table.id { finishCellEditing() }
                selectedTableID = table.id
                let clamped = draggedTableRect(table: table, page: page,
                                               writable: writable,
                                               translation: value.translation,
                                               guides: true)
                objectDragOffsets[table.id] = CGSize(
                    width: 0,
                    height: clamped.minY
                        - table.fullWidthRect(writable: writable).minY)
            }
            .onEnded { value in
                let clamped = draggedTableRect(table: table, page: page,
                                               writable: writable,
                                               translation: value.translation,
                                               guides: false)
                objectDragOffsets[table.id] = nil
                currentAlignmentGuides = []
                showMarginGuides = false
                var updated = table
                updated.y = clamped.minY
                updated.stretchToMargins(writable)
                if updated != table {
                    session.updateTable(updated, documentID: documentID,
                                        pageIndex: pageIndex)
                }
            }
    }

    private func draggedTableRect(table: BoardTableObject,
                                  page: BoardPageData,
                                  writable: CGRect,
                                  translation: CGSize,
                                  guides: Bool) -> CGRect {
        let base = table.fullWidthRect(writable: writable)
        let raw = base.offsetBy(dx: 0, dy: translation.height)
        let (snapped, alignmentGuides) = snapRect(raw, page: page,
                                                  excludeID: table.id)
        let clamped = constrainedTableRect(
            CGRect(x: writable.minX, y: snapped.minY,
                   width: writable.width, height: base.height),
            writable: writable)
        if guides {
            currentAlignmentGuides = alignmentGuides.filter {
                if case .horizontal = $0 { return true }
                return false
            }
        }
        return clamped
    }

    @ViewBuilder
    private func anchorsLayer(page: BoardPageData) -> some View {
            // مراسي التسجيل الصوتي على الأسطر: سحب للنقل، نقر للتشغيل/الإيقاف.
            ForEach(page.extras.audioAnchors) { anchor in
                let drag = anchorDragOffsets[anchor.id] ?? .zero
                let playing = audioAnchors.playingFileName == anchor.fileName
                Image(systemName: playing ? "stop.circle.fill" : AudioAnchorIcon.systemName)
                    .font(.system(size: 26))
                    .foregroundStyle(playing ? Color.red : PagesTheme.accent)
                    .background(Circle().fill(Color.white.opacity(0.9)))
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
                    .position(x: anchor.x + drag.width, y: anchor.y + drag.height)
                    .onTapGesture { audioAnchors.togglePlayback(fileName: anchor.fileName) }
                    // أولوية عالية حتى تعمل المرساة سحباً ونقراً مع أي أداة (قلم/هايلايتر/تحديد).
                    .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { value in anchorDragOffsets[anchor.id] = value.translation }
                        .onEnded { value in
                            anchorDragOffsets[anchor.id] = nil
                            let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
                            let raw = CGPoint(x: anchor.x + value.translation.width, y: anchor.y + value.translation.height)
                            // تثبيت على أقرب سطر كتابة.
                            let lineHeight = max(PageMetrics.fontSize * page.lineSpacing, 1)
                            let row = round((raw.y - writable.minY) / lineHeight)
                            let snappedY = writable.minY + row * lineHeight + lineHeight / 2
                            let point = CGPoint(x: min(max(raw.x, writable.minX), writable.maxX),
                                                y: min(max(snappedY, writable.minY), writable.maxY))
                            session.moveAudioAnchor(id: anchor.id, to: point, documentID: documentID, pageIndex: pageIndex)
                        })
                    .contextMenu {
                        Button(role: .destructive) {
                            session.deleteAudioAnchor(id: anchor.id, documentID: documentID, pageIndex: pageIndex)
                        } label: { Label("حذف التسجيل", systemImage: "trash") }
                    }
                    .zIndex(950)
            }
            
    }

    @ViewBuilder
    private func guidesAndOverlaysLayer(page: BoardPageData) -> some View {
            if !currentAlignmentGuides.isEmpty {
                ForEach(currentAlignmentGuides) { guide in
                    switch guide {
                    case .vertical(let x): Rectangle().fill(PagesTheme.guide.opacity(0.95)).frame(width: 1.5, height: page.pageSize.height).position(x: x, y: page.pageSize.height / 2).allowsHitTesting(false)
                    case .horizontal(let y): Rectangle().fill(PagesTheme.guide.opacity(0.95)).frame(width: page.pageSize.width, height: 1.5).position(x: page.pageSize.width / 2, y: y).allowsHitTesting(false)
                    }
                }
            }
            
            if imagesInteractive, selectedImageIDs.count == 1, let id = selectedImageIDs.first, let selectedImage = page.extras.images.first(where: { $0.id == id }) {
                imageActionBar(for: selectedImage, page: page).position(x: min(max(selectedImage.rect.midX, 150), page.pageSize.width - 150), y: min(selectedImage.rect.maxY + 30, page.pageSize.height - 20)).zIndex(1000)
            }
            
            if let shapeID = selectedShapeID,
               let selectedShape = page.extras.shapes.first(where: { $0.id == shapeID }) {
                let shapeDrag = objectDragOffsets[selectedShape.id] ?? .zero
                let shapeRect = (shapeLiveRects[selectedShape.id] ?? selectedShape.rect)
                    .offsetBy(dx: shapeDrag.width, dy: shapeDrag.height)
                let barY = shapeRect.maxY + 118 < page.pageSize.height
                    ? shapeRect.maxY + 70
                    : max(shapeRect.minY - 70, 52)
                let barHalfWidth = min(232, max(page.pageSize.width / 2 - 8, 60))
                shapeActionBar(shape: selectedShape, page: page)
                    .position(x: min(max(shapeRect.midX, barHalfWidth),
                                     max(page.pageSize.width - barHalfWidth, barHalfWidth)),
                              y: barY)
                    .zIndex(1003)
            }

            if imagesInteractive, selectedImageIDs.count > 1 {
                multiSelectionActionBar(page: page).position(x: page.pageSize.width / 2, y: page.pageSize.height - 30).zIndex(1000)
            }
            
            if tool == .mouse, isActivePage { MousePointerOverlay(controller: pointerController, mousePointerSize: mousePointerSize) }
            // مؤشر Muse: يشير بالماوس إلى النص أثناء الشرح (عبر MCP/الترحيل)
            ClaudePointerOverlay(documentID: documentID, pageIndex: pageIndex, pageSize: page.pageSize)
                .zIndex(1100)
            // مؤشر كلمة-كلمة متزامن مع النطق (point_words/explain_line)
            WordPointerOverlay(documentID: documentID, pageIndex: pageIndex, pageSize: page.pageSize)
                .zIndex(1101)
            // كتابة Muse الحية: قلم يتحرك والحروف تتشكل بالحبر أمام عمر
            LiveWriteOverlay(documentID: documentID, pageIndex: pageIndex, pageSize: page.pageSize)
                .zIndex(1102)
    }

    
    /// أثناء أداة التحديد: ضغطة مطوّلة على سطر فارغ داخل حقل الكتابة تفتح اختيار الصورة وتضعها في نفس الموضع.
    private func blankLongPressHandler(for textItem: BoardText) -> ((CGPoint) -> Void)? {
        // أُلغي إدراج الصورة بالضغط المطوّل على الصفحة؛ الإدراج الآن بالضغط المطوّل على زر الكاميرا.
        return nil
    }
    
    /// الصور والفيديو قابلة للنقر المباشر في وضع الكتابة فقط؛ في
    /// أداة التحديد لا تعترض سحب المنطقة، وتدخل التحديد الشامل
    /// بمحتواها بدلاً من ذلك.
    private var imagesInteractive: Bool { tool == .none }
    
    /// تحديد منطقة بالسحب بالإصبع أو بقلم Apple Pencil.
    private func handleSelectionDrag(start: CGPoint, current: CGPoint, ended: Bool, page: BoardPageData) {
        guard tool == .select else { return }
        onInteraction?()
        selectionRectStart = start
        selectionRectCurrent = current
        guard ended else { clearRegionSelection(); selectedImageIDs.removeAll(); return }
        let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
            .intersection(page.pageSize.rect)
        selectionRectStart = nil
        selectionRectCurrent = nil
        if !rect.isNull, rect.width >= 12, rect.height >= 12 {
            committedSelectionRect = rect
            showRegionPalette = false
            refreshRegionSummary(rect: rect)
        } else {
            clearRegionSelection()
        }
    }
    
    private var liveSelectionRect: CGRect? {
        guard let start = selectionRectStart, let current = selectionRectCurrent else { return nil }
        let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
        return rect.width >= 4 || rect.height >= 4 ? rect : nil
    }
    
    /// التصاق Pages الحقيقي ضمن عتبة ٨ نقاط بإحداثيات الصفحة، ولا يحدث
    /// إلا عند الاقتراب فعلاً: حواف العنصر بحواف الهوامش والعناصر الأخرى
    /// (صور/أشكال/جداول/فيديوهات عدا نفسه)، ووسطه بوسط الصفحة/الهوامش
    /// والعناصر الأخرى، وتباعد متساوٍ (فجوتان متساويتان على الجانبين أو
    /// فجوة مساوية لفجوة مجاورة للهامش أو لعنصر آخر). يُحترم page.guides
    /// في الالتصاق والإظهار معاً. movingEdges فارغة = تحريك (إزاحة الكل)؛
    /// غير فارغة = تحجيم تلتصق فيه الحافة المتحركة فقط ولا ينزاح المثبّت.
    /// تُرجع المستطيل الملتصق وخطوط الإرشاد الصفراء لعرضها أثناء السحب فقط.
    private func snapRect(_ input: CGRect, page: BoardPageData, excludeID: UUID?,
                          movingEdges: SnapEdges = [],
                          minimumSize: CGSize = CGSize(width: 12, height: 12)) -> (CGRect, [AlignmentGuide]) {
        let rect = input.standardized
        let writable = page.writableRect
        let pageRect = page.pageSize.rect
        let threshold: CGFloat = 8
        var others: [CGRect] = []
        others += page.extras.images.filter { $0.id != excludeID }.map(\.rect)
        others += page.extras.shapes.filter { $0.id != excludeID }.map(\.rect)
        others += page.extras.tables.filter { $0.id != excludeID }.map(\.rect)
        others += page.extras.videos.filter { $0.id != excludeID }.map(\.rect)

        struct Candidate {
            let delta: CGFloat
            let priority: Int // حافة ٠، وسط ١، تباعد ٢ عند تساوي القرب
            let guides: [AlignmentGuide]
        }

        func snapAxis(isX: Bool) -> Candidate? {
            let minEdge: SnapEdges = isX ? .left : .top
            let maxEdge: SnapEdges = isX ? .right : .bottom
            let resizing = !movingEdges.isEmpty
            let minMoving = movingEdges.contains(minEdge)
            let maxMoving = movingEdges.contains(maxEdge)
            // مقبض منتصف ضلع: المحور الآخر لا يتحرك ولا يلتصق أبداً.
            if resizing && !minMoving && !maxMoving { return nil }

            func lo(_ r: CGRect) -> CGFloat { isX ? r.minX : r.minY }
            func hi(_ r: CGRect) -> CGFloat { isX ? r.maxX : r.maxY }
            func mid(_ r: CGRect) -> CGFloat { isX ? r.midX : r.midY }
            func size(_ r: CGRect) -> CGFloat { isX ? r.width : r.height }
            func guide(_ v: CGFloat) -> AlignmentGuide { isX ? .vertical(x: v) : .horizontal(y: v) }
            func crossOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
                isX ? (a.minY < b.maxY && b.minY < a.maxY)
                    : (a.minX < b.maxX && b.minX < a.maxX)
            }

            let minSize = isX ? minimumSize.width : minimumSize.height
            var candidates: [Candidate] = []
            func add(delta: CGFloat, priority: Int, guides: [AlignmentGuide]) {
                guard abs(delta) <= threshold else { return }
                if resizing {
                    let newSize = minMoving ? size(rect) - delta : size(rect) + delta
                    guard newSize >= minSize - 0.001 else { return }
                }
                candidates.append(Candidate(delta: delta, priority: priority, guides: guides))
            }

            let anchors: [CGFloat] = resizing ? [minMoving ? lo(rect) : hi(rect)] : [lo(rect), hi(rect)]

            if page.guides.showEdgeGuides {
                var targets: [CGFloat] = [lo(writable), hi(writable)]
                for other in others { targets.append(lo(other)); targets.append(hi(other)) }
                for target in targets {
                    for anchor in anchors {
                        add(delta: target - anchor, priority: 0, guides: [guide(target)])
                    }
                }
            }

            if page.guides.showCenterGuides {
                var targets: [CGFloat] = [mid(pageRect), mid(writable)]
                for other in others { targets.append(mid(other)) }
                let anchor = resizing ? anchors[0] : mid(rect)
                for target in targets {
                    add(delta: target - anchor, priority: 1, guides: [guide(target)])
                }
            }

            if page.guides.showSpacingGuides {
                let writableSize = size(writable)
                func validGap(_ gap: CGFloat) -> Bool { gap > 0.5 && gap < writableSize }
                // أقرب حدّين على الجانبين: هامش أو حافة عنصر متداخل عرضياً.
                var leftBound = lo(writable)
                var rightBound = hi(writable)
                for other in others where crossOverlap(other, rect) {
                    if hi(other) <= lo(rect) { leftBound = max(leftBound, hi(other)) }
                    if lo(other) >= hi(rect) { rightBound = min(rightBound, lo(other)) }
                }

                if !resizing {
                    // فجوتان متساويتان على الجانبين.
                    let sideGap = (rightBound - leftBound - size(rect)) / 2
                    if validGap(sideGap) {
                        add(delta: (leftBound + rightBound) / 2 - mid(rect), priority: 2,
                            guides: [guide(leftBound), guide(rightBound)])
                    }
                    for other in others where crossOverlap(other, rect) {
                        // فجوة مساوية لفجوة الجار الذي قبله (للهامش أو لعنصر).
                        if hi(other) <= lo(rect) + threshold {
                            var refs: [CGFloat] = [lo(other) - lo(writable)]
                            for p in others where p != other && crossOverlap(p, other) && hi(p) <= lo(other) {
                                refs.append(lo(other) - hi(p))
                            }
                            for ref in refs where validGap(ref) {
                                let desired = hi(other) + ref
                                add(delta: desired - lo(rect), priority: 2,
                                    guides: [guide(hi(other)), guide(desired)])
                            }
                        }
                        if lo(other) >= hi(rect) - threshold {
                            var refs: [CGFloat] = [hi(writable) - hi(other)]
                            for p in others where p != other && crossOverlap(p, other) && lo(p) >= hi(other) {
                                refs.append(lo(p) - hi(other))
                            }
                            for ref in refs where validGap(ref) {
                                let desired = lo(other) - ref
                                add(delta: desired - hi(rect), priority: 2,
                                    guides: [guide(lo(other)), guide(desired)])
                            }
                        }
                        // فجوة للهامش مساوية لفجوة عنصر آخر للهامش.
                        let leftRef = lo(other) - lo(writable)
                        if validGap(leftRef) {
                            let desired = lo(writable) + leftRef
                            add(delta: desired - lo(rect), priority: 2,
                                guides: [guide(lo(writable)), guide(desired)])
                        }
                        let rightRef = hi(writable) - hi(other)
                        if validGap(rightRef) {
                            let desired = hi(writable) - rightRef
                            add(delta: desired - hi(rect), priority: 2,
                                guides: [guide(hi(writable)), guide(desired)])
                        }
                    }
                } else if maxMoving {
                    // الحافة المتحركة تترك يمينها فجوة مساوية لفجوة يسار العنصر.
                    let leftGap = lo(rect) - leftBound
                    if validGap(leftGap) {
                        let desired = rightBound - leftGap
                        add(delta: desired - hi(rect), priority: 2,
                            guides: [guide(rightBound), guide(desired)])
                    }
                    for other in others where crossOverlap(other, rect) && lo(other) >= hi(rect) - threshold {
                        var refs: [CGFloat] = [hi(writable) - hi(other)]
                        for p in others where p != other && crossOverlap(p, other) && lo(p) >= hi(other) {
                            refs.append(lo(p) - hi(other))
                        }
                        for ref in refs where validGap(ref) {
                            let desired = lo(other) - ref
                            add(delta: desired - hi(rect), priority: 2,
                                guides: [guide(lo(other)), guide(desired)])
                        }
                    }
                    for other in others where crossOverlap(other, rect) {
                        let ref = lo(other) - lo(writable)
                        if validGap(ref) {
                            let desired = hi(writable) - ref
                            add(delta: desired - hi(rect), priority: 2,
                                guides: [guide(hi(writable)), guide(desired)])
                        }
                    }
                } else if minMoving {
                    let rightGap = rightBound - hi(rect)
                    if validGap(rightGap) {
                        let desired = leftBound + rightGap
                        add(delta: desired - lo(rect), priority: 2,
                            guides: [guide(leftBound), guide(desired)])
                    }
                    for other in others where crossOverlap(other, rect) && hi(other) <= lo(rect) + threshold {
                        var refs: [CGFloat] = [lo(other) - lo(writable)]
                        for p in others where p != other && crossOverlap(p, other) && hi(p) <= lo(other) {
                            refs.append(lo(other) - hi(p))
                        }
                        for ref in refs where validGap(ref) {
                            let desired = hi(other) + ref
                            add(delta: desired - lo(rect), priority: 2,
                                guides: [guide(hi(other)), guide(desired)])
                        }
                    }
                    for other in others where crossOverlap(other, rect) {
                        let ref = hi(writable) - hi(other)
                        if validGap(ref) {
                            let desired = lo(writable) + ref
                            add(delta: desired - lo(rect), priority: 2,
                                guides: [guide(lo(writable)), guide(desired)])
                        }
                    }
                }
            }

            return candidates.min { a, b in
                if abs(a.delta) != abs(b.delta) { return abs(a.delta) < abs(b.delta) }
                return a.priority < b.priority
            }
        }

        var result = rect
        var guides: [AlignmentGuide] = []
        if let x = snapAxis(isX: true) {
            if movingEdges.isEmpty {
                result.origin.x += x.delta
            } else if movingEdges.contains(.left) {
                result.origin.x += x.delta
                result.size.width -= x.delta
            } else if movingEdges.contains(.right) {
                result.size.width += x.delta
            }
            guides += x.guides
        }
        if let y = snapAxis(isX: false) {
            if movingEdges.isEmpty {
                result.origin.y += y.delta
            } else if movingEdges.contains(.top) {
                result.origin.y += y.delta
                result.size.height -= y.delta
            } else if movingEdges.contains(.bottom) {
                result.size.height += y.delta
            }
            guides += y.guides
        }
        var unique: [AlignmentGuide] = []
        for guide in guides where !unique.contains(guide) { unique.append(guide) }
        return (result, unique)
    }

    /// الحواف المتحركة فعلاً لمقبض شكل، مع مراعاة انعكاس الاتجاه عند
    /// تجاوز السحب للضلع المقابل (عندها تصبح الحافة المتحركة هي الأخرى).
    private func shapeSnapEdges(handle: Int, original: CGRect, translation: CGSize) -> SnapEdges {
        guard Self.shapeHandleFractions.indices.contains(handle) else { return [] }
        let fraction = Self.shapeHandleFractions[handle]
        var edges: SnapEdges = []
        if fraction.0 == 0 {
            edges.insert(original.minX + translation.width <= original.maxX ? .left : .right)
        }
        if fraction.0 == 1 {
            edges.insert(original.maxX + translation.width >= original.minX ? .right : .left)
        }
        if fraction.1 == 0 {
            edges.insert(original.minY + translation.height <= original.maxY ? .top : .bottom)
        }
        if fraction.1 == 1 {
            edges.insert(original.maxY + translation.height >= original.minY ? .bottom : .top)
        }
        return edges
    }

    /// الجدول دائماً من الهامش إلى الهامش بعرض كامل ثابت ولا
    /// يخرج عنه أبداً: x والعرض من الهامش نفسه، والارتفاع
    /// والموضع العمودي وحدهما يُقيَّدان داخل الهامش.
    private func constrainedTableRect(_ rect: CGRect, writable: CGRect) -> CGRect {
        let r = rect.standardized
        let h = min(max(r.height.isFinite ? r.height : 50,
                        min(50, writable.height)), max(writable.height, 1))
        let y = min(max(r.minY.isFinite ? r.minY : writable.minY,
                        writable.minY), max(writable.maxY - h, writable.minY))
        return CGRect(x: writable.minX, y: y,
                      width: max(writable.width, 1), height: h)
    }
    /// محتوى الخلية نص أو صورة (بنصيها فوقها وتحتها): النقصان
    /// بالمقبض أو المحرر لا يحذف خانات فيها محتوى بصمت أبداً.
    private func tableCellHasContent(_ table: BoardTableObject, row: Int, col: Int) -> Bool {
        if row >= 0, col >= 0, row < table.cells.count, col < table.cells[row].count,
           !table.cells[row][col].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return table.cellImage(row: row, col: col) != nil
    }

    /// آخر صف فيه محتوى، وحد أدنى صف واحد دائماً.
    private func minimumTableRows(_ table: BoardTableObject) -> Int {
        var last = 0
        for row in 0..<table.rowCount {
            for col in 0..<table.columnCount
            where tableCellHasContent(table, row: row, col: col) {
                last = max(last, row + 1)
            }
        }
        return max(last, 1)
    }

    /// آخر عمود فيه محتوى، وحد أدنى عمود واحد دائماً.
    private func minimumTableColumns(_ table: BoardTableObject) -> Int {
        var last = 0
        for row in 0..<table.rowCount {
            for col in 0..<table.columnCount
            where tableCellHasContent(table, row: row, col: col) {
                last = max(last, col + 1)
            }
        }
        return max(last, 1)
    }

    /// نسخة جدول بعدد صفوف/أعمدة جديد: الزيادة خانات فارغة دون فقدان
    /// محتوى، والنقصان من الأخير (والمقبض يوقفه قبل أي محتوى).
    private func adjustedTable(_ table: BoardTableObject, rowCount: Int?, columnCount: Int?,
                               rect: CGRect) -> BoardTableObject {
        var updated = table
        updated.normalizeCells()
        // حدود صلبة: لا صفر/سالب ولا أعداد ضخمة من سحب شاذ.
        let rowCount = rowCount.map { min(max($0, 1), 60) }
        let columnCount = columnCount.map { min(max($0, 1), 30) }
        if let rowCount, rowCount != updated.rowCount {
            while updated.cells.count < rowCount {
                updated.cells.append(Array(repeating: "", count: updated.columnCount))
            }
            while updated.cells.count > rowCount { updated.cells.removeLast() }
            updated.rowFractions = nil
        }
        if let columnCount, columnCount != updated.columnCount {
            for index in updated.cells.indices {
                while updated.cells[index].count < columnCount { updated.cells[index].append("") }
                while updated.cells[index].count > columnCount { updated.cells[index].removeLast() }
            }
            updated.columnFractions = nil
        }
        updated.normalizeCells()
        // إسناد مباشر لا setRect: حدّا setRect الأدنيان قد يخرجان بالجدول
        // عن هامش أضيق منهما، والمطلوب البقاء داخل الهامش دائماً.
        updated.x = rect.minX; updated.y = rect.minY
        updated.w = rect.width; updated.h = rect.height
        return updated
    }

    /// معاينة حية لسحب مقبضي الصفوف/الأعمدة مثل Pages: العدد
    /// يتبع مسافة السحب والعدّاد البرتقالي يعرضه حياً، والعرض
    /// كامل ثابت دائماً والارتفاع يتكيف مع الصفوف داخل الهامش.
    private func tableCountPreview(table: BoardTableObject, page: BoardPageData,
                                   translation: CGSize, rows: Bool) -> BoardTableObject {
        let writable = page.writableRect
        let base = table.fullWidthRect(writable: writable)
        if rows {
            // سحب لأسفل يزيد الصفوف ولأعلى ينقصها، والارتفاع يتكيف
            // بمقدار ارتفاع صف لكل صف جديد/محذوف (مقيَّداً بالهامش
            // فتتقلص الصفوف بدل خروج الجدول عنه)، والعرض كامل ثابت.
            let cellHeight = max(base.height / CGFloat(max(table.rowCount, 1)), 1)
            let step = min(max(cellHeight, 28), 64)
            let delta = translation.height.isFinite
                ? Int((translation.height / step).rounded()) : 0
            let desiredCount = min(max(table.rowCount + delta,
                                       minimumTableRows(table)), 60)
            let desiredHeight = cellHeight * CGFloat(desiredCount)
            let height = min(max(desiredHeight, min(50, writable.height)),
                             max(writable.maxY - base.minY, 1))
            let rect = CGRect(x: writable.minX, y: base.minY,
                              width: writable.width, height: height)
            return adjustedTable(table, rowCount: desiredCount,
                                 columnCount: nil, rect: rect)
        }
        // مقبض الأعمدة يساراً: سحب لليسار يزيد الأعمدة ولليمين
        // ينقصها، لكن مستطيل الجدول لا يتغير أبداً: يبقى من
        // الهامش للهامش كاملاً والخلايا تتوزع بالتساوي عليه،
        // فلا يصغر الجدول لو قلّت الأعمدة (شكوى عمر حرفياً).
        let cellWidth = max(base.width / CGFloat(max(table.columnCount, 1)), 1)
        let step = min(max(cellWidth * 0.6, 48), 90)
        let delta = translation.width.isFinite
            ? Int((-translation.width / step).rounded()) : 0
        let desiredCount = min(max(table.columnCount + delta,
                                   minimumTableColumns(table)), 30)
        return adjustedTable(table, rowCount: nil,
                             columnCount: desiredCount, rect: base)
    }

    /// عدّاد Pages البرتقالي الحي أثناء سحب المقبض: الرقم كبير
    /// برتقالي مع سهمين، في بطاقة بيضاء بظل، لا يعترض اللمس.
    private func tableCountBadge(_ count: Int) -> some View {
        HStack(spacing: 7) {
            VStack(spacing: 5) {
                Image(systemName: "triangle.fill")
                    .font(.system(size: 8))
                Image(systemName: "triangle.fill")
                    .font(.system(size: 8))
                    .rotationEffect(.degrees(180))
            }
            .foregroundStyle(PagesTheme.accent)
            Text("\(count)")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(PagesTheme.accent)
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(Color(uiColor: .systemBackground))
            .shadow(color: .black.opacity(0.2), radius: 9, y: 3))
        .allowsHitTesting(false)
    }
    private func constrainedImageRect(_ inputRect: CGRect, area: CGRect) -> CGRect {
        let pageRect = area
        var rect = inputRect.standardized
        guard pageRect.width > 0, pageRect.height > 0 else { return .zero }
        rect.size.width = min(max(rect.width, minimumImageSide), pageRect.width)
        rect.size.height = min(max(rect.height, minimumImageSide), pageRect.height)
        rect.origin.x = min(max(rect.origin.x, pageRect.minX), pageRect.maxX - rect.width)
        rect.origin.y = min(max(rect.origin.y, pageRect.minY), pageRect.maxY - rect.height)
        return rect
    }
    
    /// شريط إجراءات عائم قرب التحديد (لا زر علوي): لون/نسخ/قص/
    /// اقتصاص صورة/لصق/حذف، وصف ألوان يفتح من زر اللون. التحجيم
    /// بالمقابض الزرقاء على المستطيل نفسه.
    private func regionActionBar(rect: CGRect, page: BoardPageData) -> some View {
        let summary = regionSummary ?? session.regionSelectionSummary(
            rect: rect, documentID: documentID, pageIndex: pageIndex)
        let singleImage = summary.singleImageID.flatMap { id in
            page.extras.images.first(where: { $0.id == id })
        }
        let cropToRegionAvailable: Bool = {
            guard let singleImage, abs(sin(singleImage.rotation)) < 0.01
            else { return false }
            let intersection = singleImage.rect.intersection(rect)
            return !intersection.isNull
                && intersection.width >= 12 && intersection.height >= 12
                && (intersection.width < singleImage.rect.width - 1
                    || intersection.height < singleImage.rect.height - 1)
        }()
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                if summary.total > 0 {
                    Text("\(summary.total)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                if summary.hasColorable {
                    regionButton(systemName: "paintpalette", title: "لون") {
                        showRegionPalette.toggle()
                    }
                }
                if summary.hasTranslatableText
                    || page.background.kind != .plain {
                    regionButton(systemName: "character.book.closed",
                                 title: "ترجمة") {
                        startRegionTranslation(rect: rect, page: page)
                    }
                }
                if summary.total > 0 {
                    regionButton(systemName: "doc.on.doc", title: "نسخ") {
                        if session.regionSelectionCopy(
                            rect: rect, documentID: documentID,
                            pageIndex: pageIndex) {
                            reportMessage("نُسخ التحديد.")
                        }
                    }
                    regionButton(systemName: "scissors", title: "قص") {
                        if session.regionSelectionCut(
                            rect: rect, documentID: documentID,
                            pageIndex: pageIndex) {
                            clearRegionSelection()
                            selectedImageIDs.removeAll()
                        }
                    }
                }
                if let singleImage {
                    regionButton(systemName: "crop", title: "اقتصاص") {
                        cropTarget = singleImage
                    }
                    if cropToRegionAvailable {
                        regionButton(systemName: "crop.rotate",
                                     title: "للتحديد") {
                            if session.regionSelectionCropImageToRect(
                                imageID: singleImage.id, rect: rect,
                                documentID: documentID,
                                pageIndex: pageIndex) {
                                refreshRegionSummary(rect: rect)
                            }
                        }
                    }
                }
                if session.regionSelectionClipboardAvailable {
                    regionButton(systemName: "doc.on.clipboard",
                                 title: "لصق") {
                        if let pasted = session.regionSelectionPaste(
                            documentID: documentID, pageIndex: pageIndex) {
                            committedSelectionRect = pasted
                            showRegionPalette = false
                            refreshRegionSummary(rect: pasted)
                        }
                    }
                }
                if summary.total > 0 {
                    regionButton(systemName: "trash", title: "حذف") {
                        session.regionSelectionDelete(
                            rect: rect, documentID: documentID,
                            pageIndex: pageIndex)
                        clearRegionSelection()
                        selectedImageIDs.removeAll()
                    }
                }
                regionButton(systemName: "xmark", title: "إلغاء") {
                    clearRegionSelection()
                    selectedImageIDs.removeAll()
                }
            }
            if showRegionPalette, summary.hasColorable {
                HStack(spacing: 0) {
                    ForEach(SelectionPalette.colors.indices,
                            id: \.self) { index in
                        let entry = SelectionPalette.colors[index]
                        SelectionColorSwatch(color: entry.color) {
                            session.regionSelectionRecolor(
                                rect: rect, color: entry.color,
                                documentID: documentID, pageIndex: pageIndex)
                        }
                        .accessibilityLabel("لون \(entry.name)")
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(Color(uiColor: .systemBackground))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3))
    }

    private func regionButton(systemName: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(spacing: 1) { Image(systemName: systemName).font(.system(size: 16, weight: .medium)); Text(title).font(.system(size: 10, weight: .medium)) }.frame(width: 48, height: 38).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    
    /// قائمة عائمة صغيرة عند تحديد شكل: لون حد/تعبئة، تكرار، حذف.
    /// تظهر قرب الشكل نفسه ولا أي زر في شريط علوي.
    private func shapeActionBar(shape: BoardShapeObject,
                                page: BoardPageData) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                shapeColorTargetButton(title: "الحد", fill: false)
                shapeColorTargetButton(title: "التعبئة", fill: true)
                Divider().frame(height: 22)
                actionButton(systemName: "doc.on.doc", label: "تكرار الشكل") {
                    if let newID = session.shapeDuplicate(
                        id: shape.id, documentID: documentID,
                        pageIndex: pageIndex) {
                        selectedShapeID = newID
                    }
                }
                // حذف واضح موسوم (لا أيقونة وحدها) بمنطقة لمس كبيرة،
                // وخطوة تراجع واحدة عبر deleteShape.
                Button {
                    session.deleteShape(id: shape.id,
                                        documentID: documentID,
                                        pageIndex: pageIndex)
                    selectedShapeID = nil
                } label: {
                    Label("حذف الشكل", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.red))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("حذف الشكل")
                actionButton(systemName: "xmark", label: "إلغاء تحديد الشكل") {
                    selectedShapeID = nil
                }
            }
            HStack(spacing: 0) {
                if shapeFillColorTarget {
                    Button {
                        session.shapeSetFillColor(
                            id: shape.id, color: nil,
                            documentID: documentID, pageIndex: pageIndex)
                    } label: {
                        ZStack {
                            Circle().fill(Color.white)
                                .overlay(Circle().stroke(
                                    Color.primary.opacity(0.3), lineWidth: 1))
                            Image(systemName: "slash.circle")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.red)
                            if isShapeFillClear(shape) {
                                Circle().stroke(PagesTheme.selection,
                                                lineWidth: 2.5).padding(-3)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("بلا تعبئة")
                }
                ForEach(SelectionPalette.colors.indices,
                        id: \.self) { index in
                    let entry = SelectionPalette.colors[index]
                    SelectionColorSwatch(
                        color: entry.color,
                        selected: isShapeColorSelected(shape, entry.color)
                    ) {
                        if shapeFillColorTarget {
                            session.shapeSetFillColor(
                                id: shape.id, color: entry.color,
                                documentID: documentID, pageIndex: pageIndex)
                        } else {
                            session.shapeSetStrokeColor(
                                id: shape.id, color: entry.color,
                                documentID: documentID, pageIndex: pageIndex)
                        }
                    }
                    .accessibilityLabel("لون \(entry.name)")
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(Color(uiColor: .systemBackground))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3))
    }

    private func shapeColorTargetButton(title: String,
                                        fill: Bool) -> some View {
        let selected = shapeFillColorTarget == fill
        return Button(title) { shapeFillColorTarget = fill }
            .font(.caption.weight(.semibold))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(
                selected ? PagesTheme.accent : Color.clear))
            .buttonStyle(.plain)
    }

    private func isShapeFillClear(_ shape: BoardShapeObject) -> Bool {
        guard let hex = shape.fillHex, let color = UIColor(hex: hex)
        else { return false }
        return color.rgbaComponents[3] < 0.01
    }

    private func isShapeColorSelected(_ shape: BoardShapeObject,
                                      _ color: UIColor) -> Bool {
        let hex = shapeFillColorTarget ? shape.fillHex : shape.strokeHex
        guard let hex, let current = UIColor(hex: hex) else { return false }
        let a = current.rgbaComponents
        let b = color.rgbaComponents
        return abs(a[0] - b[0]) < 0.02 && abs(a[1] - b[1]) < 0.02
            && abs(a[2] - b[2]) < 0.02 && a[3] > 0.01
    }

    private enum CaptureAction { case share, copy, insert }
    
    private func captureRegion(_ rect: CGRect, action: CaptureAction) {
        guard let image = session.renderPageRegion(documentID: documentID, pageIndex: pageIndex, rect: rect), let data = image.pngData() else { return }
        switch action {
        case .share: let url = FileManager.default.temporaryDirectory.appendingPathComponent("CivilBoard-\(Int(Date().timeIntervalSince1970))").appendingPathExtension("png"); try? data.write(to: url, options: .atomic); capturedImage = CapturedImage(image: image, url: url)
        case .copy: UIPasteboard.general.setItems([["public.png": data]], options: [:])
        case .insert: session.addImage(image, documentID: documentID, pageIndex: pageIndex); clearRegionSelection()
        }
    }
    
    private func imageActionBar(for image: BoardImage, page: BoardPageData) -> some View {
        HStack(spacing: 2) {
            actionButton(systemName: "doc.on.doc", label: "نسخ") { session.copyImage(image.id, documentID: documentID, pageIndex: pageIndex) }
            actionButton(systemName: "scissors", label: "قص") { session.cutImage(image.id, documentID: documentID, pageIndex: pageIndex); selectedImageIDs.removeAll() }
            if session.imageClipboard != nil { actionButton(systemName: "doc.on.clipboard", label: "لصق") { if let newID = session.pasteImage(documentID: documentID, pageIndex: pageIndex) { selectedImageIDs = [newID] } } }
            Divider().frame(height: 20).padding(.horizontal, 2)
            actionButton(systemName: "crop", label: "اقتصاص") { cropTarget = image }
            actionButton(systemName: "rotate.right", label: "تدوير") { session.updateImageRotation(image.id, rotation: image.rotation + (Double.pi / 2), documentID: documentID, pageIndex: pageIndex) }
            Divider().frame(height: 20).padding(.horizontal, 2)
            actionButton(systemName: "square.3.layers.3d.top.filled", label: "أمام") { session.bringImageToFront(image.id, documentID: documentID, pageIndex: pageIndex) }
            actionButton(systemName: "square.3.layers.3d.bottom.filled", label: "خلف") { session.sendImageToBack(image.id, documentID: documentID, pageIndex: pageIndex) }
            Divider().frame(height: 20).padding(.horizontal, 2)
            actionButton(systemName: "trash", label: "حذف", tint: .red) { session.deleteImage(image.id, documentID: documentID, pageIndex: pageIndex); selectedImageIDs.removeAll() }
        }.padding(.horizontal, 8).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .systemBackground)).shadow(color: .black.opacity(0.15), radius: 6, y: 2))
    }
    
    private func multiSelectionActionBar(page: BoardPageData) -> some View {
        HStack(spacing: 4) {
            Text("\(selectedImageIDs.count) محددة").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8)
            Divider().frame(height: 20).padding(.horizontal, 2)
            actionButton(systemName: "doc.on.doc", label: "نسخ الأولى") { if let first = selectedImageIDs.first { session.copyImage(first, documentID: documentID, pageIndex: pageIndex) } }
            if session.imageClipboard != nil { actionButton(systemName: "doc.on.clipboard", label: "لصق") { if let newID = session.pasteImage(documentID: documentID, pageIndex: pageIndex) { selectedImageIDs = [newID] } } }
            Divider().frame(height: 20).padding(.horizontal, 2)
            actionButton(systemName: "trash", label: "حذف الكل", tint: .red) { for id in selectedImageIDs { session.deleteImage(id, documentID: documentID, pageIndex: pageIndex) }; selectedImageIDs.removeAll() }
            Divider().frame(height: 20).padding(.horizontal, 2)
            actionButton(systemName: "xmark", label: "إلغاء") { selectedImageIDs.removeAll() }
        }.padding(.horizontal, 10).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .systemBackground)).shadow(color: .black.opacity(0.18), radius: 8, y: 3))
    }
    
    private func actionButton(systemName: String, label: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: systemName).font(.system(size: 15, weight: .medium)).foregroundStyle(tint).frame(width: 32, height: 32).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(label)
    }
    
    /// يدرج النص المتعرَّف عليه من خط اليد ضمن نص الصفحة عند موضع الكتابة اليدوية.
    private func insertRecognizedText(_ text: String, at point: CGPoint, page: BoardPageData) {
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        let local = CGPoint(x: point.x - writable.minX, y: point.y - writable.minY)
        // دائماً صندوق مستقل عند موضع الحبر، حتى والكيبورد مفتوح،
        // حتى لا يقفز النص للهامش أو يعيد ترتيبه تدفق نص الجسم.
        session.insertRecognizedText(text, at: local, documentID: documentID, pageIndex: pageIndex)
    }
    
    private func normalizePageIndex() { guard let document = session.document(documentID), !document.pages.isEmpty else { return }; let normalized = min(max(pageIndex, 0), document.pages.count - 1); if pageIndex != normalized { pageIndex = normalized } }
    private func handleDeleteSelectionRequest() {
        guard deleteSelectionRequest != lastDeleteSelectionRequest else { return }
        lastDeleteSelectionRequest = deleteSelectionRequest
        guard tool == .select else { return }
        if let rect = committedSelectionRect {
            session.regionSelectionDelete(rect: rect, documentID: documentID, pageIndex: pageIndex)
            clearRegionSelection()
        }
        selectedImageIDs.removeAll()
    }
}

struct CapturedImage: Identifiable { let id = UUID(); let image: UIImage; let url: URL }
struct ActivityView: UIViewControllerRepresentable { let items: [Any]; func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }; func updateUIViewController(_ controller: UIActivityViewController, context: Context) {} }
struct CapturedImageSheet: View {
    let captured: CapturedImage
    let onClose: () -> Void
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(uiImage: captured.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .background(Color.white)
                    .overlay(Rectangle().stroke(Color.secondary.opacity(0.3), lineWidth: 1))
                    .padding()
                Button { showShare = true } label: {
                    Label("حفظ / مشاركة (PNG)", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(PagesTheme.accent)
                .padding(.horizontal)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PagesTheme.groupedBackground)
            .navigationTitle("صورة المنطقة")
            .navigationBarTitleDisplayMode(.inline)
            .pagesBottomDone(title: "إغلاق") { onClose() }
            .sheet(isPresented: $showShare) { ActivityView(items: [captured.url]) }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
extension TextAlignment { init(_ alignment: BoardTextAlignment) { switch alignment { case .left, .natural: self = .leading; case .center: self = .center; case .right: self = .trailing; case .justified: self = .center } } }
extension Alignment { init(_ alignment: BoardTextAlignment) { switch alignment { case .left, .natural: self = .leading; case .center: self = .center; case .right: self = .trailing; case .justified: self = .center } } }

// MARK: - Pages shapes & tables views

struct BoardShapeView: View {
    let shape: BoardShapeObject
    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size)
            let stroke = shape.strokeHex.flatMap { UIColor(hex: $0) }.map { Color(uiColor: $0) } ?? Color.black
            let fill = shape.fillHex.flatMap { UIColor(hex: $0) }.map { Color(uiColor: $0) } ?? Color.gray.opacity(0.18)
            ZStack {
                if shape.kind != .line {
                    Self.path(kind: shape.kind, in: rect).fill(fill)
                }
                Self.path(kind: shape.kind, in: rect).stroke(stroke, lineWidth: 2)
                if shape.kind == .cube || shape.kind == .cylinder || shape.kind == .cone || shape.kind == .sphere || shape.kind == .pyramid {
                    Self.detailPath(kind: shape.kind, in: rect).stroke(stroke.opacity(0.7), lineWidth: 1.2)
                }
            }
        }
    }

    static func polygon(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    static func regularPolygon(sides: Int, in rect: CGRect, rotation: Double = -Double.pi / 2) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let points = (0..<sides).map { i -> CGPoint in
            let angle = rotation + Double(i) * 2 * Double.pi / Double(sides)
            return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
        }
        return polygon(points)
    }

    static func path(kind: BoardShapeKind, in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 2, dy: 2)
        switch kind {
        case .line:
            var path = Path()
            path.move(to: CGPoint(x: r.minX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            return path
        case .rectangle:
            return Path(r)
        case .roundedRectangle:
            // طلب عمر: المربع/المستطيل حواف مستقيمة حادة الزوايا
            // تماماً (cornerRadius صفر) في الإدراج والعرض وPDF —
            // وPDF يرسم عبر BoardShapeView نفسه. يبقى النوع لتوافق
            // المستندات القديمة لكنه يُرسم حاداً كالمستطيل.
            return Path(roundedRect: r, cornerRadius: 0)
        case .circle:
            let side = min(r.width, r.height)
            return Path(ellipseIn: CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side))
        case .ellipse, .sphere:
            return Path(ellipseIn: r)
        case .triangle, .pyramid:
            return polygon([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        case .rightTriangle:
            return polygon([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)])
        case .diamond:
            return polygon([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
        case .pentagon:
            return regularPolygon(sides: 5, in: r)
        case .hexagon:
            return regularPolygon(sides: 6, in: r, rotation: 0)
        case .star:
            let center = CGPoint(x: r.midX, y: r.midY)
            let outer = min(r.width, r.height) / 2
            let inner = outer * 0.45
            let points = (0..<10).map { i -> CGPoint in
                let radius = i % 2 == 0 ? outer : inner
                let angle = -Double.pi / 2 + Double(i) * Double.pi / 5
                return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
            }
            return polygon(points)
        case .arrowRight, .arrowLeft, .arrowUp, .arrowDown:
            let w = r.width, h = r.height
            let points: [CGPoint] = [
                CGPoint(x: 0, y: 0.35), CGPoint(x: 0.6, y: 0.35), CGPoint(x: 0.6, y: 0.1),
                CGPoint(x: 1, y: 0.5), CGPoint(x: 0.6, y: 0.9), CGPoint(x: 0.6, y: 0.65), CGPoint(x: 0, y: 0.65)
            ]
            let mapped = points.map { point -> CGPoint in
                switch kind {
                case .arrowRight: return CGPoint(x: r.minX + point.x * w, y: r.minY + point.y * h)
                case .arrowLeft: return CGPoint(x: r.maxX - point.x * w, y: r.minY + point.y * h)
                case .arrowDown: return CGPoint(x: r.minX + point.y * w, y: r.minY + point.x * h)
                default: return CGPoint(x: r.minX + point.y * w, y: r.maxY - point.x * h)
                }
            }
            return polygon(mapped)
        case .cube:
            let dx = r.width * 0.28, dy = r.height * 0.28
            return polygon([
                CGPoint(x: r.minX, y: r.minY + dy), CGPoint(x: r.minX + dx, y: r.minY),
                CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY - dy),
                CGPoint(x: r.maxX - dx, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)
            ])
        case .cylinder:
            var path = Path()
            path.move(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.14))
            path.addLine(to: CGPoint(x: r.minX, y: r.maxY - r.height * 0.14))
            path.addArc(center: CGPoint(x: r.midX, y: r.maxY - r.height * 0.14), radius: r.width / 2,
                        startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.14))
            path.addArc(center: CGPoint(x: r.midX, y: r.minY + r.height * 0.14), radius: r.width / 2,
                        startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
            path.closeSubpath()
            return path
        case .cone:
            return polygon([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY - r.height * 0.12), CGPoint(x: r.minX, y: r.maxY - r.height * 0.12)])
        case .trapezoid:
            return polygon([CGPoint(x: r.minX + r.width * 0.22, y: r.minY), CGPoint(x: r.maxX - r.width * 0.22, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        case .parallelogram:
            return polygon([CGPoint(x: r.minX + r.width * 0.25, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX - r.width * 0.25, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        }
    }

    static func detailPath(kind: BoardShapeKind, in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 2, dy: 2)
        var path = Path()
        switch kind {
        case .cube:
            let dx = r.width * 0.28, dy = r.height * 0.28
            path.move(to: CGPoint(x: r.minX, y: r.minY + dy))
            path.addLine(to: CGPoint(x: r.maxX - dx, y: r.minY + dy))
            path.addLine(to: CGPoint(x: r.maxX - dx, y: r.maxY))
            path.move(to: CGPoint(x: r.maxX - dx, y: r.minY + dy))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        case .cylinder, .cone:
            let ellipseRect = CGRect(x: r.minX, y: (kind == .cone ? r.maxY - r.height * 0.24 : r.minY), width: r.width, height: r.height * 0.24)
            path.addEllipse(in: ellipseRect)
        case .sphere:
            path.addEllipse(in: CGRect(x: r.minX + r.width * 0.28, y: r.minY, width: r.width * 0.44, height: r.height))
            path.addEllipse(in: CGRect(x: r.minX, y: r.minY + r.height * 0.3, width: r.width, height: r.height * 0.4))
        case .pyramid:
            path.move(to: CGPoint(x: r.midX, y: r.minY))
            path.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        default:
            break
        }
        return path
    }
}

/// رسم نص خلية جدول فقرةً فقرة باتجاه ومحاذاة مستقلين لكل سطر
/// (بما فيه الضبط الكامل واتجاه أساس الفقرة للمختلط عربي/إنجليزي،
/// وهو ما لا يوفّره SwiftUI Text). العرض وPDF يرسمان BoardTableView
/// نفسه فالنتيجة واحدة. إن تجاوز النص ارتفاع الخلية صغُر الخط
/// تدريجياً حتى ٠٫٤٥ كما كان minimumScaleFactor يفعل، ثم يُقصّ.
private struct TableCellTextLabel: UIViewRepresentable {
    let attributed: NSAttributedString
    /// بصمة الأنماط/الخط/اللون: تغيير المحاذاة وحدها بنفس النص
    /// والأبعاد يجب أن يعيد الرسم، فلا يكفي النص مفتاحاً للتخزين.
    let styleKey: String
    let width: CGFloat
    let maxHeight: CGFloat

    final class Coordinator {
        var key = ""
        var fitted = NSAttributedString()
        var fittedHeight: CGFloat = 0
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.backgroundColor = .clear
        label.isUserInteractionEnabled = false
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let fitted = fittedText(context: context)
        if label.attributedText != fitted.text {
            label.attributedText = fitted.text
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel,
                      context: Context) -> CGSize? {
        let fitted = fittedText(context: context)
        return CGSize(width: width, height: fitted.height)
    }

    /// النص بعد التصغير اللازم ليناسب ارتفاع الخلية، مع تخزين
    /// مؤقت بمفتاح المحتوى والأبعاد حتى لا يُقاس عند كل رسم.
    private func fittedText(context: Context)
        -> (text: NSAttributedString, height: CGFloat) {
        let coordinator = context.coordinator
        let key = "\(attributed.string)|\(styleKey)|"
            + "\(Int(width.rounded()))x\(Int(maxHeight.rounded()))"
        if coordinator.key == key {
            return (coordinator.fitted, coordinator.fittedHeight)
        }
        var scale: CGFloat = 1
        var text = attributed
        var height = measuredHeight(text)
        if height > maxHeight, maxHeight > 1 {
            // بحث ثنائي عن أكبر معامل تصغير يناسب الارتفاع.
            var low: CGFloat = 0.45
            var high: CGFloat = 1
            for _ in 0..<7 {
                let mid = (low + high) / 2
                if measuredHeight(scaled(attributed, by: mid)) <= maxHeight {
                    low = mid
                } else {
                    high = mid
                }
            }
            scale = low
            text = scaled(attributed, by: scale)
            height = measuredHeight(text)
        }
        coordinator.key = key
        coordinator.fitted = text
        coordinator.fittedHeight = height
        return (text, height)
    }

    private func measuredHeight(_ text: NSAttributedString) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let rect = text.boundingRect(
            with: CGSize(width: max(width, 1),
                         height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil)
        return rect.height.isFinite ? ceil(rect.height) : 0
    }

    private func scaled(_ text: NSAttributedString,
                        by scale: CGFloat) -> NSAttributedString {
        guard scale < 1 else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        let full = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.font, in: full) { value, range, _ in
            if let font = value as? UIFont {
                result.addAttribute(
                    .font,
                    value: font.withSize(max(font.pointSize * scale, 1)),
                    range: range)
            }
        }
        result.enumerateAttribute(.paragraphStyle, in: full) { value, range, _ in
            if let style = (value as? NSParagraphStyle)?.mutableCopy()
                as? NSMutableParagraphStyle {
                style.minimumLineHeight *= scale
                style.maximumLineHeight *= scale
                result.addAttribute(.paragraphStyle, value: style,
                                    range: range)
            }
        }
        return result
    }
}

struct BoardTableView: View {
    let table: BoardTableObject
    var editingRow: Int? = nil
    var editingCol: Int? = nil
    var editingDraft: String = ""
    var onTapCell: ((Int, Int) -> Void)? = nil
    /// عند وجوده تظهر مقابض حدود الأعمدة/الصفوف (مثل Pages) ويُحفظ السحب مرة واحدة عند الإفلات.
    var onCommitFractions: (([CGFloat], [CGFloat]) -> Void)? = nil
    @State private var previewColumns: [CGFloat]?
    @State private var previewRows: [CGFloat]?
    var body: some View {
        GeometryReader { geo in
            let colFractions = previewColumns ?? table.resolvedColumnFractions
            let rowFractions = previewRows ?? table.resolvedRowFractions
            // لا فهرس خارج النطاق لو اختلف عدد الكسور عن عدد الخانات.
            let rows = max(min(table.rowCount, rowFractions.count), 0)
            let cols = max(min(table.columnCount, colFractions.count), 0)
            let colX = cumulative(colFractions, total: geo.size.width)
            let rowY = cumulative(rowFractions, total: geo.size.height)
            let textColor = table.textColorHex.flatMap { UIColor(hex: $0) }.map { Color(uiColor: $0) } ?? Color.black
            ZStack(alignment: .topLeading) {
                tableCells(rows: rows, cols: cols, colX: colX, rowY: rowY, textColor: textColor)
                tableHandles(rows: rows, cols: cols, colX: colX, rowY: rowY, size: geo.size)
            }
            .background(Color.white)
            .overlay(Rectangle().stroke(Color.gray.opacity(0.8), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func tableCells(rows: Int, cols: Int, colX: [CGFloat], rowY: [CGFloat], textColor: Color) -> some View {
        // RTL مثل Pages العربي: العمود الأول A أقصى اليمين
        // والأعمدة تتتابع يساراً، فموضع الخلية معكوس أفقياً.
        GeometryReader { geo in
            ForEach(0..<rows, id: \.self) { row in
                ForEach(0..<cols, id: \.self) { col in
                    cellView(row: row, col: col,
                             width: max(colX[col + 1] - colX[col], 1),
                             height: max(rowY[row + 1] - rowY[row], 1),
                             textColor: textColor)
                        .position(x: geo.size.width
                                  - (colX[col] + colX[col + 1]) / 2,
                                  y: (rowY[row] + rowY[row + 1]) / 2)
                }
            }
        }
    }

    private func cellView(row: Int, col: Int, width: CGFloat, height: CGFloat, textColor: Color) -> some View {
        let isEditing: Bool = editingRow == row && editingCol == col
        let below: String = isEditing ? editingDraft + "▏" : cellText(row: row, col: col)
        let cellImage: BoardTableCellImage? = table.cellImage(row: row, col: col)
        // لون الخلية وحدها إن وُجد، وإلا لون الجدول كله
        // (textColor الممرَّر). PDF/التصدير يرسمان هذا العرض
        // نفسه بـ ImageRenderer فيتبعان لون كل خلية تلقائياً.
        let cellColor: Color = table.cellTextColorHex(row: row, col: col)
            .flatMap { UIColor(hex: $0) }
            .map { Color(uiColor: $0) } ?? textColor
        let background: Color = isEditing ? PagesTheme.selection.opacity(0.14) : Color.white
        let borderColor: Color = isEditing ? PagesTheme.selection : Color.gray.opacity(0.55)
        let borderWidth: CGFloat = isEditing ? 2 : 0.5
        // مساحة النص داخل حشوة الخلية؛ كل فقرة تُرسم باتجاهها
        // ومحاذاتها المستقلين (فوق الصورة وتحتها على حد سواء).
        let textWidth = max(width - 8, 1)
        let textHeight = max(height - 6, 1)
        return VStack(spacing: 4) {
            if let cellImage {
                if !cellImage.textAbove.isEmpty {
                    cellLabel(cellImage.textAbove, textColor: cellColor,
                              bold: false,
                              styles: cellImage.textAboveParagraphStyles ?? [],
                              width: textWidth, maxHeight: textHeight)
                }
                cellImageView(cellImage, cellWidth: width, cellHeight: height)
            }
            if !below.isEmpty || cellImage == nil {
                cellLabel(below, textColor: cellColor,
                          bold: isBoldCell(row: row, col: col),
                          styles: table.paragraphStyles(row: row, col: col),
                          width: textWidth, maxHeight: textHeight)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .frame(width: width, height: height)
        .clipped()
        .background(background)
        .overlay(Rectangle().stroke(borderColor, lineWidth: borderWidth))
        .contentShape(Rectangle())
        .onTapGesture { onTapCell?(row, col) }
    }

    private func cellText(row: Int, col: Int) -> String {
        guard row >= 0, col >= 0, row < table.cells.count, col < table.cells[row].count else { return "" }
        return table.cells[row][col]
    }

    private func cellLabel(_ value: String, textColor: Color, bold: Bool,
                           styles: [ParagraphStyle],
                           width: CGFloat, maxHeight: CGFloat) -> some View {
        let attributed = TextFlow.tableCellAttributed(
            value,
            font: .systemFont(ofSize: table.fontSize,
                              weight: bold ? .bold : .regular),
            lineSpacing: table.lineSpacing, color: UIColor(textColor),
            paragraphStyles: styles)
        let styleKey = styles.map {
            "\($0.alignment?.rawValue ?? "-")/"
                + "\($0.rightToLeft.map { $0 ? "rtl" : "ltr" } ?? "-")"
        }.joined(separator: ",")
            + "|\(table.fontSize)|\(table.lineSpacing)|\(bold)"
            // لون هذه الخلية فعلياً (لا لون الجدول كله): تغيير
            // لون خلية وحدها يجب أن يعيد رسمها وحدها.
            + "|\(UIColor(textColor).hexString)"
        return TableCellTextLabel(attributed: attributed,
                                  styleKey: styleKey,
                                  width: width, maxHeight: maxHeight)
    }

    /// الصورة تأخذ مساحتها داخل الخلية بين النصين، وتصغر عند الحاجة
    /// حتى لا تخرج عن الخلية أو تدفع الجدول خارج الهامش.
    @ViewBuilder
    private func cellImageView(_ cellImage: BoardTableCellImage, cellWidth: CGFloat, cellHeight: CGFloat) -> some View {
        let aspectRatio: CGFloat = cellImage.aspectRatio.isFinite
            ? min(max(cellImage.aspectRatio, 0.05), 20) : 1
        let availableWidth: CGFloat = max(cellWidth - 8, 1)
        let wantedWidth: CGFloat = availableWidth * min(max(cellImage.widthFraction, 0), 1)
        let maxHeight: CGFloat = max(cellHeight - table.fontSize * table.lineSpacing * 2 - 16, 20)
        let imageHeight: CGFloat = min(wantedWidth / aspectRatio, maxHeight)
        let imageWidth: CGFloat = imageHeight * aspectRatio
        if let uiImage = cellImage.image {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(width: imageWidth, height: imageHeight)
                .clipped()
        } else {
            Rectangle()
                .fill(Color.gray.opacity(0.15))
                .frame(width: imageWidth, height: imageHeight)
                .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
        }
    }

    @ViewBuilder
    private func tableHandles(rows: Int, cols: Int, colX: [CGFloat], rowY: [CGFloat], size: CGSize) -> some View {
                if onCommitFractions != nil {
                    // مقابض حدود الأعمدة على الحافة العلوية، والصفوف على الحافة الجانبية.
                    ForEach(0..<max(cols - 1, 0), id: \.self) { col in
                        // المقبض مرئي على الحافة العلوية لكن منطقة لمسه
                        // 44×44 داخل الجدول (اللمس خارج إطاره لا يصل).
                        Capsule().fill(PagesTheme.selection).frame(width: 6, height: 26)
                            .offset(y: -16)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .position(x: size.width - colX[col + 1], y: 22)
                            .highPriorityGesture(DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    // RTL: العمود يمين حده، فسحب الحد
                                    // لليسار يوسّعه ولليمين يضيّقه،
                                    // والعرض الكلي الكامل ثابت.
                                    previewColumns = adjusted(table.resolvedColumnFractions, at: col,
                                                              delta: -value.translation.width / max(size.width, 1))
                                }
                                .onEnded { _ in
                                    if let previewColumns { onCommitFractions?(previewColumns, table.resolvedRowFractions) }
                                    previewColumns = nil
                                })
                    }
                    ForEach(0..<max(rows - 1, 0), id: \.self) { row in
                        // على الحافة اليسرى حتى لا تتنازع مع مقبض عدد
                        // الأعمدة على الحافة اليمنى، ولمسها 44×44 داخلاً.
                        Capsule().fill(PagesTheme.selection).frame(width: 26, height: 6)
                            .offset(x: -16)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .position(x: 22, y: rowY[row + 1])
                            .highPriorityGesture(DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    previewRows = adjusted(table.resolvedRowFractions, at: row,
                                                           delta: value.translation.height / max(size.height, 1))
                                }
                                .onEnded { _ in
                                    if let previewRows { onCommitFractions?(table.resolvedColumnFractions, previewRows) }
                                    previewRows = nil
                                })
                    }
                }
    }
    private func cumulative(_ fractions: [CGFloat], total: CGFloat) -> [CGFloat] {
        var points: [CGFloat] = [0]
        for fraction in fractions { points.append(points[points.count - 1] + fraction * total) }
        points[points.count - 1] = total
        return points
    }

    /// نقل نسبة بين جارين مع حد أدنى لكل منهما، والمجموع ثابت.
    private func adjusted(_ fractions: [CGFloat], at index: Int, delta: CGFloat) -> [CGFloat] {
        guard fractions.indices.contains(index), fractions.indices.contains(index + 1) else { return fractions }
        var result = fractions
        let pair = fractions[index] + fractions[index + 1]
        let first = min(max(fractions[index] + delta, 0.05), max(pair - 0.05, 0.05))
        result[index] = first
        result[index + 1] = pair - first
        return result
    }

    private func isBoldCell(row: Int, col: Int) -> Bool {
        // شكل موحد: لا صف رأس عريض؛ يبقى صف «المجموع» وحده عريضاً.
        if row >= 0, row < table.cells.count, let first = table.cells[row].first,
           first.trimmingCharacters(in: .whitespaces) == "المجموع" { return true }
        return false
    }
}

struct BoardTableEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var table: BoardTableObject
    @State private var selectedRow = 0
    @State private var selectedCol = 0
    @State private var showCellPhotoPicker = false
    @State private var showCellFilePicker = false
    @State private var cellImageError: String?
    let onSave: (BoardTableObject) -> Void

    init(table: BoardTableObject, onSave: @escaping (BoardTableObject) -> Void) {
        _table = State(initialValue: table)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BoardTableView(table: table, onTapCell: { row, col in
                        selectedRow = row
                        selectedCol = col
                    })
                        .frame(height: max(table.h, 120))
                    totalsBar
                    HStack(spacing: 12) {
                        Stepper("حجم الخط: \(Int(table.fontSize))", value: $table.fontSize, in: 8...36, step: 1)
                    }
                    HStack(spacing: 12) {
                        Text("تباعد الأسطر: \(String(format: "%.2f", table.lineSpacing))")
                        Slider(value: $table.lineSpacing, in: 1.0...2.5, step: 0.25)
                    }
                    cellImageSection
                    cellParagraphStylesSection
                    HStack(spacing: 10) {
                        Button { addRow() } label: { Label("صف +", systemImage: "plus") }
                        Button { removeRow() } label: { Label("صف −", systemImage: "minus") }
                        Button { addColumn() } label: { Label("عمود +", systemImage: "plus") }
                        Button { removeColumn() } label: { Label("عمود −", systemImage: "minus") }
                    }
                    .buttonStyle(.bordered)
                    HStack(spacing: 10) {
                        Button { insertTotalsRow() } label: { Label("صف المجموع Σ", systemImage: "sum") }
                        Menu {
                            ForEach(0..<table.columnCount, id: \.self) { col in
                                Button("عمود \(columnLetter(col)) تصاعدياً") { sortByColumn(col, ascending: true) }
                                Button("عمود \(columnLetter(col)) تنازلياً") { sortByColumn(col, ascending: false) }
                            }
                        } label: { Label("ترتيب الصفوف", systemImage: "arrow.up.arrow.down") }
                    }
                    .buttonStyle(.bordered)
                    Menu {
                        // لون الجدول كله يلغي ألوان الخلايا المفردة،
                        // وإلا بقيت خلية ملوّنة وحدها فوق اختياره
                        // وبدا الزر بلا أثر عليها.
                        Button("أسود") { setWholeTableColor(UIColor.black) }
                        Button("أحمر") { setWholeTableColor(UIColor.systemRed) }
                        Button("أزرق") { setWholeTableColor(UIColor.systemBlue) }
                        Button("أخضر") { setWholeTableColor(UIColor.systemGreen) }
                    } label: {
                        Label("لون نص الجدول", systemImage: "paintpalette")
                    }
                    ForEach(0..<table.rowCount, id: \.self) { row in
                        HStack(spacing: 8) {
                            Text("\(row + 1)").font(.caption).foregroundStyle(.secondary).frame(width: 22)
                            ForEach(0..<table.columnCount, id: \.self) { col in
                                TextField(columnLetter(col), text: cellBinding(row: row, col: col), axis: .vertical)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: table.fontSize))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(1...4)
                            }
                        }
                    }
                }
                .padding()
                .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 16))
                .padding()
            }
            .background(PagesTheme.groupedBackground)
            .navigationTitle("تحرير الجدول")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: table.fontSize) { _, _ in saveFormatPreferences() }
            .onChange(of: table.lineSpacing) { _, _ in saveFormatPreferences() }
            .sheet(isPresented: $showCellPhotoPicker) {
                BoardPhotoImporter(onPick: { image in
                    showCellPhotoPicker = false
                    insertCellImage(image)
                }, onReject: {
                    showCellPhotoPicker = false
                    cellImageError = "تعذّر تحميل الصورة المحددة."
                })
            }
            .sheet(isPresented: $showCellFilePicker) {
                BoardFileImporter(onPickImage: { image in
                    showCellFilePicker = false
                    insertCellImage(image)
                }, onPickVideo: { _, _ in
                    showCellFilePicker = false
                    cellImageError = "اختر صورة لا فيديو لخلية الجدول."
                }, onReject: {
                    showCellFilePicker = false
                    cellImageError = "تعذّر تحميل الملف المحدد."
                })
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 12) {
                    Button("إلغاء") { dismiss() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    Button("حفظ") { saveFormatPreferences(); onSave(table); dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(PagesTheme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(PagesTheme.groupedBackground)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: صورة الخلية المحددة: نص فوقها وتحتها داخل نفس الخلية

    private var selectedCellImage: BoardTableCellImage? {
        table.cellImage(row: selectedRow, col: selectedCol)
    }

    @ViewBuilder private var cellImageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("صورة الخلية (صف \(selectedRow + 1) · عمود \(columnLetter(selectedCol)))")
                .font(.headline)
            Text("انقر أي خلية في المعاينة أعلاه لاختيارها، ثم أدرج صورة داخلها واكتب فوقها وتحتها.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { showCellPhotoPicker = true } label: {
                    Label("صورة من المكتبة", systemImage: "photo.on.rectangle")
                }
                Button { showCellFilePicker = true } label: {
                    Label("صورة من الملفات", systemImage: "folder")
                }
                if selectedCellImage != nil {
                    Button(role: .destructive) { removeCellImage() } label: {
                        Label("حذف الصورة", systemImage: "trash")
                    }
                }
            }
            .buttonStyle(.bordered)
            if let cellImageError {
                Text(cellImageError).font(.footnote).foregroundStyle(.red)
            }
            if selectedCellImage != nil {
                TextField("نص فوق الصورة", text: textAboveBinding, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: table.fontSize))
                    .lineLimit(1...4)
                TextField("نص تحت الصورة", text: cellBinding(row: selectedRow, col: selectedCol), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: table.fontSize))
                    .lineLimit(1...4)
                HStack(spacing: 12) {
                    Text("حجم الصورة")
                    Slider(value: imageWidthBinding, in: 0.3...1.0, step: 0.05)
                }
            }
        }
    }

    // MARK: اتجاه ومحاذاة كل سطر داخل الخلية المحددة

    /// لكل فقرة في الخلية المحددة (نص فوق الصورة إن وجدت، ثم نص
    /// الخلية تحتها) أزرار اتجاه ومحاذاة مستقلة: تغيير سطر لا
    /// يمسّ بقية الأسطر. Enter في حقول النص ينشئ سطراً جديداً
    /// يرث اتجاه ومحاذاة سابقه.
    @ViewBuilder private var cellParagraphStylesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("اتجاه ومحاذاة أسطر الخلية (صف \(selectedRow + 1) · عمود \(columnLetter(selectedCol)))")
                .font(.headline)
            Text("كل سطر مستقل: اختر RTL أو LTR ومحاذاته وحده. الأسطر بلا اختيار تبقى وسطاً باتجاه أول حرف فيها.")
                .font(.footnote).foregroundStyle(.secondary)
            if let image = selectedCellImage, !image.textAbove.isEmpty {
                Text("نص فوق الصورة").font(.subheadline.bold())
                paragraphStyleRows(
                    text: image.textAbove,
                    styles: image.textAboveParagraphStyles ?? []
                ) { updated in
                    var copy = image
                    copy.textAboveParagraphStyles = updated.isEmpty
                        ? nil : updated
                    table.setCellImage(copy, row: selectedRow,
                                       col: selectedCol)
                }
            }
            if selectedCellImage != nil {
                Text("نص تحت الصورة").font(.subheadline.bold())
            }
            paragraphStyleRows(
                text: cellBinding(row: selectedRow, col: selectedCol)
                    .wrappedValue,
                styles: table.paragraphStyles(row: selectedRow,
                                              col: selectedCol)
            ) { updated in
                table.setCellParagraphStyles(updated, row: selectedRow,
                                             col: selectedCol)
            }
        }
    }

    @ViewBuilder
    private func paragraphStyleRows(
        text: String, styles: [ParagraphStyle],
        onChange: @escaping ([ParagraphStyle]) -> Void
    ) -> some View {
        let lines = text.components(separatedBy: "\n")
        ForEach(lines.indices, id: \.self) { index in
            let line = lines[index]
            let effective = TextFlow.effectiveParagraphStyle(
                line, arabic: true, defaultAlignment: .center,
                style: styles.indices.contains(index) ? styles[index] : nil)
            HStack(spacing: 8) {
                Text("سطر \(index + 1)")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Text(line.isEmpty ? "—" : line)
                    .font(.caption).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                editorStyleButton(title: "RTL",
                                  active: effective.rightToLeft == true) {
                    onChange(ParagraphStyle.applyingDirection(
                        rightToLeft: true, to: styles, paragraph: index,
                        line: line, defaultAlignment: .center))
                }
                editorStyleButton(title: "LTR",
                                  active: effective.rightToLeft == false) {
                    onChange(ParagraphStyle.applyingDirection(
                        rightToLeft: false, to: styles, paragraph: index,
                        line: line, defaultAlignment: .center))
                }
                editorStyleButton(systemImage: "text.alignright",
                                  active: effective.alignment == .right) {
                    onChange(ParagraphStyle.applying(
                        alignment: .right, to: styles, paragraph: index))
                }
                editorStyleButton(systemImage: "text.aligncenter",
                                  active: effective.alignment == .center) {
                    onChange(ParagraphStyle.applying(
                        alignment: .center, to: styles, paragraph: index))
                }
                editorStyleButton(systemImage: "text.alignleft",
                                  active: effective.alignment == .left) {
                    onChange(ParagraphStyle.applying(
                        alignment: .left, to: styles, paragraph: index))
                }
                editorStyleButton(systemImage: "text.justify",
                                  active: effective.alignment == .justified) {
                    onChange(ParagraphStyle.applying(
                        alignment: .justified, to: styles, paragraph: index))
                }
            }
        }
    }

    private func editorStyleButton(title: String? = nil,
                                   systemImage: String? = nil,
                                   active: Bool,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                } else {
                    Text(title ?? "").font(.caption.bold())
                }
            }
            .frame(minWidth: 38, minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .tint(active ? PagesTheme.accent : Color.secondary)
        .accessibilityLabel(title ?? systemImage ?? "")
    }

    private var textAboveBinding: Binding<String> {
        Binding(
            get: { selectedCellImage?.textAbove ?? "" },
            set: { newValue in
                guard var image = selectedCellImage else { return }
                // أنماط فقرات نص فوق الصورة تُزاح مع تعديله،
                // وEnter يرث اتجاه ومحاذاة سابقه.
                let adjusted = ParagraphStyle.adjusted(
                    image.textAboveParagraphStyles ?? [],
                    from: image.textAbove, to: newValue,
                    defaultAlignment: .center)
                image.textAbove = newValue
                image.textAboveParagraphStyles = adjusted.isEmpty
                    ? nil : adjusted
                table.setCellImage(image, row: selectedRow, col: selectedCol)
            }
        )
    }

    private var imageWidthBinding: Binding<CGFloat> {
        Binding(
            get: { selectedCellImage?.widthFraction ?? 0.92 },
            set: { newValue in
                guard var image = selectedCellImage else { return }
                image.widthFraction = min(max(newValue, 0.3), 1)
                table.setCellImage(image, row: selectedRow, col: selectedCol)
                growRowForImage(row: selectedRow, col: selectedCol)
            }
        )
    }

    private func saveFormatPreferences() {
        BoardTableFormatPreferences.save(fontSize: table.fontSize, lineSpacing: table.lineSpacing)
    }

    private func setWholeTableColor(_ color: UIColor) {
        table.textColorHex = color.hexString
        table.cellTextColorHexes = nil
    }

    private func insertCellImage(_ uiImage: UIImage) {
        guard let saved = BoardTableImageStore.save(uiImage) else {
            cellImageError = "تعذّر حفظ الصورة داخل الخلية."
            return
        }
        cellImageError = nil
        let previous = selectedCellImage
        let image = BoardTableCellImage(fileName: saved.fileName,
                                        aspectRatio: saved.aspectRatio,
                                        widthFraction: previous?.widthFraction ?? 0.92,
                                        textAbove: previous?.textAbove ?? "",
                                        textAboveParagraphStyles: previous?.textAboveParagraphStyles)
        table.setCellImage(image, row: selectedRow, col: selectedCol)
        growRowForImage(row: selectedRow, col: selectedCol)
    }

    private func removeCellImage() {
        // يبقى النص فوق/تحت: يُدمج في نص الخلية حتى لا يضيع، والملف
        // يبقى على القرص ليصلح التراجع (نفس سلوك فيديو الصفحة).
        if let image = selectedCellImage, !image.textAbove.isEmpty {
            table.normalizeCells()
            if selectedRow >= 0, selectedCol >= 0, selectedRow < table.cells.count, selectedCol < table.cells[selectedRow].count {
                let below = table.cells[selectedRow][selectedCol]
                table.cells[selectedRow][selectedCol] = below.isEmpty ? image.textAbove : image.textAbove + "\n" + below
                // أنماط فقرات النصين تندمج بنفس ترتيب الدمج فلا
                // يفقد أي سطر اتجاهه أو محاذاته بحذف الصورة.
                let aboveStyles = image.textAboveParagraphStyles ?? []
                let belowStyles = table.paragraphStyles(
                    row: selectedRow, col: selectedCol)
                let aboveCount = ParagraphStyle.paragraphCount(
                    in: image.textAbove)
                var merged = aboveStyles
                if merged.count < aboveCount {
                    merged += Array(repeating: ParagraphStyle(),
                                    count: aboveCount - merged.count)
                }
                if !below.isEmpty { merged += belowStyles }
                table.setCellParagraphStyles(merged, row: selectedRow,
                                             col: selectedCol)
            }
        }
        table.setCellImage(nil, row: selectedRow, col: selectedCol)
    }

    /// يكبر ارتفاع الصف ليناسب الصورة ونصيها؛ الجدول كله يُقيَّد داخل
    /// الهامش عند الحفظ في EditorSession وتصغر الصورة عند الحاجة.
    private func growRowForImage(row: Int, col: Int) {
        guard let image = table.cellImage(row: row, col: col) else { return }
        table.normalizeCells()
        let colFractions = table.resolvedColumnFractions
        let rowFractions = table.resolvedRowFractions
        guard colFractions.indices.contains(col), rowFractions.indices.contains(row) else { return }
        let aspectRatio: CGFloat = image.aspectRatio.isFinite
            ? min(max(image.aspectRatio, 0.05), 20) : 1
        let cellWidth: CGFloat = table.w * colFractions[col]
        let imageHeight: CGFloat = max(cellWidth - 8, 0) * min(max(image.widthFraction, 0), 1) / aspectRatio
        let lineHeight: CGFloat = table.fontSize * table.lineSpacing
        var needed: CGFloat = imageHeight + 18
        if !image.textAbove.isEmpty { needed += lineHeight + 4 }
        if !cellBinding(row: row, col: col).wrappedValue.isEmpty { needed += lineHeight + 4 }
        let currentRowHeight: CGFloat = table.h * rowFractions[row]
        guard needed > currentRowHeight else { return }
        let delta: CGFloat = needed - currentRowHeight
        var heights: [CGFloat] = rowFractions.map { $0 * table.h }
        heights[row] += delta
        table.h += delta
        table.rowFractions = heights.map { $0 / max(table.h, 1) }
    }

    // MARK: جدول المهندس الذكي: مجاميع ومتوسطات حية وترتيب (أرقام عربية/إنجليزية)
    @ViewBuilder private var totalsBar: some View {
        let stats = (0..<table.columnCount).compactMap { col -> (Int, Double, Int)? in
            let st = columnStats(col)
            return st.count > 0 ? (col, st.sum, st.count) : nil
        }
        if !stats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(stats.indices, id: \.self) { i in
                        let item = stats[i]
                        Text("\(columnLetter(item.0))  Σ \(formatNumber(item.1))  ⌀ \(formatNumber(item.1 / Double(max(item.2, 1))))")
                            .font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Color.teal.opacity(0.16)))
                    }
                }
            }
        }
    }

    private var dataRowIndices: [Int] {
        table.cells.indices.filter { row in
            if table.cells[row].first?.trimmingCharacters(in: .whitespaces) == "المجموع" { return false }
            return true
        }
    }

    private func columnStats(_ col: Int) -> (sum: Double, count: Int) {
        var sum = 0.0
        var count = 0
        for row in dataRowIndices where col < table.cells[row].count {
            if let value = parseNumber(table.cells[row][col]) { sum += value; count += 1 }
        }
        return (sum, count)
    }

    private func insertTotalsRow() {
        table.normalizeCells()
        var totals = Array(repeating: "", count: table.columnCount)
        if !totals.isEmpty { totals[0] = "المجموع" }
        for col in 0..<table.columnCount {
            let st = columnStats(col)
            if st.count > 0 && col != 0 { totals[col] = formatNumber(st.sum) }
            if st.count > 0 && col == 0 && table.columnCount == 1 { totals[col] = formatNumber(st.sum) }
        }
        if let last = table.cells.last, last.first?.trimmingCharacters(in: .whitespaces) == "المجموع" {
            table.cells[table.cells.count - 1] = totals
        } else {
            table.cells.append(totals)
            table.h += max(table.fontSize * table.lineSpacing * 1.6, 24)
        }
        table.normalizeCells()
    }

    private func sortByColumn(_ col: Int, ascending: Bool) {
        table.normalizeCells()
        var body = table.cells
        var totalsRow: [[String]] = []
        if let last = body.last, last.first?.trimmingCharacters(in: .whitespaces) == "المجموع" {
            totalsRow = [last]; body.removeLast()
        }
        // صور الخلايا وأنماط فقراتها وألوانها تسافر مع صفوفها عند
        // الترتيب، فلا ينتقل اتجاه/محاذاة/لون سطر لخلية أخرى.
        let cols = max(table.columnCount, 1)
        var imageRows: [[BoardTableCellImage?]] = table.cellImages
            ?? Array(repeating: Array<BoardTableCellImage?>(
                repeating: nil, count: cols), count: body.count)
        var styleRows: [[[ParagraphStyle]]] = table.cellParagraphStyles
            ?? Array(repeating: Array(repeating: [ParagraphStyle](),
                                      count: cols), count: body.count)
        var colorRows: [[String?]] = table.cellTextColorHexes
            ?? Array(repeating: Array<String?>(
                repeating: nil, count: cols), count: body.count)
        var totalsImageRow: [[BoardTableCellImage?]] = []
        var totalsStyleRow: [[[ParagraphStyle]]] = []
        var totalsColorRow: [[String?]] = []
        if !totalsRow.isEmpty, imageRows.count == body.count + 1 {
            totalsImageRow = [imageRows[imageRows.count - 1]]
            imageRows.removeLast()
        }
        if !totalsRow.isEmpty, styleRows.count == body.count + 1 {
            totalsStyleRow = [styleRows[styleRows.count - 1]]
            styleRows.removeLast()
        }
        if !totalsRow.isEmpty, colorRows.count == body.count + 1 {
            totalsColorRow = [colorRows[colorRows.count - 1]]
            colorRows.removeLast()
        }
        // شبكة ناقصة الأبعاد (ملف قديم/تالف) تُستكمل فارغة حتى
        // يبقى الاقتران بالصفوف صحيحاً دائماً.
        while imageRows.count < body.count {
            imageRows.append(Array<BoardTableCellImage?>(
                repeating: nil, count: cols))
        }
        while styleRows.count < body.count {
            styleRows.append(Array(repeating: [ParagraphStyle](),
                                   count: cols))
        }
        while colorRows.count < body.count {
            colorRows.append(Array<String?>(repeating: nil, count: cols))
        }
        let paired = zip(body, zip(imageRows, zip(styleRows, colorRows)))
            .sorted { pairA, pairB in
            let a = pairA.0
            let b = pairB.0
            let av = col < a.count ? a[col] : ""
            let bv = col < b.count ? b[col] : ""
            if let an = parseNumber(av), let bn = parseNumber(bv) {
                return ascending ? an < bn : an > bn
            }
            return ascending ? av < bv : av > bv
        }
        body = paired.map { $0.0 }
        imageRows = paired.map { $0.1.0 }
        styleRows = paired.map { $0.1.1.0 }
        colorRows = paired.map { $0.1.1.1 }
        table.cells = body + totalsRow
        let allImages = imageRows + totalsImageRow
        table.cellImages = allImages.allSatisfy {
            $0.allSatisfy { $0 == nil }
        } ? nil : allImages
        table.cellParagraphStyles = styleRows + totalsStyleRow
        table.cellTextColorHexes = colorRows + totalsColorRow
        table.normalizeCells()
    }

    private func parseNumber(_ raw: String) -> Double? {
        var text = raw
        let arabicDigits = Array("٠١٢٣٤٥٦٧٨٩")
        for (i, digit) in arabicDigits.enumerated() {
            text = text.replacingOccurrences(of: String(digit), with: String(i))
        }
        text = text.replacingOccurrences(of: "٫", with: ".")
        text = text.replacingOccurrences(of: "٬", with: "")
        if !text.contains("."), text.contains(",") {
            let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            let isThousands = parts.count > 1 && parts.dropFirst().allSatisfy { $0.count == 3 && $0.allSatisfy { $0.isNumber } }
            text = isThousands ? text.replacingOccurrences(of: ",", with: "") : text.replacingOccurrences(of: ",", with: ".")
        }
        var token = ""
        var started = false
        for ch in text {
            if ch.isNumber || ch == "." || ((ch == "-" || ch == "+") && !started) {
                token.append(ch); started = true
            } else if started {
                break
            }
        }
        guard token.contains(where: { $0.isNumber }) else { return nil }
        return Double(token)
    }

    private func formatNumber(_ value: Double) -> String {
        if value == value.rounded() && abs(value) < 1e12 { return String(Int(value)) }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private func columnLetter(_ col: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return (col >= 0 && col < letters.count) ? String(letters[col]) : "\(col + 1)"
    }

    private func cellBinding(row: Int, col: Int) -> Binding<String> {
        Binding(
            get: { (row >= 0 && col >= 0 && row < table.cells.count && col < table.cells[row].count) ? table.cells[row][col] : "" },
            set: { newValue in
                table.normalizeCells()
                if row >= 0 && col >= 0 && row < table.cells.count && col < table.cells[row].count {
                    // أنماط فقرات الخلية تُزاح مع تعديل نصها من
                    // المحرر أيضاً، وEnter يرث نمط سابقه.
                    let adjusted = ParagraphStyle.adjusted(
                        table.paragraphStyles(row: row, col: col),
                        from: table.cells[row][col], to: newValue,
                        defaultAlignment: .center)
                    table.cells[row][col] = newValue
                    table.setCellParagraphStyles(adjusted, row: row,
                                                 col: col)
                }
            }
        )
    }

    private func addRow() {
        table.rowFractions = nil
        table.normalizeCells()
        table.cells.append(Array(repeating: "", count: table.columnCount))
        table.normalizeCells()
        table.h += max(table.fontSize * table.lineSpacing * 1.6, 24)
    }
    private func removeRow() {
        // لا حذف صامت: الصف الأخير يُحذف فقط إن كان فارغاً تماماً
        // (نصاً وصوراً)، وحد أدنى صف واحد.
        table.normalizeCells()
        guard !table.cells.isEmpty else { return }
        let lastRow = table.cells.count - 1
        let lastRowHasContent = (0..<min(table.columnCount, table.cells[lastRow].count)).contains { col in
            !table.cells[lastRow][col].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || table.cellImage(row: lastRow, col: col) != nil
        }
        guard table.cells.count > 1, !lastRowHasContent else { return }
        table.rowFractions = nil
        if table.cells.count > 1 {
            // الارتفاع ينقص بنفس نسبة الصف المحذوف حتى لا تتمدد بقية الصفوف.
            table.h = max(table.h * CGFloat(table.cells.count - 1) / CGFloat(table.cells.count), 50)
            table.cells.removeLast()
            if var images = table.cellImages, !images.isEmpty {
                images.removeLast()
                table.cellImages = images
            }
            selectedRow = min(selectedRow, max(table.cells.count - 1, 0))
            table.normalizeCells()
        }
    }
    private func addColumn() {
        table.columnFractions = nil
        table.normalizeCells()
        for i in table.cells.indices { table.cells[i].append("") }
        table.normalizeCells()
    }
    private func removeColumn() {
        // لا حذف صامت: العمود الأخير يُحذف فقط إن كان فارغاً تماماً
        // (نصاً وصوراً)، وحد أدنى عمود واحد.
        table.normalizeCells()
        let lastCol = table.columnCount - 1
        guard lastCol >= 0 else { return }
        let lastColHasContent = table.cells.indices.contains { row in
            lastCol < table.cells[row].count
                && !table.cells[row][lastCol].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || table.cellImage(row: row, col: lastCol) != nil
        }
        guard table.columnCount > 1, !lastColHasContent else { return }
        table.columnFractions = nil
        if table.columnCount > 1 {
            for i in table.cells.indices { table.cells[i].removeLast() }
            selectedCol = min(selectedCol, max(table.columnCount - 1, 0))
            table.normalizeCells()
        }
    }
}

struct BoardShapeGalleryView: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (BoardShapeKind) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("أساسي").font(.headline)
                    galleryGrid(kinds: BoardShapeKind.allCases.filter { !$0.isGeometry })
                    Text("هندسة").font(.headline)
                    galleryGrid(kinds: BoardShapeKind.allCases.filter { $0.isGeometry })
                }
                .padding()
            }
            .background(PagesTheme.groupedBackground)
            .navigationTitle("أشكال")
            .navigationBarTitleDisplayMode(.inline)
            .pagesBottomDone(title: "إغلاق") { dismiss() }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func galleryGrid(kinds: [BoardShapeKind]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 12)], spacing: 12) {
            ForEach(kinds) { kind in
                Button {
                    onPick(kind)
                    dismiss()
                } label: {
                    VStack(spacing: 6) {
                        BoardShapeView(shape: BoardShapeObject(kind: kind, rect: CGRect(x: 0, y: 0, width: 56, height: 44)))
                            .frame(width: 56, height: 44)
                        Text(kind.displayName).font(.caption).foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(PagesTheme.card))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// يشغّل ترجمة آبل على الجهاز (iPadOS 18+) عربياً ↔ إنجليزياً
/// باتجاه تلقائي من لغة النص نفسه. prepareTranslation لا يعرض
/// شيئاً إن كانت حزمة اللغة مثبّتة؛ وإن غابت يعرض نظام آبل
/// تنزيلها مرة واحدة، وبدونه تفشل الترجمة دائماً.
@available(iOS 18.0, *)
private struct TranslationRunner: View {
    let source: String
    @Binding var result: String?
    @Binding var failed: Bool
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(config) { session in
                do {
                    try await session.prepareTranslation()
                    let response = try await session.translate(source)
                    result = response.targetText
                    failed = false
                } catch {
                    result = nil
                    failed = true
                }
            }
            .onAppear {
                let arabic = BoardPageEditor.isMostlyArabic(source)
                config = TranslationSession.Configuration(
                    source: Locale.Language(
                        identifier: arabic ? "ar" : "en"),
                    target: Locale.Language(
                        identifier: arabic ? "en" : "ar"))
            }
    }
}
