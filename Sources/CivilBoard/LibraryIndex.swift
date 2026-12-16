import Foundation
import UIKit

/// فهرس معرفة المكتبة كاملة: OCR لكل صفحة من كل ملف (مطبوع/PDF/صور/خط يد)
/// + النص المكتوب، محفوظ على الجهاز ومحدّث تزايدياً عند تغيّر أي صفحة.
/// به يعرف Muse محتوى كل الملفات ويفتح صفحة أي موضوع فوراً.

struct LibraryIndexLine: Codable {
    var text: String
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

struct LibraryIndexEntry: Codable {
    var documentID: String
    var pageIndex: Int
    var hash: String
    var typedText: String
    var ocrText: String
    var lines: [LibraryIndexLine]
    var updatedAt: Double
}

struct LibraryIndexHit: Identifiable {
    let id = UUID()
    let documentID: UUID
    let documentName: String
    let pageIndex: Int
    let score: Double
    let snippet: String
    let line: LibraryIndexLine?
}

@MainActor
final class LibraryIndexer: ObservableObject {
    static let shared = LibraryIndexer()

    @Published private(set) var isIndexing = false
    @Published private(set) var donePages = 0
    @Published private(set) var totalPages = 0
    @Published private(set) var lastFinishedAt: Date?

    private var entries: [String: LibraryIndexEntry] = [:]
    // كاش النص المطبّع لكل صفحة (مفتاحه بصمة الصفحة): البحث لا يعيد التطبيع كل مرة.
    private var normalizedCache: [String: (hash: String, combined: String, lines: [String])] = [:]
    var hasIndexedPages: Bool { loadIfNeeded(); return !entries.isEmpty }
    private var loaded = false
    private var rerunRequested = false
    private var forceRequested = false
    private weak var session: EditorSession?

    private init() {}

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("CivilBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library-index.json")
    }

