// Board support: shape detection and canvas helpers shared by the CivilBoard editor.
// CI retry after macOS runner acquisition failure.
import SwiftUI
import UIKit
import PencilKit
@preconcurrency import Vision

// MARK: - Sendable Wrapper
struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
}

// MARK: - Detected shape

enum DetectedShape {
    case line(from: CGPoint, to: CGPoint)
    case rectangle(CGRect)
    case polygon([CGPoint])            // Closed polygon (e.g. a rotated rectangle or square)
    case circle(center: CGPoint, radius: CGFloat)
    case ellipse(CGRect)
    case freeform([CGPoint])           // Pre-sampled dense points (e.g. a rotated ellipse)
    case triangle([CGPoint])
    case arrow(body: (from: CGPoint, to: CGPoint), head: [CGPoint])
    case unknown
}

// MARK: - Shape detector

/// Relies on template matching: a rectangle, an ellipse and a triangle are fitted to the same points,
/// and the one with the lowest error wins, provided the error is very small. Otherwise the original stroke is kept.
enum ShapeDetector {

    static let holdDuration: TimeInterval = 0.68

    private static let closureThreshold: CGFloat = 30
    private static let fitTolerance: CGFloat = 0.060
    private static let axisSnapDegrees: CGFloat = 8

    // MARK: Entry

    static func detect(from stroke: PKStroke) -> DetectedShape {
        let dense = densePoints(from: stroke)
        guard dense.count >= 3 else { return .unknown }
        let points = resample(dense, count: 128)
        return detectShape(from: points)
    }

    static func detectShape(from points: [CGPoint]) -> DetectedShape {
        guard points.count >= 3 else { return .unknown }
        let bounds = boundingRect(points)
        guard hypot(bounds.width, bounds.height) >= 28 else { return .unknown }

        if isClosed(points, bounds: bounds) {
            return detectClosedShape(points, bounds: bounds)
        }

        if let line = detectLine(points) { return line }
        let simplified = douglasPeucker(points: points, epsilon: 6)
        if let arrow = detectArrow(original: points, simplified: simplified) { return arrow }
        return .unknown
    }

    // MARK: Closed shapes

    private static func detectClosedShape(_ points: [CGPoint], bounds: CGRect) -> DetectedShape {
        let hull = convexHull(points)
        guard hull.count >= 3 else { return .unknown }

        var candidates: [(error: CGFloat, shape: DetectedShape)] = []

        // Rectangle / square (minimum-area bounding rectangle of the convex hull)
        let box = minimumAreaBox(hull)
        if box.width >= 12, box.height >= 12 {
            let corners = boxCorners(box)
            let scale = max(sqrt(box.width * box.height), 1)
            let error = meanBoundaryDistance(points, polygon: corners) / scale
            candidates.append((error, rectangleShape(from: box)))
        }

        // Ellipse / circle (aligned to the axes of the minimum bounding box)
        if box.width >= 12, box.height >= 12 {
            let rx = box.width / 2, ry = box.height / 2
            let cosA = cos(box.angle), sinA = sin(box.angle)
            var total: CGFloat = 0
            for p in points {
                let dx = p.x - box.center.x, dy = p.y - box.center.y
                let lx = (dx * cosA + dy * sinA) / rx
                let ly = (-dx * sinA + dy * cosA) / ry
                total += abs(sqrt(lx * lx + ly * ly) - 1)
            }
            let meanRadial = total / CGFloat(points.count)
            let error = meanRadial * ((rx + ry) / 2) / max(sqrt(box.width * box.height), 1)
            candidates.append((error, ellipseShape(from: box)))
        }

        // Triangle (largest triangle inscribed in the convex hull)
        if let triangle = largestTriangle(in: hull) {
            let area = polygonArea(triangle)
            let boundsArea = max(bounds.width * bounds.height, 1)
            if area >= 0.22 * boundsArea, minimumAngle(triangle) >= 0.26 {
                let error = meanBoundaryDistance(points, polygon: triangle) / max(sqrt(area), 1)
                candidates.append((error, .triangle(triangle)))
            }
        }

        // Regular pentagon / hexagon (engineering staples GoodNotes-style beautification misses):
        // fitted as candidates in the same lowest-error competition, with a small penalty so a
        // true circle/rectangle still wins near ties.
        let aspect = bounds.width / max(bounds.height, 1)
        if aspect >= 0.72, aspect <= 1.39 {
            for sides in [5, 6] {
                if let candidate = regularPolygonCandidate(points, sides: sides) {
                    candidates.append((candidate.error + 0.004, .polygon(candidate.vertices)))
                }
            }
        }

        guard let best = candidates.min(by: { $0.error < $1.error }), best.error <= fitTolerance else {
            return .unknown
        }
        return best.shape
    }

