import SwiftUI
import UIKit

private func colorBinding(_ source: Binding<UIColor>) -> Binding<Color> {
    Binding(get: { Color(uiColor: source.wrappedValue) }, set: { source.wrappedValue = UIColor($0) })
}

struct PenSettingsView: View {
    @Binding var penColor: UIColor
    @Binding var pencilOnlyWriting: Bool
    @Binding var shapeRecognitionEnabled: Bool
    @Binding var handwritingEnabled: Bool
    @Binding var recognitionLanguage: String
    let highlighterWidthReadOnly: CGFloat
    @Binding var toolbarOrderString: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("إعدادات القلم")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 4)
            Form {
                ColorPicker("لون القلم", selection: colorBinding($penColor))
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("الكتابة بالقلم فقط", isOn: $pencilOnlyWriting)
                        .tint(PagesTheme.accent)
                    Text("الإصبع يمرّر وينقر ويسحب ويحدّد، ولا يكتب ولا يرسم ولا يظلّل أبداً. الممحاة بالضغط المطوّل تعمل بالإصبع دائماً.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Toggle("التعرف على الأشكال", isOn: $shapeRecognitionEnabled)
                    .tint(PagesTheme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("تحويل خط اليد إلى نص", isOn: $handwritingEnabled)
                        .tint(PagesTheme.accent)
                    Text("يُفتح من الضغط المطوّل على زر القلم في الشريط السفلي، والنقطة الخضراء على زر القلم تعني أنه مفعّل.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Picker("لغة التعرف", selection: $recognitionLanguage) {
                    Text("تلقائي (عربي + English)").tag("auto")
                    Text("العربية").tag("ar-SA")
                    Text("English").tag("en-US")
                }
            }
        }
        .background(PagesTheme.groupedBackground)
        .pagesBottomDone { dismiss() }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

struct HighlighterSettingsView: View {
    @Binding var highlighterColor: UIColor
    @Binding var highlighterWidth: CGFloat
    @Binding var eraseHighlighterWithEraser: Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("إعدادات الهايلايتر")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 4)
            Form {
                ColorPicker("لون التظليل", selection: colorBinding($highlighterColor))
                Slider(value: $highlighterWidth, in: 8...60)
                Toggle("مسح التظليل بالممحاة", isOn: $eraseHighlighterWithEraser)
                    .tint(PagesTheme.accent)
            }
        }
        .background(PagesTheme.groupedBackground)
        .pagesBottomDone { dismiss() }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

