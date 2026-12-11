import SwiftUI
import UIKit
import Combine

// MARK: - الاستدعاء الفوري (Instant Recall)
// Notion يبحث في الصفحات، وAnki في البطاقات، وMarginNote في الخريطة؛
// هنا بحث واحد يربط عقل عمر كله: صفحة الدرس الأصلية + بطاقة الذاكرة
// الحية + عقدة خريطة المعرفة، مرتبة بالأقرب، وكل نتيجة تفتح مكانها
// الحقيقي بضغطة. Muse يستدعي أي موضوع بـ recall_topic فيرى الصورة
// كاملة قبل أن يشرح، فلا يكرر ما أتقنه عمر ولا يفوته ما نسيه.

@MainActor
final class InstantRecallStore: ObservableObject {
    static let shared = InstantRecallStore()

    @Published var isPresented = false
    @Published var query = ""
    @Published private(set) var recentQueries: [String] = []

    private let recentKey = "CivilBoard.Recall.Recent.v1"

    private init() {
        recentQueries = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
    }

    enum Kind: String {
        case page
        case card
        case map

        var label: String {
            switch self {
            case .page: return "من صفحاتك"
            case .card: return "من ذاكرتك الحية"
            case .map: return "من خريطة معرفتك"
            }
        }

        var symbol: String {
            switch self {
            case .page: return "doc.text.fill"
            case .card: return "rectangle.stack.fill"
            case .map: return "point.3.connected.trianglepath.dotted"
            }
        }
    }

    struct Hit: Identifiable {
        var id: String
        var kind: Kind
        var title: String
        var detail: String
        var score: Double
        var pageHit: LibraryIndexHit?
    }

    func record(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        var list = recentQueries.filter { $0 != clean }
        list.insert(clean, at: 0)
        recentQueries = Array(list.prefix(8))
        UserDefaults.standard.set(recentQueries, forKey: recentKey)
    }

    /// درجة مطابقة عربية مطبّعة: عبارة كاملة أقوى من كل الكلمات،
    /// وكل الكلمات أقوى من بعضها.
    private func matchScore(text: String, needle: String,
                            tokens: [String]) -> Double {
        let haystack = MCPTools.normalizeForMatch(text)
        guard !haystack.isEmpty, !needle.isEmpty else { return 0 }
        if haystack.contains(needle) { return 80 }
        guard !tokens.isEmpty else { return 0 }
        var matched = 0
        for token in tokens where haystack.contains(token) {
            matched += 1
        }
        guard matched > 0 else { return 0 }
        if matched == tokens.count { return 60 }
        return 40 * Double(matched) / Double(tokens.count)
    }

    /// بحث واحد في الصفحات والبطاقات والخريطة، الأقرب أولاً.
    func search(_ text: String, session: EditorSession?) -> [Hit] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let needle = MCPTools.normalizeForMatch(clean)
        guard needle.count >= 2 else { return [] }
        let tokens = needle.split(separator: " ").map(String.init)
        var hits: [Hit] = []

        if let session {
            let pageHits = LibraryIndexer.shared.search(
                session: session, query: clean, limit: 12)
            for pageHit in pageHits {
                let title = pageHit.documentName
                    + " — صفحة " + String(pageHit.pageIndex + 1)
                hits.append(Hit(id: "page-" + pageHit.id.uuidString,
                                kind: .page, title: title,
                                detail: pageHit.snippet,
                                score: pageHit.score, pageHit: pageHit))
            }
        }

        for card in StudyStore.shared.cards {
            let text = card.front + "\n" + card.back + "\n" + card.topic
            var score = matchScore(text: text, needle: needle, tokens: tokens)
            guard score > 0 else { continue }
            if card.isDue { score += 15 }
            let topic = card.topic.isEmpty ? "عام" : card.topic
            var detail = card.back
            detail += "\nالموضوع: " + topic
            detail += card.isDue ? " · مستحقة الآن" : " · ليست مستحقة بعد"
            hits.append(Hit(id: "card-" + card.id.uuidString,
                            kind: .card, title: card.front,
                            detail: detail, score: score, pageHit: nil))
        }

