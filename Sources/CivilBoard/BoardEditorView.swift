import SwiftUI
import UIKit

enum ToolbarItemID: String, CaseIterable, Identifiable {
    case pages, split, record, audioRecord, camera, shapes, tables, select, pen, highlighter, pointer, prev, next, settings, search, muse
    var id: String { rawValue }
    var systemImage: String { switch self { case .pages: return "square.grid.2x2"; case .split: return "rectangle.split.1x2"; case .record: return "record.circle"; case .audioRecord: return AudioAnchorIcon.systemName; case .camera: return "camera"; case .shapes: return "square.on.circle"; case .tables: return "tablecells"; case .search: return "magnifyingglass"; case .select: return "cursorarrow.rays"; case .pen: return "pencil.tip"; case .highlighter: return "highlighter"; case .pointer: return "cursorarrow"; case .prev: return "chevron.backward"; case .next: return "chevron.forward"; case .settings: return "slider.horizontal.3"; case .muse: return "sparkles" } }
    var displayName: String { switch self { case .pages: return "قائمة الصفحات"; case .split: return "تقسيم الشاشة"; case .record: return "تسجيل فيديو وصوت"; case .audioRecord: return "تسجيل صوتي"; case .camera: return "الكاميرا"; case .shapes: return "الأشكال"; case .tables: return "الجداول"; case .search: return "بحث"; case .select: return "التحديد/الكتابة"; case .pen: return "القلم"; case .highlighter: return "الهايلايتر"; case .pointer: return "الماوس"; case .prev: return "السابق"; case .next: return "التالي"; case .settings: return "إعدادات الصفحة"; case .muse: return "Muse (MCP)" } }
}