    /// Fits a regular polygon: centroid center, radius from the 95th-percentile point distance
    /// (vertices, ignoring wobble overshoot), phase searched across one sector for lowest error.
    private static func regularPolygonCandidate(_ points: [CGPoint], sides: Int) -> (error: CGFloat, vertices: [CGPoint])? {
        guard points.count >= 12, sides >= 5 else { return nil }
        var cx: CGFloat = 0, cy: CGFloat = 0
        for p in points { cx += p.x; cy += p.y }
        let center = CGPoint(x: cx / CGFloat(points.count), y: cy / CGFloat(points.count))
        let radii = points.map { distance($0, center) }.sorted()
        let radius = radii[min(radii.count - 1, Int(CGFloat(radii.count) * 0.95))]
        guard radius >= 16 else { return nil }
        let sector = CGFloat.pi * 2 / CGFloat(sides)
        var bestError = CGFloat.greatestFiniteMagnitude
        var bestVertices: [CGPoint] = []
        for step in 0..<36 {
            let phase = sector * CGFloat(step) / 36 - .pi / 2
            var vertices: [CGPoint] = []
            for k in 0..<sides {
                let a = phase + sector * CGFloat(k)
                vertices.append(CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius))
            }
            let error = meanBoundaryDistance(points, polygon: vertices) / radius
            if error < bestError { bestError = error; bestVertices = vertices }
        }
        guard !bestVertices.isEmpty else { return nil }
        return (bestError, bestVertices)
    }

    private static func rectangleShape(from box: OrientedBox) -> DetectedShape {
        var w = box.width, h = box.height
        var angle = box.angle
        // زاوية/أبعاد غير منتهية: حلقة التطبيع أدناه لا تنتهي مع inf.
        guard w.isFinite, h.isFinite, angle.isFinite,
              box.center.x.isFinite, box.center.y.isFinite else { return .unknown }

        // Normalize the angle to the range -45° to 45°
        while angle > .pi / 4 { angle -= .pi / 2; swap(&w, &h) }
        while angle < -.pi / 4 { angle += .pi / 2; swap(&w, &h) }

        // Snap precisely to the horizontal / vertical axes
        if abs(angle) * 180 / .pi <= axisSnapDegrees { angle = 0 }

        // True square if the difference is small
        if abs(w - h) / max(w, h) <= 0.10 {
            let side = (w + h) / 2
            w = side; h = side
        }

        if angle == 0 {
            return .rectangle(CGRect(x: box.center.x - w / 2, y: box.center.y - h / 2, width: w, height: h))
        }
        let snapped = OrientedBox(center: box.center, width: w, height: h, angle: angle)
        return .polygon(boxCorners(snapped))
    }

    private static func ellipseShape(from box: OrientedBox) -> DetectedShape {
        guard box.width.isFinite, box.height.isFinite, box.angle.isFinite,
              box.center.x.isFinite, box.center.y.isFinite,
              box.width > 0, box.height > 0 else { return .unknown }
        let longSide = max(box.width, box.height)
        let shortSide = min(box.width, box.height)
        if shortSide / longSide >= 0.88 {
            return .circle(center: box.center, radius: (box.width + box.height) / 4)
        }
        var w = box.width, h = box.height
        var angle = box.angle
        while angle > .pi / 4 { angle -= .pi / 2; swap(&w, &h) }
        while angle < -.pi / 4 { angle += .pi / 2; swap(&w, &h) }
        if abs(angle) * 180 / .pi <= axisSnapDegrees {
            return .ellipse(CGRect(x: box.center.x - w / 2, y: box.center.y - h / 2, width: w, height: h))
        }
        let cosA = cos(angle), sinA = sin(angle)
        let count = 128
        let pts = (0...count).map { index -> CGPoint in
            let t = CGFloat(index) / CGFloat(count) * .pi * 2
            let x = cos(t) * w / 2, y = sin(t) * h / 2
            return CGPoint(x: box.center.x + x * cosA - y * sinA, y: box.center.y + x * sinA + y * cosA)
        }
        return .freeform(pts)
    }

    // MARK: Open shapes

    private static func detectLine(_ points: [CGPoint]) -> DetectedShape? {
        guard let first = points.first, let last = points.last else { return nil }
        let direct = distance(first, last)
        guard direct >= 28 else { return nil }
        let maxDeviation = points.map { perpendicularDistance(point: $0, lineStart: first, lineEnd: last) }.max() ?? .greatestFiniteMagnitude
        let travelled = pathLength(points)
        guard travelled > 0 else { return nil }
        let tolerance = min(max(direct * 0.05, 7), 16)
        guard maxDeviation <= tolerance, direct / travelled >= 0.86 else { return nil }

        var start = first, end = last
        let angle = atan2(end.y - start.y, end.x - start.x) * 180 / .pi
        let snap: CGFloat = 4
        let absAngle = abs(angle)
        if absAngle <= snap || absAngle >= 180 - snap {            // horizontal
            let y = (start.y + end.y) / 2
            start.y = y; end.y = y
        } else if abs(absAngle - 90) <= snap {                      // vertical
            let x = (start.x + end.x) / 2
            start.x = x; end.x = x
        } else if abs(absAngle - 45) <= snap || abs(absAngle - 135) <= snap {  // diagonal 45°
            let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            let half = direct / 2
            let snapped = (angle / 45).rounded() * 45 * .pi / 180
            let ux = cos(snapped), uy = sin(snapped)
            start = CGPoint(x: mid.x - ux * half, y: mid.y - uy * half)
            end = CGPoint(x: mid.x + ux * half, y: mid.y + uy * half)
        }
        return .line(from: start, to: end)
    }

    private static func detectArrow(original: [CGPoint], simplified: [CGPoint]) -> DetectedShape? {
        guard simplified.count >= 4, let start = original.first, let tip = original.last else { return nil }
        let fullLength = distance(start, tip)
        guard fullLength >= 42 else { return nil }
        let searchStart = max(simplified.count - 5, 1)
        let candidates = Array(simplified[searchStart...])
        guard candidates.count >= 3 else { return nil }
        var left: CGPoint?
        var right: CGPoint?
        for point in candidates {
            let distanceToTip = distance(point, tip)
            guard distanceToTip >= 8, distanceToTip <= fullLength * 0.42 else { continue }
            let side = cross(start, tip, point)
            if side > 0 {
                if left.map({ distance(point, tip) > distance($0, tip) }) ?? true { left = point }
            } else if side < 0 {
                if right.map({ distance(point, tip) > distance($0, tip) }) ?? true { right = point }
            }
        }
        guard let left, let right else { return nil }
        // Beautify: perfectly symmetric wings sized from what Omar actually drew,
        // instead of keeping the two raw, usually uneven, wing endpoints.
        let observed = (distance(left, tip) + distance(right, tip)) / 2
        let wing = min(max(observed, 14), min(48, fullLength * 0.35))
        let direction = atan2(tip.y - start.y, tip.x - start.x)
        let spread: CGFloat = 28 * .pi / 180
        let wingA = CGPoint(x: tip.x - cos(direction - spread) * wing, y: tip.y - sin(direction - spread) * wing)
        let wingB = CGPoint(x: tip.x - cos(direction + spread) * wing, y: tip.y - sin(direction + spread) * wing)
        return .arrow(body: (from: start, to: tip), head: [wingA, tip, wingB])
    }

    // MARK: Stroke building

    static func stroke(for shape: DetectedShape, ink: PKInk, originalStroke: PKStroke) -> PKStroke? {
        let width = estimatedWidth(from: originalStroke)

        switch shape {
        case .line(let from, let to):
            return buildStroke(points: interpolatedLine(from: from, to: to), ink: ink, width: width)
        case .rectangle(let rect):
            let corners = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.minY)
            ]
            return buildStroke(points: interpolatedPolygon(corners), ink: ink, width: width)
        case .polygon(let vertices):
            guard vertices.count >= 3 else { return nil }
            return buildStroke(points: interpolatedPolygon(vertices + [vertices[0]]), ink: ink, width: width)
        case .circle(let center, let radius):
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            return buildStroke(points: ellipsePoints(rect: rect), ink: ink, width: width)
        case .ellipse(let rect):
            return buildStroke(points: ellipsePoints(rect: rect), ink: ink, width: width)
        case .freeform(let points):
            return buildStroke(points: points, ink: ink, width: width)
        case .triangle(let vertices):
            guard vertices.count == 3 else { return nil }
            return buildStroke(points: interpolatedPolygon(vertices + [vertices[0]]), ink: ink, width: width)
        case .arrow(let body, let head):
            guard head.count == 3 else { return nil }
            var result = interpolatedLine(from: body.from, to: body.to)
            result += interpolatedLine(from: head[1], to: head[0])
            result += interpolatedLine(from: head[1], to: head[2])
            return buildStroke(points: result, ink: ink, width: width)
        case .unknown:
            return nil
        }
    }

    // MARK: Sampling

    private static func densePoints(from stroke: PKStroke) -> [CGPoint] {
        stroke.path.interpolatedPoints(by: .distance(2)).map { $0.location.applying(stroke.transform) }
    }

    /// Resamples the stroke at equal distances along its length.
    private static func resample(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard points.count >= 2, count >= 2 else { return points }
        let total = pathLength(points)
        guard total > 0, total.isFinite else { return points }
        let step = total / CGFloat(count - 1)
        var result: [CGPoint] = [points[0]]
        var carried: CGFloat = 0
        var previous = points[0]
        for index in 1..<points.count {
            var current = points[index]
            var segment = distance(previous, current)
            // سقف صلب: تقريب فاصلة عائمة عند إحداثيات ضخمة لا يعلّق الحلقة.
            while carried + segment >= step, segment > 0, result.count <= count * 4 {
                let t = (step - carried) / segment
                let point = CGPoint(x: previous.x + (current.x - previous.x) * t, y: previous.y + (current.y - previous.y) * t)
                result.append(point)
                previous = point
                segment = distance(previous, current)
                carried = 0
            }
            carried += segment
            previous = current
            current = points[index]
        }
        if let last = points.last, let resultLast = result.last, distance(last, resultLast) > 0.5 { result.append(last) }
        return result
    }

    // MARK: Geometry models

    private struct OrientedBox {
        var center: CGPoint
        var width: CGFloat
        var height: CGFloat
        var angle: CGFloat
    }

    private static func boxCorners(_ box: OrientedBox) -> [CGPoint] {
        let cosA = cos(box.angle), sinA = sin(box.angle)
        let hw = box.width / 2, hh = box.height / 2
        let local = [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: hw, y: hh), CGPoint(x: -hw, y: hh)]
        return local.map { CGPoint(x: box.center.x + $0.x * cosA - $0.y * sinA, y: box.center.y + $0.x * sinA + $0.y * cosA) }
    }

    private static func minimumAreaBox(_ hull: [CGPoint]) -> OrientedBox {
        guard hull.count >= 2 else {
            return OrientedBox(center: hull.first ?? .zero, width: 0, height: 0, angle: 0)
        }
        var best = OrientedBox(center: .zero, width: .greatestFiniteMagnitude, height: .greatestFiniteMagnitude, angle: 0)
        var bestArea = CGFloat.greatestFiniteMagnitude
        for index in hull.indices {
            let a = hull[index], b = hull[(index + 1) % hull.count]
            let angle = atan2(b.y - a.y, b.x - a.x)
            let cosA = cos(angle), sinA = sin(angle)
            var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
            for p in hull {
                let x = p.x * cosA + p.y * sinA
                let y = -p.x * sinA + p.y * cosA
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
            let w = maxX - minX, h = maxY - minY
            let area = w * h
            if area < bestArea {
                bestArea = area
                let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
                best = OrientedBox(
                    center: CGPoint(x: cx * cosA - cy * sinA, y: cx * sinA + cy * cosA),
                    width: w, height: h, angle: angle
                )
            }
        }
        return best
    }

    private static func convexHull(_ input: [CGPoint]) -> [CGPoint] {
        let sorted = input.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard sorted.count >= 3 else { return sorted }
        func turn(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [CGPoint] = []
        for p in sorted {
            while lower.count >= 2, turn(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        var upper: [CGPoint] = []
        for p in sorted.reversed() {
            while upper.count >= 2, turn(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        if !lower.isEmpty { lower.removeLast() }
        if !upper.isEmpty { upper.removeLast() }
        return lower + upper
    }

    private static func largestTriangle(in hull: [CGPoint]) -> [CGPoint]? {
        guard hull.count >= 3 else { return nil }
        var pts = hull
        if pts.count > 48 {
            let stride = Double(pts.count) / 48.0
            pts = (0..<48).map { hull[Int(Double($0) * stride)] }
        }
        var best: [CGPoint]?
        var bestArea: CGFloat = 0
        let n = pts.count
        for i in 0..<(n - 2) {
            for j in (i + 1)..<(n - 1) {
                for k in (j + 1)..<n {
                    let area = abs(cross(pts[i], pts[j], pts[k])) / 2
                    if area > bestArea {
                        bestArea = area
                        best = [pts[i], pts[j], pts[k]]
                    }
                }
            }
        }
        return best
    }

    private static func minimumAngle(_ t: [CGPoint]) -> CGFloat {
        guard t.count == 3 else { return 0 }
        return (0..<3).map { angleAt(t[($0 + 2) % 3], t[$0], t[($0 + 1) % 3]) }.min() ?? 0
    }

    private static func meanBoundaryDistance(_ points: [CGPoint], polygon: [CGPoint]) -> CGFloat {
        guard !points.isEmpty, polygon.count >= 2 else { return .greatestFiniteMagnitude }
        var total: CGFloat = 0
        for p in points {
            var best = CGFloat.greatestFiniteMagnitude
            for i in polygon.indices {
                let d = distanceToSegment(p, polygon[i], polygon[(i + 1) % polygon.count])
                if d < best { best = d }
            }
            total += best
        }
        return total / CGFloat(points.count)
    }

    private static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(p, a) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    // MARK: Builders

    private static func buildStroke(points: [CGPoint], ink: PKInk, width: CGFloat) -> PKStroke? {
        let finitePoints = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard finitePoints.count >= 2 else { return nil }
        let points = finitePoints
        let safeWidth = width.isFinite ? min(max(width, 1), 64) : 3
        let controlPoints = points.enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: TimeInterval(index) * 0.008, size: CGSize(width: safeWidth, height: safeWidth), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
        return PKStroke(ink: ink, path: path)
    }

    private static func interpolatedLine(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let length = distance(start, end)
        guard length.isFinite else { return [start, end] }
        // خط عملاق/تالف لا يولّد ملايين النقاط ولا Int(inf).
        let segmentCount = min(max(Int(min(length / 3, 4096)), 2), 4096)
        return (0...segmentCount).map { index in
            let progress = CGFloat(index) / CGFloat(segmentCount)
            return CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress)
        }
    }

    private static func interpolatedPolygon(_ vertices: [CGPoint]) -> [CGPoint] {
        guard vertices.count >= 2 else { return vertices }
        var result: [CGPoint] = []
        for index in 1..<vertices.count {
            let segment = interpolatedLine(from: vertices[index - 1], to: vertices[index])
            if result.isEmpty { result += segment } else { result += segment.dropFirst() }
        }
        return result
    }

    private static func ellipsePoints(rect: CGRect) -> [CGPoint] {
        let segmentCount = 128
        return (0...segmentCount).map { index in
            let angle = CGFloat(index) / CGFloat(segmentCount) * .pi * 2
            return CGPoint(x: rect.midX + cos(angle) * rect.width / 2, y: rect.midY + sin(angle) * rect.height / 2)
        }
    }

    private static func estimatedWidth(from stroke: PKStroke) -> CGFloat {
        let path = stroke.path
        guard path.count > 0 else { return 3 }
        var total: CGFloat = 0
        for index in 0..<path.count {
            total += max(path[index].size.width, path[index].size.height)
        }
        return max(total / CGFloat(path.count), 1)
    }

    // MARK: Small helpers

    private static func isClosed(_ points: [CGPoint], bounds: CGRect) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        let smallSide = min(bounds.width, bounds.height)
        let largeSide = max(bounds.width, bounds.height)
        guard smallSide >= largeSide * 0.12 else { return false }
        let threshold = max(closureThreshold, smallSide * 0.25)
        return distance(first, last) <= threshold
    }

    private static func boundingRect(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func pathLength(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for index in 1..<points.count { total += distance(points[index - 1], points[index]) }
        return total
    }

    private static func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(second.x - first.x, second.y - first.y)
    }

    private static func perpendicularDistance(point: CGPoint, lineStart: CGPoint, lineEnd: CGPoint) -> CGFloat {
        let lineLength = distance(lineStart, lineEnd)
        guard lineLength > 0 else { return distance(point, lineStart) }
        let numerator = abs((lineEnd.y - lineStart.y) * point.x - (lineEnd.x - lineStart.x) * point.y + lineEnd.x * lineStart.y - lineEnd.y * lineStart.x)
        return numerator / lineLength
    }

    private static func cross(_ first: CGPoint, _ second: CGPoint, _ third: CGPoint) -> CGFloat {
        (second.x - first.x) * (third.y - first.y) - (second.y - first.y) * (third.x - first.x)
    }

    private static func polygonArea(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 3 else { return 0 }
        var sum: CGFloat = 0
        for index in points.indices {
            let next = points[(index + 1) % points.count]
            sum += points[index].x * next.y
            sum -= next.x * points[index].y
        }
        return abs(sum) / 2
    }

    private static func angleAt(_ first: CGPoint, _ middle: CGPoint, _ last: CGPoint) -> CGFloat {
        let vectorA = CGVector(dx: first.x - middle.x, dy: first.y - middle.y)
        let vectorB = CGVector(dx: last.x - middle.x, dy: last.y - middle.y)
        let lengthA = hypot(vectorA.dx, vectorA.dy)
        let lengthB = hypot(vectorB.dx, vectorB.dy)
        guard lengthA > 0, lengthB > 0 else { return 0 }
        let value = min(max((vectorA.dx * vectorB.dx + vectorA.dy * vectorB.dy) / (lengthA * lengthB), -1), 1)
        return acos(value)
    }

    private static func douglasPeucker(points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var maximumDistance: CGFloat = 0
        var maximumIndex = 0
        for index in 1..<(points.count - 1) {
            let currentDistance = perpendicularDistance(point: points[index], lineStart: first, lineEnd: last)
            if currentDistance > maximumDistance {
                maximumDistance = currentDistance
                maximumIndex = index
            }
        }
        guard maximumDistance > epsilon else { return [first, last] }
        let firstPart = douglasPeucker(points: Array(points[0...maximumIndex]), epsilon: epsilon)
        let secondPart = douglasPeucker(points: Array(points[maximumIndex...]), epsilon: epsilon)
        return Array(firstPart.dropLast()) + secondPart
    }
}

// MARK: - Handwriting recognition result

struct HandwritingRecognitionResult {
    let text: String
    let confidence: Float
    let rect: CGRect
}

// MARK: - Handwriting recognizer
//
// لا أخطاء معروضة هنا أبداً: الفشل يعيد nil بصمت ويبقى الحبر كما هو،
// دون تنبيه أو رسالة. وأي مرشح نصي يجده Vision يُقبل مهما هبطت ثقته.

/// يضمن استئناف الـ continuation مرة واحدة فقط.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

final class HandwritingRecognizer {

    /// تعرّف على كلمة/حرف مكتوب باليد (عربي أو إنجليزي)، ولو حرفاً
    /// واحداً صغيراً: تُرسم الضربات من جديد سوداء على أبيض مكبَّرة
    /// (4x على الأقل، وارتفاع الحروف ~288px مهما صغرت الكتابة على
    /// الصفحة) مع هوامش بيضاء سخية وسمك خط مضاعف، لأن Vision يتوقع
    /// صورة سطر نص حقيقي لا قصاصة صغيرة. تُجرَّب عدة نسخ
    /// (سماكة/هامش/تصحيح لغوي) وعدة مجموعات لغات (ar+en معاً ثم كل
    /// لغة وحدها)، ويُختار أعلى مرشح ثقة من topCandidates(10) دون أي
    /// عتبة قبول. لا مرشح إطلاقاً = nil بصمت ويبقى الحبر كما هو.
    func recogniseStrokes(_ strokes: [PKStroke], language: String) async -> HandwritingRecognitionResult? {
        guard !strokes.isEmpty else { return nil }
        let bounds = strokes.map(\.renderBounds).reduce(CGRect.null) { $0.union($1) }.standardized
        // حدود غير منتهية = لا صورة ولا تحويل، والحبر يبقى بصمت.
        guard !bounds.isNull, !bounds.isEmpty,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite else { return nil }

        let preferArabic = !language.lowercased().hasPrefix("en")
        let arabicSupported = Self.supportsArabic()
        var languageSets: [[String]] = []
        if preferArabic {
            if arabicSupported { languageSets = [["ar-SA", "en-US"], ["ar-SA"], ["en-US"]] }
            else { languageSets = [["en-US"]] }
        } else {
            if arabicSupported { languageSets = [["en-US", "ar-SA"], ["en-US"], ["ar-SA"]] }
            else { languageSets = [["en-US"]] }
        }
        // (مضاعف سمك الخط، سقف السمك نسبة لارتفاع الحروف، الهامش نسبة
        // لارتفاع الحروف، تصحيح لغوي، ارتفاع الحروف المستهدف بالبكسل)
        // سقف السمك مهم للكتابة الصغيرة: بدونه يبتلع الخط المضاعف
        // تجويف حرف مثل o/ه فيصير كتلة سوداء لا يقرأها Vision.
        let variants: [(CGFloat, CGFloat, CGFloat, Bool, CGFloat)] = [
            (2.0, 0.13, 0.50, false, 288),
            (2.0, 0.08, 0.65, false, 288),
            (2.6, 0.18, 0.40, true, 224),
            (1.4, 0.06, 0.85, false, 352),
            (2.0, 0.11, 0.50, true, 288)
        ]
        // تسلسل محاولات: الأرجح نجاحاً أولاً، وخروج مبكر عند ثقة جيدة
        // حتى يبقى التحويل فورياً كلمةً كلمة. الثقة الهابطة لا ترفض
        // المرشح أبداً؛ تُكمل المحاولات بحثاً عن أفضل منه فقط.
        let plan: [(Int, Int)] = [(0, 0), (1, 0), (0, 1), (2, 0), (4, 0), (1, 1),
                                  (3, 0), (0, 2), (2, 1), (1, 2), (3, 1), (4, 1)]
        var best: HandwritingRecognitionResult?
        var bestScore: Float = -1
        for step in plan {
            guard step.0 < variants.count, step.1 < languageSets.count else { continue }
            let variant = variants[step.0]
            guard let image = Self.render(strokes: strokes, bounds: bounds,
                                          thicken: variant.0, widthCap: variant.1,
                                          padFraction: variant.2,
                                          targetHeight: variant.4) else { continue }
            let found = await Self.recognise(image: image, languages: languageSets[step.1],
                                             correction: variant.3, preferArabic: preferArabic)
            guard let found else { continue }
            let text = Self.lookalikeLetters(found.text)
            let score = found.confidence + Self.scriptBonus(text, preferArabic: preferArabic)
            if score > bestScore {
                bestScore = score
                best = HandwritingRecognitionResult(text: text, confidence: found.confidence, rect: bounds)
            }
            if bestScore >= 0.50 { break }
        }
        if let best { return best }
        // آخر ملاذ صامت: حلقة مغلقة واحدة لم يقرأها Vision إطلاقاً
        // (دائرة صغيرة مثلاً) تتحول لأقرب حرف شكلاً بدل بقائها وتنبيه
        // عمر؛ وضع التحويل مفعَّل فالمقصود نص لا شكل هندسي.
        if let loop = Self.closedLoopLetter(strokes, bounds: bounds, preferArabic: preferArabic) {
            return HandwritingRecognitionResult(text: loop, confidence: 0, rect: bounds)
        }
        return nil
    }

    /// حرف الحلقة المغلقة الواحدة (o إنجليزياً، ه عربياً) إن كانت
    /// الضربة الوحيدة مغلقة وقريبة من الاستدارة؛ غير ذلك nil.
    private static func closedLoopLetter(_ strokes: [PKStroke], bounds: CGRect,
                                         preferArabic: Bool) -> String? {
        guard strokes.count == 1, let stroke = strokes.first else { return nil }
        let path = stroke.path
        guard path.count >= 8 else { return nil }
        let side = max(bounds.width, bounds.height)
        guard side >= 4 else { return nil }
        let aspect = bounds.width / max(bounds.height, 1)
        guard (0.45...2.2).contains(aspect) else { return nil }
        let first = path[0].location.applying(stroke.transform)
        let last = path[path.count - 1].location.applying(stroke.transform)
        guard hypot(last.x - first.x, last.y - first.y) <= side * 0.35 else { return nil }
        // النقاط تحيط بالمركز من جهات متقابلة، لا قوس مفتوح من جهة.
        var minDX = CGFloat.greatestFiniteMagnitude, maxDX = -CGFloat.greatestFiniteMagnitude
        var minDY = CGFloat.greatestFiniteMagnitude, maxDY = -CGFloat.greatestFiniteMagnitude
        for i in 0..<path.count {
            let loc = path[i].location.applying(stroke.transform)
            minDX = min(minDX, loc.x - bounds.midX); maxDX = max(maxDX, loc.x - bounds.midX)
            minDY = min(minDY, loc.y - bounds.midY); maxDY = max(maxDY, loc.y - bounds.midY)
        }
        guard minDX < -side * 0.2, maxDX > side * 0.2,
              minDY < -side * 0.2, maxDY > side * 0.2 else { return nil }
        return preferArabic ? "ه" : "o"
    }

    private static func supportsArabic() -> Bool {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        return supported.contains { $0.lowercased().hasPrefix("ar") }
    }

    /// مكافأة صغيرة للنص بلغة عمر المفضلة حتى لا يفوز مرشح بلغة خاطئة بثقة متقاربة.
    private static func scriptBonus(_ text: String, preferArabic: Bool) -> Float {
        let hasArabic = text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        let hasLatin = text.unicodeScalars.contains { (0x0041...0x007A).contains($0.value) }
        if preferArabic { return hasArabic ? 0.08 : (hasLatin ? 0 : -0.05) }
        return hasLatin ? 0.08 : (hasArabic ? 0 : -0.05)
    }

    /// عند كتابة حرف واحد يُفضَّل الحرف الأقرب شكلاً (مثلاً o بدل 0).
    private static func lookalikeLetters(_ text: String) -> String {
        guard text.count == 1 else { return text }
        let map: [String: String] = ["0": "o", "1": "l", "|": "l", "5": "s", "$": "s", "¢": "c"]
        return map[text] ?? text
    }

    /// رسم الضربات سوداء على أبيض بحجم سطر نص: مقياس 4x على الأقل
    /// وارتفاع حروف مستهدف مهما صغرت الكتابة على الصفحة (حرف بارتفاع
    /// 10pt يصير ~288px)، مع هامش أبيض سخي حولها (نقاط العربية
    /// فوق/تحت الحروف تحتاج هواءً حول الكلمة) وسمك خط مضاعف مسقوف
    /// نسبة لارتفاع الحروف حتى لا يبتلع تجاويف الحروف الصغيرة.
    private static func render(strokes: [PKStroke], bounds: CGRect,
                               thicken: CGFloat, widthCap: CGFloat,
                               padFraction: CGFloat, targetHeight: CGFloat) -> CGImage? {
        guard bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else { return nil }
        var scale = targetHeight / max(bounds.height, 1)
        scale = min(max(scale, 4), 32)
        if bounds.width * scale > 3000 { scale = 3000 / max(bounds.width, 1) }
        // ضربة طويلة عمودياً (خط/شكل تسلل للتحويل) لا تصنع صورة
        // بارتفاع آلاف البكسلات تستهلك الذاكرة أو تفشل صامتة.
        if bounds.height * scale > 1400 { scale = 1400 / max(bounds.height, 1) }
        guard scale.isFinite, scale > 0 else { return nil }
        let glyphHeight = bounds.height * scale
        let pad = max(glyphHeight * padFraction, 48)
        let width = bounds.width * scale + pad * 2
        let height = glyphHeight + pad * 2
        guard width.isFinite, height.isFinite,
              width >= 32, height >= 32, width <= 4200, height <= 3200 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height),
                                            format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setFillColor(UIColor.black.cgColor)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            let maxWidth = max(glyphHeight * widthCap, 6)
            let minWidth = max(glyphHeight * 0.03, 6)
            for stroke in strokes {
                let path = stroke.path
                guard path.count > 0 else { continue }
                var previous: CGPoint?
                for i in 0..<path.count {
                    let point = path[i]
                    let loc = point.location.applying(stroke.transform)
                    let mapped = CGPoint(x: (loc.x - bounds.minX) * scale + pad,
                                         y: (loc.y - bounds.minY) * scale + pad)
                    let lineWidth = min(max(point.size.width * scale * thicken, minWidth), maxWidth)
                    if let previous {
                        cg.setLineWidth(lineWidth)
                        cg.move(to: previous)
                        cg.addLine(to: mapped)
                        cg.strokePath()
                    } else {
                        let r = lineWidth / 2
                        cg.fillEllipse(in: CGRect(x: mapped.x - r, y: mapped.y - r,
                                                  width: lineWidth, height: lineWidth))
                    }
                    previous = mapped
                }
            }
        }
        return image.cgImage
    }

    private static func recognise(image: CGImage, languages: [String], correction: Bool,
                                  preferArabic: Bool) async -> (text: String, confidence: Float)? {
        await withCheckedContinuation { (continuation: CheckedContinuation<(text: String, confidence: Float)?, Never>) in
            let once = ResumeOnce()
            let finish: ((text: String, confidence: Float)?) -> Void = { value in
                if once.claim() { continuation.resume(returning: value) }
            }
            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                var picked: [(x: CGFloat, text: String, confidence: Float)] = []
                for observation in observations {
                    var bestText: String?
                    var bestScore: Float = -1
                    var bestConfidence: Float = 0
                    for candidate in observation.topCandidates(10) {
                        let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }
                        var score = candidate.confidence
                        score += scriptBonus(text, preferArabic: preferArabic)
                        let hasLetterOrDigit = text.unicodeScalars.contains {
                            CharacterSet.alphanumerics.contains($0)
                        }
                        if !hasLetterOrDigit { score -= 0.30 }
                        score += Float(min(text.count, 8)) * 0.005
                        if score > bestScore {
                            bestScore = score
                            bestText = text
                            bestConfidence = candidate.confidence
                        }
                    }
                    if let bestText {
                        picked.append((observation.boundingBox.minX, bestText, bestConfidence))
                    }
                }
                guard !picked.isEmpty else { finish(nil); return }
                // ترتيب القراءة: العربية من اليمين، والإنجليزية من اليسار.
                picked.sort { preferArabic ? $0.x > $1.x : $0.x < $1.x }
                let joined = picked.map { $0.text }.joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !joined.isEmpty else { finish(nil); return }
                let confidence = picked.map { $0.confidence }.reduce(0, +) / Float(picked.count)
                finish((joined, confidence))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = correction
            request.recognitionLanguages = languages
            // أدنى حد ممكن: الحرف الصغير وسط هوامش سخية لا يُستبعد
            // لصغر نسبته من ارتفاع الصورة.
            request.minimumTextHeight = 0.01
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            let safeHandler = UncheckedSendable(value: handler)
            let safeRequest = UncheckedSendable(value: request)
            DispatchQueue.global(qos: .userInitiated).async {
                do { try safeHandler.value.perform([safeRequest.value]) }
                catch { finish(nil) }
            }
        }
    }
}

