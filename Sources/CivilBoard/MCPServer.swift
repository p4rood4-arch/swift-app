import SwiftUI
import UIKit
import Network
import CryptoKit
import PencilKit
import WebKit
import Vision

// MARK: - MCP bridge (ربط خادم MCP بحالة التطبيق الحية)

/// جسر صغير تسجّل فيه الواجهة نفسها حتى تصل أدوات MCP إلى الجلسة الحالية.
@MainActor
final class MCPBridge {
    static let shared = MCPBridge()
    weak var session: EditorSession?
    /// يفتح مستنداً في المحرر (يضبطه ContentView).
    var openDocumentHandler: ((UUID) -> Void)?
    private init() {}
}

struct MCPToolError: Error {
    let message: String
}

// MARK: - Muse pointer (مؤشر Muse يشير إلى النص أثناء الشرح)

/// حالة مؤشر Muse: مستطيلات بإحداثيات الصفحة (نقاط الصفحة قبل scaleEffect العرض).
@MainActor
final class ClaudePointerState: ObservableObject {
    static let shared = ClaudePointerState()
    @Published private(set) var rects: [CGRect] = []
    @Published private(set) var label: String?
    @Published private(set) var documentID: UUID?
    @Published private(set) var pageIndex: Int = -1
    @Published private(set) var persistent = false
    private var showID = UUID()
    private init() {}

    func show(rects: [CGRect], label: String?, documentID: UUID, pageIndex: Int,
              persistent: Bool, seconds: Double) {
        let id = UUID()
        showID = id
        self.rects = rects
        self.label = label
        self.documentID = documentID
        self.pageIndex = pageIndex
        self.persistent = persistent
        if !persistent {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0.5) * 1_000_000_000))
                if self.showID == id { self.clear() }
            }
        }
    }

    func clear() {
        showID = UUID()
        rects = []
        label = nil
        documentID = nil
        pageIndex = -1
        persistent = false
    }
}

/// طبقة المؤشر: تظليل نابض فوق النص + سهم ماوس متحرك + فقاعة شرح اختيارية.
/// تُرسم داخل إحداثيات الصفحة نفسها، فيكبّرها scaleEffect العرض مع الصفحة تلقائياً.
struct ClaudePointerOverlay: View {
    @ObservedObject private var state = ClaudePointerState.shared
    let documentID: UUID
    let pageIndex: Int
    let pageSize: BoardPageSize
    @State private var pulse = false

    var body: some View {
        Group {
            if state.documentID == documentID, state.pageIndex == pageIndex, !state.rects.isEmpty {
                ZStack {
                    ForEach(Array(state.rects.enumerated()), id: \.offset) { _, rect in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.yellow.opacity(pulse ? 0.45 : 0.25))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.orange, lineWidth: pulse ? 2.5 : 1.5)
                            )
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                    if let first = state.rects.first {
                        // حلقة نابضة عند رأس السهم
                        Circle()
                            .stroke(Color.orange.opacity(pulse ? 0.9 : 0.3), lineWidth: 2)
                            .frame(width: pulse ? 34 : 18, height: pulse ? 34 : 18)
                            .position(x: first.minX, y: first.minY)
                        // سهم الماوس يشير إلى بداية النص ويتحرك ذهاباً وإياباً
                        Image(systemName: "cursorarrow.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(Color.white)
                            .shadow(color: .black.opacity(0.55), radius: 2, x: 1, y: 1)
                            .overlay(
                                Image(systemName: "cursorarrow")
                                    .font(.system(size: 30))
                                    .foregroundStyle(Color.black)
                            )
                            .rotationEffect(.degrees(-8))
                            .position(x: first.minX - 6 + (pulse ? 7 : 0),
                                      y: first.minY + 14 + (pulse ? 5 : 0))
                        if let label = state.label, !label.isEmpty {
                            Text(label)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.orange))
                                .shadow(radius: 3)
                                .position(x: min(max(first.midX, 70), max(pageSize.width - 70, 70)),
                                          y: max(first.minY - 22, 16))
                                .environment(\.layoutDirection, .rightToLeft)
                        }
                    }
                }
                .frame(width: pageSize.width, height: pageSize.height)
                .allowsHitTesting(false)
                .onAppear {
                    pulse = false
                    withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                }
                .onChange(of: state.rects) { _, _ in
                    pulse = false
                    withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                }
            }
        }
    }
}

// MARK: - MCP server manager (خادم HTTP داخل التطبيق)

@MainActor
final class MCPServerManager: ObservableObject {
    static let shared = MCPServerManager()
    static let port: UInt16 = 8765

