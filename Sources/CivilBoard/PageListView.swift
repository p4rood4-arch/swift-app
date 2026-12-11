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

// MARK: - Fixed Struct for Deleted Pages
struct DeletedPageItem: Identifiable {
    let id: UUID
    let index: Int
    let page: BoardPageData
}

struct PageListView: View {
    @ObservedObject var session: EditorSession
    let documentID: UUID
    @Binding var selectedPageIndex: Int
    @Binding var showDeletedPages: Bool
    let onClose: () -> Void

    @State private var deletedPages: [DeletedPageItem] = []
    @State private var showTemplates = false

    private var document: BoardDocument? {
        session.document(documentID)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 140, maximum: 140), spacing: 24)
    ]

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()

            if let document {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        if showDeletedPages {
                            if deletedPages.isEmpty {
                                Text("لا توجد صفحات محذوفة")
                                    .font(.custom("TimesNewRomanPSMT", size: 16))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 50)
                            } else {
                                ForEach(deletedPages) { item in
                                    pageCell(page: item.page, index: item.index, isDeleted: true)
                                        .contextMenu {
                                            Button {
                                                restorePage(item.page, at: item.index)
                                            } label: {
                                                Label("استرجاع", systemImage: "arrow.uturn.backward")
                                            }
                                        }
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
                                            Label("حذف الصفحة", systemImage: "trash")
                                        }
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
    }

    private func pageCell(page: BoardPageData, index: Int, isDeleted: Bool) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Color.white
                if let bg = page.background.image {
                    Image(uiImage: bg).resizable().scaledToFill()
                }
                Image(uiImage: page.drawing.image(from: page.pageSize.rect, scale: 3))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
            .frame(width: 140, height: 180)
            .overlay(Rectangle().stroke(Color.black.opacity(0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 2)

            Text("صفحة \(index + 1)")
                .font(.custom("TimesNewRomanPSMT", size: 14))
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
        guard let document = session.document(documentID), document.pages.indices.contains(index) else { return }
        let pageToDelete = document.pages[index]
        // Store as struct to avoid Tuple errors
        deletedPages.append(DeletedPageItem(id: pageToDelete.id, index: index, page: pageToDelete))
        let newIndex = session.deletePage(documentID: documentID, index: index)
        selectedPageIndex = min(newIndex, max(0, document.pages.count - 2))
    }

    private func restorePage(_ page: BoardPageData, at index: Int) {
        let insertIndex = min(index, session.document(documentID)?.pages.count ?? 0)
        session.addPage(to: documentID, after: insertIndex - 1, page: page)
        deletedPages.removeAll { $0.page.id == page.id }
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
