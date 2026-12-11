import Foundation

/// execute_action: باب واحد لأي طلب مفاجئ من عمر.
/// action = اسم أي أداة MCP موجودة (تُنفَّذ عبر callTool نفسه) أو فعل واجهة
/// لم يكن أداة: نقر شريط الأدوات/المكتبة، فتح شاشة/إعدادات، تبديل/ضبط إعداد.
/// أفعال الواجهة تصل للمحرر/المكتبة بإشعار civilBoardUIControl
/// (المعالجات في BoardEditorView وLibraryView).
extension Notification.Name {
    static let civilBoardUIControl = Notification.Name("CivilBoard.UIControl")
}

@MainActor
private enum ExecuteActionState {
    static var depth = 0
}

private struct ExecuteSettingSpec {
    let key: String
    let defaultsKey: String
    let kind: String          // bool / double / int / string / order
    let fallback: String      // القيمة الافتراضية كنص
    let notifyKey: String?    // مفتاح civilBoardSettingsControl للتطبيق الحي
    let range: ClosedRange<Double>?

    init(_ key: String, _ defaultsKey: String, _ kind: String,
         _ fallback: String, notify: String? = nil,
         range: ClosedRange<Double>? = nil) {
        self.key = key
        self.defaultsKey = defaultsKey
        self.kind = kind
        self.fallback = fallback
        self.notifyKey = notify
        self.range = range
    }
}

extension MCPTools {

    static let extraToolNames7: [String] = ["execute_action"]

    /// أفعال الواجهة الإضافية فوق كل أدوات MCP.
    static let uiActionNames: [String] = [
        "tap_toolbar", "tap_library", "open_screen", "open_settings",
        "set_setting", "toggle_setting", "get_setting",
        "close_sheet", "show_message", "toggle_youtube",
        "toggle_muse_window", "copy_connection_info", "rename_library_item", "open_folder", "list_actions"
    ]

    static let screenNames: [String] = [
        "library", "editor", "search", "templates", "trash", "recordings",
        "page_list", "deleted_pages", "audio_clips", "shapes", "tables",
        "photos", "camera", "split_options", "second_document",
        "import", "youtube", "muse"
    ]

    static let settingsSections: [String] = [
        "pen", "highlighter", "eraser", "page", "paper", "margins",
        "template", "mcp", "writing", "toolbar"
    ]

    // MARK: - Entry point

    static func executeAction(args: [String: Any]) async throws -> String {
        let raw = stringArg(args, "action") ?? stringArg(args, "name")
            ?? stringArg(args, "tool") ?? ""
        let action = normalizeAction(raw)
        guard !action.isEmpty else {
            throw MCPToolError(message: "action مطلوب.\n" + executeActionCatalog())
        }
        guard action != "execute_action" else {
            throw MCPToolError(message: "execute_action لا ينادي نفسه؛ أعطِ اسم الأداة أو فعل الواجهة مباشرة.")
        }
        var params = actionParams(args)
        var resolved = actionAliases[action] ?? action
        // اختصارات بوسيط مضمّن: next_page / back_to_library ونحوها.
        if resolved.hasPrefix("tap_toolbar_") {
            if params["item"] == nil {
                params["item"] = String(resolved.dropFirst("tap_toolbar_".count))
            }
            resolved = "tap_toolbar"
        } else if resolved == "open_screen_library" {
            if params["screen"] == nil { params["screen"] = "library" }
            resolved = "open_screen"
        }

        switch resolved {
        case "list_actions", "help":
            return executeActionCatalog()
        case "tap_toolbar":
            return try tapToolbar(params)
        case "tap_library":
            return try tapLibrary(params)
        case "open_screen":
            return try await openScreen(params)
        case "open_settings":
            return try openSettings(params)
        case "set_setting":
            return try await changeSetting(params, toggle: false)
        case "toggle_setting":
            return try await changeSetting(params, toggle: true)
        case "get_setting":
            return try getSetting(params)
        case "close_sheet", "dismiss":
            postUI(kind: "dismiss", value: "")
            return "أُغلقت النوافذ المنبثقة المفتوحة."
        case "show_message":
            let text = stringArg(params, "text") ?? stringArg(params, "message") ?? ""
            guard !text.isEmpty else {
                throw MCPToolError(message: "show_message يحتاج params.text")
            }
            postUI(kind: "message", value: text)
            return "ظهرت الرسالة أمام عمر: \(text)"
        case "toggle_youtube":
            return try await toggleYouTube(params)
        case "toggle_muse_window":
            let win = ClaudeWindowState.shared
            if let open = boolValue(params["open"]) ?? boolValue(params["visible"]) {
                win.isVisible = open
            } else {
                win.isVisible.toggle()
            }
            return "نافذة Muse الآن \(win.isVisible ? "ظاهرة" : "مخفية"): " + win.frameDescription
        case "rename_library_item":
            return try renameLibraryItem(params)
        case "open_folder":
            return try openFolder(params)
        case "copy_connection_info":
            MCPServerManager.shared.copyConnectionInfo()
            return "نُسخت معلومات ربط Muse إلى حافظة عمر."
        default:
            break
        }

        // أي أداة MCP موجودة تُنفَّذ بنفس مسارها الأصلي.
        let tools = toolDefinitions().compactMap { $0["name"] as? String }
        if tools.contains(resolved) {
            guard ExecuteActionState.depth == 0 else {
                throw MCPToolError(message: "execute_action متداخل ممنوع.")
            }
            ExecuteActionState.depth += 1
            defer { ExecuteActionState.depth -= 1 }
            return try await callTool(name: resolved, args: params)
        }
        throw MCPToolError(message: "فعل غير معروف: \(raw)\n" + executeActionCatalog())
    }

