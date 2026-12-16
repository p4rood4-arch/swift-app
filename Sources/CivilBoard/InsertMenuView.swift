import SwiftUI
import UIKit
import PencilKit

/// لوحة الإدراج السفلية بتصميم Apple Pages: مجموعات بطاقات بيضاء مدوّرة
/// على خلفية مجمّعة، وبلا أي زر في شريط علوي؛ الإغلاق بزر «تم» في الأسفل فقط.
/// كل صف يسلّم الحدث عبر callback، والمستدعي مسؤول عن إغلاق اللوحة
/// قبل فتح أي منتقٍ أو ورقة أخرى.
struct InsertMenuView: View {
    var onShapes: () -> Void = {}
    var onTables: () -> Void = {}
    var onTemplate: (PageTemplate) -> Void = { _ in }
    var onPhotoVideo: () -> Void = {}
    var onCamera: () -> Void = {}
    var onRecordAudio: () -> Void = {}
    var onWebVideo: () -> Void = {}
    var onVideoEditor: () -> Void = {}
    var onGallery: () -> Void = {}
    var onFile: () -> Void = {}
    var onDrawing: () -> Void = {}
    var onClose: () -> Void = {}

    /// قسم «مركز المحتوى» يُفتح داخل نفس اللوحة، لا في ورقة جديدة.
    @State private var contentHubExpanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("إدراج")
                    .font(.title2.bold())
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 4)

                contentHubCard

                card {
                    row(title: "اختيار صورة أو فيديو",
                        systemImage: "photo.on.rectangle.angled",
                        action: onPhotoVideo)
                    divider
                    row(title: "التقاط صورة أو فيديو",
                        systemImage: "camera",
                        action: onCamera)
                    divider
                    row(title: "تسجيل الصوت",
                        systemImage: "mic",
                        action: onRecordAudio)
                    divider
                    row(title: "إضافة فيديو ويب",
                        systemImage: "play.rectangle",
                        action: onWebVideo)
                    divider
                    row(title: "تحرير فيديو",
                        systemImage: "scissors",
                        action: onVideoEditor)
                }

                card {
                    row(title: "إضافة معرض صور",
                        systemImage: "photo.stack",
                        action: onGallery)
                    divider
                    row(title: "اختيار ملف",
                        systemImage: "folder",
                        action: onFile)
                    divider
                    row(title: "إضافة رسم",
                        systemImage: "pencil.and.scribble",
                        action: onDrawing)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
        .background(PagesTheme.groupedBackground)
        .pagesBottomDone(title: "تم") { onClose() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: - مركز المحتوى

    private var contentHubCard: some View {
        card {
            row(title: "تصفح مركز المحتوى",
                systemImage: "rectangle.3.group",
                accessorySystemImage: contentHubExpanded ? "chevron.up" : "chevron.down") {
                withAnimation(.easeInOut(duration: 0.22)) {
                    contentHubExpanded.toggle()
                }
            }

            if contentHubExpanded {
                divider
                row(title: "أشكال",
                    systemImage: "square.on.circle",
                    indented: true,
                    action: onShapes)
                divider
                row(title: "جداول",
                    systemImage: "tablecells",
                    indented: true,
                    action: onTables)
                divider
                Text("قوالب الصفحات")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 2)
                ForEach(PageTemplate.allCases) { template in
                    row(title: template.displayName,
                        systemImage: template.systemImage,
                        indented: true) {
                        onTemplate(template)
                    }
                    if template != PageTemplate.allCases.last {
                        divider
                    }
                }
            }
        }
    }

    // MARK: - مكوّنات البطاقة والصف

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private var divider: some View {
        Divider()
            .padding(.leading, 56)
    }

    private func row(title: String,
                     systemImage: String,
                     accessorySystemImage: String? = nil,
                     indented: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(PagesTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(PagesTheme.accent.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 8))
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                if let accessorySystemImage {
                    Image(systemName: accessorySystemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.leading, indented ? 14 : 0)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

// MARK: - إضافة رسم (PencilKit)

/// لوحة رسم بسيطة: قلم وممحاة، وأزرار الإلغاء/الإدراج في الأسفل فقط.
/// عند الإدراج يُرسم الرسم على خلفية بيضاء ويُعاد كصورة عبر `onInsert`.
struct DrawingInsertView: View {
    var onInsert: (UIImage) -> Void = { _ in }
    var onCancel: () -> Void = {}

    @State private var canvasView = PKCanvasView()
    @State private var tool: DrawingInsertTool = .pen
    @State private var isDrawingEmpty = true

    var body: some View {
        VStack(spacing: 0) {
            Text("إضافة رسم")
                .font(.headline)
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

            DrawingInsertCanvas(canvasView: canvasView, tool: tool) { empty in
                isDrawingEmpty = empty
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color(uiColor: .separator), lineWidth: 0.5)
            )
            .padding(.horizontal, 16)

            // الأدوات وإلغاء/إدراج كلها في الأسفل؛ لا أزرار علوية.
            HStack(spacing: 10) {
                toolButton(title: "قلم", systemImage: "pencil.tip", selected: tool == .pen) {
                    tool = .pen
                }
                toolButton(title: "ممحاة", systemImage: "eraser", selected: tool == .eraser) {
                    tool = .eraser
                }
                Spacer(minLength: 0)
                Button("مسح الكل") {
                    canvasView.drawing = PKDrawing()
                    isDrawingEmpty = true
                }
                .font(.subheadline)
                .foregroundStyle(PagesTheme.accent)
                .disabled(isDrawingEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            HStack(spacing: 12) {
                Button(action: onCancel) {
                    Text("إلغاء")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)

                Button {
                    onInsert(renderedImage())
                } label: {
                    Text("إدراج")
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(PagesTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(isDrawingEmpty)
                .opacity(isDrawingEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
        .background(PagesTheme.groupedBackground)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func toolButton(title: String,
                            systemImage: String,
                            selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(selected ? PagesTheme.accent : PagesTheme.card,
                            in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// يرسم خطوط PencilKit على خلفية بيضاء بحجم لوحة الرسم الحالية.
    private func renderedImage() -> UIImage {
        let bounds = canvasView.bounds
        let size = bounds.width > 1 && bounds.height > 1
            ? bounds.size
            : CGSize(width: 800, height: 600)
        let rect = CGRect(origin: .zero, size: size)
        let drawingImage = canvasView.drawing.image(from: rect, scale: 2)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.white.setFill()
            UIRectFill(rect)
            drawingImage.draw(in: rect)
        }
    }
}

private enum DrawingInsertTool {
    case pen
    case eraser

    var pkTool: PKTool {
        switch self {
        case .pen:
            return PKInkingTool(.pen, color: .black, width: 4)
        case .eraser:
            return PKEraserTool(.vector)
        }
    }
}

private struct DrawingInsertCanvas: UIViewRepresentable {
    let canvasView: PKCanvasView
    let tool: DrawingInsertTool
    let onDrawingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDrawingChanged: onDrawingChanged)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        canvasView.delegate = context.coordinator
        canvasView.drawingPolicy = .anyInput
        canvasView.backgroundColor = .white
        canvasView.isOpaque = true
        canvasView.isScrollEnabled = false
        canvasView.minimumZoomScale = 1
        canvasView.maximumZoomScale = 1
        canvasView.tool = tool.pkTool
        return canvasView
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        context.coordinator.onDrawingChanged = onDrawingChanged
        uiView.tool = tool.pkTool
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var onDrawingChanged: (Bool) -> Void

        init(onDrawingChanged: @escaping (Bool) -> Void) {
            self.onDrawingChanged = onDrawingChanged
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onDrawingChanged(canvasView.drawing.strokes.isEmpty)
        }
    }
}
