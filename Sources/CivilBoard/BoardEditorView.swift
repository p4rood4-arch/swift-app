import SwiftUI
import UIKit

/// ملاحظة: حالة handwriting باقية للتوافق فقط (ترتيب محفوظ قديم
/// وMCP tap_toolbar)؛ لا زر مستقل لها في الشريط بعد الآن، إذ
/// انتقل تحويل خط اليد إلى خيارات القلم العادي، وتُصفّى من
/// toolbarOrder فلا تُرسم أبداً.
enum ToolbarItemID: String, CaseIterable, Identifiable {
    case pages, split, record, audioRecord, camera, insert, shapes, tables, select, pen, handwriting, highlighter, pointer, prev, next, settings, search, muse
    var id: String { rawValue }
    var systemImage: String { switch self { case .pages: return "square.grid.2x2"; case .split: return "rectangle.split.1x2"; case .record: return "record.circle"; case .audioRecord: return AudioAnchorIcon.systemName; case .camera: return "camera"; case .insert: return "plus"; case .shapes: return "square.on.circle"; case .tables: return "tablecells"; case .search: return "magnifyingglass"; case .select: return "cursorarrow.rays"; case .pen: return "pencil.tip"; case .handwriting: return "scribble.variable"; case .highlighter: return "highlighter"; case .pointer: return "cursorarrow.rays"; case .prev: return "chevron.backward"; case .next: return "chevron.forward"; case .settings: return "slider.horizontal.3"; case .muse: return "sparkles" } }
    var displayName: String { switch self { case .pages: return "قائمة الصفحات"; case .split: return "تقسيم الشاشة"; case .record: return "تسجيل فيديو وصوت"; case .audioRecord: return "تسجيل صوتي"; case .camera: return "الكاميرا"; case .insert: return "إدراج"; case .shapes: return "الأشكال"; case .tables: return "الجداول"; case .search: return "بحث"; case .select: return "التحديد/الكتابة"; case .pen: return "القلم"; case .handwriting: return "خط اليد إلى نص"; case .highlighter: return "الهايلايتر"; case .pointer: return "السهم والليزر"; case .prev: return "السابق"; case .next: return "التالي"; case .settings: return "إعدادات الصفحة"; case .muse: return "Muse (MCP)" } }
}

