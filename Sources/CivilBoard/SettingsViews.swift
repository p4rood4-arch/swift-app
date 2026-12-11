import SwiftUI
import UIKit

private func colorBinding(_ source: Binding<UIColor>) -> Binding<Color> {
    Binding(get: { Color(uiColor: source.wrappedValue) }, set: { source.wrappedValue = UIColor($0) })
}

struct PenSettingsView: View {
    @Binding var penColor: UIColor
    @Binding var fingerDrawing: Bool
    @Binding var shapeRecognitionEnabled: Bool
    @Binding var handwritingEnabled: Bool
    @Binding var recognitionLanguage: String
    let highlighterWidthReadOnly: CGFloat
    @Binding var toolbarOrderString: String

    var body: some View {
        Form {
            ColorPicker("لون القلم", selection: colorBinding($penColor))
            Toggle("الرسم بالإصبع", isOn: $fingerDrawing)
            Toggle("التعرف على الأشكال", isOn: $shapeRecognitionEnabled)
            Toggle("تحويل خط اليد", isOn: $handwritingEnabled)
            Picker("لغة التعرف", selection: $recognitionLanguage) {
                Text("تلقائي (عربي + English)").tag("auto")
                Text("العربية").tag("ar-SA")
                Text("English").tag("en-US")
            }
        }
    }
}

struct HighlighterSettingsView: View {
    @Binding var highlighterColor: UIColor
    @Binding var highlighterWidth: CGFloat
    @Binding var eraseHighlighterWithEraser: Bool

    var body: some View {
        Form {
            ColorPicker("لون التظليل", selection: colorBinding($highlighterColor))
            Slider(value: $highlighterWidth, in: 8...60)
            Toggle("مسح التظليل بالممحاة", isOn: $eraseHighlighterWithEraser)
        }
    }
}

struct PageSettingsView: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    let pageIndex: Int

    var body: some View {
        NavigationStack {
            if let di = session.documents.firstIndex(where: { $0.id == documentID }),
               session.documents[di].pages.indices.contains(pageIndex) {
                let page = $session.documents[di].pages[pageIndex]
                let currentSize = page.wrappedValue.pageSize
                Form {
                    Section("حجم الورق") {
                        paperRow("Letter", size: .letter, current: currentSize)
                        paperRow("A4", size: .a4, current: currentSize)
                        NavigationLink {
                            CustomPageSizeView(session: session, documentID: documentID, initial: currentSize)
                        } label: {
                            Text("حجم مخصص")
                        }
                    }
                    Section("الربط مع Muse") {
                        NavigationLink {
                            MCPSettingsView()
                        } label: {
                            Label("خادم MCP", systemImage: "network")
                        }
                    }
                    Section("الهوامش (خاصة بهذا الملف)") {
                        margin("الأعلى", page.wrappedValue.margins.top) { $0.top = $1 }
                        margin("الأسفل", page.wrappedValue.margins.bottom) { $0.bottom = $1 }
                        margin("اليمين", page.wrappedValue.margins.right) { $0.right = $1 }
                        margin("اليسار", page.wrappedValue.margins.left) { $0.left = $1 }
                    }
                    Stepper("تباعد الأسطر: \(page.wrappedValue.lineSpacing, specifier: "%.2f")",
                            value: page.lineSpacing, in: 1...3, step: 0.25)
                    Toggle("إظهار خطوط الكتابة", isOn: page.showsWritingGuides)
                    Section("قالب الصفحة") {
                        ForEach(PageTemplate.allCases) { template in
                            Button {
                                session.applyTemplate(template, documentID: documentID, pageIndex: pageIndex)
                            } label: {
                                HStack {
                                    Label(template.displayName, systemImage: template.systemImage)
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if page.wrappedValue.template == template {
                                        Image(systemName: "checkmark").foregroundStyle(Color.orange)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .navigationTitle("إعدادات الصفحة")
                .navigationBarTitleDisplayMode(.inline)
                .onDisappear { session.scheduleSave() }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func paperRow(_ name: String, size: BoardPageSize, current: BoardPageSize) -> some View {
        let selected = abs(current.width - size.width) < 0.6 && abs(current.height - size.height) < 0.6
        return Button {
            session.setPageSize(size, documentID: documentID)
        } label: {
            HStack {
                Text(name).foregroundStyle(Color.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.orange).font(.system(size: 17, weight: .semibold)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func margin(_ name: String, _ value: CGFloat, set: @escaping (inout PageMargins, CGFloat) -> Void) -> some View {
        let binding = Binding<CGFloat>(
            get: { value },
            set: { newValue in
                guard let page = session.document(documentID)?.pages[safe: pageIndex] else { return }
                var margins = page.margins
                set(&margins, newValue)
                session.setMargins(margins, documentID: documentID)
            }
        )
        return Stepper("\(name): \(value / PageMetrics.pointsPerCentimetre, specifier: "%.2f") سم",
                       value: binding, in: 0...(6 * PageMetrics.pointsPerCentimetre), step: 0.25 * PageMetrics.pointsPerCentimetre)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

struct CustomPageSizeView: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    @State private var widthCm: CGFloat
    @State private var heightCm: CGFloat

    init(session: EditorSession, documentID: UUID, initial: BoardPageSize) {
        self.session = session
        self.documentID = documentID
        _widthCm = State(initialValue: (initial.width / PageMetrics.pointsPerCentimetre * 10).rounded() / 10)
        _heightCm = State(initialValue: (initial.height / PageMetrics.pointsPerCentimetre * 10).rounded() / 10)
    }

    var body: some View {
        Form {
            Section("الأبعاد") {
                Stepper("العرض: \(widthCm, specifier: "%.1f") سم", value: $widthCm, in: 8...100, step: 0.1)
                Stepper("الارتفاع: \(heightCm, specifier: "%.1f") سم", value: $heightCm, in: 8...150, step: 0.1)
            }
            Section {
                Button("تدوير (تبديل العرض والارتفاع)") {
                    let oldWidth = widthCm
                    widthCm = heightCm
                    heightCm = oldWidth
                }
            }
        }
        .navigationTitle("حجم مخصص")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: widthCm) { _, _ in apply() }
        .onChange(of: heightCm) { _, _ in apply() }
    }

    private func apply() {
        let size = BoardPageSize(width: widthCm * PageMetrics.pointsPerCentimetre, height: heightCm * PageMetrics.pointsPerCentimetre)
        session.setPageSize(size, documentID: documentID)
    }
}
