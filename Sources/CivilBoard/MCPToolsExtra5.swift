import Foundation
import UIKit

/// جودة/ملكية كاملة: خريطة التطبيق، ورق مسطر، كتابة داخل السطور،
/// خط قلم جميل متحرك، وترجمة صغيرة تحت كل سطر.
extension MCPTools {

    static let extraToolNames5: [String] = [
        "get_app_map", "set_paper_style", "get_line_grid",
        "write_lined", "pen_write",
        "add_translation_under_line", "annotate_lines"
    ]

    // MARK: - Line grid helpers

    /// مسافة التسطير = حجم الخط الأساسي × تباعد الأسطر (12 × 1.5 = 18 افتراضياً).
    static func rulingSpacing(page: BoardPageData) -> CGFloat {
        PageMetrics.fontSize * max(page.lineSpacing, 0.8)
    }

    /// أقرب خط تسطير (أعلى صندوق يجلس نصه على الخط بفضل baselineShift).
    static func snappedLineY(page: BoardPageData, y: CGFloat) -> CGFloat {
        let writable = page.writableRect
        let spacing = rulingSpacing(page: page)
        let index = ((y - writable.minY) / spacing).rounded()
        let maxIndex = floor(writable.height / spacing)
        let clamped = min(max(index, 0), max(maxIndex, 0))
        return writable.minY + clamped * spacing
    }

