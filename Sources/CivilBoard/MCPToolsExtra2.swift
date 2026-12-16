import Foundation
import UIKit

/// بقية أدوات البرنامج كاملاً لـ Muse: جداول، عناصر، صوت، تقسيم، يوتيوب،
/// مستندات وصفحات، تصدير صورة، إعدادات. الاتجاهات فيزيائية دائماً:
/// اليسار = يسار الشاشة فعلياً (x=0) رغم واجهة RTL.
extension Notification.Name {
    static let civilBoardSplitControl = Notification.Name("CivilBoard.SplitControl")
    static let civilBoardYouTubeControl = Notification.Name("CivilBoard.YouTubeControl")
}

@MainActor
private enum MCPScreenRecorderHolder {
    static let recorder = ScreenRecorder()
}

extension MCPTools {

    static func extraTool2(name: String, args: [String: Any], session: EditorSession) throws -> String? {
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        let d = UserDefaults.standard

        func tableIndex() throws -> Int {
            let i = intArg(args, "index") ?? intArg(args, "table") ?? 0
            guard page.extras.tables.indices.contains(i) else { throw MCPToolError(message: "لا جدول برقم \(i).") }
            return i
        }
        func editTable(_ mutate: @escaping (inout BoardTableObject) -> Void) throws -> String {
            let i = try tableIndex()
            let id = page.extras.tables[i].id
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "جدول Muse") { p in
                guard let j = p.extras.tables.firstIndex(where: { $0.id == id }) else { return }
                mutate(&p.extras.tables[j])
                p.extras.tables[j].normalizeCells()
            }
            session.save()
            return "حُدّث الجدول \(i) (قابل للتراجع)."
        }

