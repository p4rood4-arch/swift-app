import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PDFKit

struct DismissGestureModifier: ViewModifier {
    let onDismiss: () -> Void
    @State private var dragOffset: CGFloat = 0
    func body(content: Content) -> some View {
        content.offset(y: max(0, dragOffset)).gesture(DragGesture().onChanged { value in dragOffset = value.translation.height }.onEnded { value in if value.translation.height > 100 { onDismiss() }; withAnimation(.spring()) { dragOffset = 0 } })
    }
}

struct LibraryItemDropDelegate: DropDelegate {
    let targetItem: LibraryItem
    @Binding var draggedItem: LibraryItem?
    @Binding var targetedFolderID: UUID?
    @Binding var currentFolderID: UUID?
    let library: LibraryStore
    @State private var workItem: DispatchWorkItem?
    
    func dropEntered(info: DropInfo) {}
    
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let dragged = draggedItem, dragged.id != targetItem.id else { return DropProposal(operation: .move) }
        guard dragged.isFolder == targetItem.isFolder, dragged.parentID == targetItem.parentID else { return DropProposal(operation: .move) }
        
        let currentOrder = library.children(of: targetItem.parentID)
        guard let fromIndex = currentOrder.firstIndex(where: { $0.id == dragged.id }), let toIndex = currentOrder.firstIndex(where: { $0.id == targetItem.id }) else { return DropProposal(operation: .move) }
        
        let isMovingRightToLeft = fromIndex < toIndex
        let isEntryZone = isMovingRightToLeft ? (info.location.x > 70) : (info.location.x < 70)
        
        if targetItem.isFolder && isEntryZone {
            if targetedFolderID != targetItem.id {
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 0.1)) { self.targetedFolderID = targetItem.id }
                    self.workItem?.cancel()
                    let work = DispatchWorkItem { withAnimation { self.currentFolderID = targetItem.id }; self.targetedFolderID = nil }
                    self.workItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
                }
            }
        } else {
            if targetedFolderID == targetItem.id {
                DispatchQueue.main.async { withAnimation(.easeInOut(duration: 0.1)) { self.targetedFolderID = nil }; self.workItem?.cancel() }
            }
            if fromIndex != toIndex {
                DispatchQueue.main.async {
                    withAnimation(.interactiveSpring(response: 0.25, dampingFraction: 0.8)) {
                        let offset = fromIndex < toIndex ? toIndex + 1 : toIndex
                        library.moveItem(dragged.id, toOffset: offset)
                    }
                }
            }
        }
        return DropProposal(operation: .move)
    }
    
    func performDrop(info: DropInfo) -> Bool {
        guard let dragged = draggedItem else { return false }
        let currentOrder = library.children(of: targetItem.parentID)
        if let fromIndex = currentOrder.firstIndex(where: { $0.id == dragged.id }), let toIndex = currentOrder.firstIndex(where: { $0.id == targetItem.id }) {
            let isMovingRightToLeft = fromIndex < toIndex
            let isEntryZone = isMovingRightToLeft ? (info.location.x > 70) : (info.location.x < 70)
            if targetItem.isFolder && dragged.id != targetItem.id && isEntryZone {
                do { try library.move(dragged.id, to: targetItem.id) } catch {}
            }
        }
        draggedItem = nil; targetedFolderID = nil; workItem?.cancel()
        return true
    }
    
    func dropExited(info: DropInfo) {
        if targetedFolderID == targetItem.id {
            DispatchQueue.main.async { withAnimation(.easeInOut(duration: 0.1)) { self.targetedFolderID = nil }; self.workItem?.cancel() }
        }
    }
}

