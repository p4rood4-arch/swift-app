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
    /// يبدّل أداة المحرر الحالية (يضبطه BoardEditorView) حتى يستخدم Muse كل أدوات التطبيق.
    var setToolHandler: ((BoardTool) -> Void)?
    private init() {}
}

struct MCPToolError: Error {
    let message: String
}

// MARK: - Muse pointer (مؤشر Muse يشير إلى النص أثناء الشرح)

/// حالة مؤشر Muse: مستطيلات بإحداثيات الصفحة (نقاط الصفحة قبل scaleEffect العرض).
/// المؤشر لا يقف جامداً: ينزلق بسلاسة من موضعه السابق إلى الهدف (~0.8 ثانية)،
/// ثم يتتبّع السطر ذهاباً وإياباً كقلم المعلّم (من اليمين لليسار للعربية).
@MainActor
final class ClaudePointerState: ObservableObject {
    static let shared = ClaudePointerState()
    @Published private(set) var rects: [CGRect] = []
    @Published private(set) var label: String?
    @Published private(set) var documentID: UUID?
    @Published private(set) var pageIndex: Int = -1
    @Published private(set) var persistent = false
    /// نقطة حرّة (move_pointer) بإحداثيات الصفحة، بلا مستطيل نص.
    @Published private(set) var freePoint: CGPoint?
    /// اتجاه تتبّع السطر: true للعربية (يبدأ من اليمين).
    @Published private(set) var rightToLeft = true
    /// من أين ينزلق المؤشر ومتى بدأت الحركة (لحساب الانزلاق في العرض).
    @Published private(set) var glideFrom: CGPoint?
    @Published private(set) var startedAt = Date()
    private var showID = UUID()
    /// آخر موضع معروف للمؤشر حتى ينزلق منه إلى الهدف التالي بدل القفز.
    private var lastPoint: CGPoint?
    private init() {}

    /// نقطة بداية التتبّع على أول مستطيل (يمين السطر للعربية، يساره لغيرها).
    private func startPoint(for rects: [CGRect], rtl: Bool) -> CGPoint? {
        guard let first = rects.first else { return nil }
        return CGPoint(x: rtl ? first.maxX : first.minX, y: first.midY)
    }

    func show(rects: [CGRect], label: String?, documentID: UUID, pageIndex: Int,
              persistent: Bool, seconds: Double, rightToLeft: Bool = true) {
        let id = UUID()
        showID = id
        glideFrom = lastPoint
        startedAt = Date()
        self.rects = rects
        self.label = label
        self.documentID = documentID
        self.pageIndex = pageIndex
        self.persistent = persistent
        self.rightToLeft = rightToLeft
        freePoint = nil
        lastPoint = startPoint(for: rects, rtl: rightToLeft)
        scheduleClear(id: id, persistent: persistent, seconds: seconds)
    }

    /// ينزلق بالمؤشر إلى نقطة حرّة في الصفحة (move_pointer).
    func move(to point: CGPoint, label: String?, documentID: UUID, pageIndex: Int,
              persistent: Bool, seconds: Double) {
        let id = UUID()
        showID = id
        glideFrom = lastPoint
        startedAt = Date()
        rects = []
        self.label = label
        self.documentID = documentID
        self.pageIndex = pageIndex
        self.persistent = persistent
        freePoint = point
        lastPoint = point
        scheduleClear(id: id, persistent: persistent, seconds: seconds)
    }

    private func scheduleClear(id: UUID, persistent: Bool, seconds: Double) {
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
        freePoint = nil
        glideFrom = nil
    }
}

/// طبقة المؤشر الحي: تظليل نابض فوق النص + سهم ماوس ينزلق إلى الهدف ثم
/// يتتبّع السطر باستمرار كقلم المعلّم مع اهتزاز خفيف، والتظليل يتبعه بلمعة متحركة.
/// تُرسم داخل إحداثيات الصفحة نفسها، فيكبّرها scaleEffect العرض مع الصفحة تلقائياً.
struct ClaudePointerOverlay: View {
    @ObservedObject private var state = ClaudePointerState.shared
    let documentID: UUID
    let pageIndex: Int
    let pageSize: BoardPageSize

    /// موضع المؤشر عند زمن معيّن: انزلاق ناعم 0.8s ثم تتبّع السطر ذهاباً وإياباً.
    private func cursorPoint(at date: Date) -> CGPoint? {
        let elapsed = max(date.timeIntervalSince(state.startedAt), 0)
        let bob = CGFloat(sin(elapsed * 5.2)) * 3.5
        let target: CGPoint
        var traceRect: CGRect?
        if let first = state.rects.first {
            traceRect = first
            target = CGPoint(x: state.rightToLeft ? first.maxX : first.minX, y: first.midY)
        } else if let free = state.freePoint {
            target = free
        } else {
            return nil
        }
        // مرحلة الانزلاق من الموضع السابق إلى بداية الهدف
        let glideDuration = 0.8
        if elapsed < glideDuration, let from = state.glideFrom {
            let t = elapsed / glideDuration
            let eased = CGFloat(1 - pow(1 - t, 3)) // easeOutCubic
            // قوس خفيف أثناء الانزلاق حتى تبدو الحركة طبيعية
            let arc = CGFloat(sin(t * .pi)) * -14
            return CGPoint(x: from.x + (target.x - from.x) * eased,
                           y: from.y + (target.y - from.y) * eased + arc + bob * 0.4)
        }
        // مرحلة التتبّع: يمشي على السطر بسرعة ثابتة ويرجع، كقلم المعلّم
        if let rect = traceRect, rect.width > 24 {
            let speed: CGFloat = 150 // نقطة/ثانية بإحداثيات الصفحة
            let travel = Double(rect.width) / Double(speed)
            let phase = (elapsed - glideDuration).truncatingRemainder(dividingBy: travel * 2)
            let progress = phase < travel ? phase / travel : 2 - phase / travel
            // تنعيم عند طرفي السطر حتى لا ينعكس فجأة
            let smooth = CGFloat(0.5 - 0.5 * cos(progress * .pi))
            let x = state.rightToLeft
                ? rect.maxX - rect.width * smooth
                : rect.minX + rect.width * smooth
            return CGPoint(x: x, y: rect.midY + bob)
        }
        // نقطة حرّة: اهتزاز دائري خفيف حتى يبقى حياً
        return CGPoint(x: target.x + CGFloat(cos(elapsed * 3.4)) * 4,
                       y: target.y + bob)
    }

