import SwiftUI
import UIKit

// MARK: - App Content
struct ContentView: View {
    @StateObject private var session = EditorSession()
    @StateObject private var library = LibraryStore()
    @AppStorage("CivilBoard.LastScreen") private var lastScreen: String = "library"
    @AppStorage("CivilBoard.LastDocumentID") private var lastDocumentID: String = ""
    @AppStorage("CivilBoard.YT.Open") private var showYouTube = false
    @AppStorage("CivilBoard.LastPageIndex") private var lastPageIndex: Int = 0
    @State private var screen: AppScreen = .library
    @ObservedObject private var study = StudyStore.shared
    @ObservedObject private var focus = FocusStore.shared
    @ObservedObject private var knowledgeMap = KnowledgeMapStore.shared
    @ObservedObject private var dailyPlan = DailyPlanStore.shared
    @ObservedObject private var instantRecall = InstantRecallStore.shared
    @ObservedObject private var studyHub = StudyHubStore.shared
    @ObservedObject private var civilLab = CivilLabStore.shared
    @ObservedObject private var glossary = CivilGlossaryStore.shared
    @ObservedObject private var academicStudio = AcademicStudioStore.shared
    @Environment(\.scenePhase) private var scenePhase
    // منسّق ورقة واحدة: تسع أوراق .sheet مكدّسة على نفس العرض
    // سلوكها غير مضمون في SwiftUI (قد لا تُعرض إلا واحدة منها)،
    // والتنقّل بينها كان يعتمد على إغلاق ثم انتظار. الآن ورقة
    // واحدة بهوية، وأعلام المتاجر الحالية تبقى كما هي: أي علم
    // يرتفع يُترجم فوراً إلى الورقة المطلوبة، وإن كانت ورقة
    // مفتوحة تُغلق أولاً ثم تُفتح التالية بعد نصف ثانية.
    @State private var activeSheet: StudySheet?
    @State private var pendingSheet: StudySheet?
    
    var body: some View {
        Group {
            switch screen {
            case .library: LibraryView(session: session, library: library, onOpenDocument: { openDocument($0) })
            case .editor: BoardEditorView(session: session, library: library, onBackToLibrary: { returnToLibrary() })
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .overlay(FloatingYouTubeView(isPresented: $showYouTube))
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .review: StudyReviewView()
            case .exam: ExamCoachView()
            case .focus: FocusEngineView()
            case .map: KnowledgeMapView()
            case .plan: DailyPlanView()
            case .recall: InstantRecallView()
            case .hub: StudyHubView()
            case .lab: CivilLabView()
            case .glossary: CivilGlossaryView()
            case .academic: AcademicStudioView()
            }
        }
        .onChange(of: study.isPresented) { _, on in
            if on { study.isPresented = false; presentSheet(.review) }
        }
        .onChange(of: study.examPresented) { _, on in
            if on { study.examPresented = false; presentSheet(.exam) }
        }
        .onChange(of: focus.isPresented) { _, on in
            if on { focus.isPresented = false; presentSheet(.focus) }
        }
        .onChange(of: knowledgeMap.isPresented) { _, on in
            if on { knowledgeMap.isPresented = false; presentSheet(.map) }
        }
        .onChange(of: dailyPlan.isPresented) { _, on in
            if on { dailyPlan.isPresented = false; presentSheet(.plan) }
        }
        .onChange(of: instantRecall.isPresented) { _, on in
            if on { instantRecall.isPresented = false; presentSheet(.recall) }
        }
        .onChange(of: studyHub.isPresented) { _, on in
            if on { studyHub.isPresented = false; presentSheet(.hub) }
        }
        .onChange(of: civilLab.isPresented) { _, on in
            if on { civilLab.isPresented = false; presentSheet(.lab) }
        }
        .onChange(of: glossary.isPresented) { _, on in
            if on { glossary.isPresented = false; presentSheet(.glossary) }
        }
        .onChange(of: academicStudio.isPresented) { _, on in
            if on { academicStudio.isPresented = false; presentSheet(.academic) }
        }
        .onAppear {
            MCPBridge.shared.session = session
            MCPBridge.shared.library = library
            MCPBridge.shared.openDocumentHandler = { id in openDocument(id) }
            MCPBridge.shared.closeDocumentHandler = { returnToLibrary() }
            MCPBridge.shared.currentScreen = (screen == .editor) ? "editor" : "library"
            // ربط تلقائي: إن فعّل عمر خادم MCP من قبل يعمل فور فتح التطبيق بنفس الرمز الثابت.
            MCPServerManager.shared.startIfPreviouslyEnabled()
            library.syncDocuments(session.documents); restoreLastState()
            // فهرس معرفة المكتبة: OCR كل الصفحات في الخلفية حتى يعرف Muse كل المحتوى.
            LibraryIndexer.shared.schedule(session: session)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                MCPServerManager.shared.startIfPreviouslyEnabled()
                MuseRelayManager.shared.foreground()
                LibraryIndexer.shared.schedule(session: session)
            }
            else { session.save(); library.save() }
        }
        .onChange(of: session.activePageIndex) { _, newIndex in lastPageIndex = newIndex }
    }
    
    private func openDocument(_ documentID: UUID) { guard session.document(documentID) != nil else { return }; session.openDocument(documentID); screen = .editor; lastScreen = "editor"; lastDocumentID = documentID.uuidString; MCPBridge.shared.currentScreen = "editor" }
    private func returnToLibrary() { library.syncDocuments(session.documents); session.save(); library.save(); screen = .library; lastScreen = "library"; lastDocumentID = ""; MCPBridge.shared.currentScreen = "library" }
    private func restoreLastState() {
        guard lastScreen == "editor", let uuid = UUID(uuidString: lastDocumentID), let document = session.document(uuid) else { return }
        session.openDocument(uuid)
        session.activePageIndex = min(max(lastPageIndex, 0), max(document.pages.count - 1, 0))
        screen = .editor
    }
}
private enum AppScreen { case library, editor }

private enum StudySheet: String, Identifiable {
    case review, exam, focus, map, plan, recall, hub, lab, glossary, academic
    var id: String { rawValue }
}

extension ContentView {
    fileprivate func presentSheet(_ sheet: StudySheet) {
        if activeSheet == sheet { return }
        if activeSheet == nil {
            pendingSheet = nil
            activeSheet = sheet
            return
        }
        // ورقة مفتوحة: تُغلق أولاً ثم تُفتح المطلوبة، حتى لا
        // يضيع الطلب كما كان يحدث مع الأوراق المكدّسة.
        pendingSheet = sheet
        activeSheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if pendingSheet == sheet {
                pendingSheet = nil
                activeSheet = sheet
            }
        }
    }
}
