// Pointer support: pencil, laser and selection pointer models for the CivilBoard editor.
// CI retry after macOS runner acquisition failure.
import SwiftUI
import UIKit

// MARK: - Pointer models

enum PointerMode: String, Codable, CaseIterable, Identifiable {
    case mouse
    case laser

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mouse: return "الماوس"
        case .laser: return "الليزر"
        }
    }

    var systemImage: String {
        switch self {
        case .mouse: return "cursorarrow"
        case .laser: return "cursorarrow.rays"
        }
    }
}

// MARK: - Pointer configuration

struct PointerConfiguration: Codable, Equatable {

    var mode: PointerMode
    var laserColorHex: String
    var laserWidth: CGFloat
    var sensitivity: CGFloat
    var mousePointerSize: CGFloat

    init(
        mode: PointerMode = .mouse,
        laserColor: UIColor = .systemRed,
        laserWidth: CGFloat = 8,
        sensitivity: CGFloat = 1.35,
        mousePointerSize: CGFloat = 32
    ) {
        self.mode = mode
        laserColorHex = laserColor.hexString
        self.laserWidth = Self.clampedLaserWidth(laserWidth)
        self.sensitivity = Self.clampedSensitivity(sensitivity)
        self.mousePointerSize = Self.clampedPointerSize(mousePointerSize)
    }

    var laserColor: UIColor {
        get { UIColor(hex: laserColorHex) ?? .systemRed }
        set { laserColorHex = newValue.hexString }
    }

    mutating func normalize() {
        laserWidth = Self.clampedLaserWidth(laserWidth)
        sensitivity = Self.clampedSensitivity(sensitivity)
        mousePointerSize = Self.clampedPointerSize(mousePointerSize)

        if UIColor(hex: laserColorHex) == nil {
            laserColorHex = UIColor.systemRed.hexString
        }
    }

    static func clampedLaserWidth(_ value: CGFloat) -> CGFloat { min(max(value, 3), 24) }
    static func clampedSensitivity(_ value: CGFloat) -> CGFloat { min(max(value, 0.6), 2.5) }
    static func clampedPointerSize(_ value: CGFloat) -> CGFloat { min(max(value, 24), 48) }

    private enum CodingKeys: String, CodingKey {
        case mode, laserColorHex, laserWidth, sensitivity, mousePointerSize
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        mode = try container.decodeIfPresent(PointerMode.self, forKey: .mode) ?? .mouse
        laserColorHex = try container.decodeIfPresent(String.self, forKey: .laserColorHex) ?? UIColor.systemRed.hexString
        laserWidth = Self.clampedLaserWidth(try container.decodeIfPresent(CGFloat.self, forKey: .laserWidth) ?? 8)
        sensitivity = Self.clampedSensitivity(try container.decodeIfPresent(CGFloat.self, forKey: .sensitivity) ?? 1.35)
        mousePointerSize = Self.clampedPointerSize(try container.decodeIfPresent(CGFloat.self, forKey: .mousePointerSize) ?? 32)

        if UIColor(hex: laserColorHex) == nil {
            laserColorHex = UIColor.systemRed.hexString
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mode, forKey: .mode)
        try container.encode(laserColorHex, forKey: .laserColorHex)
        try container.encode(Self.clampedLaserWidth(laserWidth), forKey: .laserWidth)
        try container.encode(Self.clampedSensitivity(sensitivity), forKey: .sensitivity)
        try container.encode(Self.clampedPointerSize(mousePointerSize), forKey: .mousePointerSize)
    }
}

// MARK: - Mouse pointer overlay

@MainActor
final class PointerController: ObservableObject {
    @Published var pointerLocation: CGPoint = .zero
    @Published var selectionRect: CGRect?
    @Published var selectionMode: Bool = false
    @Published var isDragging: Bool = false
    @Published var isSelecting: Bool = false

    var pageBounds: CGRect = .zero
    var mousePointerSize: CGFloat = 30
    var selectionHeight: CGFloat = 24

    /// أثر خط الليزر من رأس السهم: ذاكرة فقط، لا يُحفظ في المستند
    /// ولا يظهر في PDF/التصدير (الرسم من نموذج الصفحة وحده).
    @Published var laserSamples: [LaserTrailSample] = []
    let laserLifetime: TimeInterval = 2.8
    private var laserClearWork: DispatchWorkItem?

