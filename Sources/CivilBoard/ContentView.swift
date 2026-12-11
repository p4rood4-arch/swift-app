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
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        Group {
            switch screen {
            case .library: LibraryView(session: session, library: library, onOpenDocument: { openDocument($0) })
            case .editor: BoardEditorView(session: session, library: library, onBackToLibrary: { returnToLibrary() })
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .overlay(FloatingYouTubeView(isPresented: $showYouTube))
        .sheet(isPresented: $study.isPresented) { StudyReviewView() }
        .sheet(isPresented: $study.examPresented) { ExamCoachView() }
        .sheet(isPresented: $focus.isPresented) { FocusEngineView() }
        .sheet(isPresented: $knowledgeMap.isPresented) { KnowledgeMapView() }
        .sheet(isPresented: $dailyPlan.isPresented) { DailyPlanView() }
        .sheet(isPresented: $instantRecall.isPresented) { InstantRecallView() }
        .sheet(isPresented: $studyHub.isPresented) { StudyHubView() }
        .sheet(isPresented: $civilLab.isPresented) { CivilLabView() }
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
