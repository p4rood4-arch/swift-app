import Foundation
import UIKit
import AVFoundation

/// بقية ميزات البرنامج التي لم تكن مكشوفة لـ Muse: خلفية الورق واتجاهه،
/// ترتيب شريط الأدوات، الممحاة وإعدادات الكتابة، تشغيل/حذف التسجيلات،
/// المشاركة/التصدير، المجلدات والمهملات، إدراج صورة من رابط.
extension Notification.Name {
    static let civilBoardSettingsControl = Notification.Name("CivilBoard.SettingsControl")
}

@MainActor
private enum MCPRecordingPlayerHolder {
    static var player: AVPlayer?
}

extension MCPTools {

    static let extraToolNames3: [String] = [
        "set_page_background", "set_orientation", "set_page_guides",
        "set_toolbar_order", "set_eraser", "set_writing_settings",
        "play_recording", "delete_recording",
        "share_document", "share_page_image",
        "list_library", "create_folder", "move_to_folder",
        "trash_item", "restore_item", "empty_trash",
        "insert_image"
    ]

    static func extraTool3(name: String, args: [String: Any],
                           session: EditorSession) async throws -> String? {
        guard extraToolNames3.contains(name) else { return nil }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        let d = UserDefaults.standard

        switch name {
        // MARK: Paper background / orientation / guides
        case "set_page_background":
            let style = (stringArg(args, "style") ?? stringArg(args, "background") ?? "plain").lowercased()
            let allPages = boolArg(args, "all_pages") ?? false
            let force = boolArg(args, "force") ?? false
            guard ["plain", "lined", "grid", "dotted", "color"].contains(style) else {
                throw MCPToolError(message: "style: plain/lined/grid/dotted/color")
            }
            if page.background.kind != .plain, !force {
                throw MCPToolError(message: "الصفحة خلفيتها مستوردة (PDF/صورة)؛ أعد المحاولة بـ force=true لاستبدالها.")
            }
            let indices = allPages ? Array(doc.pages.indices) : [index]
            for pi in indices {
                let target = doc.pages[pi]
                if target.background.kind != .plain, !force { continue }
                session.performPageEdit(documentID: doc.id, pageIndex: pi,
                                        actionName: "خلفية ورق Muse") { p in
                    switch style {
                    case "plain":
                        p.background = .plain
                        p.showsWritingGuides = false
                        p.template = .blank
                    case "lined":
                        p.background = .plain
                        p.showsWritingGuides = true
                        p.template = .lined
                    default:
                        if let image = paperBackgroundImage(style: style, pageSize: p.pageSize,
                                                            colorHex: stringArg(args, "colorHex")),
                           let data = image.pngData() {
                            p.background = .importedImage(data: data, sourceName: "paper-\(style)")
                        }
                        p.showsWritingGuides = false
                        p.template = style == "grid" ? .grid : (style == "dotted" ? .dotted : .blank)
                    }
                }
            }
            session.save()
            return "صارت خلفية \(allPages ? "كل الصفحات" : "صفحة \(index + 1)"): \(style)."

        case "set_orientation":
            let wanted = (stringArg(args, "orientation") ?? "toggle").lowercased()
            let size = page.pageSize
            let isLandscape = size.width > size.height
            let makeLandscape: Bool
            switch wanted {
            case "landscape", "horizontal": makeLandscape = true
            case "portrait", "vertical": makeLandscape = false
            case "toggle": makeLandscape = !isLandscape
            default:
                throw MCPToolError(message: "orientation: portrait/landscape/toggle")
            }
            if makeLandscape == isLandscape {
                return "الاتجاه أصلاً \(makeLandscape ? "أفقي" : "عمودي")."
            }
            let swapped = BoardPageSize(width: size.height, height: size.width)
            session.setPageSize(swapped, documentID: doc.id)
            session.save()
            return "صار اتجاه الورق \(makeLandscape ? "أفقياً" : "عمودياً") \(Int(swapped.width))×\(Int(swapped.height)) (الصفحات ذات الخلفية المستوردة تبقى كما هي)."

        case "set_page_guides":
            session.performPageEdit(documentID: doc.id, pageIndex: index,
                                    actionName: "أدلة صفحة Muse") { p in
                if let v = boolArg(args, "writingGuides") ?? boolArg(args, "showsWritingGuides") {
                    p.showsWritingGuides = v
                }
                if let v = boolArg(args, "edge") { p.guides.showEdgeGuides = v }
                if let v = boolArg(args, "center") { p.guides.showCenterGuides = v }
                if let v = boolArg(args, "spacing") { p.guides.showSpacingGuides = v }
                if let v = doubleArg(args, "lineSpacing") {
                    p.lineSpacing = CGFloat(min(max(v, 0.8), 3))
                }
            }
            session.save()
            return "حُدّثت أدلة الصفحة وتباعد الأسطر."

        // MARK: Toolbar / eraser / writing settings (تُطبَّق حياً في المحرر)
        case "set_toolbar_order":
            let valid = ["pages", "split", "record", "audioRecord", "camera", "shapes",
                         "tables", "select", "pen", "highlighter", "pointer", "search",
                         "muse", "settings", "prev", "next"]
            var order: [String] = []
            if let raw = args["order"] as? [Any] {
                order = raw.compactMap { $0 as? String }
            } else if let raw = stringArg(args, "order") {
                order = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            order = order.filter { valid.contains($0) }
            guard !order.isEmpty else {
                throw MCPToolError(message: "order: قائمة من \(valid.joined(separator: ","))")
            }
            for item in valid where !order.contains(item) && item != "prev" && item != "next" {
                order.append(item)
            }
            d.set(order.joined(separator: ","), forKey: "CivilBoard.ToolbarOrder")
            return "صار ترتيب شريط الأدوات: \(order.joined(separator: ","))"

        case "set_eraser":
            var info: [String: Any] = [:]
            if let w = doubleArg(args, "width") {
                let clamped = min(max(w, 8), 80)
                d.set(clamped, forKey: "CivilBoard.HighlighterWidth")
                info["highlighterWidth"] = clamped
            }
            if let e = boolArg(args, "eraseHighlighter") ?? boolArg(args, "eraseWithEraser") {
                d.set(e, forKey: "CivilBoard.EraseHighlighterWithEraser")
                info["eraseHighlighterWithEraser"] = e
            }
            NotificationCenter.default.post(name: .civilBoardSettingsControl,
                                            object: nil, userInfo: info)
            return "حُفظت إعدادات الممحاة وطُبّقت حياً (حجمها يتبع عرض الهايلايتر)."

        case "set_writing_settings":
            var info: [String: Any] = [:]
            if let v = boolArg(args, "fingerDrawing") {
                d.set(v, forKey: "CivilBoard.FingerDrawing"); info["fingerDrawing"] = v
            }
            if let v = boolArg(args, "shapeRecognition") {
                d.set(v, forKey: "CivilBoard.ShapeRecognition"); info["shapeRecognition"] = v
            }
            if let v = boolArg(args, "handwriting") {
                d.set(v, forKey: "CivilBoard.HandwritingEnabled"); info["handwriting"] = v
            }
            if let v = stringArg(args, "recognitionLanguage") {
                d.set(v, forKey: "CivilBoard.RecognitionLanguage"); info["recognitionLanguage"] = v
            }
            if let v = stringArg(args, "penColorHex") ?? stringArg(args, "colorHex") {
                d.set(v, forKey: "CivilBoard.PenColorHex"); info["penColorHex"] = v
            }
            if let v = stringArg(args, "highlighterColorHex") {
                d.set(v, forKey: "CivilBoard.HighlighterColorHex"); info["highlighterColorHex"] = v
            }
            if let v = doubleArg(args, "highlighterWidth") {
                let clamped = min(max(v, 8), 60)
                d.set(clamped, forKey: "CivilBoard.HighlighterWidth")
                info["highlighterWidth"] = clamped
            }
            if let v = boolArg(args, "keyboardArabic") {
                d.set(v, forKey: "CivilBoard.KeyboardArabic")
            }
            NotificationCenter.default.post(name: .civilBoardSettingsControl,
                                            object: nil, userInfo: info)
            return "حُفظت إعدادات الكتابة والقلم والهايلايتر والكيبورد وطُبّقت حياً."

        // MARK: Recordings play/delete
        case "play_recording":
            let recorder = ScreenRecorder()
            recorder.reload()
            let i = intArg(args, "index") ?? 0
            guard recorder.recordings.indices.contains(i) else {
                throw MCPToolError(message: "لا تسجيل برقم \(i). استخدم list_recordings.")
            }
            let url = recorder.recordings[i].url
            if (stringArg(args, "action") ?? "play").lowercased() == "stop" {
                MCPRecordingPlayerHolder.player?.pause()
                return "أُوقف تشغيل التسجيل."
            }
            let player = AVPlayer(url: url)
            MCPRecordingPlayerHolder.player = player
            player.play()
            return "يُشغَّل التسجيل \(i): \(url.lastPathComponent) (صوتاً؛ أوقفه بـ action=stop)."

        case "delete_recording":
            let recorder = ScreenRecorder()
            recorder.reload()
            let i = intArg(args, "index") ?? -1
            guard recorder.recordings.indices.contains(i) else {
                throw MCPToolError(message: "لا تسجيل برقم \(i). استخدم list_recordings.")
            }
            let name = recorder.recordings[i].url.lastPathComponent
            recorder.deleteRecording(recorder.recordings[i])
            return "حُذف التسجيل \(i): \(name)."

        // MARK: Share / export
        case "share_document":
            let url = try session.exportPDF(documentID: doc.id)
            FileExporter.export(url)
            return "فُتحت نافذة مشاركة/تصدير PDF لملف «\(doc.name)» أمام عمر ليختار الوجهة."

        case "share_page_image":
            guard let image = session.renderPageImage(documentID: doc.id, pageIndex: index, scale: 3),
                  let data = image.pngData() else {
                throw MCPToolError(message: "تعذّر رسم الصفحة.")
            }
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("CivilBoard/Exports", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("page-\(index + 1)-share.png")
            try data.write(to: url)
            FileExporter.export(url)
            return "فُتحت نافذة مشاركة صورة الصفحة \(index + 1) أمام عمر."

        // MARK: Library folders / trash
        case "list_library":
            guard let library = MCPBridge.shared.library else {
                throw MCPToolError(message: "المكتبة غير مسجّلة بعد؛ افتح التطبيق في الواجهة.")
            }
            library.syncDocuments(session.documents)
            if library.items.isEmpty { return "المكتبة فارغة." }
            let lines = library.items.map { item -> String in
                let parent = item.parentID.flatMap { library.item($0)?.name } ?? "الجذر"
                let state = item.isDeleted ? " [مهملات]" : ""
                return "\(item.isFolder ? "مجلد" : "ملف") id=\(item.id.uuidString) «\(item.name)» داخل: \(parent)\(state)"
            }
            return lines.joined(separator: "\n")

        case "create_folder":
            guard let library = MCPBridge.shared.library else {
                throw MCPToolError(message: "المكتبة غير مسجّلة بعد؛ افتح التطبيق في الواجهة.")
            }
            let name = stringArg(args, "name") ?? library.nextFolderName(in: nil)
            var parentID: UUID?
            if let raw = stringArg(args, "parent_id") ?? stringArg(args, "folder_id") {
                parentID = UUID(uuidString: raw)
            }
            let folder = library.createFolder(name: name, in: parentID)
            library.save()
            return "أُنشئ مجلد «\(folder.name)» id=\(folder.id.uuidString)."

        case "move_to_folder":
            guard let library = MCPBridge.shared.library else {
                throw MCPToolError(message: "المكتبة غير مسجّلة بعد؛ افتح التطبيق في الواجهة.")
            }
            library.syncDocuments(session.documents)
            let item: LibraryItem?
            if let raw = stringArg(args, "item_id"), let uuid = UUID(uuidString: raw) {
                item = library.item(uuid)
            } else {
                item = library.item(forDocumentID: doc.id)
            }
            guard let item else {
                throw MCPToolError(message: "العنصر غير موجود؛ انظر list_library.")
            }
            var folderID: UUID?
            if let raw = stringArg(args, "folder_id"), !raw.isEmpty {
                folderID = UUID(uuidString: raw)
            }
            do {
                try library.move(item.id, to: folderID)
            } catch {
                throw MCPToolError(message: "تعذّر النقل: \(error.localizedDescription)")
            }
            library.save()
            let dest = folderID.flatMap { library.item($0)?.name } ?? "الجذر"
            return "نُقل «\(item.name)» إلى \(dest)."

        case "trash_item":
            guard let library = MCPBridge.shared.library else {
                throw MCPToolError(message: "المكتبة غير مسجّلة بعد؛ افتح التطبيق في الواجهة.")
            }
            library.syncDocuments(session.documents)
            let item: LibraryItem?
            if let raw = stringArg(args, "item_id"), let uuid = UUID(uuidString: raw) {
                item = library.item(uuid)
            } else {
                item = library.item(forDocumentID: doc.id)
            }
            guard let item else { throw MCPToolError(message: "العنصر غير موجود؛ انظر list_library.") }
            _ = library.moveToTrash(item.id)
            library.save()
            return "نُقل «\(item.name)» إلى المهملات (قابل للاستعادة بـ restore_item)."

        case "restore_item":
            guard let library = MCPBridge.shared.library else {
                throw MCPToolError(message: "المكتبة غير مسجّلة بعد؛ افتح التطبيق في الواجهة.")
            }
            guard let raw = stringArg(args, "item_id"), let uuid = UUID(uuidString: raw),
                  library.item(uuid) != nil else {
                throw MCPToolError(message: "item_id غير صالح؛ انظر list_library.")
            }
            library.restore(uuid)
            library.save()
            return "استُعيد العنصر من المهملات."

        case "empty_trash":
            guard let library = MCPBridge.shared.library else {
                throw MCPToolError(message: "المكتبة غير مسجّلة بعد؛ افتح التطبيق في الواجهة.")
            }
            let removed = library.emptyTrash()
            library.save()
            return "فُرّغت المهملات (\(removed.count) ملف مرتبط)."

        // MARK: Insert image from URL / base64
        case "insert_image":
            let image: UIImage?
            if let base64 = stringArg(args, "base64"),
               let data = Data(base64Encoded: base64) {
                image = UIImage(data: data)
            } else if let raw = stringArg(args, "url"), let url = URL(string: raw) {
                let (data, _) = try await URLSession.shared.data(from: url)
                image = UIImage(data: data)
            } else {
                throw MCPToolError(message: "أعطِ url أو base64 للصورة.")
            }
            guard let image else {
                throw MCPToolError(message: "تعذّر قراءة الصورة من المصدر المعطى.")
            }
            var center: CGPoint?
            if let x = doubleArg(args, "x"), let y = doubleArg(args, "y") {
                center = CGPoint(x: CGFloat(x) * page.pageSize.width,
                                 y: CGFloat(y) * page.pageSize.height)
            }
            session.addImage(image, documentID: doc.id, pageIndex: index, center: center)
            if doubleArg(args, "width") != nil || doubleArg(args, "height") != nil {
                let updated = session.document(doc.id)?.pages[index]
                if let last = updated?.extras.images.last {
                    var rect = last.rect
                    if let w = doubleArg(args, "width") { rect.size.width = CGFloat(w) * page.pageSize.width }
                    if let h = doubleArg(args, "height") { rect.size.height = CGFloat(h) * page.pageSize.height }
                    session.updateImage(last.id, rect: rect, documentID: doc.id, pageIndex: index)
                }
            }
            session.save()
            return "أُدرجت الصورة في صفحة \(index + 1) (حرّكها بـ move_image واحذفها بـ delete_object kind=image)."

        default:
            return nil
        }
    }

    /// يرسم خلفية ورق (مربعات/نقط/لون) بحجم الصفحة.
    private static func paperBackgroundImage(style: String, pageSize: BoardPageSize,
                                             colorHex: String?) -> UIImage? {
        let size = pageSize.cgSize
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let base = UIColor(hex: colorHex ?? "#FFFFFF") ?? .white
            base.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let lineColor = UIColor(red: 0.62, green: 0.72, blue: 0.88, alpha: 0.55)
            let step: CGFloat = 24
            if style == "grid" {
                lineColor.setStroke()
                let path = UIBezierPath()
                path.lineWidth = 0.7
                var x = step
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y = step
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                path.stroke()
            } else if style == "dotted" {
                lineColor.setFill()
                var x = step
                while x < size.width {
                    var y = step
                    while y < size.height {
                        ctx.cgContext.fillEllipse(in: CGRect(x: x - 1.4, y: y - 1.4,
                                                             width: 2.8, height: 2.8))
                        y += step
                    }
                    x += step
                }
            }
        }
    }
}