        switch name {
        // MARK: Tables
        case "get_table":
            let i = try tableIndex()
            let t = page.extras.tables[i]
            let rows = t.cells.map { $0.joined(separator: " | ") }.joined(separator: "\n")
            return "جدول \(i): \(t.rowCount)×\(t.columnCount) نمط \(t.style) خط \(BoardSafe.int(t.fontSize)) تباعد \(t.lineSpacing) عند (\(BoardSafe.int(t.x)),\(BoardSafe.int(t.y))) حجم \(BoardSafe.int(t.w))×\(BoardSafe.int(t.h))\n\(rows)"
        case "set_table_cell":
            let row = intArg(args, "row") ?? -1
            let col = intArg(args, "col") ?? intArg(args, "column") ?? -1
            let text = stringArg(args, "text") ?? ""
            // كراش مؤكد بالتحليل: row=-1 (غياب الوسيط) كان يصل إلى
            // t.cells[-1] قبل فحص row >= 0 فينهار فوراً، وrow/col
            // ضخمة كانت تضيف ملايين الصفوف/الخلايا في الحلقات.
            guard (0..<BoardTableObject.maxRows).contains(row),
                  (0..<BoardTableObject.maxColumns).contains(col) else {
                throw MCPToolError(message: "row وcol يجب أن يكونا بين 0 و\(BoardTableObject.maxRows - 1).")
            }
            return try editTable { t in
                while t.cells.count <= row {
                    t.cells.append(Array(repeating: "", count: t.columnCount))
                }
                while t.cells[row].count <= col { t.cells[row].append("") }
                t.cells[row][col] = text
            }
        case "add_table_row":
            return try editTable { t in
                let at = min(max(intArg(args, "row") ?? t.cells.count, 0), t.cells.count)
                t.cells.insert(Array(repeating: "", count: t.columnCount), at: at)
            }
        case "remove_table_row":
            return try editTable { t in
                let row = intArg(args, "row") ?? (t.cells.count - 1)
                if t.cells.count > 1, t.cells.indices.contains(row) { t.cells.remove(at: row) }
            }
        case "add_table_column":
            return try editTable { t in
                let at = min(max(intArg(args, "col") ?? t.columnCount, 0), t.columnCount)
                for r in t.cells.indices { t.cells[r].insert("", at: min(at, t.cells[r].count)) }
            }
        case "remove_table_column":
            return try editTable { t in
                let col = intArg(args, "col") ?? (t.columnCount - 1)
                if t.columnCount > 1 {
                    for r in t.cells.indices where t.cells[r].indices.contains(col) { t.cells[r].remove(at: col) }
                }
            }
        case "set_table_style":
            return try editTable { t in
                if let s = intArg(args, "style") { t.style = min(max(s, 0), 3) }
                if let f = doubleArg(args, "fontSize") { t.fontSize = CGFloat(min(max(f, 6), 48)) }
                if let s = doubleArg(args, "lineSpacing") { t.lineSpacing = CGFloat(min(max(s, 0.8), 3)) }
                if let c = stringArg(args, "textColorHex") ?? stringArg(args, "colorHex") { t.textColorHex = c }
            }
        case "fit_table_margins":
            let i = try tableIndex()
            session.fitTableToMargins(id: page.extras.tables[i].id, documentID: doc.id, pageIndex: index)
            session.save()
            return "الجدول \(i) الآن بعرض الهوامش بالضبط."
        case "move_table", "resize_table":
            return try editTable { t in
                var r = t.rect
                if let x = doubleArg(args, "x") { r.origin.x = CGFloat(x) * page.pageSize.width }
                if let y = doubleArg(args, "y") { r.origin.y = CGFloat(y) * page.pageSize.height }
                if let w = doubleArg(args, "w") ?? doubleArg(args, "width") { r.size.width = CGFloat(w) * page.pageSize.width }
                if let h = doubleArg(args, "h") ?? doubleArg(args, "height") { r.size.height = CGFloat(h) * page.pageSize.height }
                t.setRect(r)
            }

        // MARK: Shapes / images / texts move-resize-recolor
        case "move_shape", "resize_shape", "recolor_shape":
            let i = intArg(args, "index") ?? 0
            guard page.extras.shapes.indices.contains(i) else { throw MCPToolError(message: "لا شكل برقم \(i).") }
            let id = page.extras.shapes[i].id
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "شكل Muse") { p in
                guard let j = p.extras.shapes.firstIndex(where: { $0.id == id }) else { return }
                var r = p.extras.shapes[j].rect
                if let x = doubleArg(args, "x") { r.origin.x = CGFloat(x) * page.pageSize.width }
                if let y = doubleArg(args, "y") { r.origin.y = CGFloat(y) * page.pageSize.height }
                if let w = doubleArg(args, "w") ?? doubleArg(args, "width") { r.size.width = CGFloat(w) * page.pageSize.width }
                if let h = doubleArg(args, "h") ?? doubleArg(args, "height") { r.size.height = CGFloat(h) * page.pageSize.height }
                p.extras.shapes[j].setRect(r)
                if let c = stringArg(args, "strokeHex") ?? stringArg(args, "colorHex") { p.extras.shapes[j].strokeHex = c }
                if let c = stringArg(args, "fillHex") { p.extras.shapes[j].fillHex = c }
            }
            session.save()
            return "حُدّث الشكل \(i) (قابل للتراجع)."
        case "move_image", "resize_image":
            let i = intArg(args, "index") ?? 0
            guard page.extras.images.indices.contains(i) else { throw MCPToolError(message: "لا صورة برقم \(i).") }
            var r = page.extras.images[i].rect
            if let x = doubleArg(args, "x") { r.origin.x = CGFloat(x) * page.pageSize.width }
            if let y = doubleArg(args, "y") { r.origin.y = CGFloat(y) * page.pageSize.height }
            if let w = doubleArg(args, "w") ?? doubleArg(args, "width") { r.size.width = CGFloat(w) * page.pageSize.width }
            if let h = doubleArg(args, "h") ?? doubleArg(args, "height") { r.size.height = CGFloat(h) * page.pageSize.height }
            session.updateImage(page.extras.images[i].id, rect: r, documentID: doc.id, pageIndex: index)
            if let rot = doubleArg(args, "rotation") {
                session.updateImageRotation(page.extras.images[i].id, rotation: rot, documentID: doc.id, pageIndex: index)
            }
            session.save()
            return "حُدّثت الصورة \(i) (قابل للتراجع)."
        case "move_text":
            let i = intArg(args, "index") ?? 0
            guard page.extras.texts.indices.contains(i) else { throw MCPToolError(message: "لا نص برقم \(i).") }
            let id = page.extras.texts[i].id
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "نقل نص Muse") { p in
                guard let j = p.extras.texts.firstIndex(where: { $0.id == id }) else { return }
                var r = p.extras.texts[j].rect
                if let x = doubleArg(args, "x") { r.origin.x = CGFloat(x) * page.pageSize.width }
                if let y = doubleArg(args, "y") { r.origin.y = CGFloat(y) * page.pageSize.height }
                if let w = doubleArg(args, "w") ?? doubleArg(args, "width") { r.size.width = CGFloat(w) * page.pageSize.width }
                p.extras.texts[j].setRect(r)
            }
            session.save()
            return "نُقل النص \(i)."

        // MARK: Audio record / anchors
        case "record_audio":
            let action = (stringArg(args, "action") ?? "start").lowercased()
            let rec = AudioAnchorRecorder.shared
            if action == "stop" {
                guard rec.isRecording else { return "لا تسجيل جارٍ." }
                let px = CGFloat(doubleArg(args, "x") ?? 0.5) * page.pageSize.width
                let py = CGFloat(doubleArg(args, "y") ?? 0.5) * page.pageSize.height
                rec.toggleRecording { fileName in
                    session.addAudioAnchor(fileName: fileName, documentID: doc.id, pageIndex: index,
                                           point: CGPoint(x: px, y: py))
                    session.save()
                }
                return "أُوقف التسجيل ووُضعت مرساته على السطر في صفحة \(index + 1)؛ انقرها للتشغيل."
            }
            if rec.isRecording { return "التسجيل جارٍ أصلاً؛ أوقفه بـ action=stop." }
            rec.toggleRecording { _ in }
            return "بدأ التسجيل الصوتي؛ أوقفه بـ record_audio action=stop مع x,y لموضع المرساة."
        case "stop_audio":
            let rec = AudioAnchorRecorder.shared
            if rec.playingFileName != nil {
                rec.togglePlayback(fileName: rec.playingFileName ?? "")
                return "أُوقف التشغيل."
            }
            return "لا صوت يعمل."
        case "move_audio_anchor":
            let i = intArg(args, "index") ?? 0
            guard page.extras.audioAnchors.indices.contains(i) else { throw MCPToolError(message: "لا مرساة برقم \(i).") }
            let point = CGPoint(x: CGFloat(doubleArg(args, "x") ?? 0.5) * page.pageSize.width,
                                y: CGFloat(doubleArg(args, "y") ?? 0.5) * page.pageSize.height)
            session.moveAudioAnchor(id: page.extras.audioAnchors[i].id, to: point, documentID: doc.id, pageIndex: index)
            session.save()
            return "نُقلت المرساة \(i)."
        case "delete_audio_anchor":
            let i = intArg(args, "index") ?? 0
            guard page.extras.audioAnchors.indices.contains(i) else { throw MCPToolError(message: "لا مرساة برقم \(i).") }
            AudioAnchorRecorder.shared.deleteFile(page.extras.audioAnchors[i].fileName)
            session.deleteAudioAnchor(id: page.extras.audioAnchors[i].id, documentID: doc.id, pageIndex: index)
            session.save()
            return "حُذفت المرساة \(i) وملفها."

        // MARK: Screen video recording
        case "record_screen":
            let action = (stringArg(args, "action") ?? "start").lowercased()
            let rec = MCPScreenRecorderHolder.recorder
            if action == "stop" {
                rec.stopRecording()
                return "أُوقف تسجيل الشاشة ويُحفظ في مكتبة التسجيلات."
            }
            rec.startRecording()
            return "بدأ تسجيل الشاشة فيديو وصوتاً؛ أوقفه بـ action=stop."
        case "list_recordings":
            let rec = MCPScreenRecorderHolder.recorder
            rec.reload()
            if rec.recordings.isEmpty { return "لا تسجيلات شاشة." }
            return rec.recordings.enumerated().map { "rec[\($0.offset)]: \($0.element.url.lastPathComponent)" }.joined(separator: "\n")

        // MARK: Templates / export image
        case "list_templates":
            return PageTemplate.allCases.map { "\($0.rawValue) — \($0.displayName)" }.joined(separator: "\n")
        case "export_image":
            guard let image = session.renderPageImage(documentID: doc.id, pageIndex: index, scale: 3),
                  let data = image.pngData() else {
                throw MCPToolError(message: "تعذّر رسم الصفحة.")
            }
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("CivilBoard/Exports", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("page-\(index + 1)-\(Int(Date().timeIntervalSince1970)).png")
            try data.write(to: url)
            return "صُدّرت صورة الصفحة \(index + 1) بدقة عالية: \(url.lastPathComponent) في ملفات التطبيق."

        // MARK: Split screen (قوانين فوق / أسئلة تحت)
        case "set_split":
            var info: [String: Any] = ["enabled": boolArg(args, "enabled") ?? true]
            if let ratio = doubleArg(args, "ratio") { info["ratio"] = min(max(ratio, 0.1), 0.9) }
            if let same = boolArg(args, "sameDocument") { info["sameDocument"] = same }
            if let secondID = stringArg(args, "document_id"), let uuid = UUID(uuidString: secondID) {
                session.secondaryDocumentID = uuid
                info["sameDocument"] = false
            }
            if let secondPage = intArg(args, "second_page") {
                session.secondaryPageIndex = max(secondPage - 1, 0)
            }
            if let topPage = intArg(args, "top_page") {
                session.activePageIndex = max(topPage - 1, 0)
            }
            NotificationCenter.default.post(name: .civilBoardSplitControl, object: nil, userInfo: info)
            return (info["enabled"] as? Bool ?? true)
                ? "فعّلت تقسيم الشاشة: الأعلى صفحة \(session.activePageIndex + 1)، الأسفل صفحة \(session.secondaryPageIndex + 1)."
                : "ألغيت تقسيم الشاشة."
        case "layout_laws_questions":
            // القوانين فوق والأسئلة تحت: نفس الملف، صفحة القوانين أعلى وصفحة الأسئلة أسفل.
            let laws = max((intArg(args, "laws_page") ?? (index + 1)) - 1, 0)
            let questions = max((intArg(args, "questions_page") ?? (laws + 2)) - 1, 0)
            session.activePageIndex = laws
            session.secondaryDocumentID = doc.id
            session.secondaryPageIndex = questions
            let info: [String: Any] = ["enabled": true, "sameDocument": true,
                                       "ratio": doubleArg(args, "ratio") ?? 0.5]
            NotificationCenter.default.post(name: .civilBoardSplitControl, object: nil, userInfo: info)
            return "رتّبت الصفحة: القوانين (صفحة \(laws + 1)) في الأعلى والأسئلة (صفحة \(questions + 1)) في الأسفل."

        // MARK: YouTube window
        case "youtube_control":
            let action = (stringArg(args, "action") ?? "").lowercased()
            switch action {
            case "open", "search", "browse", "minimize", "restore", "close", "pause":
                var info: [String: Any] = ["action": action]
                if let q = stringArg(args, "query") { info["query"] = q }
                if action == "close" { d.set(false, forKey: "CivilBoard.YT.Open") }
                else { d.set(true, forKey: "CivilBoard.YT.Open") }
                NotificationCenter.default.post(name: .civilBoardYouTubeControl, object: nil, userInfo: info)
                return "نفّذت يوتيوب: \(action)."
            default:
                throw MCPToolError(message: "action: open/search/browse/minimize/restore/close/pause")
            }

        // MARK: Documents / pages
        case "delete_document":
            let targetID: UUID
            if let raw = stringArg(args, "document_id"), let uuid = UUID(uuidString: raw) {
                targetID = uuid
            } else { targetID = doc.id }
            guard session.documents.count > 1 else { throw MCPToolError(message: "لا يمكن حذف الملف الوحيد.") }
            session.deleteDocument(id: targetID)
            session.save()
            return "حُذف الملف."
        case "duplicate_document":
            let copy = session.createDocument(name: (stringArg(args, "name") ?? (doc.name + " — نسخة")), pages: doc.pages)
            session.openDocument(copy)
            session.save()
            return "نُسخ الملف وفُتحت النسخة."
        case "open_document":
            guard let raw = stringArg(args, "document_id"), let uuid = UUID(uuidString: raw),
                  session.document(uuid) != nil else {
                throw MCPToolError(message: "document_id غير صالح؛ انظر list_documents.")
            }
            // عبر معالج ContentView حتى تنتقل الشاشة من المكتبة للمحرر فعلاً.
            if let handler = MCPBridge.shared.openDocumentHandler { handler(uuid) }
            else { session.openDocument(uuid) }
            if let p = intArg(args, "page") { session.activePageIndex = max(p - 1, 0) }
            let opened = session.document(uuid)
            return "فُتح الملف «\(opened?.name ?? "")» (\(opened?.pages.count ?? 0) صفحة). الربط باقٍ شغالاً."
        case "close_document", "go_library":
            session.save()
            if let handler = MCPBridge.shared.closeDocumentHandler { handler() }
            return "أُغلق الملف ورجعت للمكتبة. الربط باقٍ شغالاً، وأقدر أفتح أي ملف آخر."
        case "youtube_search":
            let query = stringArg(args, "query") ?? ""
            guard !query.isEmpty else { throw MCPToolError(message: "query مطلوب للبحث في يوتيوب.") }
            d.set(true, forKey: "CivilBoard.YT.Open")
            NotificationCenter.default.post(name: .civilBoardYouTubeControl, object: nil,
                                            userInfo: ["action": "search", "query": query])
            return "بحثت في يوتيوب عن «\(query)» داخل نافذة يوتيوب فوق صفحتك."
        case "duplicate_page":
            let target = min(max((intArg(args, "page") ?? (index + 1)) - 1, 0), doc.pages.count - 1)
            let newIndex = session.addPage(to: doc.id, after: target, page: doc.pages[target])
            session.activePageIndex = newIndex
            session.save()
            return "نُسخت الصفحة \(target + 1) إلى صفحة \(newIndex + 1)."
        case "reorder_page":
            let from = min(max((intArg(args, "from") ?? (index + 1)) - 1, 0), doc.pages.count - 1)
            let to = min(max((intArg(args, "to") ?? (index + 1)) - 1, 0), doc.pages.count - 1)
            guard let di = session.documents.firstIndex(where: { $0.id == doc.id }) else {
                throw MCPToolError(message: "الملف غير موجود.")
            }
            let moved = session.documents[di].pages.remove(at: from)
            session.documents[di].pages.insert(moved, at: to)
            session.documents[di].renumberPages()
            session.activePageIndex = to
            session.save()
            return "نُقلت الصفحة من \(from + 1) إلى \(to + 1)."

        // MARK: Settings (قلم/هايلايتر/كيبورد/مظهر)
        case "set_pen":
            if let c = stringArg(args, "colorHex") { d.set(c, forKey: "CivilBoard.PenColorHex") }
            if let w = doubleArg(args, "width") { d.set(w, forKey: "CivilBoard.PenWidth") }
            if let f = boolArg(args, "fingerDrawing") { d.set(f, forKey: "CivilBoard.FingerDrawing") }
            return "حُفظت إعدادات القلم."
        case "set_highlighter":
            if let c = stringArg(args, "colorHex") { d.set(c, forKey: "CivilBoard.HighlighterColorHex") }
            if let w = doubleArg(args, "width") { d.set(w, forKey: "CivilBoard.HighlighterWidth") }
            if let e = boolArg(args, "eraseWithEraser") { d.set(e, forKey: "CivilBoard.EraseHighlighterWithEraser") }
            return "حُفظت إعدادات الهايلايتر."
        case "set_keyboard":
            if let arabic = boolArg(args, "arabic") { d.set(arabic, forKey: "CivilBoard.KeyboardArabic") }
            if let lang = stringArg(args, "language") { d.set(lang.lowercased().hasPrefix("ar"), forKey: "CivilBoard.KeyboardArabic") }
            return "الكيبورد الآن \(d.bool(forKey: "CivilBoard.KeyboardArabic") ? "عربي" : "إنجليزي")."
        case "set_theme":
            let theme = (stringArg(args, "theme") ?? "light").lowercased()
            d.set(theme, forKey: "CivilBoard.Theme")
            return "المظهر: \(theme) (التطبيق يفرض الفاتح حالياً؛ حُفظ الاختيار)."
        case "list_tools":
            return "كل أدوات البرنامج متاحة عبر tools/list."
        default:
            return nil
        }
    }

    /// أسماء أدوات الجزء الثاني لتعريفها في tools/list.
    static let extraToolNames2: [String] = [
        "get_table", "set_table_cell", "add_table_row", "remove_table_row",
        "add_table_column", "remove_table_column", "set_table_style", "fit_table_margins",
        "move_table", "resize_table", "move_shape", "resize_shape", "recolor_shape",
        "move_image", "resize_image", "move_text",
        "record_audio", "stop_audio", "move_audio_anchor", "delete_audio_anchor",
        "record_screen", "list_recordings", "list_templates", "export_image",
        "set_split", "layout_laws_questions", "youtube_control",
        "delete_document", "duplicate_document", "open_document", "close_document", "go_library", "youtube_search",
        "duplicate_page", "reorder_page",
        "set_pen", "set_highlighter", "set_keyboard", "set_theme"
    ]
}
