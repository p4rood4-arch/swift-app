import PDFKit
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
        case importing(PDFImportProgress)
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
                    case .importing(let progress):
                        importingCard(progress)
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

    private func importingCard(_ progress: PDFImportProgress) -> some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingM) {
            HStack(spacing: PagesTheme.spacingM) {
                ProgressView()
                    .tint(PagesTheme.accent)
                Text(importingTitle(progress))
                    .font(.headline)
            }

            ProgressView(value: Double(progress.barDone),
                         total: Double(max(progress.barTotal, 1)))
                .tint(PagesTheme.accent)

            if progress.pageTotal > 0 {
                Text(progress.preparing
                     ? "صفحة \(progress.pageCurrent) من \(progress.pageTotal) في هذا الملف، وجُهّزت \(progress.pagesDone) من \(progress.pagesTotal) صفحة"
                     : "صفحة \(progress.pageCurrent) من \(progress.pageTotal) في هذا الملف، واكتمل تصيير \(progress.pagesDone) من \(progress.pagesTotal) صفحة")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(progress.fileName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(isCancelling
                 ? "سيتوقف الاستيراد بعد إنهاء تصيير الصفحة الحالية فقط، ولن يتغيّر المستند."
                 : "تُصيَّر الصفحات صفحةً صفحة في الخلفية، والإلغاء يوقف العمل عند الصفحة الحالية لا عند نهاية الملف. ولن يتغيّر المستند حتى يكتمل الاستيراد كله ثم تُدرج الصفحات دفعة واحدة.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(PagesTheme.spacingL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pagesCard()
    }

    private func importingTitle(_ progress: PDFImportProgress) -> String {
        if isCancelling { return "جارٍ الإلغاء…" }
        if progress.pageTotal == 0 { return "جارٍ فحص الملفات…" }
        return progress.preparing
            ? "جارٍ تجهيز الملف \(progress.fileCurrent) من \(progress.fileTotal)"
            : "جارٍ استيراد الملف \(progress.fileCurrent) من \(progress.fileTotal)"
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

    /// الاستيراد على مستوى الصفحة: يُقسَّم كل ملف أولاً إلى
    /// ملفات مؤقتة من صفحة واحدة، ثم تُمرَّر كلها في استدعاء
    /// إدراج واحد للجلسة. هكذا يصل التقدم صفحةً صفحة، ويُفحص
    /// الإلغاء بين الصفحات فيوقف تصيير الملف الحالي عند صفحته
    /// الجارية بدل انتظار نهايته، ويبقى الإدراج ذرّياً كما هو:
    /// لا تُدرج أي صفحة حتى تكتمل العملية كلها، والتراجع خطوة
    /// واحدة. الملفات المؤقتة تُحذف في كل المسارات.
    private func startImport(_ urls: [URL]) {
        guard !urls.isEmpty, !isImporting else { return }
        isCancelling = false
        phase = .importing(PDFImportProgress(
            fileCurrent: 1, fileTotal: urls.count,
            fileName: urls[0].lastPathComponent,
            pageCurrent: 0, pageTotal: 0,
            pagesDone: 0, pagesTotal: 0,
            barDone: 0, barTotal: 1, preparing: true))
        importTask = Task { @MainActor in
            guard let document = session.document(documentID),
                  document.pages.indices.contains(pageIndex) else {
                var result = EditorSession.PDFInsertionResult()
                result.failures = urls.map {
                    EditorSession.PDFInsertionFailure(
                        fileName: PDFImportPreparer.displayName(for: $0),
                        reason: "المستند غير متاح")
                }
                isCancelling = false
                phase = .finished(result)
                return
            }

            let preparation = await PDFImportPreparer.prepare(urls: urls) { progress in
                if isImporting { phase = .importing(progress) }
            }
            defer { PDFImportPreparer.cleanUp(preparation) }

            if preparation.cancelled || Task.isCancelled {
                var result = EditorSession.PDFInsertionResult()
                result.cancelled = true
                isCancelling = false
                phase = .finished(result)
                return
            }

            guard !preparation.pageURLs.isEmpty else {
                var result = EditorSession.PDFInsertionResult()
                result.failures = preparation.failures.map(\.failure)
                isCancelling = false
                phase = .finished(result)
                return
            }

            let refs = preparation.pageRefs
            let sessionResult = await session.importPDFsAfterPage(
                urls: preparation.pageURLs,
                documentID: documentID,
                after: pageIndex,
                undoManager: undoManager
            ) { current, _, _ in
                guard refs.indices.contains(current - 1) else { return }
                let ref = refs[current - 1]
                phase = .importing(PDFImportProgress(
                    fileCurrent: ref.fileIndex + 1, fileTotal: urls.count,
                    fileName: ref.fileName,
                    pageCurrent: ref.pageIndex + 1, pageTotal: ref.pageTotal,
                    pagesDone: current - 1, pagesTotal: refs.count,
                    barDone: refs.count + current - 1,
                    barTotal: 2 * refs.count, preparing: false))
            }
            isCancelling = false
            phase = .finished(mergedResult(sessionResult, preparation: preparation))
        }
    }

    /// يعيد نتيجة الجلسة (المحسوبة على ملفات الصفحة الواحدة
    /// المؤقتة) إلى مستوى الملفات الأصلية: فشل صفحة منفردة
    /// يُتخطى كما كان داخل الملف الواحد، ولا يُبلَّغ عن ملف إلا
    /// إن فشلت صفحاته كلها، والاقتطاع يُذكر مرة واحدة لكل ملف،
    /// وعدد الملفات المستوردة هو الملفات التي أسهمت بصفحة
    /// مدرجة فعلاً. الإلغاء لا يُدرج شيئاً مهما صُيّر قبله.
    private func mergedResult(
        _ sessionResult: EditorSession.PDFInsertionResult,
        preparation: PDFImportPreparation
    ) -> EditorSession.PDFInsertionResult {
        var failedPages = Set<PDFImportPageKey>()
        var failureReasonByFile: [Int: String] = [:]
        for failure in sessionResult.failures {
            guard let key = PDFImportPreparer.pageKey(fromEncodedName: failure.fileName)
            else { continue }
            failedPages.insert(key)
            if failureReasonByFile[key.fileIndex] == nil {
                failureReasonByFile[key.fileIndex] = failure.reason
            }
        }
        var truncatedPages = Set<PDFImportPageKey>()
        var sessionTruncatedFiles = Set<Int>()
        for name in sessionResult.truncatedFileNames {
            guard let key = PDFImportPreparer.pageKey(fromEncodedName: name)
            else { continue }
            truncatedPages.insert(key)
            sessionTruncatedFiles.insert(key.fileIndex)
        }

        let contributedFiles = Set(preparation.pageRefs.compactMap { ref -> Int? in
            let key = PDFImportPageKey(fileIndex: ref.fileIndex, pageIndex: ref.pageIndex)
            return failedPages.contains(key) || truncatedPages.contains(key)
                ? nil : ref.fileIndex
        })
        let pagesByFile = Dictionary(grouping: preparation.pageRefs, by: \.fileIndex)

        var failures = preparation.failures
        for (fileIndex, refs) in pagesByFile {
            let allFailed = refs.allSatisfy {
                failedPages.contains(PDFImportPageKey(fileIndex: $0.fileIndex,
                                                      pageIndex: $0.pageIndex))
            }
            if allFailed, let reason = failureReasonByFile[fileIndex] {
                failures.append(PDFImportFileFailure(
                    fileIndex: fileIndex,
                    failure: EditorSession.PDFInsertionFailure(
                        fileName: preparation.displayNames[fileIndex],
                        reason: reason)))
            }
        }
        failures.sort { $0.fileIndex < $1.fileIndex }

        var truncatedFiles = sessionTruncatedFiles
        for fileIndex in preparation.truncatedFileIndices
        where contributedFiles.contains(fileIndex) {
            truncatedFiles.insert(fileIndex)
        }

        var result = EditorSession.PDFInsertionResult()
        result.failures = failures.map(\.failure)
        let reportedTruncated = sessionResult.cancelled
            ? sessionTruncatedFiles : truncatedFiles
        result.truncatedFileNames = reportedTruncated.sorted()
            .filter { preparation.displayNames.indices.contains($0) }
            .map { preparation.displayNames[$0] }
        if sessionResult.cancelled {
            result.cancelled = true
            return result
        }
        result.insertedPageCount = sessionResult.insertedPageCount
        result.firstInsertedIndex = sessionResult.firstInsertedIndex
        result.importedFileCount = sessionResult.insertedPageCount > 0
            ? contributedFiles.count : 0
        return result
    }
}

// MARK: - تجهيز استيراد PDF صفحةً صفحة

/// تقدم الاستيراد لحظة بلحظة: الملف الحالي وصفحة التصيير
/// الجارية فيه، وعدد الصفحات المكتملة من مجموع العملية.
private struct PDFImportProgress {
    var fileCurrent: Int
    var fileTotal: Int
    var fileName: String
    /// صفر قبل معرفة عدد صفحات الملف (مرحلة الفحص).
    var pageCurrent: Int
    var pageTotal: Int
    var pagesDone: Int
    var pagesTotal: Int
    /// موضع شريط التقدم عبر المرحلتين معاً (التجهيز نصف
    /// والتصيير نصف) حتى لا يرجع الشريط للصفر بينهما.
    var barDone: Int
    var barTotal: Int
    /// true أثناء تقسيم الملفات لصفحات مفردة، وfalse أثناء تصييرها.
    var preparing: Bool
}

/// صفحة واحدة من ملف أصلي، بموضعها فيه لعرض التقدم وإعادة
/// تجميع النتيجة على مستوى الملفات الأصلية.
private struct PDFImportPageRef {
    let fileIndex: Int
    let pageIndex: Int
    /// صفحات الملف التي ستُستورد (بسقف ٥٠٠ للملف كما في الجلسة).
    let pageTotal: Int
    let fileName: String
}

private struct PDFImportPageKey: Hashable {
    let fileIndex: Int
    let pageIndex: Int
}

private struct PDFImportFileFailure {
    let fileIndex: Int
    let failure: EditorSession.PDFInsertionFailure
}

/// حصيلة التقسيم: ملفات مؤقتة من صفحة واحدة بترتيب الاختيار
/// والصفحات، وما فشل أو اقتُطع قبل أي تصيير.
private struct PDFImportPreparation {
    var pageURLs: [URL] = []
    var pageRefs: [PDFImportPageRef] = []
    var failures: [PDFImportFileFailure] = []
    /// ملفات تجاوزت سقف ٥٠٠ صفحة للملف الواحد.
    var truncatedFileIndices: Set<Int> = []
    /// اسم العرض لكل ملف أصلي بترتيب الاختيار.
    var displayNames: [String] = []
    var directory: URL?
    var cancelled = false
}

/// يقسّم ملفات PDF المختارة إلى ملفات مؤقتة من صفحة واحدة
/// خارج الخيط الرئيسي، مع فحص الإلغاء قبل كل صفحة فيتوقف
/// التقسيم نفسه فوراً أيضاً. الفحص المسبق (تالف/محمي/فارغ)
/// وسقف ٥٠٠ صفحة للملف يطابقان سلوك استيراد الجلسة القائم،
/// والسقف الإجمالي والإدراج الذرّي يبقيان على الجلسة.
private enum PDFImportPreparer {
    /// سقف صفحات الملف الواحد نفسه في تصيير الجلسة.
    private static let maximumPagesPerFile = 500

    static func displayName(for url: URL) -> String {
        let trimmed = url.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "PDF مستورد" : trimmed
    }

    static func cleanUp(_ preparation: PDFImportPreparation) {
        guard let directory = preparation.directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// يستخرج (الملف، الصفحة) من اسم ملف مؤقت مشفّر بصيغة
    /// «الاسم__cbimp__رقم الملف__رقم الصفحة» كما يعود في
    /// فشل/اقتطاع نتيجة الجلسة.
    static func pageKey(fromEncodedName name: String) -> PDFImportPageKey? {
        let parts = name.components(separatedBy: "__")
        guard parts.count >= 4,
              parts[parts.count - 3] == "cbimp",
              let fileIndex = Int(parts[parts.count - 2]),
              let pageIndex = Int(parts[parts.count - 1]) else { return nil }
        return PDFImportPageKey(fileIndex: fileIndex, pageIndex: pageIndex)
    }

    private static func temporaryFileName(base: String, fileIndex: Int, pageIndex: Int) -> String {
        var sanitized = base
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized.isEmpty { sanitized = "PDF" }
        sanitized = String(sanitized.prefix(60))
        return "\(sanitized)__cbimp__\(fileIndex)__\(pageIndex).pdf"
    }

    /// فحص ملف واحد بلا تصيير: عدد صفحاته أو سبب رفضه،
    /// بنفس أسباب الجلسة حرفياً.
    private static func inspect(_ url: URL) -> (pageCount: Int, failureReason: String?) {
        let shouldStopAccessing = url.startAccessingSecurityScopedResource()
        defer { if shouldStopAccessing { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url) else {
            return (0, "ملف تالف أو غير مقروء")
        }
        if document.isLocked { return (0, "محمي بكلمة مرور") }
        guard document.pageCount > 0 else { return (0, "لا يحتوي أي صفحة") }
        return (document.pageCount, nil)
    }

    /// يكتب صفحة واحدة ملفاً مؤقتاً مستقلاً بأصلها المتجهي،
    /// كما تحفظ الجلسة أصل كل صفحة مستوردة.
    private static func writeSinglePage(_ document: PDFDocument, pageIndex: Int,
                                        to destination: URL) -> Bool {
        autoreleasepool {
            guard let page = document.page(at: pageIndex) else { return false }
            let single = PDFDocument()
            single.insert(page, at: 0)
            guard let data = single.dataRepresentation() else { return false }
            do {
                try data.write(to: destination)
                return true
            } catch {
                return false
            }
        }
    }

    nonisolated static func prepare(
        urls: [URL],
        progress: @MainActor (PDFImportProgress) -> Void
    ) async -> PDFImportPreparation {
        var preparation = PDFImportPreparation()
        preparation.displayNames = urls.map { displayName(for: $0) }

        // فحص كل الملفات أولاً حتى يُعرف مجموع الصفحات قبل
        // بدء العمل، فيكون شريط التقدم صادقاً من أول صفحة.
        var pageCounts: [Int] = []
        for (fileIndex, url) in urls.enumerated() {
            if Task.isCancelled {
                preparation.cancelled = true
                return preparation
            }
            await progress(PDFImportProgress(
                fileCurrent: fileIndex + 1, fileTotal: urls.count,
                fileName: url.lastPathComponent,
                pageCurrent: 0, pageTotal: 0,
                pagesDone: 0, pagesTotal: 0,
                barDone: 0, barTotal: 1, preparing: true))
            let inspection = inspect(url)
            if let reason = inspection.failureReason {
                preparation.failures.append(PDFImportFileFailure(
                    fileIndex: fileIndex,
                    failure: EditorSession.PDFInsertionFailure(
                        fileName: preparation.displayNames[fileIndex],
                        reason: reason)))
                pageCounts.append(0)
            } else {
                pageCounts.append(inspection.pageCount)
                if inspection.pageCount > maximumPagesPerFile {
                    preparation.truncatedFileIndices.insert(fileIndex)
                }
            }
        }
        let pagesTotal = pageCounts.reduce(0) { $0 + min($1, maximumPagesPerFile) }
        guard pagesTotal > 0 else { return preparation }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CivilBoardPDFImport-\(UUID().uuidString)",
                                    isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
        } catch {
            preparation.failures = urls.indices.map { fileIndex in
                PDFImportFileFailure(
                    fileIndex: fileIndex,
                    failure: EditorSession.PDFInsertionFailure(
                        fileName: preparation.displayNames[fileIndex],
                        reason: "تعذّر تجهيز الاستيراد"))
            }
            return preparation
        }
        preparation.directory = directory

        var pagesDone = 0
        for (fileIndex, url) in urls.enumerated() where pageCounts[fileIndex] > 0 {
            let pageTotal = min(pageCounts[fileIndex], maximumPagesPerFile)
            let shouldStopAccessing = url.startAccessingSecurityScopedResource()
            let document = PDFDocument(url: url)
            var writtenPages = 0
            if let document {
                for pageIndex in 0..<pageTotal {
                    if Task.isCancelled {
                        if shouldStopAccessing {
                            url.stopAccessingSecurityScopedResource()
                        }
                        preparation.cancelled = true
                        return preparation
                    }
                    await progress(PDFImportProgress(
                        fileCurrent: fileIndex + 1, fileTotal: urls.count,
                        fileName: url.lastPathComponent,
                        pageCurrent: pageIndex + 1, pageTotal: pageTotal,
                        pagesDone: pagesDone, pagesTotal: pagesTotal,
                        barDone: pagesDone, barTotal: 2 * pagesTotal,
                        preparing: true))
                    let destination = directory.appendingPathComponent(
                        temporaryFileName(base: preparation.displayNames[fileIndex],
                                          fileIndex: fileIndex, pageIndex: pageIndex))
                    // صفحة لا تُكتب تُتخطى وحدها كما تُتخطى صفحة
                    // لا تُصيَّر داخل الملف الواحد عند الجلسة.
                    if writeSinglePage(document, pageIndex: pageIndex, to: destination) {
                        preparation.pageURLs.append(destination)
                        preparation.pageRefs.append(PDFImportPageRef(
                            fileIndex: fileIndex, pageIndex: pageIndex,
                            pageTotal: pageTotal, fileName: url.lastPathComponent))
                        writtenPages += 1
                    }
                    pagesDone += 1
                }
            }
            if shouldStopAccessing { url.stopAccessingSecurityScopedResource() }
            if writtenPages == 0 {
                preparation.failures.append(PDFImportFileFailure(
                    fileIndex: fileIndex,
                    failure: EditorSession.PDFInsertionFailure(
                        fileName: preparation.displayNames[fileIndex],
                        reason: "ملف تالف أو غير مقروء")))
                preparation.truncatedFileIndices.remove(fileIndex)
            }
        }
        preparation.failures.sort { $0.fileIndex < $1.fileIndex }
        return preparation
    }
}