// MARK: - Editable board image

struct InteractiveBoardImageView: View {

    let image: BoardImage
    let selected: Bool
    let editable: Bool

    let onSelect: () -> Void
    let onCommit: (CGRect, Bool) -> Void
    let onRotationChange: (Double, Bool) -> Void

    @State private var dragStartRect: CGRect?
    @State private var resizeStartRect: CGRect?
    @State private var rotateStartRotation: Double?

    private let minimumSide: CGFloat = 30
    private let handleSize: CGFloat = 22

    var body: some View {
        imageBody
            .frame(width: max(image.w, 1), height: max(image.h, 1))
            .rotationEffect(.radians(image.rotation))
            .overlay {
                if editable && selected {
                    selectionOverlay
                }
            }
            .contentShape(Rectangle())
            .position(x: image.x + image.w / 2, y: image.y + image.h / 2)
            .onTapGesture {
                guard editable else { return }
                onSelect()
            }
            .gesture(moveGesture)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("صورة داخل الصفحة")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var imageBody: some View {
        if let uiImage = image.croppedImage {
            Image(uiImage: uiImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .clipped()
        } else {
            ZStack {
                Color(uiColor: .secondarySystemBackground)
                Image(systemName: "photo.badge.exclamationmark").font(.system(size: 28)).foregroundStyle(.secondary)
            }
        }
    }

    private var selectionOverlay: some View {
        ZStack {
            Rectangle().stroke(PagesTheme.selection, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            rotateHandle.position(x: handleSize / 2, y: handleSize / 2)
            resizeHandle.position(x: max(image.w - handleSize / 2, handleSize / 2), y: max(image.h - handleSize / 2, handleSize / 2))
        }
    }

    private var rotateHandle: some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .semibold)).foregroundStyle(PagesTheme.selection)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .highPriorityGesture(rotateGesture)
        .accessibilityLabel("تدوير الصورة")
    }