    private func key(_ documentID: UUID, _ pageIndex: Int) -> String {
        documentID.uuidString + "|" + String(pageIndex)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: LibraryIndexEntry].self, from: data)
        else { return }
        entries = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Hash (بصمة محتوى الصفحة)

    static func pageHash(_ page: BoardPageData) -> String {
        var hash: UInt64 = 1469598103934665603
        func mix(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        func mixString(_ text: String) { for byte in text.utf8 { mix(byte) } }
        func mixData(_ data: Data, full: Bool) {
            mixString(String(data.count))
            let slice = full ? data : Data(data.prefix(8192)) + Data(data.suffix(8192))
            for byte in slice { mix(byte) }
        }
        for text in page.extras.texts { mixString(text.text) }
        for table in page.extras.tables {
            for row in table.cells { for cell in row { mixString(cell) } }
        }
        mixData(page.drawingData, full: true)
        if let background = page.background.imageData { mixData(background, full: false) }
        mixString(page.background.kind.rawValue)
        mixString(String(page.extras.images.count))
        for image in page.extras.images { mixString(String(image.pngData.count)) }
        mixString(String(page.extras.shapes.count))
        mixString(String(page.extras.highlights.count))
        return String(hash, radix: 16)
    }

    static func typedText(of page: BoardPageData) -> String {
        var parts = page.extras.texts.map(\.text)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for table in page.extras.tables {
            let rows = table.cells.map { $0.joined(separator: " | ") }
            parts.append(rows.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n")
    }

    // MARK: Indexing

    /// يبدأ الفهرسة في الخلفية (تزايدية: الصفحات المتغيرة فقط).
    func schedule(session: EditorSession, force: Bool = false) {
        self.session = session
        loadIfNeeded()
        if force { forceRequested = true }
        if isIndexing { rerunRequested = true; return }
        Task { await runIndexing() }
    }

    /// ينتظر اكتمال فهرسة كل الصفحات المتغيرة ثم يعود (للبحث الفوري الدقيق).
    func ensureIndexed(session: EditorSession) async {
        self.session = session
        loadIfNeeded()
        if isIndexing {
            // سقف انتظار دفاعي حتى لا يعلق البحث للأبد إن تعثّرت الفهرسة.
            var waits = 0
            while isIndexing && waits < 600 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                waits += 1
            }
            return
        }
        await runIndexing()
    }

    private func runIndexing() async {
        guard let session, !isIndexing else { return }
        isIndexing = true
        defer { isIndexing = false }
        repeat {
            rerunRequested = false
            let force = forceRequested
            forceRequested = false
            await indexPass(session: session, force: force)
        } while rerunRequested
        lastFinishedAt = Date()
        persist()
    }

    private func indexPass(session: EditorSession, force: Bool) async {
        var jobs: [(UUID, Int, String)] = []
        var validKeys = Set<String>()
        var total = 0
        for document in session.documents {
            for (index, page) in document.pages.enumerated() {
                total += 1
                let hash = Self.pageHash(page)
                let entryKey = key(document.id, index)
                validKeys.insert(entryKey)
                if force || entries[entryKey]?.hash != hash {
                    jobs.append((document.id, index, hash))
                }
            }
        }
        // حذف مداخل ملفات/صفحات لم تعد موجودة.
        entries = entries.filter { validKeys.contains($0.key) }
        totalPages = total
        donePages = total - jobs.count
        var sincePersist = 0
        for (documentID, pageIndex, hash) in jobs {
            await indexPage(session: session, documentID: documentID,
                            pageIndex: pageIndex, hash: hash)
            donePages += 1
            sincePersist += 1
            // الحفظ كل 10 صفحات لا كل صفحة (كان يعيد كتابة الفهرس كاملاً O(n^2)).
            if sincePersist >= 10 { persist(); sincePersist = 0 }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private func indexPage(session: EditorSession, documentID: UUID,
                           pageIndex: Int, hash: String) async {
        guard let document = session.document(documentID),
              document.pages.indices.contains(pageIndex) else { return }
        let page = document.pages[pageIndex]
        var lines: [LibraryIndexLine] = []
        if let image = session.renderPageImage(documentID: documentID,
                                               pageIndex: pageIndex, scale: 2.5),
           let cgImage = image.cgImage {
            let recognised = await MCPTools.recogniseLines(in: cgImage)
            lines = recognised.map { line in
                LibraryIndexLine(text: line.text,
                                 x: Double(line.box.minX),
                                 y: Double(1 - line.box.maxY),
                                 w: Double(line.box.width),
                                 h: Double(line.box.height))
            }
        }
        let entry = LibraryIndexEntry(
            documentID: documentID.uuidString,
            pageIndex: pageIndex,
            hash: hash,
            typedText: Self.typedText(of: page),
            ocrText: lines.map(\.text).joined(separator: "\n"),
            lines: lines,
            updatedAt: Date().timeIntervalSince1970)
        entries[key(documentID, pageIndex)] = entry
    }

    var statusText: String {
        loadIfNeeded()
        let indexed = entries.count
        if isIndexing {
            return "الفهرسة جارية: \(donePages) من \(totalPages) صفحة (مفهرس محفوظ: \(indexed))."
        }
        var text = "فهرس المكتبة: \(indexed) صفحة مفهرسة ومحفوظة على الجهاز"
        if totalPages > 0 { text += " من أصل \(totalPages)" }
        text += "."
        if let lastFinishedAt {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            text += " آخر فهرسة كاملة: \(formatter.string(from: lastFinishedAt))."
        }
        return text
    }

    // MARK: Search (بحث عربي مطبّع مرتّب)

    func search(session: EditorSession, query: String, limit: Int = 20) -> [LibraryIndexHit] {
        loadIfNeeded()
        let needle = MCPTools.normalizeForMatch(query)
        guard !needle.isEmpty else { return [] }
        let tokens = needle.split(separator: " ").map(String.init)
        var hits: [LibraryIndexHit] = []
        for document in session.documents {
            let titleScore = Self.score(text: document.name, needle: needle, tokens: tokens)
            if titleScore > 0 {
                hits.append(LibraryIndexHit(documentID: document.id,
                                            documentName: document.name,
                                            pageIndex: 0,
                                            score: 45 + min(titleScore, 25),
                                            snippet: document.name,
                                            line: nil))
            }
            for index in document.pages.indices {
                let entryKey = key(document.id, index)
                guard let entry = entries[entryKey] else { continue }
                let combined = entry.typedText + "\n" + entry.ocrText
                let cached: (hash: String, combined: String, lines: [String])
                if let hit = normalizedCache[entryKey], hit.hash == entry.hash {
                    cached = hit
                } else {
                    cached = (entry.hash, MCPTools.normalizeForMatch(combined),
                              entry.lines.map { MCPTools.normalizeForMatch($0.text) })
                    normalizedCache[entryKey] = cached
                }
                var score = Self.scoreNormalized(cached.combined, needle: needle, tokens: tokens)
                guard score > 0 else { continue }
                var bestLine: LibraryIndexLine?
                var bestLineScore = 0.0
                for (lineOffset, line) in entry.lines.enumerated() {
                    let lineScore = Self.scoreNormalized(cached.lines[lineOffset],
                                                         needle: needle, tokens: tokens)
                    if lineScore > bestLineScore {
                        bestLineScore = lineScore
                        bestLine = line
                    }
                }
                if bestLine != nil { score += 10 }
                let snippet = bestLine?.text ?? Self.snippet(in: combined, tokens: tokens)
                hits.append(LibraryIndexHit(documentID: document.id,
                                            documentName: document.name,
                                            pageIndex: index,
                                            score: score,
                                            snippet: snippet,
                                            line: bestLine))
            }
        }
        let sorted = hits.sorted { $0.score > $1.score }
        return Array(sorted.prefix(max(limit, 1)))
    }

    private static func score(text: String, needle: String, tokens: [String]) -> Double {
        scoreNormalized(MCPTools.normalizeForMatch(text), needle: needle, tokens: tokens)
    }

    private static func scoreNormalized(_ haystack: String, needle: String,
                                        tokens: [String]) -> Double {
        guard !haystack.isEmpty else { return 0 }
        if haystack.contains(needle) { return 80 }
        guard !tokens.isEmpty else { return 0 }
        let words = haystack.split(separator: " ").map(String.init)
        let wordSet = Set(words)
        var matched = 0
        for token in tokens {
            // الكلمات القصيرة: مطابقة كلمة/بادئة فقط (لا نتائج كاذبة داخل كلمات أخرى).
            // الطويلة: احتواء مسموح لالتقاط اللواصق العربية (والانحناء).
            let hit = wordSet.contains(token)
                || words.contains { $0.hasPrefix(token) }
                || (token.count >= 4 && haystack.contains(token))
            if hit { matched += 1 }
        }
        guard matched > 0 else { return 0 }
        if matched == tokens.count { return 60 }
        return 40 * Double(matched) / Double(tokens.count)
    }

    private static func snippet(in text: String, tokens: [String]) -> String {
        let lines = text.components(separatedBy: "\n")
        for line in lines {
            let normalized = MCPTools.normalizeForMatch(line)
            if tokens.contains(where: { normalized.contains($0) }) {
                return String(line.prefix(120))
            }
        }
        return String(text.replacingOccurrences(of: "\n", with: " ").prefix(120))
    }
}

// MARK: - MCP tools: find_topic / search_library / index status

extension MCPTools {

    static let extraToolNames6: [String] = [
        "find_topic", "search_library",
        "get_library_index_status", "reindex_library"
    ]

    static func extraTool6(name: String, args: [String: Any],
                           session: EditorSession) async throws -> String? {
        guard extraToolNames6.contains(name) else { return nil }
        let indexer = LibraryIndexer.shared
        switch name {
        case "get_library_index_status":
            indexer.schedule(session: session)
            return indexer.statusText
        case "reindex_library":
            if boolArg(args, "wait") == true {
                indexer.schedule(session: session, force: true)
                await indexer.ensureIndexed(session: session)
                return "اكتملت إعادة فهرسة المكتبة كاملة. " + indexer.statusText
            }
            indexer.schedule(session: session, force: true)
            return "بدأت إعادة فهرسة كل صفحات كل الملفات في الخلفية (OCR عربي/إنجليزي). "
                + indexer.statusText
        default:
            return try await findTopic(args: args, session: session, indexer: indexer)
        }
    }

    private static func findTopic(args: [String: Any], session: EditorSession,
                                  indexer: LibraryIndexer) async throws -> String {
        guard let query = stringArg(args, "query")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
            throw MCPToolError(message: "query مطلوب (الموضوع المطلوب).")
        }
        let limit = min(max(intArg(args, "limit") ?? 10, 1), 50)
        // ذاكرة فورية بمرحلتين: نتيجة قوية من الفهرس الحالي تُفتح الآن والفهرسة
        // تكمل في الخلفية؛ الانتظار الكامل فقط عند غياب نتيجة أو ضعفها.
        var hits = indexer.search(session: session, query: query, limit: limit)
        if indexer.hasIndexedPages, let best = hits.first, best.score >= 70 {
            indexer.schedule(session: session)
        } else {
            await indexer.ensureIndexed(session: session)
            hits = indexer.search(session: session, query: query, limit: limit)
        }
        guard let best = hits.first else {
            return "بحثت في فهرس المكتبة كاملة (\(indexer.statusText)) ولم أجد «\(query)». "
                + "جرّب كلمات أخرى من الموضوع."
        }
        var out = "نتائج «\(query)» في المكتبة كاملة (مرتبة بالأقرب):"
        for (offset, hit) in hits.enumerated() {
            out += "\n\(offset + 1). «\(hit.documentName)» — صفحة \(hit.pageIndex + 1)"
            out += " [درجة \(Int(hit.score))]: \(hit.snippet)"
        }
        let shouldOpen = boolArg(args, "open") ?? (args["open"] == nil)
        if shouldOpen {
            openHit(best, query: query, session: session)
            out += "\n\nفتحت لك الآن «\(best.documentName)» صفحة \(best.pageIndex + 1)"
            out += best.line == nil ? "." : " وأشرت بالماوس إلى سطر الموضوع."
        }
        return out
    }

    /// يفتح ملف النتيجة وصفحتها بالضبط ويومض/يشير إلى سطر المطابقة.
    static func openHit(_ hit: LibraryIndexHit, query: String, session: EditorSession) {
        session.openDocument(hit.documentID)
        MCPBridge.shared.openDocumentHandler?(hit.documentID)
        session.activePageIndex = hit.pageIndex
        guard let line = hit.line,
              let document = session.document(hit.documentID),
              document.pages.indices.contains(hit.pageIndex) else { return }
        let pageSize = document.pages[hit.pageIndex].pageSize
        let rect = CGRect(x: CGFloat(line.x) * pageSize.width - 4,
                          y: CGFloat(line.y) * pageSize.height - 3,
                          width: CGFloat(line.w) * pageSize.width + 8,
                          height: CGFloat(line.h) * pageSize.height + 6)
        let documentID = hit.documentID
        let pageIndex = hit.pageIndex
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            ClaudePointerState.shared.show(
                rects: [rect], label: query,
                documentID: documentID, pageIndex: pageIndex,
                persistent: false, seconds: 8,
                rightToLeft: isArabicText(query))
        }
    }
}
