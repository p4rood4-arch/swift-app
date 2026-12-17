import SwiftUI
import UIKit
import PencilKit
import PDFKit
@preconcurrency import Vision

// MARK: - Clipped Canvas View
final class ClippedCanvasView: PKCanvasView {
    var clipRect: CGRect = .zero
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if clipRect == .zero { return super.point(inside: point, with: event) }
        return super.point(inside: point, with: event) && clipRect.contains(point)
    }
}

/// بلاطات تظهر فور جاهزيتها: تلاشي CATiledLayer الافتراضي (0.25 ثانية
/// لكل بلاطة) كان يجعل محتوى الصفحة يظهر متأخراً ومتقطعاً. fadeDuration
/// دالة صنف تُتجاوز هنا، ولا تُسند أبداً.
final class FastTiledLayer: CATiledLayer {
    override class func fadeDuration() -> TimeInterval { 0 }
}

// MARK: - Page background
final class BackgroundView: UIView {
    var extras = PageExtras() { didSet { if oldValue != extras { setNeedsDisplay() } } }
    var pageNumber = 1 { didSet { if oldValue != pageNumber { setNeedsDisplay() } } }
    /// تسمية رقم الصفحة من إعدادات ترقيم المستند؛ nil = لا يُرسم رقم.
    var pageNumberLabel: String? { didSet { if oldValue != pageNumberLabel { setNeedsDisplay() } } }
    var pageSize = BoardPageSize.a4 { didSet { if oldValue != pageSize { frame = pageSize.rect; setNeedsDisplay() } } }
    var pageBackgroundKind: BoardPageBackgroundKind = .plain { didSet { if oldValue != pageBackgroundKind { setNeedsDisplay() } } }
    var showsWritingGuides = true { didSet { if oldValue != showsWritingGuides { setNeedsDisplay() } } }
    var margins = PageMargins.default { didSet { if oldValue != margins { setNeedsDisplay() } } }
    var guides = PageGuides.default { didSet { if oldValue != guides { setNeedsDisplay() } } }
    var lineSpacing: CGFloat = 1.5 { didSet { if oldValue != lineSpacing { setNeedsDisplay() } } }
    var showsMarginGuides = false { didSet { if oldValue != showsMarginGuides { setNeedsDisplay() } } }
    var template: PageTemplate? { didSet { if oldValue != template { setNeedsDisplay() } } }
    /// صفحة PDF تُرسم كما هي أصلاً مباشرة (pdfPage.draw) بلا أي
    /// معالجة أو فلاتر أو تغيير ألوان — طلب عمر ٢٠٢٦-١٢-١٢: الصفحة
    /// الأصلية بجودتها الأصلية، وOCR طبقة مخفية فوقها فقط.
    var pdfPage: PDFPage? { didSet { setNeedsDisplay() } }
    /// خلفية مستوردة نقطية (استيراد قديم بلا أصل PDF): تُرسم مبلّطة أيضاً.
    var importedImage: UIImage? { didSet { setNeedsDisplay() } }

    // رسم مبلّط: كل بلاطة تُرسم متجهياً بدقة العرض الفعلية × التكبير.
    // السطح الواحد العملاق كان يتجاوز حد ذاكرة الرسوم فيُخفَّض تلقائياً = بكسلات.
    override class var layerClass: AnyClass { FastTiledLayer.self }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }
    
    private func configure() {
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        if let tiled = layer as? CATiledLayer {
            // مستوى تفصيل واحد فقط بدقة contentsScale المضبوطة من
            // applyRenderScale: مستويات متعددة مع bias كانت تجعل النظام
            // يختار بلاطات منخفضة الدقة فتبدو الصفحة ضبابية، وحجم بلاطة
            // 512pt × دقة 24 = بلاطة 12288px تتجاوز حد القوام فتُخفَّض.
            tiled.levelsOfDetail = 1
            tiled.levelsOfDetailBias = 0
            // حجم بلاطة ثابت لا يتغيّر أبداً بعد الإنشاء: تغيير tileSize
            // أو contentsScale أثناء وجود بلاطات مرسومة يجعل النظام
            // يركّب بلاطات قديمة بهندسة مختلفة فوق الصفحة = بقع منزاحة
            // من محتوى الصفحة نفسها (شاهدها عمر ٢٠٢٦-١٢-١٣).
            tiled.tileSize = CGSize(width: 256, height: 256)
        }
        contentScaleFactor = UIScreen.main.scale * 2
        layer.contentsScale = contentScaleFactor
        layer.magnificationFilter = .linear
        layer.minificationFilter = .trilinear
    }
    
    /// CATiledLayer يرسم البلاطات بالتوازي على خيوط متعددة، ورسم
    /// صفحة PDF نفسها (pdfPage.draw) بالتوازي غير آمن: ينتج بقعاً
    /// مستطيلة منزاحة من محتوى الصفحة فوق مواضع خاطئة. القفل
    /// يسرّب رسم البلاطات واحداً تلو الآخر فتخرج الصفحة أصلية تماماً.
    private let drawLock = NSLock()

    override func draw(_ rect: CGRect) {
        drawLock.lock()
        defer { drawLock.unlock() }
        super.draw(rect)
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.interpolationQuality = .high
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)
        
        context.saveGState()
        // قصّ صريح على مستطيل البلاطة: لا يُرسم من الصفحة إلا جزء البلاطة.
        context.clip(to: rect)
        if let pdfPage {
            let b = pdfPage.bounds(for: .mediaBox)
            let sc = min(pageSize.width / max(b.width, 1), pageSize.height / max(b.height, 1))
            context.saveGState()
            context.translateBy(x: (pageSize.width - b.width * sc) / 2, y: pageSize.height - (pageSize.height - b.height * sc) / 2)
            context.scaleBy(x: sc, y: -sc)
            context.translateBy(x: -b.minX, y: -b.minY)
            pdfPage.draw(with: .mediaBox, to: context)
            context.restoreGState()
        } else if let cg = importedImage?.cgImage {
            drawTiled(cg, in: rect, context: context)
        }
        if showsWritingGuides, pageBackgroundKind == .plain { drawWritingGuides(in: context) }
        
        if showsMarginGuides {
            drawMarginBoundaries(in: context)
        }
        
        if let template, pageBackgroundKind == .plain { drawTemplate(template, in: context) }
        drawHighlights(in: context)
        drawTypedTexts(in: context)
        drawPageNumber(in: context)
        context.restoreGState()
    }
    
    /// رسم مبلّط: قصّ مصدر البلاطة فقط، حدة كاملة بلا رسم الصورة كلها.
    private func drawTiled(_ cg: CGImage, in rect: CGRect, context: CGContext) {
        let pageRect = pageSize.rect
        let sx = CGFloat(cg.width) / max(pageRect.width, 1)
        let sy = CGFloat(cg.height) / max(pageRect.height, 1)
        guard sx.isFinite, sy.isFinite, sx > 0, sy > 0 else { return }
        let src = CGRect(x: rect.minX * sx, y: rect.minY * sy,
                         width: rect.width * sx, height: rect.height * sy)
        // قصّ داخل حدود الصورة فقط، ورسم الجزء المقصوص في موضعه
        // الصحيح من البلاطة بلا تمديد: بلاطة تتجاوز حافة الصفحة كانت
        // تُمدّد قصاصتها على البلاطة كلها فتنزاح الصورة عن أصلها.
        let imageBounds = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        let clipped = src.intersection(imageBounds)
        guard !clipped.isNull, !clipped.isEmpty,
              let crop = cg.cropping(to: clipped.integral.intersection(imageBounds)) else { return }
        let dest = CGRect(x: rect.minX + (clipped.minX - src.minX) / sx,
                          y: rect.minY + (clipped.minY - src.minY) / sy,
                          width: clipped.width / sx, height: clipped.height / sy)
        context.saveGState()
        context.translateBy(x: dest.minX, y: dest.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(crop, in: CGRect(x: 0, y: 0, width: dest.width, height: dest.height))
        context.restoreGState()
    }

    private func drawMarginBoundaries(in context: CGContext) {
        let writable = PageMetrics.writableRect(for: pageSize, margins: margins)
        context.saveGState()
        context.setStrokeColor(UIColor.systemOrange.withAlphaComponent(0.6).cgColor)
        context.setLineDash(phase: 0, lengths: [6, 4])
        context.setLineWidth(1.5)
        
        context.stroke(writable)
        
        context.setFillColor(UIColor.systemOrange.withAlphaComponent(0.05).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pageSize.width, height: writable.minY))
        context.fill(CGRect(x: 0, y: writable.maxY, width: pageSize.width, height: pageSize.height - writable.maxY))
        context.fill(CGRect(x: 0, y: writable.minY, width: writable.minX, height: writable.height))
        context.fill(CGRect(x: writable.maxX, y: writable.minY, width: pageSize.width - writable.maxX, height: writable.height))
        
        context.restoreGState()
    }
    
    private func drawWritingGuides(in context: CGContext) {
        let writable = PageMetrics.writableRect(for: pageSize, margins: margins)
        context.saveGState()
        context.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.10).cgColor)
        context.setLineWidth(0.55)
        
        // lineSpacing تالف (صفر/سالب/NaN من بيانات قديمة) لا يحوّل
        // القسمة إلى Int(inf) فينهار الرسم؛ سطر افتراضي آمن بدلاً منه.
        let rawRowHeight: CGFloat = PageMetrics.fontSize * lineSpacing
        let rowHeight: CGFloat = rawRowHeight.isFinite ? min(max(rawRowHeight, 4), 200) : PageMetrics.lineHeight
        let rowCount: Int = min(max(Int(writable.height / rowHeight), 1), 400)
        for index in 0...rowCount {
            let y: CGFloat = writable.minY + CGFloat(index) * rowHeight
            context.move(to: CGPoint(x: writable.minX, y: y))
            context.addLine(to: CGPoint(x: writable.maxX, y: y))
        }
        context.strokePath()
        
        context.restoreGState()
    }
    
    private func drawTemplate(_ template: PageTemplate, in context: CGContext) {
        let writable = PageMetrics.writableRect(for: pageSize, margins: margins)
        context.saveGState()
        context.clip(to: writable)
        context.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.14).cgColor)
        context.setLineWidth(0.6)
        // خطوة صفر/سالبة = حلقة while لا تنتهي؛ تُسقَّف من الأسفل دائماً.
        let rawStep: CGFloat = PageMetrics.fontSize * lineSpacing
        let step: CGFloat = rawStep.isFinite ? min(max(rawStep, 4), 200) : PageMetrics.lineHeight
        switch template {
        case .grid:
            var x = writable.minX
            while x <= writable.maxX { context.move(to: CGPoint(x: x, y: writable.minY)); context.addLine(to: CGPoint(x: x, y: writable.maxY)); x += step }
            var y = writable.minY
            while y <= writable.maxY { context.move(to: CGPoint(x: writable.minX, y: y)); context.addLine(to: CGPoint(x: writable.maxX, y: y)); y += step }
            context.strokePath()
        case .dotted:
            context.setFillColor(UIColor.systemBlue.withAlphaComponent(0.25).cgColor)
            var y = writable.minY
            while y <= writable.maxY {
                var x = writable.minX
                while x <= writable.maxX { context.fillEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)); x += step }
                y += step
            }
        case .cornell:
            let dividerX = writable.minX + writable.width * 0.3
            context.move(to: CGPoint(x: dividerX, y: writable.minY)); context.addLine(to: CGPoint(x: dividerX, y: writable.maxY - step * 4))
            context.move(to: CGPoint(x: writable.minX, y: writable.maxY - step * 4)); context.addLine(to: CGPoint(x: writable.maxX, y: writable.maxY - step * 4))
            context.strokePath()
        case .planner:
            context.move(to: CGPoint(x: writable.midX, y: writable.minY)); context.addLine(to: CGPoint(x: writable.midX, y: writable.maxY))
            context.strokePath()
        case .todo:
            var y = writable.minY + step
            while y <= writable.maxY {
                context.stroke(CGRect(x: writable.maxX - step * 0.7, y: y - step * 0.75, width: step * 0.55, height: step * 0.55))
                y += step
            }
        case .blank, .lined, .lecture, .meeting, .diary:
            break
        }
        context.restoreGState()
    }

    private func drawHighlights(in context: CGContext) {
        let pageRect = pageSize.rect
        context.saveGState()
        context.clip(to: pageRect)
        
        for highlight in extras.highlights {
            let clipped = highlight.rect.standardized.intersection(pageRect)
            guard !clipped.isNull, !clipped.isEmpty else { continue }
            highlight.color.withAlphaComponent(0.34).setFill()
            context.fill(clipped)
        }
        context.restoreGState()
    }
    
    private func drawTypedTexts(in context: CGContext) {
        context.saveGState()
        context.clip(to: pageSize.rect)
        
        for text in extras.texts {
            // طبقة فوقية فوق مطبوع OCR: غطاء بلون الورق ثم النص
            // الملوَّن، بدل رسم النص وحده فوق المطبوع فيزدوج.
            if PrintedTextOverlay.isOverlay(text) {
                PrintedTextOverlay.draw(text)
            } else {
                text.draw(lineSpacing: lineSpacing)
            }
        }
        context.restoreGState()
    }
    
    private func drawPageNumber(in context: CGContext) {
        guard let pageNumberLabel, !pageNumberLabel.isEmpty else { return }
        let numberRect = PageMetrics.pageNumberRect(for: pageSize, margins: margins)
        guard numberRect.minY < pageSize.height else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        // خط Apple النظامي مثل بقية النص (لا Times).
        let font = TextFlow.appleFont(size: PageMetrics.fontSize)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.darkGray, .paragraphStyle: paragraph]
        NSString(string: pageNumberLabel).draw(in: numberRect, withAttributes: attributes)
    }
}

// MARK: - Immediate stroke gesture
final class ImmediateStrokeGestureRecognizer: UIGestureRecognizer {
    private var tracked: UITouch?
    private(set) var startPoint: CGPoint = .zero
    private(set) var currentPoint: CGPoint = .zero
    var fingerMovementThreshold: CGFloat = 3
    
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if tracked != nil { return }
        guard touches.count == 1, let touch = touches.first else { state = .failed; return }
        tracked = touch
        startPoint = touch.location(in: view)
        currentPoint = startPoint
        if touch.type == .pencil { state = .began }
    }
    
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        currentPoint = touch.location(in: view)
        switch state {
        case .possible:
            if hypot(currentPoint.x - startPoint.x, currentPoint.y - startPoint.y) >= fingerMovementThreshold { state = .began }
        case .began, .changed:
            state = .changed
        default:
            break
        }
    }
    
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        currentPoint = touch.location(in: view)
        state = (state == .possible) ? .failed : .ended
    }
    
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        state = (state == .possible) ? .failed : .cancelled
    }
    
    override func reset() { tracked = nil }
}

// MARK: - Stroke eraser
enum StrokeEraser {
    static func erase(in drawing: PKDrawing, along rects: [CGRect]) -> (PKDrawing, Bool) {
        guard !drawing.strokes.isEmpty, !rects.isEmpty else { return (drawing, false) }
        let union = rects.reduce(CGRect.null) { $0.union($1) }
        var result: [PKStroke] = []
        result.reserveCapacity(drawing.strokes.count)
        var changed = false
        
        for stroke in drawing.strokes {
            guard stroke.renderBounds.intersects(union) else {
                result.append(stroke)
                continue
            }
            if let pieces = split(stroke: stroke, rects: rects) {
                result.append(contentsOf: pieces)
                changed = true
            } else {
                result.append(stroke)
            }
        }
        return changed ? (PKDrawing(strokes: result), true) : (drawing, false)
    }
    
