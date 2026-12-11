import SwiftUI
import UIKit

// MARK: - App Content
struct ContentView: View {
    @StateObject private var session = EditorSession()
    @StateObject private var library = LibraryStore()
    @AppStorage("CivilBoard.LastScreen") private var lastScreen: String = "library"
    @AppStorage("CivilBoard.LastDocumentID") private var lastDocumentID: String = ""
    @AppStorage("CivilBoard.YT.Open") private var showYouTube = false
    @State private var screen: AppScreen = .library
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
        .onAppear {
            MCPBridge.shared.session = session
            MCPBridge.shared.openDocumentHandler = { id in openDocument(id) }
            library.syncDocuments(session.documents); restoreLastState()
        }
        .onChange(of: scenePhase) { _, newPhase in if newPhase != .active { session.save(); library.save() } }
    }
    
    private func openDocument(_ documentID: UUID) { guard session.document(documentID) != nil else { return }; session.openDocument(documentID); screen = .editor; lastScreen = "editor"; lastDocumentID = documentID.uuidString }
    private func returnToLibrary() { library.syncDocuments(session.documents); session.save(); library.save(); screen = .library; lastScreen = "library"; lastDocumentID = "" }
    private func restoreLastState() { guard lastScreen == "editor", let uuid = UUID(uuidString: lastDocumentID), session.document(uuid) != nil else { return }; session.openDocument(uuid); screen = .editor }
}
private enum AppScreen { case library, editor }
