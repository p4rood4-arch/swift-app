import SwiftUI
import UIKit
import PencilKit
import PDFKit
import UniformTypeIdentifiers

// MARK: - Editor session

@MainActor
final class EditorSession: ObservableObject {
    
    /// لقطة صفحة كاملة (عناصر + رسم) لتراجع موحّد يشمل الصور والتحديد والنصوص والمراسي.
    struct ImageEditSnapshot {
        let documentID: UUID
        let pageIndex: Int
        let before: PageExtras
        let after: PageExtras
        let beforeDrawingData: Data
        let afterDrawingData: Data
        let actionName: String
    }

    struct SelectionClipboard {
        var texts: [BoardText] = []
        var highlights: [Highlight] = []
        var images: [BoardImage] = []
        var strokes: [PKStroke] = []
        var audioAnchors: [AudioAnchor] = []
        var isEmpty: Bool { strokes.isEmpty }
    }
    
    @Published var documents: [BoardDocument] = []
    @Published var activeDocumentID: UUID?
    @Published var secondaryDocumentID: UUID?
    @Published var activePageIndex: Int = 0
    @Published var secondaryPageIndex: Int = 0
    @Published var imageClipboard: BoardImage?
    @Published var selectionClipboard: SelectionClipboard?
    
    @Published private(set) var canUndoImage: Bool = false
    @Published private(set) var canRedoImage: Bool = false
    
    private let folderName = "CivilBoard"
    private let fileName = "CivilBoardDocuments.json"
    private let exportFolderName = "CivilBoardExports"
    private let lastToolDefaultsPrefix = "CivilBoard.LastTool."
    
    private let maximumUndoDepth = 100
    
    private var imageUndoStack: [ImageEditSnapshot] = []
    private var imageRedoStack: [ImageEditSnapshot] = []
    private var pendingGestureSnapshot: (
        documentID: UUID,
        pageIndex: Int,
        extras: PageExtras,
        drawingData: Data
    )?
    
    private var saveWorkItem: DispatchWorkItem?
    // تأجيل الحفظ قليلاً حتى لا تُكتب البيانات عند كل حركة سحب (كان يسبب ارتجاف النافذة/الصور).
    private let saveDelay: TimeInterval = 0.5
    
    init() {
        load()
    }
    
