import SwiftUI
import UIKit
import Combine

// MARK: - خريطة المعرفة الحية (Living Knowledge Map)
// MarginNote وLiquidText يرسمان خرائط من التظليل يدوياً؛ هنا Muse
// يبني الخريطة من الدرس أثناء شرحه، وتُبنى تلقائياً من بطاقات
// الذاكرة الحية، وكل عقدة تعرف هل أتقنها عمر أم لا. خريطة تفكير
// حية مربوطة بالذاكرة والامتحان، لا رسم ثابت.

struct MapNode: Codable, Identifiable {
    var id = UUID()
    var title: String
    var detail: String = ""
    var parentID: UUID? = nil
    var learned: Bool = false
    var createdAt: Date = Date()
}

@MainActor
final class KnowledgeMapStore: ObservableObject {
    static let shared = KnowledgeMapStore()

    @Published var isPresented = false
    @Published private(set) var nodes: [MapNode] = []

    private let nodesKey = "CivilBoard.KnowledgeMap.Nodes.v1"

    private init() { load() }

    var learnedCount: Int { nodes.filter { $0.learned }.count }

    var progressPercent: Int {
        guard !nodes.isEmpty else { return 0 }
        return Int((Double(learnedCount) / Double(nodes.count) * 100).rounded())
    }

    var rootNodes: [MapNode] {
        nodes.filter { $0.parentID == nil }
    }

    func children(of parentID: UUID) -> [MapNode] {
        nodes.filter { $0.parentID == parentID }
    }

    func node(titled title: String) -> MapNode? {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return nodes.first { $0.title == key }
    }

    /// إضافة عقدة؛ parent بالعنوان حتى يبني Muse الخريطة دفعة واحدة
    /// بلا معرفات. التكرار بنفس العنوان والأب يُدمج ولا يتضاعف.
    @discardableResult
    func add(title: String, detail: String, parentTitle: String) -> MapNode? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var parentID: UUID? = nil
        let parentName = parentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !parentName.isEmpty, parentName != clean {
            if let parent = node(titled: parentName) {
                parentID = parent.id
            } else if let created = add(title: parentName, detail: "", parentTitle: "") {
                parentID = created.id
            }
        }
        if let index = nodes.firstIndex(where: { $0.title == clean && $0.parentID == parentID }) {
            if !detail.isEmpty { nodes[index].detail = detail }
            save()
            return nodes[index]
        }
        let node = MapNode(title: clean, detail: detail, parentID: parentID)
        nodes.append(node)
        save()
        return node
    }

    func toggleLearned(id: UUID) {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[index].learned.toggle()
        if nodes[index].learned {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        save()
    }

    /// حذف عقدة وكل فروعها.
    func deleteSubtree(id: UUID) {
        var doomed: Set<UUID> = [id]
        var grew = true
        while grew {
            grew = false
            for node in nodes {
                if let parent = node.parentID, doomed.contains(parent), !doomed.contains(node.id) {
                    doomed.insert(node.id)
                    grew = true
                }
            }
        }
        nodes.removeAll { doomed.contains($0.id) }
        save()
    }

    func clearAll() {
        nodes = []
        save()
    }

    /// بناء تلقائي من الذاكرة الحية: موضوع ← بطاقاته، والمتقنة
    /// (فاصلها أسبوع فأكثر) تظهر مُنجزة. يعيد عدد العقد الجديدة.
    @discardableResult
    func buildFromCards() -> Int {
        let before = nodes.count
        let study = StudyStore.shared
        for topic in study.topicMastery {
            add(title: topic.topic, detail: "إتقان \(Int(topic.mastery * 100))٪ — \(topic.count) بطاقة", parentTitle: "")
        }
        for card in study.cards {
            let topic = card.topic.isEmpty ? "عام" : card.topic
            if let node = add(title: card.front, detail: card.back, parentTitle: topic),
               card.intervalDays >= 7, !node.learned {
                toggleLearned(id: node.id)
            }
        }
        return nodes.count - before
    }

    /// صفوف الشجرة بترتيب العرض مع العمق، محمية من الحلقات.
    struct Row: Identifiable {
        var id: UUID { node.id }
        var node: MapNode
        var depth: Int
        var childCount: Int
    }

    var rows: [Row] {
        var result: [Row] = []
        var visited: Set<UUID> = []
        func walk(_ node: MapNode, depth: Int) {
            guard !visited.contains(node.id), depth < 12 else { return }
            visited.insert(node.id)
            let kids = children(of: node.id)
            result.append(Row(node: node, depth: depth, childCount: kids.count))
            for kid in kids { walk(kid, depth: depth + 1) }
        }
        for root in rootNodes { walk(root, depth: 0) }
        // عقد يتيمة (أبها محذوف) تظهر في النهاية بدل أن تختفي.
        for node in nodes where !visited.contains(node.id) {
            walk(node, depth: 0)
        }
        return result
    }

    var statusText: String {
        if nodes.isEmpty {
            return "خريطة المعرفة فارغة بعد. ابنها بـ add_map_nodes أثناء الشرح (موضوع ← مفاهيم ← قوانين)، أو من بطاقات عمر بـ build_map_from_cards."
        }
        var lines: [String] = []
        lines.append("خريطة المعرفة: \(nodes.count) عقدة، أتقن عمر \(learnedCount) (\(progressPercent)٪)، \(rootNodes.count) موضوعاً رئيسياً.")
        for row in rows.prefix(40) {
            let indent = String(repeating: "  ", count: row.depth)
            let mark = row.node.learned ? "✓" : "○"
            lines.append("\(indent)\(mark) \(row.node.title)")
        }
        if rows.count > 40 { lines.append("… و\(rows.count - 40) عقدة أخرى.") }
        let pending = nodes.filter { !$0.learned }.prefix(5).map { $0.title }
        if !pending.isEmpty {
            lines.append("لم يُتقن بعد: " + pending.joined(separator: "، ") + " — ركّز الشرح والبطاقات عليها.")
        }
        return lines.joined(separator: "\n")
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: nodesKey),
              let decoded = try? JSONDecoder().decode([MapNode].self, from: data) else { return }
        nodes = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(nodes) {
            UserDefaults.standard.set(data, forKey: nodesKey)
        }
    }
}