    static func executeActionCatalog() -> String {
        let tools = toolDefinitions().compactMap { $0["name"] as? String }
            .filter { $0 != "execute_action" }
        var lines: [String] = []
        lines.append("execute_action {action, params}: نفّذ أي شيء بنداء واحد.")
        lines.append("أفعال واجهة: " + uiActionNames.joined(separator: ", "))
        lines.append("tap_toolbar {item, long_press?} items: "
            + ToolbarItemID.allCases.map(\.rawValue).joined(separator: ", ")
            + ", undo, redo")
        lines.append("tap_library {item}: trash, import, new_document, new_folder, "
            + "templates, muse, search, back, empty_trash")
        lines.append("rename_library_item {item_id|document_id|name, new_name}, "
            + "open_folder {folder_id|name|root:true}")
        lines.append("open_screen {screen}: " + screenNames.joined(separator: ", "))
        lines.append("open_settings {section}: " + settingsSections.joined(separator: ", "))
        lines.append("set_setting/toggle_setting/get_setting {key, value?} keys: "
            + settingSpecs.map(\.key).joined(separator: ", ")
            + ", writing_guides, edge_guides, center_guides, spacing_guides, "
            + "paper_style, orientation, split, muse_visible, window_minimized, "
            + "mcp_enabled, tool (أو مفتاح CivilBoard.* معروف)")
        lines.append("كل أدوات MCP (\(tools.count)) تعمل كـ action بنفس وسائطها في params: "
            + tools.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }

    /// أسماء بديلة شائعة لطلبات مفاجئة بصياغات مختلفة.
    private static let actionAliases: [String: String] = [
        "next_page": "tap_toolbar_next", "previous_page": "tap_toolbar_prev",
        "prev_page": "tap_toolbar_prev", "back_to_library": "open_screen_library",
        "go_home": "open_screen_library", "home": "open_screen_library",
        "youtube": "open_youtube", "find": "find_topic",
        "settings": "open_settings", "close": "close_sheet",
        "message": "show_message", "alert": "show_message",
        "actions": "list_actions", "get_actions": "list_actions"
    ]

    private static func normalizeAction(_ raw: String) -> String {
        var out = ""
        for ch in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch == " " || ch == "-" || ch == "." {
                out.append("_")
            } else if ch.isUppercase {
                if !out.isEmpty && !out.hasSuffix("_") { out.append("_") }
                out.append(contentsOf: ch.lowercased())
            } else {
                out.append(ch)
            }
        }
        while out.contains("__") {
            out = out.replacingOccurrences(of: "__", with: "_")
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    /// params قاموس، أو نص JSON، أو وسائط مسطّحة بجانب action.
    private static func actionParams(_ args: [String: Any]) -> [String: Any] {
        if let dict = args["params"] as? [String: Any] { return dict }
        if let dict = args["arguments"] as? [String: Any] { return dict }
        if let text = args["params"] as? String,
           let data = text.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return dict
        }
        var flat = args
        flat.removeValue(forKey: "action")
        flat.removeValue(forKey: "name")
        flat.removeValue(forKey: "tool")
        flat.removeValue(forKey: "params")
        return flat
    }

    // MARK: - Value coercion (JSON قد يرسل bool/رقم/نص)

    static func boolValue(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber,
           CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if let text = value as? String {
            switch text.lowercased() {
            case "true", "1", "on", "yes", "نعم": return true
            case "false", "0", "off", "no", "لا": return false
            default: return nil
            }
        }
        if let number = value as? NSNumber { return number.doubleValue != 0 }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.doubleValue
        }
        if let text = value as? String { return Double(text) }
        return nil
    }