    @Published private(set) var isRunning = false
    @Published private(set) var statusMessage = "الخادم متوقف"
    @Published private(set) var token: String

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "CivilBoard.MCPServer")
    private static let tokenKey = "CivilBoard.MCP.Token"
    private static let enabledKey = "CivilBoard.MCP.Enabled"

    private init() {
        if let saved = UserDefaults.standard.string(forKey: Self.tokenKey), !saved.isEmpty {
            token = saved
        } else {
            token = Self.makeToken()
            UserDefaults.standard.set(token, forKey: Self.tokenKey)
        }
    }

    private static func makeToken() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    func regenerateToken() {
        token = Self.makeToken()
        UserDefaults.standard.set(token, forKey: Self.tokenKey)
        if isRunning { MuseRelayManager.shared.restart() }
    }

    var localAddress: String {
        "http://\(Self.localIPAddress() ?? "localhost"):\(Self.port)/mcp"
    }

    /// نص واحد جاهز للصق عند Muse في أول ربط: العنوان + الرمز + طريقة المصادقة.
    var connectionInfo: String {
        let relay = MuseRelayManager.shared
        return """
        CivilBoard MCP (ربط تلقائي بلا نفق)
        Token: \(token)
        Relay: ntfy.envs.net
        Command topic (Muse -> app): \(relay.commandTopic)
        Event topic (app -> Muse): \(relay.eventTopic)
        Publish commands: POST https://ntfy.envs.net/\(relay.commandTopic) body JSON {"kind":"tool","id":"1","name":"get_current_page","arguments":{}}
        Chat to Omar: {"kind":"chat","from":"muse","text":"..."}
        Listen results/chat: GET https://ntfy.envs.net/\(relay.eventTopic)/json
        Local MCP URL: \(localAddress)
        Authorization: Bearer \(token)
        ملاحظة: الربط التلقائي يعمل بلا نفق ما دام التطبيق مفتوحاً في المقدمة. لا تشارك الرمز؛ الموضوعات مشتقة منه سراً.
        """
    }

    func copyConnectionInfo() {
        UIPasteboard.general.string = connectionInfo
    }

    /// تشغيل تلقائي عند فتح التطبيق إن كان عمر قد فعّل الخادم من قبل.
    /// الرمز ثابت محفوظ ولا يتغير إلا بزر «إنشاء رمز جديد».
    func startIfPreviouslyEnabled() {
        if UserDefaults.standard.bool(forKey: Self.enabledKey) { start() }
    }

    func start() {
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        MuseRelayManager.shared.start()
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let newListener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: Self.port)!)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.statusMessage = "الخادم يعمل على المنفذ \(Self.port)"
                    case .failed(let error):
                        self.isRunning = false
                        self.statusMessage = "فشل تشغيل الخادم: \(error.localizedDescription)"
                        self.listener = nil
                    case .cancelled:
                        self.isRunning = false
                        self.statusMessage = "الخادم متوقف"
                    default:
                        break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener = newListener
            newListener.start(queue: queue)
        } catch {
            statusMessage = "فشل تشغيل الخادم: \(error.localizedDescription)"
        }
    }

    func stop() {
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        MuseRelayManager.shared.stop()
        listener?.cancel()
        listener = nil
        isRunning = false
        statusMessage = "الخادم متوقف"
    }

    // MARK: HTTP handling

    private nonisolated func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private nonisolated func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > 2_000_000 {
                self.respond(on: connection, status: 413, body: Data("{\"error\":\"too large\"}".utf8))
                return
            }
            if let request = Self.parseRequest(buffer) {
                self.process(request, on: connection)
                return
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: buffer)
        }
    }

    struct HTTPRequest {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    /// يعيد nil إن لم يكتمل الطلب بعد (رأس أو جسم ناقص).
    private nonisolated static func parseRequest(_ data: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else { return nil }
        let headerData = data.subdata(in: data.startIndex..<headerRange.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let bodyStart = headerRange.upperBound
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard data.count - bodyStart >= contentLength else { return nil }
        let body = contentLength > 0 ? data.subdata(in: bodyStart..<(bodyStart + contentLength)) : Data()
        return HTTPRequest(method: String(parts[0]), path: String(parts[1]), headers: headers, body: body)
    }

    private nonisolated func process(_ request: HTTPRequest, on connection: NWConnection) {
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        if request.method == "GET", path == "/" || path == "/health" {
            let body = Self.jsonData(["name": "CivilBoard", "status": "ok", "mcp": "/mcp"])
            respond(on: connection, status: 200, body: body)
            return
        }
        guard path == "/mcp" else {
            respond(on: connection, status: 404, body: Self.jsonData(["error": "not found"]))
            return
        }
        guard request.method == "POST" else {
            respond(on: connection, status: 405, body: Self.jsonData(["error": "method not allowed"]))
            return
        }
        Task { @MainActor in
            let expected = "Bearer \(self.token)"
            guard request.headers["authorization"] == expected else {
                self.respond(on: connection, status: 401, body: Self.jsonData(["error": "unauthorized"]))
                return
            }
            let (status, body) = await MCPTools.handleRPC(request.body)
            self.respond(on: connection, status: status, body: body)
        }
    }

    private nonisolated func respond(on connection: NWConnection, status: Int, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 202: reason = "Accepted"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 413: reason = "Payload Too Large"
        default: reason = "Error"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated static func jsonData(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
    }

    /// عنوان IP المحلي (Wi-Fi) لعرضه على عمر.
    nonisolated static func localIPAddress() -> String? {
        var address: String?
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            if let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                                   &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        address = String(cString: hostname)
                    }
                }
            }
            pointer = interface.ifa_next
        }
        return address
    }
}

// MARK: - MCP JSON-RPC + tools

@MainActor
enum MCPTools {