struct BoardEditorView: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var library: LibraryStore
    let onBackToLibrary: () -> Void
    
    @Environment(\.undoManager) private var undoManager
    @State private var tool: BoardTool = .none
    @State private var penColor: UIColor = .black
    @State private var highlighterColor: UIColor = .hlYellow
    @State private var highlighterWidth: CGFloat = 24
    @AppStorage("CivilBoard.EraseHighlighterWithEraser") private var eraseHighlighterWithEraser = true
    @State private var fingerDrawing = false
    @State private var shapeRecognitionEnabled = false
    @AppStorage("CivilBoard.HandwritingEnabled") private var handwritingEnabled: Bool = false
    @State private var recognitionLanguage = "en-US"
    @State private var splitEnabled = false
    @State private var sameDocumentInSplit = true
    @State private var splitRatio: CGFloat = 0.5
    @GestureState private var dragSplitRatio: CGFloat? = nil
    @State private var showSplitOptions = false
    @State private var showSecondDocPicker = false
    @AppStorage("CivilBoard.YT.Open") private var showYouTube = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showRecordings = false
    @State private var showPageList = false
    @State private var showDeletedPages = false
    @State private var showSelectActions = false
    @State private var showPenSettings = false
    @State private var showHighlighterSettings = false
    @State private var showPageSettings = false
    @State private var showSearch = false
    @State private var showShapeGallery = false
    @State private var showTableGallery = false
    @State private var showMCPPanel = false
    @StateObject private var lessonRecorder = LessonVideoRecorder.shared
    @AppStorage("CivilBoard.Claude.FrameX") private var museFX: Double = 0
    @AppStorage("CivilBoard.Claude.FrameY") private var museFY: Double = 0
    @AppStorage("CivilBoard.Claude.FrameW") private var museFW: Double = 1
    @AppStorage("CivilBoard.Claude.FrameH") private var museFH: Double = 0.5
    @AppStorage("CivilBoard.Claude.Minimized") private var museMinimized: Bool = false
    @AppStorage("CivilBoard.Claude.PrevFrame") private var musePrevFrame: String = ""
    @State private var museDragStart: [Double]? = nil
    @StateObject private var mcpServer = MCPServerManager.shared
    @StateObject private var museRelay = MuseRelayManager.shared
    @StateObject private var audioRecorder = AudioAnchorRecorder.shared
    @AppStorage("CivilBoard.ToolbarOrder") private var toolbarOrderString: String = "pages,split,record,audioRecord,camera,select,pen,highlighter,pointer,search,settings"
    @State private var deleteSelectionRequest = 0
    @State private var activePane = 0
    @State private var message: String?
    
    // Text editing states
    @State private var activeTextId: UUID? = nil
    @State private var activeTextString: String = ""
    @State private var activeTextPageIndex: Int = 0
    
    @StateObject private var recorder = ScreenRecorder()
    @StateObject private var pointerController = PointerController()
    
    private var toolbarOrder: [ToolbarItemID] {
        // ترتيب ثابت: تسجيل فيديو وصوت، ثم التسجيل الصوتي يمينه، ثم الكاميرا يمين الصوتي.
        // أسهم الصفحات والتراجع/الإعادة في مجموعة عمودية منفصلة أسفل الشريط.
        _ = toolbarOrderString
        return [.pages, .split, .record, .audioRecord, .camera, .shapes, .tables, .select, .pen, .highlighter, .pointer, .search, .muse, .settings]
    }
    
    private var firstDocumentID: UUID? { session.activeDocumentID ?? session.documents.first?.id }
    private var secondDocumentID: UUID? {
        if sameDocumentInSplit { return firstDocumentID }
        return session.secondaryDocumentID ?? session.documents.dropFirst().first?.id ?? firstDocumentID
    }
    private var activeDocumentForPane: UUID? { activePane == 0 ? firstDocumentID : secondDocumentID }
    private var activeIndex: Int { activePane == 0 ? session.activePageIndex : session.secondaryPageIndex }
    
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                if showPageList, let docID = activeDocumentForPane {
                    PageListView(session: session, documentID: docID, selectedPageIndex: activePane == 0 ? $session.activePageIndex : $session.secondaryPageIndex, showDeletedPages: $showDeletedPages, onClose: { withAnimation { showPageList = false } })
                } else {
                    editorArea
                }
            }
            .clipped()
            
            // تظهر الكيبورد هنا فوق الشريط السفلي
            if activeTextId != nil {
                GlobalKeyboardView(text: $activeTextString) {
                    commitPageText()
                }
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.move(edge: .bottom))
                .zIndex(100)
            }
            
            // الكيبورد يحل مكان الشريط السفلي ويلتصق بأسفل الشاشة؛ يعود الشريط عند إغلاق الكيبورد
            if activeTextId == nil { bottomToolbar }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .overlay {
            if showMCPPanel {
                GeometryReader { geometry in
                    let W = geometry.size.width, H = geometry.size.height
                    MuseChatPanelView(onClose: { withAnimation { showMCPPanel = false } },
                        onDragHeight: { delta in
                            if museDragStart == nil { museDragStart = [museFX, museFY, museFW, museFH] }
                            let st = museDragStart ?? [museFX, museFY, museFW, museFH]
                            museFH = min(max(st[3] + Double(delta / max(H, 1)), 0.18), max(1 - st[1], 0.18))
                        }, onDragEnded: { museDragStart = nil }, onSnapToHalf: {
                            museDragStart = nil; museMinimized = false
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                museFX = 0; museFY = 0; museFW = 1; museFH = 0.5
                            }
                        }, onMove: { t in
                            if museDragStart == nil { museDragStart = [museFX, museFY, museFW, museFH] }
                            let st = museDragStart ?? [museFX, museFY, museFW, museFH]
                            // تتحرك بحرية يميناً ويساراً حتى لو كانت بعرض الشاشة،
                            // لكن يبقى منها دائماً جزء واضح (30% من العرض والرأس العلوي)
                            // فلا تضيع خارج الشاشة أبداً.
                            let minX = -(st[2] - 0.30)
                            let maxX = 0.70
                            museFX = min(max(st[0] + Double(t.width / max(W, 1)), minX), maxX)
                            museFY = min(max(st[1] + Double(t.height / max(H, 1)), 0), 0.82)
                        }, onMoveEnded: { museDragStart = nil },
                        onResize: { t, leading in
                            if museDragStart == nil { museDragStart = [museFX, museFY, museFW, museFH] }
                            let st = museDragStart ?? [museFX, museFY, museFW, museFH]
                            let dw = Double(t.width / max(W, 1)) * (leading ? -1 : 1)
                            museFW = min(max(st[2] + dw, 0.24), 1.30 - (leading ? 0 : st[0]))
                            if leading { museFX = min(max(st[0] + st[2] - museFW, -(museFW - 0.30)), 0.70) }
                            museFH = min(max(st[3] + Double(t.height / max(H, 1)), 0.18), max(1 - st[1], 0.18))
                        }, onResizeEnded: { museDragStart = nil },
                        isMinimized: museMinimized,
                        onToggleMinimize: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                if museMinimized {
                                    let v = musePrevFrame.split(separator: ",").compactMap { Double($0) }
                                    if v.count == 4 { museFX = v[0]; museFY = v[1]; museFW = v[2]; museFH = v[3] }
                                    museMinimized = false
                                } else {
                                    musePrevFrame = "\(museFX),\(museFY),\(museFW),\(museFH)"
                                    museFX = 0.02; museFY = 0.06; museFW = 0.34; museFH = 0.32
                                    museMinimized = true
                                }
                            }
                        })
                    .frame(width: W * CGFloat(museFW), height: H * CGFloat(museFH))
                    .position(x: W * CGFloat(museFX + museFW / 2), y: H * CGFloat(museFY + museFH / 2))
                    .transition(.opacity)
                    .onAppear {
                        // إن كان الموضع المحفوظ خارج الشاشة أعد النافذة لموضع ظاهر دائماً.
                        museFW = min(max(museFW, 0.24), 1)
                        museFH = min(max(museFH, 0.18), 1)
                        museFX = min(max(museFX, -(museFW - 0.30)), 0.70)
                        museFY = min(max(museFY, 0), 0.82)
                    }
                }
            }
        }
        .preferredColorScheme(.light)
        .environment(\.layoutDirection, .rightToLeft)
        .sheet(isPresented: $showPenSettings) { PenSettingsView(penColor: $penColor, fingerDrawing: $fingerDrawing, shapeRecognitionEnabled: $shapeRecognitionEnabled, handwritingEnabled: $handwritingEnabled, recognitionLanguage: $recognitionLanguage, highlighterWidthReadOnly: highlighterWidth, toolbarOrderString: $toolbarOrderString) }
        .sheet(isPresented: $showHighlighterSettings) { HighlighterSettingsView(highlighterColor: $highlighterColor, highlighterWidth: $highlighterWidth, eraseHighlighterWithEraser: $eraseHighlighterWithEraser) }
        .sheet(isPresented: $showPageSettings) { if let docID = activeDocumentForPane { PageSettingsView(session: session, documentID: docID, pageIndex: activeIndex) } }
        .confirmationDialog("تقسيم الشاشة", isPresented: $showSplitOptions, titleVisibility: .visible) {
            if splitEnabled {
                Button("إلغاء التقسيم", role: .destructive) { splitEnabled = false; activePane = 0 }
            } else {
                Button("تقسيم بنفس الملف") { sameDocumentInSplit = true; splitEnabled = true }
                Button("تقسيم مع ملف آخر…") { sameDocumentInSplit = false; showSecondDocPicker = true }
            }
            Button("إلغاء", role: .cancel) {}
        }
        .sheet(isPresented: $showSecondDocPicker) {
            SecondDocumentPickerView(session: session, onPick: { id in
                session.secondaryDocumentID = id
                session.secondaryPageIndex = 0
                sameDocumentInSplit = false
                splitEnabled = true
                showSecondDocPicker = false
            }, onClose: { showSecondDocPicker = false })
        }
        .sheet(isPresented: $showRecordings) { RecordingLibraryView(recorder: recorder) }
        .sheet(isPresented: $showShapeGallery) {
            BoardShapeGalleryView { kind in
                commitPageText()
                if let documentID = activeDocumentForPane { session.addShape(kind: kind, documentID: documentID, pageIndex: activeIndex) }
            }
        }
        .sheet(isPresented: $showTableGallery) {
            BoardTableGalleryView { rows, cols, style in
                commitPageText()
                if let documentID = activeDocumentForPane { session.addTable(rows: rows, columns: cols, style: style, documentID: documentID, pageIndex: activeIndex) }
            }
        }
        .sheet(isPresented: $showSearch) {
            LibrarySearchView(session: session) { documentID, pageIndex in
                session.openDocument(documentID)
                session.activePageIndex = pageIndex
                activePane = 0
                showSearch = false
            }
        }
        .alert("Board", isPresented: Binding(get: { audioRecorder.errorMessage != nil }, set: { if !$0 { audioRecorder.errorMessage = nil } })) { Button("حسناً", role: .cancel) {} } message: { Text(audioRecorder.errorMessage ?? "") }
        .sheet(isPresented: $showPhotos) {
            BoardPhotoImporter(onPick: { image in
                showPhotos = false
                if let documentID = activeDocumentForPane { session.addImage(image, documentID: documentID, pageIndex: activeIndex) }
            }, onReject: { showPhotos = false; message = "تعذّر تحميل الصورة المحددة." })
        }
        .fullScreenCover(isPresented: $showCamera) {
            BoardCameraCapture(onCapture: { image in insertCapturedPhoto(image) }, onCancel: { showCamera = false }).ignoresSafeArea()
        }
        .alert("Board", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("حسناً", role: .cancel) {} } message: { Text(message ?? "") }
        .alert("Board", isPresented: Binding(get: { recorder.errorMessage != nil }, set: { if !$0 { recorder.errorMessage = nil } })) { Button("حسناً", role: .cancel) {} } message: { Text(recorder.errorMessage ?? "") }
        .alert("اكتمل فيديو شرح Muse", isPresented: $lessonRecorder.showCompletion) {
            if lessonRecorder.lastFileURL != nil {
                Button("مشاركة / حفظ") { lessonRecorder.showShare = true }
            }
            Button("حسناً", role: .cancel) {}
        } message: { Text(lessonRecorder.lastSummary) }
        .sheet(isPresented: $lessonRecorder.showShare) {
            if let url = lessonRecorder.lastFileURL { LessonShareSheet(fileURL: url) }
        }
        .overlay(alignment: .bottom) {
            if lessonRecorder.isRendering {
                HStack(spacing: 12) {
                    ProgressView(value: lessonRecorder.progress).frame(width: 140)
                    Text(lessonRecorder.statusMessage).font(.footnote)
                    Button("إلغاء") { lessonRecorder.cancel() }.font(.footnote.bold())
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 18)
            }
        }
        .onChange(of: session.documents) { library.syncDocuments(session.documents) }
        .onChange(of: showPageList) { _, newValue in if newValue { showDeletedPages = false } }
        .onAppear {
            loadLastToolForActiveDocument()
            // Muse يستطيع تبديل أداة المحرر عبر MCP/الترحيل (set_tool).
            MCPBridge.shared.setToolHandler = { newTool in tool = newTool }
        }
        .onChange(of: activeDocumentForPane) { _, _ in loadLastToolForActiveDocument() }
        .onChange(of: tool) { _, newTool in if let documentID = activeDocumentForPane { session.setLastTool(newTool, for: documentID) } }
    }
    
    private func commitPageText() {
        guard let id = activeTextId, let docID = activeDocumentForPane else { return }
        session.updateText(id: id, text: activeTextString, documentID: docID, pageIndex: activeTextPageIndex)
        activeTextId = nil
        activeTextString = ""
    }
    
    private func loadLastToolForActiveDocument() { guard let documentID = activeDocumentForPane else { return }; let stored = session.lastTool(for: documentID); if stored != tool { tool = stored } }
    
    @ViewBuilder
    private var editorArea: some View {
        if let firstDocumentID = firstDocumentID {
            if splitEnabled, let secondDocumentID = secondDocumentID { splitEditorArea(firstDocID: firstDocumentID, secondDocID: secondDocumentID) }
            else { pagePane(documentID: firstDocumentID, pageIndex: $session.activePageIndex, pane: 0) }
        } else { BoardEmptyState(title: "لا يوجد ملف مفتوح", systemImage: "doc") }
    }
    
    private func splitEditorArea(firstDocID: UUID, secondDocID: UUID) -> some View {
        GeometryReader { geometry in
            let currentRatio = dragSplitRatio ?? splitRatio
            ZStack(alignment: .top) {
                VStack(spacing: 8) {
                    pagePane(documentID: firstDocID, pageIndex: $session.activePageIndex, pane: 0).frame(height: max((geometry.size.height - 8) * currentRatio, 0))
                    pagePane(documentID: secondDocID, pageIndex: $session.secondaryPageIndex, pane: 1).frame(height: max((geometry.size.height - 8) * (1 - currentRatio), 0))
                }
                ZStack { Capsule().fill(Color(uiColor: .tertiarySystemFill)).frame(width: 60, height: 16); Capsule().fill(Color.gray.opacity(0.8)).frame(width: 40, height: 4) }.contentShape(Rectangle()).frame(width: 100, height: 30).position(x: geometry.size.width / 2, y: (geometry.size.height - 8) * currentRatio + 4).gesture(DragGesture().updating($dragSplitRatio) { value, state, _ in let newRatio = splitRatio + (value.translation.height / (geometry.size.height - 8)); state = min(max(newRatio, 0.1), 0.9) }.onEnded { value in let newRatio = splitRatio + (value.translation.height / (geometry.size.height - 8)); splitRatio = min(max(newRatio, 0.1), 0.9) })
            }
        }
    }
    
    private func pagePane(documentID: UUID, pageIndex: Binding<Int>, pane: Int) -> some View {
        BoardPageEditor(session: session, documentID: documentID, pageIndex: pageIndex, tool: $tool, activeTextId: $activeTextId, activeTextString: $activeTextString, penColor: penColor, highlighterColor: highlighterColor, highlighterWidth: highlighterWidth, eraseHighlighterWithEraser: eraseHighlighterWithEraser, fingerDrawing: fingerDrawing, shapeRecognitionEnabled: shapeRecognitionEnabled, handwritingEnabled: handwritingEnabled, recognitionLanguage: recognitionLanguage, pointerController: pointerController, deleteSelectionRequest: deleteSelectionRequest, reportMessage: { newMessage in message = newMessage }, onTextTap: { rect, textId in
            activeTextId = textId; activeTextPageIndex = pageIndex.wrappedValue
            if let doc = session.document(documentID), doc.pages.indices.contains(pageIndex.wrappedValue), let textItem = doc.pages[pageIndex.wrappedValue].extras.texts.first(where: { $0.id == textId }) { activeTextString = textItem.text } else { activeTextString = "" }
        }, onDoneEditing: { if let id = activeTextId { session.updateText(id: id, text: activeTextString, documentID: documentID, pageIndex: pageIndex.wrappedValue) }; activeTextId = nil; activeTextString = "" }).contentShape(Rectangle()).onTapGesture { activePane = pane }
    }
    
    private var bottomToolbar: some View {
        HStack(spacing: 8) {
            if showPageList { pageListTrashButton } else { ForEach(toolbarOrder) { item in toolbarItemView(item) } }
            Spacer(minLength: 0)
            if !showPageList { pageNavigationCluster }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 50).background(.bar).environment(\.layoutDirection, .leftToRight)
    }

    /// تراجع يساراً، ثم سهما الصفحات عمودياً (السابق ↑ فوق التالي ↓ مباشرة)، ثم إعادة يميناً.
    /// لا ضغط مطوّل لتقليب الصفحات.
    private var pageNavigationCluster: some View {
        HStack(spacing: 6) {
            NavigationButtonView(icon: "arrow.uturn.backward", tap: { undoActivePage() })
            VStack(spacing: 2) {
                NavigationButtonView(icon: "chevron.up", compact: true, tap: { previousPage() })
                NavigationButtonView(icon: "chevron.down", compact: true, tap: { nextPageOrCreate() })
            }
            NavigationButtonView(icon: "arrow.uturn.forward", tap: { redoActivePage() })
        }
    }
    
    private var pageListTrashButton: some View { Button { withAnimation { showDeletedPages.toggle() } } label: { Image(systemName: showDeletedPages ? "doc.text" : "trash").font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40).background(showDeletedPages ? Color.accentColor : Color(uiColor: .secondarySystemBackground)).foregroundStyle(showDeletedPages ? Color.white : Color.primary).clipShape(Circle()) } }
    @ViewBuilder private func toolbarItemView(_ item: ToolbarItemID) -> some View {
        switch item {
        case .pages: editorToolbarButton(selected: showPageList, icon: "square.grid.2x2", action: { withAnimation { showPageList = true } }, longPress: { session.save(); library.syncDocuments(session.documents); onBackToLibrary() })
        case .split: editorToolbarButton(selected: splitEnabled, icon: "rectangle.split.1x2", action: { showSplitOptions = true }, longPress: { sameDocumentInSplit.toggle() })
        case .record: editorToolbarButton(selected: recorder.isRecording, icon: recorder.isRecording ? "stop.circle.fill" : "record.circle", action: { recorder.toggleRecording() }, longPress: { showRecordings = true })
        case .audioRecord: editorToolbarButton(selected: audioRecorder.isRecording, icon: audioRecorder.isRecording ? "stop.circle.fill" : AudioAnchorIcon.systemName, action: { toggleAudioRecording() }, longPress: nil)
        case .camera: editorToolbarButton(selected: false, icon: "camera", action: { openCamera() }, longPress: { commitPageText(); showPhotos = true })
        case .shapes: editorToolbarButton(selected: false, icon: "square.on.circle", action: { commitPageText(); showShapeGallery = true }, longPress: nil)
        case .tables: editorToolbarButton(selected: false, icon: "tablecells", action: { commitPageText(); showTableGallery = true }, longPress: nil)
        case .search: editorToolbarButton(selected: false, icon: "magnifyingglass", action: { commitPageText(); showSearch = true }, longPress: nil)
        case .select: editorToolbarButton(selected: tool == .select, icon: BoardTool.select.systemImage, action: { tool = (tool == .select) ? .none : .select }, longPress: { showYouTube = true })
        case .pen: editorToolbarButton(selected: tool == .pen, icon: BoardTool.pen.systemImage, action: { tool = (tool == .pen) ? .none : .pen }, longPress: { tool = .pen; showPenSettings = true })
        case .highlighter: editorToolbarButton(selected: tool == .highlighter, icon: BoardTool.highlighter.systemImage, action: { tool = (tool == .highlighter) ? .none : .highlighter }, longPress: { tool = .highlighter; showHighlighterSettings = true })
        case .pointer: pointerToolbarButton
        case .prev: NavigationButtonView(icon: "chevron.up", tap: { previousPage() })
        case .next: NavigationButtonView(icon: "chevron.down", tap: { nextPageOrCreate() })
        case .muse:
            // أيقونة Muse: نقر يفتح نافذة المحادثة في النصف العلوي، وضغط مطوّل ينسخ معلومات الربط.
            editorToolbarButton(selected: showMCPPanel, icon: "sparkles", action: {
                commitPageText()
                mcpServer.start()
                withAnimation { showMCPPanel.toggle() }
            }, longPress: {
                mcpServer.start()
                mcpServer.copyConnectionInfo()
                message = "نُسخت معلومات الربط التلقائي كاملة (الرمز + موضوعا ntfy). الصقها عند Muse في أول ربط فقط؛ بعدها يعمل الربط تلقائياً بلا نفق عند فتح التطبيق."
            })
            .overlay(alignment: .topTrailing) {
                Circle().fill(museRelay.isConnected ? Color.green : Color.gray.opacity(0.6))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .offset(x: 2, y: -2)
            }
            .accessibilityLabel("Muse MCP")
        case .settings: editorToolbarButton(selected: false, icon: "slider.horizontal.3", action: { showPageSettings = true }, longPress: nil)
        }
    }
}

