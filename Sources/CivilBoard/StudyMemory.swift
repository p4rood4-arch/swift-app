import SwiftUI
import UIKit

// MARK: - الذاكرة الحية (Living Memory)
// بطاقات مراجعة بتكرار متباعد علمي (SM-2) يعيش داخل CivilBoard:
// Muse يصنع البطاقات من الدرس نفسه أثناء الشرح، والتطبيق يجدول
// مراجعتها في اللحظة المثالية قبل النسيان. لا تطبيق ملاحظات آخر
// يربط الشرح الحي بالذاكرة طويلة المدى هكذا.

struct StudyCard: Codable, Identifiable {
    var id = UUID()
    var front: String
    var back: String
    var topic: String = ""
    var source: String = ""
    var ease: Double = 2.5
    var intervalDays: Double = 0
    var repetitions: Int = 0
    var lapses: Int = 0
    var dueAt: Date = Date()
    var createdAt: Date = Date()
    var lastGrade: Int = -1

    var isDue: Bool { dueAt <= Date() }
    var isNew: Bool { repetitions == 0 && lastGrade < 0 }
    var mastery: Double {
        if isNew { return 0 }
        return min(1, intervalDays / 30)
    }
}

@MainActor
final class StudyStore: ObservableObject {
    static let shared = StudyStore()
    @Published private(set) var cards: [StudyCard] = []
    @Published var isPresented = false
    @Published private(set) var streakDays = 0
    @Published private(set) var totalReviews = 0
    @Published private(set) var xp = 0

    private let cardsKey = "CivilBoard.Study.Cards.v1"
    private let statsKey = "CivilBoard.Study.Stats.v1"

    private init() { load() }

    var dueCards: [StudyCard] {
        cards.filter { $0.isDue }.sorted { $0.dueAt < $1.dueAt }
    }
    var dueCount: Int { dueCards.count }
    var masteredCount: Int { cards.filter { $0.intervalDays >= 21 }.count }
    var nextDue: Date? { cards.map { $0.dueAt }.min() }

    func add(front: String, back: String, topic: String, source: String) -> StudyCard? {
        let f = front.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = back.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty, !b.isEmpty else { return nil }
        if let existing = cards.first(where: { $0.front == f }) { return existing }
        let card = StudyCard(front: f, back: b, topic: topic, source: source)
        cards.append(card)
        save()
        return card
    }

    func delete(id: UUID) {
        cards.removeAll { $0.id == id }
        save()
    }

