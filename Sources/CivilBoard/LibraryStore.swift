import SwiftUI
import UIKit
import PDFKit

// MARK: - Library store

@MainActor
final class LibraryStore: ObservableObject {

    @Published private(set) var items: [LibraryItem] = []
    @Published var lastErrorMessage: String?

    private let rootURL: URL
    private let pdfDirectory: URL
    private let legacyFilesDirectory: URL
    private let indexURL: URL
    private let legacyIndexURL: URL

    private var saveWorkItem: DispatchWorkItem?
    private let saveDelay: TimeInterval = 0.35

    init() {
        let manager = FileManager.default
        let base = manager.urls(for: .documentDirectory, in: .userDomainMask)[0]

        rootURL = base.appendingPathComponent("CivilBoard/Library", isDirectory: true)
        pdfDirectory = rootURL.appendingPathComponent("PDF", isDirectory: true)
        legacyFilesDirectory = rootURL.appendingPathComponent("Files", isDirectory: true)
        indexURL = rootURL.appendingPathComponent("CivilBoardLibrary.json")
        legacyIndexURL = rootURL.appendingPathComponent("LibraryIndex.json")

        try? manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? manager.createDirectory(at: pdfDirectory, withIntermediateDirectories: true)

        load()
    }

    // MARK: - Queries

    func children(of parentID: UUID?) -> [LibraryItem] {
        let filtered = items.filter { (item: LibraryItem) -> Bool in
            return item.parentID == parentID && !item.isDeleted
        }

        return filtered.sorted { (lhs: LibraryItem, rhs: LibraryItem) -> Bool in
            if lhs.isFolder != rhs.isFolder {
                return lhs.isFolder
            }
            if lhs.sortIndex != rhs.sortIndex {
                return lhs.sortIndex < rhs.sortIndex
            }
            return lhs.createdAt < rhs.createdAt
        }
    }

    var trashedItems: [LibraryItem] {
        let filtered = items.filter { (item: LibraryItem) -> Bool in
            guard item.isDeleted else { return false }
            guard let parentID = item.parentID, let parent = self.item(parentID) else { return true }
            return !parent.isDeleted
        }

        return filtered.sorted { (lhs: LibraryItem, rhs: LibraryItem) -> Bool in
            let lhsDate = lhs.deletedAt ?? Date.distantPast
            let rhsDate = rhs.deletedAt ?? Date.distantPast
            return lhsDate > rhsDate
        }
    }

    var trashCount: Int {
        trashedItems.count
    }

    func item(_ id: UUID?) -> LibraryItem? {
        guard let id else { return nil }
        return items.first { (item: LibraryItem) -> Bool in
            item.id == id
        }
    }

    func item(forDocumentID documentID: UUID) -> LibraryItem? {
        items.first { (item: LibraryItem) -> Bool in
            item.documentID == documentID
        }
    }

    func fileURL(for item: LibraryItem) -> URL? {
        guard let fileName = item.fileName else { return nil }
        let primary = pdfDirectory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: primary.path) { return primary }