    private static func split(stroke: PKStroke, rects: [CGRect]) -> [PKStroke]? {
        let transform = stroke.transform
        let points = Array(stroke.path.interpolatedPoints(by: .distance(1.5)))
        guard !points.isEmpty else { return nil }
        
        var touched = false
        var runs: [[PKStrokePoint]] = []
        var current: [PKStrokePoint] = []
        
        for point in points {
            let world = point.location.applying(transform)
            // نصف قطر الحبر لا ربعه: نقطة مركزها خارج المربع بقليل
            // وحبرها داخله كانت تبقى بقية مرئية على حافة المسحة.
            let reach = max(point.size.width, point.size.height) * 0.5
            let hit = rects.contains { $0.insetBy(dx: -reach, dy: -reach).contains(world) }
            if hit {
                touched = true
                if !current.isEmpty { runs.append(current); current = [] }
            } else {
                current.append(point)
            }
        }
        if !current.isEmpty { runs.append(current) }
        guard touched else { return nil }
        
        return runs.compactMap { run in
            guard run.count >= 2 else { return nil }
            // فتات حبر قصير جداً على حافة المربع لا يبقى نقطة يتيمة.
            var length: CGFloat = 0
            for i in 1..<run.count {
                length += hypot(run[i].location.x - run[i - 1].location.x,
                                run[i].location.y - run[i - 1].location.y)
            }
            guard length >= 2.5 else { return nil }
            let path = PKStrokePath(controlPoints: run, creationDate: stroke.path.creationDate)
            return PKStroke(ink: stroke.ink, path: path, transform: transform, mask: stroke.mask)
        }
    }
}

// MARK: - Shape resize handles
final class ShapeHandlesOverlay: UIView {
    enum Handle: CaseIterable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }
    
    var onBegan: (() -> Void)?
    var onMoved: ((Handle, CGPoint) -> Void)?
    var onEnded: (() -> Void)?
    var onMoveBegan: (() -> Void)?
    var onMoveChanged: ((CGSize) -> Void)?
    var onMoveEnded: (() -> Void)?
    /// حذف الشكل المحدد (زر واضح عند الزاوية، بطلب Omar).
    var onDelete: (() -> Void)?
    
    private let outline = CAShapeLayer()
    private var handleViews: [(Handle, UIView)] = []
    private let deleteButton = UIButton(type: .system)
    private(set) var contentRect: CGRect = .null
    private let visualSize: CGFloat = 14
    private let touchSize: CGFloat = 40
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        
        outline.fillColor = UIColor.clear.cgColor
        outline.strokeColor = UIColor.systemBlue.withAlphaComponent(0.85).cgColor
        outline.lineWidth = 1
        outline.lineDashPattern = [5, 4]
        layer.addSublayer(outline)
        
        let bodyPan = UIPanGestureRecognizer(target: self, action: #selector(handleBodyPan(_:)))
        bodyPan.maximumNumberOfTouches = 1
        bodyPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(bodyPan)
        
        for handle in Handle.allCases {
            let container = UIView(frame: CGRect(x: 0, y: 0, width: touchSize, height: touchSize))
            container.backgroundColor = .clear
            let dot = UIView(frame: CGRect(x: (touchSize - visualSize) / 2, y: (touchSize - visualSize) / 2, width: visualSize, height: visualSize))
            dot.backgroundColor = .white
            dot.layer.cornerRadius = visualSize / 2
            dot.layer.borderWidth = 2
            dot.layer.borderColor = UIColor.systemBlue.cgColor
            dot.isUserInteractionEnabled = false
            container.addSubview(dot)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            container.addGestureRecognizer(pan)
            addSubview(container)
            handleViews.append((handle, container))
        }

        deleteButton.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        deleteButton.setImage(UIImage(systemName: "xmark.circle.fill",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold)),
                              for: .normal)
        deleteButton.tintColor = .systemRed
        deleteButton.backgroundColor = .white
        deleteButton.layer.cornerRadius = 22
        deleteButton.layer.shadowColor = UIColor.black.cgColor
        deleteButton.layer.shadowOpacity = 0.2
        deleteButton.layer.shadowRadius = 3
        deleteButton.layer.shadowOffset = CGSize(width: 0, height: 1)
        deleteButton.accessibilityLabel = "حذف الشكل"
        deleteButton.addTarget(self, action: #selector(handleDeleteTap), for: .touchUpInside)
        addSubview(deleteButton)
    }
    
    @objc private func handleDeleteTap() { onDelete?() }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    
    func show(rect: CGRect) {
        contentRect = rect
        isHidden = false
        layoutHandles()
    }
    
    func hide() {
        isHidden = true
        contentRect = .null
    }
    
    /// نقاط حدود الشكل نفسه (نسبةً إلى الإطار) لتمكين سحب الشكل بالقلم عند لمس خطه مباشرة.
    private var normalizedOutline: [CGPoint] = []
    
    func setOutline(_ points: [CGPoint], in rect: CGRect) {
        guard !rect.isNull else { normalizedOutline = []; return }
        let w = max(rect.width, 1), h = max(rect.height, 1)
        normalizedOutline = points.map { CGPoint(x: ($0.x - rect.minX) / w, y: ($0.y - rect.minY) / h) }
    }
    
    func isNearOutline(_ point: CGPoint, tolerance: CGFloat = 18) -> Bool {
        guard !isHidden, !contentRect.isNull else { return false }
        let r = contentRect
        if normalizedOutline.isEmpty {
            let outer = r.insetBy(dx: -tolerance, dy: -tolerance)
            let inner = r.insetBy(dx: tolerance, dy: tolerance)
            return outer.contains(point) && !(inner.width > 0 && inner.height > 0 && inner.contains(point))
        }
        let w = max(r.width, 1), h = max(r.height, 1)
        for n in normalizedOutline {
            let p = CGPoint(x: r.minX + n.x * w, y: r.minY + n.y * h)
            if hypot(p.x - point.x, p.y - point.y) <= tolerance { return true }
        }
        return false
    }
    
    func isOverHandle(_ point: CGPoint) -> Bool {
        guard !isHidden else { return false }
        return deleteButton.frame.contains(point)
            || handleViews.contains { $0.1.frame.contains(point) }
    }
    
    /// هل النقطة داخل إطار الشكل المحدد (للتحريك بالسحب من أي موضع داخله)؟
    func isOverBody(_ point: CGPoint) -> Bool {
        guard !isHidden, !contentRect.isNull else { return false }
        return contentRect.insetBy(dx: -12, dy: -12).contains(point)
    }
    
    @objc private func handleBodyPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: onMoveBegan?()
        case .changed:
            let t = gesture.translation(in: self)
            onMoveChanged?(CGSize(width: t.x, height: t.y))
        case .ended, .cancelled, .failed: onMoveEnded?()
        default: break
        }
    }
    
    private func layoutHandles() {
        guard !contentRect.isNull else { return }
        let r = contentRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.path = UIBezierPath(rect: r).cgPath
        CATransaction.commit()
        
        for (handle, view) in handleViews {
            let point: CGPoint
            switch handle {
            case .topLeft: point = CGPoint(x: r.minX, y: r.minY)
            case .top: point = CGPoint(x: r.midX, y: r.minY)
            case .topRight: point = CGPoint(x: r.maxX, y: r.minY)
            case .right: point = CGPoint(x: r.maxX, y: r.midY)
            case .bottomRight: point = CGPoint(x: r.maxX, y: r.maxY)
            case .bottom: point = CGPoint(x: r.midX, y: r.maxY)
            case .bottomLeft: point = CGPoint(x: r.minX, y: r.maxY)
            case .left: point = CGPoint(x: r.minX, y: r.midY)
            }
            view.center = point
        }
        // زر الحذف عند الزاوية العلوية اليمنى، مزاحاً قليلاً للخارج
        // حتى لا يغطي مقبض الزاوية نفسه.
        deleteButton.center = CGPoint(x: r.maxX + 16, y: r.minY - 16)
        bringSubviewToFront(deleteButton)
    }
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let entry = handleViews.first(where: { $0.1 === gesture.view }) else { return }
        switch gesture.state {
        case .began:
            onBegan?()
            onMoved?(entry.0, gesture.location(in: self))
        case .changed:
            onMoved?(entry.0, gesture.location(in: self))
        case .ended, .cancelled, .failed:
            onEnded?()
        default:
            break
        }
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden else { return nil }
        if deleteButton.frame.contains(point) { return deleteButton }
        for (_, view) in handleViews where view.frame.contains(point) {
            return view
        }
        if let touch = event?.allTouches?.first, touch.type == .pencil { return isNearOutline(point) ? self : nil }
        return isOverBody(point) ? self : nil
    }
}

// MARK: - Hidden OCR text layer (طبقة نص مخفية فوق الصفحة الأصلية)
// أسلوب PDF القابل للبحث: الصفحة تُعرض كما هي أصلاً دون أي معالجة،
// وفوقها نص OCR شفاف تماماً في مواضع سطوره الحقيقية، فيُحدَّد ويُنسخ
// ويُبحث فيه دون أن يرى عمر إلا صفحته الأصلية. الطبقة تفاعلية فقط
// مع أداة التحديد؛ بغيرها تمر اللمسات للقلم والأدوات كأنها غير موجودة.

struct HiddenOCRLine {
    let text: String
    /// صندوق Vision المطبّع (الأصل أسفل-يسار، ٠...١).
    let box: CGRect
}

final class HiddenOCRStore: @unchecked Sendable {
    static let shared = HiddenOCRStore()
    private let lock = NSLock()
    private var cache: [String: [HiddenOCRLine]] = [:]

    private init() {}

    static func key(for background: BoardPageBackground) -> String? {
        guard background.kind != .plain else { return nil }
        if let pdf = background.pdfData { return "ocr-pdf-\(pdf.cheapKey)" }
        if let img = background.imageData { return "ocr-img-\(img.cheapKey)" }
        return nil
    }

    func lines(forKey key: String) -> [HiddenOCRLine]? {
        lock.lock(); defer { lock.unlock() }
        return cache[key]
    }

    func store(_ lines: [HiddenOCRLine], forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        if cache.count > 120 { cache.removeAll() }
        cache[key] = lines
    }

    /// نص الصفحة بترتيب القراءة (من الأعلى إلى الأسفل) لأدوات Muse.
    func text(forKey key: String) -> String? {
        guard let lines = lines(forKey: key), !lines.isEmpty else { return nil }
        return lines.map(\.text).joined(separator: "\n")
    }
}

final class HiddenTextLayerView: UIView, UIEditMenuInteractionDelegate {
    private(set) var lines: [HiddenOCRLine] = []
    var pageSize = BoardPageSize.a4 { didSet { if oldValue != pageSize { rebuild() } } }
    /// طلب ترجمة النص المحدد (يصل لمحرر الصفحة لعرض الترجمة).
    var onTranslateRequest: ((String) -> Void)?

    private var lineTextViews: [UITextView] = []
    private var builtLineIndices: [Int] = []
    private var selectedLineIndex: Int?
    private var selectionAnchor: Int = 0
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        // اللمسات تمرّ دائماً للتمرير والقلم؛ التحديد برمجي بالضغط
        // المطوّل بالإصبع كما في FreeNotes، فلا تعارض أبداً.
        isUserInteractionEnabled = false
        addInteraction(editMenu)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setLines(_ newLines: [HiddenOCRLine]) {
        lines = newLines
        rebuild()
    }

    func clear() {
        lines = []
        rebuild()
    }

    /// مستطيل السطر بإحداثيات الصفحة (الأصل أعلى-يسار).
    private func pageRect(for line: HiddenOCRLine) -> CGRect {
        let w = pageSize.width
        let h = pageSize.height
        let rect = CGRect(x: line.box.minX * w,
                          y: (1 - line.box.maxY) * h,
                          width: line.box.width * w,
                          height: line.box.height * h)
        return rect.insetBy(dx: -3, dy: -2)
    }

    /// موضع السطر داخل lineTextViews المبنية (لا فهرس lines الخام).
    func lineIndex(at point: CGPoint) -> Int? {
        // حاجز فهرس: builtLineIndices وlines يُبنيان معاً، لكن أي
        // تحديث متداخل لا يجب أن يحوّل فهرساً قديماً إلى كراش.
        builtLineIndices.indices.first {
            lines.indices.contains(builtLineIndices[$0])
                && pageRect(for: lines[builtLineIndices[$0]]).contains(point)
        }
    }

    func containsLine(at point: CGPoint) -> Bool {
        lineIndex(at: point) != nil
    }

    var selectedText: String? {
        guard let index = selectedLineIndex, lineTextViews.indices.contains(index) else { return nil }
        let textView = lineTextViews[index]
        guard textView.selectedRange.length > 0,
              let range = Range(textView.selectedRange, in: textView.text) else { return nil }
        return String(textView.text[range])
    }

    /// بدء التحديد بالضغط المطوّل: تُحدَّد الكلمة تحت الإصبع.
    @discardableResult
    func beginSelection(at point: CGPoint) -> Bool {
        guard let index = lineIndex(at: point), lineTextViews.indices.contains(index) else { return false }
        endSelection()
        selectedLineIndex = index
        let textView = lineTextViews[index]
        let local = convert(point, to: textView)
        let offset = characterOffset(in: textView, at: local)
        let word = wordRange(in: textView.text, around: offset)
        selectionAnchor = word.location
        textView.becomeFirstResponder()
        textView.selectedRange = word
        return true
    }

    /// توسيع التحديد أثناء سحب الإصبع بعد الضغط المطوّل.
    func extendSelection(to point: CGPoint) {
        guard let index = selectedLineIndex, lineTextViews.indices.contains(index) else { return }
        let textView = lineTextViews[index]
        let local = convert(point, to: textView)
        let offset = characterOffset(in: textView, at: local)
        let textLength = (textView.text as NSString).length
        guard textLength > 0 else { return }
        let start = min(max(min(selectionAnchor, offset), 0), textLength - 1)
        let end = min(max(max(selectionAnchor, offset), start + 1), textLength)
        textView.selectedRange = NSRange(location: start, length: end - start)
    }

    /// انتهى السحب: أظهر قائمة نسخ/ترجمة فوق التحديد.
    func finishSelection() {
        guard let index = selectedLineIndex, lineTextViews.indices.contains(index),
              selectedText != nil else { return }
        let rect = lineTextViews[index].frame
        let configuration = UIEditMenuConfiguration(identifier: nil,
                                                    sourcePoint: CGPoint(x: rect.midX, y: rect.minY))
        editMenu.presentEditMenu(with: configuration)
    }

    func endSelection() {
        for textView in lineTextViews where textView.selectedRange.length > 0 {
            textView.selectedRange = NSRange(location: 0, length: 0)
        }
        selectedLineIndex = nil
        endEditing(true)
    }

    private func characterOffset(in textView: UITextView, at point: CGPoint) -> Int {
        let text = textView.text ?? ""
        guard !text.isEmpty else { return 0 }
        if let position = textView.closestPosition(to: point) {
            return textView.offset(from: textView.beginningOfDocument, to: position)
        }
        let fraction = min(max(point.x / max(textView.bounds.width, 1), 0), 1)
        return Int((fraction * CGFloat(text.count)).rounded())
    }

    private func wordRange(in text: String, around offset: Int) -> NSRange {
        let ns = text as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        var start = min(max(offset, 0), ns.length - 1)
        var end = start
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        func isSeparator(_ i: Int) -> Bool {
            guard let scalar = UnicodeScalar(ns.character(at: i)) else { return true }
            return separators.contains(scalar)
        }
        if isSeparator(start) {
            return NSRange(location: start, length: 1)
        }
        while start > 0 && !isSeparator(start - 1) { start -= 1 }
        while end < ns.length && !isSeparator(end) { end += 1 }
        return NSRange(location: start, length: max(end - start, 1))
    }

    // MARK: - Edit menu (نسخ / ترجمة)

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let text = selectedText, !text.isEmpty else { return nil }
        let copy = UIAction(title: "نسخ", image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = text
        }
        let translate = UIAction(title: "ترجمة", image: UIImage(systemName: "character.book.closed")) { [weak self] _ in
            self?.onTranslateRequest?(text)
        }
        return UIMenu(children: [copy, translate])
    }

    private func rebuild() {
        for view in subviews { view.removeFromSuperview() }
        lineTextViews = []
        builtLineIndices = []
        selectedLineIndex = nil
        guard !lines.isEmpty else { return }
        for (lineIndex, line) in lines.enumerated() {
            let rect = pageRect(for: line)
            guard rect.width > 8, rect.height > 6 else { continue }
            let textView = UITextView(frame: rect)
            textView.text = line.text
            textView.textColor = .clear
            textView.backgroundColor = .clear
            textView.isEditable = false
            textView.isSelectable = true
            textView.isScrollEnabled = false
            textView.isUserInteractionEnabled = false
            textView.showsVerticalScrollIndicator = false
            textView.showsHorizontalScrollIndicator = false
            textView.textContainerInset = .zero
            textView.textContainer.lineFragmentPadding = 0
            textView.textContainer.maximumNumberOfLines = 1
            textView.textContainer.lineBreakMode = .byClipping
            // حجم خط يملأ ارتفاع السطر حتى يقع التحديد على الكلمات نفسها.
            textView.font = UIFont.systemFont(ofSize: max(rect.height * 0.82, 6))
            // لون التحديد والمقابض ظاهر، والنص نفسه شفاف.
            textView.tintColor = UIColor.systemBlue.withAlphaComponent(0.55)
            let arabic = line.text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
            textView.semanticContentAttribute = arabic ? .forceRightToLeft : .forceLeftToRight
            textView.textAlignment = arabic ? .right : .left
            addSubview(textView)
            lineTextViews.append(textView)
            builtLineIndices.append(lineIndex)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        nil
    }
}

