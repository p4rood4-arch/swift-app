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

enum BoardPageSpace { static let name = "boardPage" }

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
    let fingerDrawing: Bool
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
    @State private var selectionMoveOffset: CGSize = .zero
    @State private var selectionMoveBeforeExtras: PageExtras?
    @State private var selectionMoveBeforeDrawingData: Data?
    @State private var lastSelectionMoveTranslation: CGSize = .zero
    @State private var anchorDragOffsets: [UUID: CGSize] = [:]
    @StateObject private var audioAnchors = AudioAnchorRecorder.shared
    @State private var pendingImagePoint: CGPoint?
    @State private var objectDragOffsets: [UUID: CGSize] = [:]
    @State private var objectResizeOffsets: [UUID: CGSize] = [:]
    @State private var selectedShapeID: UUID?
    @State private var shapeLiveRects: [UUID: CGRect] = [:]
    @State private var editingTable: BoardTableObject?
    // تحرير خلية مباشرة داخل الجدول (بدون نافذة): الخلية + المسودة + لقطة ما قبل الكتابة.
    @State private var translateSourceText: String?
    @State private var translatedText: String?
    @State private var editingCellTableID: UUID?
    @State private var editingCellRow = 0
    @State private var editingCellCol = 0
    @State private var cellDraft = ""
    @State private var cellEditBeforeExtras: PageExtras?
    
    private let horizontalPagePadding: CGFloat = 0
    private let verticalPagePadding: CGFloat = 0
    private let minimumImageSide: CGFloat = 30
    
    var body: some View {
        GeometryReader { geometry in
            if let document = session.document(documentID), document.pages.indices.contains(pageIndex) {
                pageBody(page: document.pages[pageIndex], availableSize: geometry.size)
            } else {
                BoardEmptyState(title: "تعذّر فتح الصفحة", systemImage: "doc.badge.exclamationmark")
            }
        }
        .clipped()
        .sheet(isPresented: Binding(get: { translateSourceText != nil },
                                     set: { if !$0 { translateSourceText = nil; translatedText = nil } })) {
            translationSheet
        }
        .background {
            if #available(iOS 18.0, *), let source = translateSourceText {
                TranslationRunner(source: source, result: $translatedText)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) { cellEditBar }
        .onChange(of: cellDraft) { _, newValue in
            if let tableID = editingCellTableID {
                session.updateTableCellLive(tableID: tableID, row: editingCellRow, col: editingCellCol, text: newValue, documentID: documentID, pageIndex: pageIndex)
            }
        }
        .sheet(item: $capturedImage) { captured in CapturedImageSheet(captured: captured) { capturedImage = nil } }
        .onAppear { normalizePageIndex(); lastDeleteSelectionRequest = deleteSelectionRequest; showMarginGuides = false; prefetchAdjacentPages() }
        .onChange(of: tool) {
            if !imagesInteractive { selectedImageIDs.removeAll() }
            if tool != .select { committedSelectionRect = nil; selectionRectStart = nil; selectionRectCurrent = nil }
            selectedShapeID = nil; shapeLiveRects = [:]
            currentAlignmentGuides = []
            if activeTextId != nil { onDoneEditing?() }
            showMarginGuides = false
        }
        .onChange(of: pageIndex) { finishCellEditing(); normalizePageIndex(); selectedImageIDs.removeAll(); committedSelectionRect = nil; currentAlignmentGuides = []; if activeTextId != nil { onDoneEditing?() }; showMarginGuides = false; prefetchAdjacentPages() }
        .onChange(of: documentID) { normalizePageIndex(); selectedImageIDs.removeAll(); committedSelectionRect = nil; currentAlignmentGuides = []; if activeTextId != nil { onDoneEditing?() }; showMarginGuides = false }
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
            if let uiImage = target.image {
                ImageCropView(image: uiImage, initialCropRect: target.cropRect, onCancel: { cropTarget = nil }, onConfirm: { newCrop in
                    session.updateImageCrop(target.id, cropRect: newCrop, documentID: documentID, pageIndex: pageIndex); cropTarget = nil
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
                    GlobalKeyboardView(text: $cellDraft, title: "خلية الجدول", usesBindingOnly: true, showsFormatBar: false, fixedScreenSize: true) {
                        finishCellEditing()
                    }
                }
                .transition(.move(edge: .bottom))
            }
    }
    
    private func beginCellEditing(table: BoardTableObject, row: Int, col: Int, page: BoardPageData) {
        guard editingTable == nil else { return }
        if activeTextId != nil { onDoneEditing?() }
        if editingCellTableID == table.id && editingCellRow == row && editingCellCol == col { return }
        finishCellEditing()
        cellEditBeforeExtras = page.extras
        editingCellTableID = table.id
        editingCellRow = row
        editingCellCol = col
        cellDraft = (row < table.cells.count && col < table.cells[row].count) ? table.cells[row][col] : ""
    }

    private func finishCellEditing() {
        guard editingCellTableID != nil else { return }
        if let before = cellEditBeforeExtras {
            session.finishTableCellEdit(documentID: documentID, pageIndex: pageIndex, beforeExtras: before)
        }
        editingCellTableID = nil
        cellEditBeforeExtras = nil
        cellDraft = ""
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
        cellDraft = (r < table.cells.count && c < table.cells[r].count) ? table.cells[r][c] : ""
    }

    /// زر X أحمر صغير لحذف شكل/جدول مباشرة (قابل للتراجع).
    private func deleteXButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.white, Color.red)
                .background(Circle().fill(Color.white))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("حذف")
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
    
    /// ترجمة النص المحدد بالإصبع إلى العربية على الجهاز نفسه.
    private func startTranslation(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        translatedText = nil
        translateSourceText = clean
        if #available(iOS 18.0, *) {
            // TranslationRunner في الخلفية يتولى الترجمة.
        } else {
            translatedText = "الترجمة على الجهاز تحتاج iPadOS 18 أو أحدث. النص المحدد جاهز للنسخ أسفل."
        }
    }

    private var translationSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("ترجمة النص المحدد").font(.headline)
                Spacer()
                Button("إغلاق") { translateSourceText = nil; translatedText = nil }
            }
            if let translatedText {
                Text(translatedText)
                    .font(.title3)
                    .environment(\.layoutDirection, .rightToLeft)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .textSelection(.enabled)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("جارٍ الترجمة…").foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("النص الأصلي").font(.subheadline).foregroundStyle(.secondary)
            Text(translateSourceText ?? "")
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            Button {
                UIPasteboard.general.string = translatedText ?? translateSourceText
                reportMessage("نُسخ النص.")
            } label: {
                Label("نسخ", systemImage: "doc.on.doc")
            }
            Spacer()
        }
        .padding(24)
        .presentationDetents([.medium, .large])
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
        if tool == .select { committedSelectionRect = nil; selectedImageIDs.removeAll(); return }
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
                selectedImageIDs.removeAll(); committedSelectionRect = nil; currentAlignmentGuides = []; showMarginGuides = false
                return
            }
        }
        
        // 2. إنشاء نص جديد على السطر المطلوب
        guard let di = session.documents.firstIndex(where: { $0.id == documentID }) else { return }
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
        
        selectedImageIDs.removeAll(); committedSelectionRect = nil; currentAlignmentGuides = []; showMarginGuides = false
    }
    
    private func pageLayers(page: BoardPageData, displayScale: CGFloat) -> some View {
        ZStack {
            canvasLayer(page: page, displayScale: displayScale)
            textsLayer(page: page)
            imagesLayer(page: page)
            selectionLayer(page: page)
            shapesLayer(page: page).allowsHitTesting(tool != .select)
            tablesLayer(page: page).allowsHitTesting(tool != .select)
            anchorsLayer(page: page).allowsHitTesting(tool != .select)
            guidesAndOverlaysLayer(page: page)
        }
        .frame(width: page.pageSize.width, height: page.pageSize.height)
        .coordinateSpace(name: BoardPageSpace.name)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func canvasLayer(page: BoardPageData, displayScale: CGFloat) -> some View {
            BoardCanvasRepresentable(
                drawingData: page.drawingData, extras: page.extras, pageSize: page.pageSize,
                pageBackground: page.background, showsWritingGuides: page.showsWritingGuides,
                margins: page.margins, guides: page.guides, lineSpacing: page.lineSpacing,
                showsMarginGuides: showMarginGuides, displayScale: displayScale, template: page.template,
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
                onRecognitionMessage: { reportMessage($0) },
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
                    CustomUITextView(text: $activeTextString, font: textItem.font, alignment: textItem.textAlignment, isFirstResponder: true, lineSpacing: page.lineSpacing, passPencil: handwritingEnabled, onBlankLongPress: blankLongPressHandler(for: textItem), styleRuns: textItem.styleRuns, onStyleRunsChange: { runs in session.updateTextStyleRuns(id: textItem.id, runs: runs, documentID: documentID, pageIndex: pageIndex) })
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
                InteractiveBoardImageView(image: boardImage, selected: selectedImageIDs.contains(boardImage.id), editable: imagesInteractive, onSelect: { guard imagesInteractive else { return }; selectedImageIDs = [boardImage.id]; committedSelectionRect = nil }, onCommit: { rect, committing in
                    let area = page.writableRect
                    let offsetsX: [CGFloat] = [rect.minX - area.minX, rect.maxX - area.maxX, rect.midX - area.midX]
                    let nearX: Bool = offsetsX.contains { abs($0) < 8 }
                    let offsetsY: [CGFloat] = [rect.minY - area.minY, rect.maxY - area.maxY, rect.midY - area.midY]
                    let nearY: Bool = offsetsY.contains { abs($0) < 8 }
                    showMarginGuides = !committing && (nearX || nearY)
                    let (snapped, guides) = snapRect(rect, pageSize: page.pageSize, excludeID: boardImage.id)
                    currentAlignmentGuides = committing ? [] : guides
                    let constrained = constrainedImageRect(snapped, area: area)
                    session.updateImage(boardImage.id, rect: constrained, documentID: documentID, pageIndex: pageIndex, committing: committing)
                }, onRotationChange: { rotation, committing in session.updateImageRotation(boardImage.id, rotation: rotation, documentID: documentID, pageIndex: pageIndex, committing: committing) })
                .zIndex(Double(page.extras.images.firstIndex(where: { $0.id == boardImage.id }) ?? 0))
                .allowsHitTesting(imagesInteractive)
            }
            
    }

    @ViewBuilder
    private func selectionLayer(page: BoardPageData) -> some View {
            if let rect = liveSelectionRect {
                Rectangle().fill(Color.accentColor.opacity(0.12)).overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
            }
            
            if let rect = committedSelectionRect, tool == .select, liveSelectionRect == nil {
                // سحب داخل التحديد ينقل نص خط اليد المكتوب بالقلم فقط،
                // ويتحرك الحبر نفسه مباشرة مع الإصبع لا عند الإفلات فقط.
                Rectangle().fill(Color.accentColor.opacity(0.10))
                    .overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX + selectionMoveOffset.width, y: rect.midY + selectionMoveOffset.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { value in
                            moveSelectedHandwriting(to: value.translation, fallbackRect: rect)
                        }
                        .onEnded { value in
                            moveSelectedHandwriting(to: value.translation, fallbackRect: rect)
                            if let beforeExtras = selectionMoveBeforeExtras,
                               let beforeDrawingData = selectionMoveBeforeDrawingData {
                                session.recordPageEditSnapshot(documentID: documentID,
                                                               pageIndex: pageIndex,
                                                               beforeExtras: beforeExtras,
                                                               beforeDrawingData: beforeDrawingData,
                                                               actionName: "نقل خط اليد")
                            }
                            selectionMoveBeforeExtras = nil
                            selectionMoveBeforeDrawingData = nil
                            lastSelectionMoveTranslation = .zero
                            selectionMoveOffset = .zero
                        })
                    .zIndex(900)
                regionActionBar(rect: rect, page: page).position(x: min(max(rect.midX, 220), page.pageSize.width - 220), y: rect.minY > 60 ? rect.minY - 30 : min(rect.maxY + 30, page.pageSize.height - 24)).zIndex(1001)
            }


    }

    @ViewBuilder
    private func shapesLayer(page: BoardPageData) -> some View {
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
                                    Rectangle().stroke(Color.accentColor,
                                                       style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                                    ForEach(0..<8, id: \.self) { handle in
                                        let fraction = Self.shapeHandleFractions[handle]
                                        Circle().fill(Color.white)
                                            .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                                            .frame(width: 20, height: 20)
                                            .frame(width: 36, height: 36)
                                            .contentShape(Rectangle())
                                            .position(x: fraction.0 * geo.size.width,
                                                      y: fraction.1 * geo.size.height)
                                            .highPriorityGesture(
                                                DragGesture(minimumDistance: 1,
                                                            coordinateSpace: .named(BoardPageSpace.name))
                                                    .onChanged { value in
                                                        shapeLiveRects[shape.id] = resizedShapeRect(
                                                            shape.rect, handle: handle,
                                                            translation: value.translation)
                                                    }
                                                    .onEnded { value in
                                                        let finalRect = resizedShapeRect(
                                                            shape.rect, handle: handle,
                                                            translation: value.translation)
                                                        shapeLiveRects[shape.id] = nil
                                                        session.updateShape(id: shape.id, rect: finalRect,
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
                            deleteXButton { session.deleteShape(id: shape.id, documentID: documentID, pageIndex: pageIndex) }
                                .offset(x: 12, y: -12)
                        }
                    }
                    .contentShape(Rectangle())
                    .position(x: liveRect.midX, y: liveRect.midY)
                    .onTapGesture { selectedShapeID = shape.id }
                    .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { value in
                            selectedShapeID = shape.id
                            objectDragOffsets[shape.id] = value.translation
                        }
                        .onEnded { value in
                            objectDragOffsets[shape.id] = nil
                            session.updateShape(id: shape.id, rect: shape.rect.offsetBy(dx: value.translation.width, dy: value.translation.height), documentID: documentID, pageIndex: pageIndex)
                        })
                    .contextMenu {
                        Button(role: .destructive) { session.deleteShape(id: shape.id, documentID: documentID, pageIndex: pageIndex) } label: { Label("حذف الشكل", systemImage: "trash") }
                    }
                    .zIndex(isSelected ? 950 : 940)
            }
            
    }

    @ViewBuilder
    private func tablesLayer(page: BoardPageData) -> some View {
            ForEach(page.extras.tables) { table in
                let drag = objectDragOffsets[table.id] ?? .zero
                let resize = objectResizeOffsets[table.id] ?? .zero
                let liveRect = CGRect(x: table.x + drag.width, y: table.y + drag.height,
                                      width: max(table.w + resize.width, 80), height: max(table.h + resize.height, 50))
                BoardTableView(table: table,
                               editingRow: editingCellTableID == table.id ? editingCellRow : nil,
                               editingCol: editingCellTableID == table.id ? editingCellCol : nil,
                               editingDraft: cellDraft,
                               onTapCell: { row, col in beginCellEditing(table: table, row: row, col: col, page: page) },
                               onCommitFractions: { cols, rows in
                                   var updated = table
                                   updated.columnFractions = cols
                                   updated.rowFractions = rows
                                   session.updateTable(updated, documentID: documentID, pageIndex: pageIndex)
                               })
                    .frame(width: liveRect.width, height: liveRect.height)
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(Color.white).overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                            .frame(width: 22, height: 22).offset(x: 8, y: 8)
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(BoardPageSpace.name))
                                .onChanged { objectResizeOffsets[table.id] = $0.translation }
                                .onEnded { value in
                                    objectResizeOffsets[table.id] = nil
                                    var updated = table
                                    updated.setRect(CGRect(x: table.x, y: table.y, width: max(table.w + value.translation.width, 80), height: max(table.h + value.translation.height, 50)))
                                    session.updateTable(updated, documentID: documentID, pageIndex: pageIndex)
                                })
                    }
                    .overlay(alignment: .topTrailing) {
                        deleteXButton {
                            if editingCellTableID == table.id { finishCellEditing() }
                            session.deleteTable(id: table.id, documentID: documentID, pageIndex: pageIndex)
                        }
                        .offset(x: 10, y: -10)
                    }
                    .position(x: liveRect.midX, y: liveRect.midY)
                    .onLongPressGesture { finishCellEditing(); editingTable = table }
                    .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { objectDragOffsets[table.id] = $0.translation }
                        .onEnded { value in
                            objectDragOffsets[table.id] = nil
                            var updated = table
                            updated.setRect(table.rect.offsetBy(dx: value.translation.width, dy: value.translation.height))
                            session.updateTable(updated, documentID: documentID, pageIndex: pageIndex)
                        })
                    .contextMenu {
                        Button { finishCellEditing(); editingTable = table } label: { Label("إعدادات الجدول (صفوف/أعمدة/نمط)", systemImage: "tablecells") }
                        Button { session.fitTableToMargins(id: table.id, documentID: documentID, pageIndex: pageIndex) } label: { Label("ملاءمة عرض الهوامش", systemImage: "arrow.left.and.right") }
                        Button(role: .destructive) { session.deleteTable(id: table.id, documentID: documentID, pageIndex: pageIndex) } label: { Label("حذف الجدول", systemImage: "trash") }
                    }
                    .zIndex(945)
            }

    }

    @ViewBuilder
    private func anchorsLayer(page: BoardPageData) -> some View {
            // مراسي التسجيل الصوتي على الأسطر: سحب للنقل، نقر للتشغيل/الإيقاف.
            ForEach(page.extras.audioAnchors) { anchor in
                let drag = anchorDragOffsets[anchor.id] ?? .zero
                let playing = audioAnchors.playingFileName == anchor.fileName
                Image(systemName: playing ? "stop.circle.fill" : AudioAnchorIcon.systemName)
                    .font(.system(size: 26))
                    .foregroundStyle(playing ? Color.red : Color.accentColor)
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
                    case .vertical(let x): Rectangle().fill(Color.accentColor.opacity(0.65)).frame(width: 1, height: page.pageSize.height).position(x: x, y: page.pageSize.height / 2).allowsHitTesting(false)
                    case .horizontal(let y): Rectangle().fill(Color.accentColor.opacity(0.65)).frame(width: page.pageSize.width, height: 1).position(x: page.pageSize.width / 2, y: y).allowsHitTesting(false)
                    }
                }
            }
            
            if imagesInteractive, selectedImageIDs.count == 1, let id = selectedImageIDs.first, let selectedImage = page.extras.images.first(where: { $0.id == id }) {
                imageActionBar(for: selectedImage, page: page).position(x: min(max(selectedImage.rect.midX, 150), page.pageSize.width - 150), y: min(selectedImage.rect.maxY + 30, page.pageSize.height - 20)).zIndex(1000)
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
    
    /// الصور قابلة للنقر في وضع الكتابة فقط. أداة التحديد مخصصة
    /// لنص خط اليد بالقلم، فلا تعترض الصور سحب التحديد.
    private var imagesInteractive: Bool { tool == .none }
    
    private func moveSelectedHandwriting(to translation: CGSize, fallbackRect: CGRect) {
        if selectionMoveBeforeExtras == nil,
           let document = session.document(documentID),
           document.pages.indices.contains(pageIndex) {
            selectionMoveBeforeExtras = document.pages[pageIndex].extras
            selectionMoveBeforeDrawingData = document.pages[pageIndex].drawingData
            lastSelectionMoveTranslation = .zero
        }
        let incremental = CGSize(width: translation.width - lastSelectionMoveTranslation.width,
                                 height: translation.height - lastSelectionMoveTranslation.height)
        guard hypot(incremental.width, incremental.height) >= 1 else { return }
        let currentRect = committedSelectionRect ?? fallbackRect
        session.moveSelection(rect: currentRect, by: incremental,
                              documentID: documentID, pageIndex: pageIndex,
                              recordUndo: false)
        committedSelectionRect = currentRect.offsetBy(dx: incremental.width,
                                                      dy: incremental.height)
        lastSelectionMoveTranslation = translation
    }

    /// تحديد منطقة بالسحب بالإصبع أو بقلم Apple Pencil.
    private func handleSelectionDrag(start: CGPoint, current: CGPoint, ended: Bool, page: BoardPageData) {
        guard tool == .select else { return }
        onInteraction?()
        selectionRectStart = start
        selectionRectCurrent = current
        guard ended else { committedSelectionRect = nil; selectedImageIDs.removeAll(); return }
        let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
            .intersection(page.pageSize.rect)
        selectionRectStart = nil
        selectionRectCurrent = nil
        if !rect.isNull, rect.width >= 12, rect.height >= 12 { committedSelectionRect = rect } else { committedSelectionRect = nil }
    }
    
    private var liveSelectionRect: CGRect? {
        guard let start = selectionRectStart, let current = selectionRectCurrent else { return nil }
        let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
        return rect.width >= 4 || rect.height >= 4 ? rect : nil
    }
    
    private func snapRect(_ input: CGRect, pageSize: BoardPageSize, excludeID: UUID?) -> (CGRect, [AlignmentGuide]) { return (input, []) }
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
    
    private func regionActionBar(rect: CGRect, page: BoardPageData) -> some View {
        let summary = session.selectionSummary(rect: rect, documentID: documentID, pageIndex: pageIndex)
        let total = summary.strokes
        return HStack(spacing: 4) {
            if total > 0 {
                Text("\(total)").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 4)
                regionButton(systemName: "scissors", title: "قص") {
                    session.cutSelection(rect: rect, documentID: documentID, pageIndex: pageIndex)
                    committedSelectionRect = nil; selectedImageIDs.removeAll()
                }
                regionButton(systemName: "doc.on.doc", title: "نسخ") {
                    _ = session.copySelection(rect: rect, documentID: documentID, pageIndex: pageIndex)
                }
                regionButton(systemName: "trash", title: "حذف") {
                    session.deleteSelection(rect: rect, documentID: documentID, pageIndex: pageIndex)
                    committedSelectionRect = nil; selectedImageIDs.removeAll()
                }
                Divider().frame(height: 22)
            }
            if session.selectionClipboard != nil {
                regionButton(systemName: "doc.on.clipboard", title: "لصق") {
                    _ = session.pasteSelection(documentID: documentID, pageIndex: pageIndex)
                }
                Divider().frame(height: 22)
            }
            regionButton(systemName: "xmark", title: "إلغاء") { committedSelectionRect = nil; selectedImageIDs.removeAll() }
        }.padding(.horizontal, 8).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .systemBackground)).shadow(color: .black.opacity(0.18), radius: 8, y: 3))
    }
    
    private func regionButton(systemName: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(spacing: 1) { Image(systemName: systemName).font(.system(size: 16, weight: .medium)); Text(title).font(.system(size: 10, weight: .medium)) }.frame(width: 48, height: 38).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    
    private enum CaptureAction { case share, copy, insert }
    
    private func captureRegion(_ rect: CGRect, action: CaptureAction) {
        guard let image = session.renderPageRegion(documentID: documentID, pageIndex: pageIndex, rect: rect), let data = image.pngData() else { return }
        switch action {
        case .share: let url = FileManager.default.temporaryDirectory.appendingPathComponent("CivilBoard-\(Int(Date().timeIntervalSince1970))").appendingPathExtension("png"); try? data.write(to: url, options: .atomic); capturedImage = CapturedImage(image: image, url: url)
        case .copy: UIPasteboard.general.setItems([["public.png": data]], options: [:])
        case .insert: session.addImage(image, documentID: documentID, pageIndex: pageIndex); committedSelectionRect = nil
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
        if activeTextId == page.id, let view = CustomTextView.current, view.isFirstResponder {
            view.insertRecognized(text, at: local)
            return
        }
        session.insertRecognizedText(text, at: local, documentID: documentID, pageIndex: pageIndex)
    }
    
    private func normalizePageIndex() { guard let document = session.document(documentID), !document.pages.isEmpty else { return }; let normalized = min(max(pageIndex, 0), document.pages.count - 1); if pageIndex != normalized { pageIndex = normalized } }
    private func handleDeleteSelectionRequest() { guard deleteSelectionRequest != lastDeleteSelectionRequest else { return }; lastDeleteSelectionRequest = deleteSelectionRequest; guard tool == .select else { return }; if let rect = committedSelectionRect { session.deleteSelection(rect: rect, documentID: documentID, pageIndex: pageIndex); committedSelectionRect = nil }; selectedImageIDs.removeAll() }
}

struct CapturedImage: Identifiable { let id = UUID(); let image: UIImage; let url: URL }
struct ActivityView: UIViewControllerRepresentable { let items: [Any]; func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }; func updateUIViewController(_ controller: UIActivityViewController, context: Context) {} }
struct CapturedImageSheet: View {
    let captured: CapturedImage; let onClose: () -> Void; @State private var showShare = false
    var body: some View { NavigationStack { VStack(spacing: 16) { Image(uiImage: captured.image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).background(Color.white).overlay(Rectangle().stroke(Color.secondary.opacity(0.3), lineWidth: 1)).padding(); Button { showShare = true } label: { Label("حفظ / مشاركة (PNG)", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12) }.buttonStyle(.borderedProminent).padding(.horizontal); Spacer(minLength: 0) }.navigationTitle("صورة المنطقة").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { onClose() } } }.sheet(isPresented: $showShare) { ActivityView(items: [captured.url]) } }.environment(\.layoutDirection, .rightToLeft) }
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
                Self.path(kind: shape.kind, in: rect).fill(fill)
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
            return Path(roundedRect: r, cornerRadius: min(r.width, r.height) * 0.18)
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