        let legacy = legacyFilesDirectory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: legacy.path) { return legacy }

        return primary
    }

    func breadcrumb(for folderID: UUID?) -> [LibraryItem] {
        var path: [LibraryItem] = []
        var currentID = folderID
        var guardCounter = 0

        while let id = currentID, guardCounter < 64 {
            guard let found = item(id) else { break }
            path.insert(found, at: 0)
            currentID = found.parentID
            guardCounter += 1
        }
        return path
    }

    func folderPath(for folderID: UUID?) -> [LibraryFolderPathItem] {
        var result = [LibraryFolderPathItem(id: nil, name: "المكتبة")]
        let crumbs = breadcrumb(for: folderID)
        result += crumbs.map { (item: LibraryItem) -> LibraryFolderPathItem in
            LibraryFolderPathItem(id: item.id, name: item.name)
        }
        return result
    }

    func descendants(of itemID: UUID) -> [LibraryItem] {
        var result: [LibraryItem] = []
        var queue = [itemID]
        var visited = Set<UUID>()

        while let currentID = queue.first {
            queue.removeFirst()
            guard !visited.contains(currentID) else { continue }
            visited.insert(currentID)

            let direct = items.filter { (item: LibraryItem) -> Bool in
                item.parentID == currentID
            }
            result += direct
            queue += direct.map { $0.id }
        }
        return result
    }

    private func nextSortIndex(in parentID: UUID?) -> Int {
        let siblings = items.filter { (item: LibraryItem) -> Bool in
            item.parentID == parentID && !item.isDeleted
        }
        let maxIndex = siblings.map { $0.sortIndex }.max() ?? -1
        // sortIndex قريب من Int.max (ملف تالف) كان يفيض في +1.
        return min(max(maxIndex, -1), 1_000_000_000) + 1
    }

    // MARK: - Smart Naming (Sequential Numbers)
    func nextFolderName(in parentID: UUID?) -> String {
        let siblings = items.filter { $0.parentID == parentID && $0.isFolder && !$0.isDeleted }
        var counter = 1
        while siblings.contains(where: { $0.name == "مجلد \(counter)" }) {
            counter += 1
        }
        return "مجلد \(counter)"
    }

    func nextFileName(in parentID: UUID?) -> String {
        let siblings = items.filter { $0.parentID == parentID && !$0.isFolder && !$0.isDeleted }
        var counter = 1
        while siblings.contains(where: { $0.name == "ملف \(counter)" }) {
            counter += 1
        }
        return "ملف \(counter)"
    }

    private func uniqueName(_ baseName: String, in parentID: UUID?, excluding itemID: UUID? = nil) -> String {
        let siblings = items.filter { (item: LibraryItem) -> Bool in
            item.parentID == parentID && item.id != itemID && !item.isDeleted
        }

        var name = baseName
        var counter = 1

        let pattern = " \\(\\d+\\)$"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(location: 0, length: name.utf16.count)
            if regex.firstMatch(in: name, options: [], range: range) != nil {
                name = regex.stringByReplacingMatches(in: name, options: [], range: range, withTemplate: "")
            }
        }

        let originalName = name
        while siblings.contains(where: { (item: LibraryItem) -> Bool in item.name == name }) {
            name = "\(originalName) (\(counter))"
            counter += 1
        }
        return name
    }

    // MARK: - Create

    @discardableResult
    func createFolder(name: String, in parentID: UUID?) -> LibraryItem {
        let finalName = uniqueName(name, in: parentID)
        let sortIndex = nextSortIndex(in: parentID)
        let folder = LibraryItem(kind: .folder, name: finalName, parentID: parentID, sortIndex: sortIndex)
        items.append(folder)
        scheduleSave()
        return folder
    }

    @discardableResult
    func createDocumentItem(name: String, documentID: UUID, in parentID: UUID?) -> LibraryItem {
        if var existing = item(forDocumentID: documentID) {
            existing.parentID = parentID
            existing.deletedAt = nil
            existing.previousParentID = nil
            existing.rename(to: uniqueName(name, in: parentID, excluding: existing.id))
            replace(existing)
            scheduleSave()
            return existing
        }

        let finalName = uniqueName(name, in: parentID)
        let sortIndex = nextSortIndex(in: parentID)
        let fileItem = LibraryItem(kind: .document, name: finalName, parentID: parentID, sortIndex: sortIndex, documentID: documentID)
        items.append(fileItem)
        scheduleSave()
        return fileItem
    }

    @discardableResult
    func importPDF(from sourceURL: URL, into parentID: UUID?, documentID: UUID? = nil) throws -> LibraryItem {
        let needsStop = sourceURL.startAccessingSecurityScopedResource()
        defer { if needsStop { sourceURL.stopAccessingSecurityScopedResource() } }

        let manager = FileManager.default
        try manager.createDirectory(at: pdfDirectory, withIntermediateDirectories: true)

        let displayName = sourceURL.deletingPathExtension().lastPathComponent
        let safeName = safeFileName(displayName)
        let storedName = "\(UUID().uuidString)-\(safeName).pdf"
        let destination = pdfDirectory.appendingPathComponent(storedName)

        do {
            if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
            try manager.copyItem(at: sourceURL, to: destination)
        } catch { throw LibraryError.importFailed }

        let finalName = uniqueName(displayName, in: parentID)
        let sortIndex = nextSortIndex(in: parentID)
        let fileItem = LibraryItem(kind: .pdf, name: finalName, parentID: parentID, sortIndex: sortIndex, fileName: storedName, documentID: documentID)
        items.append(fileItem)
        scheduleSave()
        return fileItem
    }

    func attachDocument(_ documentID: UUID, to itemID: UUID) {
        guard var found = item(itemID) else { return }
        found.documentID = documentID
        found.modifiedAt = Date()
        replace(found)
        scheduleSave()
    }

    // MARK: - Rename
    func rename(_ itemID: UUID, to newName: String) throws {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw LibraryError.nameEmpty }
        guard var found = item(itemID) else { throw LibraryError.itemNotFound }

        let finalName = uniqueName(clean, in: found.parentID, excluding: found.id)
        found.rename(to: finalName)
        replace(found)
        scheduleSave()
    }

    func updateDocumentName(documentID: UUID, name: String) {
        guard var found = item(forDocumentID: documentID) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, found.name != clean else { return }

        let finalName = uniqueName(clean, in: found.parentID, excluding: found.id)
        found.rename(to: finalName)
        replace(found)
        scheduleSave()
    }

    // MARK: - Move between folders

    func move(_ itemID: UUID, to folderID: UUID?) throws {
        guard var found = item(itemID) else { throw LibraryError.itemNotFound }

        if let folderID {
            guard let folder = item(folderID) else { throw LibraryError.itemNotFound }
            guard folder.isFolder else { throw LibraryError.destinationIsNotFolder }
            guard !folder.isDeleted, !isDescendant(folderID, of: itemID) else { throw LibraryError.invalidDestination }
        }

        guard found.parentID != folderID else { return }

        found.parentID = folderID
        found.sortIndex = nextSortIndex(in: folderID)
        found.modifiedAt = Date()

        if items.contains(where: { (item: LibraryItem) -> Bool in item.parentID == folderID && item.id != found.id && item.name == found.name }) {
            found.rename(to: uniqueName(found.name, in: folderID, excluding: found.id))
        }

        replace(found)
        scheduleSave()
    }

    private func isDescendant(_ candidateID: UUID?, of ancestorID: UUID) -> Bool {
        guard let candidateID else { return false }
        if candidateID == ancestorID { return true }
        return descendants(of: ancestorID).contains { (item: LibraryItem) -> Bool in item.id == candidateID }
    }

    // MARK: - Reorder inside a folder

    func moveItem(_ itemID: UUID, toOffset: Int) {
        guard let moving = item(itemID) else { return }
        var ordered = children(of: moving.parentID)
        guard let fromIndex = ordered.firstIndex(where: { (item: LibraryItem) -> Bool in item.id == itemID }) else { return }

        ordered.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toOffset)
        applyOrder(ordered)
    }

    private func applyOrder(_ ordered: [LibraryItem]) {
        var changed = false
        for (index, entry) in ordered.enumerated() {
            guard let storedIndex = items.firstIndex(where: { (item: LibraryItem) -> Bool in item.id == entry.id }) else { continue }
            if items[storedIndex].sortIndex != index {
                items[storedIndex].sortIndex = index
                changed = true
            }
        }
        if changed { scheduleSave() }
    }

    // MARK: - Trash

    @discardableResult
    func moveToTrash(_ itemID: UUID) -> [UUID] {
        guard var found = item(itemID), !found.isDeleted else { return [] }
        found.markDeleted()
        replace(found)
        scheduleSave()
        return affectedDocumentIDs(for: itemID)
    }

    func restore(_ itemID: UUID) {
        guard var found = item(itemID), found.isDeleted else { return }

        var destination: UUID? = nil
        if let previousID = found.previousParentID,
           let previous = item(previousID),
           previous.isFolder, !previous.isDeleted {
            destination = previousID
        }

        found.restore(to: destination)
        found.sortIndex = nextSortIndex(in: destination)
        replace(found)
        scheduleSave()
    }

    @discardableResult
    func deletePermanently(_ itemID: UUID) -> [UUID] {
        guard let found = item(itemID) else { return [] }
        let documentIDs = affectedDocumentIDs(for: itemID)
        let toRemove = [found] + descendants(of: itemID)
        let removeIDs = Set(toRemove.map { $0.id })

        for entry in toRemove {
            if let url = fileURL(for: entry) { try? FileManager.default.removeItem(at: url) }
        }

        items.removeAll { (item: LibraryItem) -> Bool in removeIDs.contains(item.id) }
        scheduleSave()
        return documentIDs
    }

    @discardableResult
    func emptyTrash() -> [UUID] {
        var removedDocumentIDs: [UUID] = []
        let trash = trashedItems
        for entry in trash {
            removedDocumentIDs += deletePermanently(entry.id)
        }
        return removedDocumentIDs
    }

    private func affectedDocumentIDs(for itemID: UUID) -> [UUID] {
        guard let found = item(itemID) else { return [] }
        let allItems = [found] + descendants(of: itemID)
        return allItems.compactMap { (item: LibraryItem) -> UUID? in item.documentID }
    }

    // MARK: - Sync with editor session

    func syncDocuments(_ documents: [BoardDocument]) {
        var changed = false
        for document in documents {
            if let index = items.firstIndex(where: { (item: LibraryItem) -> Bool in item.documentID == document.id }) {
                if items[index].name != document.name {
                    items[index].name = document.name
                    items[index].modifiedAt = Date()
                    changed = true
                }
            } else {
                let sortIdx = nextSortIndex(in: nil)
                let newItem = LibraryItem(
                    kind: .document,
                    name: document.name,
                    parentID: nil,
                    sortIndex: sortIdx,
                    documentID: document.id,
                    createdAt: document.createdAt,
                    modifiedAt: document.modifiedAt
                )
                items.append(newItem)
                changed = true
            }
        }
        if changed { scheduleSave() }
    }

    private func replace(_ updated: LibraryItem) {
        guard let index = items.firstIndex(where: { (item: LibraryItem) -> Bool in item.id == updated.id }) else { return }
        items[index] = updated
    }

    private func safeFileName(_ name: String) -> String {
        var safe = name
        ["/", ":", "\\", "?", "%", "*", "|", "\"", "<", ">"].forEach { (char: String) in safe = safe.replacingOccurrences(of: char, with: "-") }
        safe = safe.trimmingCharacters(in: .whitespacesAndNewlines)
        if safe.count > 80 { safe = String(safe.prefix(80)) }
        return safe.isEmpty ? "PDF" : safe
    }

    // MARK: - Persistence

    func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.save() }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    func save() {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
            // نسخة احتياطية من الفهرس قبل الكتابة فوقه.
            let backupURL = rootURL.appendingPathComponent("CivilBoardLibrary.json.bak")
            if manager.fileExists(atPath: indexURL.path) {
                try? manager.removeItem(at: backupURL)
                try? manager.copyItem(at: indexURL, to: backupURL)
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(items)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            lastErrorMessage = "تعذّر حفظ فهرس المكتبة: \(error.localizedDescription)"
        }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backupURL = rootURL.appendingPathComponent("CivilBoardLibrary.json.bak")
        let candidates = [indexURL, backupURL, legacyIndexURL]
        for url in candidates {
            guard let data = try? Data(contentsOf: url) else { continue }
            if let decoded = try? decoder.decode([LibraryItem].self, from: data) {
                items = decoded
                break
            }
            // إنقاذ جزئي: عنصر واحد تالف لا يمسح المكتبة كلها.
            let salvaged = Self.salvageItems(from: data, decoder: decoder)
            if !salvaged.isEmpty {
                items = salvaged
                break
            }
        }
        recoverOrphanPDFs()
    }

    private static func salvageItems(from data: Data, decoder: JSONDecoder) -> [LibraryItem] {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let array = raw as? [Any] else { return [] }
        var salvaged: [LibraryItem] = []
        for element in array {
            guard JSONSerialization.isValidJSONObject(element),
                  let elementData = try? JSONSerialization.data(withJSONObject: element),
                  let item = try? decoder.decode(LibraryItem.self, from: elementData) else { continue }
            salvaged.append(item)
        }
        return salvaged
    }

    /// استرجاع الملفات اليتيمة: أي PDF موجود على القرص وغير موجود
    /// في الفهرس (ضاع الفهرس أو تلف) يعود للمكتبة تلقائياً بدل أن
    /// يظنه عمر محذوفاً. لا نحذف ملفات المستخدم أبداً من هنا.
    private func recoverOrphanPDFs() {
        let manager = FileManager.default
        let knownNames = Set(items.compactMap { $0.fileName })
        var recovered = false
        for directory in [pdfDirectory, legacyFilesDirectory] {
            guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where name.lowercased().hasSuffix(".pdf") && !knownNames.contains(name) {
                var display = (name as NSString).deletingPathExtension
                // أسماء التخزين تبدأ بـ UUID- : نزيلها من اسم العرض.
                if display.count > 37, display[display.index(display.startIndex, offsetBy: 36)] == "-" {
                    display = String(display.dropFirst(37))
                }
                let item = LibraryItem(kind: .pdf,
                                       name: uniqueName(display.isEmpty ? "ملف مسترجع" : display, in: nil),
                                       parentID: nil,
                                       sortIndex: nextSortIndex(in: nil),
                                       fileName: name)
                items.append(item)
                recovered = true
            }
        }
        if recovered { scheduleSave() }
    }
}