    /// يضيف نقطة لخط الليزر (بخنق مسافة حتى لا تتضخم العينات)،
    /// ويجدول مسح الأثر كله بعد انتهاء عمره من آخر نقطة.
    func addLaserSample(at point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite else { return }
        if let last = laserSamples.last,
           hypot(point.x - last.location.x, point.y - last.location.y) < 2 {
            return
        }
        laserSamples.append(LaserTrailSample(location: point))
        if laserSamples.count > 900 {
            laserSamples.removeFirst(laserSamples.count - 900)
        }
        laserClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.laserSamples = []
        }
        laserClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + laserLifetime + 0.15,
                                      execute: work)
    }

    func clearLaser() {
        laserClearWork?.cancel()
        laserClearWork = nil
        if !laserSamples.isEmpty { laserSamples = [] }
    }

    private var selectionStart: CGPoint?

    func move(to location: CGPoint) {
        let clamped: CGPoint
        if pageBounds == .zero {
            clamped = location
        } else {
            let size = mousePointerSize
            let minX = pageBounds.minX + size * 0.06
            let maxX = max(pageBounds.maxX - size * 0.94, minX)
            let minY = pageBounds.minY + size * 0.02
            let maxY = max(pageBounds.maxY - size * 0.98, minY)

            clamped = CGPoint(
                x: min(max(location.x, minX), maxX),
                y: min(max(location.y, minY), maxY)
            )
        }
        pointerLocation = clamped
    }

    func beginSelection(at point: CGPoint) {
        selectionStart = point
        selectionRect = CGRect(x: point.x, y: point.y - selectionHeight / 2, width: 0, height: selectionHeight)
    }

    func updateSelection(to point: CGPoint) {
        guard let start = selectionStart else { return }
        let minX = min(start.x, point.x)
        let maxX = max(start.x, point.x)
        let width = max(maxX - minX, 0)
        selectionRect = CGRect(x: minX, y: start.y - selectionHeight / 2, width: width, height: selectionHeight)
    }

    /// انتهاء السحب ينهي التحديد فوراً: لا إطار أزرق عالق
    /// بعد الإفلات، ولا وضع تحديد يبقى مفعّلاً بالخفاء.
    func endSelection() {
        selectionRect = nil
        selectionStart = nil
        selectionMode = false
        isSelecting = false
    }

    func clearSelection() {
        selectionRect = nil
        selectionStart = nil
        selectionMode = false
        isSelecting = false
    }
}

private struct WindowsCursorShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: w * 0.06, y: h * 0.02))
        path.addLine(to: CGPoint(x: w * 0.06, y: h * 0.76))
        path.addLine(to: CGPoint(x: w * 0.26, y: h * 0.55))
        path.addLine(to: CGPoint(x: w * 0.44, y: h * 0.94))
        path.addLine(to: CGPoint(x: w * 0.60, y: h * 0.86))
        path.addLine(to: CGPoint(x: w * 0.43, y: h * 0.50))
        path.addLine(to: CGPoint(x: w * 0.78, y: h * 0.50))
        path.closeSubpath()
        return path
    }
}

private struct CursorShapeView: View {
    let size: CGFloat

    var body: some View {
        WindowsCursorShape()
            .fill(Color.white)
            .overlay(WindowsCursorShape().stroke(Color.black, lineWidth: 1.2))
            .frame(width: size, height: size)
    }
}

struct MousePointerOverlay: View {
    @ObservedObject var controller: PointerController
    let mousePointerSize: CGFloat

    private let windowsBlue = Color(red: 0.0, green: 0.47, blue: 0.83)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let translation = value.translation
                                let distance = hypot(translation.width, translation.height)
                                if distance > 5 { controller.isDragging = true }

                                controller.move(to: value.location)
                                // خط الليزر يتبع رأس السهم نفسه بالقلم أو الإصبع.
                                controller.addLaserSample(at: CGPoint(
                                    x: controller.pointerLocation.x - mousePointerSize * 0.04,
                                    y: controller.pointerLocation.y - mousePointerSize * 1.03))