extension BoardEditorView {

    private func editorToolbarButton(selected: Bool, icon: String, action: @escaping () -> Void, longPress: (() -> Void)?) -> some View {
        NavigationButtonView(icon: icon, selected: selected, tap: action, longPress: longPress)
    }

    private var pointerToolbarButton: some View {
        editorToolbarButton(selected: tool == .mouse, icon: "cursorarrow", action: { tool = tool == .mouse ? .none : .mouse }, longPress: nil)
    }

    private var activeIndexBinding: Binding<Int> { activePane == 0 ? $session.activePageIndex : $session.secondaryPageIndex }

    private func previousPage() {
        commitPageText()
        activeIndexBinding.wrappedValue = max(activeIndex - 1, 0)
    }

    private func nextPageOrCreate() {
        commitPageText()
        guard let id = activeDocumentForPane, let document = session.document(id), document.pages.indices.contains(activeIndex) else { return }
        if activeIndex + 1 < document.pages.count {
            activeIndexBinding.wrappedValue = activeIndex + 1
        } else {
            let current = document.pages[activeIndex]
            var page = BoardPageData()
            page.pageSize = current.pageSize
            page.margins = current.margins
            page.lineSpacing = current.lineSpacing
            page.background = current.background
            activeIndexBinding.wrappedValue = session.addPage(to: id, after: activeIndex, page: page)
        }
    }