    static func handleRPC(_ body: Data) async -> (Int, Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return (200, errorResponse(id: NSNull(), code: -32700, message: "Parse error"))
        }
        let id = object["id"] ?? NSNull()
        let method = object["method"] as? String ?? ""
        let params = object["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": "2024-11-05",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "CivilBoard", "version": "1.0.0"]
            ]
            return (200, resultResponse(id: id, result: result))
        case "notifications/initialized", "notifications/cancelled":
            return (202, Data())
        case "ping":
            return (200, resultResponse(id: id, result: [String: Any]()))
        case "tools/list":
            return (200, resultResponse(id: id, result: ["tools": toolDefinitions()]))
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                let text = try await callTool(name: name, args: arguments)
                let result: [String: Any] = [
                    "content": [["type": "text", "text": text]],
                    "isError": false
                ]
                return (200, resultResponse(id: id, result: result))
            } catch let error as MCPToolError {
                let result: [String: Any] = [
                    "content": [["type": "text", "text": error.message]],
                    "isError": true
                ]
                return (200, resultResponse(id: id, result: result))
            } catch {
                return (200, errorResponse(id: id, code: -32603, message: error.localizedDescription))
            }
        default:
            if object["id"] == nil { return (202, Data()) }
            return (200, errorResponse(id: id, code: -32601, message: "Method not found: \(method)"))
        }
    }

    private static func resultResponse(id: Any, result: [String: Any]) -> Data {
        MCPServerManager.jsonData(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func errorResponse(id: Any, code: Int, message: String) -> Data {
        MCPServerManager.jsonData(["jsonrpc": "2.0", "id": id,
                                   "error": ["code": code, "message": message]])
    }

    private static func schema(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
        var dict: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { dict["required"] = required }
        return dict
    }

    private static func prop(_ type: String, _ description: String) -> [String: Any] {
        ["type": type, "description": description]
    }

    static func toolDefinitions() -> [[String: Any]] {
        let shapeKinds = BoardShapeKind.allCases.map(\.rawValue).joined(separator: ", ")
        return [
            ["name": "get_current_page",
             "description": "Current document name, page index/count, typed text, table cells and cached handwriting OCR of the open page.",
             "inputSchema": schema([:])],
            ["name": "get_document_text",
             "description": "Typed text of all pages of the current document (or document_id).",
             "inputSchema": schema(["document_id": prop("string", "Optional document UUID")])],
            ["name": "list_documents",
             "description": "List all documents with id, name and page count.",
             "inputSchema": schema([:])],
            ["name": "ocr_current_page",
             "description": "OCR the FULL current page as rendered (PDF/image background printed text, imported images, handwriting, tables/shapes, typed text) with Vision, Arabic + English, in reading order.",
             "inputSchema": schema([:])],
            ["name": "ocr_document",
             "description": "OCR every page of the current document (or document_id) as rendered, Arabic + English. Optional max_pages (default 30).",
             "inputSchema": schema([
                "document_id": prop("string", "Optional document UUID"),
                "max_pages": prop("integer", "Optional page cap, default 30")
             ])],
            ["name": "insert_text",
             "description": "Append formatted text to the current page body. Optional colorHex (#RRGGBB), fontSize, bold, italic.",
             "inputSchema": schema([
                "text": prop("string", "Text to insert"),
                "colorHex": prop("string", "Optional hex color like #FF0000"),
                "fontSize": prop("number", "Optional font size, default 12"),
                "bold": prop("boolean", "Optional bold"),
                "italic": prop("boolean", "Optional italic")
             ], required: ["text"])],
            ["name": "set_text_style",
             "description": "Apply style (colorHex, fontSize, bold, italic, underline) to text matching 'find' on current page, or whole body if find omitted.",
             "inputSchema": schema([
                "find": prop("string", "Optional substring to style"),
                "colorHex": prop("string", "Optional hex color"),
                "fontSize": prop("number", "Optional font size"),
                "bold": prop("boolean", "Optional bold"),
                "italic": prop("boolean", "Optional italic"),
                "underline": prop("boolean", "Optional underline")
             ])],
            ["name": "add_shape",
             "description": "Add a geometric shape to current page. kind one of: \(shapeKinds). Optional strokeHex/fillHex.",
             "inputSchema": schema([
                "kind": prop("string", "Shape kind"),
                "strokeHex": prop("string", "Optional stroke hex color"),
                "fillHex": prop("string", "Optional fill hex color")
             ], required: ["kind"])],
            ["name": "add_table",
             "description": "Add a real table to current page. style: 0 header shaded, 1 alternating rows, 2 header+column, 3 plain. Optional cells as array of rows of strings, fontSize, lineSpacing, textColorHex.",
             "inputSchema": schema([
                "rows": prop("integer", "Row count"),
                "columns": prop("integer", "Column count"),
                "style": prop("integer", "Style 0-3"),
                "cells": ["type": "array", "description": "Optional rows of cell strings",
                          "items": ["type": "array", "items": ["type": "string"]]],
                "fontSize": prop("number", "Optional font size, default 12"),
                "lineSpacing": prop("number", "Optional line spacing, default 1.5"),
                "textColorHex": prop("string", "Optional text hex color")
             ])],
            ["name": "open_youtube",
             "description": "Open floating YouTube window with a search query or a youtube url.",
             "inputSchema": schema([
                "query": prop("string", "Search query"),
                "url": prop("string", "YouTube URL")
             ])],
            ["name": "goto_page",
             "description": "Go to a page (1-based) in current document, optionally opening document_id first.",
             "inputSchema": schema([
                "page": prop("integer", "Page number, 1-based"),
                "document_id": prop("string", "Optional document UUID")
             ], required: ["page"])],
            ["name": "add_page",
             "description": "Add a new page after the current page and go to it.",
             "inputSchema": schema([:])],
            ["name": "point_at_text",
             "description": "Point an animated mouse-pointer arrow + pulsing highlight at text on the current page (found via full-page OCR with bounding boxes; Arabic diacritics-insensitive) while explaining it. Auto-hides after 'seconds' (default 6). Optional 'label' bubble above the text.",
             "inputSchema": schema([
                "text": prop("string", "Substring of the text to point at, as it appears on the page"),
                "seconds": prop("number", "Optional display duration in seconds, default 6"),
                "label": prop("string", "Optional short label bubble shown above the text")
             ], required: ["text"])],
            ["name": "highlight_text",
             "description": "Same as point_at_text but the pointer + highlight stay until clear_pointer is called.",
             "inputSchema": schema([
                "text": prop("string", "Substring of the text to highlight"),
                "label": prop("string", "Optional short label bubble shown above the text")
             ], required: ["text"])],
            ["name": "clear_pointer",
             "description": "Hide Muse's mouse pointer and highlight from the page.",
             "inputSchema": schema([:])]
        ]
    }

    // MARK: Tool implementations

    private static func session() throws -> EditorSession {
        guard let session = MCPBridge.shared.session else {
            throw MCPToolError(message: "التطبيق لم يسجّل جلسته بعد؛ افتح التطبيق في الواجهة.")
        }
        return session
    }

    private static func currentDocument(_ session: EditorSession) throws -> BoardDocument {
        if let id = session.activeDocumentID, let doc = session.document(id) { return doc }
        guard let doc = session.documents.first else {
            throw MCPToolError(message: "لا توجد ملفات.")
        }
        return doc
    }

    private static func pageText(_ page: BoardPageData) -> String {
        var parts = page.extras.texts.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for table in page.extras.tables {
            let rows = table.cells.map { $0.joined(separator: " | ") }
            parts.append("[جدول]\n" + rows.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n")
    }

    private static func stringArg(_ args: [String: Any], _ key: String) -> String? {
        args[key] as? String
    }

    private static func intArg(_ args: [String: Any], _ key: String) -> Int? {
        if let value = args[key] as? Int { return value }
        if let value = args[key] as? Double { return Int(value) }
        if let value = args[key] as? String { return Int(value) }
        return nil
    }

    private static func doubleArg(_ args: [String: Any], _ key: String) -> Double? {
        if let value = args[key] as? Double { return value }
        if let value = args[key] as? Int { return Double(value) }
        if let value = args[key] as? String { return Double(value) }
        return nil
    }

    private static func boolArg(_ args: [String: Any], _ key: String) -> Bool? {
        args[key] as? Bool
    }

    // MARK: Full-page OCR (مطبوع/PDF/صور/خط يد)

    private static var ocrCache: [String: String] = [:]

    private static func ocrCacheKey(document: BoardDocument, pageIndex: Int) -> String {
        let page = document.pages[pageIndex]
        var hasher = Hasher()
        hasher.combine(page.drawingData.count)
        hasher.combine(page.background.imageData?.count ?? 0)
        hasher.combine(page.extras.images.count)
        hasher.combine(page.extras.tables.count)
        hasher.combine(page.extras.shapes.count)
        hasher.combine(pageText(page))
        return "\(document.id.uuidString)|\(pageIndex)|\(hasher.finalize())"
    }

    /// يرسم الصفحة كاملة بدقة 3x ثم يقرأ كل نصها بـ Vision (عربي + إنجليزي) بترتيب القراءة.
    private static func ocrPage(session: EditorSession, document: BoardDocument, pageIndex: Int) async -> String {
        let key = ocrCacheKey(document: document, pageIndex: pageIndex)
        if let cached = ocrCache[key] { return cached }
        guard let image = session.renderPageImage(documentID: document.id, pageIndex: pageIndex, scale: 3),
              let cgImage = image.cgImage else { return "" }
        let text = await recogniseText(in: cgImage)
        if ocrCache.count > 200 { ocrCache.removeAll() }
        ocrCache[key] = text
        return text
    }

    private final class OCRResumeBox {
        private let lock = NSLock()
        private var resumed = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            return true
        }
    }

    nonisolated private static func recogniseText(in cgImage: CGImage) async -> String {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        var languages: [String] = []
        for wanted in ["ar-SA", "en-US"] {
            if let match = supported.first(where: { $0.lowercased() == wanted.lowercased() })
                ?? supported.first(where: { $0.lowercased().hasPrefix(String(wanted.prefix(2))) }) {
                if !languages.contains(match) { languages.append(match) }
            }
        }
        if languages.isEmpty { languages = ["en-US"] }

        return await withCheckedContinuation { continuation in
            let box = OCRResumeBox()
            let request = VNRecognizeTextRequest { request, _ in
                guard box.claim() else { return }
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                continuation.resume(returning: readingOrderText(observations))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = languages
            request.minimumTextHeight = 0
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            let safeHandler = UncheckedSendable(value: handler)
            let safeRequest = UncheckedSendable(value: request)
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try safeHandler.value.perform([safeRequest.value])
                } catch {
                    if box.claim() { continuation.resume(returning: "") }
                }
            }
        }
    }

    /// ترتيب القراءة: من الأعلى إلى الأسفل، وداخل السطر الواحد من اليمين لليسار إن كان عربياً.
    nonisolated private static func readingOrderText(_ observations: [VNRecognizedTextObservation]) -> String {
        struct Line { let text: String; let midY: CGFloat; let minX: CGFloat }
        let lines: [Line] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return Line(text: text, midY: observation.boundingBox.midY, minX: observation.boundingBox.minX)
        }
        guard !lines.isEmpty else { return "" }
        let sorted = lines.sorted { $0.midY > $1.midY }
        var rows: [[Line]] = []
        for line in sorted {
            if let last = rows.last, let first = last.first, abs(first.midY - line.midY) < 0.012 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in
            let isArabic = row.contains { $0.text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }
            let ordered = row.sorted { isArabic ? $0.minX > $1.minX : $0.minX < $1.minX }
            return ordered.map(\.text).joined(separator: " ")
        }.joined(separator: "\n")
    }

    // MARK: Pointer OCR (سطور OCR مع صناديقها للإشارة بالماوس)

    struct OCRLineBox {
        let text: String
        /// صندوق Vision المطبّع (الأصل أسفل-يسار).
        let box: CGRect
    }

    nonisolated private static func recogniseLines(in cgImage: CGImage) async -> [OCRLineBox] {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        var languages: [String] = []
        for wanted in ["ar-SA", "en-US"] {
            if let match = supported.first(where: { $0.lowercased() == wanted.lowercased() })
                ?? supported.first(where: { $0.lowercased().hasPrefix(String(wanted.prefix(2))) }) {
                if !languages.contains(match) { languages.append(match) }
            }
        }
        if languages.isEmpty { languages = ["en-US"] }
        return await withCheckedContinuation { continuation in
            let box = OCRResumeBox()
            let request = VNRecognizeTextRequest { request, _ in
                guard box.claim() else { return }
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let lines: [OCRLineBox] = observations.compactMap { observation in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    let text = candidate.string.trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { return nil }
                    return OCRLineBox(text: text, box: observation.boundingBox)
                }.sorted { $0.box.midY > $1.box.midY }
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = languages
            request.minimumTextHeight = 0
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            let safeHandler = UncheckedSendable(value: handler)
            let safeRequest = UncheckedSendable(value: request)
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try safeHandler.value.perform([safeRequest.value])
                } catch {
                    if box.claim() { continuation.resume(returning: []) }
                }
            }
        }
    }

    /// تطبيع للمطابقة: حذف التشكيل والتطويل، توحيد الألف والياء والتاء، حذف الترقيم.
    nonisolated private static func normalizeForMatch(_ input: String) -> String {
        var scalars: [UnicodeScalar] = []
        for scalar in input.unicodeScalars {
            let value = scalar.value
            if (0x064B...0x0652).contains(value) || value == 0x0670 || value == 0x0640 { continue }
            switch value {
            case 0x0622, 0x0623, 0x0625, 0x0671: scalars.append("ا")
            case 0x0649: scalars.append("ي")
            case 0x0629: scalars.append("ه")
            case 0x0624: scalars.append("و")
            case 0x0626: scalars.append("ي")
            default: scalars.append(scalar)
            }
        }
        let cleaned = String(String.UnicodeScalarView(scalars)).lowercased()
        let words = cleaned.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return words.joined(separator: " ")
    }

    private static func pointAtText(session: EditorSession, args: [String: Any],
                                    persistent: Bool) async throws -> String {
        guard let query = stringArg(args, "text")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
            throw MCPToolError(message: "الوسيط text مطلوب (جزء من النص المراد الإشارة إليه).")
        }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        guard let image = session.renderPageImage(documentID: doc.id, pageIndex: index, scale: 3),
              let cgImage = image.cgImage else {
            throw MCPToolError(message: "تعذّر رسم الصفحة للإشارة إليها.")
        }
        let lines = await recogniseLines(in: cgImage)
        let normalizedQuery = normalizeForMatch(query)
        let queryWords = Set(normalizedQuery.split(separator: " ").map(String.init))

        var matched = lines.filter { normalizeForMatch($0.text).contains(normalizedQuery) }
        if matched.isEmpty, !queryWords.isEmpty {
            // أفضل تطابق بتداخل الكلمات (نصف كلمات البحث على الأقل في سطر واحد)
            let scored: [(line: OCRLineBox, score: Double)] = lines.map { line in
                let lineWords = Set(normalizeForMatch(line.text).split(separator: " ").map(String.init))
                let overlap = queryWords.intersection(lineWords).count
                return (line, Double(overlap) / Double(queryWords.count))
            }.filter { $0.score >= 0.5 }
            if let best = scored.map(\.score).max() {
                matched = scored.filter { $0.score == best }.map(\.line)
            }
        }
        guard !matched.isEmpty else {
            let available = lines.prefix(40).map(\.text).joined(separator: "\n")
            throw MCPToolError(message: "لم أجد «\(query)» في صفحة \(index + 1). سطور OCR المتاحة:\n"
                + (available.isEmpty ? "(لا نص مقروءاً في الصفحة)" : available))
        }
        let width = page.pageSize.width
        let height = page.pageSize.height
        let rects: [CGRect] = matched.prefix(6).map { line in
            let box = line.box
            return CGRect(x: box.minX * width - 4,
                          y: (1 - box.maxY) * height - 3,
                          width: box.width * width + 8,
                          height: box.height * height + 6)
        }
        let seconds = min(max(doubleArg(args, "seconds") ?? 6, 1), 60)
        ClaudePointerState.shared.show(rects: rects,
                                       label: stringArg(args, "label"),
                                       documentID: doc.id, pageIndex: index,
                                       persistent: persistent, seconds: seconds)
        let matchedText = matched.prefix(6).map(\.text).joined(separator: " / ")
        return persistent
            ? "ظلّلت وأشرت بالماوس إلى: «\(matchedText)» في صفحة \(index + 1) (يبقى حتى clear_pointer)."
            : "أشرت بالماوس إلى: «\(matchedText)» في صفحة \(index + 1) لمدة \(Int(seconds)) ثوانٍ."
    }

    static func callTool(name: String, args: [String: Any]) async throws -> String {
        let session = try session()
        switch name {
        case "list_documents":
            let lines = session.documents.map { "\($0.id.uuidString) | \($0.name) | صفحات: \($0.pages.count)" }
            return lines.isEmpty ? "لا توجد ملفات." : lines.joined(separator: "\n")

        case "get_current_page":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            var out = "الملف: \(doc.name)\nالصفحة: \(index + 1) من \(doc.pages.count)\nالنص المكتوب:\n\(pageText(page))"
            if let ocr = page.recognizedHandwritingText, !ocr.isEmpty {
                out += "\nخط اليد (OCR محفوظ):\n\(ocr)"
            }
            out += "\nأشكال: \(page.extras.shapes.count)، جداول: \(page.extras.tables.count)، صور: \(page.extras.images.count)"
            if pageText(page).isEmpty {
                out += "\nملاحظة: لا نص مكتوباً داخل التطبيق؛ قد تحتوي الصفحة نصاً مطبوعاً (PDF/صورة/خط يد) يُقرأ بأداة ocr_current_page."
            }
            return out

        case "get_document_text":
            let doc: BoardDocument
            if let idString = stringArg(args, "document_id"), let uuid = UUID(uuidString: idString),
               let found = session.document(uuid) {
                doc = found
            } else {
                doc = try currentDocument(session)
            }
            var out = "الملف: \(doc.name) (\(doc.pages.count) صفحة)"
            for (index, page) in doc.pages.enumerated() {
                out += "\n\n--- صفحة \(index + 1) ---\n\(pageText(page))"
                if let ocr = page.recognizedHandwritingText, !ocr.isEmpty {
                    out += "\n[خط يد OCR] \(ocr)"
                }
            }
            return out

        case "ocr_current_page":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            var out = "الملف: \(doc.name) — صفحة \(index + 1) من \(doc.pages.count)"
            let typed = pageText(page)
            if !typed.isEmpty { out += "\nالنص المكتوب داخل التطبيق:\n\(typed)" }
            let recognised = await ocrPage(session: session, document: doc, pageIndex: index)
            out += "\nنص الصفحة كاملة (OCR: مطبوع/PDF/صور/خط يد):\n"
                + (recognised.isEmpty ? "لم يُتعرَّف على نص واضح في الصفحة." : recognised)
            return out

        case "ocr_document":
            let doc: BoardDocument
            if let idString = stringArg(args, "document_id"), let uuid = UUID(uuidString: idString),
               let found = session.document(uuid) {
                doc = found
            } else {
                doc = try currentDocument(session)
            }
            let cap = min(max(intArg(args, "max_pages") ?? 30, 1), 100)
            let pageCount = min(doc.pages.count, cap)
            var out = "الملف: \(doc.name) (\(doc.pages.count) صفحة، OCR لأول \(pageCount))"
            for index in 0..<pageCount {
                let typed = pageText(doc.pages[index])
                let recognised = await ocrPage(session: session, document: doc, pageIndex: index)
                out += "\n\n--- صفحة \(index + 1) ---"
                if !typed.isEmpty { out += "\n[مكتوب داخل التطبيق]\n\(typed)" }
                out += "\n[OCR الصفحة كاملة]\n" + (recognised.isEmpty ? "لم يُتعرَّف على نص واضح." : recognised)
            }
            if doc.pages.count > pageCount {
                out += "\n\n(توقّف عند \(pageCount) صفحة؛ زد max_pages لبقية الصفحات.)"
            }
            return out

        case "insert_text":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                throw MCPToolError(message: "الوسيط text مطلوب.")
            }
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let colorHex = stringArg(args, "colorHex")
            let fontSize = doubleArg(args, "fontSize").map { CGFloat($0) }
            let bold = boolArg(args, "bold")
            let italic = boolArg(args, "italic")
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "إدراج نص MCP") { page in
                let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
                let bodyIndex: Int
                if let found = page.extras.texts.firstIndex(where: { $0.id == page.id || $0.rect == writable }) {
                    bodyIndex = found
                } else {
                    page.extras.texts.append(BoardText(id: page.id, text: "", rect: writable,
                                                       languageCode: "ar", fontSize: PageMetrics.fontSize))
                    bodyIndex = page.extras.texts.count - 1
                }
                var body = page.extras.texts[bodyIndex]
                let separator = body.text.isEmpty || body.text.hasSuffix("\n") ? "" : "\n"
                let start = (body.text as NSString).length + (separator as NSString).length
                body.text += separator + text
                if colorHex != nil || fontSize != nil || bold != nil || italic != nil {
                    body.styleRuns.append(TextStyleRun(
                        location: start,
                        length: (text as NSString).length,
                        isBold: bold,
                        isItalic: italic,
                        colorHex: colorHex,
                        fontSize: fontSize
                    ))
                }
                page.extras.texts[bodyIndex] = body
            }
            session.save()
            return "أُدرج النص في صفحة \(index + 1) من «\(doc.name)»."

        case "set_text_style":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let find = stringArg(args, "find")
            var applied = false
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "تنسيق نص MCP") { page in
                for textIndex in page.extras.texts.indices {
                    let nsText = page.extras.texts[textIndex].text as NSString
                    let range: NSRange
                    if let find, !find.isEmpty {
                        range = nsText.range(of: find)
                        if range.location == NSNotFound { continue }
                    } else {
                        range = NSRange(location: 0, length: nsText.length)
                    }
                    guard range.length > 0 else { continue }
                    page.extras.texts[textIndex].styleRuns.append(TextStyleRun(
                        location: range.location,
                        length: range.length,
                        isBold: boolArg(args, "bold"),
                        isItalic: boolArg(args, "italic"),
                        isUnderlined: boolArg(args, "underline"),
                        colorHex: stringArg(args, "colorHex"),
                        fontSize: doubleArg(args, "fontSize").map { CGFloat($0) }
                    ))
                    applied = true
                }
            }
            session.save()
            return applied ? "طُبّق التنسيق." : "لم يُعثر على النص المطلوب في الصفحة الحالية."

        case "add_shape":
            guard let kindRaw = stringArg(args, "kind"),
                  let kind = BoardShapeKind(rawValue: kindRaw) else {
                throw MCPToolError(message: "kind غير صالح. الأنواع: \(BoardShapeKind.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            session.addShape(kind: kind, documentID: doc.id, pageIndex: index)
            if stringArg(args, "strokeHex") != nil || stringArg(args, "fillHex") != nil {
                session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "تلوين شكل MCP") { page in
                    if !page.extras.shapes.isEmpty {
                        page.extras.shapes[page.extras.shapes.count - 1].strokeHex = stringArg(args, "strokeHex")
                        page.extras.shapes[page.extras.shapes.count - 1].fillHex = stringArg(args, "fillHex")
                    }
                }
            }
            session.save()
            return "أُضيف شكل \(kind.displayName) إلى صفحة \(index + 1)."

        case "add_table":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            var cells: [[String]] = []
            if let rawCells = args["cells"] as? [[Any]] {
                cells = rawCells.map { row in row.map { "\($0)" } }
            }
            let rows = max(intArg(args, "rows") ?? (cells.isEmpty ? 4 : cells.count), 1)
            let columns = max(intArg(args, "columns") ?? (cells.map(\.count).max() ?? 4), 1)
            let style = min(max(intArg(args, "style") ?? 0, 0), 3)
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "إضافة جدول MCP") { page in
                let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
                let offset = CGFloat(page.extras.tables.count % 4) * 16
                let rect = CGRect(x: writable.minX + offset, y: writable.minY + 30 + offset,
                                  width: writable.width,
                                  height: max(CGFloat(rows) * PageMetrics.fontSize * PageMetrics.lineSpacingMultiplier * 1.6, 70))
                var table = BoardTableObject(rect: rect, rows: rows, columns: columns, style: style)
                if !cells.isEmpty {
                    for r in 0..<min(rows, cells.count) {
                        for c in 0..<min(columns, cells[r].count) {
                            table.cells[r][c] = cells[r][c]
                        }
                    }
                }
                if let fontSize = doubleArg(args, "fontSize") { table.fontSize = CGFloat(fontSize) }
                if let spacing = doubleArg(args, "lineSpacing") { table.lineSpacing = CGFloat(spacing) }
                table.textColorHex = stringArg(args, "textColorHex")
                page.extras.tables.append(table)
            }
            session.save()
            return "أُضيف جدول \(rows)×\(columns) إلى صفحة \(index + 1)."

        case "open_youtube":
            UserDefaults.standard.set(true, forKey: "CivilBoard.YT.Open")
            if let urlString = stringArg(args, "url"), let url = URL(string: urlString) {
                UserDefaults.standard.set(urlString, forKey: "CivilBoard.YT.URL")
                YouTubeSession.shared.webView.load(URLRequest(url: url))
                return "فُتحت نافذة يوتيوب على الرابط."
            }
            if let query = stringArg(args, "query"), !query.isEmpty {
                YouTubeSession.shared.search(query: query)
                return "فُتحت نافذة يوتيوب وبحثت عن: \(query)"
            }
            return "فُتحت نافذة يوتيوب."

        case "goto_page":
            guard let pageNumber = intArg(args, "page") else {
                throw MCPToolError(message: "الوسيط page مطلوب (يبدأ من 1).")
            }
            var doc = try currentDocument(session)
            if let idString = stringArg(args, "document_id"), let uuid = UUID(uuidString: idString),
               let found = session.document(uuid) {
                doc = found
                session.openDocument(uuid)
                MCPBridge.shared.openDocumentHandler?(uuid)
            }
            let index = min(max(pageNumber - 1, 0), max(doc.pages.count - 1, 0))
            session.activePageIndex = index
            return "أنت الآن في صفحة \(index + 1) من \(doc.pages.count) في «\(doc.name)»."

        case "add_page":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let newIndex = session.addPage(to: doc.id, after: index)
            session.activePageIndex = newIndex
            session.save()
            return "أُضيفت صفحة جديدة رقم \(newIndex + 1)."

        case "point_at_text":
            return try await pointAtText(session: session, args: args, persistent: false)

        case "highlight_text":
            return try await pointAtText(session: session, args: args, persistent: true)

        case "clear_pointer":
            ClaudePointerState.shared.clear()
            return "أُخفي مؤشر Muse والتظليل."

        default:
            throw MCPToolError(message: "أداة غير معروفة: \(name)")
        }
    }
}

