import SwiftUI
import UIKit
import Network
import CryptoKit
import PencilKit
import WebKit
import Vision

/// نانو ثانية آمنة لأي مدة نوم: NaN/inf/قيمة ضخمة في
/// UInt64(seconds * 1e9) تنهار فوراً؛ تُثبّت هنا مركزياً.
func boardSafeSleepNanoseconds(_ seconds: Double) -> UInt64 {
    guard seconds.isFinite else { return 0 }
    return UInt64(min(max(seconds, 0), 3600) * 1_000_000_000)
}

enum ClaudePhysicalSide { case left, right }

extension ClaudeWindowState {
    /// إلصاق فيزيائي: اليسار يعني حافة الشاشة اليسرى فعلياً (x صغير) رغم RTL.
    func snapPhysical(side: ClaudePhysicalSide) {
        isVisible = true
        minimized = false
        let targetX = side == .left ? 0.01 : max(0.01, 0.99 - w)
        apply(x: targetX, y: y, w: w, h: h, animated: true)
    }
}

/// تغذية بصرية عند ضغط أزرار رأس النافذة: تكبير خفيف وخلفية.
struct ClaudeHeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(Color.accentColor.opacity(configuration.isPressed ? 0.22 : 0)))
            .scaleEffect(configuration.isPressed ? 1.12 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - MCP bridge (ربط خادم MCP بحالة التطبيق الحية)

/// جسر صغير تسجّل فيه الواجهة نفسها حتى تصل أدوات MCP إلى الجلسة الحالية.
@MainActor
final class MCPBridge {
    static let shared = MCPBridge()
    weak var session: EditorSession?
    weak var library: LibraryStore?
    /// يفتح مستنداً في المحرر (يضبطه ContentView).
    var openDocumentHandler: ((UUID) -> Void)?
    /// يغلق الملف الحالي ويرجع للمكتبة (يضبطه ContentView)؛ الربط يبقى شغالاً.
    var closeDocumentHandler: (() -> Void)?
    /// الشاشة الحالية: library أو editor (يحدّثها ContentView).
    var currentScreen: String = "library"
    /// يبدّل أداة المحرر الحالية (يضبطه BoardEditorView) حتى يستخدم Muse كل أدوات التطبيق.
    var setToolHandler: ((BoardTool) -> Void)?
    private init() {}
}

// MARK: - Muse window state (حالة نافذة Muse المشتركة: الواجهة + أدوات MCP)

/// حالة نافذة Muse العائمة كمصدر واحد للحقيقة: BoardEditorView يعرضها ويسحبها،
/// وأدوات MCP (set_window/minimize_window/...) تحرّكها عن بُعد عبر الربط،
/// فيشاهد عمر النافذة تصغر وتتحرك مباشرة وهو يتفرج فقط.
/// الإحداثيات كسور 0-1 من حجم الشاشة، محفوظة في UserDefaults بنفس مفاتيح AppStorage القديمة،
/// ومقيّدة دائماً داخل الشاشة بهامش >= 8pt (نفس تقييد 1.0.36).
@MainActor
final class ClaudeWindowState: ObservableObject {
    static let shared = ClaudeWindowState()

    @Published var x: Double
    @Published var y: Double
    @Published var w: Double
    @Published var h: Double
    @Published var minimized: Bool
    @Published var isVisible = false
    var prevFrame: String {
        didSet { UserDefaults.standard.set(prevFrame, forKey: "CivilBoard.Claude.PrevFrame") }
    }
    /// آخر حجم شاشة معروف من GeometryReader في المحرر (للتقييد بهامش 8pt الحقيقي).
    var screenSize: CGSize = .zero

    private init() {
        let d = UserDefaults.standard
        x = d.object(forKey: "CivilBoard.Claude.FrameX") as? Double ?? 0
        y = d.object(forKey: "CivilBoard.Claude.FrameY") as? Double ?? 0
        w = d.object(forKey: "CivilBoard.Claude.FrameW") as? Double ?? 1
        h = d.object(forKey: "CivilBoard.Claude.FrameH") as? Double ?? 0.5
        minimized = d.bool(forKey: "CivilBoard.Claude.Minimized")
        prevFrame = d.string(forKey: "CivilBoard.Claude.PrevFrame") ?? ""
    }

    private var effectiveScreenSize: CGSize {
        screenSize.width > 1 && screenSize.height > 1 ? screenSize : UIScreen.main.bounds.size
    }

    /// نفس حساب التقييد في 1.0.36: داخل الشاشة كلياً بهامش >= 8pt، حد أدنى 0.24x0.18.
    static func clampedValues(x: Double, y: Double, w: Double, h: Double,
                              width W: CGFloat, height H: CGFloat)
        -> (x: Double, y: Double, w: Double, h: Double) {
        let mx = Double(8 / max(W, 1))
        let my = Double(8 / max(H, 1))
        let maxW = max(1 - 2 * mx, 0.1)
        let maxH = max(1 - 2 * my, 0.1)
        // حد أدنى بالنقاط لا بالكسور: النافذة المصغّرة تبقى مقروءة
        // مهما صغُرت هندسة العرض (تكبير/تصغير الموقع أو الصفحة).
        let minW = min(max(0.24, Double(300 / max(W, 1))), maxW)
        let minH = min(max(0.18, Double(320 / max(H, 1))), maxH)
        let cw = w.isFinite ? min(max(w, minW), maxW) : maxW
        let ch = h.isFinite ? min(max(h, minH), maxH) : min(0.5, maxH)
        let cx = x.isFinite ? min(max(x, mx), max(mx, 1 - mx - cw)) : mx
        let cy = y.isFinite ? min(max(y, my), max(my, 1 - my - ch)) : my
        return (cx, cy, cw, ch)
    }

    func clampedCurrent(width W: CGFloat, height H: CGFloat)
        -> (x: Double, y: Double, w: Double, h: Double) {
        Self.clampedValues(x: x, y: y, w: w, h: h, width: W, height: H)
    }

    private func persist() {
        let d = UserDefaults.standard
        d.set(x, forKey: "CivilBoard.Claude.FrameX")
        d.set(y, forKey: "CivilBoard.Claude.FrameY")
        d.set(w, forKey: "CivilBoard.Claude.FrameW")
        d.set(h, forKey: "CivilBoard.Claude.FrameH")
        d.set(minimized, forKey: "CivilBoard.Claude.Minimized")
    }

    /// يطبّق إطاراً جديداً مقيّداً داخل الشاشة؛ animated=true ليرى عمر الحركة مباشرة.
    func apply(x newX: Double, y newY: Double, w newW: Double, h newH: Double,
               width W: CGFloat? = nil, height H: CGFloat? = nil, animated: Bool = false) {
        let size = effectiveScreenSize
        let c = Self.clampedValues(x: newX, y: newY, w: newW, h: newH,
                                   width: W ?? size.width, height: H ?? size.height)
        let assign = { self.x = c.x; self.y = c.y; self.w = c.w; self.h = c.h }
        if animated {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { assign() }
        } else {
            assign()
        }
        persist()
    }

    func clamp(width W: CGFloat, height H: CGFloat) {
        apply(x: x, y: y, w: w, h: h, width: W, height: H)
    }

    /// النصف العلوي (تقسيم الشاشة) بهامش 8pt.
    func reset(animated: Bool = false, width W: CGFloat? = nil, height H: CGFloat? = nil) {
        let size = effectiveScreenSize
        let width = W ?? size.width
        let height = H ?? size.height
        let mx = Double(8 / max(width, 1))
        let my = Double(8 / max(height, 1))
        minimized = false
        apply(x: mx, y: my, w: 1 - 2 * mx, h: 0.5 - my,
              width: width, height: height, animated: animated)
        persist()
    }

    /// إطار محفوظ خارج الشاشة/غير صالح يعاد للنصف العلوي، والصحيح يقيّد فقط.
    func validate(width W: CGFloat, height H: CGFloat) {
        screenSize = CGSize(width: W, height: H)
        let mx = Double(8 / max(W, 1))
        let my = Double(8 / max(H, 1))
        let eps = 0.001
        let valid = x.isFinite && y.isFinite && w.isFinite && h.isFinite
            && w >= 0.24 - eps && h >= 0.18 - eps
            && x >= mx - eps && y >= my - eps
            && x + w <= 1 - mx + eps
            && y + h <= 1 - my + eps
        if valid {
            clamp(width: W, height: H)
        } else {
            reset(width: W, height: H)
        }
    }

    private func isValidFrame(_ v: [Double], width W: CGFloat, height H: CGFloat) -> Bool {
        let mx = Double(8 / max(W, 1))
        let my = Double(8 / max(H, 1))
        let eps = 0.001
        return v.count == 4 && v.allSatisfy { $0.isFinite }
            && v[2] >= 0.24 - eps && v[3] >= 0.18 - eps
            && v[0] >= mx - eps && v[1] >= my - eps
            && v[0] + v[2] <= 1 - mx + eps
            && v[1] + v[3] <= 1 - my + eps
    }

    /// تصغير إلى نافذة صغيرة أعلى اليسار (نفس سلوك زر التصغير في الواجهة).
    func minimize(animated: Bool = true) {
        let size = effectiveScreenSize
        let disp = clampedCurrent(width: size.width, height: size.height)
        if !minimized {
            prevFrame = "\(disp.x),\(disp.y),\(disp.w),\(disp.h)"
        }
        isVisible = true
        let mx = Double(8 / max(size.width, 1))
        let my = Double(8 / max(size.height, 1))
        apply(x: mx, y: max(my, 0.06),
              w: Double(340 / max(size.width, 1)),
              h: Double(360 / max(size.height, 1)), animated: animated)
        minimized = true
        persist()
    }

    /// استعادة ما قبل التصغير إن كان صالحاً، وإلا النصف العلوي.
    func restore(animated: Bool = true) {
        let size = effectiveScreenSize
        isVisible = true
        minimized = false
        let v = prevFrame.split(separator: ",").compactMap { Double($0) }
        if isValidFrame(v, width: size.width, height: size.height) {
            apply(x: v[0], y: v[1], w: v[2], h: v[3], animated: animated)
        } else {
            reset(animated: animated)
        }
        persist()
    }

    func toggleMinimize(animated: Bool = true) {
        if minimized { restore(animated: animated) } else { minimize(animated: animated) }
    }

    /// تكبير إلى النصف العلوي وإظهار النافذة.
    func maximize(animated: Bool = true) {
        isVisible = true
        reset(animated: animated)
    }

    var frameDescription: String {
        let size = effectiveScreenSize
        let c = clampedCurrent(width: size.width, height: size.height)
        func f(_ v: Double) -> String { String(format: "%.3f", v) }
        return "x=\(f(c.x)), y=\(f(c.y)), width=\(f(c.w)), height=\(f(c.h)), "
            + "minimized=\(minimized), visible=\(isVisible)"
    }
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
    /// مدة البقاء على هذا السطر (مزامنة مع الكلام): التتبّع يمتد عليها كاملة.
    @Published private(set) var dwellSeconds: Double = 8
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
              persistent: Bool, seconds: Double, rightToLeft: Bool = true,
              pageSize: BoardPageSize? = nil) {
        // النافذة تبتعد وحدها إن غطّت السطر المشروح ثم تعود.
        if let pageSize, let first = rects.first, !persistent {
            ClaudeWindowState.shared.avoidFocus(
                fractionX: Double(first.midX / max(pageSize.width, 1)),
                fractionY: Double(first.midY / max(pageSize.height, 1)),
                seconds: seconds)
        }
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
        dwellSeconds = max(seconds, 1)
        freePoint = nil
        // آخر موضع هو نهاية التتبّع، فينزلق المؤشر التالي منه بلا قفزة للخلف.
        if let last = rects.last {
            lastPoint = CGPoint(x: rightToLeft ? last.minX : last.maxX, y: last.midY)
        } else {
            lastPoint = startPoint(for: rects, rtl: rightToLeft)
        }
        scheduleClear(id: id, persistent: persistent, seconds: seconds)
    }

    /// ينزلق بالمؤشر إلى نقطة حرّة في الصفحة (move_pointer).
    func move(to point: CGPoint, label: String?, documentID: UUID, pageIndex: Int,
              persistent: Bool, seconds: Double, pageSize: BoardPageSize? = nil) {
        if let pageSize, !persistent {
            ClaudeWindowState.shared.avoidFocus(
                fractionX: Double(point.x / max(pageSize.width, 1)),
                fractionY: Double(point.y / max(pageSize.height, 1)),
                seconds: seconds)
        }
        let id = UUID()
        showID = id
        glideFrom = lastPoint
        startedAt = Date()
        rects = []
        self.label = label
        self.documentID = documentID
        self.pageIndex = pageIndex
        self.persistent = persistent
        dwellSeconds = max(seconds, 1)
        freePoint = point
        lastPoint = point
        scheduleClear(id: id, persistent: persistent, seconds: seconds)
    }

    private func scheduleClear(id: UUID, persistent: Bool, seconds: Double) {
        if !persistent {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(max(seconds, 0.5)))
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

    /// موضع المؤشر عند زمن معيّن: انزلاق ناعم ثم تتبّع كل سطور النص
    /// بترتيب القراءة وبسرعة ثابتة تمتد مدة الكلام كاملة، بلا اهتزاز.
    private func cursorPoint(at date: Date) -> CGPoint? {
        let elapsed = max(date.timeIntervalSince(state.startedAt), 0)
        let target: CGPoint
        if let first = state.rects.first {
            target = CGPoint(x: state.rightToLeft ? first.maxX : first.minX, y: first.midY)
        } else if let free = state.freePoint {
            target = free
        } else {
            return nil
        }
        // مرحلة الانزلاق من الموضع السابق إلى بداية الهدف
        let glideDuration = 0.9
        if elapsed < glideDuration, let from = state.glideFrom {
            let t = elapsed / glideDuration
            // smootherstep: بلا نفضة عند الانطلاق أو الوصول.
            let eased = CGFloat(t * t * t * (t * (t * 6 - 15) + 10))
            let lift = min(abs(target.y - from.y) * 0.25, 12)
            let arc = CGFloat(sin(t * .pi)) * -lift
            return CGPoint(x: from.x + (target.x - from.x) * eased,
                           y: from.y + (target.y - from.y) * eased + arc)
        }
        // مرحلة التتبّع: يمشي على كل السطور (لا الأول فقط) بسرعة قراءة
        // ثابتة موزّعة على مدة الكلام، فلا يسبق الصوت ولا يقف جامداً.
        if !state.rects.isEmpty {
            let travel = max(state.dwellSeconds - glideDuration, 1.5)
            let raw = (elapsed - glideDuration) / travel
            let progress: Double
            if state.persistent {
                let cycle = raw.truncatingRemainder(dividingBy: 2)
                progress = cycle < 1 ? cycle : 2 - cycle
            } else {
                progress = min(max(raw, 0), 1)
            }
            return tracePoint(progress: CGFloat(progress))
        }
        // نقطة حرّة: يقف ثابتاً كيد المعلّم، بلا اهتزاز دائري.
        return target
    }

    /// نقطة عند كسر progress من مجموع أطوال السطور، بترتيب القراءة.
    private func tracePoint(progress: CGFloat) -> CGPoint? {
        let rects = state.rects
        guard !rects.isEmpty else { return nil }
        let total = rects.reduce(CGFloat(0)) { $0 + max($1.width, 1) }
        var remaining = progress * total
        for rect in rects {
            let width = max(rect.width, 1)
            if remaining <= width {
                let x = state.rightToLeft ? rect.maxX - remaining : rect.minX + remaining
                return CGPoint(x: x, y: rect.midY)
            }
            remaining -= width
        }
        let last = rects[rects.count - 1]
        return CGPoint(x: state.rightToLeft ? last.minX : last.maxX, y: last.midY)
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
        let cursor = cursorPoint(at: date)
        return ZStack {
            highlightRects
            cursorGlow(cursor: cursor)
            cursorArrow(cursor: cursor)
            labelBubble
        }
        .frame(width: pageSize.width, height: pageSize.height)
    }

    // تظليل ثابت بلا نبض كل إطار (النبض كان يبدو اهتزازاً ويعيد الرسم).
    private var highlightRects: some View {
        ForEach(Array(state.rects.enumerated()), id: \.offset) { _, rect in
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.yellow.opacity(0.34))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.orange, lineWidth: 2)
                )
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
    }

    @ViewBuilder
    private func cursorGlow(cursor: CGPoint?) -> some View {
        // توهّج خفيف بلا blur: الـblur كل إطار عند 120Hz يثقل الرسم.
        if let cursor, let line = state.rects.first(where: { abs($0.midY - cursor.y) < 2 }) {
            let x = min(max(cursor.x, line.minX + 20), max(line.maxX - 20, line.minX + 20))
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.orange.opacity(0.26))
                .frame(width: 56, height: line.height + 8)
                .position(x: x, y: line.midY)
        }
    }

    @ViewBuilder
    private func cursorArrow(cursor: CGPoint?) -> some View {
        if let cursor {
            Circle()
                .stroke(Color.orange.opacity(0.65), lineWidth: 2)
                .frame(width: 26, height: 26)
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
                .rotationEffect(.degrees(-6))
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
        Window tools (Muse moves/resizes its own panel live): set_window {x,y,width,height fractions 0-1, any subset}, minimize_window {}, maximize_window {}, reset_window {}, get_window {}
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
             "description": "Write formatted text LIVE in front of Omar as its OWN positioned text box, never stacked over printed lines: characters form progressively at speaking pace with a caret (mode=pen for moving pen handwriting), never appearing ready-made. Optional seconds stretches typing to your speech, pace multiplies speed, animate=false for instant. Optional x,y,width,height fractions 0-1 (x=0 physical left); without x/y auto-places in first empty area via OCR. Window auto-moves aside while writing and returns. Returns box id/index/position.",
             "inputSchema": schema([
                "text": prop("string", "Text to insert"),
                "x": prop("number", "Optional left edge, fraction 0-1 of page width (physical left)"),
                "y": prop("number", "Optional top edge, fraction 0-1 of page height"),
                "width": prop("number", "Optional box width, fraction 0-1 of page width"),
                "height": prop("number", "Optional box height, fraction 0-1 of page height"),
                "colorHex": prop("string", "Optional hex color like #FF0000"),
                "fontSize": prop("number", "Optional font size, default 12"),
                "bold": prop("boolean", "Optional bold"),
                "italic": prop("boolean", "Optional italic"),
                "underline": prop("boolean", "Optional underline"),
                "mode": prop("string", "typed (default, speech pace) or pen (live handwriting)"),
                "seconds": prop("number", "Stretch live writing to this many seconds (sync to speech)"),
                "pace": prop("number", "Speed multiplier, default 1"),
                "animate": prop("boolean", "Live writing, default true")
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
             "description": "Add a real table to current page in the single unified style (white, gray borders, no alternating rows); style is accepted for compatibility and ignored. Optional cells as array of rows of strings, fontSize, lineSpacing, textColorHex. Defaults use the last font size and line spacing Omar set.",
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
             "description": "Explain line by line SYNCED TO SPEECH: pointer never runs ahead of voice. Each step dwell = max(2.5, spokenWords/2.2)/pace seconds (pace default 0.55 = slow teacher pace), cursor glides along the line over the whole dwell, highlight stays until next step. steps: {text, label?, speech?, seconds?}; optional pace, start_delay_ms (default 600).",
             "inputSchema": schema([
                "steps": ["type": "array", "description": "Array of {text, label?, seconds?}",
                          "items": ["type": "object", "properties": [
                              "text": prop("string", "Substring of the line to point at"),
                              "label": prop("string", "Optional explanation label for this step"),
                              "seconds": prop("number", "Seconds on this step, default 5")
                          ], "required": ["text"]]],
                "pace": prop("number", "Speech pace multiplier, default 0.55 (smaller = slower)"),
                "start_delay_ms": prop("number", "Delay before first step ms, default 600")
             ], required: ["steps"])],
            ["name": "explain_sync",
             "description": "Speech-synced explanation: segments [{text (spoken words), point_text (line to point at)}], optional pace (default 0.55) and start_delay_ms. Pointer dwell per segment matches speaking time and traces the line over it.",
             "inputSchema": schema([
                "segments": ["type": "array", "description": "Array of {text, point_text}",
                          "items": ["type": "object", "properties": [
                              "text": prop("string", "Spoken explanation words for timing"),
                              "point_text": prop("string", "Substring of line to point at")
                          ], "required": ["text", "point_text"]]],
                "pace": prop("number", "Default 0.55"),
                "start_delay_ms": prop("number", "Default 600")
             ], required: ["segments"])],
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
             "description": "Write a note/summary/translation/explanation as a new positioned text box. Optional x,y,width,height fractions 0-1 of the page for exact placement; without them auto-places in empty area below existing/printed content (OCR-aware), never overlapping printed lines. Optional colorHex, fontSize, bold, italic, underline. Returns box id/index/position. Undoable.",
             "inputSchema": schema([
                "text": prop("string", "Note text"),
                "x": prop("number", "Optional left edge, fraction 0-1 (physical left)"),
                "y": prop("number", "Optional top edge, fraction 0-1"),
                "width": prop("number", "Optional width, fraction 0-1"),
                "height": prop("number", "Optional height, fraction 0-1"),
                "colorHex": prop("string", "Optional hex color"),
                "fontSize": prop("number", "Optional font size, default 12"),
                "bold": prop("boolean", "Optional bold"),
                "italic": prop("boolean", "Optional italic"),
                "underline": prop("boolean", "Optional underline")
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
        let extraNames = ["get_page_info","set_page_size","set_margins","set_zoom","list_objects",
                          "delete_object","selection_action","search_library","apply_template",
                          "list_audio_anchors","play_audio_anchor","export_pdf","get_settings",
                          "set_settings","create_document","rename_document","delete_page",
                          "insert_image_placeholder"]
        let part7: [[String: Any]] = extraNames.map { name in
            ["name": name,
             "description": "CivilBoard full-access tool: " + name,
             "inputSchema": schema([
                "preset": prop("string", "a3/a4/a5/letter/legal/custom"),
                "width": prop("number", "points"), "height": prop("number", "points"),
                "top": prop("number", "margin"), "bottom": prop("number", "margin"),
                "left": prop("number", "margin"), "right": prop("number", "margin"),
                "zoom": prop("number", "0.4-3"), "kind": prop("string", "shape/table/image/text"),
                "index": prop("integer", "object index"), "action": prop("string", "copy/cut/delete/paste/summary"),
                "x": prop("number", "0-1"), "y": prop("number", "0-1"),
                "w": prop("number", "0-1"), "h": prop("number", "0-1"),
                "query": prop("string", "search text"), "template": prop("string", "template name"),
                "name": prop("string", "document name"), "page": prop("integer", "1-based page"),
                "label": prop("string", "placeholder label"),
                "fontSize": prop("number", "default font size"),
                "lineSpacing": prop("number", "default line spacing")
             ])]
        }
        let part8: [[String: Any]] = [
            ["name": "set_window",
             "description": "Move and/or resize Muse's own floating window inside the app, animated live so Omar watches it move. x,y,width,height are fractions 0-1 of the screen (x/y = top-left); any subset may be given, omitted values keep current. Always clamped fully on-screen (>=8pt margins, min 0.24x0.18). Opens the window if hidden and clears minimized.",
             "inputSchema": schema([
                "x": prop("number", "Left edge, fraction 0-1"),
                "y": prop("number", "Top edge, fraction 0-1"),
                "width": prop("number", "Width, fraction 0-1"),
                "height": prop("number", "Height, fraction 0-1")
             ])],
            ["name": "minimize_window",
             "description": "Shrink Muse's window to a small floating card at top-left (animated), remembering the previous frame for maximize/restore.",
             "inputSchema": schema([:])],
            ["name": "maximize_window",
             "description": "Grow Muse's window back to the top-half split-screen frame (animated) and show it.",
             "inputSchema": schema([:])],
            ["name": "reset_window",
             "description": "Reset Muse's window to the default top-half split-screen frame (animated) and show it, clearing minimized.",
             "inputSchema": schema([:])],
            ["name": "get_window",
             "description": "Return Muse window current frame as fractions (x, y, width, height) plus minimized and visible flags.",
             "inputSchema": schema([:])]
        ]
        let part9: [[String: Any]] = extraToolNames2.map { name in
            ["name": name,
             "description": "CivilBoard full-access tool: " + name + ". Coordinates x,y,w,h are fractions 0-1 of the page/screen; x=0 is the PHYSICAL left edge, x=1 physical right, regardless of RTL.",
             "inputSchema": schema([
                "index": prop("integer", "object/table index, 0-based"),
                "row": prop("integer", "table row, 0-based"), "col": prop("integer", "table column, 0-based"),
                "column": prop("integer", "table column, 0-based"), "text": prop("string", "cell text"),
                "style": prop("integer", "table style 0-3"), "fontSize": prop("number", "font size"),
                "lineSpacing": prop("number", "line spacing"),
                "colorHex": prop("string", "hex color"), "strokeHex": prop("string", "hex stroke"),
                "fillHex": prop("string", "hex fill"), "textColorHex": prop("string", "hex text color"),
                "x": prop("number", "physical left, 0-1"), "y": prop("number", "top, 0-1"),
                "w": prop("number", "width 0-1"), "h": prop("number", "height 0-1"),
                "width": prop("number", "width 0-1 or pen width"), "height": prop("number", "height 0-1"),
                "rotation": prop("number", "degrees"), "action": prop("string", "start/stop or youtube action"),
                "query": prop("string", "search query"), "enabled": prop("boolean", "split on/off"),
                "ratio": prop("number", "split ratio 0.1-0.9"), "sameDocument": prop("boolean", "same doc in split"),
                "document_id": prop("string", "document UUID"), "page": prop("integer", "1-based page"),
                "top_page": prop("integer", "1-based top page"), "second_page": prop("integer", "1-based bottom page"),
                "laws_page": prop("integer", "1-based laws page (top)"),
                "questions_page": prop("integer", "1-based questions page (bottom)"),
                "from": prop("integer", "1-based from page"), "to": prop("integer", "1-based to page"),
                "name": prop("string", "name"), "arabic": prop("boolean", "keyboard Arabic"),
                "language": prop("string", "ar/en"), "theme": prop("string", "light/dark"),
                "fingerDrawing": prop("boolean", "finger drawing"), "eraseWithEraser": prop("boolean", "erase highlighter")
             ])]
        }
        let part10: [[String: Any]] = [
            ["name": "list_text_boxes",
             "description": "List every text box on the current page with index, id, position/size as fractions 0-1 of the page (x=0 physical left, y=0 top), fontSize/bold/italic and text preview. Use before move/delete/style, and to see free space.",
             "inputSchema": schema([:])],
            ["name": "move_text_box",
             "description": "Move and/or resize a text box on the current page (identify by id UUID or index from list_text_boxes). x,y,width,height are fractions 0-1 of the page (x=0 physical left, y=0 top); give any subset, omitted values keep current. Clamped on-page. Undoable.",
             "inputSchema": schema([
                "id": prop("string", "Text box UUID from list_text_boxes"),
                "index": prop("integer", "Text box index, 0-based"),
                "x": prop("number", "Left edge, fraction 0-1"),
                "y": prop("number", "Top edge, fraction 0-1"),
                "width": prop("number", "Width, fraction 0-1"),
                "height": prop("number", "Height, fraction 0-1")
             ])],
            ["name": "delete_text_box",
             "description": "Delete a text box from the current page by id UUID or index from list_text_boxes. Undoable.",
             "inputSchema": schema([
                "id": prop("string", "Text box UUID from list_text_boxes"),
                "index": prop("integer", "Text box index, 0-based")
             ])],
            ["name": "set_text_box_style",
             "description": "Style a whole text box (id UUID or index): colorHex, fontSize, bold, italic, underline, strikethrough. Optional text replaces the box content. Undoable.",
             "inputSchema": schema([
                "id": prop("string", "Text box UUID from list_text_boxes"),
                "index": prop("integer", "Text box index, 0-based"),
                "colorHex": prop("string", "Hex color like #0000FF"),
                "fontSize": prop("number", "Font size"),
                "bold": prop("boolean", "Bold"),
                "italic": prop("boolean", "Italic"),
                "underline": prop("boolean", "Underline"),
                "strikethrough": prop("boolean", "Strikethrough"),
                "text": prop("string", "Optional replacement text")
             ])]
        ]
        let part11: [[String: Any]] = (extraToolNames3 + extraToolNames4).map { name in
            ["name": name,
             "description": "CivilBoard full-access tool: " + name + ". Coordinates x,y,width,height are fractions 0-1; x=0 physical left. Video/audio indices from list_lesson_videos/list_audio_clips; deletes are soft (trash) unless noted.",
             "inputSchema": schema([
                "style": prop("string", "plain/lined/grid/dotted/color"),
                "background": prop("string", "plain/lined/grid/dotted/color"),
                "colorHex": prop("string", "hex color"),
                "all_pages": prop("boolean", "apply to all pages"),
                "force": prop("boolean", "replace imported background"),
                "orientation": prop("string", "portrait/landscape/toggle"),
                "writingGuides": prop("boolean", "show writing lines"),
                "edge": prop("boolean", "edge guides"), "center": prop("boolean", "center guides"),
                "spacing": prop("boolean", "spacing guides"),
                "lineSpacing": prop("number", "line spacing"),
                "order": ["type": "array", "description": "toolbar item ids in order", "items": ["type": "string"]],
                "width": prop("number", "width"), "height": prop("number", "height"),
                "eraseHighlighter": prop("boolean", "eraser also erases highlighter"),
                "fingerDrawing": prop("boolean", "draw with finger"),
                "shapeRecognition": prop("boolean", "recognize shapes"),
                "handwriting": prop("boolean", "handwriting conversion"),
                "recognitionLanguage": prop("string", "ar-SA/en-US"),
                "penColorHex": prop("string", "pen hex color"),
                "highlighterColorHex": prop("string", "highlighter hex color"),
                "highlighterWidth": prop("number", "highlighter/eraser width"),
                "keyboardArabic": prop("boolean", "custom keyboard Arabic"),
                "index": prop("integer", "index from list tool, 0-based"),
                "indices": ["type": "array", "description": "video indices in merge order", "items": ["type": "integer"]],
                "name": prop("string", "file/folder name"), "file": prop("string", "file name"),
                "source": prop("string", "lesson/recording/all"),
                "title": prop("string", "output title"),
                "start": prop("number", "trim start seconds"), "end": prop("number", "trim end seconds"),
                "action": prop("string", "play/stop"),
                "text": prop("string", "voice note text"),
                "point_text": prop("string", "page line to anchor beside (OCR)"),
                "x": prop("number", "physical left 0-1"), "y": prop("number", "top 0-1"),
                "anchor": prop("boolean", "index refers to page audio anchor"),
                "item_id": prop("string", "library item UUID"),
                "folder_id": prop("string", "folder UUID, empty=root"),
                "parent_id": prop("string", "parent folder UUID"),
                "url": prop("string", "image URL for add_image_from_url"), "base64": prop("string", "small image base64 for insert_image_base64 (ntfy payload limits; prefer URL)"),
                "id": prop("string", "image UUID for delete_image"),
                "kind": prop("string", "diagram kind beam/triangle/circle/axes/rectangle"),
                "labels": prop("string", "diagram labels, comma-separated")
             ])]
        }
        let part12: [[String: Any]] = [
            ["name": "get_app_map",
             "description": "Full map of CivilBoard: every screen/feature/tool with locations plus live state (document, page, paper, margins, zoom, window frame, page contents, all tool names). Call first to own the whole app.",
             "inputSchema": schema([:])],
            ["name": "set_paper_style",
             "description": "Set paper style: lined (default for explanation pages), plain, grid, dotted, blank. Optional all_pages, lineSpacing, force to replace imported background. Lined ruling = 12pt x lineSpacing (18pt default).",
             "inputSchema": schema([
                "style": prop("string", "lined/plain/grid/dotted/blank"),
                "all_pages": prop("boolean", "apply to all pages"),
                "lineSpacing": prop("number", "default 1.5"),
                "force": prop("boolean", "replace imported PDF/image background")
             ])],
            ["name": "get_line_grid",
             "description": "Ruling grid of current page: spacing, line count, writable rect. line_index for write_lined starts at 0.",
             "inputSchema": schema([:])],
            ["name": "write_lined",
             "description": "Write typed text LIVE at speaking pace (characters form progressively with caret, synced via seconds) snapped INTO the ruling lines, Times 12/1.5 default. Give line_index (0-based) or y fraction; optional fontSize/colorHex/pace/animate.",
             "inputSchema": schema([
                "text": prop("string", "Text to write on the line"),
                "line_index": prop("integer", "Ruling line index, 0-based"),
                "y": prop("number", "Or top fraction 0-1, snapped to nearest ruling"),
                "fontSize": prop("number", "default 12"),
                "colorHex": prop("string", "hex color"),
                "seconds": prop("number", "Stretch typing to speech seconds"),
                "pace": prop("number", "Speed multiplier, default 1"),
                "animate": prop("boolean", "Live typing, default true")
             ], required: ["text"])],
            ["name": "pen_write",
             "description": "Write with Muse's REAL moving pen in beautiful handwriting (Arabic Geeza Pro / Latin Noteworthy), snapped into ruling lines: Omar watches the pen travel and each letter form in ink stroke-by-stroke, never ready-made. line_index or y; optional fontSize (15), colorHex, seconds (sync to speech), pace, animate (default true). Window moves aside while writing and returns.",
             "inputSchema": schema([
                "text": prop("string", "Text to handwrite"),
                "line_index": prop("integer", "Ruling line index, 0-based"),
                "y": prop("number", "Or top fraction 0-1, snapped"),
                "fontSize": prop("number", "default 15"),
                "colorHex": prop("string", "default deep blue"),
                "seconds": prop("number", "Stretch pen writing to speech seconds"),
                "pace": prop("number", "Speed multiplier, default 1"),
                "animate": prop("boolean", "live pen writing, default true")
             ], required: ["text"])],
            ["name": "add_translation_under_line",
             "description": "Place small-font translation/explanation in the empty space directly under an original line. Single: text + line_index or y. Or lines: array of {line_index|y, text}. fontSize default 9, colorHex default green. Never overlaps original text.",
             "inputSchema": schema([
                "text": prop("string", "Single translation text"),
                "line_index": prop("integer", "Original line index, 0-based"),
                "y": prop("number", "Original line top fraction 0-1"),
                "lines": ["type": "array", "description": "Array of {line_index|y, text}",
                          "items": ["type": "object", "properties": [
                              "line_index": prop("integer", "0-based"),
                              "y": prop("number", "0-1"),
                              "text": prop("string", "translation")
                          ], "required": ["text"]]],
                "fontSize": prop("number", "default 9"),
                "colorHex": prop("string", "default green")
             ])],
            ["name": "set_handwriting_to_text",
             "description": "Turn live handwriting-to-text on/off. Omar writes a word by hand, leaves a gap equal to the square eraser width, writes the next word; each word converts to typed text after ~0.7s (Arabic+English auto, rough single letters like o accepted). Optional language auto/ar-SA/en-US.",
             "inputSchema": schema([
                "enabled": prop("boolean", "true to enable"),
                "language": prop("string", "auto/ar-SA/en-US")
             ], required: ["enabled"])],
            ["name": "annotate_lines",
             "description": "Alias of add_translation_under_line for many lines at once: lines array of {line_index|y, text} small annotations under each line.",
             "inputSchema": schema([
                "lines": ["type": "array", "description": "Array of {line_index|y, text}",
                          "items": ["type": "object", "properties": [
                              "line_index": prop("integer", "0-based"),
                              "y": prop("number", "0-1"),
                              "text": prop("string", "annotation")
                          ], "required": ["text"]]],
                "fontSize": prop("number", "default 9"),
                "colorHex": prop("string", "hex color")
             ], required: ["lines"])]
        ]
        let part13: [[String: Any]] = [
            ["name": "find_topic",
             "description": "Find any topic across the WHOLE library (every file/page, printed PDF/image text, handwriting and typed text via the persistent OCR index, Arabic-normalized fuzzy search). Returns ranked document/page/snippet results and by default immediately opens the exact page and points at the match line. Use whenever Omar asks where a topic is.",
             "inputSchema": schema([
                "query": prop("string", "Topic words to find, Arabic or English"),
                "open": prop("boolean", "Open best result page + point at line, default true"),
                "limit": prop("integer", "Max results, default 10")
             ], required: ["query"])],
            ["name": "search_library",
             "description": "Alias of find_topic: full-library Arabic-normalized search over the persistent OCR index of all files/pages; opens the exact page by default.",
             "inputSchema": schema([
                "query": prop("string", "Search words"),
                "open": prop("boolean", "Open best result, default true"),
                "limit": prop("integer", "Max results, default 10")
             ], required: ["query"])],
            ["name": "get_library_index_status",
             "description": "Status of the full-library OCR knowledge index (pages indexed/total, indexing progress).",
             "inputSchema": schema([:])],
            ["name": "reindex_library",
             "description": "Force re-OCR of every page of every document into the persistent library index. Optional wait=true to finish before returning.",
             "inputSchema": schema([
                "wait": prop("boolean", "Wait for completion")
             ])]
        ]
        let part14: [[String: Any]] = [
            ["name": "point_words",
             "description": "WORD-BY-WORD pointer synced to pronunciation (not a line sweep): OCRs the current page, finds the line by text or line_index, then the cursor glides word to word in reading order (RTL for Arabic), dwelling on each word ~0.35s + 0.045s/char (diacritics count half), current word strongly highlighted with its name in a bubble, previous words faint. Give seconds to stretch/compress the whole line to exactly that speaking time (distributed by word length), or pace (default 1, smaller = slower).",
             "inputSchema": schema([
                "text": prop("string", "Substring of the line to point at word by word"),
                "line_index": prop("integer", "0-based OCR line index from top of page (alternative to text)"),
                "seconds": prop("number", "Optional total seconds for the whole line, synced to speech"),
                "pace": prop("number", "Optional pace multiplier, default 1 (smaller = slower)"),
                "label": prop("string", "Optional explanation label bubble above the line"),
                "start_delay_ms": prop("number", "Delay before first word ms, default 400")
             ])],
            ["name": "explain_line",
             "description": "Explain one line WORD BY WORD: same as point_words, plus speech (the spoken explanation) sets the total dwell so words advance exactly with your voice, and label/speech shows above the line while the current word is highlighted. Use while pronouncing/explaining a line so Omar follows each word.",
             "inputSchema": schema([
                "text": prop("string", "Substring of the line to explain"),
                "line_index": prop("integer", "0-based OCR line index (alternative to text)"),
                "speech": prop("string", "Spoken explanation words; total dwell = speaking time at pace (default 0.55)"),
                "seconds": prop("number", "Optional explicit total seconds (overrides speech timing)"),
                "pace": prop("number", "Speech pace for speech timing, default 0.55"),
                "label": prop("string", "Optional short label above the line (defaults to speech)"),
                "start_delay_ms": prop("number", "Delay before first word ms, default 400")
             ])]
        ]
        let part15: [[String: Any]] = [
            ["name": "execute_action",
             "description": "ONE CALL FOR ANY SURPRISE REQUEST: execute_action {action, params} runs ANY existing MCP tool by name (params = that tool's arguments) PLUS UI actions that were not tools: tap_toolbar {item: pages/split/record/audioRecord/camera/shapes/tables/select/pen/handwriting/highlighter/pointer/prev/next/search/muse/settings/undo/redo, long_press?}, tap_library {item: trash/import/new_document/new_folder/templates/muse/search/back/empty_trash}, open_screen {screen: library/editor/search/templates/trash/recordings/page_list/deleted_pages/audio_clips/shapes/tables/photos/camera/split_options/second_document/import/youtube/muse}, open_settings {section: pen/highlighter/eraser/page/paper/margins/template/mcp/writing/toolbar}, set_setting/toggle_setting/get_setting {key, value?} for handwriting/finger_drawing/shape_recognition/erase_highlighter/keyboard_arabic/drag_margins/youtube_open/pen_width/highlighter_width/page_zoom/font_size/line_spacing/youtube_scale/panel_tab/pen_color/highlighter_color/recognition_language/theme/youtube_url/toolbar_order + writing_guides/edge_guides/center_guides/spacing_guides/paper_style/orientation/split/muse_visible/window_minimized/mcp_enabled/tool (or a known raw CivilBoard.* key), close_sheet, show_message {text}, rename_library_item {item_id|document_id|name, new_name}, open_folder {folder_id|name|root}, toggle_youtube, toggle_muse_window, copy_connection_info, list_actions. Navigates between library/editor by itself when needed. Unknown action returns the full action list. Use this first for anything Omar asks that has no obvious tool.",
             "inputSchema": schema([
                "action": prop("string", "Tool name or UI action (see description); list_actions returns everything"),
                "params": ["type": "object", "description": "Arguments for that tool/action",
                           "additionalProperties": true]
             ], required: ["action"])]
        ]
        let part16: [[String: Any]] = [
            ["name": "live_write",
             "description": "LIVE WRITING anywhere on the page: mode=pen (default) Omar watches Muse's pen move and letters form in ink stroke-by-stroke; mode=typed characters appear at speaking pace with caret. Give line_index or x/y fractions; seconds syncs to speech, pace multiplies speed. Window auto-avoids the writing spot and returns. Use for summaries/explanations written while talking.",
             "inputSchema": schema([
                "text": prop("string", "Text to write live"),
                "mode": prop("string", "pen or typed"),
                "line_index": prop("integer", "Ruling line index, 0-based"),
                "x": prop("number", "Left fraction 0-1 physical"),
                "y": prop("number", "Top fraction 0-1, snapped to ruling"),
                "fontSize": prop("number", "pen 15 / typed 12 default"),
                "colorHex": prop("string", "hex ink color"),
                "seconds": prop("number", "Total seconds synced to speech"),
                "pace": prop("number", "Speed multiplier, default 1"),
                "animate": prop("boolean", "default true")
             ], required: ["text"])],
            ["name": "set_window_auto",
             "description": "Smart Muse window on/off (default on): window glides aside by itself whenever writing/pointing would be covered, shrinks a little, stays visible, then returns to its place; Omar only watches. enabled=false pins it manual.",
             "inputSchema": schema([
                "enabled": prop("boolean", "true = auto-avoid + return")
             ], required: ["enabled"])]
        ]
        let part17: [[String: Any]] = [
            ["name": "add_flashcards",
             "description": "LIVING MEMORY: create spaced-repetition flashcards (SM-2) from the lesson you are explaining, so Omar reviews each fact at the ideal moment before forgetting. cards = array of {front (question), back (answer), topic?}; or single front/back. Optional topic/source for the batch. Duplicates by front are skipped. Do this proactively after explaining laws/definitions/formulas.",
             "inputSchema": schema([
                "cards": ["type": "array", "description": "Array of {front, back, topic?}",
                          "items": ["type": "object", "properties": [
                              "front": prop("string", "Question"),
                              "back": prop("string", "Answer"),
                              "topic": prop("string", "Topic")
                          ], "required": ["front", "back"]]],
                "front": prop("string", "Single card question"),
                "back": prop("string", "Single card answer"),
                "topic": prop("string", "Batch topic, e.g. مقاومة المواد"),
                "source": prop("string", "Lesson/document source")
             ])],
            ["name": "list_flashcards",
             "description": "List Living Memory flashcards with id, state (new/due/in N days), topic, question and answer. due_only=true for today's review queue.",
             "inputSchema": schema([
                "due_only": prop("boolean", "Only cards due now")
             ])],
            ["name": "grade_flashcard",
             "description": "Grade a flashcard after Omar answers aloud: grade 0=forgot (back in 10 min), 1=hard, 2=good, 3=easy; or grade_text again/hard/good/easy. Identify by id or index from list_flashcards; omit both for first due card. Reschedules with SM-2 and updates streak/XP.",
             "inputSchema": schema([
                "id": prop("string", "Card UUID"),
                "index": prop("integer", "Card index from list_flashcards"),
                "grade": prop("integer", "0 forgot, 1 hard, 2 good, 3 easy"),
                "grade_text": prop("string", "again/hard/good/easy")
             ])],
            ["name": "study_status",
             "description": "Living Memory status: total/due/mastered cards, review streak days, total reviews, XP, next review time, per-topic counts. Use to coach Omar and decide what to revise.",
             "inputSchema": schema([:])],
            ["name": "open_study",
             "description": "Open the Living Memory review screen in front of Omar (flip cards, grade buttons with next-interval labels, streak/XP). Use when starting a revision/exam-coach session.",
             "inputSchema": schema([:])],
            ["name": "delete_flashcard",
             "description": "Delete one flashcard by id from list_flashcards.",
             "inputSchema": schema([
                "id": prop("string", "Card UUID")
             ], required: ["id"])],
            ["name": "open_exam",
             "description": "EXAM COACH: open a multiple-choice exam generated from Omar's own flashcards, weakest/due first, distractors from other answers (same topic first). Every answer reschedules its card (correct spreads out, wrong returns in 10 min). Optional topic to drill one subject, count 1-30 (default 10). Needs at least 4 cards; make them first with add_flashcards.",
             "inputSchema": schema([
                "topic": prop("string", "Drill only this topic, e.g. مقاومة المواد"),
                "count": prop("integer", "Questions 1-30, default 10")
             ])],
            ["name": "exam_status",
             "description": "Exam readiness percent, exams taken, best score, and per-topic mastery map weakest-first with the recommended next focus. Check before deciding what to teach or drill.",
             "inputSchema": schema([:])],
            ["name": "start_focus",
             "description": "FOCUS ENGINE: start a deep-focus Pomodoro session for Omar (minutes 1-180, default 25; topic = lesson subject). Opens the focus ring in front of him unless open=false. Auto break after (5 min, 15 after every 4 sessions); minutes count toward his daily goal. Start one before a long explanation so study time itself becomes motivation.",
             "inputSchema": schema([
                "minutes": prop("integer", "Session length 1-180, default 25"),
                "topic": prop("string", "Lesson topic, e.g. مقاومة المواد"),
                "open": prop("boolean", "Show the focus screen, default true")
             ])],
            ["name": "stop_focus",
             "description": "Pause, resume or stop the focus session (action: pause/resume/stop, default stop). Stopping credits the minutes actually focused toward the daily goal.",
             "inputSchema": schema([
                "action": prop("string", "pause, resume or stop")
             ])],
            ["name": "focus_status",
             "description": "Focus Engine status: current phase/topic/time left, minutes today vs daily goal, sessions today, totals and best day. Use to pace explanations and breaks.",
             "inputSchema": schema([:])],
            ["name": "open_focus",
             "description": "Open the Focus Engine screen in front of Omar (ring timer, presets 15/25/50/90, daily goal).",
             "inputSchema": schema([:])],
            ["name": "add_map_nodes",
             "description": "LIVING KNOWLEDGE MAP (beats MarginNote/LiquidText): build Omar's mind map from the lesson as you explain it. nodes = array of {title, detail?, parent? (parent by title, auto-created)}: subject -> concepts -> laws/formulas. Duplicates merge. open=true shows it. Build one proactively at the end of every lesson.",
             "inputSchema": schema([
                "nodes": ["type": "array", "description": "Array of {title, detail?, parent?}",
                          "items": ["type": "object", "properties": [
                              "title": prop("string", "Concept/law name"),
                              "detail": prop("string", "Short explanation or formula"),
                              "parent": prop("string", "Parent node title")
                          ], "required": ["title"]]],
                "title": prop("string", "Single node title"),
                "detail": prop("string", "Single node detail"),
                "parent": prop("string", "Single node parent title"),
                "open": prop("boolean", "Show the map, default false")
             ])],
            ["name": "open_map",
             "description": "Open the Living Knowledge Map in front of Omar (tree of subjects/concepts/laws, tap a circle to mark learned, progress percent).",
             "inputSchema": schema([:])],
            ["name": "map_status",
             "description": "Knowledge map status: node count, learned percent, the tree itself, and concepts not yet mastered so you know what to teach next.",
             "inputSchema": schema([:])],
            ["name": "daily_plan",
             "description": "SMART DAILY PLAN: Omar's prioritized study plan for today built from his own data - due flashcards, weakest topic, focus-goal minutes left, knowledge-map progress, day score, streak/XP, each step with minutes and the tool to open. Read this at the start of every session and lead him step by step instead of asking what to study.",
             "inputSchema": schema([:])],
            ["name": "open_daily_plan",
             "description": "Open the Smart Daily Plan screen in front of Omar (greeting, day score, tappable prioritized steps that open review/exam/focus/map directly).",
             "inputSchema": schema([:])],
            ["name": "recall_topic",
             "description": "INSTANT RECALL: one search across Omar's whole mind - original lesson pages (OCR index), Living Memory flashcards (due first), and Knowledge Map nodes - ranked together with the suggested next step. ALWAYS recall a topic before explaining it, so you build on what he mastered and catch what he forgot. open=true opens the best result (page/card/map) in front of him.",
             "inputSchema": schema([
                "query": prop("string", "Topic to recall, e.g. عزم الانحناء"),
                "open": prop("boolean", "Open the best result, default false")
             ], required: ["query"])],
            ["name": "open_recall",
             "description": "Open the Instant Recall screen in front of Omar (one search field over pages + flashcards + knowledge map, recent recalls, tap a result to jump to its real place). Optional query pre-fills it.",
             "inputSchema": schema([
                "query": prop("string", "Optional topic to pre-fill")
             ])],
            ["name": "open_study_hub",
             "description": "Open the Study Hub in front of Omar: ONE beautiful screen with today's greeting/day-score hero and live cards for Daily Plan, Living Memory, Exam Coach, Focus Engine, Knowledge Map and Instant Recall, each showing its real state and opening on tap. Use when Omar asks what to study or wants his study tools.",
             "inputSchema": schema([:])],
            ["name": "open_civil_lab",
             "description": "Open مختبر المهندس (Civil Lab) in front of Omar: live civil-engineering calculators (beams, deflection, stress, rebar weight, concrete mix quantities, Manning channel flow, earthwork, slope, unit conversions), each showing formula + step-by-step solution. Optional kind preselects a calculator. You are his civil-engineering professor: use this whenever a lesson needs numbers.",
             "inputSchema": schema([
                "kind": prop("string", "Optional calculator id: beam_udl, beam_point, cantilever, deflection_udl, stress, rebar, concrete_mix, manning, earthwork, slope, units")
             ])],
            ["name": "civil_calc",
             "description": "Compute a civil-engineering problem EXACTLY and return the full worked solution (givens, formula, substitution, result, checks). kind: beam_udl(w,L), beam_point(P,L,a), cantilever(P,L), deflection_udl(w,L,E GPa,I x10^6mm4), stress(P kN,A mm2,E GPa), rebar(d mm,length m,count), concrete_mix(volume m3,cement,sand,agg ratios), manning(n,b,y,S), earthwork(A1,A2,L), slope(rise,run), units(value). Pass numbers flat or in params. ALWAYS use this instead of mental arithmetic, then write the solution on his page with the live pen and explain step by step. open=true also shows the lab.",
             "inputSchema": schema([
                "kind": prop("string", "Calculator id, see description"),
                "open": prop("boolean", "Also open the lab screen, default false")
             ], required: ["kind"])],
            ["name": "open_glossary",
             "description": "Open قاموس ورموز المهندس (Civil Glossary) in front of Omar: 48 civil-engineering symbols/terms in 6 categories, each Arabic + English + symbol + unit/formula, instant search, favorites, one-tap conversion to Living Memory flashcards. Optional query/category pre-fill. Use whenever Omar asks what a symbol or term means.",
             "inputSchema": schema([
                "query": prop("string", "Optional search text, e.g. عزم or sigma"),
                "category": prop("string", "Optional category: إنشاءات، خرسانة وحديد، تربة وأساسات، هيدروليك، مساحة وطرق، إدارة وكميات")
             ])],
            ["name": "glossary_lookup",
             "description": "Look up a civil-engineering symbol/term in Omar's glossary and get its exact Arabic/English definition with unit and formula. ALWAYS use this before explaining any symbol (M, V, sigma, f'c, Manning n, CBR...) so definitions stay exact, then write it beside the line with the live pen.",
             "inputSchema": schema([
                "query": prop("string", "Symbol or term, Arabic or English")
             ], required: ["query"])],
            ["name": "glossary_cards",
             "description": "Convert glossary terms (one category, or all 48) into Living Memory flashcards for SM-2 review. Idempotent: existing cards are not duplicated.",
             "inputSchema": schema([
                "category": prop("string", "Optional single category; omit for all")
             ])],
            ["name": "open_academic_studio",
             "description": "Open the Iraqi Academic Studio in front of Omar: seminar / master thesis / PhD dissertation / graduation project templates built to Iraqi university standards (A4, 3.5cm binding margin, 2.5cm others, chapter 20 bold, headings 18/16 bold, body 14 Arabic or 12 English, 1.5 spacing, table captions above, figure captions below), created as a NEW file beside his current document in split screen.",
             "inputSchema": schema([:])],
            ["name": "academic_standards",
             "description": "Get the full Iraqi academic formatting standards CivilBoard applies (margins, fonts, sizes, spacing, heading numbering, page numbering roman/arabic, table/figure captions, equations, references, thesis structure). ALWAYS read this before writing or rewriting a seminar, master thesis or PhD dissertation for Omar. kind: seminar/master/phd/graduation, language: ar/en.",
             "inputSchema": schema([
                "kind": prop("string", "seminar, master, phd or graduation"),
                "language": prop("string", "ar or en")
             ])],
            ["name": "create_academic_document",
             "description": "Create a NEW Iraqi-standard academic document (seminar/master/phd/graduation) with cover page, abstract, contents, lists of tables/figures, nomenclature, chapter skeleton, references and appendices, opened BESIDE Omar's current document in split screen (beside_current default true) so he watches the original while you write. Then fill it in chunks with academic_append. Pass title/author/supervisor/university/college/department/year/language.",
             "inputSchema": schema([
                "kind": prop("string", "seminar, master, phd or graduation"),
                "title": prop("string", "Document title"),
                "author": prop("string", "Researcher name"),
                "supervisor": prop("string", "Supervisor name"),
                "university": prop("string", "University name"),
                "college": prop("string", "College, default كلية الهندسة"),
                "department": prop("string", "Department, default قسم الهندسة المدنية"),
                "year": prop("string", "Year"),
                "language": prop("string", "ar or en"),
                "beside_current": prop("boolean", "Open beside current document in split screen, default true")
             ])],
            ["name": "academic_rewrite",
             "description": "ACADEMIC REWRITE beside the original: you supply the rewritten text, CivilBoard creates a NEW file next to Omar's displayed document in split screen, formatted to Iraqi academic standards (bold numbered headings, justified body, 3.5/2.5cm margins, captions). Structure text with # chapter, ## heading, ### subheading, - list item, lines starting جدول/Table = table caption above, شكل/Figure = figure caption below, [1] = reference. Use when Omar asks to rewrite his document academically, or to write a seminar/thesis from his material.",
             "inputSchema": schema([
                "title": prop("string", "New file title"),
                "text": prop("string", "Full rewritten structured text"),
                "kind": prop("string", "seminar, master, phd or graduation"),
                "language": prop("string", "ar or en"),
                "beside_current": prop("boolean", "Open beside current document, default true")
             ], required: ["text"])],
            ["name": "academic_append",
             "description": "Append the next chunk of academically formatted pages to an academic document (default: the split-screen secondary file, or document_id from create_academic_document/academic_rewrite). Same #/##/###/-/caption/reference structure. Write long theses chunk by chunk with this, checking academic_standards first.",
             "inputSchema": schema([
                "text": prop("string", "Next structured chunk"),
                "document_id": prop("string", "Target document UUID, optional"),
                "language": prop("string", "ar or en")
             ], required: ["text"])],
            ["name": "academic_apply_format",
             "description": "Apply Iraqi academic page format to Omar's current document in place: 3.5cm binding margin, 2.5cm other margins, 1.5 line spacing, no writing guides, tables clamped inside margins.",
             "inputSchema": schema([
                "language": prop("string", "ar or en")
             ])],
            ["name": "build_map_from_cards",
             "description": "Auto-build the knowledge map from Omar's Living Memory flashcards (topic -> cards, mastered ones marked learned) and open it unless open=false.",
             "inputSchema": schema([
                "open": prop("boolean", "Show the map, default true")
             ])]
        ]
        return part1 + part2 + part3 + part4 + part5 + part6 + part7 + part8 + part9 + part10 + part11 + part12 + part13 + part14 + part15 + part16 + part17
    }

    // MARK: Tool implementations

    private static func session() throws -> EditorSession {
        guard let session = MCPBridge.shared.session else {
            throw MCPToolError(message: "التطبيق لم يسجّل جلسته بعد؛ افتح التطبيق في الواجهة.")
        }
        return session
    }

    static func currentDocument(_ session: EditorSession) throws -> BoardDocument {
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

    // MARK: Text boxes (صناديق نص موضّعة بلا تداخل مع المطبوع)

    static func frac(_ value: CGFloat, _ total: CGFloat) -> String {
        String(format: "%.3f", Double(value / max(total, 1)))
    }

    private static func textBoxLine(page: BoardPageData, box: BoardText, index: Int) -> String {
        let preview = box.text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let clipped = preview.count > 80 ? String(preview.prefix(80)) + "…" : preview
        let kind = box.id == page.id ? "body" : "note"
        var line = "[\(index)] id=\(box.id.uuidString) kind=\(kind)"
        line += " x=\(frac(box.rect.minX, page.pageSize.width))"
        line += " y=\(frac(box.rect.minY, page.pageSize.height))"
        line += " w=\(frac(box.rect.width, page.pageSize.width))"
        line += " h=\(frac(box.rect.height, page.pageSize.height))"
        line += " fontSize=\(Int(box.fontSize)) bold=\(box.isBold) italic=\(box.isItalic)"
        line += " text=\"\(clipped)\""
        return line
    }

    private static func textBoxesDescription(page: BoardPageData) -> String {
        if page.extras.texts.isEmpty { return "صناديق النص: لا شيء." }
        var lines: [String] = ["صناديق النص (المواضع كسور 0-1 من الصفحة، x=0 اليسار الفعلي):"]
        for (index, box) in page.extras.texts.enumerated() {
            lines.append(textBoxLine(page: page, box: box, index: index))
        }
        return lines.joined(separator: "\n")
    }

    private static func estimatedTextHeight(text: String, width: CGFloat, fontSize: CGFloat) -> CGFloat {
        let usableWidth = max(width - 8, 40)
        let font = UIFont.systemFont(ofSize: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize * 0.5
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: usableWidth, height: 100000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph],
            context: nil)
        return max(ceil(bounds.height) + 14, fontSize * 1.5 + 10)
    }

    /// مستطيلات مشغولة على الصفحة: نصوص موجودة (بارتفاعها الفعلي لا صندوقها كله)،
    /// جداول، أشكال، صور، وسطور OCR المطبوعة إن توفرت.
    private static func occupiedRects(page: BoardPageData, ocrRects: [CGRect]) -> [CGRect] {
        var rects: [CGRect] = []
        for box in page.extras.texts {
            let trimmed = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let actual = estimatedTextHeight(text: box.text, width: box.rect.width,
                                             fontSize: box.fontSize)
            let height = min(box.rect.height, actual)
            rects.append(CGRect(x: box.rect.minX, y: box.rect.minY,
                                width: box.rect.width, height: max(height, box.fontSize * 1.5)))
        }
        rects.append(contentsOf: page.extras.tables.map(\.rect))
        rects.append(contentsOf: page.extras.shapes.map(\.rect))
        rects.append(contentsOf: page.extras.images.map(\.rect))
        rects.append(contentsOf: ocrRects)
        return rects
    }

    /// سطور OCR للصفحة كاملة كمستطيلات بإحداثيات الصفحة (نقاط)، لكشف المطبوع.
    private static func ocrOccupiedRects(session: EditorSession, document: BoardDocument,
                                         pageIndex: Int) async -> [CGRect] {
        guard let image = session.renderPageImage(documentID: document.id,
                                                  pageIndex: pageIndex, scale: 2),
              let cgImage = image.cgImage else { return [] }
        let lines = await recogniseLines(in: cgImage)
        let page = document.pages[pageIndex]
        let width = page.pageSize.width
        let height = page.pageSize.height
        return lines.map { line in
            let box = line.box
            return CGRect(x: box.minX * width - 4,
                          y: (1 - box.maxY) * height - 3,
                          width: box.width * width + 8,
                          height: box.height * height + 6)
        }
    }

    /// أول موضع فارغ لا يتداخل مع المطبوع/الموجود: يفضّل أسفل كل المحتوى،
    /// ثم أكبر فجوة فارغة، ثم منطقة الهامش السفلي.
    private static func emptyPlacement(page: BoardPageData, width: CGFloat,
                                       neededHeight: CGFloat,
                                       occupied: [CGRect]) -> CGRect {
        let writable = page.writableRect
        let boxWidth = min(max(width, 80), writable.width)
        let xCandidates: [CGFloat] = boxWidth >= writable.width - 1
            ? [writable.minX]
            : [writable.minX, writable.maxX - boxWidth]
        struct Gap { let x: CGFloat; let top: CGFloat; let bottom: CGFloat }
        var gaps: [Gap] = []
        for x in xCandidates {
            let column = CGRect(x: x, y: writable.minY, width: boxWidth, height: writable.height)
            let blockers = occupied
                .filter { $0.intersects(column.insetBy(dx: -4, dy: 0)) }
                .sorted { $0.minY < $1.minY }
            var cursor = writable.minY
            for blocker in blockers {
                let top = max(blocker.minY - 8, writable.minY)
                if top > cursor { gaps.append(Gap(x: x, top: cursor, bottom: top)) }
                cursor = max(cursor, min(blocker.maxY + 10, writable.maxY))
            }
            if cursor < writable.maxY {
                gaps.append(Gap(x: x, top: cursor, bottom: writable.maxY))
            }
        }
        // أسفل كل المحتوى أولاً (الفجوة الأخيرة) إن كفت.
        if let last = gaps.max(by: { $0.top < $1.top }),
           last.bottom - last.top >= neededHeight {
            return CGRect(x: last.x, y: last.top, width: boxWidth, height: neededHeight)
        }
        // ثم أول فجوة تكفي من الأعلى.
        let fitting = gaps.filter { $0.bottom - $0.top >= neededHeight }
            .sorted { $0.top < $1.top }
        if let gap = fitting.first {
            return CGRect(x: gap.x, y: gap.top, width: boxWidth, height: neededHeight)
        }
        // ثم أكبر فجوة إن كانت معقولة.
        if let largest = gaps.max(by: { ($0.bottom - $0.top) < ($1.bottom - $1.top) }),
           largest.bottom - largest.top >= 48 {
            return CGRect(x: largest.x, y: largest.top, width: boxWidth,
                          height: largest.bottom - largest.top)
        }
        // أخيراً الهامش السفلي تحت منطقة الكتابة.
        let bottomTop = writable.maxY + 6
        let bottomSpace = page.pageSize.height - 28 - bottomTop
        if bottomSpace >= 36 {
            return CGRect(x: writable.minX, y: bottomTop, width: boxWidth,
                          height: min(neededHeight, bottomSpace))
        }
        let fallbackTop = max(writable.maxY - neededHeight, writable.minY)
        return CGRect(x: writable.minX, y: fallbackTop, width: boxWidth, height: neededHeight)
    }

    /// يبني صندوق نص جديداً موضّعاً: بموضع صريح (كسور) أو تلقائياً في فراغ.
    private static func makePlacedTextBox(page: BoardPageData, text: String,
                                          args: [String: Any], occupied: [CGRect]) -> BoardText {
        let pageWidth = page.pageSize.width
        let pageHeight = page.pageSize.height
        let writable = page.writableRect
        let fontSize = CGFloat(doubleArg(args, "fontSize") ?? Double(PageMetrics.fontSize))
        let width: CGFloat
        if let widthFrac = doubleArg(args, "width") ?? doubleArg(args, "w") {
            width = min(max(CGFloat(widthFrac) * pageWidth, 80), pageWidth)
        } else if let xFrac = doubleArg(args, "x") {
            width = max(min(writable.width, pageWidth * (1 - CGFloat(xFrac)) - 12), 80)
        } else {
            width = writable.width
        }
        let neededHeight: CGFloat
        if let heightFrac = doubleArg(args, "height") ?? doubleArg(args, "h") {
            neededHeight = min(max(CGFloat(heightFrac) * pageHeight, 30), pageHeight)
        } else {
            neededHeight = estimatedTextHeight(text: text, width: width, fontSize: fontSize)
        }
        let rect: CGRect
        if doubleArg(args, "x") != nil || doubleArg(args, "y") != nil {
            let auto = emptyPlacement(page: page, width: width,
                                      neededHeight: neededHeight, occupied: occupied)
            var x = auto.minX
            var y = auto.minY
            if let xFrac = doubleArg(args, "x") { x = CGFloat(min(max(xFrac, 0), 1)) * pageWidth }
            if let yFrac = doubleArg(args, "y") { y = CGFloat(min(max(yFrac, 0), 1)) * pageHeight }
            x = min(max(x, 0), max(pageWidth - width, 0))
            y = min(max(y, 0), max(pageHeight - neededHeight, 0))
            rect = CGRect(x: x, y: y, width: width, height: neededHeight)
        } else {
            rect = emptyPlacement(page: page, width: width,
                                  neededHeight: neededHeight, occupied: occupied)
        }
        let isArabic = text.unicodeScalars.contains {
            (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value)
        }
        // على الورق المسطر تجلس الكتابة داخل السطر لا فوقه.
        var placedRect = rect
        if page.showsWritingGuides || page.template == .lined {
            placedRect.origin.y = snappedLineY(page: page, y: rect.minY)
        }
        var box = BoardText(text: text, rect: placedRect,
                            languageCode: isArabic ? "ar" : "en",
                            fontSize: fontSize,
                            isBold: boolArg(args, "bold") ?? false,
                            isItalic: boolArg(args, "italic") ?? false,
                            isUnderlined: boolArg(args, "underline") ?? false)
        if let colorHex = stringArg(args, "colorHex") {
            box.styleRuns.append(TextStyleRun(location: 0,
                                              length: (text as NSString).length,
                                              isBold: boolArg(args, "bold"),
                                              isItalic: boolArg(args, "italic"),
                                              isUnderlined: boolArg(args, "underline"),
                                              colorHex: colorHex, fontSize: fontSize))
        }
        return box
    }

    private static func placedBoxResult(page: BoardPageData, box: BoardText,
                                        index: Int, pageNumber: Int, docName: String) -> String {
        var out = "كُتب النص في صفحة \(pageNumber) من «\(docName)» في صندوق مستقل بلا تداخل."
        out += "\n" + textBoxLine(page: page, box: box, index: index)
        out += "\nحرّكه بـ move_text_box أو احذفه بـ delete_text_box أو نسّقه بـ set_text_box_style (id أو index). قابل للتراجع بـ undo."
        return out
    }

    /// يجد صندوق نص بـ id (UUID) أو index (0-based) داخل الصفحة.
    private static func textBoxIndex(page: BoardPageData, args: [String: Any]) throws -> Int {
        if let idString = stringArg(args, "id") ?? stringArg(args, "text_box_id"),
           let uuid = UUID(uuidString: idString) {
            guard let found = page.extras.texts.firstIndex(where: { $0.id == uuid }) else {
                throw MCPToolError(message: "لا صندوق نص بهذا id في الصفحة الحالية. استخدم list_text_boxes.")
            }
            return found
        }
        if let index = intArg(args, "index") {
            guard page.extras.texts.indices.contains(index) else {
                throw MCPToolError(message: "index خارج النطاق: الصفحة فيها \(page.extras.texts.count) صندوق نص. استخدم list_text_boxes.")
            }
            return index
        }
        throw MCPToolError(message: "أعطِ id أو index لصندوق النص (من list_text_boxes).")
    }

    static func stringArg(_ args: [String: Any], _ key: String) -> String? {
        args[key] as? String
    }

    static func intArg(_ args: [String: Any], _ key: String) -> Int? {
        // Int(1e30/inf/NaN) ينهار فوراً؛ وسائط JSON قد تحملها.
        if let value = args[key] as? Int {
            return min(max(value, -1_000_000_000), 1_000_000_000)
        }
        if let value = args[key] as? Double {
            guard value.isFinite else { return nil }
            return Int(min(max(value, -1_000_000_000), 1_000_000_000))
        }
        if let value = args[key] as? String {
            if let parsed = Int(value) {
                return min(max(parsed, -1_000_000_000), 1_000_000_000)
            }
            if let parsed = Double(value), parsed.isFinite {
                return Int(min(max(parsed, -1_000_000_000), 1_000_000_000))
            }
            return nil
        }
        return nil
    }

    static func doubleArg(_ args: [String: Any], _ key: String) -> Double? {
        // NaN/inf (من JSON أو سلسلة "inf"/"nan") لا تدخل هندسة/مدداً
        // أبداً، والضخمة تُثبّت حتى لا تفيض تحويلات لاحقة.
        func safe(_ value: Double) -> Double? {
            value.isFinite ? min(max(value, -1e9), 1e9) : nil
        }
        if let value = args[key] as? Double { return safe(value) }
        if let value = args[key] as? Int { return safe(Double(value)) }
        if let value = args[key] as? String, let parsed = Double(value) {
            return safe(parsed)
        }
        return nil
    }

    static func boolArg(_ args: [String: Any], _ key: String) -> Bool? {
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
        var text = await recogniseText(in: cgImage)
        if text.isEmpty, let bgKey = HiddenOCRStore.key(for: document.pages[pageIndex].background),
           let hidden = HiddenOCRStore.shared.text(forKey: bgKey) {
            text = hidden
        }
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
    static func matchedTextRects(session: EditorSession, args: [String: Any])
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

    /// مدة البقاء على سطر بحسب كلمات الشرح المنطوقة: لا يسبق المؤشرُ الصوتَ أبداً.
    private static func speechSeconds(text: String, pace: Double) -> Double {
        let words = max(text.split(whereSeparator: { $0.isWhitespace }).count, 1)
        return max(2.5, Double(words) / 2.2) / min(max(pace, 0.2), 2)
    }

    /// شرح سطراً سطراً متزامناً مع الكلام: كل خطوة تبقى مدة نطق شرحها.
    private static func pointSequence(session: EditorSession, args: [String: Any]) async throws -> String {
        let rawInput = (args["steps"] as? [Any]) ?? (args["segments"] as? [Any]) ?? []
        guard !rawInput.isEmpty else {
            throw MCPToolError(message: "الوسيط steps/segments مطلوب: مصفوفة {text, label?, seconds?} أو {text, point_text}.")
        }
        let pace = doubleArg(args, "pace") ?? 0.55
        let startDelay = max(doubleArg(args, "start_delay_ms") ?? 600, 0) / 1000
        struct Step {
            let rects: [CGRect]; let label: String?; let seconds: Double
            let documentID: UUID; let pageIndex: Int; let matched: String; let rtl: Bool
            let pageSize: BoardPageSize
        }
        var steps: [Step] = []
        var failures: [String] = []
        for raw in rawInput.prefix(30) {
            guard let stepArgs = raw as? [String: Any] else { continue }
            do {
                var findArgs = stepArgs
                if findArgs["text"] == nil, let pt = stringArg(stepArgs, "point_text") { findArgs["text"] = pt }
                let found = try await matchedTextRects(session: session, args: findArgs)
                let spoken = stringArg(stepArgs, "speech") ?? stringArg(stepArgs, "label") ?? stringArg(stepArgs, "text") ?? found.matchedText
                steps.append(Step(rects: found.rects,
                                  label: stringArg(stepArgs, "label"),
                                  seconds: min(max(doubleArg(stepArgs, "seconds") ?? speechSeconds(text: spoken, pace: pace), 2.5), 120),
                                  documentID: found.doc.id, pageIndex: found.index,
                                  matched: found.matchedText, rtl: isArabic(found.matchedText),
                                  pageSize: found.doc.pages[found.index].pageSize))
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
            if startDelay > 0 { try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(startDelay)) }
            // مواعيد مطلقة: تأخّر خطوة لا يتراكم على بقية الشرح.
            let sequenceStart = Date()
            var cumulative = 0.0
            for step in steps {
                if Task.isCancelled { return }
                ClaudePointerState.shared.show(rects: step.rects, label: step.label,
                                               documentID: step.documentID, pageIndex: step.pageIndex,
                                               persistent: false, seconds: step.seconds + 0.4,
                                               rightToLeft: step.rtl, pageSize: step.pageSize)
                cumulative += step.seconds
                let wait = sequenceStart.addingTimeInterval(cumulative)
                    .timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(nanoseconds: boardSafeSleepNanoseconds(wait))
                }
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
        let seconds = min(max(doubleArg(args, "seconds") ?? speechSeconds(text: stringArg(args, "label") ?? "شرح", pace: doubleArg(args, "pace") ?? 0.55), 4), 120)
        sequenceTask?.cancel()
        ClaudePointerState.shared.move(to: point, label: stringArg(args, "label"),
                                       documentID: doc.id, pageIndex: index,
                                       persistent: boolArg(args, "persistent") ?? false,
                                       seconds: seconds, pageSize: pageSize)
        return "انزلق المؤشر إلى (\(String(format: "%.2f", nx))، \(String(format: "%.2f", ny))) في صفحة \(index + 1)."
    }

    private static func pointAtText(session: EditorSession, args: [String: Any],
                                    persistent: Bool) async throws -> String {
        let found = try await matchedTextRects(session: session, args: args)
        let seconds = min(max(doubleArg(args, "seconds") ?? speechSeconds(text: stringArg(args, "label") ?? found.matchedText, pace: doubleArg(args, "pace") ?? 0.55), 4), 120)
        sequenceTask?.cancel()
        ClaudePointerState.shared.show(rects: found.rects,
                                       label: stringArg(args, "label"),
                                       documentID: found.doc.id, pageIndex: found.index,
                                       persistent: persistent, seconds: seconds,
                                       rightToLeft: isArabic(found.matchedText),
                                       pageSize: found.doc.pages[found.index].pageSize)
        return persistent
            ? "ظلّلت وأشرت بالماوس إلى: «\(found.matchedText)» في صفحة \(found.index + 1) (يبقى حتى clear_pointer)."
            : "أشرت بالماوس إلى: «\(found.matchedText)» في صفحة \(found.index + 1) لمدة \(Int(seconds)) ثوانٍ."
    }

    /// أدوات نافذة Muse: لا تحتاج جلسة محرر، وتعمل حتى لو النافذة مخفية (تفتحها).
    private static func windowTool(name: String, args: [String: Any]) throws -> String? {
        let win = ClaudeWindowState.shared
        switch name {
        case "get_window":
            return "نافذة Muse: " + win.frameDescription
        case "set_window":
            let nx = doubleArg(args, "x")
            let ny = doubleArg(args, "y")
            let nw = doubleArg(args, "width") ?? doubleArg(args, "w")
            let nh = doubleArg(args, "height") ?? doubleArg(args, "h")
            guard nx != nil || ny != nil || nw != nil || nh != nil else {
                throw MCPToolError(message: "أعطِ واحداً على الأقل من x,y,width,height (كسور 0-1).")
            }
            for value in [nx, ny, nw, nh] {
                if let value, !value.isFinite {
                    throw MCPToolError(message: "قيم النافذة يجب أن تكون أرقاماً صالحة (كسور 0-1).")
                }
            }
            win.isVisible = true
            win.minimized = false
            win.apply(x: nx ?? win.x, y: ny ?? win.y,
                      w: nw ?? win.w, h: nh ?? win.h, animated: true)
            return "حرّكت نافذتي أمام عمر إلى: " + win.frameDescription
        case "minimize_window":
            win.minimize(animated: true)
            return "صغّرت نافذتي أمام عمر: " + win.frameDescription
        case "maximize_window":
            win.maximize(animated: true)
            return "كبّرت نافذتي للنصف العلوي أمام عمر: " + win.frameDescription
        case "reset_window":
            win.isVisible = true
            win.reset(animated: true)
            return "أعدت نافذتي للنصف العلوي أمام عمر: " + win.frameDescription
        default:
            return nil
        }
    }

    static func callTool(name: String, args: [String: Any]) async throws -> String {
        if name == "execute_action" {
            return try await executeAction(args: args)
        }
        if let windowResult = try windowTool(name: name, args: args) {
            return windowResult
        }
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
            out += "\n" + textBoxesDescription(page: page)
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

        case "insert_text", "write_note":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                throw MCPToolError(message: "الوسيط text مطلوب.")
            }
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            // كشف المطبوع بسطور OCR حتى لا يُكدَّس النص فوق سطور الدرس.
            let ocrRects = (doubleArg(args, "x") == nil && doubleArg(args, "y") == nil)
                ? await ocrOccupiedRects(session: session, document: doc, pageIndex: index)
                : []
            let occupied = occupiedRects(page: page, ocrRects: ocrRects)
            var box = makePlacedTextBox(page: page, text: text, args: args, occupied: occupied)
            // الكتابة حية بإيقاع النطق: لا نص جاهز يظهر دفعة واحدة.
            let animate = boolArg(args, "animate") ?? true
            if animate { box.text = "" }
            var newIndex = page.extras.texts.count
            session.performPageEdit(documentID: doc.id, pageIndex: index,
                                    actionName: name == "write_note" ? "ملاحظة Muse" : "إدراج نص MCP") { page in
                page.extras.texts.append(box)
                newIndex = page.extras.texts.count - 1
            }
            session.save()
            if animate {
                let mode: LiveWriteMode = (stringArg(args, "mode") ?? "typed")
                    .lowercased() == "pen" ? .pen : .typed
                await liveWriteBox(session: session, documentID: doc.id,
                                   pageIndex: index, box: box, fullText: text,
                                   mode: mode,
                                   seconds: doubleArg(args, "seconds"),
                                   pace: doubleArg(args, "pace") ?? 1,
                                   lineSpacing: page.lineSpacing,
                                   pageSize: page.pageSize)
            }
            box.text = text
            let updated = session.document(doc.id)?.pages[index] ?? page
            return placedBoxResult(page: updated, box: box, index: newIndex,
                                   pageNumber: index + 1, docName: doc.name)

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
            // نفس مسار إدراج عمر: عرض الهوامش وأول فراغ لا يغطي المحتوى.
            session.addTable(rows: rows, columns: columns, style: style,
                             documentID: doc.id, pageIndex: index, cells: cells,
                             fontSize: doubleArg(args, "fontSize").map { CGFloat($0) },
                             lineSpacing: doubleArg(args, "lineSpacing").map { CGFloat($0) },
                             textColorHex: stringArg(args, "textColorHex"))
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
            var newPage = BoardPageData()
            newPage.template = .lined
            newPage.showsWritingGuides = true
            let newIndex = session.addPage(to: doc.id, after: index, page: newPage)
            session.activePageIndex = newIndex
            session.save()
            return "أُضيفت صفحة شرح مسطرة جديدة رقم \(newIndex + 1)."

        case "point_at_text":
            return try await pointAtText(session: session, args: args, persistent: false)

        case "highlight_text":
            return try await pointAtText(session: session, args: args, persistent: true)

        case "clear_pointer":
            sequenceTask?.cancel()
            ClaudePointerState.shared.clear()
            WordPointerState.shared.clear()
            LiveWriteState.shared.clear()
            return "أُخفي مؤشر Muse والتظليل."

        case "point_words", "explain_line":
            return try await wordTool(name: name, args: args, session: session) ?? ""

        case "point_sequence", "explain_sync":
            if sequenceWantsWords(args: args) {
                return try await wordPointSequence(session: session, args: args)
            }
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

        case "list_text_boxes":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            return "الملف: \(doc.name) — صفحة \(index + 1) من \(doc.pages.count)\n"
                + textBoxesDescription(page: doc.pages[index])

        case "move_text_box":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            let boxIndex = try textBoxIndex(page: page, args: args)
            let nx = doubleArg(args, "x")
            let ny = doubleArg(args, "y")
            let nw = doubleArg(args, "width") ?? doubleArg(args, "w")
            let nh = doubleArg(args, "height") ?? doubleArg(args, "h")
            guard nx != nil || ny != nil || nw != nil || nh != nil else {
                throw MCPToolError(message: "أعطِ واحداً على الأقل من x,y,width,height (كسور 0-1).")
            }
            var moved: BoardText?
            session.performPageEdit(documentID: doc.id, pageIndex: index,
                                    actionName: "تحريك صندوق نص MCP") { page in
                var box = page.extras.texts[boxIndex]
                let pageWidth = page.pageSize.width
                let pageHeight = page.pageSize.height
                var rect = box.rect
                if let nw { rect.size.width = min(max(CGFloat(nw) * pageWidth, 40), pageWidth) }
                if let nh { rect.size.height = min(max(CGFloat(nh) * pageHeight, 24), pageHeight) }
                if let nx { rect.origin.x = CGFloat(min(max(nx, 0), 1)) * pageWidth }
                if let ny { rect.origin.y = CGFloat(min(max(ny, 0), 1)) * pageHeight }
                rect.origin.x = min(max(rect.origin.x, 0), max(pageWidth - rect.width, 0))
                rect.origin.y = min(max(rect.origin.y, 0), max(pageHeight - rect.height, 0))
                box.x = rect.minX; box.y = rect.minY; box.w = rect.width; box.h = rect.height
                page.extras.texts[boxIndex] = box
                moved = box
            }
            session.save()
            let updatedPage = session.document(doc.id)?.pages[index] ?? page
            let shown = moved ?? updatedPage.extras.texts[boxIndex]
            return "حُرّك صندوق النص:\n" + textBoxLine(page: updatedPage, box: shown, index: boxIndex)

        case "delete_text_box":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            let boxIndex = try textBoxIndex(page: page, args: args)
            let removed = page.extras.texts[boxIndex]
            session.performPageEdit(documentID: doc.id, pageIndex: index,
                                    actionName: "حذف صندوق نص MCP") { page in
                page.extras.texts.remove(at: boxIndex)
            }
            session.save()
            let preview = String(removed.text.prefix(60)).replacingOccurrences(of: "\n", with: " ")
            return "حُذف صندوق النص [\(boxIndex)] id=\(removed.id.uuidString) «\(preview)». قابل للتراجع بـ undo."

        case "set_text_box_style":
            let doc = try currentDocument(session)
            let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
            let page = doc.pages[index]
            let boxIndex = try textBoxIndex(page: page, args: args)
            var styled: BoardText?
            session.performPageEdit(documentID: doc.id, pageIndex: index,
                                    actionName: "تنسيق صندوق نص MCP") { page in
                var box = page.extras.texts[boxIndex]
                if let newText = stringArg(args, "text") { box.text = newText }
                if let fontSize = doubleArg(args, "fontSize") { box.fontSize = CGFloat(fontSize) }
                if let bold = boolArg(args, "bold") { box.isBold = bold }
                if let italic = boolArg(args, "italic") { box.isItalic = italic }
                if let underline = boolArg(args, "underline") { box.isUnderlined = underline }
                if let strike = boolArg(args, "strikethrough") { box.isStrikethrough = strike }
                let needsRun = stringArg(args, "colorHex") != nil
                    || doubleArg(args, "fontSize") != nil
                    || boolArg(args, "bold") != nil || boolArg(args, "italic") != nil
                    || boolArg(args, "underline") != nil || boolArg(args, "strikethrough") != nil
                if needsRun, !box.text.isEmpty {
                    box.styleRuns.append(TextStyleRun(
                        location: 0, length: (box.text as NSString).length,
                        isBold: boolArg(args, "bold"), isItalic: boolArg(args, "italic"),
                        isUnderlined: boolArg(args, "underline"),
                        isStrikethrough: boolArg(args, "strikethrough"),
                        colorHex: stringArg(args, "colorHex"),
                        fontSize: doubleArg(args, "fontSize").map { CGFloat($0) }))
                }
                page.extras.texts[boxIndex] = box
                styled = box
            }
            session.save()
            let updatedPage2 = session.document(doc.id)?.pages[index] ?? page
            let shown2 = styled ?? updatedPage2.extras.texts[boxIndex]
            return "نُسّق صندوق النص:\n" + textBoxLine(page: updatedPage2, box: shown2, index: boxIndex)

        case "set_handwriting_to_text":
            let enabled = boolArg(args, "enabled") ?? true
            let lang = stringArg(args, "language") ?? "auto"
            UserDefaults.standard.set(enabled, forKey: "CivilBoard.HandwritingEnabled")
            UserDefaults.standard.set(lang, forKey: "CivilBoard.RecognitionLanguage")
            NotificationCenter.default.post(name: .civilBoardSettingsControl, object: nil,
                userInfo: ["handwriting": enabled, "recognitionLanguage": lang])
            return enabled ? "فُعّل تحويل خط اليد لنص (\(lang)): كلمة ثم مسافة بمقدار مربع الممحاة ثم الكلمة التالية." : "أُوقف تحويل خط اليد لنص."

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
            if let text = try await extraTool6(name: name, args: args, session: session) {
                return text
            }
            if let text = try extraTool(name: name, args: args, session: session) {
                return text
            }
            if let text = try extraTool2(name: name, args: args, session: session) {
                return text
            }
            if let text = try await extraTool3(name: name, args: args, session: session) {
                return text
            }
            if let text = try await extraTool4(name: name, args: args, session: session) {
                return text
            }
            if let text = try await extraTool5(name: name, args: args, session: session) {
                return text
            }
            if let text = try await extraTool8(name: name, args: args, session: session) {
                return text
            }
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
    private var heartbeatTask: Task<Void, Never>?
    /// آخر سطر وصل من الخادم (أمر أو keepalive). إن تقادم فالاتصال ميت صامتاً
    /// (نصف مفتوح بعد الخلفية/تبديل الشبكة) ويجب إعادة الاشتراك لا الانتظار.
    private var lastLineAt = Date.distantPast
    private var seenMessageIDs: Set<String> = []
    private var seenMessageOrder: [String] = []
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
        startHeartbeatIfNeeded()
        if streamTask != nil {
            // مهمة موجودة لكن صامتة طويلاً = اتصال ميت لا يخطئ ولا يصل:
            // أعد الاشتراك بدل اعتبار الربط حياً (سبب صمت 2026-12-13 مساءً).
            if Date().timeIntervalSince(lastLineAt) > 45 { restartStream() }
            return
        }
        statusMessage = "جارٍ الاتصال بالربط التلقائي…"
        lastLineAt = Date()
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
                backoff = min(backoff * 2, 15)
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        isConnected = false
        statusMessage = "الربط التلقائي متوقف"
    }

    /// عودة التطبيق للمقدمة: انشر الحضور فوراً وأعد الاشتراك إن كان التيار صامتاً،
    /// فالنظام يعلّق التطبيق في الخلفية ويموت الاتصال دون أي خطأ يصلنا.
    func foreground() {
        // لا تُحيِ ربطاً عطّله عمر أصلاً.
        guard UserDefaults.standard.bool(forKey: "CivilBoard.MCP.Enabled") else { return }
        start()
        Task { @MainActor in await self.publishPresence() }
    }

    private func restartStream() {
        streamTask?.cancel()
        streamTask = nil
        isConnected = false
        start()
    }

    private func publishPresence() async {
        await publish(["kind": "presence", "status": "online",
                       "app": "CivilBoard",
                       "time": ISO8601DateFormatter().string(from: Date())])
    }

    /// نبض حضور كل 25 ثانية ما دام التطبيق في المقدمة، ومراقب صمت:
    /// ntfy يرسل keepalive كل ~45 ثانية، فصمت >90 ثانية يعني اتصالاً ميتاً.
    private func startHeartbeatIfNeeded() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, !Task.isCancelled, self.streamTask != nil else { continue }
                if Date().timeIntervalSince(self.lastLineAt) > 90 {
                    self.statusMessage = "صمت الربط طويلاً، إعادة اشتراك…"
                    self.restartStream()
                }
                await self.publishPresence()
            }
        }
    }

    func restart() {
        stop()
        seenMessageIDs.removeAll()
        seenMessageOrder.removeAll()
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
        request.timeoutInterval = 100
        request.setValue("CivilBoard", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw MCPToolError(message: "ntfy HTTP \(http.statusCode)")
        }
        isConnected = true
        statusMessage = "متصل تلقائياً بـ Muse (بلا نفق)"
        lastLineAt = Date()
        // الحضور لا يعطّل قراءة الأوامر: يُنشر بالتوازي مع بدء الاستماع.
        Task { @MainActor in await self.publishPresence() }
        for try await line in bytes.lines {
            if Task.isCancelled { return }
            lastLineAt = Date()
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
            seenMessageOrder.append(id)
            if seenMessageOrder.count > 500 {
                let dropped = seenMessageOrder.prefix(seenMessageOrder.count - 500)
                for old in dropped { seenMessageIDs.remove(old) }
                seenMessageOrder.removeFirst(seenMessageOrder.count - 500)
            }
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
                    let text = try await self.callToolWithTimeout(name: name, arguments: arguments)
                    // أثناء الإشارة/التظليل يتحرك Muse في نافذة الاتصال كأنه يشرح بصوته.
                    if ["point_at_text", "highlight_text", "point_sequence", "move_pointer"].contains(name) {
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
        case "batch":
            // عدة أدوات برسالة واحدة ونتيجة واحدة: رحلة شبكة واحدة بدل رحلة لكل خطوة.
            let callID = Self.idString(payload["id"])
            let calls = payload["calls"] as? [[String: Any]] ?? []
            Task { @MainActor in
                var parts: [String] = []
                var allOK = true
                for call in calls {
                    let name = call["name"] as? String ?? ""
                    let arguments = call["arguments"] as? [String: Any] ?? [:]
                    do {
                        let text = try await MCPTools.callTool(name: name, args: arguments)
                        parts.append("[\(name)] OK\n\(text)")
                    } catch let error as MCPToolError {
                        allOK = false
                        parts.append("[\(name)] ERROR\n\(error.message)")
                    } catch {
                        allOK = false
                        parts.append("[\(name)] ERROR\n\(error.localizedDescription)")
                    }
                }
                await self.publish(["kind": "result", "id": callID, "name": "batch",
                                    "ok": allOK, "text": parts.joined(separator: "\n\n")])
            }
        case "chat":
            let from = payload["from"] as? String ?? "muse"
            guard from == "muse", let text = payload["text"] as? String, !text.isEmpty else { return }
            MuseChatStore.shared.append(from: "muse", text: text)
        case "speaking":
            break // أُزيلت نافذة الأفاتار؛ المكالمة الحقيقية في تطبيق Muse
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

    /// مهلة قصوى لأي أداة: نتيجة (ولو خطأ مهلة) تصل Muse دائماً بدل صمت مفتوح.
    private func callToolWithTimeout(name: String, arguments: [String: Any]) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { @MainActor in
                try await MCPTools.callTool(name: name, args: arguments)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 120_000_000_000)
                throw MCPToolError(message: "انتهت مهلة الأداة \(name) بعد 120 ثانية")
            }
            guard let result = try await group.next() else {
                throw MCPToolError(message: "لا نتيجة من الأداة \(name)")
            }
            group.cancelAll()
            return result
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
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("CivilBoard", forHTTPHeaderField: "Title")
        request.httpBody = MCPServerManager.jsonData(payload)
        // ثلاث محاولات بتراجع: نتيجة ضائعة تعني انتظاراً وإعادة من Muse (بطء محسوس).
        for attempt in 0...2 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
            }
            if let (_, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return
            }
        }
        statusMessage = "تعذّر إرسال نتيجة إلى Muse، تحقق من الاتصال"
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
/// حدود السحب الحي لنافذة Muse: يحسبها المضيف من الإطار المعروض حتى تبقى
/// النافذة داخل الشاشة أثناء السحب دون أي كتابة حالة لكل إطار.
struct MusePanelDragLimits {
    var panelSize: CGSize = .zero
    var minOffset: CGSize = CGSize(width: -10000, height: -10000)
    var maxOffset: CGSize = CGSize(width: 10000, height: 10000)
    var minSize: CGSize = CGSize(width: 260, height: 300)
    var maxWidthLeading: CGFloat = 10000
    var maxWidthTrailing: CGFloat = 10000
    var maxHeight: CGFloat = 10000

    static func onScreen(panelSize: CGSize, left: CGFloat, top: CGFloat, screen: CGSize) -> MusePanelDragLimits {
        let W = screen.width, H = screen.height
        return MusePanelDragLimits(
            panelSize: panelSize,
            minOffset: CGSize(width: 8 - left, height: 8 - top),
            maxOffset: CGSize(width: W - 8 - left - panelSize.width,
                              height: H - 8 - top - panelSize.height),
            minSize: CGSize(width: min(max(W * 0.24, 300), max(W - 16, 1)),
                            height: min(max(H * 0.18, 320), max(H - 16, 1))),
            maxWidthLeading: left + panelSize.width - 8,
            maxWidthTrailing: W - 8 - left,
            maxHeight: H - 8 - top)
    }
}

struct MuseChatPanelView: View {
    let onClose: () -> Void
    /// تُستدعى مرة واحدة عند انتهاء السحب بالترجمة النهائية؛ لا كتابة حالة أثناء السحب.
    var onDragEnded: ((CGFloat) -> Void)? = nil
    var onSnapToHalf: (() -> Void)? = nil
    var onMoveEnded: ((CGSize) -> Void)? = nil
    var onResizeEnded: ((CGSize, Bool) -> Void)? = nil
    var isMinimized: Bool = false
    var onToggleMinimize: (() -> Void)? = nil
    var dragLimits = MusePanelDragLimits()

    // حالة إيماءة محلية فقط: الحركة الحية offset/scaleEffect، فلا إعادة تخطيط
    // ولا تغيير حجم WKWebView لكل إطار، والتثبيت مرة واحدة في onEnded.
    private struct ResizeDrag { var translation: CGSize = .zero; var leading = false }
    @GestureState private var moveTranslation: CGSize = .zero
    @GestureState private var resizeDrag = ResizeDrag()
    @GestureState private var heightTranslation: CGFloat = 0

    private func rubber(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        if v < lo { return lo + (v - lo) * 0.25 }
        if v > hi { return hi + (v - hi) * 0.25 }
        return v
    }

    private var liveOffset: CGSize {
        CGSize(width: rubber(moveTranslation.width, dragLimits.minOffset.width, dragLimits.maxOffset.width),
               height: rubber(moveTranslation.height, dragLimits.minOffset.height, dragLimits.maxOffset.height))
    }

    /// مقياس حي لتغيير الحجم/الارتفاع مع مرساة فيزيائية (UnitPoint صريح لا يتأثر بـ RTL):
    /// الحافة المقابلة للمقبض ثابتة وحافة المقبض تتبع الإصبع.
    private var liveScale: (x: CGFloat, y: CGFloat, anchor: UnitPoint) {
        let pw = max(dragLimits.panelSize.width, 1)
        let ph = max(dragLimits.panelSize.height, 1)
        let minW = dragLimits.minSize.width, minH = dragLimits.minSize.height
        if resizeDrag.translation != .zero {
            let dw = resizeDrag.leading ? -resizeDrag.translation.width : resizeDrag.translation.width
            let maxW = resizeDrag.leading ? dragLimits.maxWidthLeading : dragLimits.maxWidthTrailing
            let newW = min(max(pw + dw, minW), max(maxW, minW))
            let newH = min(max(ph + resizeDrag.translation.height, minH), max(dragLimits.maxHeight, minH))
            return (newW / pw, newH / ph, UnitPoint(x: resizeDrag.leading ? 1 : 0, y: 0))
        }
        if heightTranslation != 0 {
            let newH = min(max(ph + heightTranslation, minH), max(dragLimits.maxHeight, minH))
            return (1, newH / ph, UnitPoint(x: 0.5, y: 0))
        }
        return (1, 1, UnitPoint(x: 0.5, y: 0.5))
    }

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
        let s = liveScale
        return VStack(spacing: 0) {
            topMoveGrip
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
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .leading) { sideMoveGrip }
        .overlay(alignment: .trailing) { sideMoveGrip }
        // Panel content is RTL, so .bottomLeading is the physical bottom-RIGHT
        // corner (trailing edge resize) and .bottomTrailing is physical
        // bottom-LEFT (leading edge resize). Map to physical edges.
        .overlay(alignment: .bottomLeading) { resizeHandle(leading: false) }
        .overlay(alignment: .bottomTrailing) { resizeHandle(leading: true) }
        .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
        .scaleEffect(x: s.x, y: s.y, anchor: s.anchor)
        .offset(liveOffset)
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

    /// شريط علوي واضح بعرض النافذة: اسحبه من أي مكان لتحريك النافذة يميناً ويساراً وأعلى وأسفل.
    private var topMoveGrip: some View {
        ZStack {
            Color.accentColor.opacity(0.16)
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.and.right")
                Capsule().fill(Color.accentColor.opacity(0.75)).frame(width: 72, height: 6)
                Image(systemName: "arrow.up.and.down")
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color.accentColor)
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .highPriorityGesture(moveGesture)
        .onTapGesture(count: 2) { onSnapToHalf?() }
        .accessibilityLabel("اسحب من الأعلى لتحريك نافذة Muse، نقر مزدوج لإعادتها إلى النصف العلوي")
    }

    /// مقبض جانبي واضح (يمين ويسار): اسحبه لتحريك النافذة، لا لتغيير حجمها.
    /// يبتعد عن الرأس والأسفل حتى لا يحجب الأزرار ولا مقابض تغيير الحجم،
    /// ولا يغطي إلا حافة المحتوى فلا يتعارض مع تمرير الموقع في الداخل.
    private var sideMoveGrip: some View {
        ZStack {
            Color.accentColor.opacity(0.14)
            Capsule()
                .fill(Color.accentColor.opacity(0.75))
                .frame(width: 6, height: 72)
        }
        .frame(width: 28)
        .frame(maxHeight: .infinity)
        .padding(.top, 104)
        .padding(.bottom, 64)
        .contentShape(Rectangle())
        .highPriorityGesture(moveGesture)
        .accessibilityLabel("اسحب من الجانب لتحريك نافذة Muse يميناً ويساراً")
    }

    private var moveGesture: some Gesture { makeMoveGesture(minimumDistance: 1) }

    private func makeMoveGesture(minimumDistance: CGFloat) -> some Gesture {
        // .global: ترجمة فيزيائية لا تتأثر بـ offset/scaleEffect الحي.
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .updating($moveTranslation) { value, state, transaction in
                transaction.animation = nil
                state = value.translation
            }
            .onEnded { value in onMoveEnded?(value.translation) }
    }

    private func resizeHandle(leading: Bool) -> some View {
        Circle().fill(Color.accentColor.opacity(0.9))
            .frame(width: 26, height: 26)
            .overlay(Image(systemName: leading ? "arrow.down.left" : "arrow.down.right")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.white))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($resizeDrag) { value, state, transaction in
                    transaction.animation = nil
                    state = ResizeDrag(translation: value.translation, leading: leading)
                }
                .onEnded { onResizeEnded?($0.translation, leading) })
            .accessibilityLabel("تغيير حجم نافذة Muse بحرية")
    }

    /// مقبض فاصل تقسيم الشاشة: اسحبه لتغيير النسبة، وانقره نقراً مزدوجاً للعودة إلى النصف تماماً.
    private var splitDivider: some View {
        ZStack {
            Color(uiColor: .systemGray4)
            Capsule()
                .fill(Color(uiColor: .systemGray))
                .frame(width: 72, height: 6)
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($heightTranslation) { value, state, transaction in
                    transaction.animation = nil
                    state = value.translation.height
                }
                .onEnded { value in onDragEnded?(value.translation.height) }
        )
        .onTapGesture(count: 2) { onSnapToHalf?() }
        .accessibilityLabel("مقبض تقسيم الشاشة: اسحب لتغيير الحجم، نقر مزدوج للنصف تماماً")
    }

    private var header: some View {
        // رأس اللوحة باتجاه يسار-يمين حتى يكون سهم التصغير أعلى اليسار دائماً
        // (يسار منطقة الكيبورد كما طلب عمر) ويصغّر اللوحة فقط.
        HStack(spacing: 10) {
            Button { onClose() } label: {
                Image(systemName: "chevron.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("إغلاق نافذة Muse")
            Button { onToggleMinimize?() } label: {
                Image(systemName: isMinimized ? "arrow.up.left.and.arrow.down.right.circle.fill" : "minus.circle.fill")
                    .font(.system(size: 26)).foregroundStyle(Color.orange)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(isMinimized ? "استعادة حجم نافذة Muse" : "تصغير نافذة Muse إلى نافذة عائمة صغيرة")
            Button { onSnapToHalf?() } label: {
                Image(systemName: "rectangle.split.1x2.fill")
                    .font(.system(size: 22)).foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 40)
            }
            .accessibilityLabel("إعادة نافذة Muse إلى النصف العلوي داخل الشاشة")
            Button { ClaudeWindowState.shared.snapPhysical(side: .left) } label: {
                Image(systemName: "rectangle.lefthalf.inset.filled")
                    .font(.system(size: 22)).foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("إلصاق نافذة Muse باليسار الفيزيائي")
            Button { ClaudeWindowState.shared.snapPhysical(side: .right) } label: {
                Image(systemName: "rectangle.righthalf.inset.filled")
                    .font(.system(size: 22)).foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("إلصاق نافذة Muse باليمين الفيزيائي")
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
        .buttonStyle(ClaudeHeaderButtonStyle())
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .simultaneousGesture(makeMoveGesture(minimumDistance: 8))
        .onTapGesture(count: 2) { onSnapToHalf?() }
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