    /// التقييم: 0 نسيت، 1 صعب، 2 جيد، 3 سهل — جدولة SM-2.
    @discardableResult
    func grade(id: UUID, grade: Int) -> StudyCard? {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return nil }
        var card = cards[i]
        let g = min(max(grade, 0), 3)
        switch g {
        case 0:
            card.lapses += 1
            card.repetitions = 0
            card.intervalDays = 0
            card.ease = max(1.3, card.ease - 0.2)
            card.dueAt = Date().addingTimeInterval(10 * 60)
        case 1:
            card.ease = max(1.3, card.ease - 0.15)
            card.intervalDays = card.repetitions == 0 ? 1 : max(1, card.intervalDays * 1.2)
            card.repetitions += 1
            card.dueAt = Date().addingTimeInterval(card.intervalDays * 86400)
        case 3:
            card.ease = min(2.8, card.ease + 0.15)
            let base = card.repetitions == 0 ? 4.0 : max(card.intervalDays, 1) * card.ease
            card.intervalDays = base * 1.3
            card.repetitions += 1
            card.dueAt = Date().addingTimeInterval(card.intervalDays * 86400)
        default:
            let base: Double
            if card.repetitions == 0 { base = 1 }
            else if card.repetitions == 1 { base = 3 }
            else { base = max(card.intervalDays, 1) * card.ease }
            card.intervalDays = base
            card.repetitions += 1
            card.dueAt = Date().addingTimeInterval(card.intervalDays * 86400)
        }
        card.lastGrade = g
        cards[i] = card
        totalReviews += 1
        xp += [2, 6, 10, 14][g]
        updateStreak()
        save()
        return card
    }

    func intervalPreview(card: StudyCard, grade: Int) -> String {
        switch grade {
        case 0: return "١٠ دقائق"
        case 1: return card.repetitions == 0 ? "يوم" : "\(Int(max(1, card.intervalDays * 1.2).rounded())) يوم"
        case 3:
            let base = card.repetitions == 0 ? 4.0 : max(card.intervalDays, 1) * card.ease
            return "\(Int((base * 1.3).rounded())) يوم"
        default:
            if card.repetitions == 0 { return "يوم" }
            if card.repetitions == 1 { return "٣ أيام" }
            return "\(Int((max(card.intervalDays, 1) * card.ease).rounded())) يوم"
        }
    }

    private func updateStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let key = "CivilBoard.Study.LastDay"
        let last = UserDefaults.standard.object(forKey: key) as? Date
        if let last {
            let lastDay = cal.startOfDay(for: last)
            if lastDay == today { return }
            let gap = cal.dateComponents([.day], from: lastDay, to: today).day ?? 99
            streakDays = gap == 1 ? streakDays + 1 : 1
        } else {
            streakDays = 1
        }
        UserDefaults.standard.set(today, forKey: key)
    }

    private func load() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: cardsKey),
           let decoded = try? JSONDecoder().decode([StudyCard].self, from: data) {
            cards = decoded
        }
        if let stats = d.dictionary(forKey: statsKey) {
            streakDays = stats["streak"] as? Int ?? 0
            totalReviews = stats["reviews"] as? Int ?? 0
            xp = stats["xp"] as? Int ?? 0
        }
    }

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(cards) {
            d.set(data, forKey: cardsKey)
        }
        d.set(["streak": streakDays, "reviews": totalReviews, "xp": xp], forKey: statsKey)
    }

    var statusText: String {
        var lines: [String] = []
        lines.append("الذاكرة الحية: \(cards.count) بطاقة، المستحقة الآن \(dueCount)، المتقنة \(masteredCount).")
        lines.append("سلسلة أيام المراجعة: \(streakDays)، مجموع المراجعات: \(totalReviews)، نقاط الخبرة: \(xp).")
        if dueCount == 0, let next = nextDue {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "ar")
            fmt.dateStyle = .medium
            fmt.timeStyle = .short
            lines.append("المراجعة القادمة: \(fmt.string(from: next)).")
        }
        let topics = Dictionary(grouping: cards, by: { $0.topic.isEmpty ? "عام" : $0.topic })
        for (topic, group) in topics.sorted(by: { $0.key < $1.key }) {
            let due = group.filter { $0.isDue }.count
            lines.append("موضوع «\(topic)»: \(group.count) بطاقة، مستحق \(due).")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - أدوات Muse للذاكرة الحية

extension MCPTools {
    static let studyToolNames: [String] = [
        "add_flashcards", "list_flashcards", "grade_flashcard",
        "study_status", "open_study", "delete_flashcard"
    ]

    static func studyTool(name: String, args: [String: Any]) throws -> String? {
        guard studyToolNames.contains(name) else { return nil }
        let store = StudyStore.shared
        switch name {
        case "add_flashcards":
            let topic = stringArg(args, "topic") ?? ""
            let source = stringArg(args, "source") ?? ""
            var added = 0
            if let raw = args["cards"] as? [Any] {
                for item in raw {
                    guard let dict = item as? [String: Any],
                          let front = dict["front"] as? String,
                          let back = dict["back"] as? String else { continue }
                    let cardTopic = dict["topic"] as? String ?? topic
                    if store.add(front: front, back: back, topic: cardTopic, source: source) != nil {
                        added += 1
                    }
                }
            } else if let front = stringArg(args, "front"), let back = stringArg(args, "back") {
                if store.add(front: front, back: back, topic: topic, source: source) != nil {
                    added = 1
                }
            }
            guard added > 0 else {
                throw MCPToolError(message: "أعطِ cards: مصفوفة {front, back, topic?} أو front/back لبطاقة واحدة.")
            }
            return "أُضيفت \(added) بطاقة إلى الذاكرة الحية (المجموع \(store.cards.count)، المستحق الآن \(store.dueCount)). "
                + "ستظهر لعمر في مراجعة اليوم وتُجدول بتكرار متباعد علمي. افتحها له بـ open_study متى شئت."
        case "list_flashcards":
            let dueOnly = boolArg(args, "due_only") ?? false
            let list = dueOnly ? store.dueCards : store.cards
            if list.isEmpty {
                return dueOnly ? "لا بطاقات مستحقة الآن. " + store.statusText
                               : "لا بطاقات بعد. اصنعها من الدرس بـ add_flashcards."
            }
            var lines: [String] = []
            for (i, card) in list.enumerated() {
                let state = card.isNew ? "جديدة" : (card.isDue ? "مستحقة" : "بعد \(Int(card.intervalDays.rounded())) يوم")
                lines.append("[\(i)] id=\(card.id.uuidString) (\(state)) موضوع: \(card.topic.isEmpty ? "عام" : card.topic)\n  س: \(card.front)\n  ج: \(card.back)")
            }
            return lines.joined(separator: "\n")
        case "grade_flashcard":
            let grade: Int
            if let g = intArg(args, "grade") {
                grade = g
            } else {
                switch (stringArg(args, "grade_text") ?? "good").lowercased() {
                case "again", "forgot": grade = 0
                case "hard": grade = 1
                case "easy": grade = 3
                default: grade = 2
                }
            }
            let target: StudyCard?
            if let idText = stringArg(args, "id"), let uuid = UUID(uuidString: idText) {
                target = store.cards.first { $0.id == uuid }
            } else if let index = intArg(args, "index"), store.cards.indices.contains(index) {
                target = store.cards[index]
            } else {
                target = store.dueCards.first
            }
            guard let card = target, let graded = store.grade(id: card.id, grade: grade) else {
                throw MCPToolError(message: "لا بطاقة مطابقة (id أو index من list_flashcards، أو اتركهما لأول مستحقة).")
            }
            let when = grade == 0 ? "بعد ١٠ دقائق" : "بعد \(Int(graded.intervalDays.rounded())) يوم"
            return "قُيّمت بطاقة «\(graded.front)» — المراجعة القادمة \(when). المستحق المتبقي الآن: \(store.dueCount)."
        case "delete_flashcard":
            guard let idText = stringArg(args, "id"), let uuid = UUID(uuidString: idText) else {
                throw MCPToolError(message: "أعطِ id البطاقة من list_flashcards.")
            }
            store.delete(id: uuid)
            return "حُذفت البطاقة. المتبقي \(store.cards.count)."
        case "open_study":
            store.isPresented = true
            return "فتحتُ لعمر شاشة الذاكرة الحية أمام عينيه: \(store.dueCount) بطاقة مستحقة، سلسلة \(store.streakDays) يوم، \(store.xp) نقطة خبرة."
        default:
            return store.statusText
        }
    }
}

// MARK: - شاشة المراجعة

struct StudyReviewView: View {
    @ObservedObject private var store = StudyStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var flip: Double = 0
    @State private var reviewedThisSession = 0
    @State private var showAdd = false
    @State private var newFront = ""
    @State private var newBack = ""

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [Color.indigo.opacity(0.16), Color.cyan.opacity(0.10)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                VStack(spacing: 18) {
                    statsBar
                    if let card = store.dueCards.first {
                        cardView(card)
                        if revealed {
                            gradeBar(card)
                        } else {
                            Button { reveal() } label: {
                                Text("أظهر الجواب")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.borderedProminent)
                            .padding(.horizontal, 24)
                        }
                    } else {
                        doneView
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 12)
            }
            .navigationTitle("الذاكرة الحية")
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

    private var statsBar: some View {
        HStack(spacing: 14) {
            Label("\(store.dueCount) مستحقة", systemImage: "rectangle.stack.fill")
            Label("\(store.streakDays) يوم", systemImage: "flame.fill")
                .foregroundStyle(.orange)
            Label("\(store.xp) نقطة", systemImage: "star.fill")
                .foregroundStyle(.yellow)
            Label("\(store.masteredCount) متقنة", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
    }

    private func cardView(_ card: StudyCard) -> some View {
        VStack(spacing: 16) {
            if !card.topic.isEmpty {
                Text(card.topic)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.indigo.opacity(0.15), in: Capsule())
                    .foregroundStyle(.indigo)
            }
            Text(revealed ? card.back : card.front)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 190)
                .padding(.horizontal, 22)
            Text(revealed ? "الجواب" : "اضغط البطاقة أو زر الإظهار بعد أن تتذكر")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ProgressView(value: card.mastery)
                .tint(.green)
                .padding(.horizontal, 30)
        }
        .padding(.vertical, 26)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .stroke(Color.indigo.opacity(0.25), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
        .padding(.horizontal, 24)
        .rotation3DEffect(.degrees(flip), axis: (x: 0, y: 1, z: 0))
        .onTapGesture { if !revealed { reveal() } }
    }

    private func gradeBar(_ card: StudyCard) -> some View {
        HStack(spacing: 10) {
            gradeButton(card, grade: 0, title: "نسيت", color: .red)
            gradeButton(card, grade: 1, title: "صعب", color: .orange)
            gradeButton(card, grade: 2, title: "جيد", color: .green)
            gradeButton(card, grade: 3, title: "سهل", color: .blue)
        }
        .padding(.horizontal, 20)
    }

    private func gradeButton(_ card: StudyCard, grade: Int, title: String, color: Color) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                store.grade(id: card.id, grade: grade)
                reviewedThisSession += 1
                revealed = false
                flip = 0
            }
        } label: {
            VStack(spacing: 3) {
                Text(title).font(.headline)
                Text(store.intervalPreview(card: card, grade: grade))
                    .font(.caption2)
                    .opacity(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .foregroundStyle(color)
        }
    }

    private var doneView: some View {
        VStack(spacing: 16) {
            Image(systemName: store.cards.isEmpty ? "sparkles" : "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(store.cards.isEmpty ? Color.indigo : Color.green)
            Text(store.cards.isEmpty ? "ذاكرتك الحية جاهزة للانطلاق" : "أنهيت مراجعة اليوم")
                .font(.title2.weight(.bold))
            Text(store.cards.isEmpty
                 ? "اطلب من Muse أثناء أي شرح أن يصنع بطاقات من الدرس، وستعود إليك هنا في اللحظة المثالية قبل أن تنساها. أو أضف بطاقة بنفسك بزر +."
                 : "راجعت \(reviewedThisSession) بطاقة في هذه الجلسة. \(store.statusText)")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .padding(.top, 40)
    }

    private var addForm: some View {
        NavigationStack {
            Form {
                Section("السؤال") {
                    TextField("ما السؤال؟", text: $newFront, axis: .vertical)
                }
                Section("الجواب") {
                    TextField("ما الجواب؟", text: $newBack, axis: .vertical)
                }
                Button("أضف البطاقة") {
                    if store.add(front: newFront, back: newBack, topic: "", source: "يدوي") != nil {
                        newFront = ""
                        newBack = ""
                        showAdd = false
                    }
                }
                .disabled(newFront.isEmpty || newBack.isEmpty)
            }
            .navigationTitle("بطاقة جديدة")
            .navigationBarTitleDisplayMode(.inline)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.medium])
    }

    private func reveal() {
        withAnimation(.easeInOut(duration: 0.28)) { flip = 90 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            revealed = true
            flip = -90
            withAnimation(.easeInOut(duration: 0.28)) { flip = 0 }
        }
    }
}