    private static func textValue(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber,
           CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? "true" : "false"
        }
        if let number = doubleValue(value) {
            return number == number.rounded() ? String(Int(number)) : String(number)
        }
        return nil
    }
}

extension MCPTools {

    // MARK: - UI plumbing

    /// ينشر فعل واجهة للمحرر/المكتبة؛ بعد تنقّل بين الشاشتين ينتظر تركيب العرض.
    private static func postUI(kind: String, value: String,
                               longPress: Bool = false, navigated: Bool = false) {
        let info: [String: Any] = ["kind": kind, "value": value, "longPress": longPress]
        if navigated {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                NotificationCenter.default.post(name: .civilBoardUIControl,
                                                object: nil, userInfo: info)
            }
        } else {
            NotificationCenter.default.post(name: .civilBoardUIControl,
                                            object: nil, userInfo: info)
        }
    }

    /// يفتح الملف الحالي في المحرر إن كنا في المكتبة. true = حدث تنقّل.
    private static func ensureEditor() throws -> Bool {
        if MCPBridge.shared.currentScreen == "editor" { return false }
        guard let session = MCPBridge.shared.session,
              let id = session.activeDocumentID ?? session.documents.first?.id,
              let open = MCPBridge.shared.openDocumentHandler else {
            throw MCPToolError(message: "لا ملف لفتحه في المحرر؛ أنشئ ملفاً أولاً (create_document).")
        }
        open(id)
        return true
    }

    /// يرجع للمكتبة إن كنا في المحرر. true = حدث تنقّل.
    private static func ensureLibrary() -> Bool {
        if MCPBridge.shared.currentScreen != "editor" { return false }
        MCPBridge.shared.closeDocumentHandler?()
        return true
    }

    private static func longPressFlag(_ params: [String: Any]) -> Bool {
        if let flag = boolValue(params["long_press"]) ?? boolValue(params["longPress"]) {
            return flag
        }
        let press = (stringArg(params, "press") ?? "").lowercased()
        return press == "long" || press == "long_press"
    }

    // MARK: - tap_toolbar / tap_library

    private static let toolbarAliases: [String: String] = [
        "audio": "audioRecord", "audio_record": "audioRecord", "mic": "audioRecord", "voice": "audioRecord",
        "mouse": "pointer", "page": "pages", "page_list": "pages",
        "record_video": "record", "video": "record", "photo": "camera",
        "shape": "shapes", "table": "tables", "selection": "select",
        "pencil": "pen", "marker": "highlighter", "previous": "prev",
        "handwriting_to_text": "handwriting"
    ]

    private static func tapToolbar(_ params: [String: Any]) throws -> String {
        let raw = stringArg(params, "item") ?? stringArg(params, "id")
            ?? stringArg(params, "name") ?? ""
        var item = raw.trimmingCharacters(in: .whitespaces)
        if ToolbarItemID(rawValue: item) == nil {
            item = toolbarAliases[normalizeAction(item)] ?? item
        }
        let valid = ToolbarItemID.allCases.map(\.rawValue) + ["undo", "redo"]
        guard valid.contains(item) else {
            throw MCPToolError(message: "item غير معروف: \(raw). المتاح: "
                + valid.joined(separator: ", "))
        }
        let navigated = try ensureEditor()
        let longPress = longPressFlag(params)
        postUI(kind: "toolbar", value: item, longPress: longPress, navigated: navigated)
        return "نُقر زر شريط الأدوات «\(item)»\(longPress ? " (ضغط مطوّل)" : "")"
            + (navigated ? " بعد فتح المحرر." : " أمام عمر.")
    }

    private static func tapLibrary(_ params: [String: Any]) throws -> String {
        let raw = stringArg(params, "item") ?? stringArg(params, "id")
            ?? stringArg(params, "name") ?? ""
        let aliases: [String: String] = [
            "import_pdf": "import", "file_importer": "import",
            "new_file": "new_document", "create_document": "new_document",
            "create_folder": "new_folder", "template": "templates",
            "chat": "muse", "window": "muse"
        ]
        var item = normalizeAction(raw)
        item = aliases[item] ?? item
        let valid = ["trash", "import", "new_document", "new_folder",
                     "templates", "muse", "search", "back", "empty_trash"]
        guard valid.contains(item) else {
            throw MCPToolError(message: "item غير معروف: \(raw). المتاح: "
                + valid.joined(separator: ", "))
        }
        let navigated = ensureLibrary()
        postUI(kind: "library", value: item, navigated: navigated)
        return "نُقر زر المكتبة «\(item)»" + (navigated ? " بعد الرجوع للمكتبة." : " أمام عمر.")
    }

    // MARK: - open_screen / open_settings

    private static func openScreen(_ params: [String: Any]) async throws -> String {
        let raw = stringArg(params, "screen") ?? stringArg(params, "name")
            ?? stringArg(params, "item") ?? ""
        let aliases: [String: String] = [
            "home": "library", "files": "library", "pages": "page_list",
            "pageList": "page_list", "deleted": "deleted_pages",
            "audio": "audio_clips", "voice_clips": "audio_clips",
            "shape_gallery": "shapes", "table_gallery": "tables",
            "photo_library": "photos", "gallery": "photos",
            "split": "split_options", "second_doc": "second_document",
            "template_picker": "templates", "template": "templates",
            "file_importer": "import", "import_pdf": "import",
            "chat": "muse", "window": "muse", "settings": "settings"
        ]
        var screen = normalizeAction(raw)
        screen = aliases[screen] ?? screen

        switch screen {
        case "library":
            let navigated = ensureLibrary()
            postUI(kind: "screen", value: "library", navigated: navigated)
            return "المكتبة أمام عمر الآن."
        case "trash", "templates", "import":
            let navigated = ensureLibrary()
            postUI(kind: "screen", value: screen, navigated: navigated)
            return "فُتحت شاشة \(screen) في المكتبة أمام عمر."
        case "youtube":
            return try await toggleYouTube(params, forceOpen: true)
        case "muse":
            let win = ClaudeWindowState.shared
            win.isVisible = true
            win.minimized = false
            return "نافذة Muse ظاهرة أمام عمر: " + win.frameDescription
        case "settings":
            return try openSettings(params)
        case "search":
            // البحث موجود في الشاشتين؛ يفتح في الشاشة الحالية بلا تنقّل.
            postUI(kind: "screen", value: "search")
            return "فُتح بحث المكتبة كاملة أمام عمر."
        case "editor", "page_list", "deleted_pages", "recordings",
             "audio_clips", "shapes", "tables", "photos", "camera",
             "split_options", "second_document":
            let navigated = try ensureEditor()
            postUI(kind: "screen", value: screen, navigated: navigated)
            return "فُتحت شاشة \(screen) في المحرر أمام عمر."
        default:
            throw MCPToolError(message: "screen غير معروفة: \(raw). المتاح: "
                + screenNames.joined(separator: ", "))
        }
    }

    private static func openSettings(_ params: [String: Any]) throws -> String {
        let raw = stringArg(params, "section") ?? stringArg(params, "name") ?? "page"
        let aliases: [String: String] = [
            "writing": "pen", "handwriting": "pen", "toolbar": "pen",
            "paper": "page", "margins": "page", "template": "page",
            "templates": "page", "mcp": "page", "custom_size": "page",
            "eraser": "highlighter"
        ]
        var section = normalizeAction(raw)
        section = aliases[section] ?? section
        guard ["pen", "highlighter", "page"].contains(section) else {
            throw MCPToolError(message: "section غير معروفة: \(raw). المتاح: "
                + settingsSections.joined(separator: ", "))
        }
        let navigated = try ensureEditor()
        postUI(kind: "settings", value: section, navigated: navigated)
        var note = "فُتحت إعدادات \(section) أمام عمر."
        if normalizeAction(raw) == "mcp" {
            note += " رابط «خادم MCP» داخل إعدادات الصفحة (لا فتح مباشر لقسمه)."
        }
        return note
    }

    private static func toggleYouTube(_ params: [String: Any],
                                      forceOpen: Bool = false) async throws -> String {
        if stringArg(params, "query") != nil || stringArg(params, "url") != nil {
            return try await callTool(name: "open_youtube", args: params)
        }
        let defaults = UserDefaults.standard
        let current = defaults.bool(forKey: "CivilBoard.YT.Open")
        let open = forceOpen ? true : (boolValue(params["open"]) ?? !current)
        defaults.set(open, forKey: "CivilBoard.YT.Open")
        return open ? "نافذة يوتيوب العائمة ظاهرة أمام عمر."
                    : "أُخفيت نافذة يوتيوب العائمة."
    }
}