    private func openCamera() {
        commitPageText()
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { message = "الكاميرا غير متاحة على هذا الجهاز."; return }
        showCamera = true
    }

    /// يدرج الصورة الملتقطة تلقائياً في الصفحة الحالية بأعلى دقة (JPEG بجودة عالية).
    private func insertCapturedPhoto(_ image: UIImage) {
        showCamera = false
        guard let documentID = activeDocumentForPane else { return }
        session.addImage(image, documentID: documentID, pageIndex: activeIndex, preferJPEG: true)
    }

    /// تسجيل صوتي فقط؛ عند الإيقاف توضع مرساة على أول سطر في الصفحة الحالية ويمكن سحبها لأي سطر.
    private func toggleAudioRecording() {
        commitPageText()
        audioRecorder.toggleRecording { fileName in
            guard let documentID = activeDocumentForPane,
                  let document = session.document(documentID),
                  document.pages.indices.contains(activeIndex) else { return }
            let page = document.pages[activeIndex]
            let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
            let lineHeight = max(PageMetrics.fontSize * page.lineSpacing, 1)
            let point = CGPoint(x: writable.minX + 20, y: writable.minY + lineHeight / 2)
            session.addAudioAnchor(fileName: fileName, documentID: documentID, pageIndex: activeIndex, point: point)
        }
    }

    private func undoActivePage() { if !session.undoImageEdit() { undoManager?.undo() } }

    private func redoActivePage() { if !session.redoImageEdit() { undoManager?.redo() } }
}

struct NavigationButtonView: View {
    let icon: String
    var selected = false
    var compact = false
    let tap: () -> Void
    var longPress: (() -> Void)? = nil

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: compact ? 13 : 17, weight: .medium))
            .frame(width: 40, height: compact ? 23 : 40)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.accentColor : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .onLongPressGesture { longPress?() }
    }
}

struct SecondDocumentPickerView: View {
    @ObservedObject var session: EditorSession
    let onPick: (UUID) -> Void
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            List(session.documents) { document in
                Button { onPick(document.id) } label: {
                    HStack {
                        Image(systemName: "doc.text").foregroundStyle(.secondary)
                        Text(document.name).foregroundStyle(Color.primary)
                        Spacer()
                        if session.secondaryDocumentID == document.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("اختر الملف الثاني")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { onClose() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