struct LibraryView: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var library: LibraryStore
    let onOpenDocument: (UUID) -> Void
    
    @State private var currentFolderID: UUID?
    @State private var showTrash = false
    @State private var showFileImporter = false
    @State private var renamingItemID: UUID?
    @State private var renameText = ""
    @State private var message: String?
    @State private var isBusy = false
    @State private var draggedItem: LibraryItem?
    @State private var showSearch = false
    @State private var showTemplates = false
    @State private var targetedFolderID: UUID?
    @ObservedObject private var museWindow = ClaudeWindowState.shared
    @ObservedObject private var study = StudyStore.shared
    @ObservedObject private var focus = FocusStore.shared
    @ObservedObject private var knowledgeMap = KnowledgeMapStore.shared
    @ObservedObject private var dailyPlan = DailyPlanStore.shared
    @ObservedObject private var instantRecall = InstantRecallStore.shared
    @ObservedObject private var studyHub = StudyHubStore.shared
    
    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 140), spacing: 24)]
    
    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                
                if showTrash {
                    LibraryTrashView(library: library, session: session, showTrash: $showTrash)
                        .transition(.move(edge: .bottom))
                        .modifier(DismissGestureModifier { withAnimation { showTrash = false } })
                } else {
                    mainContent.transition(.opacity)
                }
                
                if isBusy {
                    ProgressView("جارٍ التحضير…").padding(22).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                
                if renamingItemID != nil {
                    GlobalKeyboardView(text: $renameText, title: "إعادة تسمية") { performRename() }
                        .transition(.move(edge: .bottom)).zIndex(100)
                }
            }
            .overlay { libraryClaudeOverlay }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) { if renamingItemID == nil { bottomActionBar } }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in handleImport(result) }
        .alert("تنبيه", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("حسناً", role: .cancel) {} } message: { Text(message ?? "") }
        .onAppear { library.syncDocuments(session.documents) }
        .sheet(isPresented: $showSearch) {
            LibrarySearchView(session: session) { documentID, pageIndex in
                showSearch = false
                session.openDocument(documentID)
                session.activePageIndex = pageIndex
                onOpenDocument(documentID)
            }
        }
        .sheet(isPresented: $showTemplates) {
            TemplatePickerView { template in
                showTemplates = false
                createNewDocument(template: template)
            }
        }
        .onChange(of: library.lastErrorMessage) { if let error = library.lastErrorMessage { message = error; library.lastErrorMessage = nil } }
        // execute_action: نقر أزرار المكتبة وفتح شاشاتها عن بُعد (MCPToolsExtra7).
        .onReceive(NotificationCenter.default.publisher(for: .civilBoardUIControl)) { note in
            handleUIControl(note.userInfo ?? [:])
        }
    }
    
    @ViewBuilder
    private var mainContent: some View {
        let items = library.children(of: currentFolderID)
        if items.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "folder.badge.plus").font(.system(size: 52, weight: .light)).foregroundStyle(.secondary)
                Text("مكتبتك فارغة هنا").font(.headline)
                Text("اسحب ملفات PDF من تطبيق «الملفات» وأفلتها هنا، أو اضغط زر الاستيراد بالأسفل لاختيار عدة ملفات دفعة واحدة.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onDrop(of: [.pdf, .fileURL], isTargeted: nil) { providers in importDroppedFiles(providers) }
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 24) {
                    ForEach(items) { item in
                        LibraryItemCell(item: item, thumbnail: thumbnailImage(for: item), isEmptyFolder: item.isFolder && library.children(of: item.id).isEmpty, isRenaming: renamingItemID == item.id, isTargetedInside: targetedFolderID == item.id, renameText: $renameText, onCommitRename: { performRename() })
                            .contentShape(Rectangle())
                            .onTapGesture { if renamingItemID == nil { open(item) } }
                            .onLongPressGesture(minimumDuration: 0.5) {
                                if renamingItemID == nil { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); renamingItemID = item.id; renameText = item.name }
                            }
                            .contextMenu { menu(for: item) }
                            .onDrag { self.draggedItem = item; return NSItemProvider(object: item.id.uuidString as NSString) }
                            .onDrop(of: [.text], delegate: LibraryItemDropDelegate(targetItem: item, draggedItem: $draggedItem, targetedFolderID: $targetedFolderID, currentFolderID: $currentFolderID, library: library))
                    }
                }.padding(24).animation(.interactiveSpring(response: 0.25, dampingFraction: 0.85), value: library.items)
            }
            .onDrop(of: [.text, .pdf, .fileURL], isTargeted: nil) { providers in
                if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
                    return importDroppedFiles(providers)
                }
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: NSString.self) { string, _ in
                    if let string = string as? String, let draggedID = UUID(uuidString: string) {
                        Task { @MainActor in if let dragged = self.library.item(draggedID), dragged.parentID != self.currentFolderID { do { try self.library.move(draggedID, to: self.currentFolderID) } catch {} } }
                    }
                }
                return true
            }
        }
    }
    
    /// نافذة Muse الحرة نفسها في المكتبة: الربط شغال في أي ملف ومن المكتبة.
    @ViewBuilder
    private var libraryClaudeOverlay: some View {
        if museWindow.isVisible {
            GeometryReader { geometry in
                let W = geometry.size.width, H = geometry.size.height
                let disp = museWindow.clampedCurrent(width: W, height: H)
                let panelW = W * CGFloat(disp.w), panelH = H * CGFloat(disp.h)
                let mx = Double(8 / max(W, 1)), my = Double(8 / max(H, 1))
                // السحب الحي داخل اللوحة (offset/scaleEffect)؛ هنا تثبيت واحد في النهاية فقط.
                MuseChatPanelView(onClose: { withAnimation { museWindow.isVisible = false } },
                    onDragEnded: { delta in
                        let maxH = max(1 - my - disp.y, 0.18)
                        let newH = min(max(disp.h + Double(delta / max(H, 1)), 0.18), maxH)
                        museWindow.apply(x: disp.x, y: disp.y, w: disp.w, h: newH, width: W, height: H)
                    }, onSnapToHalf: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            museWindow.reset(width: W, height: H)
                        }
                    }, onMoveEnded: { t in
                        museWindow.apply(x: disp.x + Double(t.width / max(W, 1)),
                                         y: disp.y + Double(t.height / max(H, 1)),
                                         w: disp.w, h: disp.h, width: W, height: H)
                    }, onResizeEnded: { t, leading in
                        let dw = Double(t.width / max(W, 1)) * (leading ? -1 : 1)
                        let newW = min(max(disp.w + dw, 0.24), leading ? disp.x + disp.w - mx : 1 - mx - disp.x)
                        let newX = leading ? min(max(disp.x + disp.w - newW, mx), 1 - mx - newW) : disp.x
                        museWindow.apply(x: newX, y: disp.y, w: newW,
                                         h: disp.h + Double(t.height / max(H, 1)), width: W, height: H)
                    },
                    isMinimized: museWindow.minimized,
                    onToggleMinimize: {
                        museWindow.screenSize = geometry.size
                        museWindow.toggleMinimize(animated: true)
                    },
                    dragLimits: .onScreen(panelSize: CGSize(width: panelW, height: panelH),
                                          left: W * CGFloat(disp.x), top: H * CGFloat(disp.y),
                                          screen: geometry.size))
                .frame(width: panelW, height: panelH)
                .position(x: W * CGFloat(disp.x + disp.w / 2), y: H * CGFloat(disp.y + disp.h / 2))
                .onAppear { museWindow.screenSize = geometry.size; museWindow.validate(width: W, height: H) }
            }
            // إحداثيات فيزيائية دائماً كما في المحرر؛ اللوحة تعيد RTL داخلياً.
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var bottomActionBar: some View {
        HStack {
            Spacer()
            HStack(spacing: 8) {
                Group {
                    if showTrash {
                        Button {
                            let docIDs = library.emptyTrash(); for id in docIDs { session.removeDocumentFromSession(id: id) }
                            withAnimation { showTrash = false }
                        } label: { Image(systemName: "trash.slash").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color.red.opacity(0.1)).foregroundStyle(.red).clipShape(Circle()) }
                            .disabled(library.trashedItems.isEmpty).opacity(library.trashedItems.isEmpty ? 0.4 : 1.0)
                    } else if currentFolderID != nil {
                        Button { goBack() } label: { Image(systemName: "chevron.forward").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).clipShape(Circle()) }.foregroundStyle(.primary)
                    } else { Color.clear.frame(width: 40, height: 40) }
                }
                Button { withAnimation { showTrash.toggle() } } label: { Image(systemName: library.trashCount > 0 ? "trash.fill" : "trash").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).foregroundStyle(Color.primary).clipShape(Circle()) }
                Button { showFileImporter = true } label: { Image(systemName: "square.and.arrow.down").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).clipShape(Circle()) }.foregroundStyle(.primary).disabled(showTrash).opacity(showTrash ? 0.4 : 1.0)
                Button { createNewDocument() } label: { Image(systemName: "doc.badge.plus").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).clipShape(Circle()) }.foregroundStyle(.primary).disabled(showTrash).opacity(showTrash ? 0.4 : 1.0)
                Button { createNewFolder() } label: { Image(systemName: "folder.badge.plus").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).clipShape(Circle()) }.foregroundStyle(.primary).disabled(showTrash).opacity(showTrash ? 0.4 : 1.0)
                Button { showTemplates = true } label: { Image(systemName: "rectangle.stack.badge.plus").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).clipShape(Circle()) }.foregroundStyle(.primary).disabled(showTrash).opacity(showTrash ? 0.4 : 1.0)
                Button { withAnimation { museWindow.isVisible.toggle() } } label: { Image(systemName: "sparkles").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(museWindow.isVisible ? Color.accentColor.opacity(0.18) : Color(uiColor: .secondarySystemBackground)).foregroundStyle(Color.accentColor).clipShape(Circle()) }
                Button { studyHub.isPresented = true } label: { ZStack(alignment: .topTrailing) { Image(systemName: "graduationcap.fill").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 40).background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)).foregroundStyle(.white).clipShape(Capsule()); if study.dueCount > 0 { Text("\(study.dueCount)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2).background(Color.red, in: Capsule()).offset(x: 4, y: -4) } } }
                Button { showSearch = true } label: { Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(Color(uiColor: .secondarySystemBackground)).clipShape(Circle()) }.foregroundStyle(.primary)
            }
        }.padding(.horizontal, 18).padding(.vertical, 0).background(.bar)
    }
    
    private func goBack() { if let folderID = currentFolderID, let folder = library.item(folderID) { UIImpactFeedbackGenerator(style: .light).impactOccurred(); withAnimation { currentFolderID = folder.parentID } } }
    
    @ViewBuilder
    private func menu(for item: LibraryItem) -> some View {
        Button { renamingItemID = item.id; renameText = item.name } label: { Label("إعادة تسمية", systemImage: "pencil") }
        if item.isFolder { Button { exportFolder(item.id) } label: { Label("تصدير المجلد", systemImage: "square.and.arrow.up") } }
        else if let docID = item.documentID {
            Button { exportSingleDocumentPDF(docID) } label: { Label("تصدير إلى الملفات PDF", systemImage: "folder") }
            Button { shareSingleDocumentPDF(docID) } label: { Label("مشاركة PDF", systemImage: "square.and.arrow.up") }
        } else if item.isPDF {
            Button { if let url = library.fileURL(for: item) { FileExporter.export(url) } } label: { Label("تصدير إلى الملفات", systemImage: "folder") }
            Button { if let url = library.fileURL(for: item) { ShareSheetPresenter.present([url]) } } label: { Label("مشاركة", systemImage: "square.and.arrow.up") }
        }
        Divider()
        Button(role: .destructive) { library.moveToTrash(item.id) } label: { Label("نقل إلى السلة", systemImage: "trash") }
    }
    
    private func createNewDocument() { let defaultName = library.nextFileName(in: currentFolderID); let documentID = session.createDocument(name: defaultName); library.createDocumentItem(name: defaultName, documentID: documentID, in: currentFolderID) }
    private func createNewDocument(template: PageTemplate) { let defaultName = library.nextFileName(in: currentFolderID); let documentID = session.createDocument(name: defaultName, template: template); library.createDocumentItem(name: defaultName, documentID: documentID, in: currentFolderID) }
    private func createNewFolder() { let defaultName = library.nextFolderName(in: currentFolderID); library.createFolder(name: defaultName, in: currentFolderID) }
    
    private func performRename() {
        guard let id = renamingItemID, !renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { renamingItemID = nil; return }
        do {
            try library.rename(id, to: renameText)
            if let item = library.item(id), let documentID = item.documentID { session.renameDocument(id: documentID, name: item.name) }
        } catch { message = error.localizedDescription }
        renamingItemID = nil
    }
    
    private func exportSingleDocumentPDF(_ docID: UUID) {
        guard let item = library.item(forDocumentID: docID) else { message = "تعذّر العثور على الملف في المكتبة."; return }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeFileName(item.name)).pdf")
        do { try session.writePDF(documentID: docID, to: tempURL); FileExporter.export(tempURL) } catch { message = "تعذّر تصدير PDF: \(error.localizedDescription)" }
    }
    
    private func exportFolder(_ folderID: UUID) {
        guard let folder = library.item(folderID) else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            let folderName = safeFileName(folder.name)
            let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true)
            do {
                if FileManager.default.fileExists(atPath: tempRoot.path) { try FileManager.default.removeItem(at: tempRoot) }
                try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
                try await exportChildren(of: folderID, to: tempRoot)
                let contents = (try? FileManager.default.contentsOfDirectory(atPath: tempRoot.path)) ?? []
                if contents.isEmpty { try? FileManager.default.removeItem(at: tempRoot); message = "المجلد فارغ ولا يحتوي ملفات PDF للتصدير."; return }
                FileExporter.export(tempRoot)
            } catch { try? FileManager.default.removeItem(at: tempRoot); message = "تعذّر تصدير المجلد: \(error.localizedDescription)" }
        }
    }
    
    private func exportChildren(of folderID: UUID, to parentURL: URL) async throws {
        let children = library.children(of: folderID)
        for child in children {
            await Task.yield()
            if child.isFolder {
                let subfolderURL = parentURL.appendingPathComponent(safeFileName(child.name), isDirectory: true)
                try FileManager.default.createDirectory(at: subfolderURL, withIntermediateDirectories: true)
                try await exportChildren(of: child.id, to: subfolderURL)
            } else if child.kind == .document, let docID = child.documentID, session.document(docID) != nil {
                let pdfURL = parentURL.appendingPathComponent("\(safeFileName(child.name)).pdf")
                try session.writePDF(documentID: docID, to: pdfURL)
            } else if child.isPDF, let sourceURL = library.fileURL(for: child) {
                let destURL = parentURL.appendingPathComponent("\(safeFileName(child.name)).pdf")
                if FileManager.default.fileExists(atPath: destURL.path) { try FileManager.default.removeItem(at: destURL) }
                try? FileManager.default.copyItem(at: sourceURL, to: destURL)
            }
        }
    }
    
    private func safeFileName(_ name: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalidCharacters).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "CivilBoard" : cleaned
    }
    
    private func open(_ item: LibraryItem) {
        if item.isFolder { withAnimation { currentFolderID = item.id }; return }
        if let documentID = item.documentID, session.document(documentID) != nil { onOpenDocument(documentID); return }
        guard item.isPDF, let url = library.fileURL(for: item) else { return }
        isBusy = true
        Task {
            let documentID = await session.importPDFAsNewDocument(url: url, name: item.name)
            isBusy = false
            guard let documentID else { return }
            library.attachDocument(documentID, to: item.id)
            onOpenDocument(documentID)
        }
    }
    
    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls): importURLs(urls)
        case .failure(let error): message = error.localizedDescription
        }
    }

    /// استيراد جماعي من تطبيق الملفات: يمنع تكرار نفس الاسم في نفس المجلد ويُبلغ عمر بالنتيجة.
    private func importURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isBusy = true
        var imported = 0
        var skipped = 0
        var failed = 0
        var existingNames = Set(library.children(of: currentFolderID).map { $0.name.lowercased() })
        for url in urls {
            let displayName = url.deletingPathExtension().lastPathComponent
            if existingNames.contains(displayName.lowercased()) { skipped += 1; continue }
            do {
                _ = try library.importPDF(from: url, into: currentFolderID)
                existingNames.insert(displayName.lowercased())
                imported += 1
            } catch { failed += 1 }
        }
        isBusy = false
        var parts: [String] = []
        if imported > 0 { parts.append("استُورد \(imported) ملف بنجاح") }
        if skipped > 0 { parts.append("تُرك \(skipped) موجود أصلاً بنفس الاسم") }
        if failed > 0 { parts.append("تعذّر استيراد \(failed)") }
        if !parts.isEmpty { message = parts.joined(separator: "، ") + "." }
    }

    /// سحب ملفات PDF من تطبيق الملفات وإفلاتها في المكتبة (Split View على الآيباد).
    private func importDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        let pdfProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !pdfProviders.isEmpty else { return false }
        isBusy = true
        Task { @MainActor in
            var urls: [URL] = []
            for provider in pdfProviders {
                if let url = await loadDroppedPDF(provider) { urls.append(url) }
            }
            isBusy = false
            if urls.isEmpty { message = "تعذّر قراءة الملفات المسحوبة. جرّب زر الاستيراد بالأسفل." }
            else { importURLs(urls) }
        }
        return true
    }

    private func loadDroppedPDF(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            let typeID = provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) ? UTType.pdf.identifier : UTType.fileURL.identifier
            provider.loadFileRepresentation(forTypeIdentifier: typeID) { url, _ in
                guard let url, url.pathExtension.lowercased() == "pdf" else { continuation.resume(returning: nil); return }
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: dest)
                do { try FileManager.default.copyItem(at: url, to: dest); continuation.resume(returning: dest) }
                catch { continuation.resume(returning: nil) }
            }
        }
    }

    private func shareSingleDocumentPDF(_ docID: UUID) {
        guard let item = library.item(forDocumentID: docID) else { message = "تعذّر العثور على الملف في المكتبة."; return }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeFileName(item.name)).pdf")
        do { try session.writePDF(documentID: docID, to: tempURL); ShareSheetPresenter.present([tempURL]) }
        catch { message = "تعذّر تجهيز PDF للمشاركة: \(error.localizedDescription)" }
    }
    
    private func thumbnailImage(for item: LibraryItem) -> UIImage? {
        // مصغّرة مخزّنة بمفتاح محتوى الصفحة الأولى: كانت تُرسم
        // ١٢٠٠×١٦٠٠ وتفك الخلفية والحبر عند كل بناء خلية في body.
        if item.kind == .document, let docID = item.documentID, let doc = session.document(docID), let firstPage = doc.pages.first {
            let key = "lib-thumb-\(item.id.uuidString)-\(firstPage.drawingData.cheapKey)"
                + "-\(firstPage.background.imageData?.cheapKey ?? "plain")"
                + "-\(Int(firstPage.pageSize.width))x\(Int(firstPage.pageSize.height))"
                + "-\(firstPage.showsWritingGuides)"
            if let cached = RenderCache.shared.peek(key) { return cached }
            let thumbFormat = UIGraphicsImageRendererFormat(); thumbFormat.scale = 2; thumbFormat.opaque = true; let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400), format: thumbFormat)
            let image = renderer.image { ctx in
                UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
                let scale = min(300.0 / firstPage.pageSize.width, 400.0 / firstPage.pageSize.height)
                let w = firstPage.pageSize.width * scale; let h = firstPage.pageSize.height * scale
                let x = (300 - w) / 2; let y = (400 - h) / 2
                if let bg = firstPage.background.image { bg.draw(in: CGRect(x: x, y: y, width: w, height: h)) }
                if firstPage.showsWritingGuides && firstPage.background.kind == .plain {
                    UIColor.systemBlue.withAlphaComponent(0.1).setStroke()
                    let path = UIBezierPath(); let writable = PageMetrics.writableRect(for: firstPage.pageSize, margins: firstPage.margins)
                    for i in 0...PageMetrics.lineCount(for: firstPage.pageSize, margins: firstPage.margins) {
                        let lineY = PageMetrics.lineY(at: i, pageSize: firstPage.pageSize, margins: firstPage.margins)
                        if lineY <= writable.maxY { path.move(to: CGPoint(x: x + writable.minX * scale, y: y + lineY * scale)); path.addLine(to: CGPoint(x: x + writable.maxX * scale, y: y + lineY * scale)) }
                    }
                    path.lineWidth = 1; path.stroke()
                }
                firstPage.drawing.image(from: firstPage.pageSize.rect, scale: 1).draw(in: CGRect(x: x, y: y, width: w, height: h))
            }
            RenderCache.shared.store(image, key: key)
            return image
        }
        if item.isPDF, let url = library.fileURL(for: item) {
            let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let key = "lib-pdf-thumb-\(item.id.uuidString)-\(fileSize)-\(item.modifiedAt.timeIntervalSince1970)"
            if let cached = RenderCache.shared.peek(key) { return cached }
            guard let pdfDoc = PDFDocument(url: url), let firstPage = pdfDoc.page(at: 0) else { return nil }
            let bounds = firstPage.bounds(for: .mediaBox)
            guard bounds.width.isFinite, bounds.height.isFinite,
                  bounds.width > 0, bounds.height > 0,
                  bounds.minX.isFinite, bounds.minY.isFinite else { return nil }
            let thumbFormat = UIGraphicsImageRendererFormat(); thumbFormat.scale = 2; thumbFormat.opaque = true; let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400), format: thumbFormat)
            let image = renderer.image { ctx in
                UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
                let scale = min(300.0 / bounds.width, 400.0 / bounds.height)
                let w = bounds.width * scale; let h = bounds.height * scale
                let x = (300 - w) / 2; let y = (400 - h) / 2
                ctx.cgContext.saveGState(); ctx.cgContext.translateBy(x: x, y: y + h); ctx.cgContext.scaleBy(x: scale, y: -scale)
                ctx.cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
                firstPage.draw(with: .mediaBox, to: ctx.cgContext); ctx.cgContext.restoreGState()
            }
            RenderCache.shared.store(image, key: key)
            return image
        }
        return nil
    }
}

