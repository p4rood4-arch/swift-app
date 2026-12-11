import SwiftUI
import UIKit
import PencilKit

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
    @State private var anchorDragOffsets: [UUID: CGSize] = [:]
    @StateObject private var audioAnchors = AudioAnchorRecorder.shared
    @State private var pendingImagePoint: CGPoint?
    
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
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $capturedImage) { captured in CapturedImageSheet(captured: captured) { capturedImage = nil } }
        .onAppear { normalizePageIndex(); lastDeleteSelectionRequest = deleteSelectionRequest; showMarginGuides = false }
        .onChange(of: tool) {
            if !imagesInteractive { selectedImageIDs.removeAll() }
            if tool != .select { committedSelectionRect = nil; selectionRectStart = nil; selectionRectCurrent = nil }
            currentAlignmentGuides = []
            if activeTextId != nil { onDoneEditing?() }
            showMarginGuides = false
        }
        .onChange(of: pageIndex) { normalizePageIndex(); selectedImageIDs.removeAll(); committedSelectionRect = nil; currentAlignmentGuides = []; if activeTextId != nil { onDoneEditing?() }; showMarginGuides = false }
        .onChange(of: documentID) { normalizePageIndex(); selectedImageIDs.removeAll(); committedSelectionRect = nil; currentAlignmentGuides = []; if activeTextId != nil { onDoneEditing?() }; showMarginGuides = false }
        .onChange(of: deleteSelectionRequest) { handleDeleteSelectionRequest() }
        .sheet(isPresented: $showPhotoPicker) {
            BoardPhotoImporter(onPick: { image in
                session.addImage(image, documentID: documentID, pageIndex: pageIndex, center: pendingImagePoint)
                pendingImagePoint = nil
                showPhotoPicker = false
            }, onReject: { reportMessage("تعذّر تحميل الصورة المحددة."); showPhotoPicker = false })
        }
        .sheet(item: $cropTarget) { target in
            if let uiImage = target.image {
                ImageCropView(image: uiImage, initialCropRect: target.cropRect, onCancel: { cropTarget = nil }, onConfirm: { newCrop in
                    session.updateImageCrop(target.id, cropRect: newCrop, documentID: documentID, pageIndex: pageIndex); cropTarget = nil
                })
            }
        }
    }
    
    private func pageBody(page: BoardPageData, availableSize: CGSize) -> some View {
        let scale = PageMetrics.fitWidthScale(pageSize: page.pageSize, availableWidth: availableSize.width, horizontalPadding: horizontalPagePadding)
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
        .scrollDisabled(tool == .select || displayedHeight + verticalPagePadding * 2 <= availableSize.height)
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
                onDrawingDataChange: { data in session.replaceDrawingData(documentID: documentID, pageIndex: pageIndex, drawingData: data) },
                onExtrasChange: { extras in session.replaceExtras(documentID: documentID, pageIndex: pageIndex, extras: extras) },
                onRecognitionMessage: { reportMessage($0) },
                onRecognizedText: { text, point in insertRecognizedText(text, at: point, page: page) },
                inkWhileTyping: activeTextId != nil,
                onSelectionDrag: { start, current, ended in handleSelectionDrag(start: start, current: current, ended: ended, page: page) }
            )
            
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
            
            if let rect = liveSelectionRect {
                Rectangle().fill(Color.accentColor.opacity(0.12)).overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
            }
            
            if let rect = committedSelectionRect, tool == .select, liveSelectionRect == nil {
                // سحب داخل التحديد ينقل كل محتوياته (نص/خط يد/صور/هايلايتر/مراسي) معاً.
                Rectangle().fill(Color.accentColor.opacity(0.10))
                    .overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX + selectionMoveOffset.width, y: rect.midY + selectionMoveOffset.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(BoardPageSpace.name))
                        .onChanged { value in selectionMoveOffset = value.translation }
                        .onEnded { value in
                            let delta = value.translation
                            selectionMoveOffset = .zero
                            if abs(delta.width) > 2 || abs(delta.height) > 2 {
                                session.moveSelection(rect: rect, by: delta, documentID: documentID, pageIndex: pageIndex)
                                committedSelectionRect = rect.offsetBy(dx: delta.width, dy: delta.height)
                            }
                        })
                    .zIndex(900)
                regionActionBar(rect: rect, page: page).position(x: min(max(rect.midX, 220), page.pageSize.width - 220), y: rect.minY > 60 ? rect.minY - 30 : min(rect.maxY + 30, page.pageSize.height - 24)).zIndex(1001)
            }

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
            
            if tool == .mouse { MousePointerOverlay(controller: pointerController, mousePointerSize: mousePointerSize) }
        }
        .frame(width: page.pageSize.width, height: page.pageSize.height)
        .coordinateSpace(name: BoardPageSpace.name)
        .contentShape(Rectangle())
    }
    
    /// أثناء أداة التحديد: ضغطة مطوّلة على سطر فارغ داخل حقل الكتابة تفتح اختيار الصورة وتضعها في نفس الموضع.
    private func blankLongPressHandler(for textItem: BoardText) -> ((CGPoint) -> Void)? {
        // أُلغي إدراج الصورة بالضغط المطوّل على الصفحة؛ الإدراج الآن بالضغط المطوّل على زر الكاميرا.
        return nil
    }
    
    /// الصور قابلة للنقر (اقتصاص / حذف / تحريك) مع التحديد ومع وضع الكتابة، وتتوقف أثناء القلم والهايلايتر كي لا تعترض الرسم.
    private var imagesInteractive: Bool { tool == .select || tool == .none }
    
    /// تحديد منطقة بالسحب بالإصبع أو بقلم Apple Pencil.
    private func handleSelectionDrag(start: CGPoint, current: CGPoint, ended: Bool, page: BoardPageData) {
        guard tool == .select else { return }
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
        let total = summary.texts + summary.strokes + summary.images + summary.highlights + summary.anchors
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
            regionButton(systemName: "camera.viewfinder", title: "صورة") { captureRegion(rect, action: .share) }
            regionButton(systemName: "plus.square.on.square", title: "إدراج") { captureRegion(rect, action: .insert) }
            Divider().frame(height: 22)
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
    private func handleDeleteSelectionRequest() { guard deleteSelectionRequest != lastDeleteSelectionRequest else { return }; lastDeleteSelectionRequest = deleteSelectionRequest; guard tool == .select else { return }; if let rect = committedSelectionRect { session.deleteSelection(rect: rect, documentID: documentID, pageIndex: pageIndex); committedSelectionRect = nil }; for id in selectedImageIDs { session.deleteImage(id, documentID: documentID, pageIndex: pageIndex) }; selectedImageIDs.removeAll() }
}