struct BoardTableView: View {
    let table: BoardTableObject
    var editingRow: Int? = nil
    var editingCol: Int? = nil
    var editingDraft: String = ""
    var onTapCell: ((Int, Int) -> Void)? = nil
    /// عند وجوده تظهر مقابض حدود الأعمدة/الصفوف (مثل Pages) ويُحفظ السحب مرة واحدة عند الإفلات.
    var onCommitFractions: (([CGFloat], [CGFloat]) -> Void)? = nil
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var previewColumns: [CGFloat]?
    @State private var previewRows: [CGFloat]?
    var body: some View {
        GeometryReader { geo in
            let rows = table.rowCount
            let cols = table.columnCount
            let colFractions = previewColumns ?? table.resolvedColumnFractions
            let rowFractions = previewRows ?? table.resolvedRowFractions
            let colX = cumulative(colFractions, total: geo.size.width)
            let rowY = cumulative(rowFractions, total: geo.size.height)
            let textColor = table.textColorHex.flatMap { UIColor(hex: $0) }.map { Color(uiColor: $0) } ?? Color.black
            ZStack(alignment: .topLeading) {
                tableCells(rows: rows, cols: cols, colX: colX, rowY: rowY, textColor: textColor)
                tableHandles(rows: rows, cols: cols, colX: colX, rowY: rowY, size: geo.size)
            }
            .background(Color.white)
            .overlay(Rectangle().stroke(Color.gray, lineWidth: 1.2))
        }
    }

