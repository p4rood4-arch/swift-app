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
    @Published var examPresented = false
    @Published var examTopic = ""
    @Published var examCount = 10
    @Published private(set) var streakDays = 0
    @Published private(set) var totalReviews = 0
    @Published private(set) var xp = 0
    @Published private(set) var examsTaken = 0
    @Published private(set) var bestExamPercent = 0

    private let cardsKey = "CivilBoard.Study.Cards.v1"
    private let statsKey = "CivilBoard.Study.Stats.v1"

    private init() { load() }

    var dueCards: [StudyCard] {
        cards.filter { $0.isDue }.sorted { $0.dueAt < $1.dueAt }
    }
    var dueCount: Int { dueCards.count }
    var masteredCount: Int { cards.filter { $0.intervalDays >= 21 }.count }
    var nextDue: Date? { cards.map { $0.dueAt }.min() }

    /// خريطة الإتقان: كل موضوع بنسبة إتقانه، الأضعف أولاً — يعرف عمر
    /// وClaude أين يركّزان قبل الامتحان بدل التخمين.
    struct TopicMastery: Identifiable {
        var id: String { topic }
        var topic: String
        var count: Int
        var due: Int
        var mastery: Double
    }

    var topicMastery: [TopicMastery] {
        let groups = Dictionary(grouping: cards) { $0.topic.isEmpty ? "عام" : $0.topic }
        var result: [TopicMastery] = []
        for (topic, group) in groups {
            let sum = group.reduce(0.0) { $0 + $1.mastery }
            let due = group.filter { $0.isDue }.count
            result.append(TopicMastery(topic: topic, count: group.count,
                                       due: due, mastery: sum / Double(group.count)))
        }
        return result.sorted { $0.mastery < $1.mastery }
    }

    var weakestTopic: TopicMastery? { topicMastery.first }

    /// جاهزية الامتحان ٠–١٠٠: متوسط الإتقان مع خصم للمستحق المتأخر.
    var readinessPercent: Int {
        guard !cards.isEmpty else { return 0 }
        let sum = cards.reduce(0.0) { $0 + $1.mastery }
        let base = sum / Double(cards.count)
        let overdue = Double(dueCount) / Double(cards.count)
        let value = max(0, base - overdue * 0.25)
        return Int((value * 100).rounded())
    }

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

    struct ExamQuestion: Identifiable {
        enum Kind { case mcq, trueFalse, fillBlank }
        var id: UUID { card.id }
        var card: StudyCard
        var options: [String]
        var correctIndex: Int
        var kind: Kind = .mcq
        var prompt: String = ""
        var displayPrompt: String { prompt.isEmpty ? card.front : prompt }
        var kindLabel: String {
            switch kind {
            case .mcq: return "اختيار من متعدد"
            case .trueFalse: return "صح أم خطأ؟"
            case .fillBlank: return "أكمل الفراغ — اكتب الإجابة"
            }
        }
    }

    /// تصحيح إجابة مكتوبة بتسامح عربي: تطبيع الهمزات/التاء،
    /// قبول الاحتواء، أو تطابق ٦٠٪ من كلمات الإجابة المهمة.
    static func isTypedCorrect(_ typed: String, expected: String) -> Bool {
        let t = MCPTools.normalizeForMatch(typed)
        let e = MCPTools.normalizeForMatch(expected)
        guard !t.isEmpty, !e.isEmpty else { return false }
        if t == e { return true }
        if t.count >= 3 && (t.contains(e) || e.contains(t)) { return true }
        let eWords = e.split(separator: " ").map(String.init).filter { $0.count > 2 }
        guard !eWords.isEmpty else { return false }
        let tWords = Set(t.split(separator: " ").map(String.init))
        let hits = eWords.filter { tWords.contains($0) }.count
        return Double(hits) / Double(eWords.count) >= 0.6
    }

    /// أسئلة اختيار من متعدد مولّدة من بطاقات عمر نفسه: الأضعف
    /// والمستحقة أولاً، والمشتتات من إجابات بطاقات أخرى (نفس
    /// الموضوع أولاً حتى تكون صعبة فعلاً). يحتاج ٤ بطاقات على الأقل.
    func makeExam(count: Int, topic: String) -> [ExamQuestion] {
        guard cards.count >= 4 else { return [] }
        var pool = cards
        if !topic.isEmpty {
            let filtered = cards.filter { $0.topic == topic }
            if filtered.count >= 1 { pool = filtered }
        }
        let ordered = pool.sorted { a, b in
            if a.isDue != b.isDue { return a.isDue }
            return a.mastery < b.mastery
        }
        let chosen = Array(ordered.prefix(max(1, count)))
        var questions: [ExamQuestion] = []
        // أنواع مختلطة كامتحان حقيقي: اختيار، صح/خطأ، اختيار، إكمال.
        let pattern: [ExamQuestion.Kind] = [.mcq, .trueFalse, .mcq, .fillBlank]
        for (position, card) in chosen.enumerated() {
            let kind = pattern[position % pattern.count]
            var distractors: [String] = []
            let sameTopic = cards.filter { $0.topic == card.topic && $0.id != card.id }
            let others = cards.filter { $0.topic != card.topic }
            for candidate in (sameTopic + others).shuffled() {
                if distractors.count >= 3 { break }
                if candidate.back != card.back && !distractors.contains(candidate.back) {
                    distractors.append(candidate.back)
                }
            }
            switch kind {
            case .fillBlank:
                questions.append(ExamQuestion(card: card, options: [],
                                              correctIndex: 0, kind: .fillBlank))
            case .trueFalse:
                guard let wrong = distractors.first else { continue }
                let statementIsTrue = Bool.random()
                let shown = statementIsTrue ? card.back : wrong
                let prompt = card.front + "\nالإجابة المقترحة: " + shown
                questions.append(ExamQuestion(card: card, options: ["صح", "خطأ"],
                                              correctIndex: statementIsTrue ? 0 : 1,
                                              kind: .trueFalse, prompt: prompt))
            case .mcq:
                guard distractors.count >= 2 else { continue }
                var options = distractors + [card.back]
                options.shuffle()
                let correct = options.firstIndex(of: card.back) ?? 0
                questions.append(ExamQuestion(card: card, options: options,
                                              correctIndex: correct))
            }
        }
        return questions
    }

    func recordExam(correct: Int, total: Int) {
        guard total > 0 else { return }
        examsTaken += 1
        let percent = Int((Double(correct) / Double(total) * 100).rounded())
        if percent > bestExamPercent { bestExamPercent = percent }
        xp += correct * 5
        updateStreak()
        save()
    }

    var examStatusText: String {
        var lines: [String] = []
        lines.append("مدرب الامتحان: جاهزية عمر \(readinessPercent)٪، امتحانات خاضها \(examsTaken)، أفضل نتيجة \(bestExamPercent)٪.")
        if cards.count < 4 {
            lines.append("يحتاج ٤ بطاقات على الأقل لصنع امتحان اختيار من متعدد (عنده \(cards.count)). اصنع بطاقات من الدرس بـ add_flashcards أولاً.")
        }
        for item in topicMastery {
            let percent = Int((item.mastery * 100).rounded())
            lines.append("موضوع «\(item.topic)»: إتقان \(percent)٪، \(item.count) بطاقة، مستحق \(item.due).")
        }
        if let weak = weakestTopic, cards.count >= 4 {
            lines.append("أضعف موضوع: «\(weak.topic)». ابدأ به: اشرحه، اصنع بطاقاته، ثم افتح امتحانه بـ open_exam topic=\(weak.topic).")
        }
        return lines.joined(separator: "\n")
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
            examsTaken = stats["exams"] as? Int ?? 0
            bestExamPercent = stats["bestExam"] as? Int ?? 0
        }
    }

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(cards) {
            d.set(data, forKey: cardsKey)
        }
        d.set(["streak": streakDays, "reviews": totalReviews, "xp": xp,
               "exams": examsTaken, "bestExam": bestExamPercent], forKey: statsKey)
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
        "study_status", "open_study", "delete_flashcard",
        "open_exam", "exam_status"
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
        case "open_exam":
            guard store.cards.count >= 4 else {
                throw MCPToolError(message: "الامتحان يحتاج ٤ بطاقات على الأقل (عنده \(store.cards.count)). اصنع بطاقات من الدرس بـ add_flashcards ثم أعد المحاولة.")
            }
            store.examTopic = stringArg(args, "topic") ?? ""
            store.examCount = min(max(intArg(args, "count") ?? 10, 1), 30)
            store.examPresented = true
            let scope = store.examTopic.isEmpty ? "كل المواضيع، الأضعف أولاً" : "موضوع «\(store.examTopic)»"
            return "فتحتُ لعمر مدرب الامتحان أمام عينيه: \(store.examCount) سؤال اختيار من متعدد من بطاقاته (\(scope))، جاهزيته الحالية \(store.readinessPercent)٪. إجاباته تُقيَّم تلقائياً وتعيد جدولة البطاقات."
        case "exam_status":
            return store.examStatusText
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
    @State private var showExam = false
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
                    Button { showExam = true } label: { Image(systemName: "target") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd.toggle() } label: { Image(systemName: "plus.circle.fill") }
                }
            }
            .sheet(isPresented: $showAdd) { addForm }
            .sheet(isPresented: $showExam) { ExamCoachView() }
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
            if !store.cards.isEmpty {
                masteryMap
            }
        }
        .padding(.top, 40)
    }

    /// خريطة الإتقان: أضعف موضوع أولاً، حتى يعرف عمر أين يركّز.
    private var masteryMap: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("خريطة الإتقان")
                    .font(.headline)
                Spacer()
                Text("جاهزية الامتحان \(store.readinessPercent)٪")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.indigo)
            }
            ForEach(store.topicMastery) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.topic).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(Int((item.mastery * 100).rounded()))٪ · \(item.count) بطاقة")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: item.mastery)
                        .tint(item.mastery < 0.34 ? Color.red : (item.mastery < 0.67 ? Color.orange : Color.green))
                }
            }
            if store.cards.count >= 4 {
                Button { showExam = true } label: {
                    Label("ابدأ امتحاناً تجريبياً", systemImage: "target")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 24)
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

// MARK: - مدرب الامتحان (Exam Coach)
// امتحان اختيار من متعدد يولد من بطاقات عمر نفسه، الأضعف أولاً.
// كل إجابة تعيد جدولة بطاقتها فوراً: الصحيحة تتباعد، والخاطئة
// تعود بعد ١٠ دقائق — الامتحان والمراجعة نظام واحد لا اثنان.

struct ExamCoachView: View {
    @ObservedObject private var store = StudyStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var questions: [StudyStore.ExamQuestion] = []
    @State private var index = 0
    @State private var selected: Int? = nil
    @State private var correctCount = 0
    @State private var finished = false
    @State private var startedAt = Date()
    @State private var typedAnswer = ""
    @State private var typedCorrect: Bool? = nil
    @State private var missed: [StudyStore.ExamQuestion] = []

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [Color.orange.opacity(0.14), Color.indigo.opacity(0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                ScrollView {
                VStack(spacing: 18) {
                    if questions.isEmpty {
                        emptyView
                    } else if finished {
                        resultView
                    } else if index < questions.count {
                        questionView(questions[index])
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                }
                .padding(.top, 14)
                .padding(.horizontal, 22)
            }
            .navigationTitle("مدرب الامتحان")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                }
            }
            .onAppear { start() }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func start() {
        questions = store.makeExam(count: store.examCount, topic: store.examTopic)
        index = 0
        selected = nil
        correctCount = 0
        finished = false
        startedAt = Date()
        typedAnswer = ""
        typedCorrect = nil
        missed = []
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "target")
                .font(.system(size: 60))
                .foregroundStyle(.orange)
            Text("الامتحان يحتاج ٤ بطاقات على الأقل")
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
            Text("عندك الآن \(store.cards.count) بطاقة. اطلب من Muse أن يصنع بطاقات من درسك أثناء الشرح، وسيولد منها امتحانك هنا — الأضعف أولاً.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 50)
    }

    private func questionView(_ question: StudyStore.ExamQuestion) -> some View {
        VStack(spacing: 16) {
            HStack {
                Text("سؤال \(index + 1) من \(questions.count)")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("صحيح: \(correctCount)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            }
            ProgressView(value: Double(index), total: Double(max(questions.count, 1)))
                .tint(.orange)
            if !question.card.topic.isEmpty {
                Text(question.card.topic)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.15), in: Capsule())
                    .foregroundStyle(.orange)
            }
            Text(question.kindLabel)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.indigo.opacity(0.15), in: Capsule())
                .foregroundStyle(.indigo)
            Text(question.displayPrompt)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 110)
                .padding(.horizontal, 16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            if question.kind == .fillBlank {
                fillBlankView(question)
            } else {
                ForEach(Array(question.options.enumerated()), id: \.offset) { pair in
                    optionButton(question, optionIndex: pair.offset, text: pair.element)
                }
            }
            if selected != nil && question.kind == .trueFalse {
                Text("الإجابة الصحيحة: \(question.card.back)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
            }
            if selected != nil {
                Button { next() } label: {
                    Text(index + 1 >= questions.count ? "عرض النتيجة" : "السؤال التالي")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: 600)
    }

    private func fillBlankView(_ question: StudyStore.ExamQuestion) -> some View {
        VStack(spacing: 12) {
            TextField("اكتب إجابتك هنا…", text: $typedAnswer, axis: .vertical)
                .font(.body.weight(.medium))
                .padding(14)
                .background(Color.indigo.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.indigo.opacity(0.4), lineWidth: 1))
                .disabled(typedCorrect != nil)
            if typedCorrect == nil {
                Button { answerTyped(question) } label: {
                    Text("تحقق من الإجابة").font(.headline)
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty)
            } else if let ok = typedCorrect {
                Label(ok ? "صحيح — أحسنت" : "ليست دقيقة",
                      systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(ok ? .green : .red)
                Text("الإجابة الصحيحة: \(question.card.back)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func answerTyped(_ question: StudyStore.ExamQuestion) {
        guard typedCorrect == nil else { return }
        let ok = StudyStore.isTypedCorrect(typedAnswer, expected: question.card.back)
        UIImpactFeedbackGenerator(style: ok ? .light : .heavy).impactOccurred()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            typedCorrect = ok
            selected = ok ? 0 : 1
            if ok { correctCount += 1 } else { missed.append(question) }
        }
        store.grade(id: question.card.id, grade: ok ? 3 : 0)
    }

    private func optionColor(_ question: StudyStore.ExamQuestion, _ optionIndex: Int) -> Color {
        guard let chosen = selected else { return .indigo }
        if optionIndex == question.correctIndex { return .green }
        if optionIndex == chosen { return .red }
        return .gray
    }

    private func optionButton(_ question: StudyStore.ExamQuestion,
                              optionIndex: Int, text: String) -> some View {
        let color = optionColor(question, optionIndex)
        return Button { answer(question, optionIndex) } label: {
            HStack(spacing: 10) {
                Text(text)
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.leading)
                Spacer()
                if selected != nil && optionIndex == question.correctIndex {
                    Image(systemName: "checkmark.circle.fill")
                } else if selected == optionIndex {
                    Image(systemName: "xmark.circle.fill")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(color.opacity(selected == nil ? 0.10 : 0.18),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(color.opacity(0.45), lineWidth: 1))
            .foregroundStyle(selected == nil ? Color.primary : color)
        }
        .disabled(selected != nil)
    }

    private func answer(_ question: StudyStore.ExamQuestion, _ optionIndex: Int) {
        guard selected == nil else { return }
        let isCorrect = optionIndex == question.correctIndex
        UIImpactFeedbackGenerator(style: isCorrect ? .light : .heavy).impactOccurred()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            selected = optionIndex
            if isCorrect { correctCount += 1 } else { missed.append(question) }
        }
        // الامتحان يغذي الذاكرة: صحيحة تتباعد، خاطئة تعود بعد ١٠ دقائق.
        store.grade(id: question.card.id, grade: isCorrect ? 2 : 0)
    }

    private func next() {
        if index + 1 >= questions.count {
            store.recordExam(correct: correctCount, total: questions.count)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                finished = true
            }
        } else {
            withAnimation(.easeInOut(duration: 0.25)) {
                index += 1
                selected = nil
                typedAnswer = ""
                typedCorrect = nil
            }
        }
    }

    private var resultView: some View {
        let total = max(questions.count, 1)
        let percent = Int((Double(correctCount) / Double(total) * 100).rounded())
        let seconds = Int(Date().timeIntervalSince(startedAt))
        return VStack(spacing: 16) {
            Image(systemName: percent >= 80 ? "trophy.fill" : "target")
                .font(.system(size: 64))
                .foregroundStyle(percent >= 80 ? Color.yellow : Color.orange)
            Text("\(percent)٪")
                .font(.system(size: 54, weight: .heavy, design: .rounded))
            Text("أجبت صحيحاً عن \(correctCount) من \(questions.count) في \(seconds) ثانية.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(resultAdvice(percent))
                .font(.body.weight(.medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
            Text("جاهزيتك الآن \(store.readinessPercent)٪ · أفضل نتيجة \(store.bestExamPercent)٪ · امتحاناتك \(store.examsTaken)")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
            if !missed.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("راجع أخطاءك (\(missed.count)) — عادت لمراجعة بعد ١٠ دقائق")
                        .font(.headline).foregroundStyle(.red)
                    ForEach(missed) { q in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(q.card.front).font(.subheadline.weight(.bold))
                            Text("الصواب: \(q.card.back)")
                                .font(.subheadline).foregroundStyle(.green)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.red.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { start() } label: {
                Label("امتحان جديد", systemImage: "arrow.clockwise")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            Button { dismiss() } label: {
                Text("إغلاق").font(.headline)
            }
        }
        .padding(.top, 36)
        .frame(maxWidth: 560)
    }

    private func resultAdvice(_ percent: Int) -> String {
        if percent >= 90 { return "ممتاز — هذا مستوى الإتقان. البطاقات الصحيحة تباعدت، وركّز على موضوع جديد." }
        if percent >= 70 { return "قوي. الخاطئة عادت إلى مراجعة بعد ١٠ دقائق، فأعدها اليوم وتثبت." }
        if percent >= 50 { return "في الطريق. اطلب من Muse إعادة شرح أضعف موضوع ثم امتحن نفسك فيه وحده." }
        return "لا بأس — الامتحان كشف ما يحتاج شرحاً. اطلب من Muse أن يشرح أضعف موضوع من جديد ويصنع بطاقاته."
    }
}