private struct PendingCapturedPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
    let documentID: UUID
    let pageIndex: Int
    let pane: Int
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
    /// «الكتابة بالقلم فقط» مفعّلة افتراضياً بمفتاح جديد: قيمة
    /// CivilBoard.FingerDrawing القديمة (لو كانت مفعّلة) تُتجاهل
    /// تماماً، فلا يكتب الإصبع أبداً إلا إن أطفأها عمر من الإعدادات.
    @AppStorage("CivilBoard.PencilOnlyWriting") private var pencilOnlyWriting = true
    @State private var shapeRecognitionEnabled = false
    @AppStorage("CivilBoard.HandwritingEnabled") private var handwritingEnabled: Bool = false
    @State private var recognitionLanguage = "auto"
    @State private var splitEnabled = false
    @State private var sameDocumentInSplit = true
    @State private var splitRatio: CGFloat = 0.5
    @GestureState private var dragSplitRatio: CGFloat? = nil
    @State private var showSecondDocPicker = false
    @AppStorage("CivilBoard.YT.Open") private var showYouTube = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var capturedPhotoAwaitingChoice: PendingCapturedPhoto?
    @AppStorage("CivilBoard.PageZoom") private var pageZoom: Double = 1
    @State private var showRecordings = false
    @State private var showAudioClips = false
    @State private var showPageList = false
    @State private var showDeletedPages = false
    @State private var showSelectActions = false
    @State private var showPenSettings = false
    @State private var showHighlighterSettings = false
    @State private var showPageSettings = false
    @State private var showSearch = false
    @State private var showAIModelPicker = false
    @State private var showShapeGallery = false
    @State private var showInsertMenu = false
    @State private var showGalleryImporter = false
    @State private var showFileImporter = false
    @State private var showDrawingInsert = false
    @State private var showVideoEditor = false
    @State private var videoEditorInitialURL: URL?
    @State private var videoEditorInitialTitle = "فيديو"
    @StateObject private var lessonRecorder = LessonVideoRecorder.shared
    /// حالة نافذة Muse المشتركة مع أدوات MCP: Muse يحرك نافذته بنفسه عبر الربط وعمر يتفرج.
    @ObservedObject private var museWindow = ClaudeWindowState.shared
    @StateObject private var mcpServer = MCPServerManager.shared
    @StateObject private var museRelay = MuseRelayManager.shared
    @StateObject private var audioRecorder = AudioAnchorRecorder.shared
    @AppStorage("CivilBoard.ToolbarOrder") private var toolbarOrderString: String = "pages,split,record,audioRecord,camera,insert,shapes,tables,select,pen,highlighter,pointer,search,muse,settings"
    @State private var deleteSelectionRequest = 0
    /// ورقة تالية تنتظر انتهاء إغلاق الورقة الحالية فعلاً،
    /// بدل مؤقّت ثابت قد يفتحها مبكراً فتضيع أو متأخراً فتبدو
    /// النقرة ميتة.
    @State private var pendingSheetOpen: (() -> Void)?
    @State private var pendingSheetDeadline: Date?
    @State private var activePane = 0
    
    // Text editing states
    @State private var activeTextId: UUID? = nil
    @State private var activeTextString: String = ""
    @State private var activeTextPageIndex: Int = 0
    /// مستند النص النشط نفسه: الإغلاق يحفظ فيه هو، لا في أي
    /// لوحة/مستند صار نشطاً بعد فتح الكيبورد.
    @State private var activeTextDocumentID: UUID? = nil
    
    @StateObject private var recorder = ScreenRecorder()
    @StateObject private var pointerController = PointerController()
    
    private var toolbarOrder: [ToolbarItemID] {
        // الترتيب من الإعدادات/MCP (set_toolbar_order)؛ الناقص يُلحق بالافتراضي.
        // أسهم الصفحات والتراجع/الإعادة في مجموعة عمودية منفصلة أسفل الشريط.
        let fallback: [ToolbarItemID] = [.pages, .split, .record, .audioRecord, .camera, .insert, .shapes, .tables, .select, .pen, .highlighter, .pointer, .search, .muse, .settings]
        var result: [ToolbarItemID] = []
        for raw in toolbarOrderString.split(separator: ",") {
            let id = raw.trimmingCharacters(in: .whitespaces)
            // handwriting في ترتيب قديم/MCP تُتجاهل هنا فلا تظهر
            // كزر مستقل ولا تكسر فكّ الترتيب.
            if let item = ToolbarItemID(rawValue: id), item != .prev, item != .next,
               item != .handwriting, !result.contains(item) {
                result.append(item)
            }
        }
        // زر الإدراج جديد: إن غاب من الترتيب المحفوظ قديماً يُدرج بعد الكاميرا
        // في موضع بارز، لا في آخر الشريط.
        if !result.contains(.insert), !result.isEmpty {
            if let cameraIndex = result.firstIndex(of: .camera) {
                result.insert(.insert, at: cameraIndex + 1)
            } else {
                result.insert(.insert, at: min(4, result.count))
            }
        }
        for item in fallback where !result.contains(item) { result.append(item) }
        return result
    }
    
    private var firstDocumentID: UUID? { session.activeDocumentID ?? session.documents.first?.id }
    private var secondDocumentID: UUID? {
        if sameDocumentInSplit { return firstDocumentID }
        return session.secondaryDocumentID ?? session.documents.dropFirst().first?.id ?? firstDocumentID
    }
    private var activeDocumentForPane: UUID? { activePane == 0 ? firstDocumentID : secondDocumentID }
    private var activeIndex: Int { activePane == 0 ? session.activePageIndex : session.secondaryPageIndex }
    

    // MARK: - Muse window frame clamping (always fully on-screen, >= 8pt margins)
    // الحساب والتقييد في ClaudeWindowState المشتركة مع أدوات MCP (set_window وغيرها).
    private func museClampedValues(x: Double, y: Double, w: Double, h: Double, width W: CGFloat, height H: CGFloat) -> (x: Double, y: Double, w: Double, h: Double) {
        ClaudeWindowState.clampedValues(x: x, y: y, w: w, h: h, width: W, height: H)
    }

    private func applyMuseFrame(x: Double, y: Double, w: Double, h: Double, width W: CGFloat, height H: CGFloat) {
        museWindow.apply(x: x, y: y, w: w, h: h, width: W, height: H)
    }

    private func clampMuseFrame(width W: CGFloat, height H: CGFloat) {
        museWindow.clamp(width: W, height: H)
    }

    private func resetMuseFrame(width W: CGFloat, height H: CGFloat) {
        museWindow.reset(width: W, height: H)
    }

    /// Persisted frame validation: any part off-screen / invalid size resets to top-half.
    private func validateMuseFrame(width W: CGFloat, height H: CGFloat) {
        museWindow.validate(width: W, height: H)
    }

    var body: some View {
        editorWithSheets
        .sheet(isPresented: $showPhotos, onDismiss: { runPendingSheetOpen() }) {
            BoardPhotoVideoImporter(onPickImage: { image in
                showPhotos = false
                insertImage(image)
            }, onPickVideo: { fileName, aspectRatio in
                showPhotos = false
                insertVideo(fileName: fileName, aspectRatio: aspectRatio)
            }, onReject: { showPhotos = false })
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            // بلا حوار وسيط: الصورة الملتقطة تدخل الصفحة الحالية
            // مباشرة فور إغلاق الكاميرا.
            if let capturedPhotoAwaitingChoice {
                insertCapturedPhoto(capturedPhotoAwaitingChoice,
                                    asNewPage: false)
                self.capturedPhotoAwaitingChoice = nil
            }
            runPendingSheetOpen()
        }) {
            BoardVideoCameraCapture(onCaptureImage: { image in prepareCapturedPhotoChoice(image) },
                                    onCaptureVideo: { fileName, aspectRatio in
                showCamera = false
                insertVideo(fileName: fileName, aspectRatio: aspectRatio)
            }, onCancel: {
                capturedPhotoAwaitingChoice = nil
                showCamera = false
            }).ignoresSafeArea()
        }
        .sheet(isPresented: $lessonRecorder.showShare, onDismiss: { runPendingSheetOpen() }) {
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
        .onChange(of: lessonRecorder.showCompletion) { _, shown in
            if shown { lessonRecorder.showCompletion = false }
        }
        .onChange(of: session.documents) { library.syncDocuments(session.documents) }
        .onReceive(NotificationCenter.default.publisher(for: .civilBoardSettingsControl)) { note in
            let info = note.userInfo ?? [:]
            // fingerDrawing من MCP/قيم قديمة يُتجاهل عمداً: الإطفاء من إعدادات القلم فقط.
            if let v = info["shapeRecognition"] as? Bool { shapeRecognitionEnabled = v }
            if let v = info["handwriting"] as? Bool { handwritingEnabled = v }
            if let v = info["recognitionLanguage"] as? String { recognitionLanguage = v }
            if let v = info["penColorHex"] as? String, let c = UIColor(hex: v) { penColor = c }
            if let v = info["highlighterColorHex"] as? String, let c = UIColor(hex: v) { highlighterColor = c }
            if let v = info["highlighterWidth"] as? Double { highlighterWidth = CGFloat(v) }
            if let v = info["eraseHighlighterWithEraser"] as? Bool { eraseHighlighterWithEraser = v }
        }
        // execute_action: نقر أزرار وفتح شاشات/إعدادات عن بُعد (MCPToolsExtra7).
        .onReceive(NotificationCenter.default.publisher(for: .civilBoardUIControl)) { note in
            handleUIControl(note.userInfo ?? [:])
        }
        .onAppear {
            // ترحيل آمن: حذف handwriting من الترتيب المحفوظ قديماً
            // (صار داخل القلم) مع إبقاء بقية الترتيب كما هو تماماً.
            let savedOrderTokens = toolbarOrderString.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0 != ToolbarItemID.handwriting.rawValue }
            if !savedOrderTokens.isEmpty,
               savedOrderTokens.joined(separator: ",") != toolbarOrderString {
                toolbarOrderString = savedOrderTokens.joined(separator: ",")
            }
            let defaults = UserDefaults.standard
            if let hex = defaults.string(forKey: "CivilBoard.PenColorHex"),
               let c = UIColor(hex: hex) { penColor = c }
            if let hex = defaults.string(forKey: "CivilBoard.HighlighterColorHex"),
               let c = UIColor(hex: hex) { highlighterColor = c }
            let savedWidth = defaults.double(forKey: "CivilBoard.HighlighterWidth")
            if savedWidth > 0 { highlighterWidth = CGFloat(savedWidth) }
            // لا نقرأ CivilBoard.FingerDrawing القديم أبداً (انظر pencilOnlyWriting).
            // التعرف على الأشكال مفعّل افتراضياً كما طلب عمر (رسم + توقف = شكل مثالي)؛
            // إيقافه الصريح من الإعدادات يبقى محفوظاً.
            shapeRecognitionEnabled = defaults.object(forKey: "CivilBoard.ShapeRecognition") as? Bool ?? true
            if let lang = defaults.string(forKey: "CivilBoard.RecognitionLanguage") {
                recognitionLanguage = lang
            }
            loadLastToolForActiveDocument()
            // Muse يستطيع تبديل أداة المحرر عبر MCP/الترحيل (set_tool).
            MCPBridge.shared.setToolHandler = { newTool in tool = newTool }
        }
        .onChange(of: activeDocumentForPane) { _, _ in loadLastToolForActiveDocument() }
        .onChange(of: tool) { _, newTool in if newTool != .mouse { pointerController.clearLaser(); pointerController.clearSelection() }; if let documentID = activeDocumentForPane { session.setLastTool(newTool, for: documentID) } }
        // عقد تحرير فيديو مضمّن/تسجيل: BoardVideoPlaybackCenter.requestEdit
        .onReceive(NotificationCenter.default.publisher(for: .civilBoardEditVideo)) { note in
            let info = note.userInfo ?? [:]
            commitPageText()
            if let fileName = info["fileName"] as? String {
                videoEditorInitialURL = BoardVideoStore.fileURL(for: fileName)
            } else if let urlPath = info["urlPath"] as? String {
                videoEditorInitialURL = URL(fileURLWithPath: urlPath)
            } else {
                videoEditorInitialURL = nil
            }
            videoEditorInitialTitle = info["title"] as? String ?? "فيديو"
            presentSheet { showVideoEditor = true }
        }
        // زر الجدول في شريط تنسيق الكيبورد: إدراج فوري مثل Pages،
        // بلا معرض ولا خيارات ولا ورقة وسيطة.
        .onReceive(NotificationCenter.default.publisher(for: .civilBoardInsertTable)) { _ in
            insertTableNow()
        }
    }

    private var editorWithSheets: some View {
        editorCore
        .sheet(isPresented: $showPenSettings, onDismiss: { runPendingSheetOpen() }) { PenSettingsView(penColor: $penColor, pencilOnlyWriting: $pencilOnlyWriting, shapeRecognitionEnabled: $shapeRecognitionEnabled, handwritingEnabled: $handwritingEnabled, recognitionLanguage: $recognitionLanguage, highlighterWidthReadOnly: highlighterWidth, toolbarOrderString: $toolbarOrderString) }
        .sheet(isPresented: $showHighlighterSettings, onDismiss: { runPendingSheetOpen() }) { HighlighterSettingsView(highlighterColor: $highlighterColor, highlighterWidth: $highlighterWidth, eraseHighlighterWithEraser: $eraseHighlighterWithEraser) }
        .sheet(isPresented: $showPageSettings, onDismiss: { runPendingSheetOpen() }) { if let docID = activeDocumentForPane { PageSettingsView(session: session, documentID: docID, pageIndex: activeIndex) } }
        .sheet(isPresented: $showSecondDocPicker, onDismiss: { runPendingSheetOpen() }) {
            SecondDocumentPickerView(session: session, onPick: { id in
                session.secondaryDocumentID = id
                session.secondaryPageIndex = 0
                sameDocumentInSplit = false
                splitEnabled = true
                showSecondDocPicker = false
            }, onClose: { showSecondDocPicker = false })
        }
        .sheet(isPresented: $showRecordings, onDismiss: { runPendingSheetOpen() }) { RecordingLibraryView(recorder: recorder) }
        .sheet(isPresented: $showAudioClips, onDismiss: { runPendingSheetOpen() }) { AudioClipsLibraryView() }
        .sheet(isPresented: $showShapeGallery, onDismiss: { runPendingSheetOpen() }) {
            BoardShapeGalleryView { kind in
                commitPageText()
                if let documentID = activeDocumentForPane { session.addShape(kind: kind, documentID: documentID, pageIndex: activeIndex) }
            }
        }
        .sheet(isPresented: $showInsertMenu, onDismiss: { runPendingSheetOpen() }) {
            InsertMenuView(
                onShapes: { presentSheet { commitPageText(); showShapeGallery = true } },
                onTables: { showInsertMenu = false; insertTableNow() },
                onTemplate: { template in
                    showInsertMenu = false
                    commitPageText()
                    if let documentID = activeDocumentForPane {
                        session.applyTemplate(template, documentID: documentID, pageIndex: activeIndex)
                    }
                },
                onPhotoVideo: { presentSheet { commitPageText(); showPhotos = true } },
                onCamera: { presentSheet { openCamera() } },
                onRecordAudio: {
                    showInsertMenu = false
                    toggleAudioRecording()
                },
                onWebVideo: {
                    showInsertMenu = false
                    showYouTube = true
                },
                onVideoEditor: { presentSheet {
                    commitPageText()
                    videoEditorInitialURL = nil
                    videoEditorInitialTitle = "فيديو"
                    showVideoEditor = true
                } },
                onGallery: { presentSheet { commitPageText(); showGalleryImporter = true } },
                onFile: { presentSheet { commitPageText(); showFileImporter = true } },
                onDrawing: { presentSheet { commitPageText(); showDrawingInsert = true } },
                onClose: { showInsertMenu = false }
            )
        }
        .sheet(isPresented: $showGalleryImporter, onDismiss: { runPendingSheetOpen() }) {
            BoardGalleryImporter(onPickImages: { images in
                showGalleryImporter = false
                insertGalleryImages(images)
            }, onReject: { showGalleryImporter = false })
        }
        .sheet(isPresented: $showFileImporter, onDismiss: { runPendingSheetOpen() }) {
            BoardFileImporter(onPickImage: { image in
                showFileImporter = false
                insertImage(image)
            }, onPickVideo: { fileName, aspectRatio in
                showFileImporter = false
                insertVideo(fileName: fileName, aspectRatio: aspectRatio)
            }, onReject: { showFileImporter = false })
        }
        .sheet(isPresented: $showDrawingInsert, onDismiss: { runPendingSheetOpen() }) {
            DrawingInsertView(onInsert: { image in
                showDrawingInsert = false
                insertImage(image)
            }, onCancel: { showDrawingInsert = false })
        }
        .sheet(isPresented: $showVideoEditor, onDismiss: { runPendingSheetOpen() }) {
            VideoEditorView(
                initialFileURL: videoEditorInitialURL,
                initialTitle: videoEditorInitialTitle,
                onInsertExported: { fileName, aspectRatio in
                    showVideoEditor = false
                    insertVideo(fileName: fileName, aspectRatio: aspectRatio)
                },
                onClose: { showVideoEditor = false })
        }
        .sheet(isPresented: $showAIModelPicker, onDismiss: { runPendingSheetOpen() }) {
            AIModelPickerView()
        }
        .sheet(isPresented: $showSearch, onDismiss: { runPendingSheetOpen() }) {
            LibrarySearchView(session: session) { documentID, pageIndex in
                session.openDocument(documentID)
                session.activePageIndex = pageIndex
                activePane = 0
                showSearch = false
            }
        }
    }


    private var editorCore: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                if showPageList, let docID = activeDocumentForPane {
                    PageListView(session: session, documentID: docID, selectedPageIndex: activePane == 0 ? $session.activePageIndex : $session.secondaryPageIndex, showDeletedPages: $showDeletedPages, onClose: { showPageList = false })
                } else {
                    editorArea
                }
            }
            .clipped()
            // مساحة ثابتة أسفل المحرر بقدر الكيبورد حتى لا يغطي الصفحة.
            if activeTextId != nil {
                Color.clear.frame(height: UIScreen.main.bounds.width * 776 / 2576)
            }

            // الشريط السفلي يعود عند إغلاق الكيبورد
            if activeTextId == nil { bottomToolbar }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .overlay { museWindowOverlay }
        // النافذة العائمة مثل يوتيوب فوق الصفحات والشريط السفلي وتحت
        // الكيبورد (zIndex الكيبورد 300)؛ تضع نفسها بنفسها وتُسحب
        // وتُحجَّم، وتستمر عند التمرير ولا تتوقف إلا بيد عمر.
        .overlay {
            BoardVideoMiniPlayerView()
                .zIndex(200)
        }
        // الكيبورد ثابت أسفل الشاشة بحجم ثابت فوق النوافذ العائمة:
        // فتح نافذة أو تصغيرها لا يحرّكه ولا يصغّره أبداً.
        .overlay(alignment: .bottom) {
            if activeTextId != nil {
                GlobalKeyboardView(text: $activeTextString, fixedScreenSize: true) {
                    commitPageText()
                }
                .frame(maxWidth: .infinity)
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.move(edge: .bottom))
                .zIndex(300)
            }
        }
        .preferredColorScheme(.light)
        .environment(\.layoutDirection, .rightToLeft)
        .animation(.easeInOut(duration: 0.25),
                   value: activeTextId != nil)
        .onReceive(NotificationCenter.default.publisher(for: .civilBoardSplitControl)) { note in
            let info = note.userInfo ?? [:]
            if let enabled = info["enabled"] as? Bool { splitEnabled = enabled; if !enabled { activePane = 0 } }
            if let same = info["sameDocument"] as? Bool { sameDocumentInSplit = same }
            if let ratio = info["ratio"] as? Double { splitRatio = CGFloat(min(max(ratio, 0.1), 0.9)) }
        }
    }

    
    @ViewBuilder
    private var museWindowOverlay: some View {
            if museWindow.isVisible {
                GeometryReader { geometry in
                    let W = geometry.size.width, H = geometry.size.height
                    let mx = Double(8 / max(W, 1))
                    let my = Double(8 / max(H, 1))
                    // Render with clamped values so the window is never drawn off-screen,
                    // even before onAppear validation runs.
                    let disp = museClampedValues(x: museWindow.x, y: museWindow.y, w: museWindow.w, h: museWindow.h, width: W, height: H)
                    let panelW = museWindow.minimized ? min(max(W * CGFloat(disp.w), 340), max(W - 16, 200)) : W * CGFloat(disp.w)
                    let panelH = museWindow.minimized ? min(max(H * CGFloat(disp.h), 360), max(H - 16, 220)) : H * CGFloat(disp.h)
                    let centerX = min(max(W * CGFloat(disp.x + disp.w / 2), 178), max(W - 178, 178))
                    let centerY = min(max(H * CGFloat(disp.y + disp.h / 2), 188), max(H - 188, 188))
                    // السحب الحي داخل اللوحة (offset/scaleEffect)؛ هنا تثبيت واحد في النهاية فقط.
                    MuseChatPanelView(onClose: { withAnimation { museWindow.isVisible = false } },
                        onDragEnded: { delta in
                            let maxH = max(1 - my - disp.y, 0.18)
                            let newH = min(max(disp.h + Double(delta / max(H, 1)), 0.18), maxH)
                            applyMuseFrame(x: disp.x, y: disp.y, w: disp.w, h: newH, width: W, height: H)
                        }, onSnapToHalf: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                resetMuseFrame(width: W, height: H)
                            }
                        }, onMoveEnded: { t in
                            // Fully inside the screen (>= 8pt margins).
                            let newX = min(max(disp.x + Double(t.width / max(W, 1)), mx), max(mx, 1 - mx - disp.w))
                            let newY = min(max(disp.y + Double(t.height / max(H, 1)), my), max(my, 1 - my - disp.h))
                            applyMuseFrame(x: newX, y: newY, w: disp.w, h: disp.h, width: W, height: H)
                        }, onResizeEnded: { t, leading in
                            let maxH = max(1 - my - disp.y, 0.18)
                            let newH = min(max(disp.h + Double(t.height / max(H, 1)), 0.18), maxH)
                            if leading {
                                // Right edge stays fixed; left edge never crosses the margin.
                                let right = disp.x + disp.w
                                let maxW = max(right - mx, 0.24)
                                let newW = min(max(disp.w - Double(t.width / max(W, 1)), 0.24), maxW)
                                applyMuseFrame(x: right - newW, y: disp.y, w: newW, h: newH, width: W, height: H)
                            } else {
                                let maxW = max(1 - mx - disp.x, 0.24)
                                let newW = min(max(disp.w + Double(t.width / max(W, 1)), 0.24), maxW)
                                applyMuseFrame(x: disp.x, y: disp.y, w: newW, h: newH, width: W, height: H)
                            }
                        },
                        isMinimized: museWindow.minimized,
                        onToggleMinimize: {
                            museWindow.screenSize = CGSize(width: W, height: H)
                            museWindow.toggleMinimize(animated: true)
                        },
                        dragLimits: .onScreen(panelSize: CGSize(width: panelW, height: panelH),
                                              left: centerX - panelW / 2, top: centerY - panelH / 2,
                                              screen: geometry.size))
                    .frame(width: panelW, height: panelH)
                    .position(x: centerX, y: centerY)
                    .transition(.opacity)
                    .onAppear {
                        museWindow.screenSize = geometry.size
                        validateMuseFrame(width: W, height: H)
                    }
                    .onChange(of: geometry.size) { _, newSize in
                        // Rotation / resize: keep the whole window inside with 8pt margins.
                        museWindow.screenSize = newSize
                        clampMuseFrame(width: newSize.width, height: newSize.height)
                    }
                }
                // Physical coordinates always: x=0 is the physical LEFT edge,
                // even though the app environment is RTL (which flipped .position).
                // The panel re-applies RTL internally for its Arabic content.
                .environment(\.layoutDirection, .leftToRight)
            }
    }
    
    /// تقسيم مباشر بنقرة واحدة بلا حوار: تفعيل بنفس الملف أو
    /// إلغاء. اختيار ملف آخر من الضغط المطوّل على الزر نفسه.
    private func toggleSplit() {
        commitPageText()
        if splitEnabled {
            splitEnabled = false
            activePane = 0
        } else {
            sameDocumentInSplit = true
            splitEnabled = true
        }
    }

    private func commitPageText() {
        guard let id = activeTextId else { return }
        if let docID = activeTextDocumentID ?? activeDocumentForPane {
            session.updateText(id: id, text: activeTextString,
                               documentID: docID,
                               pageIndex: activeTextPageIndex)
        }
        activeTextId = nil
        activeTextString = ""
        activeTextDocumentID = nil
    }

    /// ربط النص النشط للوحة واحدة فقط: اللوحة غير النشطة ترى
    /// nil دائماً، فلا يُنشأ محرر نص ثانٍ ولا مؤشر ثانٍ عند
    /// تقسيم الشاشة بنفس الملف/الصفحة. الكتابة من لوحة أخرى
    /// تنقل النشاط إليها بعد حفظ النص السابق.
    private func activeTextBinding(pane: Int, documentID: UUID,
                                   index: Int) -> Binding<UUID?> {
        Binding(
            get: { pane == activePane ? activeTextId : nil },
            set: { newValue in
                if let newValue {
                    if pane != activePane, activeTextId != nil,
                       activeTextId != newValue {
                        commitPageText()
                    }
                    activePane = pane
                    activeTextId = newValue
                    activeTextDocumentID = documentID
                    activeTextPageIndex = index
                } else if pane == activePane,
                          activeTextDocumentID == documentID,
                          activeTextPageIndex == index {
                    activeTextId = nil
                }
            })
    }

    /// أي تفاعل في لوحة أخرى أثناء فتح الكيبورد يحفظ النص
    /// ويغلقه أولاً، فلا يبقى مؤشر في لوحة ومحرر في أخرى.
    private func activatePane(_ pane: Int) {
        if pane != activePane {
            if activeTextId != nil { commitPageText() }
            activePane = pane
        }
    }

    /// إدراج جدول فوري بنقرة واحدة في الصفحة الحالية (الشريط السفلي،
    /// قائمة الإدراج، وزر الكيبورد كلها هنا): بلا أي خيارات وسيطة.
    private func insertTableNow() {
        commitPageText()
        if let documentID = activeDocumentForPane {
            session.insertTable(documentID: documentID, pageIndex: activeIndex)
        }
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
                ZStack { Capsule().fill(Color(uiColor: .tertiarySystemFill)).frame(width: 60, height: 16); Capsule().fill(Color.gray.opacity(0.8)).frame(width: 40, height: 4) }.contentShape(Rectangle()).frame(width: 100, height: 30).position(x: geometry.size.width / 2, y: (geometry.size.height - 8) * currentRatio + 4).gesture(DragGesture().updating($dragSplitRatio) { value, state, _ in let newRatio = splitRatio + (value.translation.height / max(geometry.size.height - 8, 1)); state = min(max(newRatio, 0.1), 0.9) }.onEnded { value in let newRatio = splitRatio + (value.translation.height / max(geometry.size.height - 8, 1)); splitRatio = min(max(newRatio, 0.1), 0.9) })
            }
        }
    }
    
    /// تقليب عمودي حر: كل الصفحات مرتبة من الأعلى إلى الأسفل،
    /// ويصعد مهندس وينزل بالإصبع كما يشاء بلا أزرار تقليب.
    private func pagePane(documentID: UUID, pageIndex: Binding<Int>, pane: Int) -> some View {
        GeometryReader { geometry in
            if let document = session.document(documentID), !document.pages.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    // فراغ رفيع أنيق (8pt) بين الصفحات المتتالية بدل
                    // 18: حدود الصفحة تبقى واضحة بالخط الرفيع والظل
                    // الخفيف، وتتبع الصفحة الحالية والتمرير لصفحة
                    // يعتمدان على معرّفات الصفحات لا على المسافة.
                    LazyVStack(spacing: 8) {
                        ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                            singlePageEditor(documentID: documentID, index: index,
                                             activeIndex: pageIndex.wrappedValue, pane: pane)
                                .frame(width: geometry.size.width,
                                       height: displayedPageHeight(page: page, availableWidth: geometry.size.width))
                                .background(Color.white)
                                .overlay {
                                    Rectangle()
                                        .stroke(Color.black.opacity(0.10),
                                                lineWidth: 0.5)
                                        .allowsHitTesting(false)
                                }
                                .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                                .id(index)
                        }

                        Button {
                            addBlankPageAfterLast(documentID: documentID, pageIndex: pageIndex, pane: pane)
                        } label: {
                            Label("صفحة جديدة", systemImage: "plus.square.on.square")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 18)
                                .background(Color(uiColor: .secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 28)
                    }
                    .scrollTargetLayout()
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .scrollPosition(id: scrollPageBinding(pageIndex: pageIndex,
                                                      pageCount: document.pages.count),
                                anchor: .top)
                // التحديد والماوس يحتاجان السحب على الصفحة نفسها،
                // لذلك يتوقف تمرير الصفحات مؤقتاً أثناء هاتين الأداتين فقط.
                .scrollDisabled(tool == .select || tool == .mouse)
                .contentShape(Rectangle())
                .onTapGesture { activatePane(pane) }
            } else {
                BoardEmptyState(title: "تعذّر فتح الصفحة", systemImage: "doc.badge.exclamationmark")
            }
        }
    }

    private func displayedPageHeight(page: BoardPageData, availableWidth: CGFloat) -> CGFloat {
        let zoom = CGFloat(min(max(pageZoom, 0.4), 3))
        return max(availableWidth, 1) * page.pageSize.height / max(page.pageSize.width, 1) * zoom
    }

    private func scrollPageBinding(pageIndex: Binding<Int>, pageCount: Int) -> Binding<Int?> {
        Binding(
            get: { min(max(pageIndex.wrappedValue, 0), max(pageCount - 1, 0)) },
            set: { newValue in
                guard let newValue, newValue >= 0, newValue < pageCount,
                      newValue != pageIndex.wrappedValue else { return }
                if activeTextId != nil { commitPageText() }
                pageIndex.wrappedValue = newValue
            }
        )
    }

    private func singlePageEditor(documentID: UUID, index: Int, activeIndex: Int, pane: Int) -> some View {
        BoardPageEditor(session: session, documentID: documentID, pageIndex: .constant(index), tool: $tool, activeTextId: activeTextBinding(pane: pane, documentID: documentID, index: index), activeTextString: $activeTextString, penColor: penColor, highlighterColor: highlighterColor, highlighterWidth: highlighterWidth, eraseHighlighterWithEraser: eraseHighlighterWithEraser, pencilOnlyWriting: pencilOnlyWriting, shapeRecognitionEnabled: shapeRecognitionEnabled, handwritingEnabled: handwritingEnabled, recognitionLanguage: recognitionLanguage, pointerController: pointerController, deleteSelectionRequest: deleteSelectionRequest, reportMessage: { _ in }, onTextTap: { rect, textId in
            activePane = pane
            activeTextId = textId; activeTextPageIndex = index
            activeTextDocumentID = documentID
            if let doc = session.document(documentID), doc.pages.indices.contains(index), let textItem = doc.pages[index].extras.texts.first(where: { $0.id == textId }) { activeTextString = textItem.text } else { activeTextString = "" }
        }, onDoneEditing: {
            // إغلاق من صفحة/لوحة غير صاحبة النص يُتجاهل، فلا
            // يمسح نصاً نشطاً في مكان آخر ولا يكرره.
            guard pane == activePane,
                  activeTextDocumentID == documentID,
                  activeTextPageIndex == index else { return }
            commitPageText()
        }, isActivePage: pane == activePane && index == activeIndex, onInteraction: { activatePane(pane) })
    }

    private func addBlankPageAfterLast(documentID: UUID, pageIndex: Binding<Int>, pane: Int) {
        commitPageText()
        guard let document = session.document(documentID), let current = document.pages.last else { return }
        var page = BoardPageData()
        page.pageSize = current.pageSize
        page.margins = current.margins
        page.lineSpacing = current.lineSpacing
        page.background = current.background.kind == .plain ? current.background : .plain
        page.showsWritingGuides = current.showsWritingGuides
        activePane = pane
        pageIndex.wrappedValue = session.addPage(to: documentID,
                                                 after: document.pages.count - 1,
                                                 page: page)
    }
    
    private var bottomToolbar: some View {
        HStack(spacing: 8) {
            if showPageList { pageListTrashButton } else {
                // شريط قابل للتمرير: كل الأيقونات (ومنها الجداول) تصل إليها دائماً حتى بالوضع العمودي.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(toolbarOrder) { item in toolbarItemView(item) } }
                        .padding(.vertical, 2)
                }
            }
            Spacer(minLength: 0)
            if !showPageList { pageNavigationCluster }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 54).background(PagesTheme.groupedBackground).shadow(color: .black.opacity(0.08), radius: 10, y: -2).environment(\.layoutDirection, .leftToRight)
    }

    /// أُلغيت أزرار تقليب الصفحات؛ التقليب الآن بالتمرير العمودي الحر.
    /// يبقى التراجع يساراً والإعادة يميناً فقط.
    private var pageNavigationCluster: some View {
        HStack(spacing: 6) {
            NavigationButtonView(icon: "arrow.uturn.backward", tap: { undoActivePage() })
            NavigationButtonView(icon: "arrow.uturn.forward", tap: { redoActivePage() })
        }
    }
    
    private var pageListTrashButton: some View { Button { showDeletedPages.toggle() } label: { Image(systemName: showDeletedPages ? "doc.text" : "trash").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44).background(showDeletedPages ? PagesTheme.accent : Color(uiColor: .secondarySystemBackground)).foregroundStyle(showDeletedPages ? Color.white : Color.primary).clipShape(Circle()) } }
    @ViewBuilder private func toolbarItemView(_ item: ToolbarItemID) -> some View {
        switch item {
        case .pages: editorToolbarButton(selected: showPageList, icon: "square.grid.2x2", action: { if activeDocumentForPane != nil { showDeletedPages = false; showPageList = true } }, longPress: { session.save(); library.syncDocuments(session.documents); onBackToLibrary() })
        case .split: editorToolbarButton(selected: splitEnabled, icon: "rectangle.split.1x2", action: { toggleSplit() }, longPress: { commitPageText(); showSecondDocPicker = true })
        case .record: editorToolbarButton(selected: recorder.isRecording, icon: recorder.isRecording ? "stop.circle.fill" : "record.circle", action: { recorder.toggleRecording() }, longPress: { showRecordings = true })
        case .audioRecord: editorToolbarButton(selected: audioRecorder.isRecording, icon: audioRecorder.isRecording ? "stop.circle.fill" : AudioAnchorIcon.systemName, action: { toggleAudioRecording() }, longPress: { showAudioClips = true })
        case .camera: editorToolbarButton(selected: false, icon: "camera", action: { openCamera() }, longPress: { commitPageText(); showPhotos = true })
        case .insert: editorToolbarButton(selected: showInsertMenu, icon: "plus", action: { commitPageText(); showInsertMenu = true }, longPress: nil)
        case .shapes: editorToolbarButton(selected: false, icon: "square.on.circle", action: { commitPageText(); showShapeGallery = true }, longPress: nil)
        // نقرة واحدة تُدرج جدولاً فوراً في الصفحة الحالية مثل Pages:
        // لا معرض، لا خيارات، لا مقاسات، لا ورقة وسيطة.
        case .tables: editorToolbarButton(selected: false, icon: "tablecells", action: { insertTableNow() }, longPress: nil)
        case .search: editorToolbarButton(selected: false, icon: "magnifyingglass", action: { commitPageText(); showSearch = true }, longPress: nil)
        case .select: editorToolbarButton(selected: tool == .select, icon: BoardTool.select.systemImage, action: { tool = (tool == .select) ? .none : .select }, longPress: { showYouTube = true })
        case .pen:
            // القلم العادي يحمل تحويل خط اليد: نقرة تختار القلم
            // فوراً، وضغط مطوّل يفتح خيارات القلم وفيها مفتاح
            // «تحويل خط اليد إلى نص». النقطة الخضراء على الزر نفسه
            // تعني أن التحويل مفعّل، حتى لو لم يكن القلم مختاراً.
            editorToolbarButton(selected: tool == .pen, icon: BoardTool.pen.systemImage, action: { tool = (tool == .pen) ? .none : .pen }, longPress: { tool = .pen; showPenSettings = true })
                .overlay(alignment: .topTrailing) {
                    if handwritingEnabled {
                        Circle().fill(Color.green)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            .offset(x: 2, y: -2)
                    }
                }
                .accessibilityLabel(handwritingEnabled
                    ? "القلم، تحويل خط اليد إلى نص مفعّل"
                    : "القلم، تحويل خط اليد إلى نص غير مفعّل")
                .accessibilityHint("ضغط مطوّل لخيارات القلم وتحويل خط اليد إلى نص")
        case .handwriting:
            // لا زر مستقل بعد الآن: الحالة للتوافق فقط وتُصفّى من
            // toolbarOrder، فهذا الفرع لا يُرسم أبداً.
            EmptyView()
        case .highlighter: editorToolbarButton(selected: tool == .highlighter, icon: BoardTool.highlighter.systemImage, action: { tool = (tool == .highlighter) ? .none : .highlighter }, longPress: { tool = .highlighter; showHighlighterSettings = true })
        case .pointer: pointerToolbarButton
        case .prev: NavigationButtonView(icon: "chevron.up", tap: { previousPage() })
        case .next: NavigationButtonView(icon: "chevron.down", tap: { nextPageOrCreate() })
        case .muse:
            // أيقونة الذكاء: نقر يفتح نافذة موقع النموذج، وضغط مطوّل يفتح اختيار النموذج وربطه بـMCP.
            editorToolbarButton(selected: museWindow.isVisible, icon: "sparkles", action: {
                commitPageText()
                mcpServer.start()
                withAnimation { museWindow.isVisible.toggle() }
            }, longPress: {
                commitPageText()
                mcpServer.start()
                presentSheet { showAIModelPicker = true }
            })
            .overlay(alignment: .topTrailing) {
                Circle().fill(museRelay.isConnected ? Color.green : Color.gray.opacity(0.6))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .offset(x: 2, y: -2)
            }
            .accessibilityLabel("Muse MCP")
        case .settings: editorToolbarButton(selected: false, icon: "slider.horizontal.3", action: { if activeDocumentForPane != nil { showPageSettings = true } }, longPress: nil)
        }
    }
}