struct LibraryItemCell: View {
    let item: LibraryItem; var thumbnail: UIImage?; let isEmptyFolder: Bool; let isRenaming: Bool; let isTargetedInside: Bool
    @Binding var renameText: String; let onCommitRename: () -> Void
    
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isTargetedInside ? Color.accentColor.opacity(0.15) : Color(uiColor: .secondarySystemBackground)).frame(width: 140, height: 180)
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isTargetedInside ? Color.accentColor.opacity(0.5) : Color.black.opacity(0.08), lineWidth: 1) }
                    .animation(.easeInOut(duration: 0.15), value: isTargetedInside)
                if let thumbnail { Image(uiImage: thumbnail).resizable().interpolation(.high).aspectRatio(contentMode: .fill).frame(width: 140, height: 180).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                else { Image(systemName: item.isFolder ? (isEmptyFolder ? "folder" : "folder.fill") : item.kind.systemImage).font(.system(size: 54)).foregroundStyle(item.isFolder ? Color.accentColor : (item.isPDF ? Color.red : Color.blue)) }
            }
            if isRenaming {
                CustomUITextField(text: $renameText, font: .systemFont(ofSize: 12), alignment: .center)
                    .frame(width: 130, height: 40).background(Color(uiColor: .systemBackground).cornerRadius(6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 1))
            } else {
                Text(item.name).font(.system(size: 12)).multilineTextAlignment(.center).lineLimit(3).frame(width: 130, height: 48, alignment: .top)
            }
        }.frame(width: 140, height: 245)
    }
}