struct CapturedImage: Identifiable { let id = UUID(); let image: UIImage; let url: URL }
struct ActivityView: UIViewControllerRepresentable { let items: [Any]; func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }; func updateUIViewController(_ controller: UIActivityViewController, context: Context) {} }
struct CapturedImageSheet: View {
    let captured: CapturedImage; let onClose: () -> Void; @State private var showShare = false
    var body: some View { NavigationStack { VStack(spacing: 16) { Image(uiImage: captured.image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).background(Color.white).overlay(Rectangle().stroke(Color.secondary.opacity(0.3), lineWidth: 1)).padding(); Button { showShare = true } label: { Label("حفظ / مشاركة (PNG)", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12) }.buttonStyle(.borderedProminent).padding(.horizontal); Spacer(minLength: 0) }.navigationTitle("صورة المنطقة").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { onClose() } } }.sheet(isPresented: $showShare) { ActivityView(items: [captured.url]) } }.environment(\.layoutDirection, .rightToLeft) }
}
extension TextAlignment { init(_ alignment: BoardTextAlignment) { switch alignment { case .left, .natural: self = .leading; case .center: self = .center; case .right: self = .trailing; case .justified: self = .center } } }
extension Alignment { init(_ alignment: BoardTextAlignment) { switch alignment { case .left, .natural: self = .leading; case .center: self = .center; case .right: self = .trailing; case .justified: self = .center } } }