    private var resizeHandle: some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9)).foregroundStyle(PagesTheme.selection)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .highPriorityGesture(resizeGesture)
        .accessibilityLabel("تغيير حجم الصورة")
    }

    // All gestures are measured in the fixed page space (unrotated and unmirrored),
    // so the image follows the finger exactly even when rotated.
    private var pageSpace: CoordinateSpace { .named(BoardPageSpace.name) }

    private var center: CGPoint { CGPoint(x: image.x + image.w / 2, y: image.y + image.h / 2) }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: pageSpace)
            .onChanged { value in
                guard editable else { return }
                if dragStartRect == nil { dragStartRect = image.rect; if !selected { onSelect() } }
                let start = dragStartRect ?? image.rect
                onCommit(start.offsetBy(dx: value.translation.width, dy: value.translation.height), false)
            }
            .onEnded { value in
                guard editable else { dragStartRect = nil; return }
                let start = dragStartRect ?? image.rect
                dragStartRect = nil
                onCommit(start.offsetBy(dx: value.translation.width, dy: value.translation.height), true)
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: pageSpace)
            .onChanged { value in
                guard editable, selected else { return }
                if resizeStartRect == nil { resizeStartRect = image.rect }
                let start = resizeStartRect ?? image.rect
                onCommit(resizedRect(from: start, pageTranslation: value.translation), false)
            }
            .onEnded { value in
                guard editable, selected else { resizeStartRect = nil; return }
                let start = resizeStartRect ?? image.rect
                resizeStartRect = nil
                onCommit(resizedRect(from: start, pageTranslation: value.translation), true)
            }
    }

    /// Converts finger movement in page space into the rotated image's axes, then pins the opposite corner in place.
    private func resizedRect(from startRect: CGRect, pageTranslation t: CGSize) -> CGRect {
        let theta = CGFloat(image.rotation)
        let c = cos(theta), sn = sin(theta)
        let local = CGSize(width: t.width * c + t.height * sn, height: -t.width * sn + t.height * c)

        let ratio = startRect.width / max(startRect.height, 1)
        let proposedWidth = max(startRect.width + local.width, minimumSide)
        let heightFromWidth = proposedWidth / max(ratio, 0.01)
        let proposedHeight = max(startRect.height + local.height, minimumSide)
        let widthFromHeight = proposedHeight * ratio
        let useWidth = abs(local.width) >= abs(local.height)
        let w = max(useWidth ? proposedWidth : widthFromHeight, minimumSide)
        let h = max(useWidth ? heightFromWidth : proposedHeight, minimumSide)

        // Position of the top-left corner (opposite the resize handle) in page space before and after
        func topLeft(_ r: CGRect) -> CGPoint {
            let mid = CGPoint(x: r.midX, y: r.midY)
            let dx = -r.width / 2, dy = -r.height / 2
            return CGPoint(x: mid.x + dx * c - dy * sn, y: mid.y + dx * sn + dy * c)
        }
        let before = topLeft(startRect)
        var result = CGRect(x: startRect.minX, y: startRect.minY, width: w, height: h)
        let after = topLeft(result)
        result.origin.x += before.x - after.x
        result.origin.y += before.y - after.y
        return result
    }

    private var rotateGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: pageSpace)
            .onChanged { value in
                guard editable, selected else { return }
                if rotateStartRotation == nil { rotateStartRotation = image.rotation }
                onRotationChange(rotation(for: value), false)
            }
            .onEnded { value in
                guard editable, selected else { rotateStartRotation = nil; return }
                let result = rotation(for: value)
                rotateStartRotation = nil
                onRotationChange(result, true)
            }
    }

    /// Rotation follows the finger around the image center (clockwise = positive).
    private func rotation(for value: DragGesture.Value) -> Double {
        let start = rotateStartRotation ?? image.rotation
        let o = center
        let a0 = atan2(Double(value.startLocation.y - o.y), Double(value.startLocation.x - o.x))
        let a1 = atan2(Double(value.location.y - o.y), Double(value.location.x - o.x))
        var delta = a1 - a0
        guard delta.isFinite, start.isFinite else { return start.isFinite ? start : 0 }
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return start + delta
    }
}

