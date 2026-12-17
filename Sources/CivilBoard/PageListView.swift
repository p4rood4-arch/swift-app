import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PageListDismissModifier: ViewModifier {
    let onDismiss: () -> Void
    @State private var dragOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(y: max(0, dragOffset))
            .gesture(
                DragGesture()
                    .onChanged { value in dragOffset = value.translation.height }
                    .onEnded { value in
                        if value.translation.height > 100 { onDismiss() }
                        withAnimation(.spring()) { dragOffset = 0 }
                    }
            )
    }
}

struct PageListView: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    @Binding var selectedPageIndex: Int
    @Binding var showDeletedPages: Bool
    let onClose: () -> Void

    @State private var showTemplates = false
    /// الصفحة المنتظرة تأكيد حذفها نهائياً من السلة.
    @State private var pendingPermanentDelete: TrashedPage?
    /// الصفحة المضغوطة مطوّلاً: تفتح ورقة سفلية بخياراتها
    /// واستيراد PDF بعدها.
    @State private var actionTarget: PageActionTarget?
    /// لحظة نجاح الضغط المطوّل: تُكبح نقرة الإفلات التي تليه
    /// حتى لا تُفتح الصفحة فوق الورقة.
    @State private var longPressAt: Date?
    /// نفس مدير تراجع المحرر: تراجع الاستيراد خطوة واحدة عليه.
    @Environment(\.undoManager) private var undoManager

    private var document: BoardDocument? {
        session.document(documentID)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 140, maximum: 140), spacing: 24)
    ]

    var body: some View {
        ZStack {
            PagesTheme.groupedBackground.ignoresSafeArea()

            if let document {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        if showDeletedPages {
                            if document.trashedPages.isEmpty {
                                Text("لا توجد صفحات محذوفة")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 50)
                            } else {
                                ForEach(document.trashedPages) { item in
                                    trashedPageCell(item)
                                }
                            }
                        } else {
                            ForEach(document.pages.indices, id: \.self) { index in
                                pageCell(page: document.pages[index], index: index, isDeleted: false)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        // نقرة إفلات الضغط المطوّل لا تفتح الصفحة.
                                        if let longPressAt,
                                           Date().timeIntervalSince(longPressAt) < 0.6 {
                                            self.longPressAt = nil
                                            return
                                        }
                                        longPressAt = nil
                                        selectedPageIndex = index
                                        onClose()
                                    }
                                    .onLongPressGesture(minimumDuration: 0.45) {
                                        longPressAt = Date()
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        actionTarget = PageActionTarget(index: index)
                                    }
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .modifier(PageListDismissModifier { onClose() })
        .sheet(item: $actionTarget) { target in
            PageActionsSheet(
                session: session,
                documentID: documentID,
                pageIndex: target.index,
                pageCount: document?.pages.count ?? 1,
                undoManager: undoManager,
                onOpen: {
                    selectedPageIndex = target.index
                    onClose()
                },
                onDuplicate: { duplicatePage(at: target.index) },
                onAddAfter: { addPage(after: target.index) },
                onTemplate: {
                    selectedPageIndex = target.index
                    // قالب بعد إغلاق ورقة الخيارات حتى لا تتنافس ورقتان.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showTemplates = true
                    }
                },
                onDelete: { deletePage(at: target.index) },
                onImported: { firstInsertedIndex in
                    selectedPageIndex = firstInsertedIndex
                    onClose()
                }
            )
        }
        .sheet(isPresented: $showTemplates) {
            TemplatePickerView { template in
                showTemplates = false
                let newIndex = session.addPage(to: documentID, after: selectedPageIndex, page: template.makePage())
                selectedPageIndex = newIndex
                onClose()
            }
        }
        .alert(item: $pendingPermanentDelete) { item in
            Alert(
                title: Text("حذف نهائي؟"),
                message: Text("ستُحذف الصفحة التي كانت رقم \(item.originalIndex + 1) نهائياً ولا يمكن استرجاعها بعد ذلك."),
                primaryButton: .destructive(Text("حذف نهائي")) {
                    session.permanentlyDeleteTrashedPage(documentID: documentID, trashedPageID: item.id)
                },
                secondaryButton: .cancel(Text("إلغاء"))
            )
        }
    }

    /// بطاقة صفحة في السلة: أزرار ظاهرة تحت البطاقة (لا قائمة سياق
    /// فقط ولا أي زر علوي) بألوان Pages.
    private func trashedPageCell(_ item: TrashedPage) -> some View {
        VStack(spacing: 8) {
            pageCell(page: item.page, index: item.originalIndex, isDeleted: true)

            Text("حُذفت \(item.deletedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button {
                restorePage(item)
            } label: {
                Label("استرجاع", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 140, height: 36)
                    .background(PagesTheme.accent, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                pendingPermanentDelete = item
            } label: {
                Label("حذف نهائي", systemImage: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.red)
                    .frame(width: 140, height: 36)
                    .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    /// مصغّرة حبر مخزّنة بمفتاح محتوى الرسم: كانت تُرسم scale 3
    /// (~١٧٨٥×٢٥٢٦) عند كل إعادة بناء خلية على الخيط الرئيسي.
    /// العرض ١٤٠×١٨٠ فقط، فscale 1 أوضح من الشاشة أصلاً.
    private func drawingThumbnail(for page: BoardPageData) -> UIImage {
        let key = "page-thumb-\(page.id.uuidString)-\(page.drawingData.cheapKey)"
            + "-\(Int(page.pageSize.width))x\(Int(page.pageSize.height))"
        return RenderCache.shared.image(key) {
            page.drawing.image(from: page.pageSize.rect, scale: 1)
        } ?? UIImage()
    }

    private func pageCell(page: BoardPageData, index: Int, isDeleted: Bool) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Color.white
                if let bg = page.background.image {
                    Image(uiImage: bg).resizable().scaledToFill()
                }
                Image(uiImage: drawingThumbnail(for: page))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
            .frame(width: 140, height: 180)
            .overlay(Rectangle().stroke(Color.black.opacity(0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 2)

            Text(isDeleted ? "كانت صفحة \(index + 1)" : "صفحة \(index + 1)")
                .font(.system(size: 14))
                .foregroundStyle(isDeleted ? .secondary : .primary)
        }
    }

    private func addPage(after index: Int) {
        let newIndex = session.addPage(to: documentID, after: index)
        selectedPageIndex = newIndex
    }

    private func duplicatePage(at index: Int) {
        guard let document = session.document(documentID), document.pages.indices.contains(index) else { return }
        let originalPage = document.pages[index]
        let newIndex = session.addPage(to: documentID, after: index, page: originalPage)
        selectedPageIndex = newIndex
    }

    private func deletePage(at index: Int) {
        // النقل إلى السلة المحفوظة داخل المستند؛ آخر صفحة لا تُحذف.
        selectedPageIndex = session.deletePageToTrash(documentID: documentID, index: index)
    }

    private func restorePage(_ item: TrashedPage) {
        // ترجع لموضعها الأصلي (أو أقرب صالح) ويصير هو المحدد،
        // وتبقى واجهة السلة مفتوحة لاسترجاع المزيد إن أراد.
        if let restoredIndex = session.restorePage(documentID: documentID, trashedPageID: item.id) {
            selectedPageIndex = restoredIndex
        }
    }
}

// MARK: - Share sheet
struct PageListShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - ورقة خيارات الصفحة (ضغط مطوّل)

/// هدف ورقة الخيارات: فهرس الصفحة المضغوطة مطوّلاً.
struct PageActionTarget: Identifiable {
    let index: Int
    var id: Int { index }
}

/// ورقة سفلية أنيقة تفتح بالضغط المطوّل على مصغّرة صفحة:
/// خيارات الصفحة القائمة نفسها، وفوقها استيراد PDF بعد هذه
/// الصفحة لدمج ملف أو عدة ملفات في المستند. التقدم والحالة
/// داخل الورقة نفسها بلا تنبيه منبثق، وكل الأزرار في الأسفل.
private struct PageActionsSheet: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    let pageIndex: Int
    let pageCount: Int
    let undoManager: UndoManager?
    let onOpen: () -> Void
    let onDuplicate: () -> Void
    let onAddAfter: () -> Void
    let onTemplate: () -> Void
    let onDelete: () -> Void
    /// أول صفحة مستوردة: الأب يحددها ويغلق قائمة الصفحات.
    let onImported: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var phase: Phase = .menu
    @State private var isCancelling = false
    @State private var importTask: Task<Void, Never>?

    private enum Phase {
        case menu
        case importing(current: Int, total: Int, fileName: String)
        case finished(EditorSession.PDFInsertionResult)
    }

    private var isImporting: Bool {
        if case .importing = phase { return true }
        return false
    }

    var body: some View {
        ZStack {
            PagesTheme.groupedBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: PagesTheme.spacingL) {
                    header

                    switch phase {
                    case .menu:
                        importCard
                        optionsCard
                    case .importing(let current, let total, let fileName):
                        importingCard(current: current, total: total, fileName: fileName)
                    case .finished(let result):
                        finishedCard(result)
                    }
                }
                .padding(PagesTheme.spacingXL)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isImporting)
        .environment(\.layoutDirection, .rightToLeft)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.pdf],
                      allowsMultipleSelection: true) { result in
            handleImporterResult(result)
        }
        .onDisappear {
            // إغلاق الورقة أثناء الاستيراد إلغاء له: لا إدراج
            // صامت بلا حالة يراها عمر.
            if isImporting { importTask?.cancel() }
        }
    }

    // MARK: رأس الورقة (بلا أي زر علوي)

    private var header: some View {
        HStack(spacing: PagesTheme.spacingM) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(PagesTheme.accent)
                .frame(width: 48, height: 48)
                .background(PagesTheme.accentSoft,
                            in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("صفحة \(pageIndex + 1)")
                    .font(.headline)
                Text("من \(pageCount) صفحة في هذا المستند")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    // MARK: بطاقة الاستيراد

    private var importCard: some View {
        Button {
            showImporter = true
        } label: {
            HStack(spacing: PagesTheme.spacingM) {
                Image(systemName: "square.and.arrow.down.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .background(PagesTheme.accent, in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text("استيراد PDF بعد هذه الصفحة")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("اختر ملفاً أو عدة ملفات من جهازك، وتُدرج كل صفحاتها مباشرة بعد صفحة \(pageIndex + 1) وبالترتيب، لدمجها في هذا المستند.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(PagesTheme.spacingL)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PagesTheme.accentSoft,
                        in: RoundedRectangle(cornerRadius: PagesTheme.radiusLarge, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PagesTheme.radiusLarge, style: .continuous)
                    .stroke(PagesTheme.accent.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: خيارات الصفحة القائمة

    private var optionsCard: some View {
        VStack(spacing: 0) {
            optionRow(title: "فتح الصفحة", systemImage: "doc.text") {
                dismiss()
                onOpen()
            }
            optionDivider
            optionRow(title: "تكرار", systemImage: "doc.on.doc") {
                dismiss()
                onDuplicate()
            }
            optionDivider
            optionRow(title: "إضافة صفحة بعدها", systemImage: "plus.rectangle.portrait") {
                dismiss()
                onAddAfter()
            }
            optionDivider
            optionRow(title: "صفحة من قالب…", systemImage: "rectangle.stack.badge.plus") {
                dismiss()
                onTemplate()
            }
            optionDivider
            optionRow(title: pageCount > 1 ? "حذف الصفحة" : "لا يمكن حذف آخر صفحة",
                      systemImage: "trash",
                      tint: .red, titleTint: .red,
                      disabled: pageCount <= 1) {
                dismiss()
                onDelete()
            }
        }
        .pagesCard()
    }

    private var optionDivider: some View {
        Divider().padding(.leading, 52)
    }

    private func optionRow(title: String, systemImage: String,
                           tint: Color = PagesTheme.accent,
                           titleTint: Color = .primary,
                           disabled: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: PagesTheme.spacingM) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 28)
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(titleTint)
                Spacer()
            }
            .padding(.horizontal, PagesTheme.spacingL)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    // MARK: حالة الاستيراد داخل الورقة

    private func importingCard(current: Int, total: Int, fileName: String) -> some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingM) {
            HStack(spacing: PagesTheme.spacingM) {
                ProgressView()
                    .tint(PagesTheme.accent)
                Text(isCancelling
                     ? "جارٍ الإلغاء…"
                     : "جارٍ استيراد الملف \(current) من \(total)")
                    .font(.headline)
            }

            ProgressView(value: Double(max(current - 1, 0)), total: Double(max(total, 1)))
                .tint(PagesTheme.accent)

            Text(fileName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(isCancelling
                 ? "سيتوقف الاستيراد بعد انتهاء تصيير الملف الحالي، ولن يتغيّر المستند."
                 : "تُصيَّر الصفحات في الخلفية، ولن يتغيّر المستند حتى يكتمل الاستيراد كله ثم تُدرج الصفحات دفعة واحدة.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(PagesTheme.spacingL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pagesCard()
    }

    private func finishedCard(_ result: EditorSession.PDFInsertionResult) -> some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingM) {
            HStack(spacing: PagesTheme.spacingM) {
                Image(systemName: finishedIcon(result))
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(finishedTint(result))
                Text(finishedTitle(result))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(Array(result.failures.enumerated()), id: \.offset) { _, failure in
                statusLine(systemImage: "exclamationmark.triangle.fill", tint: .orange,
                           text: "تعذّر استيراد «\(failure.fileName)»: \(failure.reason).")
            }
            ForEach(Array(result.truncatedFileNames.enumerated()), id: \.offset) { _, name in
                statusLine(systemImage: "scissors", tint: .orange,
                           text: "أُدرجت أول صفحات «\(name)» فقط لبلوغ حد الصفحات.")
            }
            if result.insertedPageCount > 0, undoManager != nil {
                statusLine(systemImage: "arrow.uturn.backward", tint: .secondary,
                           text: "التراجع مرة واحدة من شريط المحرر السفلي يزيل الصفحات المستوردة كلها.")
            }
        }
        .padding(PagesTheme.spacingL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pagesCard()
    }

    private func statusLine(systemImage: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: PagesTheme.spacingS) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func finishedIcon(_ result: EditorSession.PDFInsertionResult) -> String {
        if result.cancelled { return "xmark.circle.fill" }
        if result.insertedPageCount == 0 { return "exclamationmark.triangle.fill" }
        return result.failures.isEmpty && result.truncatedFileNames.isEmpty
            ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
    }

    private func finishedTint(_ result: EditorSession.PDFInsertionResult) -> Color {
        if result.cancelled { return .secondary }
        if result.insertedPageCount == 0 { return .orange }
        return result.failures.isEmpty && result.truncatedFileNames.isEmpty
            ? PagesTheme.success : .orange
    }

    private func finishedTitle(_ result: EditorSession.PDFInsertionResult) -> String {
        if result.cancelled {
            return "أُلغي الاستيراد، ولم يتغيّر المستند."
        }
        if result.insertedPageCount == 0 {
            return "لم تُدرج أي صفحة، ولم يتغيّر المستند."
        }
        return "أُدرجت \(result.insertedPageCount) صفحة من \(result.importedFileCount) ملف مباشرة بعد صفحة \(pageIndex + 1)."
    }

    // MARK: أزرار سفلية فقط

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 10) {
            switch phase {
            case .menu:
                secondaryBottomButton(title: "إلغاء") { dismiss() }
            case .importing:
                secondaryBottomButton(title: "إلغاء الاستيراد", tint: .red) {
                    isCancelling = true
                    importTask?.cancel()
                }
                .disabled(isCancelling)
                .opacity(isCancelling ? 0.45 : 1)
            case .finished(let result):
                if let firstInsertedIndex = result.firstInsertedIndex {
                    primaryBottomButton(title: "فتح أول صفحة مستوردة") {
                        dismiss()
                        onImported(firstInsertedIndex)
                    }
                    secondaryBottomButton(title: "البقاء في قائمة الصفحات") { dismiss() }
                } else {
                    primaryBottomButton(title: "اختيار ملفات PDF") {
                        phase = .menu
                        showImporter = true
                    }
                    secondaryBottomButton(title: "إغلاق") { dismiss() }
                }
            }
        }
        .padding(.horizontal, PagesTheme.spacingL)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(PagesTheme.groupedBackground)
    }

    private func primaryBottomButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(PagesTheme.accent,
                            in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
                .shadow(color: PagesTheme.accent.opacity(0.28), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
    }

    private func secondaryBottomButton(title: String, tint: Color = .primary,
                                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(PagesTheme.card,
                            in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous)
                        .stroke(PagesTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: تشغيل الاستيراد

    private func handleImporterResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            startImport(urls)
        case .failure(let error):
            // إلغاء الاختيار من منتقي الملفات ليس خطأ: نبقى في القائمة.
            if (error as? CocoaError)?.code == .userCancelled { return }
            var failure = EditorSession.PDFInsertionResult()
            failure.failures = [EditorSession.PDFInsertionFailure(
                fileName: "الملفات المختارة", reason: error.localizedDescription)]
            phase = .finished(failure)
        }
    }

    private func startImport(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isCancelling = false
        phase = .importing(current: 1, total: urls.count,
                            fileName: urls[0].lastPathComponent)
        importTask = Task { @MainActor in
            let result = await session.importPDFsAfterPage(
                urls: urls,
                documentID: documentID,
                after: pageIndex,
                undoManager: undoManager
            ) { current, total, fileName in
                phase = .importing(current: current, total: total, fileName: fileName)
            }
            isCancelling = false
            phase = .finished(result)
        }
    }
}