                                if controller.selectionMode && controller.isDragging {
                                    let tipLocation = CGPoint(
                                        x: controller.pointerLocation.x - mousePointerSize * 0.06,
                                        y: controller.pointerLocation.y - mousePointerSize * 0.98
                                    )

                                    if !controller.isSelecting {
                                        controller.beginSelection(at: tipLocation)
                                        controller.isSelecting = true
                                    } else {
                                        controller.updateSelection(to: tipLocation)
                                    }
                                }
                            }
                            .onEnded { _ in
                                if controller.isDragging {
                                    // الإطار يختفي فور الإفلات.
                                    controller.endSelection()
                                } else if controller.selectionMode {
                                    controller.clearSelection()
                                } else {
                                    controller.selectionMode = true
                                }
                                controller.isDragging = false
                                controller.isSelecting = false
                            }
                    )
                    .onAppear {
                        controller.mousePointerSize = mousePointerSize
                        controller.pageBounds = CGRect(origin: .zero, size: geo.size)
                        if controller.pointerLocation == .zero {
                            controller.pointerLocation = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                        }
                    }
                    .onChange(of: geo.size) { _, newSize in
                        controller.mousePointerSize = mousePointerSize
                        controller.pageBounds = CGRect(origin: .zero, size: newSize)
                    }
                    .onDisappear {
                        controller.clearSelection()
                        controller.clearLaser()
                        controller.isDragging = false
                    }

                // أثر الليزر المتلاشي تحت السهم: يُعاد رسمه مع الوقت
                // حتى يختفي تدريجياً بعد ثوانٍ من توقف الحركة.
                if !controller.laserSamples.isEmpty {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                        LaserPointerOverlay(
                            samples: controller.laserSamples,
                            color: .red,
                            lineWidth: 5,
                            currentDate: timeline.date,
                            lifetime: controller.laserLifetime)
                    }
                    .allowsHitTesting(false)
                }

                if let rect = controller.selectionRect, rect.width > 0.5 {
                    Rectangle()
                        .fill(windowsBlue.opacity(0.18))
                        .overlay(Rectangle().stroke(windowsBlue,
                                                    lineWidth: 1))
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                }

                if controller.selectionMode {
                    Circle()
                        .stroke(windowsBlue, lineWidth: 1.5)
                        .frame(width: mousePointerSize * 0.9,
                               height: mousePointerSize * 0.9)
                        .offset(
                            x: controller.pointerLocation.x
                                - mousePointerSize * 0.55,
                            y: controller.pointerLocation.y
                                - mousePointerSize * 1.5
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                CursorShapeView(size: mousePointerSize)
                    .offset(
                        x: controller.pointerLocation.x - mousePointerSize * 0.1,
                        y: controller.pointerLocation.y - mousePointerSize * 1.05
                    )
                    .allowsHitTesting(false)

                // ليزر ذكي في رأس السهم نفسه فقط، دون تغيير شكل السهم
                // أو موضعه أو طريقة حركته: توهج أحمر وقلب أبيض صغير،
                // ويقوى قليلاً أثناء السحب كأنه يركز على الكلمة.
                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.20))
                        .frame(width: mousePointerSize * 0.62,
                               height: mousePointerSize * 0.62)
                        .blur(radius: 5)
                    Circle()
                        .fill(Color.red.opacity(0.88))
                        .frame(width: mousePointerSize * 0.24,
                               height: mousePointerSize * 0.24)
                        .shadow(color: .red.opacity(0.95), radius: 7)
                    Circle()
                        .fill(Color.white)
                        .frame(width: mousePointerSize * 0.085,
                               height: mousePointerSize * 0.085)
                }
                .scaleEffect(controller.isDragging ? 1.18 : 1)
                .animation(.easeOut(duration: 0.16), value: controller.isDragging)
                .offset(
                    x: controller.pointerLocation.x - mousePointerSize * 0.35,
                    y: controller.pointerLocation.y - mousePointerSize * 1.34
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Laser pointer overlay

// MARK: - Laser trail sample

struct LaserTrailSample: Identifiable, Equatable {

    let id: UUID
    let location: CGPoint
    let createdAt: Date

    init(
        id: UUID = UUID(),
        location: CGPoint,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.location = location
        self.createdAt = createdAt
    }
}

// MARK: - Fading laser trail

struct LaserPointerOverlay: View {

    let samples: [LaserTrailSample]
    let color: Color
    let lineWidth: CGFloat
    let currentDate: Date
    let lifetime: TimeInterval

    var body: some View {
        Canvas { context, _ in
            guard lifetime > 0 else { return }
            let visibleSamples = samples.filter {
                let age = currentDate.timeIntervalSince($0.createdAt)
                return age >= 0 && age < lifetime
                    && $0.location.x.isFinite && $0.location.y.isFinite
            }

            // نقرة واحدة بلا سحب: نقطة ليزر مضيئة تتلاشى.
            if visibleSamples.count == 1, let only = visibleSamples.first {
                let remaining = max(0, 1 - currentDate.timeIntervalSince(only.createdAt) / lifetime)
                let glow = CGRect(x: only.location.x - lineWidth * 2,
                                  y: only.location.y - lineWidth * 2,
                                  width: lineWidth * 4, height: lineWidth * 4)
                context.fill(Path(ellipseIn: glow),
                             with: .color(color.opacity(0.35 * remaining)))
                let core = CGRect(x: only.location.x - lineWidth * 0.7,
                                  y: only.location.y - lineWidth * 0.7,
                                  width: lineWidth * 1.4, height: lineWidth * 1.4)
                context.fill(Path(ellipseIn: core),
                             with: .color(color.opacity(remaining)))
                return
            }

            guard visibleSamples.count > 1 else {
                return
            }

            for index in 1..<visibleSamples.count {
                let previous = visibleSamples[index - 1]
                let current = visibleSamples[index]

                let previousAge = currentDate.timeIntervalSince(previous.createdAt)
                let currentAge = currentDate.timeIntervalSince(current.createdAt)

                let previousRemainingLife = max(0, 1 - previousAge / lifetime)
                let currentRemainingLife = max(0, 1 - currentAge / lifetime)
                let remainingLife = min(previousRemainingLife, currentRemainingLife)

                guard remainingLife > 0 else { continue }

                var segment = Path()
                segment.move(to: previous.location)
                segment.addLine(to: current.location)

                // خط مضيء: هالة عريضة شفافة + قلب ملوّن + قلب أبيض رفيع،
                // والكل يتلاشى مع عمر النقطة.
                context.stroke(
                    segment,
                    with: .color(color.opacity(0.32 * remainingLife)),
                    style: StrokeStyle(
                        lineWidth: lineWidth * 3,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                context.stroke(
                    segment,
                    with: .color(color.opacity(remainingLife)),
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                context.stroke(
                    segment,
                    with: .color(Color.white.opacity(0.75 * remainingLife)),
                    style: StrokeStyle(
                        lineWidth: max(lineWidth * 0.35, 1),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