extension MCPTools {

    // MARK: - Settings registry (مفاتيح مدققة في الكود)

    private static let settingSpecs: [ExecuteSettingSpec] = [
        ExecuteSettingSpec("handwriting", "CivilBoard.HandwritingEnabled", "bool", "false", notify: "handwriting"),
        ExecuteSettingSpec("finger_drawing", "CivilBoard.FingerDrawing", "bool", "false", notify: "fingerDrawing"),
        ExecuteSettingSpec("shape_recognition", "CivilBoard.ShapeRecognition", "bool", "false", notify: "shapeRecognition"),
        ExecuteSettingSpec("erase_highlighter", "CivilBoard.EraseHighlighterWithEraser", "bool", "true", notify: "eraseHighlighterWithEraser"),
        ExecuteSettingSpec("keyboard_arabic", "CivilBoard.KeyboardArabic", "bool", "true"),
        ExecuteSettingSpec("drag_margins", "CivilBoard.DragMargins", "bool", "false"),
        ExecuteSettingSpec("youtube_open", "CivilBoard.YT.Open", "bool", "false"),
        ExecuteSettingSpec("pen_width", "CivilBoard.PenWidth", "double", "0", range: 0.5...50),
        ExecuteSettingSpec("highlighter_width", "CivilBoard.HighlighterWidth", "double", "24", notify: "highlighterWidth", range: 8...60),
        ExecuteSettingSpec("page_zoom", "CivilBoard.PageZoom", "double", "1", range: 0.4...3),
        ExecuteSettingSpec("font_size", "CivilBoard.DefaultFontSize", "double", "12", range: 6...72),
        ExecuteSettingSpec("line_spacing", "CivilBoard.DefaultLineSpacing", "double", "1.5", range: 0.8...3),
        ExecuteSettingSpec("youtube_scale", "CivilBoard.YT.Scale", "double", "1", range: 0.3...3),
        ExecuteSettingSpec("youtube_offset_x", "CivilBoard.YT.OffsetX", "double", "0"),
        ExecuteSettingSpec("youtube_offset_y", "CivilBoard.YT.OffsetY", "double", "0"),
        ExecuteSettingSpec("youtube_time", "CivilBoard.YT.Time", "double", "0"),
        ExecuteSettingSpec("panel_tab", "CivilBoard.Claude.PanelTab", "int", "0", range: 0...1),
        ExecuteSettingSpec("pen_color", "CivilBoard.PenColorHex", "string", "#000000", notify: "penColorHex"),
        ExecuteSettingSpec("highlighter_color", "CivilBoard.HighlighterColorHex", "string", "#FFFF00", notify: "highlighterColorHex"),
        ExecuteSettingSpec("recognition_language", "CivilBoard.RecognitionLanguage", "string", "auto", notify: "recognitionLanguage"),
        ExecuteSettingSpec("theme", "CivilBoard.Theme", "string", "light"),
        ExecuteSettingSpec("youtube_url", "CivilBoard.YT.URL", "string", ""),
        ExecuteSettingSpec("thread_url", "CivilBoard.Claude.ThreadURL", "string", ""),
        ExecuteSettingSpec("toolbar_order", "CivilBoard.ToolbarOrder", "order",
                    "pages,split,record,audioRecord,camera,select,pen,highlighter,pointer,search,settings")
    ]