    private var documentsFolderURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(folderName, isDirectory: true)
    }
    
    private var documentsFileURL: URL {
        documentsFolderURL.appendingPathComponent(fileName, isDirectory: false)
    }
    
    private var exportFolderURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(exportFolderName, isDirectory: true)
    }
    
    private func ensureFolders() throws {
        try FileManager.default.createDirectory(at: documentsFolderURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: exportFolderURL, withIntermediateDirectories: true)
    }
    
    func lastTool(for documentID: UUID) -> BoardTool {
        let key = lastToolDefaultsPrefix + documentID.uuidString
        guard let raw = UserDefaults.standard.string(forKey: key), let tool = BoardTool(storageValue: raw) else { return .none }
        return tool
    }
    
    func setLastTool(_ tool: BoardTool, for documentID: UUID) {
        let key = lastToolDefaultsPrefix + documentID.uuidString
        UserDefaults.standard.set(tool.storageValue, forKey: key)
    }
    
    private func clearLastTool(for documentID: UUID) {
        let key = lastToolDefaultsPrefix + documentID.uuidString
        UserDefaults.standard.removeObject(forKey: key)
    }
    
    /// ملف نسخة احتياطية بجانب ملف المستندات: لا يُكتب فوق الأصل
    /// أبداً قبل حفظ نسخة منه، حتى لا يضيع عمل عمر عند أي خلل.
    private var documentsBackupURL: URL {
        documentsFolderURL.appendingPathComponent(fileName + ".bak", isDirectory: false)
    }

    /// صار التحميل فاشلاً مرة ووجدنا ملفاً غير فارغ: نمنع الحفظ
    /// الفارغ من مسحه حتى يستعيد عمر ملفاته أو يبدأ من جديد عمداً.
    private var loadFailedWithExistingFile = false

    func load() {
        do {
            try ensureFolders()
            guard FileManager.default.fileExists(atPath: documentsFileURL.path) else {
                resetToEmpty()
                return
            }

            let data = try Data(contentsOf: documentsFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let loaded: [BoardDocument]
            if let full = try? decoder.decode([BoardDocument].self, from: data) {
                loaded = full
            } else {
                // إنقاذ جزئي: مستند واحد تالف أو حقل جديد لا يمسح
                // مكتبة عمر كلها؛ ننقذ كل مستند يفكّ بنجاح.
                loaded = Self.salvageDocuments(from: data, decoder: decoder)
                if loaded.isEmpty && data.count > 64 {
                    // الملف موجود وغير فارغ لكنه لا يُقرأ: احفظه كما هو
                    // بنسخة مؤرخة ولا تمسحه، وامنع الحفظ الفارغ فوقه.
                    loadFailedWithExistingFile = true
                    let stamp = Int(Date().timeIntervalSince1970)
                    let preserved = documentsFolderURL.appendingPathComponent(fileName + ".corrupt-\(stamp)")
                    try? FileManager.default.copyItem(at: documentsFileURL, to: preserved)
                    print("CivilBoard load failed, preserved original at", preserved.lastPathComponent)
                }
            }

            documents = loaded
            for index in documents.indices {
                if documents[index].pages.isEmpty { documents[index].pages = [BoardPageData()] }
                documents[index].renumberPages()
            }

            activeDocumentID = documents.first?.id
            secondaryDocumentID = documents.dropFirst().first?.id ?? documents.first?.id
            activePageIndex = 0
            secondaryPageIndex = 0
        } catch {
            print("CivilBoard load failed:", error.localizedDescription)
            if FileManager.default.fileExists(atPath: documentsFileURL.path) {
                loadFailedWithExistingFile = true
            }
            resetToEmpty()
        }
    }

    private static func salvageDocuments(from data: Data, decoder: JSONDecoder) -> [BoardDocument] {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let array = raw as? [Any] else { return [] }
        var salvaged: [BoardDocument] = []
        for element in array {
            guard JSONSerialization.isValidJSONObject(element),
                  let elementData = try? JSONSerialization.data(withJSONObject: element),
                  let document = try? decoder.decode(BoardDocument.self, from: elementData) else { continue }
            salvaged.append(document)
        }
        return salvaged
    }

    private func resetToEmpty() {
        documents = []
        activeDocumentID = nil
        secondaryDocumentID = nil
        activePageIndex = 0
        secondaryPageIndex = 0
        imageUndoStack.removeAll()
        imageRedoStack.removeAll()
        pendingGestureSnapshot = nil
        updateUndoFlags()
    }
    
    func save() {
        // حماية من المسح: تحميل فاشل + لا مستندات = لا نكتب فوق
        // ملف عمر الأصلي أبداً.
        if loadFailedWithExistingFile && documents.isEmpty { return }
        do {
            try ensureFolders()
            // نسخة احتياطية من آخر ملف سليم قبل أي كتابة فوقه.
            if FileManager.default.fileExists(atPath: documentsFileURL.path) {
                try? FileManager.default.removeItem(at: documentsBackupURL)
                try? FileManager.default.copyItem(at: documentsFileURL, to: documentsBackupURL)
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(documents)
            try data.write(to: documentsFileURL, options: [.atomic])
            if !documents.isEmpty { loadFailedWithExistingFile = false }
        } catch {
            print("CivilBoard save failed:", error.localizedDescription)
        }
    }

    func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.save() } }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }
    
    private func pushUndoSnapshot(_ snapshot: ImageEditSnapshot) {
        guard snapshot.before != snapshot.after ||
              snapshot.beforeDrawingData != snapshot.afterDrawingData else { return }
        imageUndoStack.append(snapshot)
        if imageUndoStack.count > maximumUndoDepth { imageUndoStack.removeFirst(imageUndoStack.count - maximumUndoDepth) }
        imageRedoStack.removeAll()
        updateUndoFlags()
    }
    
    private func updateUndoFlags() {
        canUndoImage = !imageUndoStack.isEmpty
        canRedoImage = !imageRedoStack.isEmpty
    }
    
    @discardableResult
    func undoImageEdit() -> Bool {
        pendingGestureSnapshot = nil
        guard let entry = imageUndoStack.popLast() else { return false }
        
        guard let di = documentIndex(entry.documentID), documents[di].pages.indices.contains(entry.pageIndex) else {
            updateUndoFlags()
            return undoImageEdit()
        }
        
        documents[di].pages[entry.pageIndex].extras = entry.before
        documents[di].pages[entry.pageIndex].drawingData = entry.beforeDrawingData
        documents[di].modifiedAt = Date()
        imageRedoStack.append(entry)
        updateUndoFlags()
        scheduleSave()
        return true
    }
    
    @discardableResult
    func redoImageEdit() -> Bool {
        pendingGestureSnapshot = nil
        guard let entry = imageRedoStack.popLast() else { return false }
        
        guard let di = documentIndex(entry.documentID), documents[di].pages.indices.contains(entry.pageIndex) else {
            updateUndoFlags()
            return redoImageEdit()
        }
        
        documents[di].pages[entry.pageIndex].extras = entry.after
        documents[di].pages[entry.pageIndex].drawingData = entry.afterDrawingData
        documents[di].modifiedAt = Date()
        imageUndoStack.append(entry)
        updateUndoFlags()
        scheduleSave()
        return true
    }
    
    private func performImageEdit(documentID: UUID, pageIndex: Int, actionName: String, _ mutate: (inout [BoardImage]) -> Void) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: actionName) { page in
            mutate(&page.extras.images)
        }
    }

    /// تعديل صفحة قابل للتراجع (عناصر + رسم معاً).
    func performPageEdit(documentID: UUID, pageIndex: Int, actionName: String, _ mutate: (inout BoardPageData) -> Void) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex) else { return }
        let beforeExtras = documents[di].pages[pageIndex].extras
        let beforeDrawing = documents[di].pages[pageIndex].drawingData
        mutate(&documents[di].pages[pageIndex])
        // الجدول لا يخرج عن الهوامش أبداً مهما كان مصدر التعديل (سحب/تكبير/MCP/محرر).
        let writable = PageMetrics.writableRect(for: documents[di].pages[pageIndex].pageSize,
                                                margins: documents[di].pages[pageIndex].margins)
        for ti in documents[di].pages[pageIndex].extras.tables.indices {
            var t = documents[di].pages[pageIndex].extras.tables[ti]
            t.normalizeCells(); t.normalizeFractions()
            let w = min(max(t.w, 80), writable.width)
            let h = min(max(t.h, 50), writable.height)
            let x = min(max(t.x, writable.minX), max(writable.maxX - w, writable.minX))
            let y = min(max(t.y, writable.minY), max(writable.maxY - h, writable.minY))
            t.setRect(CGRect(x: x, y: y, width: w, height: h))
            // نقل خارجي للجدول (تحديد شامل مثلاً) يحدّث إزاحة مرساته
            // حتى لا يقفز عند تعديل النص التالي؛ التعديلات التي لا
            // تحرّكه لا تمسّ مرساته.
            if t.anchorOffset != nil,
               let beforeY = beforeExtras.tables.first(where: { $0.id == t.id })?.y,
               abs(beforeY - t.y) > 0.01 {
                refreshTableAnchor(&t, page: &documents[di].pages[pageIndex])
            }
            documents[di].pages[pageIndex].extras.tables[ti] = t
        }
        documents[di].pages[pageIndex].extras.pageNumber = pageIndex + 1
        let afterExtras = documents[di].pages[pageIndex].extras
        let afterDrawing = documents[di].pages[pageIndex].drawingData
        guard beforeExtras != afterExtras || beforeDrawing != afterDrawing else { return }
        pushUndoSnapshot(ImageEditSnapshot(documentID: documentID, pageIndex: pageIndex, before: beforeExtras, after: afterExtras, beforeDrawingData: beforeDrawing, afterDrawingData: afterDrawing, actionName: actionName))
        documents[di].modifiedAt = Date()
        scheduleSave()
    }
    
    /// يسجل لقطة تراجع واحدة بعد حركة حية كاملة (مثل سحب تحديد خط اليد).
    func recordPageEditSnapshot(documentID: UUID, pageIndex: Int,
                                beforeExtras: PageExtras, beforeDrawingData: Data,
                                afterDrawingData: Data? = nil,
                                actionName: String) {
        guard let di = documentIndex(documentID),
              documents[di].pages.indices.contains(pageIndex) else { return }
        pushUndoSnapshot(ImageEditSnapshot(documentID: documentID,
                                           pageIndex: pageIndex,
                                           before: beforeExtras,
                                           after: documents[di].pages[pageIndex].extras,
                                           beforeDrawingData: beforeDrawingData,
                                           afterDrawingData: afterDrawingData ?? documents[di].pages[pageIndex].drawingData,
                                           actionName: actionName))
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    func document(_ id: UUID) -> BoardDocument? { documents.first { $0.id == id } }
    private func documentIndex(_ id: UUID) -> Int? { documents.firstIndex { $0.id == id } }
    
    func openDocument(_ id: UUID) {
        guard let index = documentIndex(id) else { return }
        activeDocumentID = id
        activePageIndex = min(max(activePageIndex, 0), max(documents[index].pages.count - 1, 0))
    }
    
    @discardableResult
    func createDocument(name: String) -> UUID {
        let document = BoardDocument(name: cleanedName(name, fallback: nextDocumentName()))
        documents.append(document)
        activeDocumentID = document.id
        activePageIndex = 0
        if secondaryDocumentID == nil { secondaryDocumentID = document.id }
        scheduleSave()
        return document.id
    }
    
    @discardableResult
    func createDocument(name: String, pages: [BoardPageData]) -> UUID {
        var document = BoardDocument(name: cleanedName(name, fallback: nextDocumentName()), pages: pages.isEmpty ? [BoardPageData()] : pages)
        document.renumberPages()
        documents.append(document)
        activeDocumentID = document.id
        activePageIndex = 0
        if secondaryDocumentID == nil { secondaryDocumentID = document.id }
        scheduleSave()
        return document.id
    }
    
    func renameDocument(id: UUID, name: String) {
        guard let index = documentIndex(id) else { return }
        documents[index].name = cleanedName(name, fallback: documents[index].name)
        documents[index].modifiedAt = Date()
        scheduleSave()
    }
    
    func deleteDocument(id: UUID) {
        guard documents.count > 1, let index = documentIndex(id) else { return }
        documents.remove(at: index)
        clearLastTool(for: id)
        clearUndoHistory(forDocument: id)
        if activeDocumentID == id { activeDocumentID = documents.first?.id; activePageIndex = 0 }
        if secondaryDocumentID == id { secondaryDocumentID = documents.dropFirst().first?.id ?? documents.first?.id; secondaryPageIndex = 0 }
        scheduleSave()
    }
    
    func removeDocumentFromSession(id: UUID) {
        guard let index = documentIndex(id) else { return }
        documents.remove(at: index)
        clearLastTool(for: id)
        clearUndoHistory(forDocument: id)
        if activeDocumentID == id { activeDocumentID = documents.first?.id; activePageIndex = 0 }
        if secondaryDocumentID == id { secondaryDocumentID = documents.dropFirst().first?.id ?? documents.first?.id; secondaryPageIndex = 0 }
        scheduleSave()
    }
    
    private func clearUndoHistory(forDocument id: UUID) {
        imageUndoStack.removeAll { $0.documentID == id }
        imageRedoStack.removeAll { $0.documentID == id }
        updateUndoFlags()
    }
    
    private func nextDocumentName() -> String { "ملف \(documents.count + 1)" }
    private func cleanedName(_ input: String, fallback: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
    
    @discardableResult
    func addPage(to documentID: UUID, after index: Int? = nil, page: BoardPageData = BoardPageData()) -> Int {
        guard let documentIndex = documentIndex(documentID) else { return 0 }
        let insertIndex = index != nil ? min(max(index! + 1, 0), documents[documentIndex].pages.count) : documents[documentIndex].pages.count
        documents[documentIndex].pages.insert(page, at: insertIndex)
        documents[documentIndex].renumberPages()
        documents[documentIndex].modifiedAt = Date()
        pruneUndoForIndexShift(documentID: documentID)
        scheduleSave()
        return insertIndex
    }
    
    /// يضيف صورة الكاميرا صفحة مستقلة بعد الصفحة الحالية مباشرة،
    /// مع الحفاظ على نسبة أبعاد الصورة حتى لا تتمدد أو تتشوه.
    @discardableResult
    func addCapturedPhotoAsPage(_ image: UIImage, documentID: UUID, after index: Int) -> Int? {
        guard let di = documentIndex(documentID),
              documents[di].pages.indices.contains(index),
              let data = image.boardJPEGData() else { return nil }
        let current = documents[di].pages[index]
        var page = BoardPageData(pageSize: normalizedPageSize(from: image.size),
                                 background: .importedImage(data: data, sourceName: "صورة كاميرا"),
                                 showsWritingGuides: false,
                                 margins: current.margins,
                                 lineSpacing: current.lineSpacing)
        page.template = nil
        return addPage(to: documentID, after: index, page: page)
    }

    /// حذف صفحة بنقلها إلى سلة المستند المحفوظة (الأحدث أولاً) مع
    /// موضعها الأصلي وتاريخ الحذف، فتبقى قابلة للاسترجاع بعد إغلاق
    /// التطبيق. آخر صفحة لا تُحذف أبداً حتى لا يفرغ المستند.
    /// يعيد فهرس الصفحة التي ينبغي تحديدها بعد الحذف.
    @discardableResult
    func deletePageToTrash(documentID: UUID, index: Int) -> Int {
        guard let documentIndex = documentIndex(documentID),
              documents[documentIndex].pages.count > 1,
              documents[documentIndex].pages.indices.contains(index) else {
            // لا حذف: يبقى التحديد على فهرس صالح.
            let count = document(documentID)?.pages.count ?? 1
            return min(max(index, 0), max(count - 1, 0))
        }
        let removed = documents[documentIndex].pages.remove(at: index)
        documents[documentIndex].trashedPages.removeAll { $0.page.id == removed.id }
        documents[documentIndex].trashedPages.insert(
            TrashedPage(page: removed, originalIndex: index), at: 0)
        documents[documentIndex].renumberPages()
        documents[documentIndex].modifiedAt = Date()
        pruneUndoForIndexShift(documentID: documentID)
        clampPageIndices(documentID: documentID)
        let newIndex = min(index, documents[documentIndex].pages.count - 1)
        scheduleSave()
        return newIndex
    }

    /// توافق رجعي (MCP وغيره): الحذف صار نقلاً إلى السلة المحفوظة
    /// بدل الإتلاف، بنفس التوقيع والقيمة المعادة.
    @discardableResult
    func deletePage(documentID: UUID, index: Int) -> Int {
        deletePageToTrash(documentID: documentID, index: index)
    }

    /// استرجاع صفحة من السلة إلى موضعها الأصلي، أو أقرب موضع صالح
    /// إن تغيّر عدد الصفحات منذ حذفها. يعيد فهرسها الجديد أو nil.
    @discardableResult
    func restorePage(documentID: UUID, trashedPageID: UUID) -> Int? {
        guard let documentIndex = documentIndex(documentID),
              let trashIndex = documents[documentIndex].trashedPages.firstIndex(where: { $0.id == trashedPageID })
        else { return nil }
        let item = documents[documentIndex].trashedPages.remove(at: trashIndex)
        if let existing = documents[documentIndex].pages.firstIndex(where: { $0.id == item.page.id }) {
            // موجودة أصلاً في المستند: لا نسخة مكررة، وتخرج من السلة.
            documents[documentIndex].modifiedAt = Date()
            scheduleSave()
            return existing
        }
        let insertIndex = min(max(item.originalIndex, 0), documents[documentIndex].pages.count)
        documents[documentIndex].pages.insert(item.page, at: insertIndex)
        documents[documentIndex].renumberPages()
        documents[documentIndex].modifiedAt = Date()
        pruneUndoForIndexShift(documentID: documentID)
        scheduleSave()
        return insertIndex
    }

    /// حذف نهائي لصفحة من السلة: لا رجعة فيه، ولا يمسّ صفحات
    /// المستند ولا ترقيمها. التأكيد الصريح مسؤولية الواجهة.
    @discardableResult
    func permanentlyDeleteTrashedPage(documentID: UUID, trashedPageID: UUID) -> Bool {
        guard let documentIndex = documentIndex(documentID),
              let trashIndex = documents[documentIndex].trashedPages.firstIndex(where: { $0.id == trashedPageID })
        else { return false }
        documents[documentIndex].trashedPages.remove(at: trashIndex)
        documents[documentIndex].renumberPages()
        documents[documentIndex].modifiedAt = Date()
        scheduleSave()
        return true
    }

    private func clampPageIndices(documentID: UUID) {
        guard let document = document(documentID) else { return }
        let last = max(document.pages.count - 1, 0)
        if activeDocumentID == documentID { activePageIndex = min(max(activePageIndex, 0), last) }
        if secondaryDocumentID == documentID { secondaryPageIndex = min(max(secondaryPageIndex, 0), last) }
    }
    
    private func pruneUndoForIndexShift(documentID: UUID) {
        imageUndoStack.removeAll { $0.documentID == documentID }
        imageRedoStack.removeAll { $0.documentID == documentID }
        pendingGestureSnapshot = nil
        updateUndoFlags()
    }
    
    func replaceDrawing(documentID: UUID, pageIndex: Int, drawing: PKDrawing, committing: Bool = true) {
        guard let documentIndex = documentIndex(documentID), documents[documentIndex].pages.indices.contains(pageIndex) else { return }
        documents[documentIndex].pages[pageIndex].drawing = drawing
        documents[documentIndex].modifiedAt = Date()
        if committing { scheduleSave() }
    }
    
    func replaceDrawingData(documentID: UUID, pageIndex: Int, drawingData: Data,
                            committing: Bool = true, recordUndo: Bool = true) {
        guard let documentIndex = documentIndex(documentID),
              documents[documentIndex].pages.indices.contains(pageIndex) else { return }
        let beforeData = documents[documentIndex].pages[pageIndex].drawingData
        guard beforeData != drawingData else { return }
        let extras = documents[documentIndex].pages[pageIndex].extras

        if recordUndo {
            let beforeDrawing = (try? PKDrawing(data: beforeData)) ?? PKDrawing()
            let afterDrawing = (try? PKDrawing(data: drawingData)) ?? PKDrawing()
            let addedCount = afterDrawing.strokes.count - beforeDrawing.strokes.count
            let isStrokeAddition = addedCount > 0 &&
                zip(beforeDrawing.strokes, afterDrawing.strokes).allSatisfy {
                    Self.isSameStroke($0, $1)
                }

            if isStrokeAddition {
                // كل ضربة قلم خطوة مستقلة: النقطة وحدها، ثم الحرف،
                // حتى لو وصلت عدة ضربات في تحديث واحد.
                var previousData = beforeData
                for count in (beforeDrawing.strokes.count + 1)...afterDrawing.strokes.count {
                    let intermediateData = count == afterDrawing.strokes.count
                        ? drawingData
                        : PKDrawing(strokes: Array(afterDrawing.strokes.prefix(count))).dataRepresentation()
                    pushUndoSnapshot(ImageEditSnapshot(documentID: documentID,
                                                       pageIndex: pageIndex,
                                                       before: extras,
                                                       after: extras,
                                                       beforeDrawingData: previousData,
                                                       afterDrawingData: intermediateData,
                                                       actionName: "ضربة قلم"))
                    previousData = intermediateData
                }
            } else {
                pushUndoSnapshot(ImageEditSnapshot(documentID: documentID,
                                                   pageIndex: pageIndex,
                                                   before: extras,
                                                   after: extras,
                                                   beforeDrawingData: beforeData,
                                                   afterDrawingData: drawingData,
                                                   actionName: "تعديل خط اليد"))
            }
        }

        documents[documentIndex].pages[pageIndex].drawingData = drawingData
        documents[documentIndex].modifiedAt = Date()
        if committing { scheduleSave() }
    }

    private static func isSameStroke(_ lhs: PKStroke, _ rhs: PKStroke) -> Bool {
        lhs.path.count == rhs.path.count &&
        lhs.path.creationDate == rhs.path.creationDate &&
        abs(lhs.renderBounds.minX - rhs.renderBounds.minX) < 0.01 &&
        abs(lhs.renderBounds.minY - rhs.renderBounds.minY) < 0.01 &&
        abs(lhs.renderBounds.width - rhs.renderBounds.width) < 0.01 &&
        abs(lhs.renderBounds.height - rhs.renderBounds.height) < 0.01
    }
    
    func replaceExtras(documentID: UUID, pageIndex: Int, extras: PageExtras,
                       recordUndo: Bool = true) {
        guard let documentIndex = documentIndex(documentID), documents[documentIndex].pages.indices.contains(pageIndex) else { return }
        var updatedExtras = extras
        updatedExtras.pageNumber = pageIndex + 1
        let beforeExtras = documents[documentIndex].pages[pageIndex].extras
        guard beforeExtras != updatedExtras else { return }
        if recordUndo {
            let drawingData = documents[documentIndex].pages[pageIndex].drawingData
            pushUndoSnapshot(ImageEditSnapshot(documentID: documentID,
                                               pageIndex: pageIndex,
                                               before: beforeExtras,
                                               after: updatedExtras,
                                               beforeDrawingData: drawingData,
                                               afterDrawingData: drawingData,
                                               actionName: "تعديل الصفحة"))
        }
        documents[documentIndex].pages[pageIndex].extras = updatedExtras
        documents[documentIndex].modifiedAt = Date()
        scheduleSave()
    }
    
    /// يغيّر حجم الورق لكل صفحات الملف (عدا الصفحات المستوردة من PDF/صور) ويعدّل مستطيل نص الصفحة ليطابق المنطقة القابلة للكتابة.
    func setPageSize(_ size: BoardPageSize, documentID: UUID) {
        guard let di = documentIndex(documentID) else { return }
        for pi in documents[di].pages.indices {
            guard documents[di].pages[pi].background.kind == .plain else { continue }
            documents[di].pages[pi].pageSize = size
            let page = documents[di].pages[pi]
            let writable = PageMetrics.writableRect(for: size, margins: page.margins)
            if let ti = page.extras.texts.firstIndex(where: { $0.id == page.id }) {
                documents[di].pages[pi].extras.texts[ti].setRect(writable)
            }
        }
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// الهوامش خاصة بكل ملف: تُطبَّق على كل صفحات الملف (عدا المستوردة) وتعدّل مستطيل نص الصفحة.
    func setMargins(_ margins: PageMargins, documentID: UUID) {
        guard let di = documentIndex(documentID) else { return }
        for pi in documents[di].pages.indices {
            guard documents[di].pages[pi].background.kind == .plain else { continue }
            documents[di].pages[pi].margins = margins
            let page = documents[di].pages[pi]
            let writable = PageMetrics.writableRect(for: page.pageSize, margins: margins)
            if let ti = page.extras.texts.firstIndex(where: { $0.id == page.id }) {
                documents[di].pages[pi].extras.texts[ti].setRect(writable)
            }
        }
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// اتجاه الصفحة لكل صفحات plain: بدّل العرض/الارتفاع إن لزم للاتجاه
    /// المطلوب وعدّل مستطيل نص جسم الصفحة للمنطقة القابلة للكتابة
    /// الجديدة. الصفحات المستوردة لا تُلمس.
    func setPageOrientation(landscape: Bool, documentID: UUID) {
        guard let di = documentIndex(documentID) else { return }
        var changed = false
        for pi in documents[di].pages.indices {
            guard documents[di].pages[pi].background.kind == .plain else { continue }
            let size = documents[di].pages[pi].pageSize
            let needsSwap = landscape ? size.width < size.height : size.width > size.height
            guard needsSwap else { continue }
            let swapped = BoardPageSize(width: size.height, height: size.width)
            documents[di].pages[pi].pageSize = swapped
            let page = documents[di].pages[pi]
            let writable = PageMetrics.writableRect(for: swapped, margins: page.margins)
            if let ti = page.extras.texts.firstIndex(where: { $0.id == page.id }) {
                documents[di].pages[pi].extras.texts[ti].setRect(writable)
            }
            changed = true
        }
        guard changed else { return }
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// إعدادات ترقيم الصفحات على مستوى المستند كله.
    func setPageNumbering(_ settings: PageNumberingSettings, documentID: UUID) {
        guard let di = documentIndex(documentID) else { return }
        guard documents[di].pageNumbering != settings else { return }
        documents[di].pageNumbering = settings
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// خطوط الإرشاد تُطبَّق على كل صفحات المستند.
    func setGuides(_ guides: PageGuides, documentID: UUID) {
        guard let di = documentIndex(documentID) else { return }
        var changed = false
        for pi in documents[di].pages.indices where documents[di].pages[pi].guides != guides {
            documents[di].pages[pi].guides = guides
            changed = true
        }
        guard changed else { return }
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// محاذاة صندوق نص (من شريط تنسيق الكيبورد) قابلة للتراجع.
    func updateTextAlignment(id: UUID, alignment: BoardTextAlignment, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "محاذاة النص") { page in
            if let ti = page.extras.texts.firstIndex(where: { $0.id == id }) {
                page.extras.texts[ti].alignment = alignment
            }
        }
    }

    func updateText(id: UUID, text: String, documentID: UUID, pageIndex: Int) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex) else { return }
        if let ti = documents[di].pages[pageIndex].extras.texts.firstIndex(where: { $0.id == id }) {
            let page = documents[di].pages[pageIndex]
            let oldText = page.extras.texts[ti].text
            let isBodyText = pageBodyTextIndex(page) == ti
            documents[di].pages[pageIndex].extras.texts[ti].text = text
            // الجدول داخل تدفق النص: أسطر فارغة قبل مرساته تدفعه لأسفل
            // وحذفها يرفعه، حياً مع كل ضغطة Enter في محرر نص الصفحة.
            if isBodyText, !page.extras.tables.isEmpty {
                repositionTablesForBodyTextChange(page: &documents[di].pages[pageIndex],
                                                  oldText: oldText, newText: text)
            }
        } else {
            let newText = BoardText(id: id, text: text, rect: CGRect(x: 50, y: 50, width: 200, height: 40), languageCode: "en-US", fontSize: 12)
            documents[di].pages[pageIndex].extras.texts.append(newText)
        }
        documents[di].modifiedAt = Date()
        scheduleSave()
    }
    
    func addImage(_ image: UIImage, documentID: UUID, pageIndex: Int, center: CGPoint? = nil, preferJPEG: Bool = false) {
        guard let documentIndex = documentIndex(documentID), documents[documentIndex].pages.indices.contains(pageIndex),
              let data = (preferJPEG ? image.boardJPEGData() : image.boardPNGData()) else { return }
        
        let page = documents[documentIndex].pages[pageIndex]
        let pageRect = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        let scale = min(pageRect.width * 0.48 / max(image.size.width, 1), pageRect.height * 0.34 / max(image.size.height, 1), 1)
        let width = max(image.size.width * scale, 60)
        let height = max(image.size.height * scale, 60)
        
        var originX = pageRect.midX - width / 2
        var originY = pageRect.midY - height / 2
        if let center {
            originX = min(max(center.x - width / 2, pageRect.minX), max(pageRect.maxX - width, pageRect.minX))
            originY = min(max(center.y - height / 2, pageRect.minY), max(pageRect.maxY - height, pageRect.minY))
        }
        let imageItem = BoardImage(x: originX, y: originY, w: width, h: height, pngData: data)
        performImageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "إضافة صورة") { $0.append(imageItem) }
    }
    
    func updateImage(_ id: UUID, rect: CGRect, documentID: UUID, pageIndex: Int, committing: Bool = true) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex), let ii = documents[di].pages[pageIndex].extras.images.firstIndex(where: { $0.id == id }) else { return }
        if !committing {
            if pendingGestureSnapshot?.documentID != documentID || pendingGestureSnapshot?.pageIndex != pageIndex {
                pendingGestureSnapshot = (documentID, pageIndex, documents[di].pages[pageIndex].extras, documents[di].pages[pageIndex].drawingData)
            }
        }
        let s = rect.standardized
        documents[di].pages[pageIndex].extras.images[ii].x = s.minX
        documents[di].pages[pageIndex].extras.images[ii].y = s.minY
        documents[di].pages[pageIndex].extras.images[ii].w = max(s.width, 1)
        documents[di].pages[pageIndex].extras.images[ii].h = max(s.height, 1)
        documents[di].modifiedAt = Date()
        if committing {
            if let snapshot = pendingGestureSnapshot, snapshot.documentID == documentID, snapshot.pageIndex == pageIndex {
                pushUndoSnapshot(ImageEditSnapshot(documentID: documentID, pageIndex: pageIndex, before: snapshot.extras, after: documents[di].pages[pageIndex].extras, beforeDrawingData: snapshot.drawingData, afterDrawingData: documents[di].pages[pageIndex].drawingData, actionName: "تحريك صورة"))
            }
            pendingGestureSnapshot = nil
            scheduleSave()
        }
    }
    
    func deleteImage(_ id: UUID, documentID: UUID, pageIndex: Int) {
        performImageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "حذف صورة") { $0.removeAll { $0.id == id } }
    }
    
    /// إضافة فيديو مضمّن (الملف في Documents/CivilBoard/Videos، وهنا
    /// الاسم فقط): عرض ~٠٫٦٢ من القابل للكتابة، وارتفاع حسب نسبة
    /// العرض/الارتفاع مقيَّداً بالصفحة، موسَّطاً — مثل addImage.
    @discardableResult
    func addVideo(fileName: String, aspectRatio: CGFloat, documentID: UUID, pageIndex: Int) -> UUID? {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex) else { return nil }
        let page = documents[di].pages[pageIndex]
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        let ratio = (aspectRatio.isFinite && aspectRatio > 0) ? aspectRatio : 16.0 / 9.0
        var width = writable.width * 0.62
        var height = width / ratio
        if height > writable.height {
            height = writable.height
            width = height * ratio
        }
        width = max(width, 30)
        height = max(height, 30)
        let rect = CGRect(x: writable.midX - width / 2,
                          y: writable.midY - height / 2,
                          width: width, height: height)
        let video = BoardVideo(fileName: fileName, rect: rect)
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "إضافة فيديو") { page in
            page.extras.videos.append(video)
        }
        return video.id
    }

    func updateVideo(id: UUID, rect: CGRect, documentID: UUID, pageIndex: Int, committing: Bool = true) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex),
              let vi = documents[di].pages[pageIndex].extras.videos.firstIndex(where: { $0.id == id }) else { return }
        if !committing {
            if pendingGestureSnapshot?.documentID != documentID || pendingGestureSnapshot?.pageIndex != pageIndex {
                pendingGestureSnapshot = (documentID, pageIndex, documents[di].pages[pageIndex].extras, documents[di].pages[pageIndex].drawingData)
            }
        }
        documents[di].pages[pageIndex].extras.videos[vi].setRect(rect)
        documents[di].modifiedAt = Date()
        if committing {
            if let snapshot = pendingGestureSnapshot, snapshot.documentID == documentID, snapshot.pageIndex == pageIndex {
                pushUndoSnapshot(ImageEditSnapshot(documentID: documentID, pageIndex: pageIndex, before: snapshot.extras, after: documents[di].pages[pageIndex].extras, beforeDrawingData: snapshot.drawingData, afterDrawingData: documents[di].pages[pageIndex].drawingData, actionName: "تحريك فيديو"))
            }
            pendingGestureSnapshot = nil
            scheduleSave()
        }
    }

    /// حذف مرجع الفيديو من الصفحة فقط؛ حذف الملف وإيقاف التشغيل
    /// مسؤولية الواجهة.
    func deleteVideo(id: UUID, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "حذف فيديو") { page in
            page.extras.videos.removeAll { $0.id == id }
        }
    }

    func updateImageRotation(_ id: UUID, rotation: Double, documentID: UUID, pageIndex: Int, committing: Bool = true) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex), let ii = documents[di].pages[pageIndex].extras.images.firstIndex(where: { $0.id == id }) else { return }
        if !committing {
            if pendingGestureSnapshot?.documentID != documentID || pendingGestureSnapshot?.pageIndex != pageIndex {
                pendingGestureSnapshot = (documentID, pageIndex, documents[di].pages[pageIndex].extras, documents[di].pages[pageIndex].drawingData)
            }
        }
        documents[di].pages[pageIndex].extras.images[ii].rotation = rotation
        documents[di].modifiedAt = Date()
        if committing {
            if let snapshot = pendingGestureSnapshot, snapshot.documentID == documentID, snapshot.pageIndex == pageIndex {
                pushUndoSnapshot(ImageEditSnapshot(documentID: documentID, pageIndex: pageIndex, before: snapshot.extras, after: documents[di].pages[pageIndex].extras, beforeDrawingData: snapshot.drawingData, afterDrawingData: documents[di].pages[pageIndex].drawingData, actionName: "تدوير صورة"))
            }
            pendingGestureSnapshot = nil
            scheduleSave()
        }
    }
    
    func updateImageCrop(_ id: UUID, cropRect: CGRect?, documentID: UUID, pageIndex: Int, committing: Bool = true) {
        performImageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "اقتصاص صورة") { images in
            if let ii = images.firstIndex(where: { $0.id == id }) { images[ii].cropRect = cropRect }
        }
    }
    
    func bringImageToFront(_ id: UUID, documentID: UUID, pageIndex: Int) {
        performImageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "تقديم صورة") { images in
            if let ii = images.firstIndex(where: { $0.id == id }), ii != images.count - 1 { let img = images.remove(at: ii); images.append(img) }
        }
    }
    
    func sendImageToBack(_ id: UUID, documentID: UUID, pageIndex: Int) {
        performImageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "تأخير صورة") { images in
            if let ii = images.firstIndex(where: { $0.id == id }), ii != 0 { let img = images.remove(at: ii); images.insert(img, at: 0) }
        }
    }
    
    func copyImage(_ id: UUID, documentID: UUID, pageIndex: Int) {
        if let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex), let image = documents[di].pages[pageIndex].extras.images.first(where: { $0.id == id }) { imageClipboard = image }
    }
    
    func cutImage(_ id: UUID, documentID: UUID, pageIndex: Int) {
        copyImage(id, documentID: documentID, pageIndex: pageIndex)
        deleteImage(id, documentID: documentID, pageIndex: pageIndex)
    }
    
    @discardableResult
    func pasteImage(documentID: UUID, pageIndex: Int, offset: CGSize = CGSize(width: 24, height: 24)) -> UUID? {
        guard let source = imageClipboard, let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex) else { return nil }
        let pageRect = documents[di].pages[pageIndex].pageSize.rect
        let x = min(max(source.x + offset.width, pageRect.minX), pageRect.maxX - source.w)
        let y = min(max(source.y + offset.height, pageRect.minY), pageRect.maxY - source.h)
        let copy = BoardImage(x: x, y: y, w: source.w, h: source.h, pngData: source.pngData, rotation: source.rotation, cropRect: source.cropRect)
        performImageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "لصق صورة") { $0.append(copy) }
        return copy.id
    }
    
    private func normalizedPageSize(from size: CGSize) -> BoardPageSize {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let longest = max(width, height)
        let maximumViewSide: CGFloat = 1500
        let scale = min(maximumViewSide / longest, 1)
        return BoardPageSize(width: width * scale, height: height * scale)
    }
    
    @discardableResult
    func importImagesAsNewDocument(images: [UIImage], name: String) -> UUID? {
        let pages = images.compactMap { image -> BoardPageData? in
            guard let data = image.boardPNGData() else { return nil }
            return BoardPageData(pageSize: normalizedPageSize(from: image.size), background: .importedImage(data: data, sourceName: name), showsWritingGuides: false)
        }
        guard !pages.isEmpty else { return nil }
        return createDocument(name: name, pages: pages)
    }
    
    @discardableResult
    func importPDFAsNewDocument(url: URL, name: String? = nil) async -> UUID? {
        let displayName = cleanedName(name ?? url.deletingPathExtension().lastPathComponent, fallback: "PDF مستورد")
        let pages = await pagesFromPDF(url: url, sourceName: displayName)
        guard !pages.isEmpty else { return nil }
        return createDocument(name: displayName, pages: pages)
    }
    
    private func pagesFromPDF(url: URL, sourceName: String?) async -> [BoardPageData] {
        let shouldStopAccessing = url.startAccessingSecurityScopedResource()
        defer { if shouldStopAccessing { url.stopAccessingSecurityScopedResource() } }
        
        guard let pdfDocument = PDFDocument(url: url), pdfDocument.pageCount > 0 else { return [] }
        
        var result: [BoardPageData] = []
        for pageIndex in 0..<pdfDocument.pageCount {
            guard let pdfPage = pdfDocument.page(at: pageIndex) else { continue }
            let pdfBounds = pdfPage.bounds(for: .mediaBox)
            let logicalSize = normalizedPageSize(from: pdfBounds.size)
            let renderScale: CGFloat = 8.0
            let targetSize = CGSize(width: logicalSize.width * renderScale, height: logicalSize.height * renderScale)
            let image = renderPDFPage(pdfPage, targetSize: targetSize)
            
            guard let data = image.pngData() else { continue }
            // حفظ أصل PDF المتجهي لصفحة واحدة: الرسم لاحقاً بأي دقة بلا بكسلات.
            let single = PDFDocument()
            single.insert(pdfPage, at: 0)
            result.append(BoardPageData(pageSize: logicalSize, background: .importedPDFPage(data: data, sourceName: sourceName, pdfData: single.dataRepresentation()), showsWritingGuides: false))
        }
        return result
    }
    
    private func renderPDFPage(_ page: PDFPage, targetSize: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { context in
            let cgContext = context.cgContext
            cgContext.setFillColor(UIColor.white.cgColor)
            cgContext.fill(CGRect(origin: .zero, size: targetSize))
            
            cgContext.saveGState()
            let pdfBounds = page.bounds(for: .mediaBox)
            let scaleX = targetSize.width / pdfBounds.width
            let scaleY = targetSize.height / pdfBounds.height
            let scale = min(scaleX, scaleY)
            let xOffset = (targetSize.width - pdfBounds.width * scale) / 2
            let yOffset = (targetSize.height - pdfBounds.height * scale) / 2
            
            cgContext.translateBy(x: xOffset, y: targetSize.height - yOffset)
            cgContext.scaleBy(x: scale, y: -scale)
            cgContext.translateBy(x: -pdfBounds.minX, y: -pdfBounds.minY)
            
            cgContext.interpolationQuality = .high
            cgContext.setAllowsAntialiasing(true)
            cgContext.setShouldAntialias(true)
            
            page.draw(with: .mediaBox, to: cgContext)
            cgContext.restoreGState()
        }
    }
    
    // MARK: - PDF export (to a specific destination URL)
    
    func writePDF(documentID: UUID, to destinationURL: URL) throws {
        guard let document = document(documentID) else { throw ExportError.documentNotFound }
        
        let parentDirectory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
        
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        
        let firstPageSize = document.pages.first?.pageSize ?? BoardPageSize.a4
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: firstPageSize.cgSize))
        
        try renderer.writePDF(to: destinationURL) { context in
            for (pageIndex, page) in document.pages.enumerated() {
                context.beginPage(withBounds: page.pageSize.rect, pageInfo: [:])
                drawPage(page, in: context.cgContext, pageIndex: pageIndex, pageNumbering: document.pageNumbering)
            }
        }
    }
    
    // MARK: - PDF export (into app's temp exports folder)
    
    func exportPDF(documentID: UUID) throws -> URL {
        guard let document = document(documentID) else { throw ExportError.documentNotFound }
        try ensureFolders()
        
        let safeName = safeFileName(document.name)
        let destinationURL = exportFolderURL.appendingPathComponent(safeName).appendingPathExtension("pdf")
        
        try writePDF(documentID: documentID, to: destinationURL)
        return destinationURL
    }
    
    func renderPageRegion(documentID: UUID, pageIndex: Int, rect: CGRect) -> UIImage? {
        guard let document = document(documentID), document.pages.indices.contains(pageIndex) else { return nil }
        let page = document.pages[pageIndex]
        let region = rect.standardized.intersection(page.pageSize.rect)
        guard !region.isNull, region.width >= 2, region.height >= 2 else { return nil }
        
        let longest = max(region.width, region.height)
        let scale = min(max(12288 / longest, 1), 10)
        
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        
        let renderer = UIGraphicsImageRenderer(size: region.size, format: format)
        return renderer.image { ctx in
            let context = ctx.cgContext
            context.translateBy(x: -region.minX, y: -region.minY)
            context.clip(to: region)
            drawPage(page, in: context, inkScale: scale, visibleRect: region, pageIndex: pageIndex, pageNumbering: document.pageNumbering)
        }
    }
    
    /// صورة الصفحة كاملة (خلفية PDF/صورة + صور + أشكال/جداول + خط يد + نصوص) لاستخدام OCR.
    func renderPageImage(documentID: UUID, pageIndex: Int, scale: CGFloat = 3) -> UIImage? {
        guard let document = document(documentID), document.pages.indices.contains(pageIndex) else { return nil }
        let page = document.pages[pageIndex]
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: page.pageSize.rect.size, format: format)
        return renderer.image { ctx in
            drawPage(page, in: ctx.cgContext, inkScale: scale, pageIndex: pageIndex, pageNumbering: document.pageNumbering)
        }
    }

    private func inkScale(for pageSize: BoardPageSize) -> CGFloat {
        max(pageSize.width, pageSize.height) > 1000 ? 8 : 12
    }
    
    private func drawPage(_ page: BoardPageData, in context: CGContext, inkScale customScale: CGFloat? = nil, visibleRect: CGRect? = nil, pageIndex: Int = 0, pageNumbering: PageNumberingSettings = PageNumberingSettings()) {
        context.saveGState()
        UIColor.white.setFill()
        context.fill(page.pageSize.rect)
        
        drawBackground(page.background, pageSize: page.pageSize, in: context)
        
        if page.showsWritingGuides, page.background.kind == .plain { drawWritingGuides(pageSize: page.pageSize, in: context) }
        if let template = page.template, page.background.kind == .plain { drawTemplate(template, page: page, in: context) }
        
        drawHighlights(page.extras.highlights, pageSize: page.pageSize, in: context)
        drawInsertedImages(page.extras.images, pageSize: page.pageSize, in: context)
        drawVideos(page.extras.videos, pageSize: page.pageSize, in: context)
        drawShapesAndTables(page, in: context)
        drawStrokes(page.drawing, pageSize: page.pageSize, in: context, scale: customScale ?? inkScale(for: page.pageSize), visibleRect: visibleRect)
        drawTexts(page.extras.texts, lineSpacing: page.lineSpacing, pageSize: page.pageSize, in: context)
        drawPageNumber(label: pageNumbering.label(pageIndex: pageIndex), pageSize: page.pageSize, margins: page.margins, in: context)
        
        context.restoreGState()
    }
    
    /// الأشكال والجداول متجهية: تُرسم بدقة 3x عند التصدير حتى لا تضعف جودتها.
    private func drawShapesAndTables(_ page: BoardPageData, in context: CGContext) {
        for shape in page.extras.shapes {
            let renderer = ImageRenderer(content: BoardShapeView(shape: shape).frame(width: shape.w, height: shape.h))
            renderer.scale = 6
            if let image = renderer.uiImage { image.draw(in: shape.rect) }
        }
        for table in page.extras.tables {
            let renderer = ImageRenderer(content: BoardTableView(table: table).frame(width: table.w, height: table.h))
            renderer.scale = 6
            if let image = renderer.uiImage { image.draw(in: table.rect) }
        }
    }

    private func drawStrokes(_ drawing: PKDrawing, pageSize: BoardPageSize, in context: CGContext, scale: CGFloat, visibleRect: CGRect?) {
        guard !drawing.strokes.isEmpty else { return }
        let pageRect = pageSize.rect
        let target = (visibleRect ?? pageRect).intersection(pageRect)
        guard !target.isNull, !target.isEmpty else { return }
        let drawingImage = drawing.image(from: target, scale: scale)
        context.saveGState()
        context.clip(to: target)
        context.interpolationQuality = .high
        drawingImage.draw(in: target)
        context.restoreGState()
    }
    
    private func drawBackground(_ background: BoardPageBackground, pageSize: BoardPageSize, in context: CGContext) {
        if let pdfData = background.pdfData, let doc = PDFDocument(data: pdfData), let page = doc.page(at: 0) {
            context.saveGState()
            let b = page.bounds(for: .mediaBox)
            let sc = min(pageSize.width / max(b.width, 1), pageSize.height / max(b.height, 1))
            context.translateBy(x: (pageSize.width - b.width * sc) / 2, y: pageSize.height - (pageSize.height - b.height * sc) / 2)
            context.scaleBy(x: sc, y: -sc)
            context.translateBy(x: -b.minX, y: -b.minY)
            context.interpolationQuality = .high
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
            return
        }
        guard background.kind != .plain, let data = background.imageData, let image = UIImage(data: data), let cgImage = image.cgImage else { return }
        context.saveGState()
        context.translateBy(x: 0, y: pageSize.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(cgImage, in: pageSize.rect)
        context.restoreGState()
    }
    
    private func drawWritingGuides(pageSize: BoardPageSize, in context: CGContext) {
        let writable = PageMetrics.writableRect(for: pageSize)
        context.saveGState()
        context.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.10).cgColor)
        context.setLineWidth(0.55)
        for index in 0...PageMetrics.lineCount(for: pageSize) {
            let y = PageMetrics.lineY(at: index, pageSize: pageSize)
            guard y <= writable.maxY else { continue }
            context.move(to: CGPoint(x: writable.minX, y: y))
            context.addLine(to: CGPoint(x: writable.maxX, y: y))
        }
        context.strokePath()
        
        context.setStrokeColor(UIColor.systemRed.withAlphaComponent(0.12).cgColor)
        context.setLineWidth(0.6)
        context.move(to: CGPoint(x: writable.minX, y: writable.minY))
        context.addLine(to: CGPoint(x: writable.minX, y: writable.maxY))
        context.strokePath()
        context.restoreGState()
    }
    
    private func drawTemplate(_ template: PageTemplate, page: BoardPageData, in context: CGContext) {
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        context.saveGState()
        context.clip(to: writable)
        context.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.14).cgColor)
        context.setLineWidth(0.6)
        let step: CGFloat = PageMetrics.lineHeight
        switch template {
        case .grid:
            var x = writable.minX
            while x <= writable.maxX { context.move(to: CGPoint(x: x, y: writable.minY)); context.addLine(to: CGPoint(x: x, y: writable.maxY)); x += step }
            var y = writable.minY
            while y <= writable.maxY { context.move(to: CGPoint(x: writable.minX, y: y)); context.addLine(to: CGPoint(x: writable.maxX, y: y)); y += step }
            context.strokePath()
        case .dotted:
            context.setFillColor(UIColor.systemBlue.withAlphaComponent(0.25).cgColor)
            var y = writable.minY
            while y <= writable.maxY {
                var x = writable.minX
                while x <= writable.maxX { context.fillEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)); x += step }
                y += step
            }
        case .cornell:
            let dividerX = writable.minX + writable.width * 0.3
            context.move(to: CGPoint(x: dividerX, y: writable.minY)); context.addLine(to: CGPoint(x: dividerX, y: writable.maxY - step * 4))
            context.move(to: CGPoint(x: writable.minX, y: writable.maxY - step * 4)); context.addLine(to: CGPoint(x: writable.maxX, y: writable.maxY - step * 4))
            context.strokePath()
        case .planner:
            let midX = writable.midX
            context.move(to: CGPoint(x: midX, y: writable.minY)); context.addLine(to: CGPoint(x: midX, y: writable.maxY))
            context.strokePath()
        case .todo:
            var y = writable.minY + step
            while y <= writable.maxY {
                context.stroke(CGRect(x: writable.maxX - step * 0.7, y: y - step * 0.75, width: step * 0.55, height: step * 0.55))
                y += step
            }
        case .blank, .lined, .lecture, .meeting, .diary:
            break
        }
        context.restoreGState()
    }

    private func drawHighlights(_ highlights: [Highlight], pageSize: BoardPageSize, in context: CGContext) {
        context.saveGState()
        context.clip(to: pageSize.rect)
        for highlight in highlights {
            let rect = highlight.rect.standardized.intersection(pageSize.rect)
            guard !rect.isNull, !rect.isEmpty else { continue }
            highlight.color.withAlphaComponent(0.34).setFill()
            context.fill(rect)
        }
        context.restoreGState()
    }
    
    private func drawInsertedImages(_ images: [BoardImage], pageSize: BoardPageSize, in context: CGContext) {
        context.saveGState()
        context.clip(to: pageSize.rect)
        for image in images {
            guard let uiImage = image.croppedImage, let cgImage = uiImage.cgImage else { continue }
            let rect = image.rect.standardized
            context.saveGState()
            context.translateBy(x: 0, y: rect.midY)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: 0, y: -rect.midY)
            if image.rotation != 0 {
                context.translateBy(x: rect.midX, y: rect.midY)
                context.rotate(by: -CGFloat(image.rotation))
                context.translateBy(x: -rect.midX, y: -rect.midY)
            }
            context.interpolationQuality = .high
            context.draw(cgImage, in: rect)
            context.restoreGState()
        }
        context.restoreGState()
    }
    
    private func drawTexts(_ texts: [BoardText], lineSpacing: CGFloat, pageSize: BoardPageSize, in context: CGContext) {
        context.saveGState()
        context.clip(to: pageSize.rect)
        for text in texts { text.draw(lineSpacing: lineSpacing) }
        context.restoreGState()
    }
    
    /// الفيديو في التصدير/OCR: مستطيل داكن بمثلث تشغيل (آمن وسريع؛
    /// مصغّرة AVAssetImageGenerator المتزامنة قد تبطئ التصدير كله).
    private func drawVideos(_ videos: [BoardVideo], pageSize: BoardPageSize, in context: CGContext) {
        guard !videos.isEmpty else { return }
        context.saveGState()
        context.clip(to: pageSize.rect)
        for video in videos {
            let rect = video.rect.standardized.intersection(pageSize.rect)
            guard !rect.isNull, !rect.isEmpty else { continue }
            let radius = min(10, rect.width / 8, rect.height / 8)
            let body = UIBezierPath(roundedRect: rect, cornerRadius: radius)
            UIColor(white: 0.12, alpha: 1).setFill()
            body.fill()
            let side = min(rect.width, rect.height) * 0.32
            guard side >= 8 else { continue }
            let triangle = UIBezierPath()
            triangle.move(to: CGPoint(x: rect.midX - side * 0.38, y: rect.midY - side / 2))
            triangle.addLine(to: CGPoint(x: rect.midX - side * 0.38, y: rect.midY + side / 2))
            triangle.addLine(to: CGPoint(x: rect.midX + side * 0.55, y: rect.midY))
            triangle.close()
            UIColor.white.withAlphaComponent(0.92).setFill()
            triangle.fill()
        }
        context.restoreGState()
    }

    private func drawPageNumber(label: String?, pageSize: BoardPageSize, margins: PageMargins, in context: CGContext) {
        guard let label, !label.isEmpty else { return }
        let numberRect = PageMetrics.pageNumberRect(for: pageSize, margins: margins)
        guard numberRect.minY < pageSize.height else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let font = UIFont.systemFont(ofSize: 10)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel, .paragraphStyle: paragraph]
        NSString(string: label).draw(in: numberRect, withAttributes: attributes)
    }
    
    private func safeFileName(_ name: String) -> String {
        var safe = name
        let invalidCharacters: [String] = ["/", ":", "\\", "?", "%", "*", "|", "\"", "<", ">"]
        for char in invalidCharacters { safe = safe.replacingOccurrences(of: char, with: "-") }
        safe = safe.trimmingCharacters(in: .whitespacesAndNewlines)
        return safe.isEmpty ? "CivilBoard" : safe
    }
}