struct LibraryTrashView: View {
    @ObservedObject var library: LibraryStore; @ObservedObject var session: EditorSession; @Binding var showTrash: Bool
    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 140), spacing: 24)]
    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            if library.trashedItems.isEmpty { Color.clear } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(library.trashedItems) { item in
                            LibraryItemCell(item: item, thumbnail: nil, isEmptyFolder: false, isRenaming: false, isTargetedInside: false, renameText: .constant(""), onCommitRename: {})
                                .contextMenu {
                                    Button { library.restore(item.id) } label: { Label("استرجاع", systemImage: "arrow.uturn.backward") }
                                    Button(role: .destructive) {
                                        let docIDs = library.deletePermanently(item.id)
                                        for id in docIDs { session.removeDocumentFromSession(id: id) }
                                    } label: { Label("حذف نهائي", systemImage: "trash") }
                                }
                        }
                    }.padding(24)
                }
            }
        }.modifier(DismissGestureModifier { withAnimation { showTrash = false } })
    }
}

// MARK: - Templates picker (قوالب جاهزة)

struct TemplatePickerView: View {
    let onPick: (PageTemplate) -> Void
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 16)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(PageTemplate.allCases) { template in
                        Button { onPick(template) } label: {
                            VStack(spacing: 10) {
                                Image(systemName: template.systemImage)
                                    .font(.system(size: 34))
                                    .foregroundStyle(Color.accentColor)
                                Text(template.displayName).font(.headline).foregroundStyle(Color.primary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 110)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("قوالب جاهزة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - Library search (بحث في النصوص وخط اليد والمكتبة كلها)

struct LibrarySearchView: View {
    @ObservedObject var session: EditorSession
    let onOpen: (UUID, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var indexer = LibraryIndexer.shared
    @State private var query = ""
    @State private var hits: [LibraryIndexHit] = []
    @State private var isSearching = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("ابحث عن أي موضوع في كل الملفات والصفحات…", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                    if isSearching || indexer.isIndexing { ProgressView() }
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .padding(12)

                Text(indexer.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)

                if hits.isEmpty {
                    Spacer()
                    Text(query.isEmpty ? "اكتب موضوعاً وسأفتح لك صفحته بالضبط." : "لا نتائج بعد.")
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List(hits) { hit in
                        Button { open(hit) } label: {
                            VStack(alignment: .trailing, spacing: 4) {
                                HStack {
                                    Text("درجة \(Int(hit.score))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                    Spacer()
                                    Text("\(hit.documentName) · صفحة \(hit.pageIndex + 1)")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Color.primary)
                                }
                                Text(hit.snippet).font(.footnote).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("بحث في المكتبة كاملة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { indexer.schedule(session: session) }
        .onChange(of: query) { _, _ in runSearch() }
    }

    private func open(_ hit: LibraryIndexHit) {
        onOpen(hit.documentID, hit.pageIndex)
        MCPTools.openHit(hit, query: query, session: session)
    }

    private func runSearch() {
        let current = query
        guard !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            hits = []
            return
        }
        hits = indexer.search(session: session, query: current, limit: 30)
        isSearching = true
        Task { @MainActor in
            await indexer.ensureIndexed(session: session)
            if query == current {
                hits = indexer.search(session: session, query: current, limit: 30)
            }
            isSearching = false
        }
    }
}

// MARK: - execute_action UI handler (MCPToolsExtra7)
extension LibraryView {

    func handleUIControl(_ info: [AnyHashable: Any]) {
        let kind = info["kind"] as? String ?? ""
        let value = info["value"] as? String ?? ""
        switch kind {
        case "library":
            tapLibraryItem(value)
        case "screen":
            switch value {
            case "library":
                showSearch = false; showTemplates = false
                withAnimation { showTrash = false }
            case "trash":
                showSearch = false; showTemplates = false
                withAnimation { showTrash = true }
            case "templates":
                showSearch = false
                withAnimation { showTrash = false }
                presentLibrarySheet { showTemplates = true }
            case "search":
                showTemplates = false
                presentLibrarySheet { showSearch = true }
            case "import":
                presentLibrarySheet { showFileImporter = true }
            default:
                break // شاشات المحرر يعالجها BoardEditorView
            }
        case "dismiss":
            showSearch = false; showTemplates = false
            withAnimation { showTrash = false }
        case "message":
            message = value
        default:
            break
        }
    }

    /// يغلق نافذة مفتوحة أولاً حتى تظهر الجديدة فعلاً.
    private func presentLibrarySheet(_ open: @escaping () -> Void) {
        let wasOpen = showSearch || showTemplates || showFileImporter
        showSearch = false; showTemplates = false; showFileImporter = false
        if wasOpen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open() }
        } else {
            open()
        }
    }

    /// نفس سلوك شريط أزرار المكتبة السفلي تماماً.
    private func tapLibraryItem(_ item: String) {
        switch item {
        case "trash": withAnimation { showTrash.toggle() }
        case "import": presentLibrarySheet { showFileImporter = true }
        case "new_document": createNewDocument()
        case "new_folder": createNewFolder()
        case "templates": presentLibrarySheet { showTemplates = true }
        case "muse": withAnimation { museWindow.isVisible.toggle() }
        case "search": presentLibrarySheet { showSearch = true }
        case "back": goBack()
        case let value where value.hasPrefix("folder:"):
            let raw = String(value.dropFirst("folder:".count))
            withAnimation {
                showTrash = false
                currentFolderID = raw == "root" ? nil : UUID(uuidString: raw)
            }
        case "empty_trash":
            let docIDs = library.emptyTrash()
            for id in docIDs { session.removeDocumentFromSession(id: id) }
            withAnimation { showTrash = false }
        default: break
        }
    }
}