    private static let settingAliases: [String: String] = [
        "handwriting_enabled": "handwriting", "handwriting_to_text": "handwriting",
        "erase_highlighter_with_eraser": "erase_highlighter",
        "default_font_size": "font_size", "default_line_spacing": "line_spacing",
        "zoom": "page_zoom", "yt_open": "youtube_open",
        "muse_panel_tab": "panel_tab", "pen_color_hex": "pen_color",
        "highlighter_color_hex": "highlighter_color",
        "language": "recognition_language"
    ]

    private static func settingSpec(for rawKey: String) -> ExecuteSettingSpec? {
        if rawKey.hasPrefix("CivilBoard.") {
            // مفتاح خام معروف فقط؛ الرمز والمحادثة وحالة التنقل محظورة.
            return settingSpecs.first { $0.defaultsKey == rawKey }
        }
        let key = settingAliases[normalizeAction(rawKey)] ?? normalizeAction(rawKey)
        return settingSpecs.first { $0.key == key }
    }

    private static func settingText(_ spec: ExecuteSettingSpec) -> String {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: spec.defaultsKey) != nil else {
            return spec.fallback
        }
        switch spec.kind {
        case "bool": return defaults.bool(forKey: spec.defaultsKey) ? "true" : "false"
        case "int": return String(defaults.integer(forKey: spec.defaultsKey))
        case "double":
            let value = defaults.double(forKey: spec.defaultsKey)
            return value == value.rounded() ? String(Int(value)) : String(value)
        default: return defaults.string(forKey: spec.defaultsKey) ?? spec.fallback
        }
    }

    private static func getSetting(_ params: [String: Any]) throws -> String {
        let rawKey = stringArg(params, "key") ?? stringArg(params, "name") ?? ""
        if rawKey.isEmpty {
            let lines = settingSpecs.map { "\($0.key) = \(settingText($0))" }
            return "كل الإعدادات:\n" + lines.joined(separator: "\n")
        }
        if let special = specialSettingText(rawKey) { return special }
        guard let spec = settingSpec(for: rawKey) else {
            throw MCPToolError(message: unknownSettingMessage(rawKey))
        }
        return "\(spec.key) = \(settingText(spec)) (\(spec.defaultsKey))"
    }

    private static func unknownSettingMessage(_ rawKey: String) -> String {
        "إعداد غير معروف: \(rawKey). المتاح: "
            + settingSpecs.map(\.key).joined(separator: ", ")
            + ", writing_guides, edge_guides, center_guides, spacing_guides, "
            + "paper_style, orientation, split, muse_visible, window_minimized, "
            + "mcp_enabled, tool. المفاتيح الخام CivilBoard.* المعروفة فقط "
            + "(رمز MCP والمحادثة محظوران)."
    }

    private static func changeSetting(_ params: [String: Any],
                                      toggle: Bool) async throws -> String {
        let rawKey = stringArg(params, "key") ?? stringArg(params, "name") ?? ""
        guard !rawKey.isEmpty else {
            throw MCPToolError(message: "key مطلوب.\n" + unknownSettingMessage(rawKey))
        }
        if let result = try await changeSpecialSetting(rawKey, params: params, toggle: toggle) {
            return result
        }
        guard let spec = settingSpec(for: rawKey) else {
            throw MCPToolError(message: unknownSettingMessage(rawKey))
        }
        let defaults = UserDefaults.standard
        let newText: String
        switch spec.kind {
        case "bool":
            let current = settingText(spec) == "true"
            guard let value = toggle ? !current : boolValue(params["value"]) else {
                throw MCPToolError(message: "\(spec.key) يحتاج value true/false")
            }
            defaults.set(value, forKey: spec.defaultsKey)
            newText = value ? "true" : "false"
            notifySetting(spec, value: value)
        case "double", "int":
            guard !toggle, var value = doubleValue(params["value"]) else {
                throw MCPToolError(message: "\(spec.key) يحتاج value رقماً (لا تبديل للأرقام)")
            }
            if let range = spec.range {
                value = min(max(value, range.lowerBound), range.upperBound)
            }
            if spec.kind == "int" {
                defaults.set(Int(value), forKey: spec.defaultsKey)
                newText = String(Int(value))
            } else {
                defaults.set(value, forKey: spec.defaultsKey)
                newText = value == value.rounded() ? String(Int(value)) : String(value)
                notifySetting(spec, value: value)
            }
        case "order":
            guard !toggle else {
                throw MCPToolError(message: "toolbar_order لا يُبدَّل؛ أعطِ value قائمة ids")
            }
            let order = try toolbarOrderValue(params["value"])
            defaults.set(order.joined(separator: ","), forKey: spec.defaultsKey)
            newText = order.joined(separator: ",")
        default:
            guard !toggle, let value = textValue(params["value"]) else {
                throw MCPToolError(message: "\(spec.key) يحتاج value نصاً")
            }
            defaults.set(value, forKey: spec.defaultsKey)
            newText = value
            notifySetting(spec, value: value)
        }
        return "صار \(spec.key) = \(newText) وطُبّق حياً."
    }

    private static func notifySetting(_ spec: ExecuteSettingSpec, value: Any) {
        guard let notifyKey = spec.notifyKey else { return }
        NotificationCenter.default.post(name: .civilBoardSettingsControl,
                                        object: nil, userInfo: [notifyKey: value])
    }

    private static func toolbarOrderValue(_ value: Any?) throws -> [String] {
        var items: [String] = []
        if let list = value as? [Any] {
            items = list.compactMap { $0 as? String }
        } else if let text = value as? String {
            items = text.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
        }
        let valid = ToolbarItemID.allCases.map(\.rawValue)
        items = items.filter { valid.contains($0) }
        guard !items.isEmpty else {
            throw MCPToolError(message: "toolbar_order: قائمة من "
                + valid.joined(separator: ","))
        }
        for item in valid where !items.contains(item) && item != "prev" && item != "next" {
            items.append(item)
        }
        return items
    }
}