        let map = KnowledgeMapStore.shared
        for node in map.nodes {
            let text = node.title + "\n" + node.detail
            var score = matchScore(text: text, needle: needle, tokens: tokens)
            guard score > 0 else { continue }
            if !node.learned { score += 8 }
            var detail = node.detail
            if let parentID = node.parentID,
               let parent = map.nodes.first(where: { $0.id == parentID }) {
                if !detail.isEmpty { detail += "\n" }
                detail += "تحت: " + parent.title
            }
            if !detail.isEmpty { detail += "\n" }
            detail += node.learned ? "أتقنتها" : "لم تُتقنها بعد"
            hits.append(Hit(id: "map-" + node.id.uuidString,
                            kind: .map, title: node.title,
                            detail: detail, score: score, pageHit: nil))
        }

        return hits.sorted { $0.score > $1.score }
    }

    /// نص الاستدعاء لـ Muse: النتائج مجمعة + الخطوة التالية المقترحة.
    func statusText(_ text: String, session: EditorSession?) -> String {
        let hits = search(text, session: session)
        if hits.isEmpty {
            return "الاستدعاء الفوري: لا نتائج عن «" + text
                + "» في الصفحات ولا البطاقات ولا الخريطة. "
                + "إن شرحه عمر الآن اصنع له بطاقة بـ add_flashcards "
                + "وعقدة بـ add_map_nodes حتى يُستدعى لاحقاً."
        }
        var lines: [String] = []
        lines.append("الاستدعاء الفوري عن «" + text + "»: "
            + String(hits.count) + " نتيجة مرتبة بالأقرب.")
        for kind in [Kind.page, Kind.card, Kind.map] {
            let group = hits.filter { $0.kind == kind }
            guard !group.isEmpty else { continue }
            lines.append(kind.label + ":")
            for hit in group.prefix(6) {
                let flat = hit.detail.replacingOccurrences(
                    of: "\n", with: " · ")
                lines.append("- " + hit.title + " ["
                    + String(Int(hit.score)) + "]: " + flat)
            }
        }
        if let best = hits.first {
            switch best.kind {
            case .page:
                lines.append("الخطوة التالية: افتح الصفحة الأقرب واشرح "
                    + "من سطرها، ثم اربطه ببطاقته إن وجدت.")
            case .card:
                lines.append("الخطوة التالية: راجع البطاقة الأقرب مع "
                    + "عمر أولاً (open_study) قبل شرح جديد.")
            case .map:
                lines.append("الخطوة التالية: ابدأ من عقدة الخريطة "
                    + "الأقرب وأكمل فروعها غير المتقنة.")
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - واجهة الاستدعاء الفوري

struct InstantRecallView: View {
    @ObservedObject private var store = InstantRecallStore.shared
    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool
    @State private var hits: [InstantRecallStore.Hit] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchField
                    if store.query.trimmingCharacters(
                        in: .whitespacesAndNewlines).count < 2 {
                        recentSection
                    } else if hits.isEmpty {
                        emptySection
                    } else {
                        ForEach([InstantRecallStore.Kind.page,
                                 InstantRecallStore.Kind.card,
                                 InstantRecallStore.Kind.map],
                                id: \.rawValue) { kind in
                            section(kind)
                        }
                    }
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("الاستدعاء الفوري")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                }
            }
            .onAppear {
                fieldFocused = true
                refresh()
            }
            .onChange(of: store.query) { _, _ in refresh() }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.fill")
                .foregroundStyle(Color.cyan)
            TextField("اكتب أي موضوع… مقاومة، عزم، تكامل",
                      text: $store.query)
                .focused($fieldFocused)
                .submitLabel(.search)
                .onSubmit { store.record(store.query) }
            if !store.query.isEmpty {
                Button { store.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("بحث واحد يربط صفحاتك وبطاقاتك وخريطة معرفتك، "
                + "وكل نتيجة تفتح مكانها الحقيقي بضغطة.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !store.recentQueries.isEmpty {
                Text("استدعيت مؤخراً")
                    .font(.headline)
                ForEach(store.recentQueries, id: \.self) { item in
                    Button { store.query = item } label: {
                        Label(item, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline)
                    }
                }
            }
        }
    }

    private var emptySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("لا نتائج بعد", systemImage: "bolt.slash.fill")
                .font(.headline)
                .foregroundStyle(Color.cyan)
            Text("جرّب كلمة من عنوان الدرس أو القانون. "
                + "وإن شرحته مع Muse اطلب بطاقة وعقدة خريطة "
                + "حتى يظهر هنا فوراً في المرة القادمة.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cyan.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func section(_ kind: InstantRecallStore.Kind) -> some View {
        let group = hits.filter { $0.kind == kind }
        if !group.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(kind.label, systemImage: kind.symbol)
                    .font(.headline)
                    .foregroundStyle(color(for: kind))
                ForEach(group) { hit in
                    hitCard(hit)
                }
            }
        }
    }

    private func color(for kind: InstantRecallStore.Kind) -> Color {
        switch kind {
        case .page: return .blue
        case .card: return .indigo
        case .map: return .purple
        }
    }

    private func hitCard(_ hit: InstantRecallStore.Hit) -> some View {
        let tint = color(for: hit.kind)
        return Button {
            open(hit)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(tint.opacity(0.15))
                        .frame(width: 42, height: 42)
                    Image(systemName: hit.kind.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(hit.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(4)
                }
                Spacer()
                Image(systemName: "chevron.left")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func refresh() {
        hits = store.search(store.query,
                            session: MCPBridge.shared.session)
    }

    private func open(_ hit: InstantRecallStore.Hit) {
        store.record(store.query)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let query = store.query
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            switch hit.kind {
            case .page:
                if let pageHit = hit.pageHit,
                   let session = MCPBridge.shared.session {
                    MCPTools.openHit(pageHit, query: query, session: session)
                }
            case .card:
                StudyStore.shared.isPresented = true
            case .map:
                KnowledgeMapStore.shared.isPresented = true
            }
        }
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let recallToolNames: [String] = ["recall_topic", "open_recall"]

    static func recallTool(name: String, args: [String: Any],
                           session: EditorSession) throws -> String? {
        guard recallToolNames.contains(name) else { return nil }
        let store = InstantRecallStore.shared
        switch name {
        case "open_recall":
            if let query = stringArg(args, "query"), !query.isEmpty {
                store.query = query
                store.record(query)
            }
            store.isPresented = true
            return "فُتح الاستدعاء الفوري أمام عمر"
                + (store.query.isEmpty ? "." : " عن «" + store.query + "».")
        case "recall_topic":
            guard let query = stringArg(args, "query")?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !query.isEmpty else {
                throw MCPToolError(message: "query مطلوب (الموضوع المطلوب استدعاؤه).")
            }
            store.query = query
            store.record(query)
            var out = store.statusText(query, session: session)
            if boolArg(args, "open") == true,
               let best = store.search(query, session: session).first {
                switch best.kind {
                case .page:
                    if let pageHit = best.pageHit {
                        openHit(pageHit, query: query, session: session)
                        out += "\nفتحت لك النتيجة الأقرب الآن."
                    }
                case .card:
                    StudyStore.shared.isPresented = true
                    out += "\nفتحت لك الذاكرة الحية الآن."
                case .map:
                    KnowledgeMapStore.shared.isPresented = true
                    out += "\nفتحت لك خريطة المعرفة الآن."
                }
            }
            return out
        default:
            return nil
        }
    }
}