/// OCR خلفي للصفحة الأصلية كما هي (عربي+إنجليزي) مع صناديق السطور.
enum HiddenOCRRecognizer {
    /// طابور تسلسلي واحد لكل OCR: تمرير صفحات كثيرة لا يطلق تعرّفات
    /// متوازية تنافس رسم بلاطات الصفحة الظاهرة على المعالج.
    static let ocrQueue = DispatchQueue(label: "civilboard.hidden-ocr", qos: .utility)

    static func recognise(cgImage: CGImage, completion: @escaping ([HiddenOCRLine]) -> Void) {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        var languages: [String] = []
        for wanted in ["ar-SA", "en-US"] {
            let match = supported.first { $0.lowercased() == wanted.lowercased() }
                ?? supported.first { $0.lowercased().hasPrefix(String(wanted.prefix(2))) }
            if let match, !languages.contains(match) { languages.append(match) }
        }
        if languages.isEmpty { languages = ["en-US"] }
        let request = VNRecognizeTextRequest { request, _ in
            let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
            let lines: [HiddenOCRLine] = observations.compactMap { observation in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let text = candidate.string.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return nil }
                return HiddenOCRLine(text: text, box: observation.boundingBox)
            }.sorted { $0.box.midY > $1.box.midY }
            DispatchQueue.main.async { completion(lines) }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        request.minimumTextHeight = 0
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        ocrQueue.async {
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async { completion([]) }
            }
        }
    }

    /// رسم الصفحة الأصلية كما هي لصورة OCR فقط (لا يغيّر العرض أبداً).
    static func renderForOCR(background: BoardPageBackground, pageSize: BoardPageSize) -> CGImage? {
        if let pdfData = background.pdfData,
           let doc = PDFDocument(data: pdfData), let page = doc.page(at: 0) {
            // سقف البعدين معاً: صفحة ضيقة طويلة جداً كانت تنتج
            // ارتفاعاً هائلاً رغم سقف العرض وحده.
            let safeWidth = BoardSafe.extent(pageSize.width, fallback: 595)
            let safeHeight = BoardSafe.extent(pageSize.height, fallback: 842)
            let scale = min(2.5, 3000 / max(safeWidth, 1), 3000 / max(safeHeight, 1))
            let target = CGSize(width: max((safeWidth * scale).rounded(), 1),
                                height: max((safeHeight * scale).rounded(), 1))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: target, format: format).image { ctx in
                let context = ctx.cgContext
                context.setFillColor(UIColor.white.cgColor)
                context.fill(CGRect(origin: .zero, size: target))
                let b = page.bounds(for: .mediaBox)
                guard b.width.isFinite, b.height.isFinite, b.width > 0, b.height > 0,
                      b.minX.isFinite, b.minY.isFinite else { return }
                let sc = min(target.width / max(b.width, 1), target.height / max(b.height, 1))
                context.translateBy(x: (target.width - b.width * sc) / 2,
                                    y: target.height - (target.height - b.height * sc) / 2)
                context.scaleBy(x: sc, y: -sc)
                context.translateBy(x: -b.minX, y: -b.minY)
                page.draw(with: .mediaBox, to: context)
            }
            return image.cgImage
        }
        if let data = background.imageData {
            return UIImage(data: data)?.cgImage
        }
        return nil
    }

    /// تجهيز مسبق لصفحة مجاورة قبل الوصول إليها: معاينتها وسطور
    /// OCR في الذاكرة، فيكون تقليب الصفحات فورياً بلا انتظار.
    static func prefetch(background: BoardPageBackground, pageSize: BoardPageSize) {
        guard let data = background.pdfData ?? (background.kind == .plain ? nil : background.imageData) else { return }
        let previewKey = "preview-\(data.cheapKey)"
        if RenderCache.shared.peek(previewKey) == nil {
            DispatchQueue.global(qos: .utility).async {
                if let image = renderPreview(background: background, pageSize: pageSize) {
                    RenderCache.shared.store(image.preparingForDisplay() ?? image, key: previewKey)
                }
            }
        }
        if let key = HiddenOCRStore.key(for: background),
           HiddenOCRStore.shared.lines(forKey: key) == nil {
            ocrQueue.async {
                guard let cg = renderForOCR(background: background, pageSize: pageSize) else { return }
                recognise(cgImage: cg) { lines in
                    HiddenOCRStore.shared.store(lines, forKey: key)
                }
            }
        }
    }

    /// معاينة فورية للصفحة الأصلية كما هي بلا أي معالجة أو فلتر، تُرسم
    /// مرة واحدة في الخلفية وتُخزَّن، وتظهر تحت الرسم المبلّط حتى تكتمل
    /// بلاطاته بالجودة الكاملة فتغطيها. الغرض سرعة ظهور المحتوى فقط؛
    /// الصفحة الأصلية وجودتها لا تُمسّان.
    static func renderPreview(background: BoardPageBackground, pageSize: BoardPageSize) -> UIImage? {
        if let pdfData = background.pdfData,
           let doc = PDFDocument(data: pdfData), let page = doc.page(at: 0) {
            let safeWidth = BoardSafe.extent(pageSize.width, fallback: 595)
            let safeHeight = BoardSafe.extent(pageSize.height, fallback: 842)
            let scale = min(900 / max(safeWidth, 1), 1600 / max(safeHeight, 1))
            let target = CGSize(width: max((safeWidth * scale).rounded(), 1),
                                height: max((safeHeight * scale).rounded(), 1))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
                let context = ctx.cgContext
                context.setFillColor(UIColor.white.cgColor)
                context.fill(CGRect(origin: .zero, size: target))
                let b = page.bounds(for: .mediaBox)
                guard b.width.isFinite, b.height.isFinite, b.width > 0, b.height > 0,
                      b.minX.isFinite, b.minY.isFinite else { return }
                let sc = min(target.width / max(b.width, 1), target.height / max(b.height, 1))
                context.translateBy(x: (target.width - b.width * sc) / 2,
                                    y: target.height - (target.height - b.height * sc) / 2)
                context.scaleBy(x: sc, y: -sc)
                context.translateBy(x: -b.minX, y: -b.minY)
                page.draw(with: .mediaBox, to: context)
            }
        }
        if let data = background.imageData, let image = UIImage(data: data) {
            let safeWidth = BoardSafe.extent(pageSize.width, fallback: 595)
            let safeHeight = BoardSafe.extent(pageSize.height, fallback: 842)
            let scale = min(900 / max(safeWidth, 1), 1600 / max(safeHeight, 1))
            let target = CGSize(width: max((safeWidth * scale).rounded(), 1),
                                height: max((safeHeight * scale).rounded(), 1))
            return image.preparingThumbnail(of: target) ?? image
        }
        return nil
    }
}

// MARK: - Canvas host
final class BoardCanvasHostView: UIView {
    let importedImageView = UIImageView()
    /// معاينة الصفحة الأصلية تظهر فوراً تحت البلاطات حتى تكتمل جودتها.
    let previewImageView = UIImageView()
    private var previewKey: String?
    let backgroundView = BackgroundView()
    let hiddenTextLayer = HiddenTextLayerView()
    private var hiddenOCRKey: String?
    /// معاينة الهايلايتر الحية: شريط يتبع مسار الحركة نفسه (لا
    /// مستطيل من نقطة البدء للحالية)، ويختفي فور رفع القلم/الإصبع.
    let liveHighlightLayer = CAShapeLayer()
    let canvasView = ClippedCanvasView()
    let shapeHandles = ShapeHandlesOverlay()
    let eraserCursorView = UIView()
    private(set) var currentPageSize = BoardPageSize.a4
    private var appliedBackgroundKey: String?
    private var appliedPDFKey: String?
    
    private let marginMaskLayer = CAShapeLayer()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }
    
    private func configure() {
        backgroundColor = .white
        clipsToBounds = true
        
        importedImageView.frame = currentPageSize.rect
        importedImageView.contentMode = .scaleToFill
        importedImageView.isUserInteractionEnabled = false
        importedImageView.layer.minificationFilter = .trilinear
        importedImageView.layer.magnificationFilter = .linear
        importedImageView.layer.contentsScale = UIScreen.main.scale * 4
        
        previewImageView.frame = currentPageSize.rect
        previewImageView.contentMode = .scaleToFill
        previewImageView.isUserInteractionEnabled = false
        previewImageView.isHidden = true
        previewImageView.backgroundColor = .white
        previewImageView.layer.minificationFilter = .trilinear
        previewImageView.layer.magnificationFilter = .linear

        backgroundView.frame = currentPageSize.rect
        hiddenTextLayer.frame = currentPageSize.rect
        hiddenTextLayer.pageSize = currentPageSize
        
        liveHighlightLayer.isHidden = true
        liveHighlightLayer.fillColor = UIColor.clear.cgColor
        liveHighlightLayer.lineCap = .round
        liveHighlightLayer.lineJoin = .round
        
        canvasView.frame = currentPageSize.rect
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.isScrollEnabled = false
        canvasView.alwaysBounceHorizontal = false
        canvasView.alwaysBounceVertical = false
        canvasView.showsHorizontalScrollIndicator = false
        canvasView.showsVerticalScrollIndicator = false
        canvasView.minimumZoomScale = 1
        canvasView.maximumZoomScale = 1
        canvasView.bouncesZoom = false
        canvasView.contentInset = .zero
        canvasView.contentOffset = .zero
        canvasView.contentSize = currentPageSize.cgSize
        
        marginMaskLayer.fillColor = UIColor.white.cgColor
        canvasView.layer.mask = marginMaskLayer
        
        shapeHandles.frame = currentPageSize.rect
        
        eraserCursorView.isHidden = true
        eraserCursorView.isUserInteractionEnabled = false
        eraserCursorView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.12)
        eraserCursorView.layer.borderColor = UIColor.systemBlue.cgColor
        eraserCursorView.layer.borderWidth = 1.5
        
        addSubview(importedImageView)
        addSubview(previewImageView)
        addSubview(backgroundView)
        addSubview(hiddenTextLayer)
        addSubview(canvasView)
        // فوق خلفية الصفحة ونصها المطبوع، وتحت حبر القلم.
        layer.insertSublayer(liveHighlightLayer, below: canvasView.layer)
        addSubview(shapeHandles)
        addSubview(eraserCursorView)
    }
    
    func applyBackground(_ background: BoardPageBackground) {
        backgroundView.pageBackgroundKind = background.kind
        prepareHiddenTextLayer(background)
        let pdfKey = background.pdfData?.cheapKey
        if pdfKey != appliedPDFKey {
            appliedPDFKey = pdfKey
            backgroundView.pdfPage = background.pdfData.flatMap { PDFDocument(data: $0)?.page(at: 0) }
        }
        updatePreview(background)
        importedImageView.isHidden = true
        let data = (background.kind == .plain || backgroundView.pdfPage != nil) ? nil : background.imageData
        let dataKey = data?.cheapKey
        guard dataKey != appliedBackgroundKey else { return }
        appliedBackgroundKey = dataKey
        guard let data else {
            backgroundView.importedImage = nil
            return
        }
        // الصورة الأصلية كما هي، بلا أي تحسين أو فلتر. فكّها خارج الخيط
        // الرئيسي حتى لا تتجمد الصفحة، والمعاينة تغطي الانتظار.
        let key = "bg-\(data.cheapKey)"
        if let cached = RenderCache.shared.peek(key) {
            backgroundView.importedImage = cached
            return
        }
        backgroundView.importedImage = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let image = UIImage(data: data) else { return }
            let ready = image.preparingForDisplay() ?? image
            RenderCache.shared.store(ready, key: key)
            DispatchQueue.main.async {
                guard let self, self.appliedBackgroundKey == dataKey else { return }
                self.backgroundView.importedImage = ready
            }
        }
    }

    /// محتوى الصفحة يظهر فوراً: معاينة مخزَّنة تُعرض في نفس اللحظة،
    /// وغير المخزَّنة تُرسم في الخلفية بأولوية عالية ثم تظهر، والبلاطات
    /// بالجودة الكاملة تغطيها عند اكتمالها. العودة لصفحة سبقت زيارتها
    /// فورية من الذاكرة.
    private func updatePreview(_ background: BoardPageBackground) {
        guard let data = background.pdfData ?? (background.kind == .plain ? nil : background.imageData) else {
            previewKey = nil
            previewImageView.image = nil
            previewImageView.isHidden = true
            return
        }
        let key = "preview-\(data.cheapKey)"
        guard key != previewKey else { return }
        previewKey = key
        previewImageView.isHidden = false
        if let cached = RenderCache.shared.peek(key) {
            previewImageView.image = cached
            return
        }
        previewImageView.image = nil
        let size = currentPageSize
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let image = HiddenOCRRecognizer.renderPreview(background: background, pageSize: size) else { return }
            let ready = image.preparingForDisplay() ?? image
            RenderCache.shared.store(ready, key: key)
            DispatchQueue.main.async {
                guard let self, self.previewKey == key else { return }
                self.previewImageView.image = ready
            }
        }
    }
    
    
    /// طبقة OCR مخفية: تُبنى في الخلفية مرة واحدة لكل صفحة وتُخزَّن،
    /// والعرض الأصلي لا يُمسّ. التفاعل فقط مع أداة التحديد.
    private var pendingOCRWork: DispatchWorkItem?

    func prepareHiddenTextLayer(_ background: BoardPageBackground) {
        guard let key = HiddenOCRStore.key(for: background) else {
            pendingOCRWork?.cancel()
            pendingOCRWork = nil
            hiddenOCRKey = nil
            hiddenTextLayer.clear()
            return
        }
        guard key != hiddenOCRKey else { return }
        hiddenOCRKey = key
        pendingOCRWork?.cancel()
        pendingOCRWork = nil
        if let cached = HiddenOCRStore.shared.lines(forKey: key) {
            hiddenTextLayer.setLines(cached)
            return
        }
        hiddenTextLayer.clear()
        let size = currentPageSize
        // OCR مؤجَّل: محتوى الصفحة يظهر أولاً ويستقر العرض، ثم يعمل
        // التعرّف في طابور تسلسلي حتى لا ينافس رسم البلاطات فيجعل
        // الصفحة تبدو بطيئة التحميل. النتيجة تُخزَّن حتى لو غادر الصفحة.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hiddenOCRKey == key else { return }
            HiddenOCRRecognizer.ocrQueue.async { [weak self] in
                guard let cg = HiddenOCRRecognizer.renderForOCR(background: background, pageSize: size) else { return }
                HiddenOCRRecognizer.recognise(cgImage: cg) { lines in
                    HiddenOCRStore.shared.store(lines, forKey: key)
                    guard let self, self.hiddenOCRKey == key else { return }
                    self.hiddenTextLayer.setLines(lines)
                }
            }
        }
        pendingOCRWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func applyPageSize(_ pageSize: BoardPageSize) {
        guard currentPageSize != pageSize else { return }
        currentPageSize = pageSize
        backgroundView.pageSize = pageSize
        
        frame.size = pageSize.cgSize
        importedImageView.frame = pageSize.rect
        previewImageView.frame = pageSize.rect
        backgroundView.frame = pageSize.rect
        hiddenTextLayer.frame = pageSize.rect
        hiddenTextLayer.pageSize = pageSize
        canvasView.frame = pageSize.rect
        canvasView.contentSize = pageSize.cgSize
        canvasView.contentOffset = .zero
        shapeHandles.frame = pageSize.rect
        liveHighlightLayer.frame = pageSize.rect
        hideToolCursors()
        
        setNeedsLayout()
    }
    
    func applyMargins(_ margins: PageMargins) {
        // الكتابة بالقلم مسموحة خارج الهامش أيضاً؛ الهامش دليل بصري فقط،
        // ولا يقص الحبر إلا عند حدود الورقة نفسها.
        let rect = currentPageSize.rect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marginMaskLayer.path = UIBezierPath(rect: rect).cgPath
        CATransaction.commit()
    }
    
    func applyRenderScale(_ displayScale: CGFloat) {
        // الصفحة تُعرض مكبّرة بـ scaleEffect فوق عرضها الأصلي، لذا دقة
        // الرسم الصحيحة = دقة الشاشة × تكبير العرض بالضبط (بكسل جهاز
        // لكل بكسل مرسوم). المبالغة (×2 إضافية وسقف 24) كانت تنتج
        // بلاطات عملاقة تتجاوز حد ذاكرة الرسوم فيُخفّضها النظام =
        // ضبابية. الآن: دقة دقيقة بسقف 10، وبلاطة ~512px خلفية،
        // وإعادة رسم عند استقرار التكبير (كل تغيير حقيقي في العرض).
        let screenScale = window?.windowScene?.screen.scale ?? UIScreen.main.scale
        let target = min(max(screenScale * max(displayScale, 1), screenScale), 8)
        guard abs(backgroundView.contentScaleFactor - target) > 0.2 else { return }
        // لا تغيير لحجم البلاطة هنا أبداً (ثابت عند الإنشاء): تغييره
        // مع بلاطات قائمة يركّب بلاطات قديمة بهندسة خاطئة فوق الصفحة.
        for view in [backgroundView, canvasView, importedImageView, shapeHandles] as [UIView] {
            let vTarget = view === backgroundView ? target : min(target, screenScale * 3)
            view.contentScaleFactor = vTarget
            view.layer.contentsScale = vTarget
            view.layer.rasterizationScale = vTarget
            view.layer.shouldRasterize = false
            view.layer.magnificationFilter = .linear
            view.layer.minificationFilter = .trilinear
        }
        layer.contentsScale = target
        layer.shouldRasterize = false
        // إبطال كامل لكل البلاطات عند تغيّر الدقة حتى لا تبقى بلاطة
        // مرسومة بالدقة القديمة مركّبة فوق الصفحة.
        backgroundView.layer.setNeedsDisplay()
        backgroundView.setNeedsDisplay()
    }
    
    func showEraser(at point: CGPoint, side: CGFloat) {
        eraserCursorView.frame = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        eraserCursorView.isHidden = false
    }

    func hideEraser() { eraserCursorView.isHidden = true }

    /// شريط هايلايتر حي يتبع نقاط الحركة باتجاهها، بعرض الأداة.
    func showLiveHighlight(points: [CGPoint], width: CGFloat, color: UIColor) {
        guard points.count >= 2 else { hideLiveHighlight(); return }
        let path = UIBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() { path.addLine(to: point) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        liveHighlightLayer.frame = currentPageSize.rect
        liveHighlightLayer.path = path.cgPath
        liveHighlightLayer.strokeColor = color.withAlphaComponent(0.34).cgColor
        liveHighlightLayer.lineWidth = width
        liveHighlightLayer.isHidden = false
        CATransaction.commit()
    }

    func hideLiveHighlight() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        liveHighlightLayer.isHidden = true
        liveHighlightLayer.path = nil
        CATransaction.commit()
    }

    /// لا أثر أداة يبقى عالقاً على الصفحة أبداً: مربع الممحاة وشريط
    /// الهايلايتر الحي يُخفَيان معاً عند أي انتهاء/إلغاء/تبديل.
    func hideToolCursors() {
        hideEraser()
        hideLiveHighlight()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { hideToolCursors() }
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        importedImageView.frame = currentPageSize.rect
        previewImageView.frame = currentPageSize.rect
        backgroundView.frame = currentPageSize.rect
        hiddenTextLayer.frame = currentPageSize.rect
        canvasView.frame = currentPageSize.rect
        canvasView.contentSize = currentPageSize.cgSize
        shapeHandles.frame = currentPageSize.rect
        liveHighlightLayer.frame = currentPageSize.rect
    }
}