    var body: some View {
        Group {
            if isVisible {
                TimelineView(.animation) { timeline in
                    overlayContent(date: timeline.date)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    private var isVisible: Bool {
        state.documentID == documentID && state.pageIndex == pageIndex
            && (!state.rects.isEmpty || state.freePoint != nil)
    }

    private func overlayContent(date: Date) -> some View {
        let elapsed = max(date.timeIntervalSince(state.startedAt), 0)
        let pulse = 0.5 + 0.5 * sin(elapsed * 4.4)
        let cursor = cursorPoint(at: date)
        return ZStack {
            highlightRects(pulse: pulse)
            cursorGlow(cursor: cursor)
            cursorArrow(cursor: cursor, pulse: pulse, elapsed: elapsed)
            labelBubble
        }
        .frame(width: pageSize.width, height: pageSize.height)
    }

    private func highlightRects(pulse: Double) -> some View {
        ForEach(Array(state.rects.enumerated()), id: \.offset) { _, rect in
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.yellow.opacity(0.22 + 0.20 * pulse))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.orange, lineWidth: CGFloat(1.5 + 1.2 * pulse))
                )
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
    }

    @ViewBuilder
    private func cursorGlow(cursor: CGPoint?) -> some View {
        if let cursor, let first = state.rects.first {
            let x = min(max(cursor.x, first.minX + 20), max(first.maxX - 20, first.minX + 20))
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.orange.opacity(0.38))
                .frame(width: 64, height: first.height + 8)
                .position(x: x, y: first.midY)
                .blur(radius: 6)
        }
    }

    @ViewBuilder
    private func cursorArrow(cursor: CGPoint?, pulse: Double, elapsed: TimeInterval) -> some View {
        if let cursor {
            Circle()
                .stroke(Color.orange.opacity(0.35 + 0.55 * pulse), lineWidth: 2)
                .frame(width: CGFloat(20 + 16 * pulse), height: CGFloat(20 + 16 * pulse))
                .position(x: cursor.x, y: cursor.y)
            Image(systemName: "cursorarrow.fill")
                .font(.system(size: 32))
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.55), radius: 2, x: 1, y: 1)
                .overlay(
                    Image(systemName: "cursorarrow")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.black)
                )
                .rotationEffect(.degrees(-8 + 4 * sin(elapsed * 3.1)))
                .position(x: cursor.x - 4, y: cursor.y + 16)
        }
    }

    @ViewBuilder
    private var labelBubble: some View {
        if let label = state.label, !label.isEmpty {
            let anchor = state.rects.first
                ?? CGRect(x: (state.freePoint?.x ?? 80) - 40,
                          y: (state.freePoint?.y ?? 60) - 12, width: 80, height: 24)
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.orange))
                .shadow(radius: 3)
                .position(x: min(max(anchor.midX, 70), max(pageSize.width - 70, 70)),
                          y: max(anchor.minY - 24, 16))
                .environment(\.layoutDirection, .rightToLeft)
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
        Lesson video tool: record_lesson {title, segments:[{text, point_text?, seconds?}]}
        Speaking animation (mini call card): {"kind":"speaking","on":true} / {"kind":"speaking","on":false}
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
        let part1: [[String: Any]] = [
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
             ])]
        ]
        let part2: [[String: Any]] = [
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
             ])]
        ]
        let part3: [[String: Any]] = [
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
        let part4: [[String: Any]] = [
            ["name": "point_sequence",
             "description": "Explain line by line: pointer glides smoothly from step to step, tracing each line like a teacher's pen while its label shows. steps: array of {text, label?, seconds?} (seconds per step default 5). Returns total duration; steps run sequentially in the background.",
             "inputSchema": schema([
                "steps": ["type": "array", "description": "Array of {text, label?, seconds?}",
                          "items": ["type": "object", "properties": [
                              "text": prop("string", "Substring of the line to point at"),
                              "label": prop("string", "Optional explanation label for this step"),
                              "seconds": prop("number", "Seconds on this step, default 5")
                          ], "required": ["text"]]]
             ], required: ["steps"])],
            ["name": "move_pointer",
             "description": "Glide Muse's mouse pointer to a free position on the current page (x,y normalized 0-1), with optional label. Auto-hides after seconds (default 6) unless persistent.",
             "inputSchema": schema([
                "x": prop("number", "Horizontal position 0-1 (0=left)"),
                "y": prop("number", "Vertical position 0-1 (0=top)"),
                "label": prop("string", "Optional label bubble"),
                "seconds": prop("number", "Optional display duration, default 6"),
                "persistent": prop("boolean", "Stay until clear_pointer")
             ], required: ["x", "y"])],
            ["name": "underline_text",
             "description": "Draw a pen underline under text on the current page (found via OCR). Optional colorHex, width. Undoable. Use while explaining to mark key lines.",
             "inputSchema": schema([
                "text": prop("string", "Substring of the text to underline"),
                "colorHex": prop("string", "Optional hex color, default red"),
                "width": prop("number", "Optional pen width, default 2.5")
             ], required: ["text"])],
            ["name": "circle_text",
             "description": "Draw a pen ellipse circling text on the current page (found via OCR). Optional colorHex, width. Undoable.",
             "inputSchema": schema([
                "text": prop("string", "Substring of the text to circle"),
                "colorHex": prop("string", "Optional hex color, default red"),
                "width": prop("number", "Optional pen width, default 2.5")
             ], required: ["text"])],
            ["name": "highlight_line",
             "description": "Translucent highlighter stroke over text on the current page (found via OCR). Optional colorHex, width. Undoable.",
             "inputSchema": schema([
                "text": prop("string", "Substring of the text to highlight"),
                "colorHex": prop("string", "Optional hex color, default yellow"),
                "width": prop("number", "Optional highlighter width, default line height")
             ], required: ["text"])]
        ]
        let part5: [[String: Any]] = [
            ["name": "draw_stroke",
             "description": "Draw a freehand PencilKit stroke on the current page. points: array of [x,y] normalized 0-1 page coordinates. tool: pen|highlighter|pencil. Optional colorHex, width. Undoable.",
             "inputSchema": schema([
                "points": ["type": "array", "description": "Array of [x,y] pairs normalized 0-1",
                           "items": ["type": "array", "items": ["type": "number"]]],
                "tool": prop("string", "pen, highlighter or pencil (default pen)"),
                "colorHex": prop("string", "Optional hex color, default black (yellow for highlighter)"),
                "width": prop("number", "Optional stroke width")
             ], required: ["points"])],
            ["name": "erase_area",
             "description": "Erase ink strokes intersecting a normalized rectangle (x,y,w,h in 0-1 page coordinates). Undoable.",
             "inputSchema": schema([
                "x": prop("number", "Left, 0-1"), "y": prop("number", "Top, 0-1"),
                "w": prop("number", "Width, 0-1"), "h": prop("number", "Height, 0-1")
             ], required: ["x", "y", "w", "h"])],
            ["name": "set_tool",
             "description": "Switch the editor tool Omar sees selected: none|select|pen|highlighter|mouse.",
             "inputSchema": schema([
                "tool": prop("string", "none, select, pen, highlighter or mouse")
             ], required: ["tool"])],
            ["name": "undo",
             "description": "Undo the last page edit (including Muse's).",
             "inputSchema": schema([:])],
            ["name": "redo",
             "description": "Redo the last undone page edit.",
             "inputSchema": schema([:])]
        ]
        let part6: [[String: Any]] = [
            ["name": "write_note",
             "description": "Write a note/summary/translation/explanation as a new text box at the page margin below existing content. Optional colorHex, fontSize, bold. Undoable.",
             "inputSchema": schema([
                "text": prop("string", "Note text"),
                "colorHex": prop("string", "Optional hex color"),
                "fontSize": prop("number", "Optional font size, default 12"),
                "bold": prop("boolean", "Optional bold")
             ], required: ["text"])],
            ["name": "record_lesson",
             "description": "Record an explanation VIDEO of the current page: Muse narrates each segment in Arabic voice (TTS rendered into the audio track) while an animated pointer traces the pointed line with highlight + subtitles, avatar call-card inset, intro title card and outro, transition clicks. Saved automatically to Photos and app Files (Lessons folder); completion alert with share button appears. Returns file name, duration and save status. Rendering takes a while; progress shows in app.",
             "inputSchema": schema([
                "title": prop("string", "Lesson title for intro card and file name"),
                "segments": ["type": "array", "description": "Narration segments in order (max 20)",
                             "items": ["type": "object", "properties": [
                                 "text": prop("string", "Arabic narration spoken for this segment (also subtitle)"),
                                 "point_text": prop("string", "Optional substring of the page line to point at/highlight (OCR-matched)"),
                                 "seconds": prop("number", "Optional segment duration; default fits narration")
                             ], "required": ["text"]]]
             ], required: ["segments"])]
        ]
        return part1 + part2 + part3 + part4 + part5 + part6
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

    private final class OCRResumeBox: @unchecked Sendable {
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

    nonisolated static func recogniseLines(in cgImage: CGImage) async -> [OCRLineBox] {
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
    nonisolated static func normalizeForMatch(_ input: String) -> String {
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


    /// يجد مستطيلات سطور OCR المطابقة لنص البحث بإحداثيات الصفحة (نقاط).
    private static func matchedTextRects(session: EditorSession, args: [String: Any])
        async throws -> (doc: BoardDocument, index: Int, rects: [CGRect], matchedText: String) {
        guard let query = stringArg(args, "text")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
            throw MCPToolError(message: "الوسيط text مطلوب (جزء من النص المطلوب).")
        }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        guard let image = session.renderPageImage(documentID: doc.id, pageIndex: index, scale: 3),
              let cgImage = image.cgImage else {
            throw MCPToolError(message: "تعذّر رسم الصفحة.")
        }
        let lines = await recogniseLines(in: cgImage)
        let normalizedQuery = normalizeForMatch(query)
        let queryWords = Set(normalizedQuery.split(separator: " ").map(String.init))
        var matched = lines.filter { normalizeForMatch($0.text).contains(normalizedQuery) }
        if matched.isEmpty, !queryWords.isEmpty {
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
        return (doc, index, rects, matched.prefix(6).map(\.text).joined(separator: " / "))
    }

    /// يبني ضربة PencilKit من نقاط بإحداثيات الصفحة.
    private static func makeStroke(points: [CGPoint], inkType: PKInk.InkType,
                                   color: UIColor, width: CGFloat, opacity: CGFloat = 1) -> PKStroke? {
        guard points.count >= 2 else { return nil }
        let safeWidth = max(width, 0.5)
        let controlPoints = points.enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: TimeInterval(index) * 0.008,
                          size: CGSize(width: safeWidth, height: safeWidth),
                          opacity: opacity, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(inkType, color: color),
                        path: PKStrokePath(controlPoints: controlPoints, creationDate: Date()))
    }

    private static func interpolatedPoints(from start: CGPoint, to end: CGPoint, step: CGFloat = 4) -> [CGPoint] {
        let length = hypot(end.x - start.x, end.y - start.y)
        let count = max(Int(length / step), 2)
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count)
            return CGPoint(x: start.x + (end.x - start.x) * t,
                           y: start.y + (end.y - start.y) * t)
        }
    }

    /// تعليم على نص: تسطير/تدوير/تظليل بضربات حبر حقيقية قابلة للتراجع.
    private static func annotateText(session: EditorSession, args: [String: Any],
                                     kind: String) async throws -> String {
        let found = try await matchedTextRects(session: session, args: args)
        let defaultHex = kind == "highlight" ? "#FFEB3B" : "#E53935"
        let color = UIColor(hex: stringArg(args, "colorHex") ?? defaultHex) ?? .systemRed
        var strokes: [PKStroke] = []
        for rect in found.rects {
            switch kind {
            case "underline":
                let y = rect.maxY + 2
                let pts = interpolatedPoints(from: CGPoint(x: rect.minX, y: y),
                                             to: CGPoint(x: rect.maxX, y: y))
                if let stroke = makeStroke(points: pts, inkType: .pen, color: color,
                                           width: CGFloat(doubleArg(args, "width") ?? 2.5)) {
                    strokes.append(stroke)
                }
            case "circle":
                let ellipse = rect.insetBy(dx: -10, dy: -7)
                let center = CGPoint(x: ellipse.midX, y: ellipse.midY)
                let pts: [CGPoint] = (0...48).map { i in
                    let angle = CGFloat(i) / 48 * 2 * .pi
                    return CGPoint(x: center.x + cos(angle) * ellipse.width / 2,
                                   y: center.y + sin(angle) * ellipse.height / 2)
                }
                if let stroke = makeStroke(points: pts, inkType: .pen, color: color,
                                           width: CGFloat(doubleArg(args, "width") ?? 2.5)) {
                    strokes.append(stroke)
                }
            default: // highlight
                let pts = interpolatedPoints(from: CGPoint(x: rect.minX, y: rect.midY),
                                             to: CGPoint(x: rect.maxX, y: rect.midY))
                if let stroke = makeStroke(points: pts, inkType: .marker, color: color,
                                           width: CGFloat(doubleArg(args, "width") ?? Double(max(rect.height * 0.95, 8))),
                                           opacity: 0.45) {
                    strokes.append(stroke)
                }
            }
        }
        guard !strokes.isEmpty else { throw MCPToolError(message: "تعذّر إنشاء علامة الحبر.") }
        let actionName = kind == "underline" ? "تسطير Muse" : (kind == "circle" ? "تدوير Muse" : "تظليل Muse")
        session.performPageEdit(documentID: found.doc.id, pageIndex: found.index, actionName: actionName) { page in
            var drawing = page.drawing
            drawing.strokes.append(contentsOf: strokes)
            page.drawing = drawing
        }
        session.save()
        let verb = kind == "underline" ? "سطّرت تحت" : (kind == "circle" ? "دوّرت حول" : "ظلّلت")
        return "\(verb): «\(found.matchedText)» في صفحة \(found.index + 1). (قابل للتراجع بـ undo)"
    }

    /// هل النص عربي؟ (لتتبّع السطر من اليمين إلى اليسار)
    private static func isArabic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    /// مهمة تتابع الإشارة الجارية (تُلغى عند clear_pointer أو إشارة جديدة).
    private static var sequenceTask: Task<Void, Never>?

    /// شرح سطراً سطراً: ينزلق المؤشر من خطوة إلى التالية ويتتبّع كل سطر مع عنوانه.
    private static func pointSequence(session: EditorSession, args: [String: Any]) async throws -> String {
        guard let rawSteps = args["steps"] as? [Any], !rawSteps.isEmpty else {
            throw MCPToolError(message: "الوسيط steps مطلوب: مصفوفة {text, label?, seconds?}.")
        }
        struct Step {
            let rects: [CGRect]; let label: String?; let seconds: Double
            let documentID: UUID; let pageIndex: Int; let matched: String; let rtl: Bool
        }
        var steps: [Step] = []
        var failures: [String] = []
        for raw in rawSteps.prefix(30) {
            guard let stepArgs = raw as? [String: Any] else { continue }
            do {
                let found = try await matchedTextRects(session: session, args: stepArgs)
                steps.append(Step(rects: found.rects,
                                  label: stringArg(stepArgs, "label"),
                                  seconds: min(max(doubleArg(stepArgs, "seconds") ?? 5, 1), 60),
                                  documentID: found.doc.id, pageIndex: found.index,
                                  matched: found.matchedText, rtl: isArabic(found.matchedText)))
            } catch let error as MCPToolError {
                failures.append(error.message.components(separatedBy: "\n").first ?? error.message)
            }
        }
        guard !steps.isEmpty else {
            throw MCPToolError(message: "لم تنجح أي خطوة. " + failures.joined(separator: " | "))
        }
        sequenceTask?.cancel()
        let total = steps.reduce(0) { $0 + $1.seconds }
        sequenceTask = Task { @MainActor in
            for step in steps {
                if Task.isCancelled { return }
                ClaudePointerState.shared.show(rects: step.rects, label: step.label,
                                               documentID: step.documentID, pageIndex: step.pageIndex,
                                               persistent: false, seconds: step.seconds + 0.4,
                                               rightToLeft: step.rtl)
                try? await Task.sleep(nanoseconds: UInt64(step.seconds * 1_000_000_000))
            }
        }
        var out = "بدأ تتابع الشرح: \(steps.count) خطوة، المؤشر ينزلق ويتتبّع كل سطر، المدة الكلية ~\(Int(total.rounded())) ثانية. الخطوات: "
            + steps.map { "«\($0.matched)»" }.joined(separator: " ← ")
        if !failures.isEmpty { out += "\nخطوات لم تُوجد: " + failures.joined(separator: " | ") }
        return out
    }

    /// انزلاق المؤشر إلى نقطة حرّة مطبّعة 0-1 في الصفحة الحالية.
    private static func movePointer(session: EditorSession, args: [String: Any]) throws -> String {
        guard let nx = doubleArg(args, "x"), let ny = doubleArg(args, "y") else {
            throw MCPToolError(message: "الوسيطان x و y مطلوبان (0-1).")
        }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let pageSize = doc.pages[index].pageSize
        let point = CGPoint(x: min(max(CGFloat(nx), 0), 1) * pageSize.width,
                            y: min(max(CGFloat(ny), 0), 1) * pageSize.height)
        let seconds = min(max(doubleArg(args, "seconds") ?? 6, 1), 60)
        sequenceTask?.cancel()
        ClaudePointerState.shared.move(to: point, label: stringArg(args, "label"),
                                       documentID: doc.id, pageIndex: index,
                                       persistent: boolArg(args, "persistent") ?? false,
                                       seconds: seconds)
        return "انزلق المؤشر إلى (\(String(format: "%.2f", nx))، \(String(format: "%.2f", ny))) في صفحة \(index + 1)."
    }

    private static func pointAtText(session: EditorSession, args: [String: Any],
                                    persistent: Bool) async throws -> String {
        let found = try await matchedTextRects(session: session, args: args)
        let seconds = min(max(doubleArg(args, "seconds") ?? 6, 1), 60)
        sequenceTask?.cancel()
        ClaudePointerState.shared.show(rects: found.rects,
                                       label: stringArg(args, "label"),
                                       documentID: found.doc.id, pageIndex: found.index,
                                       persistent: persistent, seconds: seconds,
                                       rightToLeft: isArabic(found.matchedText))
        return persistent
            ? "ظلّلت وأشرت بالماوس إلى: «\(found.matchedText)» في صفحة \(found.index + 1) (يبقى حتى clear_pointer)."
            : "أشرت بالماوس إلى: «\(found.matchedText)» في صفحة \(found.index + 1) لمدة \(Int(seconds)) ثوانٍ."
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
            sequenceTask?.cancel()
            ClaudePointerState.shared.clear()
            return "أُخفي مؤشر Muse والتظليل."

        case "point_sequence":
            return try await pointSequence(session: session, args: args)

        case "move_pointer":
            return try movePointer(session: session, args: args)

        case "underline_text":
            return try await annotateText(session: session, args: args, kind: "underline")

        case "circle_text":
            return try await annotateText(session: session, args: args, kind: "circle")

        case "highlight_line":
            return try await annotateText(session: session, args: args, kind: "highlight")

        case "draw_stroke":
            guard let rawPoints = args["points"] as? [[Any]], rawPoints.count >= 2 else {
                throw MCPToolError(message: "الوسيط points مطلوب: مصفوفة [x,y] مطبّعة 0-1.")
            }
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let pageSize = doc.pages[index].pageSize
            var points: [CGPoint] = []
            for pair in rawPoints {
                guard pair.count >= 2,
                      let nx = (pair[0] as? NSNumber)?.doubleValue,
                      let ny = (pair[1] as? NSNumber)?.doubleValue else { continue }
                points.append(CGPoint(x: min(max(CGFloat(nx), 0), 1) * pageSize.width,
                                      y: min(max(CGFloat(ny), 0), 1) * pageSize.height))
            }
            guard points.count >= 2 else {
                throw MCPToolError(message: "نقاط غير صالحة للرسم.")
            }
            // تنعيم: نقاط وسيطة حتى تكون الضربة متصلة
            var smooth: [CGPoint] = []
            for i in 0..<(points.count - 1) {
                smooth.append(contentsOf: interpolatedPoints(from: points[i], to: points[i + 1]).dropLast())
            }
            smooth.append(points[points.count - 1])
            let toolName = (stringArg(args, "tool") ?? "pen").lowercased()
            let inkType: PKInk.InkType = toolName == "highlighter" || toolName == "marker"
                ? .marker : (toolName == "pencil" ? .pencil : .pen)
            let defaultHex = inkType == .marker ? "#FFEB3B" : "#000000"
            let color = UIColor(hex: stringArg(args, "colorHex") ?? defaultHex) ?? .black
            let width = CGFloat(doubleArg(args, "width") ?? (inkType == .marker ? 14 : 3))
            guard let stroke = makeStroke(points: smooth, inkType: inkType, color: color,
                                          width: width, opacity: inkType == .marker ? 0.45 : 1) else {
                throw MCPToolError(message: "تعذّر إنشاء الضربة.")
            }
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "رسم Muse") { page in
                var drawing = page.drawing
                drawing.strokes.append(stroke)
                page.drawing = drawing
            }
            session.save()
            return "رسمت ضربة \(toolName) في صفحة \(index + 1). (قابلة للتراجع بـ undo)"

        case "erase_area":
            guard let nx = doubleArg(args, "x"), let ny = doubleArg(args, "y"),
                  let nw = doubleArg(args, "w"), let nh = doubleArg(args, "h") else {
                throw MCPToolError(message: "الوسائط x,y,w,h مطلوبة (مطبّعة 0-1).")
            }
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let pageSize = doc.pages[index].pageSize
            let rect = CGRect(x: CGFloat(nx) * pageSize.width, y: CGFloat(ny) * pageSize.height,
                              width: CGFloat(nw) * pageSize.width, height: CGFloat(nh) * pageSize.height)
            var removed = 0
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "محو Muse") { page in
                var drawing = page.drawing
                let before = drawing.strokes.count
                drawing.strokes = drawing.strokes.filter { !$0.renderBounds.intersects(rect) }
                removed = before - drawing.strokes.count
                page.drawing = drawing
            }
            session.save()
            return "محوت \(removed) ضربة حبر من المنطقة المحددة في صفحة \(index + 1). (قابل للتراجع بـ undo)"

        case "set_tool":
            guard let raw = stringArg(args, "tool")?.lowercased() else {
                throw MCPToolError(message: "الوسيط tool مطلوب: none|select|pen|highlighter|mouse")
            }
            let tool: BoardTool
            switch raw {
            case "none": tool = .none
            case "select", "selection": tool = .select
            case "pen", "pencil": tool = .pen
            case "highlighter", "marker": tool = .highlighter
            case "mouse", "pointer": tool = .mouse
            default:
                throw MCPToolError(message: "أداة غير معروفة: \(raw). المتاح: none|select|pen|highlighter|mouse")
            }
            guard let handler = MCPBridge.shared.setToolHandler else {
                throw MCPToolError(message: "المحرر غير مسجّل بعد؛ افتح ملفاً في الواجهة.")
            }
            handler(tool)
            return "بدّلت أداة المحرر إلى: \(tool.displayName)."

        case "undo":
            return session.undoImageEdit() ? "تراجعت عن آخر تعديل." : "لا شيء للتراجع عنه."

        case "redo":
            return session.redoImageEdit() ? "أعدت آخر تعديل متراجَع عنه." : "لا شيء لإعادته."

        case "write_note":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                throw MCPToolError(message: "الوسيط text مطلوب.")
            }
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let fontSize = CGFloat(doubleArg(args, "fontSize") ?? Double(PageMetrics.fontSize))
            session.performPageEdit(documentID: doc.id, pageIndex: index, actionName: "ملاحظة Muse") { page in
                let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
                let contentBottom = page.extras.texts
                    .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .map(\.rect.maxY).max() ?? writable.minY
                let tablesBottom = page.extras.tables.map(\.rect.maxY).max() ?? writable.minY
                let top = min(max(contentBottom, tablesBottom) + 14, writable.maxY - 60)
                let lineCount = max(text.components(separatedBy: "\n").count, 1)
                let charsPerLine = max(Int(writable.width / max(fontSize * 0.55, 1)), 10)
                let wrappedLines = text.components(separatedBy: "\n")
                    .reduce(0) { $0 + max(($1.count + charsPerLine - 1) / charsPerLine, 1) }
                let height = min(CGFloat(max(lineCount, wrappedLines)) * fontSize * 1.5 + 18,
                                 max(writable.maxY - top, 60))
                var note = BoardText(text: text,
                                     rect: CGRect(x: writable.minX, y: top,
                                                  width: writable.width, height: height),
                                     languageCode: "ar", fontSize: fontSize,
                                     isBold: boolArg(args, "bold") ?? false)
                if let colorHex = stringArg(args, "colorHex") {
                    note.styleRuns.append(TextStyleRun(location: 0,
                                                       length: (text as NSString).length,
                                                       colorHex: colorHex, fontSize: fontSize))
                }
                page.extras.texts.append(note)
            }
            session.save()
            return "كتبت الملاحظة في صفحة \(index + 1) من «\(doc.name)». (قابلة للتراجع بـ undo)"

        case "record_lesson":
            guard let rawSegments = args["segments"] as? [Any], !rawSegments.isEmpty else {
                throw MCPToolError(message: "الوسيط segments مطلوب: مصفوفة {text, point_text?, seconds?}.")
            }
            let segments: [LessonSegment] = rawSegments.compactMap { raw in
                guard let dict = raw as? [String: Any],
                      let text = dict["text"] as? String, !text.isEmpty else { return nil }
                return LessonSegment(text: text,
                                     pointText: dict["point_text"] as? String,
                                     seconds: doubleArg(dict, "seconds"))
            }
            guard !segments.isEmpty else {
                throw MCPToolError(message: "كل مقطع يحتاج text (نص التعليق الصوتي).")
            }
            let result = try await LessonVideoRecorder.shared.record(
                session: session, title: stringArg(args, "title") ?? "", segments: segments)
            return "اكتمل فيديو الشرح: \(result.fileName) — المدة \(Int(result.duration.rounded())) ثانية، "
                + (result.hasVoice ? "مع تعليق صوتي عربي، " : "بدون صوت (ترجمة فقط)، ")
                + (result.savedToPhotos ? "حُفظ في الصور وفي ملفات التطبيق (Lessons)." : "حُفظ في ملفات التطبيق (Lessons) ولم يُحفظ في الصور؛ فعّل صلاحية الصور من App Settings.")
                + " ظهر تنبيه الاكتمال مع زر مشاركة على جهاز عمر."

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
            serverSection
            webSection
            LessonVideoSettingsSection()
            tokenSection
            howToSection
            if copied {
                Section {
                    Text("نُسخ بنجاح").foregroundStyle(.green)
                }
            }
        }
        .navigationTitle("خادم MCP")
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var serverSection: some View {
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
    }

    private var webSection: some View {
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
    }

    private var tokenSection: some View {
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
    }

    private var howToSection: some View {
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
                    // أثناء الإشارة/التظليل يتحرك Muse في نافذة الاتصال كأنه يشرح بصوته.
                    if ["point_at_text", "highlight_text", "point_sequence", "move_pointer"].contains(name) {
                        ClaudeCallState.shared.speakBriefly()
                    }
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
            ClaudeCallState.shared.speakBriefly()
        case "speaking":
            // {"kind":"speaking","on":true/false}: حركة التكلم في نافذة الاتصال المصغّرة.
            let on = (payload["on"] as? Bool) ?? ((payload["on"] as? NSNumber)?.boolValue ?? false)
            ClaudeCallState.shared.setSpeaking(on)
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
            tabContent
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

    @ViewBuilder
    private var tabContent: some View {
        if panelTab == 0 {
            webTab
        } else {
            chatTab
        }
    }

    @ViewBuilder
    private var webTab: some View {
        MuseWebView()
            .frame(maxHeight: .infinity)
            .environment(\.layoutDirection, .leftToRight)
        if showWebKeyboard {
            Divider()
            GlobalKeyboardView(text: $webDraft, usesBindingOnly: true, showsFormatBar: false) {
                showWebKeyboard = false
            }
        }
    }

    @ViewBuilder
    private var chatTab: some View {
        messagesList
        Divider()
        inputBar
        if showKeyboard {
            GlobalKeyboardView(text: $draft, usesBindingOnly: true, showsFormatBar: false) {
                showKeyboard = false
            }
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
        // رأس اللوحة باتجاه يسار-يمين حتى يكون سهم التصغير أعلى اليسار دائماً
        // (يسار منطقة الكيبورد كما طلب عمر) ويصغّر إلى فقاعة Muse العائمة.
        HStack(spacing: 10) {
            Button { onClose() } label: {
                Image(systemName: "chevron.up.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("تصغير نافذة Muse إلى فقاعة عائمة أعلى اليسار")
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
        }
        .environment(\.layoutDirection, .leftToRight)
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
                        messageRow(message)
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

    private func messageRow(_ message: MuseChatMessage) -> some View {
        let mine = message.from == "omar"
        let bubble: Color = mine ? Color.accentColor : Color(uiColor: .secondarySystemBackground)
        let foreground: Color = mine ? Color.white : Color.primary
        return HStack {
            if mine { Spacer(minLength: 40) }
            Text(message.text)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(bubble)
                .foregroundStyle(foreground)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            if !mine { Spacer(minLength: 40) }
        }
        .id(message.id)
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


// MARK: - Muse call state (حالة التكلم/الاستماع لنافذة الاتصال)

/// حالة نافذة اتصال Muse المصغّرة: هل يتكلم الآن (حركة الفم والموجات)
/// وهل يستمع. تُشغَّل من الترحيل {"kind":"speaking","on":true/false}
/// وتلقائياً 6 ثوانٍ عند وصول رسالة من Muse أو تنفيذ إشارة/تظليل.
@MainActor
final class ClaudeCallState: ObservableObject {
    static let shared = ClaudeCallState()

    @Published private(set) var isSpeaking = false
    @Published var isListening = false

    private var autoStopTask: Task<Void, Never>?

    private init() {}

    func setSpeaking(_ on: Bool) {
        autoStopTask?.cancel()
        autoStopTask = nil
        isSpeaking = on
    }

    /// حركة تكلم مؤقتة (افتراضياً 6 ثوانٍ) ثم تتوقف وحدها.
    func speakBriefly(seconds: Double = 6) {
        autoStopTask?.cancel()
        isSpeaking = true
        autoStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { return }
            self?.isSpeaking = false
        }
    }

    func stopAll() {
        autoStopTask?.cancel()
        autoStopTask = nil
        isSpeaking = false
        isListening = false
    }
}

// MARK: - Mini Muse call card (نافذة اتصال Muse المصغّرة أثناء الشرح)

/// نافذة Muse المصغّرة بشكل واجهة الاتصال نفسها: بطاقة مدوّرة فيها صورة
/// Muse بالسماعات أمام اللابتوب تتحرك وتتنفس، وفمها يتوهج وينبض مع موجات
/// الصوت عند التكلم، وأسفلها شريط أزرار (إنهاء أحمر، ميكروفون، سماعة).
/// قابلة للسحب وتغيير الحجم من الزاوية أو بالقرص، ونقر الصورة يوسّعها
/// إلى تقسيم الشاشة، والضغط المطوّل ينسخ معلومات الربط.
struct ClaudeMiniBubbleView: View {
    let containerSize: CGSize
    let onExpand: () -> Void
    let onLongPress: () -> Void
    var onHangup: () -> Void = {}
    var onMic: () -> Void = {}

    @ObservedObject private var relay = MuseRelayManager.shared
    @ObservedObject private var call = ClaudeCallState.shared
    @AppStorage("CivilBoard.Claude.BubbleX2") private var storedX: Double = -1
    @AppStorage("CivilBoard.Claude.BubbleY2") private var storedY: Double = -1
    @AppStorage("CivilBoard.Claude.CallCardWidth2") private var storedWidth: Double = 170
    @State private var dragOffset: CGSize = .zero
    @State private var liveWidth: CGFloat? = nil
    @State private var pinchStartWidth: CGFloat? = nil

    private var cardWidth: CGFloat {
        let base = liveWidth ?? CGFloat(storedWidth)
        let maxWidth = containerSize.width > 0 ? min(containerSize.width - 16, 420) : 420
        return min(max(base, 140), max(maxWidth, 140))
    }
    private var cardHeight: CGFloat { cardWidth * 230 / 170 }
    private var imageHeight: CGFloat { cardHeight - 64 }

    /// صورة Muse من موارد الحزمة، مع بديل أيقونة إن غابت.
    /// الصورة محفوظة Base64 نصياً (claude-avatar.b64) لأن أداة الرفع لا تقبل
    /// الملفات الثنائية؛ تُفكّ هنا إلى UIImage. وإن وُجد jpg مباشرة يُستخدم.
    private static let avatarImage: UIImage? = {
        if let url = Bundle.module.url(forResource: "claude-avatar", withExtension: "jpg"),
           let image = UIImage(contentsOfFile: url.path) {
            return image
        }
        guard let url = Bundle.module.url(forResource: "claude-avatar", withExtension: "b64"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let cleaned = text.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return UIImage(data: data)
    }()

    private var baseCenter: CGPoint {
        // الافتراضي أعلى اليسار تحت الشريط العلوي، قرب سهم التصغير ويسار منطقة الكيبورد،
        // حتى يرى عمر Muse أثناء الشرح بعد تصغير النافذة.
        let fallback = CGPoint(x: cardWidth / 2 + 14,
                               y: cardHeight / 2 + 92)
        guard storedX >= 0, storedY >= 0, containerSize.width > 0, containerSize.height > 0 else {
            return fallback
        }
        return CGPoint(x: CGFloat(storedX) * containerSize.width,
                       y: CGFloat(storedY) * containerSize.height)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, cardWidth / 2 + 6), max(containerSize.width - cardWidth / 2 - 6, cardWidth / 2 + 6)),
                y: min(max(point.y, cardHeight / 2 + 6), max(containerSize.height - cardHeight / 2 - 6, cardHeight / 2 + 6)))
    }

    var body: some View {
        let center = clamped(CGPoint(x: baseCenter.x + dragOffset.width,
                                     y: baseCenter.y + dragOffset.height))
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            card(time: t)
        }
        .frame(width: cardWidth, height: cardHeight)
        .position(center)
        .gesture(
            MagnificationGesture()
                .onChanged { value in
                    if pinchStartWidth == nil { pinchStartWidth = cardWidth }
                    liveWidth = (pinchStartWidth ?? cardWidth) * value
                }
                .onEnded { _ in
                    storedWidth = Double(cardWidth)
                    liveWidth = nil
                    pinchStartWidth = nil
                }
        )
        .accessibilityLabel("نافذة اتصال Muse: انقر الصورة للتوسيع، اسحب للتحريك، اقرص أو اسحب الزاوية لتغيير الحجم")
        .transition(.scale.combined(with: .opacity))
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: Card subviews (مقسّمة حتى لا يتجاوز المترجم حد فحص الأنواع)

    private struct CardAnim {
        var time: TimeInterval
        var bob: CGFloat
        var sway: CGFloat
        var tilt: Double
        var blink: Double
        var breathe: CGFloat
        var mouthPulse: Double
        var ringPulse: Double
    }

    private func animParams(time t: TimeInterval) -> CardAnim {
        let speaking = call.isSpeaking
        let speed: Double = speaking ? 7.0 : 1.6
        let bob = CGFloat(sin(t * speed) * (speaking ? 7.0 : 4.0))
        let sway = CGFloat(sin(t * (speaking ? 2.6 : 1.1)) * (speaking ? 7.0 : 4.0))
        let tilt = sin(t * (speaking ? 2.2 : 0.9)) * (speaking ? 3.2 : 1.8)
        let blinkPhase = t.truncatingRemainder(dividingBy: 3.4)
        let blink = blinkPhase < 0.16 ? sin(blinkPhase / 0.16 * Double.pi) : 0.0
        let breathe = CGFloat(1.03 + sin(t * (speaking ? 3.5 : 1.6)) * (speaking ? 0.045 : 0.028))
        let mouthPulse = speaking ? (0.5 + 0.5 * sin(t * 11.0)) : 0.0
        let ringPulse = speaking ? (0.5 + 0.5 * sin(t * 4.0)) : 0.0
        return CardAnim(time: t, bob: bob, sway: sway, tilt: tilt, blink: blink,
                        breathe: breathe, mouthPulse: mouthPulse, ringPulse: ringPulse)
    }

    private func card(time t: TimeInterval) -> some View {
        let anim = animParams(time: t)
        return ZStack {
            speakingRing(anim)
            cardBody(anim)
            resizeHandle
        }
        .frame(width: cardWidth, height: cardHeight)
    }

    @ViewBuilder
    private func speakingRing(_ anim: CardAnim) -> some View {
        if call.isSpeaking {
            RoundedRectangle(cornerRadius: 30)
                .stroke(Color.accentColor.opacity(0.55 - anim.ringPulse * 0.4), lineWidth: 3)
                .scaleEffect(CGFloat(1.0 + anim.ringPulse * 0.035))
        }
    }

    private func cardBody(_ anim: CardAnim) -> some View {
        VStack(spacing: 0) {
            avatarArea(anim)
            controlsRow
        }
        .frame(width: cardWidth, height: cardHeight)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Color.black.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.30), radius: 12, y: 5)
    }

    private func avatarArea(_ anim: CardAnim) -> some View {
        ZStack {
            Color.white
            avatarImageView(anim)
            mouthGlow(anim)
            eyelids(anim)
            VStack {
                Spacer()
                waveform(time: anim.time)
                    .padding(.bottom, 8)
            }
            statusDot
        }
        .frame(width: cardWidth, height: imageHeight)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { onExpand() }
        .onLongPressGesture(minimumDuration: 0.6) { onLongPress() }
        .gesture(avatarDragGesture)
    }

    @ViewBuilder
    private func avatarImageView(_ anim: CardAnim) -> some View {
        if let image = Self.avatarImage {
            let fullHeight = cardWidth * 468 / 287
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: cardWidth, height: fullHeight)
                .scaleEffect(x: anim.breathe, y: anim.breathe * CGFloat(1.0 - anim.blink * 0.035), anchor: .center)
                .rotationEffect(.degrees(anim.tilt))
                .offset(x: anim.sway, y: anim.bob - (fullHeight - imageHeight) / 2)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .scaleEffect(anim.breathe)
                .rotationEffect(.degrees(anim.tilt))
                .offset(x: anim.sway, y: anim.bob)
        }
    }

    private func mouthGlow(_ anim: CardAnim) -> some View {
        let idle: Double = 0.10 + 0.05 * (0.5 + 0.5 * sin(anim.time * 1.6))
        let opacity: Double = call.isSpeaking ? 0.25 + anim.mouthPulse * 0.45 : idle
        let width = cardWidth * CGFloat(0.16 + anim.mouthPulse * 0.05)
        let height = cardWidth * CGFloat(0.10 + anim.mouthPulse * 0.04)
        return Ellipse()
            .fill(Color.orange.opacity(opacity))
            .frame(width: width, height: height)
            .blur(radius: 6)
            .position(x: cardWidth * 0.50, y: imageHeight * 0.58 + anim.bob)
    }

    @ViewBuilder
    private func eyelids(_ anim: CardAnim) -> some View {
        if anim.blink > 0.02 {
            ForEach([0.435, 0.565], id: \.self) { eyeX in
                Capsule()
                    .fill(Color(red: 0.93, green: 0.82, blue: 0.70).opacity(0.95))
                    .frame(width: cardWidth * 0.075,
                           height: max(2, cardWidth * 0.045 * CGFloat(anim.blink)))
                    .position(x: cardWidth * CGFloat(eyeX) + anim.sway,
                              y: imageHeight * 0.42 + anim.bob)
            }
        }
    }

    private var statusDot: some View {
        VStack {
            HStack {
                Spacer()
                Circle()
                    .fill(relay.isConnected ? Color.green : Color.gray)
                    .frame(width: 13, height: 13)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .padding(10)
            }
            Spacer()
        }
    }

    private var avatarDragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in dragOffset = value.translation }
            .onEnded { value in finishAvatarDrag(translation: value.translation) }
    }

    private func finishAvatarDrag(translation: CGSize) {
        let raw = clamped(CGPoint(x: baseCenter.x + translation.width,
                                  y: baseCenter.y + translation.height))
        // التصاق بأقرب زاوية مثل PiP واتساب
        let snapX = raw.x < containerSize.width / 2 ? cardWidth / 2 + 12 : containerSize.width - cardWidth / 2 - 12
        let snapY = raw.y < containerSize.height / 2 ? max(raw.y, cardHeight / 2 + 70) : min(raw.y, containerSize.height - cardHeight / 2 - 70)
        let target = clamped(CGPoint(x: snapX, y: snapY))
        if containerSize.width > 0, containerSize.height > 0 {
            storedX = Double(target.x / containerSize.width)
            storedY = Double(target.y / containerSize.height)
        }
        dragOffset = .zero
    }

    private func controlButton(icon: String, color: Color, label: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var controlsRow: some View {
        HStack(spacing: cardWidth * 0.14) {
            controlButton(icon: "phone.down.fill", color: .red,
                          label: "إنهاء وإخفاء نافذة Muse") {
                call.stopAll()
                onHangup()
            }
            controlButton(icon: call.isListening ? "mic.fill" : "mic.slash.fill",
                          color: call.isListening ? Color.green : Color.primary,
                          label: "الميكروفون والمحادثة السريعة") {
                call.isListening.toggle()
                onMic()
            }
            controlButton(icon: call.isSpeaking ? "speaker.wave.2.fill" : "speaker.slash.fill",
                          color: call.isSpeaking ? Color.accentColor : Color.primary,
                          label: "حركة التكلم") {
                call.setSpeaking(!call.isSpeaking)
            }
        }
        .frame(width: cardWidth - 24, height: 52)
        .background(Color.white)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .padding(.vertical, 6)
    }

    private var resizeHandle: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.accentColor.opacity(0.85))
                    .clipShape(Circle())
                    .padding(6)
                    .gesture(resizeDragGesture)
                    .accessibilityLabel("اسحب لتغيير حجم نافذة Muse")
            }
        }
        .frame(width: cardWidth, height: cardHeight)
    }

    private var resizeDragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if pinchStartWidth == nil { pinchStartWidth = cardWidth }
                liveWidth = (pinchStartWidth ?? cardWidth) + value.translation.width
            }
            .onEnded { _ in
                storedWidth = Double(cardWidth)
                liveWidth = nil
                pinchStartWidth = nil
            }
    }

    private func waveform(time t: TimeInterval) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<9, id: \.self) { bar in
                waveformBar(bar: bar, time: t)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.08))
        .clipShape(Capsule())
    }

    private func waveformBar(bar: Int, time t: TimeInterval) -> some View {
        let active = call.isSpeaking || call.isListening
        let level: Double = active
            ? 0.35 + 0.65 * abs(sin(t * 6.0 + Double(bar) * 0.85))
            : 0.25 + 0.35 * abs(sin(t * 2.2 + Double(bar) * 0.85))
        let color: Color = call.isSpeaking ? Color.accentColor : Color.green
        return Capsule()
            .fill(color.opacity(active ? 0.95 : 0.65))
            .frame(width: 4, height: CGFloat(6 + level * 20))
    }
}