/// إعدادات الصفحة بلا أي زر في شريط علوي: العنوان داخل المحتوى،
/// و«تم» في الأسفل فقط، والحجم المخصص قسم داخلي، وMCP ورقة من زر داخل قسمه.
struct PageSettingsView: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    let pageIndex: Int

    @Environment(\.dismiss) private var dismiss
    @State private var showMCPSettings = false

    var body: some View {
        Group {
            if let di = session.documents.firstIndex(where: { $0.id == documentID }),
               session.documents[di].pages.indices.contains(pageIndex) {
                content(documentIndex: di)
            } else {
                VStack(spacing: 0) {
                    Text("إعدادات الصفحة")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                    Spacer()
                }
                .background(PagesTheme.groupedBackground)
                .pagesBottomDone { dismiss() }
            }
        }
        .sheet(isPresented: $showMCPSettings) {
            MCPSettingsView()
                .pagesBottomDone { showMCPSettings = false }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func content(documentIndex di: Int) -> some View {
        let page = $session.documents[di].pages[pageIndex]
        let currentSize = page.wrappedValue.pageSize
        let isLandscape = currentSize.width > currentSize.height
        let numbering = session.documents[di].pageNumbering
        let guides = page.wrappedValue.guides
        return VStack(spacing: 0) {
            Text("إعدادات الصفحة")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 4)
            Form {
                Section("حجم الورق") {
                    paperRow("Letter", size: .letter, current: currentSize)
                    paperRow("A4", size: .a4, current: currentSize)
                }
                Section("حجم مخصص") {
                    customSizeStepper("العرض", centimetres: currentSize.width / PageMetrics.pointsPerCentimetre,
                                      range: 8...100) { widthCm in
                        session.setPageSize(
                            BoardPageSize(width: widthCm * PageMetrics.pointsPerCentimetre,
                                          height: currentSize.height),
                            documentID: documentID)
                    }
                    customSizeStepper("الارتفاع", centimetres: currentSize.height / PageMetrics.pointsPerCentimetre,
                                      range: 8...150) { heightCm in
                        session.setPageSize(
                            BoardPageSize(width: currentSize.width,
                                          height: heightCm * PageMetrics.pointsPerCentimetre),
                            documentID: documentID)
                    }
                }
                Section("اتجاه المستند") {
                    orientationRow(title: "عمودي", systemImage: "rectangle.portrait",
                                   landscape: false, isLandscape: isLandscape)
                    orientationRow(title: "أفقي", systemImage: "rectangle",
                                   landscape: true, isLandscape: isLandscape)
                }
                Section("ترقيم الصفحات") {
                    Toggle("إظهار ترقيم الصفحات",
                           isOn: numberingBinding(\.isVisible, current: numbering))
                        .tint(PagesTheme.accent)
                    Picker("الصيغة",
                           selection: numberingBinding(\.format, current: numbering)) {
                        ForEach([PageNumberFormat.decimal, .lowerRoman, .upperLetter],
                                id: \.self) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .tint(PagesTheme.accent)
                    Stepper(value: numberingBinding(\.startAt, current: numbering),
                            in: 1...999) {
                        Text("البدء من: \(numbering.startAt)")
                    }
                    Toggle("إظهار على الصفحة الأولى",
                           isOn: numberingBinding(\.showsOnFirstPage, current: numbering))
                        .tint(PagesTheme.accent)
                }
                Section("خطوط الإرشاد") {
                    Toggle("خطوط إرشاد الحافة",
                           isOn: guidesBinding(\.showEdgeGuides, current: guides))
                        .tint(PagesTheme.accent)
                    Toggle("خطوط إرشاد الوسط",
                           isOn: guidesBinding(\.showCenterGuides, current: guides))
                        .tint(PagesTheme.accent)
                    Toggle("خطوط إرشاد التباعد",
                           isOn: guidesBinding(\.showSpacingGuides, current: guides))
                        .tint(PagesTheme.accent)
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
                    .tint(PagesTheme.accent)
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
                                    Image(systemName: "checkmark").foregroundStyle(PagesTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section("الربط مع Muse") {
                    Button {
                        showMCPSettings = true
                    } label: {
                        HStack {
                            Label("خادم MCP", systemImage: "network")
                                .foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: "chevron.backward")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .background(PagesTheme.groupedBackground)
        .pagesBottomDone { dismiss() }
        .onDisappear { session.scheduleSave() }
    }

    // MARK: - صفوف الاختيار

    /// اختيار Letter/A4 يحافظ على الاتجاه الحالي: تُبدَّل الأبعاد إن كان أفقياً.
    private func paperRow(_ name: String, size: BoardPageSize, current: BoardPageSize) -> some View {
        let isLandscape = current.width > current.height
        let effective = isLandscape
            ? BoardPageSize(width: size.height, height: size.width)
            : size
        let selected = abs(current.width - effective.width) < 0.6
            && abs(current.height - effective.height) < 0.6
        return Button {
            session.setPageSize(effective, documentID: documentID)
        } label: {
            HStack {
                Text(name).foregroundStyle(Color.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(PagesTheme.accent)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func orientationRow(title: String, systemImage: String,
                                landscape: Bool, isLandscape: Bool) -> some View {
        Button {
            guard landscape != isLandscape else { return }
            session.setPageOrientation(landscape: landscape, documentID: documentID)
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(Color.primary)
                Spacer()
                if landscape == isLandscape {
                    Image(systemName: "checkmark")
                        .foregroundStyle(PagesTheme.accent)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func customSizeStepper(_ name: String, centimetres: CGFloat,
                                   range: ClosedRange<CGFloat>,
                                   apply: @escaping (CGFloat) -> Void) -> some View {
        let binding = Binding<CGFloat>(
            get: { centimetres },
            set: { apply(min(max($0, range.lowerBound), range.upperBound)) }
        )
        return Stepper(value: binding, in: range, step: 0.1) {
            Text("\(name): \(centimetres, specifier: "%.1f") سم")
        }
    }

    // MARK: - روابط ترقيم الصفحات وخطوط الإرشاد (تُطبَّق فوراً)

    private func numberingBinding<Value>(
        _ keyPath: WritableKeyPath<PageNumberingSettings, Value>,
        current: PageNumberingSettings
    ) -> Binding<Value> {
        Binding(
            get: { session.document(documentID)?.pageNumbering[keyPath: keyPath]
                    ?? current[keyPath: keyPath] },
            set: { newValue in
                var updated = session.document(documentID)?.pageNumbering ?? current
                updated[keyPath: keyPath] = newValue
                session.setPageNumbering(updated, documentID: documentID)
            }
        )
    }

    private func guidesBinding(
        _ keyPath: WritableKeyPath<PageGuides, Bool>,
        current: PageGuides
    ) -> Binding<Bool> {
        Binding(
            get: { session.document(documentID)?.pages[safe: pageIndex]?.guides[keyPath: keyPath]
                    ?? current[keyPath: keyPath] },
            set: { newValue in
                var updated = session.document(documentID)?.pages[safe: pageIndex]?.guides ?? current
                updated[keyPath: keyPath] = newValue
                session.setGuides(updated, documentID: documentID)
            }
        )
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