// MARK: - PencilKit bridge
struct BoardCanvasRepresentable: UIViewRepresentable {
    let drawingData: Data
    let extras: PageExtras
    let pageSize: BoardPageSize
    let pageBackground: BoardPageBackground
    let showsWritingGuides: Bool
    let margins: PageMargins
    let guides: PageGuides
    let lineSpacing: CGFloat
    let showsMarginGuides: Bool
    let displayScale: CGFloat
    var template: PageTemplate? = nil
    /// تسمية رقم الصفحة من إعدادات ترقيم المستند؛ nil = مخفي.
    var pageNumberLabel: String? = nil
    
    let tool: BoardTool
    let inkColor: UIColor
    let highlighterColor: UIColor
    let highlighterWidth: CGFloat
    let eraserSide: CGFloat
    let eraseHighlighterWithEraser: Bool
    
    let fingerDrawing: Bool
    let shapeRecognitionEnabled: Bool
    let handwritingEnabled: Bool
    let recognitionLanguage: String
    
    let onDrawingDataChange: (Data, Bool) -> Void
    let onExtrasChange: (PageExtras, Bool) -> Void
    var onPageUndoSnapshot: ((PageExtras, Data, Data) -> Void)? = nil
    /// نص مُتعرَّف عليه من خط اليد + حافة حبره وخط أساسه ليُدرج صندوقاً مستقلاً عندهما.
    var onRecognizedText: ((String, CGPoint) -> Void)? = nil
    /// السماح بالكتابة بقلم Apple Pencil أثناء فتح الكيبورد (للتحويل إلى نص).
    var inkWhileTyping: Bool = false
    /// ضغطة مطوّلة بإصبع على الصفحة أثناء أداة التحديد (بإحداثيات الصفحة).
    var onLongPress: ((CGPoint) -> Void)? = nil
    /// سحب التحديد بالإصبع أو بقلم Apple Pencil أثناء أداة التحديد: (نقطة البداية، النقطة الحالية، انتهى؟) بإحداثيات الصفحة.
    var onSelectionDrag: ((CGPoint, CGPoint, Bool) -> Void)? = nil
    /// ترجمة نص OCR حدّده عمر بإصبعه بالضغط المطوّل.
    var onTranslateRequest: ((String) -> Void)? = nil
    
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    
    func makeUIView(context: Context) -> BoardCanvasHostView {
        let host = BoardCanvasHostView(frame: pageSize.rect)
        host.applyPageSize(pageSize)
        host.canvasView.delegate = context.coordinator
        let initial = (try? PKDrawing(data: drawingData)) ?? PKDrawing()
        host.canvasView.drawing = initial
        context.coordinator.host = host
        context.coordinator.lastSyncedData = drawingData
        context.coordinator.lastProcessedStrokeCount = initial.strokes.count
        context.coordinator.install(on: host)
        configure(host, coordinator: context.coordinator)
        return host
    }
    
    func updateUIView(_ host: BoardCanvasHostView, context: Context) {
        let coordinator = context.coordinator
        if !coordinator.isInteracting,
           (drawingData != coordinator.lastSyncedData || extras != coordinator.parent.extras) {
            // التراجع الموحد في EditorSession هو المرجع؛ لا نترك إجراءات
            // PencilKit قديمة تعيد خطوة سبق التراجع عنها.
            host.canvasView.undoManager?.removeAllActions()
        }
        coordinator.parent = self
        host.applyPageSize(pageSize)
        configure(host, coordinator: coordinator)
        
        if !coordinator.isApplyingChange, !coordinator.isInteracting, drawingData != coordinator.lastSyncedData {
            let incoming = (try? PKDrawing(data: drawingData)) ?? PKDrawing()
            coordinator.isApplyingChange = true
            host.canvasView.drawing = incoming
            coordinator.lastProcessedStrokeCount = incoming.strokes.count
            coordinator.isApplyingChange = false
            coordinator.lastSyncedData = drawingData
            host.shapeHandles.hide()
        }
    }
    
    private func configure(_ host: BoardCanvasHostView, coordinator: Coordinator) {
        var backgroundExtras = extras
        backgroundExtras.images = []
        backgroundExtras.videos = []
        
        host.applyRenderScale(displayScale)
        host.backgroundView.pageSize = pageSize
        host.applyBackground(pageBackground)
        host.backgroundView.showsWritingGuides = showsWritingGuides
        host.backgroundView.margins = margins
        host.backgroundView.guides = guides
        host.backgroundView.lineSpacing = lineSpacing
        host.backgroundView.showsMarginGuides = showsMarginGuides
        host.backgroundView.template = template
        host.backgroundView.extras = backgroundExtras
        host.backgroundView.pageNumber = extras.pageNumber
        host.backgroundView.pageNumberLabel = pageNumberLabel
        
        host.canvasView.clipRect = pageSize.rect
        host.applyMargins(margins)
        
        let policy: PKCanvasViewDrawingPolicy = fingerDrawing ? .anyInput : .pencilOnly
        if host.canvasView.drawingPolicy != policy { host.canvasView.drawingPolicy = policy }
        
        let effectiveTool: BoardTool = (inkWhileTyping && handwritingEnabled && (tool == .select || tool == .none)) ? .pen : tool
        switch effectiveTool {
        case .pen:
            if !host.canvasView.isUserInteractionEnabled { host.canvasView.isUserInteractionEnabled = true }
            let inkKey = inkColor.hexString
            if coordinator.appliedInkKey != inkKey {
                host.canvasView.tool = PKInkingTool(.pen, color: inkColor, width: 3)
                coordinator.appliedInkKey = inkKey
            }
        case .highlighter, .select, .mouse, .none:
            if host.canvasView.isUserInteractionEnabled { host.canvasView.isUserInteractionEnabled = false }
        }
        if effectiveTool != .pen { host.shapeHandles.hide() }
        // أي تحديث عرض بلا تفاعل جارٍ يمسح أثر الأدوات: مربع ممحاة
        // أو شريط هايلايتر عالق من لمسة انقطعت لا يبقى على الصفحة.
        if !coordinator.isInteracting { host.hideToolCursors() }
        host.hiddenTextLayer.onTranslateRequest = coordinator.parent.onTranslateRequest
        
        coordinator.syncGestures(host: host, tool: effectiveTool, fingerDrawing: fingerDrawing)
        coordinator.lastTool = effectiveTool
    }
    
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
        var parent: BoardCanvasRepresentable
        weak var host: BoardCanvasHostView?
        
        var lastTool: BoardTool = .none
        var lastProcessedStrokeCount = 0
        var lastSyncedData = Data()
        var appliedInkKey: String?
        var isApplyingChange = false
        var isUsingTool = false
        var pendingWork: DispatchWorkItem?
        
        private let eraserPress = UILongPressGestureRecognizer()
        private let textSelectPress = UILongPressGestureRecognizer()
        private let selectPress = UILongPressGestureRecognizer()
        private let selectionPan = UIPanGestureRecognizer()
        private let highlighterGesture = ImmediateStrokeGestureRecognizer()
        private let shapeTap = UITapGestureRecognizer()
        
        private var drawingAtToolBegin: PKDrawing?
        private var eraserBefore: PKDrawing?
        private var eraserExtrasBefore: PageExtras?
        private var eraserExtrasChanged = false
        private var eraserLast: CGPoint?
        private var isErasing = false
        private var isHighlighting = false
        private var highlightPoints: [CGPoint] = []
        /// نسخة العمل أثناء المسحة: كل خطوة تمسح منها وتُصدَّر، فلا
        /// تعيد خطوة لاحقة كلمة مُسحت قبلها إن تأخر تحديث parent.extras.
        private var eraserWorkingExtras: PageExtras?
        /// إصبع المسحة نفسه؛ لمسة إصبع ثانٍ أثناءها = تمرير/تكبير لا مسح.
        private weak var eraserTouch: UITouch?
        private var eraserPendingBefore: [PKStroke] = []
        /// حروف النص ومواضعها المقاسة (ذاكرة مؤقتة تُبطل بتغيّر النص).
        private var wordRectCache: [UUID: (key: String, words: [(range: NSRange, rect: CGRect, arabic: Bool)])] = [:]
        
        private var shapeIndex: Int?
        private var shapeOriginalStroke: PKStroke?
        private var shapeOriginalBounds: CGRect = .zero
        private var shapeDrawingBefore: PKDrawing?
        
        private var pendingHandwritingStrokes: [PKStroke] = []
        private var handwritingWork: DispatchWorkItem?
        /// تحويل كلمةً كلمة بمهلة متكيفة (انظر scheduleHandwritingConversion):
        /// الحرف/الحرفان الأوّلان ينتظران أطول لأن عمر يكتب حرفاً حرفاً
        /// بفواصل قصيرة، فلا يُحوَّل كل حرف وحده قبل وصول أخيه؛ والكلمة
        /// المكتملة الملامح تُحوَّل أسرع. البدء بكلمة بعيدة أو سطر جديد
        /// يحوّل السابقة فوراً دون انتظار أصلاً.
        /// سلسلة تحويل تسلسلية: الكلمات تُدرج بترتيب كتابتها دائماً ولو
        /// تفاوت زمن تعرّف كل كلمة، ولا تحويل مكرر للضربة نفسها.
        private var conversionChain: Task<Void, Never>?
        private var queuedStrokeKeys: Set<StrokeKey> = []

        /// بصمة ضربة ثابتة عبر نسخ الرسم: تمنع التحويل المكرر، وتمنع
        /// حذف ضربة غير التي حُوّلت، وتكشف ضربة مُسحت قبل اكتمال OCR.
        struct StrokeKey: Hashable {
            let creationDate: Date
            let pointCount: Int
            let minX: Int, minY: Int, width: Int, height: Int
            init(_ stroke: PKStroke) {
                creationDate = stroke.path.creationDate
                pointCount = stroke.path.count
                let b = stroke.renderBounds
                // حدود فارغة/غير منتهية (ضربة بلا نقاط) لا تتحول إلى
                // Int(inf/NaN) فينهار التحويل كله؛ بصمة صفرية آمنة.
                func scaled(_ value: CGFloat) -> Int {
                    guard value.isFinite else { return 0 }
                    return Int(min(max((value * 10).rounded(), -1_000_000), 1_000_000))
                }
                minX = scaled(b.minX); minY = scaled(b.minY)
                width = scaled(b.width); height = scaled(b.height)
            }
        }
        
        private var saveOnlyWork: DispatchWorkItem?
        private let saveOnlyDelay: TimeInterval = 0.25
        
        var isInteracting: Bool { isErasing || isHighlighting || shapeDrawingBefore != nil }
        
        init(parent: BoardCanvasRepresentable) {
            self.parent = parent
            super.init()
        }
        
        func emit(_ drawing: PKDrawing, recordUndo: Bool = true) {
            let data = drawing.dataRepresentation()
            lastSyncedData = data
            parent.onDrawingDataChange(data, recordUndo)
        }
        