extension BoardTool {
    var storageValue: String {
        switch self {
        case .select:      return "select"
        case .pen:         return "pen"
        case .highlighter: return "highlighter"
        case .mouse:       return "mouse"
        case .none:        return "none"
        }
    }
    
    init?(storageValue: String) {
        switch storageValue {
        case "select":      self = .select
        case "pen":         self = .pen
        case "highlighter": self = .highlighter
        case "mouse":       self = .mouse
        case "none":        self = .none
        case "laser":       self = .mouse // Backward compatibility with older versions
        default:            return nil
        }
    }
}

enum ExportError: LocalizedError {
    case documentNotFound
    var errorDescription: String? {
        switch self {
        case .documentNotFound: return "تعذّر العثور على الملف المطلوب تصديره."
        }
    }
}

// MARK: - Unified selection, search, audio anchors, templates

extension EditorSession {

    struct SearchHit: Identifiable, Equatable {
        let id = UUID()
        let documentID: UUID
        let documentName: String
        let pageIndex: Int
        let kind: String
        let snippet: String
        static func == (lhs: SearchHit, rhs: SearchHit) -> Bool {
            lhs.documentID == rhs.documentID && lhs.pageIndex == rhs.pageIndex && lhs.kind == rhs.kind && lhs.snippet == rhs.snippet
        }
    }