// MARK: - Settings UI (إعدادات خادم MCP)

struct MCPSettingsView: View {
    @ObservedObject private var server = MCPServerManager.shared
    @ObservedObject private var relay = MuseRelayManager.shared
    @State private var copied = false
    @AppStorage(MuseWebSession.threadURLKey) private var threadURL = MuseWebSession.defaultThreadURL

    var body: some View {
        Form {
            Section("خادم MCP داخل التطبيق") {
                Toggle("تشغيل الخادم", isOn: Binding(
                    get: { server.isRunning },
                    set: { $0 ? server.start() : server.stop() }
                ))
                LabeledContent("الحالة", value: server.statusMessage)
                LabeledContent("الربط التلقائي", value: relay.statusMessage)
                LabeledContent("المنفذ", value: "\(MCPServerManager.port)")
                LabeledContent("العنوان المحلي", value: server.localAddress)
                    .font(.footnote)
                Button {
                    UIPasteboard.general.string = server.localAddress
                    copied = true
                } label: {
                    Label("نسخ العنوان المحلي", systemImage: "doc.on.doc")
                }
                Button {
                    server.start()
                    server.copyConnectionInfo()
                    copied = true
                } label: {
                    Label("نسخ معلومات الربط كاملة (العنوان + الرمز)", systemImage: "sparkles")
                }
                Text("بعد أول تفعيل، يعمل الخادم تلقائياً كلما فتحت التطبيق، ويبقى الرمز ثابتاً حتى تنشئ رمزاً جديداً بنفسك. الضغط المطوّل على أيقونة Muse في شريط الأدوات ينسخ معلومات الربط كاملة بضغطة واحدة.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("نافذة Muse (الموقع)") {
                TextField("رابط محادثة Muse", text: $threadURL)
                    .font(.footnote)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .environment(\.layoutDirection, .leftToRight)
                Button {
                    MuseWebSession.shared.loadThread(force: true)
                } label: {
                    Label("فتح هذا الرابط في نافذة Muse", systemImage: "safari")
                }
                Button {
                    threadURL = MuseWebSession.defaultThreadURL
                    MuseWebSession.shared.loadThread(force: true)
                } label: {
                    Label("استعادة رابط المحادثة الافتراضي", systemImage: "arrow.uturn.backward")
                }
                Text("تسجيل دخولك في موقع Muse محفوظ داخل التطبيق ولا يضيع عند إغلاقه، والربط التلقائي (MCP) يعمل في الخلفية أثناء تصفحك الموقع من النافذة العلوية.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("رمز الوصول (Token)") {
                Text(server.token)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = server.token
                    copied = true
                } label: {
                    Label("نسخ الرمز", systemImage: "key")
                }
                Button(role: .destructive) {
                    server.regenerateToken()
                } label: {
                    Label("إنشاء رمز جديد", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            Section("طريقة الربط مع Muse") {
                Text("الربط تلقائي الآن وبلا نفق: التطبيق يتصل صادراً إلى ntfy.envs.net بموضوعين سريين مشتقين من رمز الوصول، فيصل Muse إلى أدوات التطبيق ويرد عليك في نافذته داخل التطبيق.")
                Text("1. شغّل الخادم من الأعلى (أو افتح نافذة Muse من أيقونتها) واترك التطبيق في المقدمة.")
                Text("2. أول مرة فقط: اضغط «نسخ معلومات الربط كاملة» والصقها عند Muse في المحادثة. بعدها يعمل الربط تلقائياً عند فتح التطبيق.")
                Text("النفق (Cloudflare Tunnel أو ngrok على المنفذ \(MCPServerManager.port)) صار اختيارياً لمن يريد MCP المحلي المباشر، وليس مطلوباً للربط التلقائي.")
                Text("تنبيه أمان: موضوعات الربط مشتقة سراً من رمز الوصول؛ لا تشارك الرمز ولا معلومات الربط مع أحد غير Muse.")
                    .foregroundStyle(.secondary)
                Text("قد يطلب iOS إذن الشبكة المحلية عند أول تشغيل؛ وافق عليه. إن لم يظهر الطلب ولم يعمل الخادم، أضف صلاحية الشبكة المحلية ووصفها من إعدادات التطبيق في Swift Playgrounds (App Settings > Capabilities).")
                    .foregroundStyle(.secondary)
            }
            if copied {
                Section {
                    Text("نُسخ بنجاح").foregroundStyle(.green)
                }
            }
        }
        .navigationTitle("خادم MCP")
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - Automatic relay via ntfy.envs.net (ربط تلقائي بلا نفق)

/// الربط التلقائي: التطبيق يتصل صادراً إلى ntfy.envs.net بموضوعين سريين مشتقين من رمز MCP،
/// فلا حاجة لنفق (Tunnel) ولا لعنوان عام. Muse ينشر الأوامر/الردود على موضوع cmd،
/// والتطبيق ينشر النتائج ورسائل عمر على موضوع evt.
/// اشتقاق الموضوع: base = "civilboard-" + أول 32 حرفاً سداسياً من SHA256(token)
/// cmd = base + "-cmd" ، evt = base + "-evt"
@MainActor
final class MuseRelayManager: ObservableObject {
    static let shared = MuseRelayManager()

    @Published private(set) var isConnected = false
    @Published private(set) var statusMessage = "الربط التلقائي متوقف"

    private var streamTask: Task<Void, Never>?
    private var seenMessageIDs: Set<String> = []
    private var lastMessageID: String?

    private init() {}

    var baseTopic: String { Self.baseTopic(for: MCPServerManager.shared.token) }
    var commandTopic: String { baseTopic + "-cmd" }
    var eventTopic: String { baseTopic + "-evt" }

    static func baseTopic(for token: String) -> String {
        let digest = SHA256.hash(data: Data(token.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "civilboard-" + String(hex.prefix(32))
    }

    func start() {
        guard streamTask == nil else { return }
        statusMessage = "جارٍ الاتصال بالربط التلقائي…"
        streamTask = Task { @MainActor [weak self] in
            var backoff: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    try await self.streamOnce()
                    backoff = 2
                } catch {
                    if Task.isCancelled { return }
                    self.isConnected = false
                    self.statusMessage = "انقطع الربط التلقائي، إعادة محاولة…"
                }
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                backoff = min(backoff * 2, 60)
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        isConnected = false
        statusMessage = "الربط التلقائي متوقف"
    }

    func restart() {
        stop()
        seenMessageIDs.removeAll()
        lastMessageID = nil
        start()
    }

    private func streamOnce() async throws {
        var urlString = "https://ntfy.envs.net/\(commandTopic)/json"
        if let lastMessageID {
            urlString += "?since=\(lastMessageID)"
        }
        guard let url = URL(string: urlString) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3600
        request.setValue("CivilBoard", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw MCPToolError(message: "ntfy HTTP \(http.statusCode)")
        }
        isConnected = true
        statusMessage = "متصل تلقائياً بـ Muse (بلا نفق)"
        await publish(["kind": "presence", "status": "online",
                       "app": "CivilBoard", "time": ISO8601DateFormatter().string(from: Date())])
        for try await line in bytes.lines {
            if Task.isCancelled { return }
            handleNtfyLine(line)
        }
    }

    private func handleNtfyLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (object["event"] as? String) == "message",
              let message = object["message"] as? String else { return }
        if let id = object["id"] as? String {
            if seenMessageIDs.contains(id) { return }
            seenMessageIDs.insert(id)
            if seenMessageIDs.count > 500 { seenMessageIDs.removeAll() }
            lastMessageID = id
        }
        guard let payloadData = message.data(using: .utf8),
              let payload = (try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any],
              let kind = payload["kind"] as? String else { return }
        switch kind {
        case "tool":
            let callID = Self.idString(payload["id"])
            let name = payload["name"] as? String ?? ""
            let arguments = payload["arguments"] as? [String: Any] ?? [:]
            Task { @MainActor in
                do {
                    let text = try await MCPTools.callTool(name: name, args: arguments)
                    await self.publish(["kind": "result", "id": callID, "name": name,
                                        "ok": true, "text": text])
                } catch let error as MCPToolError {
                    await self.publish(["kind": "result", "id": callID, "name": name,
                                        "ok": false, "text": error.message])
                } catch {
                    await self.publish(["kind": "result", "id": callID, "name": name,
                                        "ok": false, "text": error.localizedDescription])
                }
            }
        case "chat":
            let from = payload["from"] as? String ?? "muse"
            guard from == "muse", let text = payload["text"] as? String, !text.isEmpty else { return }
            MuseChatStore.shared.append(from: "muse", text: text)
        case "ping":
            let callID = Self.idString(payload["id"])
            Task { @MainActor in
                await self.publish(["kind": "result", "id": callID, "name": "ping",
                                    "ok": true, "text": "pong"])
            }
        default:
            break
        }
    }

    private static func idString(_ value: Any?) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return UUID().uuidString
    }

    /// نشر حمولة JSON إلى موضوع الأحداث (evt) الذي يستمع إليه Muse.
    func publish(_ payload: [String: Any]) async {
        guard let url = URL(string: "https://ntfy.envs.net/\(eventTopic)") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("CivilBoard", forHTTPHeaderField: "Title")
        request.httpBody = MCPServerManager.jsonData(payload)
        _ = try? await URLSession.shared.data(for: request)
    }

    func sendChat(_ text: String) {
        Task { @MainActor in
            await publish(["kind": "chat", "from": "omar", "text": text,
                           "id": UUID().uuidString,
                           "time": ISO8601DateFormatter().string(from: Date())])
        }
    }
}

// MARK: - Muse chat store (محادثة Muse المحفوظة)

struct MuseChatMessage: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var from: String // "omar" أو "muse"
    var text: String
    var date: Date = Date()
}

@MainActor
final class MuseChatStore: ObservableObject {
    static let shared = MuseChatStore()
    @Published private(set) var messages: [MuseChatMessage] = []
    private static let key = "CivilBoard.MuseChat.Messages"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([MuseChatMessage].self, from: data) {
            messages = decoded
        }
    }

    func append(from: String, text: String) {
        messages.append(MuseChatMessage(from: from, text: text))
        if messages.count > 100 { messages = Array(messages.suffix(100)) }
        if let data = try? JSONEncoder().encode(messages) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func clear() {
        messages = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }
}


// MARK: - Muse web session (موقع Muse نفسه داخل النافذة)

/// جلسة ويب مشتركة لموقع Muse: نفس WKWebView يُعاد استخدامه فلا تضيع
/// الحالة عند إغلاق اللوحة وفتحها، ومخزن البيانات الدائم يحفظ تسجيل الدخول.
@MainActor
final class MuseWebSession: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = MuseWebSession()
    static let threadURLKey = "CivilBoard.Claude.ThreadURL"
    static let defaultThreadURL = "https://muse.ai/thread/7434bbfa-79a1-4e2a-ba70-c5381a26024d"

    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    let webView: WKWebView
    private var didLoadOnce = false

    var threadURLString: String {
        let saved = UserDefaults.standard.string(forKey: Self.threadURLKey) ?? ""
        return saved.isEmpty ? Self.defaultThreadURL : saved
    }

    private override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // كوكيز/تسجيل دخول دائم
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPad; CPU OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1"
        webView.scrollView.keyboardDismissMode = .interactive
    }

    func ensureLoaded() {
        if !didLoadOnce { loadThread(force: false) }
    }

    func loadThread(force: Bool) {
        if didLoadOnce && !force { return }
        guard let url = URL(string: threadURLString) else { return }
        didLoadOnce = true
        webView.load(URLRequest(url: url))
    }

    func reload() {
        if webView.url == nil { loadThread(force: true) } else { webView.reload() }
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }

    // MARK: الكتابة بكيبورد التطبيق داخل حقل الموقع المركّز

    private static func jsLiteral(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]),
              let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }

    private func evaluate(_ script: String) {
        webView.evaluateJavaScript(script) { _, _ in }
    }

    func insertText(_ text: String) {
        guard !text.isEmpty else { return }
        if text == "\n" {
            evaluate("(function(){var el=document.activeElement;if(!el||el===document.body){el=document.querySelector('textarea,[contenteditable=\\\"true\\\"]');if(el)el.focus();}if(!el)return false;return document.execCommand('insertLineBreak')||document.execCommand('insertText',false,'\\n');})()")
            return
        }
        let literal = Self.jsLiteral(text)
        evaluate("(function(){var el=document.activeElement;if(!el||el===document.body){el=document.querySelector('textarea,[contenteditable=\\\"true\\\"]');if(el)el.focus();}if(!el)return false;if(document.execCommand&&document.execCommand('insertText',false,\(literal)))return true;if('value' in el){var s=(el.selectionStart==null?el.value.length:el.selectionStart);var e=(el.selectionEnd==null?s:el.selectionEnd);el.setRangeText(\(literal),s,e,'end');el.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:\(literal)}));return true;}return false;})()")
    }

    func deleteBackward(count: Int) {
        guard count > 0 else { return }
        evaluate("(function(){var el=document.activeElement;if(!el||el===document.body){el=document.querySelector('textarea,[contenteditable=\\\"true\\\"]');if(el)el.focus();}if(!el)return false;for(var i=0;i<\(count);i++){if(!(document.execCommand&&document.execCommand('delete'))){if('value' in el&&el.selectionStart>0){var s=el.selectionStart;el.setRangeText('',s-1,el.selectionEnd,'end');el.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'deleteContentBackward'}));}else break;}}return true;})()")
    }

    // MARK: WKNavigationDelegate

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.isLoading = true }
    }
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = false
            self.canGoBack = webView.canGoBack
        }
    }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.isLoading = false }
    }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.isLoading = false }
    }
}

