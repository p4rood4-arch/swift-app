import SwiftUI
import UIKit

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
                                    .onTapGesture {
                                        selectedPageIndex = index
                                        onClose()
                                    }
                                    .contextMenu {
                                        Button {
                                            selectedPageIndex = index
                                            onClose()
                                        } label: {
                                            Label("فتح", systemImage: "doc.text")
                                        }

                                        Button {
                                            duplicatePage(at: index)
                                        } label: {
                                            Label("تكرار", systemImage: "doc.on.doc")
                                        }

                                        Button {
                                            addPage(after: index)
                                        } label: {
                                            Label("إضافة بعدها", systemImage: "plus.rectangle.portrait")
                                        }

                                        Button {
                                            selectedPageIndex = index
                                            showTemplates = true
                                        } label: {
                                            Label("صفحة من قالب…", systemImage: "rectangle.stack.badge.plus")
                                        }

                                        Divider()

                                        Button(role: .destructive) {
                                            deletePage(at: index)
                                        } label: {
                                            Label(document.pages.count > 1 ? "حذف الصفحة" : "لا يمكن حذف آخر صفحة",
                                                  systemImage: "trash")
                                        }
                                        .disabled(document.pages.count <= 1)
                                    }
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .modifier(PageListDismissModifier { onClose() })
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
