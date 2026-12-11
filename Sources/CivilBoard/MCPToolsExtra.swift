import Foundation
import UIKit

/// أدوات إضافية حتى يرى Muse ويستخدم كل شيء في التطبيق: حجم الصفحة
/// والهوامش والزووم والعناصر والتحديد والبحث والقوالب والصوت والتصدير.
extension MCPTools {

    static func extraTool(name: String, args: [String: Any], session: EditorSession) throws -> String? {
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        switch name {
        case "get_page_info":
            let zoom = UserDefaults.standard.double(forKey: "CivilBoard.PageZoom")
            var lines: [String] = []
            lines.append("الملف: \(doc.name) — صفحة \(index + 1) من \(doc.pages.count)")
            lines.append("حجم الصفحة: \(Int(page.pageSize.width))×\(Int(page.pageSize.height)) نقطة")
            lines.append("الهوامش: أعلى \(Int(page.margins.top)) أسفل \(Int(page.margins.bottom)) يسار \(Int(page.margins.left)) يمين \(Int(page.margins.right))")
            lines.append("الزووم: \(zoom == 0 ? 1 : zoom) — الأداة: \(session.lastTool(for: doc.id).displayName)")
            lines.append("نصوص: \(page.extras.texts.count)، أشكال: \(page.extras.shapes.count)، جداول: \(page.extras.tables.count)، صور: \(page.extras.images.count)، هايلايت: \(page.extras.highlights.count)، مراسي صوت: \(page.extras.audioAnchors.count)، ضربات قلم: \(page.drawing.strokes.count)")
            lines.append("القالب: \(page.template?.displayName ?? "لا شيء")، الخلفية: \(page.background.kind.rawValue)")
            return lines.joined(separator: "\n")
        case "set_page_size":
            let preset = (stringArg(args, "preset") ?? "").lowercased()
            let size: BoardPageSize
            switch preset {
            case "a3": size = .a3
            case "a5": size = .a5
            case "letter": size = .letter
            case "legal": size = .legal
            case "custom":
                guard let w = doubleArg(args, "width"), let h = doubleArg(args, "height") else {
                    throw MCPToolError(message: "custom يحتاج width و height بالنقاط.")
                }
                size = BoardPageSize(width: CGFloat(w), height: CGFloat(h))
            default: size = .a4
            }
            session.setPageSize(size, documentID: doc.id)
            session.save()
            return "صار حجم صفحات «\(doc.name)» \(Int(size.width))×\(Int(size.height))."
        case "set_margins":
            let m = PageMargins(top: CGFloat(doubleArg(args, "top") ?? Double(page.margins.top)),
                                bottom: CGFloat(doubleArg(args, "bottom") ?? Double(page.margins.bottom)),
                                left: CGFloat(doubleArg(args, "left") ?? Double(page.margins.left)),
                                right: CGFloat(doubleArg(args, "right") ?? Double(page.margins.right)))
            session.setMargins(m, documentID: doc.id)
            session.save()
            return "طُبّقت الهوامش على كل صفحات الملف."
        case "set_zoom":
            let zoom = min(max(doubleArg(args, "zoom") ?? 1, 0.4), 3)
            UserDefaults.standard.set(zoom, forKey: "CivilBoard.PageZoom")
            return "الزووم الآن \(zoom)."
        case "list_objects":
            var out: [String] = []
            for (i, t) in page.extras.texts.enumerated() {
                out.append("text[\(i)] \(t.id.uuidString.prefix(8)): \(String(t.text.prefix(60)))")
            }
            for (i, s) in page.extras.shapes.enumerated() {
                out.append("shape[\(i)] \(s.id.uuidString.prefix(8)): \(s.kind.rawValue)")
            }
            for (i, t) in page.extras.tables.enumerated() {
                out.append("table[\(i)] \(t.id.uuidString.prefix(8)): \(t.cells.count) صف")
            }
            for (i, im) in page.extras.images.enumerated() {
                out.append("image[\(i)] \(im.id.uuidString.prefix(8)): \(Int(im.w))×\(Int(im.h))")
            }
            for (i, a) in page.extras.audioAnchors.enumerated() {
                out.append("audio[\(i)] \(a.id.uuidString.prefix(8)): \(a.fileName)")
            }
            return out.isEmpty ? "لا عناصر في الصفحة." : out.joined(separator: "\n")
        case "delete_object":
            let kind = (stringArg(args, "kind") ?? "").lowercased()
            let i = intArg(args, "index") ?? -1
            switch kind {
            case "shape":
                guard page.extras.shapes.indices.contains(i) else { throw MCPToolError(message: "لا شكل بهذا الرقم.") }
                session.deleteShape(id: page.extras.shapes[i].id, documentID: doc.id, pageIndex: index)
            case "table":
                guard page.extras.tables.indices.contains(i) else { throw MCPToolError(message: "لا جدول بهذا الرقم.") }
                session.deleteTable(id: page.extras.tables[i].id, documentID: doc.id, pageIndex: index)
            case "image":
                guard page.extras.images.indices.contains(i) else { throw MCPToolError(message: "لا صورة بهذا الرقم.") }
                session.deleteImage(page.extras.images[i].id, documentID: doc.id, pageIndex: index)
            case "text":
                guard page.extras.texts.indices.contains(i) else { throw MCPToolError(message: "لا نص بهذا الرقم.") }
                let target = page.extras.texts[i].id
                session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "حذف Muse") { p in
                    p.extras.texts.removeAll { $0.id == target }
                }
            default:
                throw MCPToolError(message: "kind يجب أن يكون shape/table/image/text.")
            }
            session.save()
            return "حُذف \(kind)[\(i)] (قابل للتراجع)."
        case "selection_action":
            let action = (stringArg(args, "action") ?? "").lowercased()
            let rect = CGRect(x: (doubleArg(args, "x") ?? 0) * Double(page.pageSize.width),
                              y: (doubleArg(args, "y") ?? 0) * Double(page.pageSize.height),
                              width: (doubleArg(args, "w") ?? 1) * Double(page.pageSize.width),
                              height: (doubleArg(args, "h") ?? 1) * Double(page.pageSize.height))
            switch action {
            case "copy":
                return session.copySelection(rect: rect, documentID: doc.id, pageIndex: index) ? "نُسخ التحديد." : "التحديد فارغ."
            case "cut":
                session.cutSelection(rect: rect, documentID: doc.id, pageIndex: index)
            case "delete":
                session.deleteSelection(rect: rect, documentID: doc.id, pageIndex: index)
            case "paste":
                return session.pasteSelection(documentID: doc.id, pageIndex: index) ? "لُصق التحديد." : "لا شيء في الحافظة."
            case "summary":
                let s = session.selectionSummary(rect: rect, documentID: doc.id, pageIndex: index)
                return "نصوص \(s.texts)، ضربات \(s.strokes)، صور \(s.images)، هايلايت \(s.highlights)، مراسي \(s.anchors)"
            default:
                throw MCPToolError(message: "action: copy/cut/delete/paste/summary")
            }
            session.save()
            return "نُفّذ \(action) على التحديد (قابل للتراجع)."
        case "search_library":
            guard let q = stringArg(args, "query"), !q.isEmpty else {
                throw MCPToolError(message: "query مطلوب.")
            }
            let hits = session.searchLibrary(query: q)
            if hits.isEmpty { return "لا نتائج عن «\(q)»." }
            return hits.prefix(30).map { "«\($0.documentName)» صفحة \($0.pageIndex + 1) [\($0.kind)]: \($0.snippet)" }
                .joined(separator: "\n")
        case "apply_template":
            let raw = (stringArg(args, "template") ?? "").lowercased()
            guard let template = PageTemplate(rawValue: raw) else {
                throw MCPToolError(message: "القوالب: " + PageTemplate.allCases.map(\.rawValue).joined(separator: ", "))
            }
            session.applyTemplate(template, documentID: doc.id, pageIndex: index)
            session.save()
            return "طُبّق قالب \(template.displayName) على الصفحة."
        case "list_audio_anchors":
            if page.extras.audioAnchors.isEmpty { return "لا تسجيلات صوتية في الصفحة." }
            return page.extras.audioAnchors.enumerated()
                .map { "audio[\($0.offset)]: \($0.element.fileName) عند (\(Int($0.element.x)),\(Int($0.element.y)))" }
                .joined(separator: "\n")
        case "play_audio_anchor":
            let i = intArg(args, "index") ?? 0
            guard page.extras.audioAnchors.indices.contains(i) else {
                throw MCPToolError(message: "لا تسجيل بهذا الرقم.")
            }
            AudioAnchorRecorder.shared.togglePlayback(fileName: page.extras.audioAnchors[i].fileName)
            return "تشغيل/إيقاف التسجيل \(i)."
        case "export_pdf":
            let url = try session.exportPDF(documentID: doc.id)
            return "صُدّر PDF: \(url.lastPathComponent) في ملفات التطبيق."
        case "get_settings":
            let d = UserDefaults.standard
            let font = d.double(forKey: "CivilBoard.DefaultFontSize")
            let spacing = d.double(forKey: "CivilBoard.DefaultLineSpacing")
            let zoom = d.double(forKey: "CivilBoard.PageZoom")
            var lines: [String] = []
            lines.append("الخط الافتراضي: Times New Roman، الحجم \(font == 0 ? 12 : font)، تباعد الأسطر \(spacing == 0 ? 1.5 : spacing)، الزووم \(zoom == 0 ? 1 : zoom)")
            lines.append("القلم: لون \(d.string(forKey: "CivilBoard.PenColorHex") ?? "أسود")، رسم بالإصبع \(d.bool(forKey: "CivilBoard.FingerDrawing"))، تعرف أشكال \(d.bool(forKey: "CivilBoard.ShapeRecognition"))")
            lines.append("الهايلايتر: لون \(d.string(forKey: "CivilBoard.HighlighterColorHex") ?? "أصفر")، عرض \(d.double(forKey: "CivilBoard.HighlighterWidth") == 0 ? 24 : d.double(forKey: "CivilBoard.HighlighterWidth"))، مسح بالممحاة \(d.object(forKey: "CivilBoard.EraseHighlighterWithEraser") == nil ? true : d.bool(forKey: "CivilBoard.EraseHighlighterWithEraser"))")
            lines.append("خط اليد: \(d.bool(forKey: "CivilBoard.HandwritingEnabled"))، لغة التعرف \(d.string(forKey: "CivilBoard.RecognitionLanguage") ?? "en-US")، الكيبورد عربي \(d.bool(forKey: "CivilBoard.KeyboardArabic"))")
            lines.append("ترتيب شريط الأدوات: \(d.string(forKey: "CivilBoard.ToolbarOrder") ?? "افتراضي")")
            lines.append("المظهر: \(d.string(forKey: "CivilBoard.Theme") ?? "light")، خادم MCP مفعّل: \(d.bool(forKey: "CivilBoard.MCP.Enabled"))")
            return lines.joined(separator: "\n")
        case "set_settings":
            let d = UserDefaults.standard
            if let f = doubleArg(args, "fontSize") { d.set(f, forKey: "CivilBoard.DefaultFontSize") }
            if let s = doubleArg(args, "lineSpacing") { d.set(s, forKey: "CivilBoard.DefaultLineSpacing") }
            if let z = doubleArg(args, "zoom") { d.set(min(max(z, 0.4), 3), forKey: "CivilBoard.PageZoom") }
            if let v = boolArg(args, "fingerDrawing") { d.set(v, forKey: "CivilBoard.FingerDrawing") }
            if let v = boolArg(args, "shapeRecognition") { d.set(v, forKey: "CivilBoard.ShapeRecognition") }
            if let v = boolArg(args, "handwriting") { d.set(v, forKey: "CivilBoard.HandwritingEnabled") }
            if let v = boolArg(args, "keyboardArabic") { d.set(v, forKey: "CivilBoard.KeyboardArabic") }
            if let v = stringArg(args, "theme") { d.set(v.lowercased(), forKey: "CivilBoard.Theme") }
            var info: [String: Any] = [:]
            if let v = boolArg(args, "fingerDrawing") { info["fingerDrawing"] = v }
            if let v = boolArg(args, "shapeRecognition") { info["shapeRecognition"] = v }
            if let v = boolArg(args, "handwriting") { info["handwriting"] = v }
            NotificationCenter.default.post(name: .civilBoardSettingsControl, object: nil, userInfo: info)
            return "حُفظت الإعدادات وطُبّقت."
        case "create_document":
            let name = stringArg(args, "name") ?? "ملف جديد"
            let id = session.createDocument(name: name)
            session.openDocument(id)
            session.save()
            return "أُنشئ ملف «\(name)» وفُتح."
        case "rename_document":
            guard let name = stringArg(args, "name"), !name.isEmpty else {
                throw MCPToolError(message: "name مطلوب.")
            }
            session.renameDocument(id: doc.id, name: name)
            session.save()
            return "صار اسم الملف «\(name)»."
        case "delete_page":
            let target = (intArg(args, "page") ?? (index + 1)) - 1
            guard doc.pages.indices.contains(target), doc.pages.count > 1 else {
                throw MCPToolError(message: "لا يمكن حذف هذه الصفحة.")
            }
            _ = session.deletePage(documentID: doc.id, index: target)
            session.save()
            return "حُذفت الصفحة \(target + 1)."
        case "insert_image_placeholder":
            let label = stringArg(args, "label") ?? "صورة"
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400))
            let image = renderer.image { ctx in
                UIColor.systemGray5.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 44, weight: .semibold),
                    .foregroundColor: UIColor.darkGray
                ]
                let text = label as NSString
                let size = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: (600 - size.width) / 2, y: (400 - size.height) / 2),
                          withAttributes: attrs)
            }
            session.addImage(image, documentID: doc.id, pageIndex: index)
            session.save()
            return "أُدرجت صورة مؤقتة «\(label)» في الصفحة."
        default:
            return nil
        }
    }
}