    @ViewBuilder
    private func tableCells(rows: Int, cols: Int, colX: [CGFloat], rowY: [CGFloat], textColor: Color) -> some View {
                ForEach(0..<rows, id: \.self) { row in
                    ForEach(0..<cols, id: \.self) { col in
                        let isEditing = editingRow == row && editingCol == col
                        let value = isEditing ? editingDraft + "▏" : ((row < table.cells.count && col < table.cells[row].count) ? table.cells[row][col] : "")
                        Text(value)
                            .font(.custom(isBoldCell(row: row, col: col) ? "TimesNewRomanPS-BoldMT" : "TimesNewRomanPSMT", size: table.fontSize))
                            .foregroundStyle(textColor)
                            .lineSpacing(table.fontSize * (table.lineSpacing - 1))
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.45)
                            .padding(.horizontal, 4)
                            .frame(width: max(colX[col + 1] - colX[col], 1), height: max(rowY[row + 1] - rowY[row], 1))
                            .clipped()
                            .background(isEditing ? Color.accentColor.opacity(0.14) : cellBackground(row: row, col: col))
                            .overlay(Rectangle().stroke(isEditing ? Color.accentColor : Color.gray.opacity(0.65), lineWidth: isEditing ? 2 : 0.8))
                            .contentShape(Rectangle())
                            .onTapGesture { onTapCell?(row, col) }
                            .position(x: (colX[col] + colX[col + 1]) / 2, y: (rowY[row] + rowY[row + 1]) / 2)
                    }
                }
    }

    @ViewBuilder
    private func tableHandles(rows: Int, cols: Int, colX: [CGFloat], rowY: [CGFloat], size: CGSize) -> some View {
                if onCommitFractions != nil {
                    // مقابض حدود الأعمدة على الحافة العلوية، والصفوف على الحافة الجانبية.
                    ForEach(0..<max(cols - 1, 0), id: \.self) { col in
                        // المقبض مرئي على الحافة لكن منطقة لمسه داخل الجدول
                        // (اللمس خارج إطار الجدول لا يصل في SwiftUI).
                        Capsule().fill(Color.accentColor).frame(width: 6, height: 26)
                            .offset(y: -10)
                            .frame(width: 30, height: 40).contentShape(Rectangle())
                            .position(x: colX[col + 1], y: 10)
                            .highPriorityGesture(DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let sign: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
                                    previewColumns = adjusted(table.resolvedColumnFractions, at: col,
                                                              delta: sign * value.translation.width / max(size.width, 1))
                                }
                                .onEnded { _ in
                                    if let previewColumns { onCommitFractions?(previewColumns, table.resolvedRowFractions) }
                                    previewColumns = nil
                                })
                    }
                    ForEach(0..<max(rows - 1, 0), id: \.self) { row in
                        Capsule().fill(Color.accentColor).frame(width: 26, height: 6)
                            .offset(x: 10)
                            .frame(width: 40, height: 30).contentShape(Rectangle())
                            .position(x: size.width - 10, y: rowY[row + 1])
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
        if (table.style == 0 || table.style == 2) && row == 0 { return true }
        if table.style == 2 && col == table.columnCount - 1 { return true }
        if row < table.cells.count, let first = table.cells[row].first, first.trimmingCharacters(in: .whitespaces) == "المجموع" { return true }
        return false
    }

    private func cellBackground(row: Int, col: Int) -> Color {
        switch table.style {
        case 0:
            return row == 0 ? Color.gray.opacity(0.35) : Color.white
        case 1:
            return row % 2 == 1 ? Color.gray.opacity(0.16) : Color.white
        case 2:
            if row == 0 || col == table.columnCount - 1 { return Color.gray.opacity(0.35) }
            return Color.white
        default:
            return Color.white
        }
    }
}

