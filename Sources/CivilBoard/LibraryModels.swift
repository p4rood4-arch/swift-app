import Foundation

// MARK: - Library item kind

enum LibraryItemKind: String, Codable, CaseIterable, Identifiable {
    case folder
    case document = "civilBoard"
    case pdf

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .folder: return "مجلد"
        case .document: return "ملف"
        case .pdf: return "PDF"
        }
    }

    var systemImage: String {
        switch self {
        case .folder: return "folder.fill"
        case .document: return "doc.text.fill"
        case .pdf: return "doc.richtext.fill"
        }
    }

    var isFile: Bool {
        self != .folder
    }
}

// MARK: - Library item

struct LibraryItem: Identifiable, Codable, Equatable {

    var id: UUID
    var kind: LibraryItemKind
    var name: String
    var parentID: UUID?
    var previousParentID: UUID?
    var sortIndex: Int
    var fileName: String?
    var documentID: UUID?
    var createdAt: Date
    var modifiedAt: Date
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        kind: LibraryItemKind,
        name: String,
        parentID: UUID? = nil,
        previousParentID: UUID? = nil,
        sortIndex: Int = 0,
        fileName: String? = nil,
        documentID: UUID? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = cleanName.isEmpty ? Self.defaultName(for: kind) : cleanName

        self.parentID = parentID
        self.previousParentID = previousParentID
        self.sortIndex = max(sortIndex, 0)
        self.fileName = fileName
        self.documentID = documentID
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.deletedAt = deletedAt
    }

    var isDeleted: Bool { deletedAt != nil }
    var isFolder: Bool { kind == .folder }
    var isPDF: Bool { kind == .pdf }
    var isEditableDocument: Bool { kind == .document }

    mutating func rename(to newName: String) {
        let cleanName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        name = cleanName
        modifiedAt = Date()
    }

    mutating func markDeleted(at date: Date = Date()) {
        guard !isDeleted else { return }
        previousParentID = parentID
        deletedAt = date
        modifiedAt = date
    }

    mutating func restore(to parentID: UUID?) {
        self.parentID = parentID
        previousParentID = nil
        deletedAt = nil
        modifiedAt = Date()
    }

    private static func defaultName(for kind: LibraryItemKind) -> String {
        switch kind {
        case .folder: return "مجلد جديد"
        case .document: return "ملف جديد"
        case .pdf: return "ملف PDF"
        }
    }

    // MARK: Codable compatibility

    private enum CodingKeys: String, CodingKey {
        case id, kind, name, parentID, previousParentID, sortIndex
        case fileName, documentID, createdAt, modifiedAt, deletedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decodeIfPresent(LibraryItemKind.self, forKey: .kind) ?? .document

        let decodedName = try container.decodeIfPresent(String.self, forKey: .name) ?? Self.defaultName(for: kind)
        let cleanName = decodedName.trimmingCharacters(in: .whitespacesAndNewlines)
        name = cleanName.isEmpty ? Self.defaultName(for: kind) : cleanName

        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        previousParentID = try container.decodeIfPresent(UUID.self, forKey: .previousParentID)

        sortIndex = max(try container.decodeIfPresent(Int.self, forKey: .sortIndex) ?? 0, 0)
        fileName = try container.decodeIfPresent(String.self, forKey: .fileName)
        documentID = try container.decodeIfPresent(UUID.self, forKey: .documentID)

        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? createdAt
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(parentID, forKey: .parentID)
        try container.encodeIfPresent(previousParentID, forKey: .previousParentID)
        try container.encode(max(sortIndex, 0), forKey: .sortIndex)
        try container.encodeIfPresent(fileName, forKey: .fileName)
        try container.encodeIfPresent(documentID, forKey: .documentID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(modifiedAt, forKey: .modifiedAt)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }
}

// MARK: - Library folder path item

struct LibraryFolderPathItem: Identifiable, Equatable {
    let id: UUID?
    let name: String

    init(id: UUID?, name: String) {
        self.id = id
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = cleanName.isEmpty ? "المكتبة" : cleanName
    }
}

// MARK: - Library error

enum LibraryError: LocalizedError {
    case importFailed
    case nameEmpty
    case invalidDestination
    case itemNotFound
    case fileNotFound
    case destinationIsNotFolder

    var errorDescription: String? {
        switch self {
        case .importFailed: return "تعذّر استيراد الملف إلى المكتبة."
        case .nameEmpty: return "يجب كتابة اسم غير فارغ."
        case .invalidDestination: return "لا يمكن نقل العنصر إلى هذا المكان."
        case .itemNotFound: return "تعذّر العثور على العنصر في المكتبة."
        case .fileNotFound: return "تعذّر العثور على الملف المخزن."
        case .destinationIsNotFolder: return "المكان المحدد ليس مجلداً."
        }
    }
}
