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

    private var selectionStart: CGPoint?

    func move(to location: CGPoint) {
        let clamped: CGPoint
        if pageBounds == .zero {
            clamped = location
        } else {
            let size = mousePointerSize
            let minX = pageBounds.minX + size * 0.06
            let maxX = pageBounds.maxX - size * 0.94
            let minY = pageBounds.minY + size * 0.02
            let maxY = pageBounds.maxY - size * 0.98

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

    func endSelection() { selectionStart = nil }

    func clearSelection() {
        selectionRect = nil
        selectionStart = nil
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
                            .onEnded { value in
                                if controller.isDragging {
                                    if controller.selectionMode && controller.isSelecting {
                                        controller.endSelection()
                                    }
                                } else {
                                    if controller.selectionMode {
                                        controller.clearSelection()
                                        controller.selectionMode = false
                                    } else {
                                        controller.selectionMode = true
                                    }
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

                if let rect = controller.selectionRect, rect.width > 0.5 {
                    Rectangle()
                        .fill(windowsBlue.opacity(0.35))
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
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
            let visibleSamples = samples.filter {
                currentDate.timeIntervalSince($0.createdAt) < lifetime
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

                // No glow, only a fading line trail
                context.stroke(
                    segment,
                    with: .color(color.opacity(remainingLife)),
                    style: StrokeStyle(
                        lineWidth: lineWidth,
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