struct MuseWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        MuseWebSession.shared.ensureLoaded()
        return MuseWebSession.shared.webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Muse chat panel (نافذة Muse في النصف العلوي)

/// لوحة محادثة Muse: تحتل النصف العلوي تقريباً فيبقى الملف ظاهراً تحتها،
/// والإدخال بكيبورد التطبيق المصنوع (لا كيبورد الجهاز).
struct MuseChatPanelView: View {
    let onClose: () -> Void
    var onDragHeight: ((CGFloat) -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil
    var onSnapToHalf: (() -> Void)? = nil

    @ObservedObject private var relay = MuseRelayManager.shared
    @ObservedObject private var server = MCPServerManager.shared
    @ObservedObject private var chat = MuseChatStore.shared
    @State private var draft = ""
    @State private var showKeyboard = true
    @State private var showSettings = false
    @AppStorage("CivilBoard.Claude.PanelTab") private var panelTab = 0 // 0 الموقع، 1 المحادثة السريعة
    @State private var webDraft = ""
    @State private var showWebKeyboard = false
    @State private var suppressWebDraft = false
    @ObservedObject private var web = MuseWebSession.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Picker("", selection: $panelTab) {
                Text("الموقع").tag(0)
                Text("المحادثة السريعة").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            if panelTab == 0 {
                MuseWebView()
                    .frame(maxHeight: .infinity)
                    .environment(\.layoutDirection, .leftToRight)
                if showWebKeyboard {
                    Divider()
                    GlobalKeyboardView(text: $webDraft, usesBindingOnly: true, showsFormatBar: false) {
                        showWebKeyboard = false
                    }
                }
            } else {
                messagesList
                Divider()
                inputBar
                if showKeyboard {
                    GlobalKeyboardView(text: $draft, usesBindingOnly: true, showsFormatBar: false) {
                        showKeyboard = false
                    }
                }
            }
            splitDivider
        }
        .onChange(of: webDraft) { oldValue, newValue in
            guard !suppressWebDraft else { return }
            applyWebDraftDiff(from: oldValue, to: newValue)
        }
        .background(Color(uiColor: .systemBackground))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .environment(\.layoutDirection, .rightToLeft)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                MCPSettingsView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { showSettings = false } } }
            }
        }
        .onAppear {
            server.start()
            web.ensureLoaded()
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// مقبض فاصل تقسيم الشاشة: اسحبه لتغيير النسبة، وانقره نقراً مزدوجاً للعودة إلى النصف تماماً.
    private var splitDivider: some View {
        ZStack {
            Color(uiColor: .systemGray4)
            Capsule()
                .fill(Color(uiColor: .systemGray))
                .frame(width: 72, height: 6)
        }
        .frame(height: 22)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in onDragHeight?(value.translation.height) }
                .onEnded { _ in onDragEnded?() }
        )
        .onTapGesture(count: 2) { onSnapToHalf?() }
        .accessibilityLabel("مقبض تقسيم الشاشة: اسحب لتغيير الحجم، نقر مزدوج للنصف تماماً")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Muse").font(.headline)
                HStack(spacing: 5) {
                    Circle().fill(relay.isConnected ? Color.green : Color.gray.opacity(0.6))
                        .frame(width: 8, height: 8)
                    Text(relay.statusMessage).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if panelTab == 0 {
                Button { web.goBack() } label: {
                    Image(systemName: "chevron.forward").frame(width: 34, height: 36)
                }
                .disabled(!web.canGoBack)
                .accessibilityLabel("رجوع في الموقع")
                Button { web.reload() } label: {
                    Image(systemName: web.isLoading ? "xmark" : "arrow.clockwise").frame(width: 34, height: 36)
                }
                .accessibilityLabel("تحديث الموقع")
                Button { web.loadThread(force: true) } label: {
                    Image(systemName: "house").frame(width: 34, height: 36)
                }
                .accessibilityLabel("محادثتي في Muse")
                Button {
                    suppressWebDraft = true
                    webDraft = ""
                    suppressWebDraft = false
                    showWebKeyboard.toggle()
                } label: {
                    Image(systemName: showWebKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("كيبورد التطبيق للكتابة في الموقع")
            }
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 36, height: 36)
            }
            Button { onClose() } label: {
                Image(systemName: "chevron.up").frame(width: 36, height: 36)
            }
            .accessibilityLabel("إخفاء نافذة Muse")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in onDragHeight?(value.translation.height) }
                .onEnded { _ in onDragEnded?() }
        )
    }

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if chat.messages.isEmpty {
                        Text("اكتب لي هنا بكيبورد التطبيق، وسأرد عليك وأعمل معك في الملف مباشرة (شرح، ترجمة، كتابة، تلوين، مقاطع يوتيوب). أول مرة فقط: اضغط مطوّلاً على أيقونة Muse والصق معلومات الربط عندي في المحادثة.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                    ForEach(chat.messages) { message in
                        HStack {
                            if message.from == "omar" { Spacer(minLength: 40) }
                            Text(message.text)
                                .font(.body)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(message.from == "omar" ? Color.accentColor : Color(uiColor: .secondarySystemBackground))
                                .foregroundStyle(message.from == "omar" ? Color.white : Color.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            if message.from != "omar" { Spacer(minLength: 40) }
                        }
                        .id(message.id)
                    }
                }
                .padding(12)
            }
            .onChange(of: chat.messages.count) { _, _ in
                if let last = chat.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onAppear {
                if let last = chat.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Text(draft.isEmpty ? "اكتب رسالتك إلى Muse…" : draft)
                .font(.body)
                .foregroundStyle(draft.isEmpty ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(uiColor: .secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
                .onTapGesture { showKeyboard = true }
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                     ? Color.gray.opacity(0.5) : Color.accentColor)
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("إرسال إلى Muse")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// يحوّل تغيّر نص كيبورد التطبيق إلى إدخال/حذف داخل حقل موقع Muse المركّز.
    private func applyWebDraftDiff(from oldValue: String, to newValue: String) {
        let oldChars = Array(oldValue)
        let newChars = Array(newValue)
        var prefix = 0
        while prefix < min(oldChars.count, newChars.count), oldChars[prefix] == newChars[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < min(oldChars.count, newChars.count) - prefix,
              oldChars[oldChars.count - 1 - suffix] == newChars[newChars.count - 1 - suffix] {
            suffix += 1
        }
        let removed = oldChars.count - prefix - suffix
        let inserted = String(newChars[prefix..<(newChars.count - suffix)])
        if removed > 0 { web.deleteBackward(count: removed) }
        if !inserted.isEmpty { web.insertText(inserted) }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        server.start()
        chat.append(from: "omar", text: text)
        relay.sendChat(text)
        draft = ""
    }
}