// MARK: - Image crop view

struct ImageCropView: View {
    let image: UIImage
    let initialCropRect: CGRect?
    let onCancel: () -> Void
    let onConfirm: (CGRect?) -> Void

    @State private var left: CGFloat
    @State private var right: CGFloat
    @State private var top: CGFloat
    @State private var bottom: CGFloat

    init(image: UIImage, initialCropRect: CGRect?, onCancel: @escaping () -> Void, onConfirm: @escaping (CGRect?) -> Void) {
        self.image = image
        self.initialCropRect = initialCropRect
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        // قصّ محفوظ NaN/خارج ٠...١ كان يطعم السلايدرات قيماً ومجالات
        // غير صالحة تنهار في UIKit.
        let initial = BoardImage.sanitizedCrop(
            initialCropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
        _left = State(initialValue: initial.minX)
        _right = State(initialValue: initial.maxX)
        _top = State(initialValue: initial.minY)
        _bottom = State(initialValue: initial.maxY)
    }

    private var cropRect: CGRect {
        BoardImage.sanitizedCrop(CGRect(
            x: left, y: top,
            width: max(right - left, 0.05), height: max(bottom - top, 0.05)))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                preview.frame(maxWidth: .infinity).frame(height: 260).padding(.horizontal, 16).padding(.top, 12)
                sliders
                    .padding(16)
                    .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 16)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PagesTheme.groupedBackground)
            .navigationTitle("قص الصورة").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 12) {
                    Button("إلغاء") { onCancel() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    Button("إعادة الضبط") { left = 0; top = 0; right = 1; bottom = 1 }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    Button("تطبيق") {
                        let isFull = left <= 0.001 && top <= 0.001 && right >= 0.999 && bottom >= 0.999
                        onConfirm(isFull ? nil : cropRect)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PagesTheme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(PagesTheme.groupedBackground)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var preview: some View {
        GeometryReader { geo in
            let fitted = fittedRect(for: image.size, in: geo.size)
            let inner = CGRect(
                x: fitted.minX + fitted.width * cropRect.minX,
                y: fitted.minY + fitted.height * cropRect.minY,
                width: fitted.width * cropRect.width,
                height: fitted.height * cropRect.height
            )
            ZStack {
                Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: fitted.width, height: fitted.height).position(x: fitted.midX, y: fitted.midY)
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRect(inner)
                }.fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                Rectangle().stroke(PagesTheme.selection, lineWidth: 2)
                    .frame(width: inner.width, height: inner.height).position(x: inner.midX, y: inner.midY)
            }
        }.background(PagesTheme.card).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func fittedRect(for imageSize: CGSize, in bounds: CGSize) -> CGRect {
        guard imageSize.width.isFinite, imageSize.height.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else {
            return CGRect(origin: .zero, size: CGSize(
                width: BoardSafe.extent(bounds.width, fallback: 1),
                height: BoardSafe.extent(bounds.height, fallback: 1)))
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private var sliders: some View {
        VStack(spacing: 10) {
            cropSlider(label: "يسار", value: $left, range: 0...(max(right - 0.05, 0.05)))
            cropSlider(label: "يمين", value: $right, range: (min(left + 0.05, 0.95))...1)
            cropSlider(label: "أعلى", value: $top, range: 0...(max(bottom - 0.05, 0.05)))
            cropSlider(label: "أسفل", value: $bottom, range: (min(top + 0.05, 0.95))...1)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func cropSlider(label: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
            Slider(value: value, in: range)
            Text("\(Int(min(max(value.wrappedValue.isFinite ? value.wrappedValue : 0, 0), 1) * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
        }
    }
}