extension BoardEditorView {

    private func editorToolbarButton(selected: Bool, icon: String, action: @escaping () -> Void, longPress: (() -> Void)?) -> some View {
        NavigationButtonView(icon: icon, selected: selected, tap: action, longPress: longPress)
    }

    /// أداة السهم والليزر: نقرة تفعّلها، والسحب بالقلم أو الإصبع
    /// يرسم خط الليزر المضيء من رأس السهم ثم يختفي تدريجياً.
    private var pointerToolbarButton: some View {
        editorToolbarButton(selected: tool == .mouse, icon: "cursorarrow.rays", action: { tool = tool == .mouse ? .none : .mouse }, longPress: nil)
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
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { showPhotos = true; return }
        showCamera = true
    }

    /// إدراج صورة في الصفحة النشطة (من المنتقيات أو الرسم).
    private func insertImage(_ image: UIImage) {
        commitPageText()
        if let documentID = activeDocumentForPane {
            session.addImage(image, documentID: documentID, pageIndex: activeIndex)
        }
    }

    /// إدراج فيديو في الصفحة النشطة (من المنتقيات أو الكاميرا).
    private func insertVideo(fileName: String, aspectRatio: CGFloat) {
        commitPageText()
        if let documentID = activeDocumentForPane {
            session.addVideo(fileName: fileName, aspectRatio: aspectRatio,
                             documentID: documentID, pageIndex: activeIndex)
        }
    }