extension MCPTools {

    // MARK: - Special settings (ليست UserDefaults: صفحة/نافذة/خادم)

    private static func specialSettingText(_ rawKey: String) -> String? {
        switch normalizeAction(rawKey) {
        case "muse_visible", "window_visible":
            return "muse_visible = \(ClaudeWindowState.shared.isVisible)"
        case "window_minimized":
            return "window_minimized = \(ClaudeWindowState.shared.minimized)"
        case "mcp_enabled", "server_enabled":
            return "mcp_enabled = \(MCPServerManager.shared.isRunning)"
        case "writing_guides", "edge_guides", "center_guides", "spacing_guides":
            guard let session = MCPBridge.shared.session,
                  let doc = try? currentDocument(session) else { return nil }
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            return "writing_guides = \(page.showsWritingGuides), "
                + "edge_guides = \(page.guides.showEdgeGuides), "
                + "center_guides = \(page.guides.showCenterGuides), "
                + "spacing_guides = \(page.guides.showSpacingGuides)"
        default:
            return nil
        }
    }

    /// يعيد nil إن لم يكن المفتاح خاصاً فيكمل المسار العادي في السجل.
    private static func changeSpecialSetting(_ rawKey: String,
                                             params: [String: Any],
                                             toggle: Bool) async throws -> String? {
        let key = normalizeAction(rawKey)
        func flag(_ current: Bool) throws -> Bool {
            if toggle { return !current }
            guard let value = boolValue(params["value"]) else {
                throw MCPToolError(message: "\(key) يحتاج value true/false")
            }
            return value
        }
        switch key {
        case "writing_guides", "shows_writing_guides",
             "edge_guides", "center_guides", "spacing_guides":
            let argKey: [String: String] = [
                "writing_guides": "writingGuides",
                "shows_writing_guides": "writingGuides",
                "edge_guides": "edge", "center_guides": "center",
                "spacing_guides": "spacing"
            ]
            var current = false
            if toggle, let session = MCPBridge.shared.session,
               let doc = try? currentDocument(session) {
                let index = min(max(session.activePageIndex, 0),
                                max(doc.pages.count - 1, 0))
                let page = doc.pages[index]
                switch key {
                case "edge_guides": current = page.guides.showEdgeGuides
                case "center_guides": current = page.guides.showCenterGuides
                case "spacing_guides": current = page.guides.showSpacingGuides
                default: current = page.showsWritingGuides
                }
            }
            let value = try flag(current)
            let result = try await callTool(name: "set_page_guides",
                                            args: [argKey[key] ?? "writingGuides": value])
            return "\(key) = \(value). " + result
        case "paper_style", "background":
            guard let style = textValue(params["value"]) else {
                throw MCPToolError(message: "paper_style يحتاج value: lined/plain/grid/dotted/blank")
            }
            return try await callTool(name: "set_paper_style", args: ["style": style])
        case "orientation":
            guard let value = textValue(params["value"]) else {
                throw MCPToolError(message: "orientation يحتاج value: portrait/landscape/toggle")
            }
            return try await callTool(name: "set_orientation",
                                      args: ["orientation": value])
        case "split", "split_enabled":
            let value = try flag(false)
            return try await callTool(name: "set_split", args: ["enabled": value])
        case "tool", "current_tool":
            guard let value = textValue(params["value"]) else {
                throw MCPToolError(message: "tool يحتاج value: select/pen/highlighter/pointer/none")
            }
            return try await callTool(name: "set_tool", args: ["tool": value])
        case "muse_visible", "window_visible":
            let win = ClaudeWindowState.shared
            win.isVisible = try flag(win.isVisible)
            return "muse_visible = \(win.isVisible): " + win.frameDescription
        case "window_minimized":
            let win = ClaudeWindowState.shared
            let value = try flag(win.minimized)
            if value { win.minimize(animated: true) } else { win.restore(animated: true) }
            return "window_minimized = \(value): " + win.frameDescription
        case "mcp_enabled", "server_enabled":
            let manager = MCPServerManager.shared
            let value = try flag(manager.isRunning)
            if value {
                manager.start()
                return "mcp_enabled = true: خادم MCP والترحيل يعملان."
            }
            guard boolValue(params["confirm"]) == true else {
                throw MCPToolError(message: "إيقاف MCP يقطع هذا الربط نفسه؛ أعد بـ confirm=true إن قصدته فعلاً.")
            }
            manager.stop()
            return "mcp_enabled = false: أُوقف الخادم والترحيل."
        default:
            return nil
        }
    }
}