// MARK: - شاشة خريطة المعرفة

struct KnowledgeMapView: View {
    @ObservedObject private var store = KnowledgeMapStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var newParent = ""
    @State private var showAdd = false
    @AppStorage("CivilBoard.MapRadial") private var radialMode = false
    @State private var mapScale: CGFloat = 1
    @State private var mapBaseScale: CGFloat = 1
    @State private var mapOffset: CGSize = .zero
    @State private var mapBaseOffset: CGSize = .zero

    private let depthColors: [Color] = [.purple, .indigo, .blue, .teal, .green, .orange]

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [Color.purple.opacity(0.16), Color.blue.opacity(0.10)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                VStack(spacing: 14) {
                    header
                    if store.nodes.isEmpty {
                        emptyView
                    } else if radialMode {
                        radialView
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(store.rows) { row in
                                    nodeRow(row)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 20)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 12)
            }
            .navigationTitle("خريطة المعرفة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd.toggle() } label: { Image(systemName: "plus.circle.fill") }
                }
            }
            .sheet(isPresented: $showAdd) { addForm }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Label("\(store.nodes.count) عقدة", systemImage: "point.3.connected.trianglepath.dotted")
                Label("\(store.learnedCount) متقنة", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Label("\(store.progressPercent)٪", systemImage: "chart.bar.fill")
                    .foregroundStyle(.purple)
            }
            .font(.subheadline.weight(.semibold))
            ProgressView(value: Double(store.progressPercent), total: 100)
                .tint(.purple)
                .frame(maxWidth: 320)
            Button {
                _ = store.buildFromCards()
            } label: {
                Label("ابنِ الخريطة من بطاقاتي", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            Picker("طريقة العرض", selection: $radialMode) {
                Text("قائمة").tag(false)
                Text("خريطة شعاعية").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 52))
                .foregroundStyle(.purple)
            Text("خريطتك فارغة بعد")
                .font(.title3.weight(.bold))
            Text("اطلب من Muse أن يبنيها من درسك، أو ابنها من بطاقات الذاكرة الحية بالزر أعلاه.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .padding(.top, 40)
    }

    private func nodeRow(_ row: KnowledgeMapStore.Row) -> some View {
        let color = depthColors[min(row.depth, depthColors.count - 1)]
        return HStack(alignment: .top, spacing: 10) {
            Button { store.toggleLearned(id: row.node.id) } label: {
                Image(systemName: row.node.learned ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(row.node.learned ? Color.green : color)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.node.title)
                        .font(row.depth == 0 ? .headline : .body.weight(.medium))
                        .strikethrough(row.node.learned, color: .green)
                    if row.childCount > 0 {
                        Text("\(row.childCount)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(color, in: Capsule())
                    }
                }
                if !row.node.detail.isEmpty {
                    Text(row.node.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.85),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 5)
                .padding(.vertical, 8)
        }
        .padding(.leading, CGFloat(min(row.depth, 6)) * 22)
        .contextMenu {
            Button(role: .destructive) { store.deleteSubtree(id: row.node.id) } label: {
                Label("حذف العقدة وفروعها", systemImage: "trash")
            }
        }
    }

    // MARK: الخريطة الشعاعية — عقد حول مركز، الزاوية بقدر حجم الفرع

    private struct RadialEdge: Identifiable {
        var id: UUID
        var from: CGPoint
        var to: CGPoint
        var depth: Int
    }

    /// مواضع العقد: كل فرع يأخذ قطاعاً زاوياً يتناسب مع عدد أوراقه،
    /// والعمق يحدد الحلقة. مركز افتراضي يجمع كل المواضيع الرئيسية.
    private func radialPositions(in size: CGSize) -> [UUID: CGPoint] {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let maxDepth = store.rows.map { $0.depth }.max() ?? 0
        let maxRadius = max(60, min(size.width, size.height) / 2 - 58)
        let ring = maxRadius / CGFloat(maxDepth + 1)
        var positions: [UUID: CGPoint] = [:]
        var visited: Set<UUID> = []

        func weight(_ node: MapNode, _ guardDepth: Int) -> Double {
            guard guardDepth < 12 else { return 1 }
            let kids = store.children(of: node.id)
            if kids.isEmpty { return 1 }
            return kids.reduce(0) { $0 + weight($1, guardDepth + 1) }
        }

        func place(_ node: MapNode, depth: Int, start: Double, span: Double) {
            guard !visited.contains(node.id), depth < 12 else { return }
            visited.insert(node.id)
            let angle = start + span / 2
            let radius = ring * CGFloat(depth + 1)
            positions[node.id] = CGPoint(x: center.x + radius * CGFloat(cos(angle)),
                                         y: center.y + radius * CGFloat(sin(angle)))
            let kids = store.children(of: node.id)
            let total = kids.reduce(0) { $0 + weight($1, depth + 1) }
            guard total > 0 else { return }
            var cursor = start
            for kid in kids {
                let kidSpan = span * weight(kid, depth + 1) / total
                place(kid, depth: depth + 1, start: cursor, span: kidSpan)
                cursor += kidSpan
            }
        }

        let roots = store.rootNodes
        let totalWeight = roots.reduce(0) { $0 + weight($1, 0) }
        if totalWeight > 0 {
            var cursor = -Double.pi / 2
            for root in roots {
                let span = 2 * Double.pi * weight(root, 0) / totalWeight
                place(root, depth: 0, start: cursor, span: span)
                cursor += span
            }
        }
        // عقد يتيمة لم تصلها الشجرة: حلقة خارجية حتى لا تختفي.
        let orphans = store.nodes.filter { positions[$0.id] == nil }
        for (index, orphan) in orphans.enumerated() {
            let angle = 2 * Double.pi * Double(index) / Double(max(orphans.count, 1))
            positions[orphan.id] = CGPoint(x: center.x + maxRadius * CGFloat(cos(angle)),
                                           y: center.y + maxRadius * CGFloat(sin(angle)))
        }
        return positions
    }

    private var radialView: some View {
        GeometryReader { geo in
            let positions = radialPositions(in: geo.size)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let edges: [RadialEdge] = store.rows.compactMap { row in
                guard let to = positions[row.node.id] else { return nil }
                var from = center
                if let parentID = row.node.parentID, let parentPos = positions[parentID] {
                    from = parentPos
                }
                return RadialEdge(id: row.node.id, from: from, to: to, depth: row.depth)
            }
            ZStack {
                ForEach(edges) { edge in
                    Path { path in
                        path.move(to: edge.from)
                        path.addLine(to: edge.to)
                    }
                    .stroke(depthColors[min(edge.depth, depthColors.count - 1)].opacity(0.45),
                            lineWidth: edge.depth == 0 ? 2.2 : 1.4)
                }
                VStack(spacing: 1) {
                    Text("\(store.progressPercent)٪")
                        .font(.headline.weight(.bold))
                    Text("إتقان")
                        .font(.caption2)
                }
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Color.purple.gradient, in: Circle())
                .position(center)
                ForEach(store.rows) { row in
                    if let point = positions[row.node.id] {
                        radialNode(row)
                            .position(point)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(mapScale)
            .offset(mapOffset)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        mapOffset = CGSize(width: mapBaseOffset.width + value.translation.width,
                                           height: mapBaseOffset.height + value.translation.height)
                    }
                    .onEnded { _ in mapBaseOffset = mapOffset }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        mapScale = min(3, max(0.5, mapBaseScale * value.magnification))
                    }
                    .onEnded { _ in mapBaseScale = mapScale }
            )
            .overlay(alignment: .bottomLeading) {
                Button {
                    withAnimation(.spring(duration: 0.35)) {
                        mapScale = 1
                        mapBaseScale = 1
                        mapOffset = .zero
                        mapBaseOffset = .zero
                    }
                } label: {
                    Label("إعادة تمركز", systemImage: "scope")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }
                .padding(12)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func radialNode(_ row: KnowledgeMapStore.Row) -> some View {
        let color = depthColors[min(row.depth, depthColors.count - 1)]
        return Button { store.toggleLearned(id: row.node.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: row.node.learned ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(row.node.learned ? Color.green : color)
                Text(row.node.title)
                    .font(row.depth == 0 ? .caption.weight(.bold) : .caption2.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: 110)
            .background(Color(uiColor: .secondarySystemBackground).opacity(0.95), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.7), lineWidth: 1.2))
            .shadow(color: color.opacity(0.25), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { store.deleteSubtree(id: row.node.id) } label: {
                Label("حذف العقدة وفروعها", systemImage: "trash")
            }
        }
    }

    private var addForm: some View {
        NavigationStack {
            Form {
                TextField("اسم المفهوم أو القانون", text: $newTitle)
                TextField("يتبع موضوع (اختياري)", text: $newParent)
                Button("أضف إلى الخريطة") {
                    _ = store.add(title: newTitle, detail: "", parentTitle: newParent)
                    newTitle = ""
                    showAdd = false
                }
                .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .navigationTitle("عقدة جديدة")
            .navigationBarTitleDisplayMode(.inline)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.medium])
    }
}

// MARK: - أدوات Muse لخريطة المعرفة

extension MCPTools {
    static let mapToolNames: [String] = [
        "add_map_nodes", "open_map", "map_status", "build_map_from_cards"
    ]

    static func mapTool(name: String, args: [String: Any]) throws -> String? {
        guard mapToolNames.contains(name) else { return nil }
        let store = KnowledgeMapStore.shared
        switch name {
        case "add_map_nodes":
            var added = 0
            if let list = args["nodes"] as? [[String: Any]] {
                for item in list {
                    let title = (item["title"] as? String) ?? ""
                    let detail = (item["detail"] as? String) ?? ""
                    let parent = (item["parent"] as? String) ?? ""
                    if store.add(title: title, detail: detail, parentTitle: parent) != nil {
                        added += 1
                    }
                }
            } else if let title = stringArg(args, "title") {
                let detail = stringArg(args, "detail") ?? ""
                let parent = stringArg(args, "parent") ?? ""
                if store.add(title: title, detail: detail, parentTitle: parent) != nil {
                    added += 1
                }
            }
            if added == 0 {
                throw MCPToolError(message: "أرسل nodes: [{title, detail?, parent?}] أو title واحداً.")
            }
            if boolArg(args, "open") ?? false {
                store.isPresented = true
            }
            return "أُضيفت \(added) عقدة إلى خريطة المعرفة (المجموع \(store.nodes.count)، إتقان \(store.progressPercent)٪). افتحها بـ open_map ليرى عمر بنية الدرس كاملة."
        case "open_map":
            store.isPresented = true
            return "فُتحت خريطة المعرفة أمام عمر.\n" + store.statusText
        case "map_status":
            return store.statusText
        case "build_map_from_cards":
            let fresh = store.buildFromCards()
            if boolArg(args, "open") ?? true {
                store.isPresented = true
            }
            return "بُنيت الخريطة من بطاقات الذاكرة الحية: \(fresh) عقدة جديدة، المجموع \(store.nodes.count)، إتقان \(store.progressPercent)٪."
        default:
            return nil
        }
    }
}