    static func isArabicText(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value)
        }
    }

    /// خط يد أنيق: عربي Geeza Pro ثم Damascus، لاتيني Noteworthy ثم Bradley Hand.
    static func handwritingFontName(arabic: Bool, size: CGFloat) -> String? {
        let candidates = arabic
            ? ["GeezaPro", "GeezaPro-Bold", "Damascus", "SF Arabic"]
            : ["Noteworthy-Bold", "Noteworthy-Light", "BradleyHandITCTT-Bold", "SnellRoundhand"]
        for name in candidates where UIFont(name: name, size: size) != nil {
            return name
        }
        return nil
    }

    private static func linedBox(page: BoardPageData, text: String, lineIndex: Int?,
                                 yFraction: Double?, fontSize: CGFloat,
                                 colorHex: String?, handwriting: Bool) -> BoardText {
        let writable = page.writableRect
        let spacing = rulingSpacing(page: page)
        let rawY: CGFloat
        if let lineIndex {
            rawY = writable.minY + CGFloat(max(lineIndex, 0)) * spacing
        } else if let yFraction {
            rawY = CGFloat(min(max(yFraction, 0), 1)) * page.pageSize.height
        } else {
            rawY = writable.minY
        }
        let y = snappedLineY(page: page, y: rawY)
        let lines = max(text.components(separatedBy: "\n").count, 1)
        let height = min(spacing * CGFloat(lines), max(writable.maxY - y, spacing))
        let arabic = isArabicText(text)
        var box = BoardText(text: text,
                            rect: CGRect(x: writable.minX, y: y,
                                         width: writable.width, height: height),
                            languageCode: arabic ? "ar" : "en",
                            fontSize: fontSize)
        if handwriting {
            box.fontName = handwritingFontName(arabic: arabic, size: fontSize)
        }
        if let colorHex {
            box.styleRuns.append(TextStyleRun(
                location: 0, length: (text as NSString).length,
                colorHex: colorHex, fontName: box.fontName, fontSize: fontSize))
        }
        return box
    }

    // MARK: - Dispatch

    static func extraTool5(name: String, args: [String: Any],
                           session: EditorSession) async throws -> String? {
        guard extraToolNames5.contains(name) else { return nil }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]

        switch name {
        case "get_app_map":
            return appMap(session: session, doc: doc, index: index, page: page)

        case "get_line_grid":
            let writable = page.writableRect
            let spacing = rulingSpacing(page: page)
            let count = Int(floor(writable.height / spacing)) + 1
            var out = "شبكة السطور صفحة \(index + 1): مسافة التسطير \(Int(spacing))pt "
            out += "(خط \(Int(PageMetrics.fontSize)) × تباعد \(page.lineSpacing))، "
            out += "\(count) سطراً من y=\(Int(writable.minY)) إلى y=\(Int(writable.maxY))، "
            out += "العرض \(Int(writable.minX))..\(Int(writable.maxX)). "
            out += "الكتابة بـ write_lined/pen_write تُحاذى داخل هذه السطور (line_index يبدأ 0)."
            return out

        case "set_paper_style":
            let style = (stringArg(args, "style") ?? "lined").lowercased()
            guard ["lined", "plain", "grid", "dotted", "blank"].contains(style) else {
                throw MCPToolError(message: "style: lined/plain/grid/dotted/blank")
            }
            let allPages = boolArg(args, "all_pages") ?? false
            let force = boolArg(args, "force") ?? false
            if page.background.kind != .plain, !force {
                throw MCPToolError(message: "الصفحة خلفيتها مستوردة (PDF/صورة)؛ التسطير يُرسم فوقها بأدلة الكتابة دون مسحها، أو أعد بـ force=true لاستبدال الخلفية.")
            }
            let indices = allPages ? Array(doc.pages.indices) : [index]
            for pi in indices {
                session.performPageEdit(documentID: doc.id, pageIndex: pi,
                                        actionName: "ورق Muse") { p in
                    if force || p.background.kind == .plain { p.background = .plain }
                    switch style {
                    case "lined":
                        p.template = .lined
                        p.showsWritingGuides = true
                    case "grid":
                        p.template = .grid
                        p.showsWritingGuides = false
                    case "dotted":
                        p.template = .dotted
                        p.showsWritingGuides = false
                    default:
                        p.template = .blank
                        p.showsWritingGuides = false
                    }
                    if let spacing = doubleArg(args, "lineSpacing") {
                        p.lineSpacing = CGFloat(min(max(spacing, 0.8), 3))
                    }
                }
            }
            session.save()
            return "صار ورق \(allPages ? "كل الصفحات" : "صفحة \(index + 1)"): \(style)، "
                + "مسافة التسطير \(Int(rulingSpacing(page: page)))pt. الكتابة الجديدة تجلس داخل السطور."

        case "write_lined", "pen_write":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                throw MCPToolError(message: "الوسيط text مطلوب.")
            }
            let handwriting = name == "pen_write"
            let animate = boolArg(args, "animate") ?? true
            let fontSize = CGFloat(doubleArg(args, "fontSize")
                ?? Double(handwriting ? 15 : PageMetrics.fontSize))
            var box = linedBox(page: page, text: text,
                               lineIndex: intArg(args, "line_index"),
                               yFraction: doubleArg(args, "y"),
                               fontSize: fontSize,
                               colorHex: stringArg(args, "colorHex")
                                   ?? (handwriting ? "#1A3FA0" : nil),
                               handwriting: handwriting)
            // الكتابة حية دائماً: الصندوق يبدأ فارغاً والقلم/المؤشر
            // يرسم الحروف أمام عمر، ثم يثبت النص الحقيقي.
            if animate { box.text = "" }
            var boxIndex = page.extras.texts.count
            session.performPageEdit(documentID: doc.id, pageIndex: index,
                                    actionName: handwriting ? "قلم Muse" : "كتابة مسطرة Muse") { p in
                p.extras.texts.append(box)
                boxIndex = p.extras.texts.count - 1
            }
            session.save()
            if animate {
                await liveWriteBox(session: session, documentID: doc.id,
                                   pageIndex: index, box: box, fullText: text,
                                   mode: handwriting ? .pen : .typed,
                                   seconds: doubleArg(args, "seconds"),
                                   pace: doubleArg(args, "pace") ?? 1,
                                   lineSpacing: page.lineSpacing,
                                   pageSize: page.pageSize)
            }
            let lineNo = Int(((box.rect.minY - page.writableRect.minY)
                / rulingSpacing(page: page)).rounded())
            return "كُتب \(handwriting ? "بالقلم بخط يد أنيق (\(box.fontName ?? "خط النظام"))" : "داخل السطر") "
                + "في صفحة \(index + 1) على السطر \(lineNo) (index صندوق \(boxIndex))، "
                + "محاذى على خط التسطير لا فوقه. قابل للتراجع بـ undo."

        case "add_translation_under_line", "annotate_lines":
            return try await annotateLines(args: args, session: session,
                                           doc: doc, index: index, page: page)

        default:
            return nil
        }
    }

    /// ترجمة/شرح صغير تحت كل سطر في الفراغ تحته مباشرة.
    private static func annotateLines(args: [String: Any], session: EditorSession,
                                      doc: BoardDocument, index: Int,
                                      page: BoardPageData) async throws -> String {
        var items: [[String: Any]] = []
        if let raw = args["lines"] as? [Any] {
            items = raw.compactMap { $0 as? [String: Any] }
        } else if let text = stringArg(args, "text") {
            var single: [String: Any] = ["text": text]
            if let lineIndex = intArg(args, "line_index") { single["line_index"] = lineIndex }
            if let y = doubleArg(args, "y") { single["y"] = y }
            items = [single]
        }
        guard !items.isEmpty else {
            throw MCPToolError(message: "أعطِ lines: مصفوفة {line_index أو y, text} أو text واحداً.")
        }
        let fontSize = CGFloat(doubleArg(args, "fontSize") ?? 9)
        let colorHex = stringArg(args, "colorHex") ?? "#0B6E4F"
        let writable = page.writableRect
        let spacing = rulingSpacing(page: page)
        var boxes: [BoardText] = []
        var usedY: [CGFloat] = page.extras.texts.map { $0.rect.minY }
        for item in items {
            guard let text = item["text"] as? String, !text.isEmpty else { continue }
            // الترجمة تحت السطر الأصلي: نصف مسافة تسطير أسفله، بخط صغير.
            let baseY: CGFloat
            if let lineIndex = intArg(item, "line_index") {
                baseY = writable.minY + CGFloat(max(lineIndex, 0)) * spacing
            } else if let y = doubleArg(item, "y") {
                baseY = CGFloat(min(max(y, 0), 1)) * page.pageSize.height
            } else {
                baseY = writable.minY
            }
            var y = baseY + spacing * 0.52
            // تجنّب التداخل: انزل نصف سطر كلما اصطدم بصندوق موجود.
            var guardCount = 0
            while usedY.contains(where: { abs($0 - y) < fontSize * 1.2 }), guardCount < 12 {
                y += spacing * 0.5
                guardCount += 1
            }
            y = min(y, writable.maxY - fontSize)
            usedY.append(y)
            let arabic = isArabicText(text)
            // ارتفاع يكفي النص الطويل ملتفاً بدل سطر واحد يقصّ الترجمة.
            let charsPerLine = max(writable.width / (fontSize * 0.55), 10)
            let estLines = max(ceil(CGFloat(text.count) / charsPerLine), 1)
            var box = BoardText(text: text,
                                rect: CGRect(x: writable.minX, y: y,
                                             width: writable.width,
                                             height: fontSize * 1.6 * estLines),
                                languageCode: arabic ? "ar" : "en",
                                fontSize: fontSize, isItalic: !arabic)
            box.styleRuns.append(TextStyleRun(
                location: 0, length: (text as NSString).length,
                isItalic: !arabic, colorHex: colorHex, fontSize: fontSize))
            boxes.append(box)
        }
        guard !boxes.isEmpty else {
            throw MCPToolError(message: "لا نصوص صالحة في lines.")
        }
        let animate = boolArg(args, "animate") ?? true
        let fullTexts = boxes.map(\.text)
        if animate {
            for i in boxes.indices { boxes[i].text = "" }
        }
        session.performPageEdit(documentID: doc.id, pageIndex: index,
                                actionName: "ترجمة تحت السطر Muse") { p in
            p.extras.texts.append(contentsOf: boxes)
        }
        session.save()
        if animate {
            // الكتابة الحية في الخلفية: النتيجة تصل Muse فوراً ولا تنتظر
            // نهاية التحريك (كان يصل لعشرات الثواني فيبدو الربط صامتاً ميتاً).
            let perBox = doubleArg(args, "seconds").map {
                max($0 / Double(boxes.count), 0.5)
            }
            let pace = doubleArg(args, "pace") ?? 1.4
            let lineSpacing = page.lineSpacing
            let pageSize = page.pageSize
            let documentID = doc.id
            Task { @MainActor in
                for i in boxes.indices {
                    await liveWriteBox(session: session, documentID: documentID,
                                       pageIndex: index, box: boxes[i],
                                       fullText: fullTexts[i], mode: .typed,
                                       seconds: perBox,
                                       pace: pace,
                                       lineSpacing: lineSpacing,
                                       pageSize: pageSize)
                }
            }
        }
        return "كتبت \(boxes.count) ترجمة/شرحاً صغيراً حياً أمام عمر (خط \(Int(fontSize))) تحت سطورها "
            + "في صفحة \(index + 1) دون تداخل مع النص الأصلي. قابل للتراجع بـ undo."
    }

    // MARK: - App map

    private static func appMap(session: EditorSession, doc: BoardDocument,
                               index: Int, page: BoardPageData) -> String {
        let d = UserDefaults.standard
        let win = ClaudeWindowState.shared
        let zoom = d.double(forKey: "CivilBoard.PageZoom")
        let toolNames = toolDefinitions().compactMap { $0["name"] as? String }
        var lines: [String] = []
        lines.append("خريطة CivilBoard الكاملة — Muse يملك التطبيق كله:")
        lines.append("الشاشة الحالية: \(MCPBridge.shared.currentScreen) (المكتبة أو المحرر؛ الربط شغال في الاثنين، open_document/close_document للتنقل).")
        lines.append("الحالة: ملف «\(doc.name)» (\(doc.id.uuidString))، صفحة \(index + 1)/\(doc.pages.count)، "
            + "ملفات كلها: \(session.documents.count).")
        lines.append("الورق: \(Int(page.pageSize.width))×\(Int(page.pageSize.height))pt، "
            + "خلفية \(page.background.kind.rawValue)، قالب \(page.template?.rawValue ?? "none")، "
            + "أدلة كتابة \(page.showsWritingGuides)، تباعد \(page.lineSpacing)، "
            + "هوامش L\(Int(page.margins.left)) R\(Int(page.margins.right)) "
            + "T\(Int(page.margins.top)) B\(Int(page.margins.bottom))، تكبير \(zoom == 0 ? 1 : zoom).")
        lines.append("محتوى الصفحة: نصوص \(page.extras.texts.count)، أشكال \(page.extras.shapes.count)، "
            + "جداول \(page.extras.tables.count)، صور \(page.extras.images.count)، "
            + "تظليلات \(page.extras.highlights.count)، تسجيلات صوتية \(page.extras.audioAnchors.count)، "
            + "ضربات حبر \(page.drawing.strokes.count).")
        lines.append("نافذة Muse: x=\(win.x) y=\(win.y) w=\(win.w) h=\(win.h) "
            + "مصغرة=\(win.minimized) ظاهرة=\(win.isVisible) (set_window/minimize/maximize/reset).")
        lines.append("الشاشات: المكتبة والمجلدات والمهملات (list_library/create_folder/move_to_folder/trash_item/restore_item)، "
            + "المحرر وشريط الأدوات (set_tool/set_toolbar_order)، قائمة الصفحات (goto/add/duplicate/delete/reorder_page)، "
            + "الإعدادات (get_settings/set_settings/set_pen/set_highlighter/set_eraser/set_keyboard/set_theme)، "
            + "يوتيوب عائم (open_youtube/youtube_control)، Muse موقع+محادثة سريعة+ترحيل MCP، "
            + "مكتبة مقاطع الشرح والصوت (list_lesson_videos/merge/trim/share، voice_note/list_audio_clips).")
        lines.append("الكتابة والشرح: OCR كامل (ocr_current_page/ocr_document)، مؤشر يمشي سطراً سطراً "
            + "(point_at_text/point_sequence/highlight/underline/circle)، كتابة بلا تداخل (insert_text)، "
            + "داخل السطور (write_lined/get_line_grid/set_paper_style)، قلم حي يرسم الحروف بالحبر أمام عمر (pen_write/live_write mode=pen)، مطبوع بإيقاع النطق (insert_text/write_lined/live_write mode=typed، seconds للمزامنة مع الصوت)، نافذة ذكية تبتعد عن موضع الشرح وتعود (set_window_auto)، "
            + "ترجمة تحت السطر (add_translation_under_line/annotate_lines)، جداول وأشكال وصور ومخططات، "
            + "تسجيل درس فيديو (record_lesson) وصوت بجانب السطر، تصدير PDF/صورة ومشاركة.")
        lines.append("الذاكرة الحية: " + StudyStore.shared.statusText.replacingOccurrences(of: "\n", with: " ")
            + " اصنع بطاقات من كل درس بـ add_flashcards، وافتح المراجعة بـ open_study، وقيّم إجابات عمر بـ grade_flashcard. "
            + "مدرب الامتحان وخريطة الإتقان: exam_status لجاهزيته وأضعف موضوع، وopen_exam لامتحان اختيار من متعدد من بطاقاته (الأضعف أولاً، إجاباته تعيد جدولة البطاقات). "
            + "محرك التركيز: " + FocusStore.shared.statusText.replacingOccurrences(of: "\n", with: " ")
            + " ابدأ له جلسة بموضوع الدرس بـ start_focus قبل الشرح الطويل، وافتحها بـ open_focus، وأوقفها/استأنفها بـ stop_focus. "
            + "خريطة المعرفة الحية: " + KnowledgeMapStore.shared.statusText.replacingOccurrences(of: "\n", with: " ")
            + " ابنها بـ add_map_nodes في نهاية كل درس (موضوع ← مفاهيم ← قوانين)، أو من بطاقاته بـ build_map_from_cards، وافتحها بـ open_map. "
            + "خطة اليوم الذكية: اقرأها بـ daily_plan في بداية كل جلسة وقُد عمر خطوة خطوة، وافتحها له بـ open_daily_plan. "
            + "الاستدعاء الفوري: قبل شرح أي موضوع استدعِ recall_topic لترى صفحته وبطاقته وعقدة خريطته معاً، وافتحه له بـ open_recall. "
            + "قاموس ورموز المهندس: قبل شرح أي رمز أو مصطلح مدني استعمله بـ glossary_lookup للتعريف الدقيق بالعربي والإنجليزي والوحدة والقانون، وافتحه بـ open_glossary، وحوله لبطاقات بـ glossary_cards.")
        lines.append("execute_action {action, params}: باب واحد لأي طلب مفاجئ — أي أداة بالاسم، "
            + "أو tap_toolbar/tap_library/open_screen/open_settings/set_setting/toggle_setting/"
            + "get_setting/close_sheet/show_message/toggle_youtube/toggle_muse_window/"
            + "copy_connection_info/list_actions، ويتنقل بين المكتبة والمحرر بنفسه.")
        lines.append("كل الأدوات (\(toolNames.count)): " + toolNames.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }
}