    /// ملخص ما داخل مستطيل التحديد من كل الأنواع.
    func selectionSummary(rect: CGRect, documentID: UUID, pageIndex: Int) -> (texts: Int, strokes: Int, images: Int, highlights: Int, anchors: Int) {
        guard let doc = document(documentID), doc.pages.indices.contains(pageIndex) else { return (0, 0, 0, 0, 0) }
        let page = doc.pages[pageIndex]
        let contents = Self.extractContents(from: page, rect: rect, removing: false).contents
        return (contents.texts.count, contents.strokes.count, contents.images.count, contents.highlights.count, contents.audioAnchors.count)
    }

    @discardableResult
    func copySelection(rect: CGRect, documentID: UUID, pageIndex: Int) -> Bool {
        guard let doc = document(documentID), doc.pages.indices.contains(pageIndex) else { return false }
        let contents = Self.extractContents(from: doc.pages[pageIndex], rect: rect, removing: false).contents
        guard !contents.isEmpty else { return false }
        selectionClipboard = contents
        return true
    }

    func deleteSelection(rect: CGRect, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "حذف التحديد") { page in
            _ = Self.extractContents(from: &page, rect: rect, removing: true)
        }
    }

    func cutSelection(rect: CGRect, documentID: UUID, pageIndex: Int) {
        if copySelection(rect: rect, documentID: documentID, pageIndex: pageIndex) {
            deleteSelection(rect: rect, documentID: documentID, pageIndex: pageIndex)
        }
    }

    /// ينقل نصوص خط اليد المكتوبة بالقلم فقط داخل التحديد.
    func moveSelection(rect: CGRect, by delta: CGSize, documentID: UUID, pageIndex: Int,
                       recordUndo: Bool = true) {
        guard delta.width != 0 || delta.height != 0 else { return }
        if recordUndo {
            performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "نقل خط اليد") { page in
                let contents = Self.extractContents(from: &page, rect: rect, removing: true).contents
                Self.insert(contents, into: &page, offset: delta)
            }
        } else {
            guard let di = documentIndex(documentID),
                  documents[di].pages.indices.contains(pageIndex) else { return }
            var page = documents[di].pages[pageIndex]
            let contents = Self.extractContents(from: &page, rect: rect, removing: true).contents
            guard !contents.strokes.isEmpty else { return }
            Self.insert(contents, into: &page, offset: delta)
            documents[di].pages[pageIndex] = page
            documents[di].modifiedAt = Date()
            scheduleSave()
        }
    }

    @discardableResult
    func pasteSelection(documentID: UUID, pageIndex: Int, offset: CGSize = CGSize(width: 24, height: 24)) -> Bool {
        guard let clipboard = selectionClipboard, !clipboard.isEmpty else { return false }
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "لصق التحديد") { page in
            Self.insert(clipboard, into: &page, offset: offset)
        }
        return true
    }

    private static func insert(_ contents: SelectionClipboard, into page: inout BoardPageData, offset: CGSize) {
        // التحديد مخصص لخط اليد بالقلم فقط؛ لا تُدرج نصوص مطبوعة أو صور أو هايلايتر.
        guard !contents.strokes.isEmpty else { return }
        var drawing = page.drawing
        for var stroke in contents.strokes {
            stroke.transform = stroke.transform.concatenating(
                CGAffineTransform(translationX: offset.width, y: offset.height))
            drawing.strokes.append(stroke)
        }
        page.drawing = drawing
    }

    /// يستخرج ضربات القلم فقط من مستطيل التحديد؛ ومع removing يحذفها من الصفحة.
    private static func extractContents(from page: BoardPageData, rect: CGRect, removing: Bool) -> (contents: SelectionClipboard, page: BoardPageData) {
        var copy = page
        let result = extractContents(from: &copy, rect: rect, removing: removing)
        return (result.contents, copy)
    }

    private static func extractContents(from page: inout BoardPageData, rect: CGRect, removing: Bool) -> (contents: SelectionClipboard, page: BoardPageData) {
        var contents = SelectionClipboard()
        let drawing = page.drawing
        contents.strokes = drawing.strokes.filter { Self.isStroke($0, selectedBy: rect) }
        if removing, !contents.strokes.isEmpty {
            page.drawing = PKDrawing(strokes: drawing.strokes.filter {
                !Self.isStroke($0, selectedBy: rect)
            })
        }
        return (contents, page)
    }

    private static func isStroke(_ stroke: PKStroke, selectedBy rect: CGRect) -> Bool {
        let bounds = stroke.renderBounds
        guard bounds.intersects(rect) else { return false }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        if rect.contains(center) { return true }
        let intersection = bounds.intersection(rect)
        guard !intersection.isNull else { return false }
        let boundsArea = max(bounds.width * bounds.height, 0.01)
        return intersection.width * intersection.height >= boundsArea * 0.5
    }

    private static func extractBodyLines(from body: inout BoardText, rect: CGRect, writable: CGRect, lineSpacing: CGFloat, removing: Bool) -> BoardText? {
        guard rect.intersects(writable), !body.text.isEmpty else { return nil }
        let lineHeight = max(body.fontSize * lineSpacing, 1)
        let source = body.text as NSString
        // مجالات الأسطر (بفواصل \n) مع مواضعها العمودية على الصفحة.
        var lineRanges: [NSRange] = []
        var location = 0
        while location <= source.length {
            let range = source.lineRange(for: NSRange(location: min(location, source.length), length: 0))
            lineRanges.append(range)
            if NSMaxRange(range) >= source.length { break }
            location = NSMaxRange(range)
        }
        var selected: [Int] = []
        for (index, _) in lineRanges.enumerated() {
            let y = writable.minY + CGFloat(index) * lineHeight
            let lineRect = CGRect(x: writable.minX, y: y, width: writable.width, height: lineHeight)
            if lineRect.intersects(rect) { selected.append(index) }
        }
        guard let first = selected.first, let last = selected.last else { return nil }
        let charRange = NSRange(location: lineRanges[first].location,
                                length: NSMaxRange(lineRanges[last]) - lineRanges[first].location)
        let extractedText = source.substring(with: charRange).trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        guard !extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var runs: [TextStyleRun] = []
        for var run in body.styleRuns where run.range.intersection(charRange) != nil {
            if let overlap = run.range.intersection(charRange) {
                run.location = overlap.location - charRange.location
                run.length = overlap.length
                runs.append(run)
            }
        }
        let extracted = BoardText(text: extractedText,
                                  rect: CGRect(x: rect.minX, y: writable.minY + CGFloat(first) * lineHeight,
                                               width: max(rect.width, 120), height: CGFloat(selected.count) * lineHeight),
                                  languageCode: body.languageCode, fontSize: body.fontSize,
                                  isBold: body.isBold, isItalic: body.isItalic,
                                  isUnderlined: body.isUnderlined, isStrikethrough: body.isStrikethrough,
                                  alignment: body.alignment, forceRightToLeft: body.forceRightToLeft,
                                  styleRuns: runs)
        if removing {
            var deleteRange = charRange
            if NSMaxRange(deleteRange) < source.length {
                deleteRange.length += 1 // فاصل السطر التالي
            } else if deleteRange.location > 0 {
                deleteRange.location -= 1
                deleteRange.length += 1
            }
            body.text = source.replacingCharacters(in: deleteRange, with: "")
            body.styleRuns = TextStyleRun.adjusted(body.styleRuns, replacing: deleteRange, withLength: 0)
        }
        return extracted
    }

    // MARK: Rich text runs

    func updateTextStyleRuns(id: UUID, runs: [TextStyleRun], documentID: UUID, pageIndex: Int) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex),
              let ti = documents[di].pages[pageIndex].extras.texts.firstIndex(where: { $0.id == id }) else { return }
        guard documents[di].pages[pageIndex].extras.texts[ti].styleRuns != runs else { return }
        documents[di].pages[pageIndex].extras.texts[ti].styleRuns = runs
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    // MARK: Audio anchors

    func addAudioAnchor(fileName: String, documentID: UUID, pageIndex: Int, point: CGPoint) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "إضافة تسجيل صوتي") { page in
            page.extras.audioAnchors.append(AudioAnchor(fileName: fileName, x: point.x, y: point.y))
        }
    }

    func moveAudioAnchor(id: UUID, to point: CGPoint, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "نقل التسجيل الصوتي") { page in
            if let index = page.extras.audioAnchors.firstIndex(where: { $0.id == id }) {
                page.extras.audioAnchors[index].x = point.x
                page.extras.audioAnchors[index].y = point.y
            }
        }
    }

    func deleteAudioAnchor(id: UUID, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "حذف التسجيل الصوتي") { page in
            page.extras.audioAnchors.removeAll { $0.id == id }
        }
    }


    // MARK: Pages shapes & tables

    func addShape(kind: BoardShapeKind, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "إضافة شكل") { page in
            let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
            let side = min(writable.width, writable.height) * 0.28
            let offset = CGFloat(page.extras.shapes.count % 5) * 14
            let rect = CGRect(x: writable.midX - side / 2 + offset, y: writable.minY + 40 + offset, width: side, height: kind == .line ? 30 : side * 0.8)
            page.extras.shapes.append(BoardShapeObject(kind: kind, rect: rect))
        }
    }

    func updateShape(id: UUID, rect: CGRect, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "تحريك شكل") { page in
            if let i = page.extras.shapes.firstIndex(where: { $0.id == id }) { page.extras.shapes[i].setRect(rect) }
        }
    }

    func deleteShape(id: UUID, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "حذف شكل") { page in
            page.extras.shapes.removeAll { $0.id == id }
        }
    }

    // MARK: مرساة الجدول داخل تدفق نص الصفحة (مثل Pages)

    /// نص الصفحة الأساسي الذي تُرسى فيه الجداول (نفس تعريف محرر الصفحة).
    func pageBodyTextIndex(_ page: BoardPageData) -> Int? {
        if let index = page.extras.texts.firstIndex(where: { $0.id == page.id }) {
            return index
        }
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        return page.extras.texts.firstIndex(where: { $0.rect == writable })
    }

    /// ارتفاع الأسطر المرئية في نص الجسم قبل موضع المرساة: كل فقرة
    /// فارغة سطر، والفقرة الطويلة تُقاس ملفوفة بعرض الهامش. ارتفاع
    /// السطر ثابت (حجم الخط × تباعد الصفحة) كما في TextFlow، فكل
    /// Enter قبل الجدول يدفعه بمقدار سطر واحد بالضبط.
    func tableAnchorPrefixHeight(page: BoardPageData, body: BoardText, offset: Int) -> CGFloat {
        let characters = Array(body.text)
        let clampedOffset = min(max(offset, 0), characters.count)
        guard clampedOffset > 0 else { return 0 }
        let prefix = String(characters[..<clampedOffset])
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        let lineHeight = max(body.fontSize * page.lineSpacing, 1)
        var paragraphs = prefix.components(separatedBy: "\n")
        // سطر أخير فارغ بعد \n أخيرة هو موضع الجدول نفسه لا سطر فوقه.
        if prefix.hasSuffix("\n") { paragraphs.removeLast() }
        var lines = 0
        for paragraph in paragraphs {
            if paragraph.isEmpty {
                lines += 1
                continue
            }
            let attributes = TextFlow.attributes(paragraph, font: body.font,
                                                 spacing: page.lineSpacing,
                                                 color: .black, arabic: body.isArabic)
            let measured = (paragraph as NSString).boundingRect(
                with: CGSize(width: writable.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin], attributes: attributes, context: nil).height
            lines += max(Int(ceil(measured / lineHeight - 0.01)), 1)
        }
        return CGFloat(lines) * lineHeight
    }

    /// بعد تعديل نص الجسم: تُزاح مرساة كل جدول بمقدار التعديل إن وقع
    /// قبلها، ثم يُعاد حساب موضعه من الأسطر قبل المرساة + إزاحته
    /// الثابتة، مقيَّداً داخل الهامش (يتوقف عند حده ولا يخرج عنه).
    func repositionTablesForBodyTextChange(page: inout BoardPageData,
                                                   oldText: String, newText: String) {
        guard oldText != newText, let bodyIndex = pageBodyTextIndex(page) else { return }
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        let oldCharacters = Array(oldText)
        let newCharacters = Array(newText)
        // لاحقة مشتركة أولاً: عند تكرار الأسطر الفارغة يُنسب التعديل
        // لأبكر موضع ممكن، فEnter قبل الجدول يُحسب قبل مرساته فعلاً.
        var suffix = 0
        while suffix < min(oldCharacters.count, newCharacters.count),
              oldCharacters[oldCharacters.count - 1 - suffix]
                == newCharacters[newCharacters.count - 1 - suffix] {
            suffix += 1
        }
        var prefix = 0
        while prefix < min(oldCharacters.count, newCharacters.count) - suffix,
              oldCharacters[prefix] == newCharacters[prefix] {
            prefix += 1
        }
        let editOldEnd = oldCharacters.count - suffix
        let delta = newCharacters.count - oldCharacters.count
        let insertedCount = newCharacters.count - prefix - suffix
        for tableIndex in page.extras.tables.indices {
            var table = page.extras.tables[tableIndex]
            if table.anchorOffset == nil {
                // جدول قديم بلا مرساة: تُشتق من موضعه قبل التعديل حتى
                // لا يقفز، ثم يعمل مع الأسطر من هذا التعديل نفسه.
                var oldBody = page.extras.texts[bodyIndex]
                oldBody.text = oldText
                table.anchorOffset = oldCharacters.count
                table.anchorYOffset = table.y - writable.minY
                    - tableAnchorPrefixHeight(page: page, body: oldBody,
                                              offset: oldCharacters.count)
            }
            var anchor = table.anchorOffset ?? newCharacters.count
            if editOldEnd <= anchor {
                anchor += delta
            } else if prefix < anchor {
                anchor = prefix + insertedCount
            }
            anchor = min(max(anchor, 0), newCharacters.count)
            table.anchorOffset = anchor
            let body = page.extras.texts[bodyIndex]
            let targetY = writable.minY
                + tableAnchorPrefixHeight(page: page, body: body, offset: anchor)
                + (table.anchorYOffset ?? 0)
            table.y = min(max(targetY, writable.minY),
                          max(writable.maxY - table.h, writable.minY))
            page.extras.tables[tableIndex] = table
        }
    }

    /// نقطة مرساة جديدة عند نهاية نص الجسم: بعد نهاية آخر سطر نصي
    /// (حتى يدفع Enter قبل الجدول فعلاً) ومع سطر فارغ بعدها للكتابة
    /// أسفل الجدول دون دفعه. يعيد موضع المرساة أو nil بلا نص جسم.
    func ensureTableAnchorPoint(page: inout BoardPageData) -> Int? {
        guard let bodyIndex = pageBodyTextIndex(page) else { return nil }
        if page.extras.texts[bodyIndex].text.isEmpty {
            page.extras.texts[bodyIndex].text = "\n"
            return 0
        }
        if !page.extras.texts[bodyIndex].text.hasSuffix("\n") {
            page.extras.texts[bodyIndex].text += "\n"
        }
        let anchor = page.extras.texts[bodyIndex].text.count
        page.extras.texts[bodyIndex].text += "\n"
        return anchor
    }

    /// يثبّت مرساة جدول على موضعه الحالي (بعد سحب/تحجيم/حفظ محرر):
    /// السحب باللمس يحدّث الإزاحة الثابتة، والأسطر قبل المرساة تبقى
    /// قادرة على دفعه ورفعه بعدها.
    func refreshTableAnchor(_ table: inout BoardTableObject,
                                    page: inout BoardPageData) {
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        if table.anchorOffset == nil {
            table.anchorOffset = ensureTableAnchorPoint(page: &page) ?? 0
        }
        if let bodyIndex = pageBodyTextIndex(page) {
            let body = page.extras.texts[bodyIndex]
            table.anchorYOffset = table.y - writable.minY
                - tableAnchorPrefixHeight(page: page, body: body,
                                          offset: table.anchorOffset ?? 0)
        } else {
            table.anchorYOffset = table.y - writable.minY
        }
    }

    /// إدراج فوري بنقرة واحدة مثل Pages: جدول ٤×٤ بالشكل الموحد
    /// وآخر حجم نص/تباعد، بلا معرض ولا خيارات ولا مقاسات. تغيير عدد
    /// الصفوف/الأعمدة بعدها بالمقابض على الجدول نفسه.
    func insertTable(documentID: UUID, pageIndex: Int) {
        addTable(rows: 4, columns: 4, style: 3, documentID: documentID, pageIndex: pageIndex)
    }

    func addTable(rows: Int, columns: Int, style: Int, documentID: UUID, pageIndex: Int,
                  cells: [[String]] = [], fontSize: CGFloat? = nil,
                  lineSpacing: CGFloat? = nil, textColorHex: String? = nil) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "إضافة جدول") { page in
            // الجدول بعرض الهوامش بالضبط، ويُدرج في أول فراغ عمودي لا يغطي
            // نصاً أو صورة أو شكلاً أو جدولاً موجوداً (لا يطمس محتوى عمر).
            let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
            let wanted = min(max(CGFloat(rows) * BoardTableFormatPreferences.fontSize * BoardTableFormatPreferences.lineSpacing * 1.6, 70), writable.height)
            var obstacles: [CGRect] = []
            // نص الجسم صندوقه بعرض/ارتفاع الهامش كله، لكن المشغول منه
            // فعلياً أسطره فقط: الجدول يُدرج أسفل النص كما في Pages،
            // لا في أسفل الصفحة لمجرد وجود كلمة في الأعلى.
            for textItem in page.extras.texts
            where textItem.id == page.id
                ? !textItem.text.isEmpty
                : !textItem.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if textItem.id == page.id {
                    let usedHeight = self.tableAnchorPrefixHeight(
                        page: page, body: textItem, offset: textItem.text.count)
                    obstacles.append(CGRect(x: writable.minX, y: writable.minY,
                                            width: writable.width, height: usedHeight))
                } else {
                    obstacles.append(textItem.rect)
                }
            }
            obstacles += page.extras.images.map(\.rect)
            obstacles += page.extras.shapes.map(\.rect)
            obstacles += page.extras.tables.map(\.rect)
            // مرشحات البداية: أعلى الهامش، ثم أسفل كل عنصر موجود.
            var candidates: [CGFloat] = [writable.minY]
            for obstacle in obstacles { candidates.append(obstacle.maxY + 12) }
            candidates = Array(Set(candidates.filter { $0 >= writable.minY && $0 < writable.maxY })).sorted()
            func freeHeight(from y: CGFloat) -> CGFloat {
                var limit = writable.maxY
                for obstacle in obstacles where obstacle.maxY > y && obstacle.minY < limit {
                    if obstacle.minY >= y { limit = min(limit, obstacle.minY - 8) }
                    else { return 0 }
                }
                return max(limit - y, 0)
            }
            var chosenY = writable.minY
            var chosenHeight = wanted
            if let fit = candidates.first(where: { freeHeight(from: $0) >= wanted }) {
                chosenY = fit
            } else if let best = candidates.max(by: { freeHeight(from: $0) < freeHeight(from: $1) }),
                      freeHeight(from: best) >= 50 {
                // لا فراغ يكفي للارتفاع الكامل: أكبر فراغ متاح مع تقليص الارتفاع له.
                chosenY = best
                chosenHeight = min(wanted, freeHeight(from: best))
            } else {
                // الصفحة ممتلئة: أسفل آخر عنصر ضمن الهوامش (الأقل طمساً).
                let lowest = obstacles.map(\.maxY).max() ?? writable.minY
                chosenY = min(max(lowest + 12, writable.minY), max(writable.maxY - wanted, writable.minY))
            }
            let rect = CGRect(x: writable.minX, y: chosenY, width: writable.width, height: chosenHeight)
            var table = BoardTableObject(rect: rect, rows: rows, columns: columns, style: style)
            for r in 0..<min(rows, cells.count) {
                for c in 0..<min(columns, cells[r].count) { table.cells[r][c] = cells[r][c] }
            }
            if let fontSize { table.fontSize = fontSize }
            if let lineSpacing { table.lineSpacing = lineSpacing }
            table.textColorHex = textColorHex
            // مرساة في تدفق النص عند نهاية نص الجسم: Enter قبل الجدول
            // يدفعه لأسفل وحذف الأسطر يرفعه. سطر فارغ بعد المرساة حتى
            // توجد كتابة أسفل الجدول لا تدفعه.
            if self.pageBodyTextIndex(page) == nil {
                let isArabic = UserDefaults.standard.object(forKey: "CivilBoard.KeyboardArabic") as? Bool ?? true
                page.extras.texts.append(BoardText(
                    id: page.id, text: "", rect: writable,
                    languageCode: isArabic ? "ar" : "en-US",
                    fontSize: PageMetrics.fontSize))
            }
            if let anchor = self.ensureTableAnchorPoint(page: &page),
               let bodyIndex = self.pageBodyTextIndex(page) {
                table.anchorOffset = anchor
                table.anchorYOffset = chosenY - writable.minY
                    - self.tableAnchorPrefixHeight(
                        page: page, body: page.extras.texts[bodyIndex],
                        offset: anchor)
            }
            page.extras.tables.append(table)
        }
    }

    /// ملاءمة جدول موجود لعرض الهوامش (نفس الارتفاع والموضع العمودي).
    func fitTableToMargins(id: UUID, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "ملاءمة الجدول للهوامش") { page in
            let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
            if let i = page.extras.tables.firstIndex(where: { $0.id == id }) {
                let t = page.extras.tables[i]
                page.extras.tables[i].setRect(CGRect(x: writable.minX, y: t.y, width: writable.width, height: t.h))
            }
        }
    }

    /// كتابة حية داخل خلية أثناء التحرير المباشر (بدون لقطة تراجع لكل حرف).
    func updateTableCellLive(tableID: UUID, row: Int, col: Int, text: String, documentID: UUID, pageIndex: Int) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex),
              let ti = documents[di].pages[pageIndex].extras.tables.firstIndex(where: { $0.id == tableID }) else { return }
        documents[di].pages[pageIndex].extras.tables[ti].normalizeCells()
        guard documents[di].pages[pageIndex].extras.tables[ti].cells.indices.contains(row),
              documents[di].pages[pageIndex].extras.tables[ti].cells[row].indices.contains(col) else { return }
        documents[di].pages[pageIndex].extras.tables[ti].cells[row][col] = text
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// إنهاء تحرير خلية: لقطة تراجع واحدة لكل جلسة كتابة.
    func finishTableCellEdit(documentID: UUID, pageIndex: Int, beforeExtras: PageExtras) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex) else { return }
        let page = documents[di].pages[pageIndex]
        pushUndoSnapshot(ImageEditSnapshot(documentID: documentID, pageIndex: pageIndex, before: beforeExtras, after: page.extras, beforeDrawingData: page.drawingData, afterDrawingData: page.drawingData, actionName: "تحرير خلية جدول"))
        scheduleSave()
    }

    func updateTable(_ table: BoardTableObject, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "تحرير جدول") { page in
            if let i = page.extras.tables.firstIndex(where: { $0.id == table.id }) {
                var updated = table
                updated.normalizeCells()
                updated.style = 3
                // الجدول لا يخرج عن الهامش أبداً حتى لو كبر صف لصورة خلية:
                // يُزاح لأعلى عند الحاجة ويُقصّ ارتفاعه لحد الهامش،
                // وتصغر صورة الخلية بصرياً لتناسب المساحة الباقية.
                let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
                var rect = updated.rect
                rect.size.width = min(rect.width, writable.width)
                rect.size.height = min(rect.height, writable.height)
                rect.origin.x = min(max(rect.minX, writable.minX), max(writable.maxX - rect.width, writable.minX))
                rect.origin.y = min(max(rect.minY, writable.minY), max(writable.maxY - rect.height, writable.minY))
                updated.setRect(rect)
                // السحب/الحفظ يثبّت المرساة على الموضع الجديد حتى لا
                // يقفز الجدول عند أول تعديل نص بعده.
                self.refreshTableAnchor(&updated, page: &page)
                page.extras.tables[i] = updated
            }
        }
    }

    func deleteTable(id: UUID, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "حذف جدول") { page in
            page.extras.tables.removeAll { $0.id == id }
        }
    }

    // MARK: Templates

    @discardableResult
    func createDocument(name: String, template: PageTemplate) -> UUID {
        createDocument(name: name, pages: [template.makePage()])
    }

    func applyTemplate(_ template: PageTemplate, documentID: UUID, pageIndex: Int) {
        performPageEdit(documentID: documentID, pageIndex: pageIndex, actionName: "تطبيق قالب") { page in
            page.template = template
            page.showsWritingGuides = (template != .blank && template != .grid && template != .dotted)
            let seed = template.seedText
            let hasText = page.extras.texts.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !seed.isEmpty, !hasText {
                let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
                page.extras.texts.removeAll { $0.id == page.id }
                page.extras.texts.append(BoardText(id: page.id, text: seed, rect: writable, languageCode: "ar", fontSize: PageMetrics.fontSize))
            }
        }
    }

    // MARK: Search (نصوص + خط يد متعرَّف عليه + المكتبة كلها)

    static func handwritingStamp(for page: BoardPageData) -> String {
        var checksum: UInt64 = 1469598103934665603
        for byte in page.drawingData.prefix(4096) { checksum = (checksum ^ UInt64(byte)) &* 1099511628211 }
        for byte in page.drawingData.suffix(4096) { checksum = (checksum ^ UInt64(byte)) &* 1099511628211 }
        return "\(page.drawingData.count)-\(checksum)"
    }

    func setRecognizedHandwriting(documentID: UUID, pageIndex: Int, text: String, stamp: String) {
        guard let di = documentIndex(documentID), documents[di].pages.indices.contains(pageIndex) else { return }
        documents[di].pages[pageIndex].recognizedHandwritingText = text
        documents[di].pages[pageIndex].recognizedHandwritingStamp = stamp
        scheduleSave()
    }

    func searchLibrary(query: String) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for document in documents {
            if document.name.localizedCaseInsensitiveContains(needle) {
                hits.append(SearchHit(documentID: document.id, documentName: document.name, pageIndex: 0, kind: "اسم ملف", snippet: document.name))
            }
            for (pageIndex, page) in document.pages.enumerated() {
                for text in page.extras.texts where text.text.localizedCaseInsensitiveContains(needle) {
                    hits.append(SearchHit(documentID: document.id, documentName: document.name, pageIndex: pageIndex, kind: "نص", snippet: Self.snippet(in: text.text, around: needle)))
                }
                if let recognized = page.recognizedHandwritingText, recognized.localizedCaseInsensitiveContains(needle) {
                    hits.append(SearchHit(documentID: document.id, documentName: document.name, pageIndex: pageIndex, kind: "خط يد", snippet: Self.snippet(in: recognized, around: needle)))
                }
            }
        }
        return hits
    }

    private static func snippet(in text: String, around needle: String) -> String {
        let source = text as NSString
        let range = source.range(of: needle, options: .caseInsensitive)
        guard range.location != NSNotFound else { return String(text.prefix(80)) }
        let start = max(range.location - 30, 0)
        let end = min(NSMaxRange(range) + 30, source.length)
        return source.substring(with: NSRange(location: start, length: end - start))
            .replacingOccurrences(of: "\n", with: " ")
    }
}