    /// معرض صور: كل صورة تُدرج بإزاحة متدرجة عن مركز الصفحة حتى لا تتطابق.
    private func insertGalleryImages(_ images: [UIImage]) {
        commitPageText()
        guard let documentID = activeDocumentForPane,
              let document = session.document(documentID),
              document.pages.indices.contains(activeIndex) else { return }
        let page = document.pages[activeIndex]
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        for (index, image) in images.enumerated() {
            let offset = CGFloat(index) * 28
            let center = CGPoint(x: writable.midX + offset, y: writable.midY + offset)
            session.addImage(image, documentID: documentID, pageIndex: activeIndex, center: center)
        }
    }

    /// بعد التصوير يختار مهندس: داخل الصفحة الحالية أو صفحة بعدها مباشرة.
    private func prepareCapturedPhotoChoice(_ image: UIImage) {
        guard let documentID = activeDocumentForPane else {
            showCamera = false
            return
        }
        capturedPhotoAwaitingChoice = PendingCapturedPhoto(image: image,
                                                           documentID: documentID,
                                                           pageIndex: activeIndex,
                                                           pane: activePane)
        showCamera = false
    }

    private func insertCapturedPhoto(_ captured: PendingCapturedPhoto, asNewPage: Bool) {
        activePane = captured.pane
        if asNewPage {
            if let insertedIndex = session.addCapturedPhotoAsPage(captured.image,
                                                                  documentID: captured.documentID,
                                                                  after: captured.pageIndex) {
                if captured.pane == 0 {
                    session.activePageIndex = insertedIndex
                } else {
                    session.secondaryPageIndex = insertedIndex
                }
            }
        } else {
            session.addImage(captured.image,
                             documentID: captured.documentID,
                             pageIndex: captured.pageIndex,
                             preferJPEG: true)
        }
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

    /// لحظة نجاح الضغط المطوّل: تُكبح نقرة الإفلات التي تليه
    /// حتى لا يعمل الإجراءان معاً، وتنتهي الكبحة بعد 0.4 ثانية
    /// حتى لا تموت النقرة التالية إن انزلق الإصبع خارج الزر.
    @State private var longPressAt: Date?

    var body: some View {
        Button {
            if let longPressAt,
               Date().timeIntervalSince(longPressAt) < 0.4 {
                self.longPressAt = nil
                return
            }
            longPressAt = nil
            tap()
        } label: {
            Image(systemName: icon)
                .font(.system(size: compact ? 13 : 17, weight: .medium))
                .frame(width: 44, height: 44)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(
                    selected ? PagesTheme.accent
                        : Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 12))
                .shadow(color: selected
                        ? PagesTheme.accent.opacity(0.35) : .clear,
                        radius: 6, y: 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in
                    guard let longPress else { return }
                    longPressAt = Date()
                    longPress()
                }
        )
    }
}