        func install(on host: BoardCanvasHostView) {
            // ممحاة عمر المربعة بالضغط المطوّل تعمل دائماً مهما كانت
            // الأداة (قلم/هايلايتر/تحديد/ماوس/لا شيء) وحتى فوق النص
            // المطبوع والمحوَّل: أولويتها مطلقة على تحديد/ترجمة الضغط
            // المطوّل. حركة سريعة قبل اكتمال الضغط تفشلها فيبقى التمرير.
            eraserPress.addTarget(self, action: #selector(handleEraser(_:)))
            eraserPress.minimumPressDuration = 0.28
            eraserPress.numberOfTouchesRequired = 1
            eraserPress.allowableMovement = 8
            eraserPress.cancelsTouchesInView = true
            eraserPress.delaysTouchesBegan = false
            eraserPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            eraserPress.delegate = self
            host.addGestureRecognizer(eraserPress)
            
            // ضغط مطوّل بالإصبع على نص مطبوع = تحديد OCR وترجمة،
            // كما في FreeNotes. الإصبع لا يرسم ولا يحرّك شيئاً آخر.
            textSelectPress.addTarget(self, action: #selector(handleTextSelectPress(_:)))
            textSelectPress.minimumPressDuration = 0.45
            textSelectPress.allowableMovement = 12
            textSelectPress.cancelsTouchesInView = true
            textSelectPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            textSelectPress.delegate = self
            // الممحاة أولاً دائماً: تحديد/ترجمة OCR لا يبدأ إلا إن فشل
            // ضغط الممحاة (سحب سريع للتمرير مثلاً).
            textSelectPress.require(toFail: eraserPress)
            host.addGestureRecognizer(textSelectPress)

            selectPress.addTarget(self, action: #selector(handleSelectPress(_:)))
            selectPress.minimumPressDuration = 0.5
            selectPress.allowableMovement = 10
            selectPress.cancelsTouchesInView = false
            selectPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            selectPress.delegate = self
            selectPress.isEnabled = false
            host.addGestureRecognizer(selectPress)
            
            selectionPan.addTarget(self, action: #selector(handleSelectionPan(_:)))
            selectionPan.maximumNumberOfTouches = 1
            selectionPan.minimumNumberOfTouches = 1
            selectionPan.cancelsTouchesInView = false
            selectionPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            selectionPan.delegate = self
            selectionPan.isEnabled = false
            host.addGestureRecognizer(selectionPan)
            
            highlighterGesture.addTarget(self, action: #selector(handleHighlighter(_:)))
            highlighterGesture.cancelsTouchesInView = false
            highlighterGesture.delegate = self
            host.addGestureRecognizer(highlighterGesture)
            
            // نقرة إصبع على خط شكل موجود تُظهر مقابضه من جديد.
            shapeTap.addTarget(self, action: #selector(handleShapeTap(_:)))
            shapeTap.cancelsTouchesInView = false
            shapeTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            shapeTap.delegate = self
            host.addGestureRecognizer(shapeTap)
            
            host.shapeHandles.onBegan = { [weak self] in self?.shapeResizeBegan() }
            host.shapeHandles.onMoved = { [weak self] handle, point in self?.shapeResizeMoved(handle, to: point) }
            host.shapeHandles.onEnded = { [weak self] in self?.shapeResizeEnded() }
            host.shapeHandles.onMoveBegan = { [weak self] in self?.shapeResizeBegan() }
            host.shapeHandles.onMoveChanged = { [weak self] delta in self?.shapeMoved(by: delta) }
            host.shapeHandles.onMoveEnded = { [weak self] in self?.shapeResizeEnded() }
            host.shapeHandles.onDelete = { [weak self] in self?.deleteSelectedShapeStroke() }
        }
        
        func syncGestures(host: BoardCanvasHostView, tool: BoardTool, fingerDrawing: Bool) {
            // الممحاة بالضغط المطوّل مفعّلة دائماً في كل الأدوات، بما
            // فيها التحديد والماوس و«لا أداة» وأثناء فتح الكيبورد
            // (inkWhileTyping يجعل الأداة الفعلية قلماً أصلاً). ما فوق
            // اللوحة من طبقات (حقل نص نشط/صور/جداول) قد يحجب اللمسة
            // قبل وصولها هنا؛ تمريرها عقد على BoardPageEditor/PageTextView.
            eraserPress.isEnabled = true
            // مغادرة القلم لا تترك ضربات معلّقة بلا تحويل، وإيقاف
            // التحويل يبقي الحبر كما هو ولا يحوّله رغماً عنه.
            if tool != .pen, parent.handwritingEnabled, !pendingHandwritingStrokes.isEmpty {
                flushHandwriting()
            } else if !parent.handwritingEnabled, !pendingHandwritingStrokes.isEmpty {
                for stroke in pendingHandwritingStrokes { queuedStrokeKeys.remove(StrokeKey(stroke)) }
                pendingHandwritingStrokes = []
                handwritingWork?.cancel()
            }
            // الضغط المطوّل لإدراج صورة أُلغي: الإدراج صار من زر الكاميرا (ضغطة مطوّلة).
            selectPress.isEnabled = false
            selectionPan.isEnabled = (tool == .select)
            // نقر شكل متحول يحدّده ويظهر زر حذفه في القلم والتحديد
            // وبلا أداة؛ الهايلايتر والماوس لهما لمستهما الخاصة.
            shapeTap.isEnabled = (!fingerDrawing && tool != .highlighter && tool != .mouse)
            highlighterGesture.isEnabled = (tool == .highlighter)
            
            var types: [NSNumber] = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            if fingerDrawing { types.append(NSNumber(value: UITouch.TouchType.direct.rawValue)) }
            highlighterGesture.allowedTouchTypes = types
        }
        
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === selectPress || other === selectPress { return true }
            guard let canvas = host?.canvasView else { return false }
            return gestureRecognizer === eraserPress && other === canvas.drawingGestureRecognizer
        }
        
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === eraserPress {
                // دائماً، حتى فوق نص مطبوع/محوَّل أو شكل محدد: الضغط
                // المطوّل لممحاة عمر أولاً. سحب الشكل بمقبضه يبدأ بحركة
                // فورية قبل اكتمال الضغط فلا يتعارض معها.
                return true
            }
            if isErasing, gestureRecognizer === selectionPan
                || gestureRecognizer === shapeTap
                || gestureRecognizer === highlighterGesture
                || gestureRecognizer === textSelectPress {
                return false
            }
            if gestureRecognizer === selectionPan || gestureRecognizer === shapeTap {
                // التحديد لخط اليد بالقلم فقط، ويبدأ حتى فوق النص المطبوع.
                return true
            }
            if gestureRecognizer === textSelectPress {
                guard let host else { return false }
                return host.hiddenTextLayer.containsLine(at: textSelectPress.location(in: host))
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === eraserPress else { return true }
            if isErasing {
                // إصبع ثانٍ أثناء المسح = تمرير/تكبير بإصبعين: ألغِ
                // المسحة واسترجع ما مُسح فيها، ودع اللمسة للتمرير.
                if touch !== eraserTouch { abortEraser() }
                return false
            }
            eraserTouch = touch
            return true
        }
        
        private func registerDrawingUndo(before: PKDrawing) {
            guard let undo = host?.canvasView.undoManager else { return }
            undo.registerUndo(withTarget: self) { target in target.restoreDrawing(before) }
        }
        
        private func restoreDrawing(_ drawing: PKDrawing) {
            guard let host else { return }
            let current = host.canvasView.drawing
            isApplyingChange = true
            host.canvasView.drawing = drawing
            lastProcessedStrokeCount = drawing.strokes.count
            isApplyingChange = false
            host.shapeHandles.hide()
            emit(drawing, recordUndo: false)
            host.canvasView.undoManager?.registerUndo(withTarget: self) { target in target.restoreDrawing(current) }
        }
        
        private func registerExtrasUndo(before: PageExtras) {
            guard let undo = host?.canvasView.undoManager else { return }
            undo.registerUndo(withTarget: self) { target in target.restoreExtras(before) }
        }
        
        private func restoreExtras(_ extras: PageExtras) {
            let current = parent.extras
            parent.onExtrasChange(extras, false)
            host?.canvasView.undoManager?.registerUndo(withTarget: self) { target in target.restoreExtras(current) }
        }
        
        @objc private func handleSelectionPan(_ gesture: UIPanGestureRecognizer) {
            guard let host else { return }
            let current = gesture.location(in: host)
            let t = gesture.translation(in: host)
            let start = CGPoint(x: current.x - t.x, y: current.y - t.y)
            switch gesture.state {
            case .began, .changed: parent.onSelectionDrag?(start, current, false)
            case .ended, .cancelled, .failed: parent.onSelectionDrag?(start, current, true)
            default: break
            }
        }
        
        @objc private func handleTextSelectPress(_ gesture: UILongPressGestureRecognizer) {
            guard let host else { return }
            let point = gesture.location(in: host)
            switch gesture.state {
            case .began:
                host.hiddenTextLayer.beginSelection(at: point)
            case .changed:
                host.hiddenTextLayer.extendSelection(to: point)
            case .ended:
                host.hiddenTextLayer.finishSelection()
            case .cancelled, .failed:
                host.hiddenTextLayer.endSelection()
            default:
                break
            }
        }

        @objc private func handleSelectPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let host else { return }
            parent.onLongPress?(gesture.location(in: host))
        }
        
        @objc private func handleEraser(_ gesture: UILongPressGestureRecognizer) {
            guard let host else { return }
            let point = gesture.location(in: host)
            
            switch gesture.state {
            case .began:
                pendingWork?.cancel()
                saveOnlyWork?.cancel()
                host.shapeHandles.hide()
                
                let canvasRecognizer = host.canvasView.drawingGestureRecognizer
                canvasRecognizer.isEnabled = false
                canvasRecognizer.isEnabled = true
                if let base = drawingAtToolBegin {
                    isApplyingChange = true
                    host.canvasView.drawing = base
                    lastProcessedStrokeCount = base.strokes.count
                    isApplyingChange = false
                }
                drawingAtToolBegin = nil
                
                // لا تحويل خط يد أثناء المسح: ضربة تُمسح الآن يجب ألا
                // تعود نصاً بعدها. يُستأنف التحويل عند انتهاء المسحة.
                handwritingWork?.cancel()
                eraserPendingBefore = pendingHandwritingStrokes
                isErasing = true
                eraserBefore = host.canvasView.drawing
                eraserExtrasBefore = parent.extras
                eraserWorkingExtras = parent.extras
                eraserExtrasChanged = false
                eraserLast = point
                host.showEraser(at: point, side: eraserSide)
                sweepEraser(to: point, from: point)
                
            case .changed:
                guard isErasing else { return }
                let previous = eraserLast ?? point
                eraserLast = point
                host.showEraser(at: point, side: eraserSide)
                sweepEraser(to: point, from: previous)
                
            case .ended, .cancelled, .failed:
                // الإخفاء قبل أي حارس: مربع الممحاة لا يبقى عالقاً
                // حتى لو وصل الانتهاء بعد إلغاء/إجهاض سابق.
                host.hideEraser()
                guard isErasing else { return }
                isErasing = false
                eraserLast = nil
                eraserTouch = nil
                let finished = host.canvasView.drawing
                let finishedData = finished.dataRepresentation()
                // تراجع واحد فقط لكل مسحة كاملة (حبر + نص + هايلايتر
                // معاً) عبر لقطة الصفحة الموحدة، لا خطوات محلية مكررة.
                if let before = eraserBefore, before.dataRepresentation() != finishedData {
                    lastProcessedStrokeCount = finished.strokes.count
                    if eraserExtrasChanged, let beforeExtras = eraserExtrasBefore,
                       parent.onPageUndoSnapshot != nil {
                        parent.onPageUndoSnapshot?(beforeExtras,
                                                   before.dataRepresentation(),
                                                   finishedData)
                        emit(finished, recordUndo: false)
                    } else {
                        if eraserExtrasChanged, let beforeExtras = eraserExtrasBefore {
                            registerExtrasUndo(before: beforeExtras)
                        }
                        emit(finished)
                    }
                } else if eraserExtrasChanged, let beforeExtras = eraserExtrasBefore {
                    if parent.onPageUndoSnapshot != nil {
                        parent.onPageUndoSnapshot?(beforeExtras, finishedData, finishedData)
                    } else {
                        registerExtrasUndo(before: beforeExtras)
                    }
                }
                eraserBefore = nil
                eraserExtrasBefore = nil
                eraserWorkingExtras = nil
                eraserExtrasChanged = false
                eraserPendingBefore = []
                if !pendingHandwritingStrokes.isEmpty { scheduleHandwritingConversion() }

            default:
                break
            }
        }
        
        /// إلغاء مسحة بدأت ثم تبين أنها تمرير بإصبعين: استرجاع الحبر
        /// والنص والهايلايتر كما كانوا قبلها، بلا خطوة تراجع.
        private func abortEraser() {
            guard isErasing, let host else { return }
            isErasing = false
            host.hideEraser()
            eraserLast = nil
            eraserTouch = nil
            if let before = eraserBefore {
                isApplyingChange = true
                host.canvasView.drawing = before
                lastProcessedStrokeCount = before.strokes.count
                isApplyingChange = false
                emit(before, recordUndo: false)
            }
            if eraserExtrasChanged, let beforeExtras = eraserExtrasBefore {
                parent.onExtrasChange(beforeExtras, false)
            }
            eraserBefore = nil
            eraserExtrasBefore = nil
            eraserWorkingExtras = nil
            eraserExtrasChanged = false
            pendingHandwritingStrokes = eraserPendingBefore
            eraserPendingBefore = []
            if !pendingHandwritingStrokes.isEmpty { scheduleHandwritingConversion() }
        }

        private var eraserSide: CGFloat {
            // حجم معقول ثابت تقريباً مهما كان عرض الهايلايتر الذي
            // يغذّيه (كان يصل ٦٠pt فيبتلع كلمات كاملة): ٢٨-٣٦pt.
            // NaN هنا كان ينتشر إلى Int(rawSteps) في sweepEraser.
            BoardSafe.finite(parent.eraserSide, fallback: 32, min: 28, max: 36)
        }
        
        private func eraserRect(at point: CGPoint) -> CGRect {
            let side = eraserSide
            return CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        }
        
        private func sweepEraser(to point: CGPoint, from previous: CGPoint) {
            guard let host else { return }
            let side = eraserSide
            let dx = point.x - previous.x
            let dy = point.y - previous.y
            let distance = hypot(dx, dy)
            // مسافة غير منتهية/عملاقة لا تصنع Int(inf) ولا ملايين
            // المستطيلات؛ سقف خطوات يكفي لأي مسحة عبر الصفحة.
            let rawSteps = distance.isFinite ? (distance / max(side / 3, 1)).rounded(.up) : 1
            let steps = min(max(1, Int(min(rawSteps, 512))), 512)
            var rects: [CGRect] = []
            rects.reserveCapacity(steps)
            for index in 1...steps {
                let t = CGFloat(index) / CGFloat(steps)
                rects.append(eraserRect(at: CGPoint(x: previous.x + dx * t, y: previous.y + dy * t)))
            }

            let (updated, changed) = StrokeEraser.erase(in: host.canvasView.drawing, along: rects)
            if changed {
                isApplyingChange = true
                host.canvasView.drawing = updated
                isApplyingChange = false
                // ضربة خط يد مُسحت قبل تحويلها تخرج من الانتظار فلا تعود نصاً.
                if !pendingHandwritingStrokes.isEmpty {
                    let alive = Set(updated.strokes.map(StrokeKey.init))
                    for stroke in pendingHandwritingStrokes where !alive.contains(StrokeKey(stroke)) {
                        queuedStrokeKeys.remove(StrokeKey(stroke))
                    }
                    pendingHandwritingStrokes.removeAll { !alive.contains(StrokeKey($0)) }
                }
            }

            // تعديل extras واحد لكل خطوة: الهايلايتر والنص المحوَّل
            // معاً من نسخة العمل نفسها فلا يلغي أحدهما الآخر.
            var extras = eraserWorkingExtras ?? parent.extras
            var extrasChanged = false
            if parent.eraseHighlighterWithEraser {
                // طرح مستطيلات دقيق: يُحذف من الهايلايتر ما تحت
                // المربع فقط، لا شريط عمودي كامل عند لمس طرفه.
                var newHighlights: [Highlight] = []
                var changedHighlights = false
                for highlight in extras.highlights {
                    var pieces = [highlight.rect]
                    for eraserRect in rects {
                        pieces = pieces.flatMap { Self.subtract(eraserRect, from: $0) }
                        if pieces.isEmpty { break }
                    }
                    if pieces == [highlight.rect] {
                        newHighlights.append(highlight)
                    } else {
                        changedHighlights = true
                        for piece in pieces where piece.width > 2 && piece.height > 2 {
                            var part = highlight
                            part.setRect(piece)
                            newHighlights.append(part)
                        }
                    }
                }
                if changedHighlights {
                    extras.highlights = newHighlights
                    extrasChanged = true
                }
            }
            if eraseConvertedWords(in: &extras, along: rects) {
                extrasChanged = true
            }
            if extrasChanged {
                eraserExtrasChanged = true
                eraserWorkingExtras = extras
                parent.onExtrasChange(extras, false)
            }
        }

        /// مستطيل ناقص مستطيل: حتى أربعة أجزاء حول التقاطع.
        private static func subtract(_ cut: CGRect, from rect: CGRect) -> [CGRect] {
            let hole = rect.intersection(cut)
            guard !hole.isNull, !hole.isEmpty else { return [rect] }
            var pieces: [CGRect] = []
            if hole.minX > rect.minX {
                pieces.append(CGRect(x: rect.minX, y: rect.minY,
                                     width: hole.minX - rect.minX, height: rect.height))
            }
            if hole.maxX < rect.maxX {
                pieces.append(CGRect(x: hole.maxX, y: rect.minY,
                                     width: rect.maxX - hole.maxX, height: rect.height))
            }
            if hole.minY > rect.minY {
                pieces.append(CGRect(x: hole.minX, y: rect.minY,
                                     width: hole.width, height: hole.minY - rect.minY))
            }
            if hole.maxY < rect.maxY {
                pieces.append(CGRect(x: hole.minX, y: hole.maxY,
                                     width: hole.width, height: rect.maxY - hole.maxY))
            }
            return pieces
        }

        /// مسح حروف النص المحوَّل/المطبوع الواقعة تحت المربع فعلاً:
        /// حرفاً حرفاً لا كلمة كاملة بلمس طرفها. الحرف يُمسح إن وقع
        /// مركزه داخل المربع أو غطّى المربع أغلبه، ويحل محله فراغ
        /// بنفس عرضه المقاس (TextFlow.eraserPlaceholder) فلا يتغير
        /// حجم الخط ولا موضع أي حرف باقٍ ولا يحدث إعادة تدفق.
        /// صندوق مستقل فرغ من الحروف يُحذف كله فلا تبقى بقايا.
        /// إطار النص وحجم خطه ومحاذاته لا تُمسّ أبداً هنا.
        private func eraseConvertedWords(in extras: inout PageExtras, along rects: [CGRect]) -> Bool {
            var anyChanged = false
            var removeIndices: [Int] = []
            for index in extras.texts.indices {
                let textItem = extras.texts[index]
                let characters = measuredCharacters(for: textItem)
                guard !characters.isEmpty else { continue }
                let hits = characters.filter { character in
                    rects.contains { eraserRect in
                        if eraserRect.contains(CGPoint(x: character.rect.midX,
                                                       y: character.rect.midY)) {
                            return true
                        }
                        let overlap = eraserRect.intersection(character.rect)
                        guard !overlap.isNull, !overlap.isEmpty else { return false }
                        return overlap.width >= character.rect.width * 0.6
                            && overlap.height >= character.rect.height * 0.6
                    }
                }
                guard !hits.isEmpty else { continue }
                var updated = textItem
                let scaledFont = textItem.font.withSize(textItem.font.pointSize * (PrintedTextOverlay.isOverlay(textItem) ? 1.5 : parent.lineSpacing) / 1.5)
                // من الأخير إلى الأول حتى لا تنزاح مجالات الحروف الباقية.
                for hit in hits.sorted(by: { $0.range.location > $1.range.location }) {
                    let placeholder = TextFlow.eraserPlaceholder(width: hit.rect.width,
                                                                 font: scaledFont,
                                                                 arabic: hit.arabic)
                    updated.text = (updated.text as NSString)
                        .replacingCharacters(in: hit.range, with: placeholder)
                    updated.styleRuns = TextStyleRun.adjusted(
                        updated.styleRuns, replacing: hit.range,
                        withLength: (placeholder as NSString).length)
                }
                let hasLetters = updated.text.unicodeScalars.contains {
                    CharacterSet.alphanumerics.contains($0)
                }
                // صندوق كلمة مستقل (ارتفاعه سطر/سطرين) فرغ: يُحذف.
                // نص الجسم الطويل يبقى ببدائله حافظاً لمواضع أسطره.
                if !hasLetters, textItem.rect.height <= PageMetrics.fontSize * parent.lineSpacing * 2.5 {
                    removeIndices.append(index)
                } else {
                    extras.texts[index] = updated
                }
                anyChanged = true
            }
            for index in removeIndices.sorted(by: >) {
                extras.texts.remove(at: index)
            }
            return anyChanged
        }

        /// مواضع حروف صندوق نص كما تُرسم فعلياً (نفس TextFlow ونفس
        /// إزاحة خط الأساس في BoardText.draw)، بإحداثيات الصفحة.
        /// الحروف وحدها (لا علامات الاتجاه/الوصل ولا بدائل الممحاة)
        /// حتى لا تُمسح البدائل نفسها فتتضخم الفراغات.
        private func measuredCharacters(for textItem: BoardText) -> [(range: NSRange, rect: CGRect, arabic: Bool)] {
            let source = textItem.text as NSString
            guard source.length > 0, textItem.rect.width > 4 else { return [] }
            let paragraphKey = textItem.paragraphStyles.map {
                "\($0.alignment?.rawValue ?? "-")/\($0.rightToLeft.map { $0 ? "rtl" : "ltr" } ?? "-")"
            }.joined(separator: ",")
            let key = "\(source.length)|\(textItem.text.hashValue)|\(textItem.rect)|\(textItem.fontSize)|\(textItem.fontName ?? "")|\(textItem.isBold)|\(textItem.isItalic)|\(parent.lineSpacing)|\(textItem.alignment.rawValue)|\(paragraphKey)"
            if let cached = wordRectCache[textItem.id], cached.key == key {
                return cached.words
            }
            // طبقة OCR الفوقية تُرسم بتباعد ١٫٥ ووسط مستطيلها
            // (PrintedTextOverlay.draw) لا بتباعد الصفحة وإزاحة
            // خط أساسها، فقياس ممحاتها يطابق رسمها.
            let isOverlay = PrintedTextOverlay.isOverlay(textItem)
            let effectiveSpacing = isOverlay ? 1.5 : parent.lineSpacing
            let styled = TextFlow.attributed(textItem.text, font: textItem.font,
                                             spacing: effectiveSpacing, color: .black,
                                             arabic: textItem.isArabic,
                                             alignment: textItem.textAlignment,
                                             paragraphStyles: textItem.paragraphStyles)
            let storage = NSTextStorage(attributedString: styled)
            let container = NSTextContainer(size: CGSize(width: textItem.rect.width,
                                                         height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            let layout = NSLayoutManager()
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            layout.ensureLayout(for: container)
            let origin = CGPoint(x: textItem.rect.minX,
                                 y: isOverlay
                                    ? textItem.rect.midY
                                        - textItem.font.pointSize * 0.75
                                    : textItem.rect.minY + TextFlow.baselineShift(font: textItem.font, spacing: parent.lineSpacing))
            let equations = TextFlow.equationRanges(in: source)
            // ارتفاع بصري للحرف أضيق من ارتفاع السطر الكامل، حتى لا
            // يمسح المرور على سطر حروفَ السطر الذي فوقه أو تحته.
            let visualHeight = max(textItem.font.pointSize * effectiveSpacing / 1.5 * 1.2, 6)
            var characters: [(range: NSRange, rect: CGRect, arabic: Bool)] = []
            for wordRange in TextFlow.wordRanges(in: source) {
                if equations.contains(where: { NSIntersectionRange($0, wordRange).length > 0 }) { continue }
                var location = wordRange.location
                while location < NSMaxRange(wordRange) {
                    let range = source.rangeOfComposedCharacterSequence(at: location)
                    location = NSMaxRange(range)
                    let piece = source.substring(with: range)
                    guard piece.unicodeScalars.contains(where: {
                        CharacterSet.alphanumerics.contains($0)
                    }) else { continue }
                    let glyphRange = layout.glyphRange(forCharacterRange: range,
                                                       actualCharacterRange: nil)
                    guard glyphRange.length > 0 else { continue }
                    var rect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
                    rect = rect.offsetBy(dx: origin.x, dy: origin.y)
                    guard rect.width > 0.5 else { continue }
                    if rect.height > visualHeight {
                        rect = CGRect(x: rect.minX, y: rect.midY - visualHeight / 2,
                                      width: rect.width, height: visualHeight)
                    }
                    let arabic = piece.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
                    characters.append((range, rect, arabic))
                }
            }
            if wordRectCache.count > 24 { wordRectCache.removeAll() }
            wordRectCache[textItem.id] = (key, characters)
            return characters
        }

        /// الهايلايتر شريط شفاف خلف النص يتبع اتجاه الحركة: تُجمع
        /// نقاط المسار، والمعاينة الحية ترسم المسار نفسه، والحفظ
        /// يحوّله مقاطع شريطية على أسطر النص. نقرة/لمسة قصيرة بلا
        /// حركة لا تصنع مربعاً أصفر (كان العرض الأدنى = الارتفاع
        /// فيولد مربع ثابت)، ولا دمج باتحاد مستطيلات يبتلع الفجوات.
        @objc private func handleHighlighter(_ gesture: ImmediateStrokeGestureRecognizer) {
            // ضغط مطوّل ثم سحب = ممحاة، لا هايلايتر يبدأ معها.
            guard let host, !isErasing else {
                isHighlighting = false
                highlightPoints = []
                host?.hideLiveHighlight()
                return
            }
            switch gesture.state {
            case .began:
                isHighlighting = true
                highlightPoints = [gesture.startPoint, gesture.currentPoint]
                host.showLiveHighlight(points: highlightPoints,
                                       width: highlightBandHeight,
                                       color: parent.highlighterColor)
            case .changed:
                isHighlighting = true
                if highlightPoints.isEmpty { highlightPoints = [gesture.startPoint] }
                if let last = highlightPoints.last,
                   hypot(gesture.currentPoint.x - last.x,
                         gesture.currentPoint.y - last.y) >= 2 {
                    highlightPoints.append(gesture.currentPoint)
                }
                host.showLiveHighlight(points: highlightPoints,
                                       width: highlightBandHeight,
                                       color: parent.highlighterColor)
            case .ended:
                isHighlighting = false
                if let last = highlightPoints.last, last != gesture.currentPoint {
                    highlightPoints.append(gesture.currentPoint)
                }
                let points = highlightPoints
                highlightPoints = []
                host.hideLiveHighlight()
                let segments = highlightSegments(points: points)
                guard !segments.isEmpty else { return }
                let before = parent.extras
                var newExtras = before
                for rect in segments {
                    newExtras.highlights.append(
                        Highlight(rawRect: rect, color: parent.highlighterColor))
                }
                registerExtrasUndo(before: before)
                parent.onExtrasChange(newExtras, true)
            case .cancelled, .failed:
                isHighlighting = false
                highlightPoints = []
                host.hideLiveHighlight()
            default:
                break
            }
        }

        /// ارتفاع شريط الهايلايتر: عرض الأداة مقيداً بحد معقول، وعلى
        /// الصفحة المسطّرة لا يتجاوز ارتفاع سطر واحد.
        private var highlightBandHeight: CGFloat {
            let safeWidth = BoardSafe.finite(parent.highlighterWidth,
                                             fallback: 18, min: 8, max: 36)
            let lined = parent.pageBackground.kind == .plain && parent.showsWritingGuides
            return max(lined ? min(safeWidth, PageMetrics.lineHeight) : safeWidth, 4)
        }

        /// مقاطع الشريط المحفوظة من مسار الحركة: النقاط تُجمَّع على
        /// سطر النص الذي تمر فوقه (أو شريط أفقي بارتفاع الأداة خارج
        /// التسطير)، وكل مجموعة مستطيل بعرض ما غطّته الحركة فعلاً
        /// على ذلك السطر وبارتفاع الشريط، خلف النص. مسار أقصر من
        /// ٨ نقاط (نقرة) لا يحفظ شيئاً.
        private func highlightSegments(points: [CGPoint]) -> [CGRect] {
            guard points.count >= 2 else { return [] }
            var pathLength: CGFloat = 0
            for i in 1..<points.count {
                pathLength += hypot(points[i].x - points[i - 1].x,
                                    points[i].y - points[i - 1].y)
            }
            guard pathLength >= 8 else { return [] }

            let pageSize = parent.pageSize
            let lined = parent.pageBackground.kind == .plain && parent.showsWritingGuides
            let area = lined ? PageMetrics.writableRect(for: pageSize, margins: parent.margins)
                             : pageSize.rect
            let height = highlightBandHeight

            // عيّنات كل ~٣ نقاط حتى لا تقفز مجموعة فوق سطر بين نقطتين.
            var samples: [CGPoint] = []
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                let steps = max(1, Int((hypot(b.x - a.x, b.y - a.y) / 3).rounded(.up)))
                for k in 0..<steps {
                    let t = CGFloat(k) / CGFloat(steps)
                    samples.append(CGPoint(x: a.x + (b.x - a.x) * t,
                                           y: a.y + (b.y - a.y) * t))
                }
            }
            if let last = points.last { samples.append(last) }

            func bandY(for y: CGFloat) -> CGFloat {
                if lined {
                    return PageMetrics.nearestLineY(for: y, pageSize: pageSize,
                                                    margins: parent.margins) - height * 0.72
                }
                return y - height / 2
            }
            func bandKey(for y: CGFloat) -> Int {
                let top = bandY(for: y)
                return Int((top / max(height, 1)).rounded())
            }

            var segments: [CGRect] = []
            var groupKey: Int?
            var groupMinX = CGFloat.greatestFiniteMagnitude
            var groupMaxX = -CGFloat.greatestFiniteMagnitude
            var groupTop: CGFloat = 0
            func flushGroup() {
                guard groupKey != nil, groupMaxX >= groupMinX else { return }
                // هامش ٢pt لطرفي الشريط: حركة عمودية عبر أسطر تحفظ
                // عموداً ضيقاً بدل لا شيء، بلا ابتلاع كلمة مجاورة.
                let rect = CGRect(x: groupMinX - 2, y: groupTop,
                                  width: groupMaxX - groupMinX + 4, height: height)
                    .intersection(area)
                if !rect.isNull, rect.width >= 4, rect.height >= 2 {
                    segments.append(rect)
                }
            }
            for sample in samples {
                guard sample.x.isFinite, sample.y.isFinite else { continue }
                let key = bandKey(for: sample.y)
                if key != groupKey {
                    flushGroup()
                    groupKey = key
                    groupMinX = sample.x
                    groupMaxX = sample.x
                    groupTop = min(max(bandY(for: sample.y), area.minY),
                                   max(area.maxY - height, area.minY))
                } else {
                    groupMinX = min(groupMinX, sample.x)
                    groupMaxX = max(groupMaxX, sample.x)
                }
            }
            flushGroup()
            return segments
        }

        @objc private func handleShapeTap(_ gesture: UITapGestureRecognizer) {
            guard let host, parent.shapeRecognitionEnabled, !isErasing else { return }
            let point = gesture.location(in: host)
            if host.shapeHandles.isOverHandle(point) { return }
            let strokes = host.canvasView.drawing.strokes
            var bestIndex: Int?
            var bestArea = CGFloat.greatestFiniteMagnitude
            for (index, stroke) in strokes.enumerated() {
                let bounds = Self.locationBounds(of: stroke)
                // أشكال فقط لا حروف: حجم معقول ونقرة قرب خطها نفسه.
                guard bounds.width >= 36, bounds.height >= 22 else { continue }
                guard bounds.insetBy(dx: -24, dy: -24).contains(point) else { continue }
                let near = Self.outlinePoints(of: stroke).contains {
                    hypot($0.x - point.x, $0.y - point.y) <= 20
                }
                guard near else { continue }
                let area = bounds.width * bounds.height
                if area <= bestArea { bestArea = area; bestIndex = index }
            }
            if let bestIndex {
                showShapeHandles(forIndex: bestIndex, in: host.canvasView.drawing)
            } else if parent.tool == .pen {
                host.shapeHandles.hide()
            }
        }
        
        private func showShapeHandles(forIndex index: Int, in drawing: PKDrawing) {
            guard let host, drawing.strokes.indices.contains(index) else { return }
            shapeIndex = index
            let stroke = drawing.strokes[index]
            let bounds = Self.locationBounds(of: stroke)
            host.shapeHandles.setOutline(Self.outlinePoints(of: stroke), in: bounds)
            host.shapeHandles.show(rect: bounds)
        }
        
        /// حذف الشكل اليدوي المتحول المحدد بزر الحذف الظاهر عند
        /// زاويته، خطوة تراجع واحدة، ودون أن يُعاد تحويله خطَّ يد.
        private func deleteSelectedShapeStroke() {
            guard let host, let index = shapeIndex else { return }
            let before = host.canvasView.drawing
            guard before.strokes.indices.contains(index) else {
                shapeIndex = nil
                host.shapeHandles.hide()
                return
            }
            let removed = before.strokes[index]
            var strokes = before.strokes
            strokes.remove(at: index)
            let finished = PKDrawing(strokes: strokes)
            pendingHandwritingStrokes.removeAll { StrokeKey($0) == StrokeKey(removed) }
            queuedStrokeKeys.remove(StrokeKey(removed))
            shapeIndex = nil
            shapeOriginalStroke = nil
            host.shapeHandles.hide()
            isApplyingChange = true
            host.canvasView.drawing = finished
            isApplyingChange = false
            lastProcessedStrokeCount = finished.strokes.count
            registerDrawingUndo(before: before)
            emit(finished)
        }

        private static func outlinePoints(of stroke: PKStroke) -> [CGPoint] {
            var result: [CGPoint] = []
            let path = stroke.path
            var previous: CGPoint?
            for i in 0..<path.count {
                let p = path[i].location.applying(stroke.transform)
                if let q = previous { result.append(CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)) }
                result.append(p)
                previous = p
            }
            return result
        }
        
        private static func locationBounds(of stroke: PKStroke) -> CGRect {
            var rect = CGRect.null
            let path = stroke.path
            for i in 0..<path.count {
                let p = path[i].location.applying(stroke.transform)
                rect = rect.union(CGRect(x: p.x, y: p.y, width: 0, height: 0))
            }
            return rect.isNull ? .zero : rect
        }
        
        private func shapeResizeBegan() {
            guard !isErasing, let host, let index = shapeIndex, host.canvasView.drawing.strokes.indices.contains(index) else { return }
            pendingWork?.cancel()
            shapeDrawingBefore = host.canvasView.drawing
            let stroke = host.canvasView.drawing.strokes[index]
            shapeOriginalStroke = stroke
            shapeOriginalBounds = Self.locationBounds(of: stroke)
        }
        
        private func shapeResizeMoved(_ handle: ShapeHandlesOverlay.Handle, to p: CGPoint) {
            guard let host, let index = shapeIndex, let original = shapeOriginalStroke else { return }
            let o = shapeOriginalBounds
            let minSide: CGFloat = 0.05
            var sx: CGFloat = 1, sy: CGFloat = 1
            var ax = o.midX, ay = o.midY
            
            func ratio(_ value: CGFloat, anchor: CGFloat, grab: CGFloat) -> CGFloat? {
                let span = grab - anchor
                guard abs(span) >= 1 else { return nil }
                return (value - anchor) / span
            }
            
            switch handle {
            case .topLeft, .topRight, .bottomLeft, .bottomRight:
                let grabX = (handle == .topLeft || handle == .bottomLeft) ? o.minX : o.maxX
                let grabY = (handle == .topLeft || handle == .topRight) ? o.minY : o.maxY
                ax = (grabX == o.minX) ? o.maxX : o.minX
                ay = (grabY == o.minY) ? o.maxY : o.minY
                let rx = ratio(p.x, anchor: ax, grab: grabX)
                let ry = ratio(p.y, anchor: ay, grab: grabY)
                let s = max(rx ?? 0, ry ?? 0)
                let proportional = (rx == nil && ry == nil) ? 1 : s
                sx = proportional; sy = proportional
            case .top:
                ay = o.maxY
                if let r = ratio(p.y, anchor: ay, grab: o.minY) { sy = r }
            case .bottom:
                ay = o.minY
                if let r = ratio(p.y, anchor: ay, grab: o.maxY) { sy = r }
            case .left:
                ax = o.maxX
                if let r = ratio(p.x, anchor: ax, grab: o.minX) { sx = r }
            case .right:
                ax = o.minX
                if let r = ratio(p.x, anchor: ax, grab: o.maxX) { sx = r }
            }
            // إحداثيات غير منتهية لا تتسرب لنقاط ضربة جديدة.
            guard o.minX.isFinite, o.minY.isFinite, o.width.isFinite, o.height.isFinite,
                  p.x.isFinite, p.y.isFinite else { return }
            sx = sx.isFinite ? min(max(sx, minSide), 40) : 1
            sy = sy.isFinite ? min(max(sy, minSide), 40) : 1
            
            let path = original.path
            var scaled: [CGPoint] = []
            scaled.reserveCapacity(path.count)
            for i in 0..<path.count {
                let loc = path[i].location.applying(original.transform)
                scaled.append(CGPoint(x: ax + (loc.x - ax) * sx, y: ay + (loc.y - ay) * sy))
            }
            let dense = Self.densify(scaled, maxSpacing: 4)

            var points: [PKStrokePoint] = []
            points.reserveCapacity(dense.count)
            // ضربة بلا نقاط: لا قالب نأخذ منه الحجم/الضغط، ولا فهرس صفر.
            guard path.count > 0 else { return }
            let template = path[0]
            for (i, location) in dense.enumerated() {
                points.append(PKStrokePoint(location: location, timeOffset: TimeInterval(i) * 0.008, size: template.size, opacity: template.opacity, force: template.force, azimuth: template.azimuth, altitude: template.altitude))
            }
            guard points.count >= 2 else { return }
            let newPath = PKStrokePath(controlPoints: points, creationDate: path.creationDate)
            let newStroke = PKStroke(ink: original.ink, path: newPath)
            
            var drawing = host.canvasView.drawing
            guard drawing.strokes.indices.contains(index) else { return }
            drawing.strokes[index] = newStroke
            isApplyingChange = true
            host.canvasView.drawing = drawing
            isApplyingChange = false
            host.canvasView.setNeedsDisplay()
            
            let corners = [CGPoint(x: o.minX, y: o.minY), CGPoint(x: o.maxX, y: o.maxY)].map {
                CGPoint(x: ax + ($0.x - ax) * sx, y: ay + ($0.y - ay) * sy)
            }
            host.shapeHandles.show(rect: CGRect(x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y), width: abs(corners[1].x - corners[0].x), height: abs(corners[1].y - corners[0].y)))
        }
        
        /// تحريك الشكل المحدد داخل حدود الورقة؛ يجوز تجاوز الهامش.
        private func shapeMoved(by delta: CGSize) {
            guard let host, let index = shapeIndex, let original = shapeOriginalStroke,
                  delta.width.isFinite, delta.height.isFinite else { return }
            let o = shapeOriginalBounds
            guard o.minX.isFinite, o.minY.isFinite, o.width.isFinite, o.height.isFinite else { return }
            let area = parent.pageSize.rect
            let dx = min(max(delta.width, area.minX - o.minX), area.maxX - o.maxX)
            let dy = min(max(delta.height, area.minY - o.minY), area.maxY - o.maxY)
            // نبني نقاطاً منقولة فعلياً (لا transform فقط) ونفرض إعادة الرسم،
            // حتى يتحرك الشكل نفسه مباشرة مع الإطار لا الإطار وحده.
            let path = original.path
            var points: [PKStrokePoint] = []
            points.reserveCapacity(path.count)
            for i in 0..<path.count {
                let point = path[i]
                let loc = point.location.applying(original.transform)
                points.append(PKStrokePoint(location: CGPoint(x: loc.x + dx, y: loc.y + dy),
                                            timeOffset: point.timeOffset, size: point.size,
                                            opacity: point.opacity, force: point.force,
                                            azimuth: point.azimuth, altitude: point.altitude))
            }
            guard points.count >= 2 else { return }
            var drawing = host.canvasView.drawing
            guard drawing.strokes.indices.contains(index) else { return }
            drawing.strokes[index] = PKStroke(ink: original.ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate))
            isApplyingChange = true
            host.canvasView.drawing = drawing
            isApplyingChange = false
            host.canvasView.setNeedsDisplay()
            host.shapeHandles.show(rect: o.offsetBy(dx: dx, dy: dy))
        }
        
        private func shapeResizeEnded() {
            guard let host else { return }
            let finished = host.canvasView.drawing
            if let before = shapeDrawingBefore, before.dataRepresentation() != finished.dataRepresentation() {
                registerDrawingUndo(before: before)
                lastProcessedStrokeCount = finished.strokes.count
                emit(finished)
            }
            shapeDrawingBefore = nil
            shapeOriginalStroke = nil
            if let index = shapeIndex, finished.strokes.indices.contains(index) {
                host.shapeHandles.show(rect: Self.locationBounds(of: finished.strokes[index]))
            }
        }
        
        private static func densify(_ points: [CGPoint], maxSpacing: CGFloat) -> [CGPoint] {
            guard points.count >= 2, maxSpacing.isFinite, maxSpacing > 0 else { return points }
            var result: [CGPoint] = [points[0]]
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                let d = hypot(b.x - a.x, b.y - a.y)
                // تكبير شكل ضخم لا يولّد ملايين النقاط ولا Int(inf).
                let rawSteps = d.isFinite ? (d / maxSpacing).rounded(.up) : 1
                let steps = min(max(Int(min(rawSteps, 1024)), 1), 1024)
                if steps > 1 {
                    for k in 1..<steps {
                        let t = CGFloat(k) / CGFloat(steps)
                        result.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                    }
                }
                result.append(b)
            }
            return result
        }
        
        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            isUsingTool = true
            drawingAtToolBegin = canvasView.drawing
            host?.shapeHandles.hide()
            shapeIndex = nil
        }
        
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            isUsingTool = false
            drawingAtToolBegin = nil
            // عند رفع القلم تُحفظ الضربة فوراً كخطوة تراجع مستقلة:
            // نقطة، ثم حرف، ثم حرف، لا كل الكتابة دفعة واحدة.
            if canvasView.drawing.strokes.count > lastProcessedStrokeCount {
                pendingWork?.cancel()
                finishLatestStroke()
            }
        }
        
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isApplyingChange, !isErasing else { return }
            // لا ننهي ضربة عادية قبل رفع القلم حتى لا تُحفظ ناقصة.
            if isUsingTool, !(parent.shapeRecognitionEnabled && !parent.handwritingEnabled) {
                return
            }
            let currentCount = canvasView.drawing.strokes.count
            
            guard currentCount > lastProcessedStrokeCount else {
                lastProcessedStrokeCount = currentCount
                scheduleSaveOnly()
                return
            }
            
            saveOnlyWork?.cancel()
            pendingWork?.cancel()
            
            let delay: TimeInterval
            if parent.shapeRecognitionEnabled, !parent.handwritingEnabled { delay = ShapeDetector.holdDuration }
            else { delay = 0.05 }
            
            let work = DispatchWorkItem { [weak self] in self?.finishLatestStroke() }
            pendingWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        
        private func scheduleSaveOnly() {
            saveOnlyWork?.cancel()
            let work = DispatchWorkItem {
                [weak self] in
                guard let self, let host = self.host, !self.isApplyingChange, !self.isErasing else { return }
                self.emit(host.canvasView.drawing, recordUndo: false)
            }
            saveOnlyWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + saveOnlyDelay, execute: work)
        }
        
        private func finishLatestStroke() {
            guard let host, !isErasing else { return }
            if isUsingTool, !(parent.shapeRecognitionEnabled && !parent.handwritingEnabled) { return }
            var drawing = host.canvasView.drawing
            let unprocessedStrokes = Array(drawing.strokes.dropFirst(
                min(lastProcessedStrokeCount, drawing.strokes.count)))
            // لا ضربات جديدة = لا عمل: إعادة النداء (رفع القلم + مؤقّت)
            // كانت تُعيد آخر ضربة للتحويل فيتكرر النص، وتُصدر تراجعاً زائداً.
            guard !unprocessedStrokes.isEmpty else { return }
            lastProcessedStrokeCount = drawing.strokes.count

            guard let latest = drawing.strokes.last else { return }

            if parent.handwritingEnabled, lastTool == .pen {
                for stroke in unprocessedStrokes {
                    // بدء كلمة بعيدة أو سطر جديد: الكلمة السابقة اكتملت،
                    // حوّلها فوراً أثناء كتابة التالية (كلمةً كلمة).
                    if !pendingHandwritingStrokes.isEmpty,
                       Self.startsNewWord(stroke, after: pendingHandwritingStrokes,
                                          rowHeight: PageMetrics.fontSize * parent.lineSpacing) {
                        flushHandwriting()
                    }
                    let key = StrokeKey(stroke)
                    if !queuedStrokeKeys.contains(key) {
                        queuedStrokeKeys.insert(key)
                        pendingHandwritingStrokes.append(stroke)
                    }
                }
                emit(drawing)
                scheduleHandwritingConversion()
                return
            }

            if parent.shapeRecognitionEnabled,
               let cleanStroke = ShapeDetector.stroke(for: ShapeDetector.detect(from: latest), ink: latest.ink, originalStroke: latest) {
                let before = drawing
                drawing.strokes.removeLast()
                drawing.strokes.append(cleanStroke)
                registerDrawingUndo(before: before)
                apply(drawing: drawing)
                showShapeHandles(forIndex: drawing.strokes.count - 1, in: drawing)
                return
            }

            emit(drawing)
        }

        // MARK: - تجميع خط اليد: سطر واحد سخي، وكلمة واحدة سخية
        //
        // القاعدة: حروف متتالية على خط أساس واحد تقريباً تبقى كلمة/سطراً
        // واحداً مهما انحرفت قليلاً صعوداً/نزولاً؛ لا سطر جديد إلا بفجوة
        // عمودية واضحة قريبة من مسافة سطر كاملة، ولا كلمة جديدة إلا
        // بفجوة أفقية أوسع بوضوح من فجوات الحروف. العتبات كلها متناسبة
        // مع ارتفاع الحروف الفعلي وتباعد الأسطر معاً، لا أرقام ضيقة ثابتة:
        // العتبة الضيقة كانت تفصل «o m a r» حرفاً حرفاً، فيفشل OCR بعضها
        // وحده ويُدرج بعضها على سطر تالٍ.

        /// ارتفاع سطر آمن من تباعد الصفحة (بيانات تالفة لا تكسر التجميع).
        private static func safeRowHeight(_ rowHeight: CGFloat) -> CGFloat {
            rowHeight.isFinite ? min(max(rowHeight, 8), 80) : PageMetrics.lineHeight
        }

        private static func median(_ values: [CGFloat], fallback: CGFloat) -> CGFloat {
            let finite = values.filter { $0.isFinite }.sorted()
            guard !finite.isEmpty else { return fallback }
            return finite[finite.count / 2]
        }

        /// نقطة/همزة صغيرة فوق الحرف أو تحته، لا حرف قائم بذاته.
        private static func isMark(_ stroke: PKStroke, rowHeight: CGFloat) -> Bool {
            let b = stroke.renderBounds
            let row = safeRowHeight(rowHeight)
            return b.height < row * 0.55 && b.width < row * 0.8
        }

        /// ضربات جسم الحروف (بلا نقاط/همزات)؛ إن كانت كلها صغيرة فهي الجسم.
        private static func mainStrokes(_ strokes: [PKStroke], rowHeight: CGFloat) -> [PKStroke] {
            let main = strokes.filter { !isMark($0, rowHeight: rowHeight) }
            return main.isEmpty ? strokes : main
        }

        /// مسافة السطر الفعلية لهذه الكتابة: الأكبر من تباعد الصفحة
        /// وارتفاع الحروف الوسيط، فالكتابة الكبيرة تُقاس بمسطرتها هي.
        private static func effectiveLineHeight(rowHeight: CGFloat, main: [PKStroke]) -> CGFloat {
            let row = safeRowHeight(rowHeight)
            let glyph = median(main.map { $0.renderBounds.height }, fallback: row)
            return max(row, min(glyph, row * 2.5))
        }

        /// هل الضربة على سطر المعلّقة نفسه؟ مركزها ضمن ٨٥٪ من مسافة
        /// سطر كاملة من مركز حروف المعلّقة الوسيط، أو تتداخل عمودياً
        /// مع شريط حروفها تداخلاً واضحاً (حرف طويل/ذو ذيل). سطر جديد
        /// بمسافة سطر كاملة: مركز بعيد ~١٠٠٪ ولا تداخل، فينفصل.
        private static func isSameLine(_ box: CGRect, main: [PKStroke], rowHeight: CGFloat) -> Bool {
            guard !main.isEmpty, box.midY.isFinite else { return true }
            let line = effectiveLineHeight(rowHeight: rowHeight, main: main)
            let centerY = median(main.map { $0.renderBounds.midY }, fallback: box.midY)
            let centerDistance = abs(box.midY - centerY)
            if centerDistance <= line * 0.85 { return true }
            let glyphHeight = median(main.map { $0.renderBounds.height }, fallback: line)
            let band = CGRect(x: 0, y: centerY - glyphHeight / 2,
                              width: 1, height: max(glyphHeight, 1))
            let overlap = min(box.maxY, band.maxY) - max(box.minY, band.minY)
            return overlap >= min(box.height, glyphHeight) * 0.45
                && centerDistance <= line * 1.15
        }

        /// فجوة فصل الكلمات: أوسع بوضوح من فجوة بين حرفين متتاليين.
        private static func wordGapThreshold(rowHeight: CGFloat, main: [PKStroke]) -> CGFloat {
            // سخية عمداً: كلمة تُكتب حرفاً حرفاً بفواصل واسعة
            // (Khairy انقسمت Khai/ry) تبقى كلمة واحدة. إلحاق كلمتين
            // متقاربتين بمجموعة واحدة أهون بكثير: OCR يقرأهما
            // بمسافة ويُدرجان معاً عند موضع حبرهما.
            let row = safeRowHeight(rowHeight)
            let glyph = median(main.map { $0.renderBounds.height }, fallback: row)
            return min(max(glyph * 2.2, row * 1.9, 30), 76)
        }

        /// هل تبدأ هذه الضربة كلمة/سطراً جديداً بعد المعلّقة فيُحوَّل ما
        /// قبلها فوراً؟ الترتيب مهم: السطر الجديد يُفحص أولاً حتى لو
        /// تداخل أفقياً مع السطر فوقه (كتابة تحت الكلمة نفسها)، والنقطة/
        /// الهمزة القريبة لا تفصل كلمتها أبداً.
        private static func startsNewWord(_ stroke: PKStroke, after pending: [PKStroke], rowHeight: CGFloat) -> Bool {
            let pendingBounds = pending.map(\.renderBounds).reduce(CGRect.null) { $0.union($1) }
            guard !pendingBounds.isNull, !pending.isEmpty else { return false }
            let box = stroke.renderBounds
            guard box.minX.isFinite, box.midY.isFinite else { return false }
            let main = mainStrokes(pending, rowHeight: rowHeight)
            let horizontalGap = max(pendingBounds.minX - box.maxX,
                                    box.minX - pendingBounds.maxX, 0)
            if isMark(stroke, rowHeight: rowHeight) {
                // نقطة/همزة قرب مدى المعلّقة: من كلمتها مهما علت/نزلت.
                let row = safeRowHeight(rowHeight)
                let centerY = median(main.map { $0.renderBounds.midY }, fallback: box.midY)
                if horizontalGap <= row * 2.5, abs(box.midY - centerY) <= row * 1.1 {
                    return false
                }
            }
            // سطر آخر بفجوة عمودية قريبة من سطر كامل: كلمة جديدة حتماً.
            if !isSameLine(box, main: main, rowHeight: rowHeight) { return true }
            // على السطر نفسه: لا فصل إلا بفجوة كلمات واسعة بوضوح.
            return horizontalGap > wordGapThreshold(rowHeight: rowHeight, main: main)
        }

        private func scheduleHandwritingConversion() {
            handwritingWork?.cancel()
            // مهلة متكيفة: بداية كلمة (ضربات قليلة/مدى ضيق) تنتظر
            // الحرف التالي بفواصل زمنية قصيرة فلا تُقطع الكلمة حرفاً
            // حرفاً؛ كلمة اتسع مداها اكتملت غالباً فتُحوَّل أسرع.
            // كلمةً كلمة تبقى: بدء كلمة بعيدة/سطر جديد يفرّغ فوراً.
            let rowHeight = Self.safeRowHeight(PageMetrics.fontSize * parent.lineSpacing)
            let bounds = pendingHandwritingStrokes.map(\.renderBounds)
                .reduce(CGRect.null) { $0.union($1) }
            let stillStarting = pendingHandwritingStrokes.count <= 4
                || bounds.isNull || bounds.width < rowHeight * 3.2
            // مهلة سخية: وقفة تفكير وسط الكلمة لا تقطعها نصفين
            // (Khai ثم ry). بدء كلمة بعيدة/سطر جديد يحوّل فوراً
            // بلا انتظار، فالمهلة لا تؤخر الكتابة المتواصلة.
            let delay: TimeInterval = stillStarting ? 2.2 : 1.6
            let work = DispatchWorkItem { [weak self] in self?.flushHandwriting() }
            handwritingWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        /// يحوّل الضربات المعلّقة الآن كلمةً كلمة بترتيب كتابتها: كل
        /// كلمة تُدرج في موضعها على سطرها ثم تُحذف ضرباتها هي فقط.
        /// كلمة فشل تعرّفها أو مُسحت ضرباتها قبل اكتماله تبقى حبراً
        /// كما هي ولا تُحذف ولا تُدرج، وبقية الكلمات تكمل.
        private func flushHandwriting() {
            handwritingWork?.cancel()
            handwritingWork = nil
            guard !pendingHandwritingStrokes.isEmpty, let host else { return }
            let strokes = pendingHandwritingStrokes
            pendingHandwritingStrokes = []
            // بلا مستقبِل للنص لا تحويل أصلاً: حذف الحبر بلا إدراج فقدان.
            guard parent.onRecognizedText != nil else {
                for stroke in strokes { queuedStrokeKeys.remove(StrokeKey(stroke)) }
                return
            }
            let language = parent.recognitionLanguage
            let rowHeight = Self.safeRowHeight(PageMetrics.fontSize * parent.lineSpacing)
            let rightToLeft = !language.lowercased().hasPrefix("en")
            let previous = conversionChain
            conversionChain = Task { @MainActor [weak self] in
                await previous?.value
                guard let self else { return }
                var convertedKeys: Set<StrokeKey> = []
                defer {
                    // مفاتيح المحوَّلة تبقى محجوزة: التراجع عن التحويل
                    // يعيد الحبر ولا يجب أن يُحوَّل وحده من جديد. الفاشلة
                    // تُحرَّر فلا تحجب أي إعادة معالجة لاحقة لها.
                    for stroke in strokes where !convertedKeys.contains(StrokeKey(stroke)) {
                        self.queuedStrokeKeys.remove(StrokeKey(stroke))
                    }
                }
                let rows = Self.wordGroups(strokes, rowHeight: rowHeight, rightToLeft: rightToLeft)
                for row in rows {
                    for word in row {
                        let done = await self.convertWord(word, in: host, language: language,
                                                          rowHeight: rowHeight,
                                                          rightToLeft: rightToLeft)
                        convertedKeys.formUnion(done)
                    }
                }
            }
        }

        /// نقطة إدراج النص المحوَّل بعقد TextInsertion: x حافة
        /// الحبر البادئة بالضبط (يساره إنجليزياً فيمتد النص يميناً،
        /// ويمينه عربياً فيمتد يساراً) بلا أي إزاحة للداخل، وy خط
        /// أساس الحبر فيجلس النص المحوَّل على خط الأساس نفسه.
        /// الصندوق المستقل هناك لا ينجذب لهامش ولا يعاد ترتيبه.
        private static func insertionPoint(for word: [PKStroke], rowHeight: CGFloat,
                                           rightToLeft: Bool) -> CGPoint {
            let bounds = word.map(\.renderBounds).reduce(CGRect.null) { $0.union($1) }
            guard !bounds.isNull, bounds.midX.isFinite, bounds.midY.isFinite else {
                return CGPoint(x: 0, y: 0)
            }
            let row = safeRowHeight(rowHeight)
            let main = mainStrokes(word, rowHeight: row)
            // خط أساس تقديري من الربع الأدنى لقواعد الحروف: ذيل حرف
            // واحد نازل (g/ج) لا يجرّ السطر كله معه.
            let bases = main.map { $0.renderBounds.maxY }.filter { $0.isFinite }.sorted()
            let baseline = bases.isEmpty ? bounds.maxY : bases[bases.count / 4]
            let x = rightToLeft ? bounds.maxX : bounds.minX
            return CGPoint(x: x, y: baseline)
        }

        /// يحوّل كلمة واحدة ويدرجها صندوقاً مستقلاً عند حبرها،
        /// ويعيد مفاتيح ضرباتها المحوَّلة. أفضل مرشح OCR يُقبل كما
        /// هو مهما هبطت ثقته، ولو حرفاً واحداً؛ لا بوابات ثقة/حجم
        /// ولا تقسيم لحروف. فشل الكلمة يبقيها حبراً بصمت تام — لا
        /// تُحذف، ولا تنبيه، ولا تسمم تجميع ما بعدها.
        @MainActor
        private func convertWord(_ word: [PKStroke], in host: BoardCanvasHostView,
                                 language: String, rowHeight: CGFloat,
                                 rightToLeft: Bool) async -> Set<StrokeKey> {
            // مُسحت/تُراجع عنها قبل التعرّف: لا إحياء لها نصاً.
            guard !word.isEmpty, strokesStillPresent(word, in: host) else { return [] }
            let result = await HandwritingRecognizer()
                .recogniseStrokes(word, language: language)
            let clean = (result?.text ?? "")
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if clean.isEmpty {
                // لا مرشح للكلمة مجتمعة: تبقى حبراً كما هي بصمت.
                // تقسيمها حروفاً منفردة كان يحوّل ry إلى peg ونحوها،
                // فالكلمة الواحدة لا تنقسم أبداً.
                return []
            }
            // قد يكون عمر مسحها أثناء التعرّف نفسه.
            guard strokesStillPresent(word, in: host),
                  let onText = parent.onRecognizedText else { return [] }
            // حافة الإدراج باتجاه النص المتعرَّف عليه نفسه لا بلغة
            // التعرّف: كلمة إنجليزية ولغة التعرّف عربية تُثبَّت عند
            // حافة حبرها اليسرى وتمتد يميناً، لا تُدفع بمقدار عرضها.
            let textRightToLeft = TextFlow.isRightToLeft(clean) ?? rightToLeft
            let point = Self.insertionPoint(for: word, rowHeight: rowHeight,
                                            rightToLeft: textRightToLeft)
            let beforeExtras = parent.extras
            let beforeDrawing = host.canvasView.drawing
            let keys = Set(word.map(StrokeKey.init))
            removeConvertedStrokes(word, in: host)
            let afterData = host.canvasView.drawing.dataRepresentation()
            if parent.onPageUndoSnapshot != nil {
                // تراجع واحد للكلمة: يعيد حبرها ويحذف نصها معاً.
                emit(host.canvasView.drawing, recordUndo: false)
                onText(clean, point)
                parent.onPageUndoSnapshot?(beforeExtras,
                                           beforeDrawing.dataRepresentation(),
                                           afterData)
            } else {
                emit(host.canvasView.drawing)
                onText(clean, point)
            }
            return keys
        }

        private func strokesStillPresent(_ word: [PKStroke], in host: BoardCanvasHostView) -> Bool {
            var alive: [StrokeKey: Int] = [:]
            for stroke in host.canvasView.drawing.strokes {
                alive[StrokeKey(stroke), default: 0] += 1
            }
            for stroke in word {
                let key = StrokeKey(stroke)
                guard let count = alive[key], count > 0 else { return false }
                alive[key] = count - 1
            }
            return true
        }

        /// يحذف ضربات الكلمة المحوَّلة بعينها (بصمةً بصمة، نسخة واحدة
        /// لكل ضربة) فلا تُحذف ضربة أخرى تشبهها أو لم تُحوَّل بعد.
        private func removeConvertedStrokes(_ word: [PKStroke], in host: BoardCanvasHostView) {
            var toRemove: [StrokeKey: Int] = [:]
            for stroke in word { toRemove[StrokeKey(stroke), default: 0] += 1 }
            var drawing = host.canvasView.drawing
            var removed = 0
            drawing.strokes.removeAll { stroke in
                let key = StrokeKey(stroke)
                guard let count = toRemove[key], count > 0 else { return false }
                toRemove[key] = count - 1
                removed += 1
                return true
            }
            guard removed > 0 else { return }
            isApplyingChange = true
            host.canvasView.drawing = drawing
            // إنقاص لا تصفير للعدّاد: ضربات كُتبت أثناء التعرّف تبقى
            // غير معالجة فتُحوَّل بدورها ولا تضيع.
            lastProcessedStrokeCount = max(0, lastProcessedStrokeCount - removed)
            isApplyingChange = false
        }

        /// يقسم الضربات إلى أسطر ثم كلمات بترتيب القراءة، بنفس عتبات
        /// startsNewWord السخية: مركز الحرف ضمن ٨٥٪ من مسافة سطر كاملة
        /// من مركز سطره الوسيط يبقيه على السطر نفسه (لا عتبة ٥٥٪
        /// الضيقة التي كانت تنزل الحرف المنحرف قليلاً سطراً جديداً)،
        /// وفجوة الكلمات أوسع بوضوح من فجوة الحروف فلا تتفتت الكلمة
        /// المكتوبة حرفاً حرفاً. المقارنة بوسيط السطر لا بحدوده
        /// المتراكمة، فلا يزحف السطر تدريجياً ليبتلع السطر الذي تحته.
        private static func wordGroups(_ strokes: [PKStroke], rowHeight: CGFloat, rightToLeft: Bool) -> [[[PKStroke]]] {
            let row = safeRowHeight(rowHeight)
            let main = strokes.filter { !isMark($0, rowHeight: row) }
            let marks = strokes.filter { isMark($0, rowHeight: row) }
            let seed = main.isEmpty ? strokes : main

            // كل سطر يحتفظ بضربات جسمه منفصلة لحساب وسيط مركزه/ارتفاعه.
            var rows: [(bounds: CGRect, body: [PKStroke], strokes: [PKStroke])] = []
            for stroke in seed.sorted(by: { $0.renderBounds.midY < $1.renderBounds.midY }) {
                let box = stroke.renderBounds
                var bestIndex: Int?
                var bestDistance = CGFloat.greatestFiniteMagnitude
                for i in rows.indices {
                    guard isSameLine(box, main: rows[i].body, rowHeight: row) else { continue }
                    let centerY = median(rows[i].body.map { $0.renderBounds.midY },
                                         fallback: box.midY)
                    let distance = abs(box.midY - centerY)
                    if distance < bestDistance {
                        bestDistance = distance
                        bestIndex = i
                    }
                }
                if let bestIndex, rows.indices.contains(bestIndex) {
                    rows[bestIndex].body.append(stroke)
                    rows[bestIndex].strokes.append(stroke)
                    rows[bestIndex].bounds = rows[bestIndex].bounds.union(box)
                } else {
                    rows.append((box, [stroke], [stroke]))
                }
            }
            // النقاط/الهمزات: أقرب سطر عمودياً ضمن مدى أفقي سخي؛
            // نقطة حرف في آخر كلمة طويلة لا تنفصل عن سطرها لفجوة أفقية.
            if !main.isEmpty {
                for mark in marks {
                    let box = mark.renderBounds
                    var best: Int?
                    var bestDistance = CGFloat.greatestFiniteMagnitude
                    for i in rows.indices {
                        let rowBox = rows[i].bounds
                        let horizontalGap = max(rowBox.minX - box.maxX,
                                                box.minX - rowBox.maxX, 0)
                        guard horizontalGap <= row * 3 else { continue }
                        let centerY = median(rows[i].body.map { $0.renderBounds.midY },
                                             fallback: box.midY)
                        let distance = abs(box.midY - centerY) + horizontalGap * 0.35
                        if distance < bestDistance {
                            bestDistance = distance
                            best = i
                        }
                    }
                    if let best, rows.indices.contains(best) {
                        rows[best].strokes.append(mark)
                        rows[best].bounds = rows[best].bounds.union(box)
                    } else {
                        rows.append((box, [mark], [mark]))
                    }
                }
            }
            rows.sort {
                median($0.body.map { $0.renderBounds.midY }, fallback: $0.bounds.midY)
                    < median($1.body.map { $0.renderBounds.midY }, fallback: $1.bounds.midY)
            }

            var result: [[[PKStroke]]] = []
            for rowGroup in rows {
                let gap = wordGapThreshold(rowHeight: row, main: rowGroup.body)
                let sorted = rowGroup.strokes.sorted { $0.renderBounds.minX < $1.renderBounds.minX }
                var words: [[PKStroke]] = []
                var current: [PKStroke] = []
                var currentBounds = CGRect.null
                for stroke in sorted {
                    let box = stroke.renderBounds
                    let horizontalGap = currentBounds.isNull ? 0 : box.minX - currentBounds.maxX
                    let overlapsX = !currentBounds.isNull
                        && box.minX < currentBounds.maxX && box.maxX > currentBounds.minX
                    if current.isEmpty || horizontalGap <= gap || overlapsX {
                        current.append(stroke)
                        currentBounds = currentBounds.isNull ? box : currentBounds.union(box)
                    } else {
                        words.append(current)
                        current = [stroke]
                        currentBounds = box
                    }
                }
                if !current.isEmpty { words.append(current) }
                if rightToLeft { words.reverse() }
                result.append(words)
            }
            return result
        }

        private func apply(drawing: PKDrawing) {
            guard let host else { return }
            isApplyingChange = true
            host.canvasView.drawing = drawing
            lastProcessedStrokeCount = drawing.strokes.count
            isApplyingChange = false
            emit(drawing)
        }
    }
}