struct BoardTableEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var table: BoardTableObject
    let onSave: (BoardTableObject) -> Void

    init(table: BoardTableObject, onSave: @escaping (BoardTableObject) -> Void) {
        _table = State(initialValue: table)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BoardTableView(table: table)
                        .frame(height: max(table.h, 120))
                    totalsBar
                    HStack(spacing: 12) {
                        Stepper("حجم الخط: \(Int(table.fontSize))", value: $table.fontSize, in: 8...36, step: 1)
                    }
                    HStack(spacing: 12) {
                        Text("تباعد الأسطر: \(String(format: "%.2f", table.lineSpacing))")
                        Slider(value: $table.lineSpacing, in: 1.0...2.5, step: 0.25)
                    }
                    Picker("نمط الجدول", selection: $table.style) {
                        Text("صف عنوان").tag(0)
                        Text("صفوف متناوبة").tag(1)
                        Text("عنوان وعمود").tag(2)
                        Text("بسيط").tag(3)
                    }
                    .pickerStyle(.segmented)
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
                        Button("أسود") { table.textColorHex = UIColor.black.hexString }
                        Button("أحمر") { table.textColorHex = UIColor.systemRed.hexString }
                        Button("أزرق") { table.textColorHex = UIColor.systemBlue.hexString }
                        Button("أخضر") { table.textColorHex = UIColor.systemGreen.hexString }
                    } label: {
                        Label("لون نص الجدول", systemImage: "paintpalette")
                    }
                    ForEach(0..<table.rowCount, id: \.self) { row in
                        HStack(spacing: 8) {
                            Text("\(row + 1)").font(.caption).foregroundStyle(.secondary).frame(width: 22)
                            ForEach(0..<table.columnCount, id: \.self) { col in
                                TextField(columnLetter(col), text: cellBinding(row: row, col: col))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.custom("TimesNewRomanPSMT", size: table.fontSize))
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("تحرير الجدول")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { onSave(table); dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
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
            if (table.style == 0 || table.style == 2) && row == 0 { return false }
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
    }

    private func sortByColumn(_ col: Int, ascending: Bool) {
        table.normalizeCells()
        let header: [[String]] = ((table.style == 0 || table.style == 2) && !table.cells.isEmpty) ? [table.cells[0]] : []
        var body = Array(table.cells.dropFirst(header.count))
        var totalsRow: [[String]] = []
        if let last = body.last, last.first?.trimmingCharacters(in: .whitespaces) == "المجموع" {
            totalsRow = [last]; body.removeLast()
        }
        body.sort { a, b in
            let av = col < a.count ? a[col] : ""
            let bv = col < b.count ? b[col] : ""
            if let an = parseNumber(av), let bn = parseNumber(bv) {
                return ascending ? an < bn : an > bn
            }
            return ascending ? av < bv : av > bv
        }
        table.cells = header + body + totalsRow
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
        return col < letters.count ? String(letters[col]) : "\(col + 1)"
    }

    private func cellBinding(row: Int, col: Int) -> Binding<String> {
        Binding(
            get: { (row < table.cells.count && col < table.cells[row].count) ? table.cells[row][col] : "" },
            set: { newValue in
                table.normalizeCells()
                if row < table.cells.count && col < table.cells[row].count {
                    table.cells[row][col] = newValue
                }
            }
        )
    }

    private func addRow() {
        table.rowFractions = nil
        table.normalizeCells()
        table.cells.append(Array(repeating: "", count: table.columnCount))
        table.h += max(table.fontSize * table.lineSpacing * 1.6, 24)
    }
    private func removeRow() {
        table.rowFractions = nil
        if table.cells.count > 1 {
            // الارتفاع ينقص بنفس نسبة الصف المحذوف حتى لا تتمدد بقية الصفوف.
            table.h = max(table.h * CGFloat(table.cells.count - 1) / CGFloat(table.cells.count), 50)
            table.cells.removeLast()
        }
    }
    private func addColumn() {
        table.columnFractions = nil
        table.normalizeCells()
        for i in table.cells.indices { table.cells[i].append("") }
    }
    private func removeColumn() {
        table.columnFractions = nil
        table.normalizeCells()
        if table.columnCount > 1 {
            for i in table.cells.indices { table.cells[i].removeLast() }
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
            .navigationTitle("أشكال")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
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
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemBackground)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct BoardTableGalleryView: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (Int, Int, Int) -> Void
    @State private var customRows = 4
    @State private var customColumns = 4
    @State private var customStyle = 0
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("جدول بمقاسك").font(.headline)
                    HStack(spacing: 18) {
                        Stepper("الصفوف: \(customRows)", value: $customRows, in: 1...20)
                        Stepper("الأعمدة: \(customColumns)", value: $customColumns, in: 1...10)
                    }
                    Picker("النمط", selection: $customStyle) {
                        Text("عنوان").tag(0)
                        Text("متناوب").tag(1)
                        Text("عنوان وعمود").tag(2)
                        Text("بسيط").tag(3)
                    }
                    .pickerStyle(.segmented)
                    BoardTableView(table: BoardTableObject(rect: CGRect(x: 0, y: 0, width: 320, height: 150), rows: customRows, columns: customColumns, style: customStyle))
                        .frame(height: 150)
                    Button {
                        onPick(customRows, customColumns, customStyle)
                        dismiss()
                    } label: {
                        Label("إدراج الجدول في الصفحة", systemImage: "tablecells")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    Text("أو قالب جاهز بنقرة واحدة").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                        preset(title: "عنوان رمادي ٤×٥", rows: 5, cols: 4, style: 0)
                        preset(title: "عنوان وعمود ٤×٥", rows: 5, cols: 4, style: 2)
                        preset(title: "صفوف متناوبة ٤×٤", rows: 4, cols: 4, style: 1)
                        preset(title: "بسيط ٣×٣", rows: 3, cols: 3, style: 3)
                        preset(title: "كبير ٥×٦", rows: 6, cols: 5, style: 0)
                        preset(title: "متناوب ٣×٦", rows: 6, cols: 3, style: 1)
                    }
                    Text("الافتراضي: Times New Roman، حجم ١٢، تباعد أسطر ١٫٥٠. الجدول يُدرج بعرض الهوامش ولا يخرج عنها أبداً. انقر أي خلية للكتابة فيها مباشرة، واسحب مقابض الحدود الزرقاء لتغيير عرض عمود أو ارتفاع صف، واضغط مطولاً للإعدادات، وزر X لحذفه.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("إدراج جدول")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func preset(title: String, rows: Int, cols: Int, style: Int) -> some View {
        Button {
            onPick(rows, cols, style)
            dismiss()
        } label: {
            VStack(spacing: 8) {
                BoardTableView(table: BoardTableObject(rect: CGRect(x: 0, y: 0, width: 140, height: 86), rows: rows, columns: cols, style: style))
                    .frame(width: 140, height: 86)
                Text(title).font(.caption).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemBackground)))
        }
        .buttonStyle(.plain)
    }
}


/// يشغّل ترجمة آبل على الجهاز (iPadOS 18+) للنص المحدد بالإصبع.
@available(iOS 18.0, *)
private struct TranslationRunner: View {
    let source: String
    @Binding var result: String?
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(config) { session in
                do {
                    let response = try await session.translate(source)
                    result = response.targetText
                } catch {
                    result = "تعذّرت الترجمة على الجهاز. النص المحدد جاهز للنسخ أسفل."
                }
            }
            .onAppear {
                config = TranslationSession.Configuration(
                    source: Locale.Language(identifier: "en"),
                    target: Locale.Language(identifier: "ar"))
            }
    }
}