struct SecondDocumentPickerView: View {
    @ObservedObject var session: EditorSession
    let onPick: (UUID) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("اختر الملف الثاني")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 8)
            List(session.documents) { document in
                Button { onPick(document.id) } label: {
                    HStack {
                        Image(systemName: "doc.text").foregroundStyle(.secondary)
                        Text(document.name).foregroundStyle(Color.primary)
                        Spacer()
                        if session.secondaryDocumentID == document.id { Image(systemName: "checkmark").foregroundStyle(PagesTheme.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden)
        }
        .background(PagesTheme.groupedBackground)
        .pagesBottomDone(title: "إغلاق") { onClose() }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - execute_action UI handler (MCPToolsExtra7)
extension BoardEditorView {

    private var anySheetOpen: Bool {
        showPenSettings || showHighlighterSettings || showPageSettings
            || showSecondDocPicker || showRecordings
            || showAudioClips || showShapeGallery
            || showSearch || showPhotos || showCamera
            || showInsertMenu || showGalleryImporter || showFileImporter
            || showDrawingInsert || showVideoEditor || showAIModelPicker
    }

    private func closeSheets() {
        showPenSettings = false; showHighlighterSettings = false
        showPageSettings = false
        showSecondDocPicker = false; showRecordings = false
        showAudioClips = false; showShapeGallery = false
        showSearch = false
        showPhotos = false; showCamera = false
        showInsertMenu = false; showGalleryImporter = false
        showFileImporter = false; showDrawingInsert = false
        showVideoEditor = false; showAIModelPicker = false
    }

    /// يغلق أي نافذة مفتوحة أولاً، وتُفتح الجديدة من onDismiss
    /// فور انتهاء الإغلاق فعلاً: لا تأخير ثابت ولا ورقة ضائعة.
    private func presentSheet(_ open: @escaping () -> Void) {
        if anySheetOpen {
            pendingSheetOpen = open
            pendingSheetDeadline = Date().addingTimeInterval(2)
            closeSheets()
        } else {
            open()
        }
    }

    private func runPendingSheetOpen() {
        guard let open = pendingSheetOpen else { return }
        pendingSheetOpen = nil
        let deadline = pendingSheetDeadline
        pendingSheetDeadline = nil
        // طلب قديم لم يُنفَّذ (أُلغي إغلاق الورقة) لا يفاجئ
        // عمر بورقة بعد إغلاق يدوي لاحق.
        guard let deadline, Date() <= deadline else { return }
        open()
    }

    func handleUIControl(_ info: [AnyHashable: Any]) {
        let kind = info["kind"] as? String ?? ""
        let value = info["value"] as? String ?? ""
        let longPress = info["longPress"] as? Bool ?? false
        switch kind {
        case "toolbar": tapToolbarItem(value, longPress: longPress)
        case "settings":
            presentSheet {
                switch value {
                case "pen": showPenSettings = true
                case "highlighter": showHighlighterSettings = true
                default: showPageSettings = true
                }
            }
        case "screen": openEditorScreen(value)
        case "dismiss":
            pendingSheetOpen = nil
            pendingSheetDeadline = nil
            closeSheets()
            showPageList = false
        case "message":
            break // لا تنبيهات منبثقة أبداً
        default:
            break // أفعال المكتبة يعالجها LibraryView
        }
    }

    private func openEditorScreen(_ screen: String) {
        switch screen {
        case "editor":
            closeSheets()
            showPageList = false
        case "page_list":
            closeSheets()
            showDeletedPages = false
            showPageList = true
        case "deleted_pages":
            closeSheets()
            showDeletedPages = true
            showPageList = true
        case "recordings": presentSheet { showRecordings = true }
        case "audio_clips": presentSheet { showAudioClips = true }
        case "insert": presentSheet { commitPageText(); showInsertMenu = true }
        case "shapes": presentSheet { commitPageText(); showShapeGallery = true }
        case "tables": closeSheets(); insertTableNow()
        case "search": presentSheet { commitPageText(); showSearch = true }
        case "photos": presentSheet { commitPageText(); showPhotos = true }
        case "camera": presentSheet { openCamera() }
        case "split_options": toggleSplit()
        case "second_document": presentSheet { showSecondDocPicker = true }
        case "video_editor": presentSheet {
            commitPageText()
            videoEditorInitialURL = nil
            videoEditorInitialTitle = "فيديو"
            showVideoEditor = true
        }
        default: break
        }
    }

    /// نفس سلوك أزرار شريط الأدوات تماماً، نقراً وضغطاً مطوّلاً.
    private func tapToolbarItem(_ item: String, longPress: Bool) {
        switch item {
        case "pages":
            if longPress {
                session.save(); library.syncDocuments(session.documents)
                onBackToLibrary()
            } else {
                closeSheets()
                showDeletedPages = false
                showPageList = true
            }
        case "split":
            if longPress { presentSheet { showSecondDocPicker = true } }
            else { toggleSplit() }
        case "record":
            if longPress { presentSheet { showRecordings = true } }
            else { recorder.toggleRecording() }
        case "audioRecord":
            if longPress { presentSheet { showAudioClips = true } }
            else { toggleAudioRecording() }
        case "camera":
            if longPress { presentSheet { commitPageText(); showPhotos = true } }
            else { presentSheet { openCamera() } }
        case "shapes": presentSheet { commitPageText(); showShapeGallery = true }
        case "tables": insertTableNow()
        case "search": presentSheet { commitPageText(); showSearch = true }
        case "select":
            if longPress { showYouTube = true }
            else { tool = (tool == .select) ? .none : .select }
        case "pen":
            if longPress { tool = .pen; presentSheet { showPenSettings = true } }
            else { tool = (tool == .pen) ? .none : .pen }
        case "handwriting":
            if longPress {
                tool = .pen; presentSheet { showPenSettings = true }
            } else {
                handwritingEnabled.toggle()
                if handwritingEnabled { tool = .pen }
            }
        case "highlighter":
            if longPress {
                tool = .highlighter
                presentSheet { showHighlighterSettings = true }
            } else {
                tool = (tool == .highlighter) ? .none : .highlighter
            }
        case "pointer": tool = (tool == .mouse) ? .none : .mouse
        case "prev": previousPage()
        case "next": nextPageOrCreate()
        case "undo": undoActivePage()
        case "redo": redoActivePage()
        case "muse":
            mcpServer.start()
            if longPress {
                commitPageText()
                presentSheet { showAIModelPicker = true }
            } else {
                commitPageText()
                withAnimation { museWindow.isVisible.toggle() }
            }
        case "settings": presentSheet { showPageSettings = true }
        default: break
        }
    }
}