extension MCPTools {

    // MARK: - Library item actions (كانت بالضغط المطوّل/السحب فقط)

    private static func resolveLibraryItem(_ params: [String: Any]) throws -> LibraryItem {
        guard let library = MCPBridge.shared.library else {
            throw MCPToolError(message: "المكتبة غير مسجلة بعد؛ افتح التطبيق في الواجهة.")
        }
        if let raw = stringArg(params, "item_id") ?? stringArg(params, "folder_id"),
           let id = UUID(uuidString: raw), let item = library.item(id) {
            return item
        }
        if let raw = stringArg(params, "document_id"),
           let id = UUID(uuidString: raw),
           let item = library.item(forDocumentID: id) {
            return item
        }
        if let name = stringArg(params, "name"),
           let item = library.items.first(where: {
               !$0.isDeleted && $0.name == name
           }) {
            return item
        }
        throw MCPToolError(message: "أعطِ item_id أو document_id أو name مطابقاً لعنصر في المكتبة (list_library).")
    }

    private static func renameLibraryItem(_ params: [String: Any]) throws -> String {
        guard let library = MCPBridge.shared.library else {
            throw MCPToolError(message: "المكتبة غير مسجلة بعد؛ افتح التطبيق في الواجهة.")
        }
        let item = try resolveLibraryItem(params)
        let newName = stringArg(params, "new_name") ?? stringArg(params, "to") ?? ""
        guard !newName.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw MCPToolError(message: "rename_library_item يحتاج new_name")
        }
        do {
            try library.rename(item.id, to: newName)
        } catch {
            throw MCPToolError(message: "تعذّرت إعادة التسمية: \(error.localizedDescription)")
        }
        if let documentID = item.documentID {
            MCPBridge.shared.session?.renameDocument(id: documentID, name: newName)
        }
        return "أُعيدت تسمية «\(item.name)» إلى «\(newName)» في المكتبة."
    }

    private static func openFolder(_ params: [String: Any]) throws -> String {
        let navigated = ensureLibrary()
        if boolValue(params["root"]) == true
            || (stringArg(params, "name") ?? "") == "root" {
            postUI(kind: "library", value: "folder:root", navigated: navigated)
            return "جذر المكتبة أمام عمر."
        }
        let item = try resolveLibraryItem(params)
        guard item.isFolder else {
            throw MCPToolError(message: "«\(item.name)» ليس مجلداً.")
        }
        postUI(kind: "library", value: "folder:\(item.id.uuidString)",
               navigated: navigated)
        return "فُتح مجلد «\(item.name)» أمام عمر."
    }
}
