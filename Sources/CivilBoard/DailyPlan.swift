import SwiftUI
import UIKit
import Combine

// MARK: - خطة اليوم الذكية (Smart Daily Plan)
// لا تطبيق ملاحظات يخبر الطالب ماذا يذاكر الآن بالضبط. هنا خطة
// واحدة حية تُبنى من بيانات عمر نفسه: بطاقات مستحقة، أضعف موضوع،
// هدف التركيز، وخريطة المعرفة — مرتبة بالأولوية، وكل خطوة زر
// يفتح أداتها مباشرة. Muse يقرأ الخطة بـ daily_plan ويقود اليوم.

@MainActor
final class DailyPlanStore: ObservableObject {
    static let shared = DailyPlanStore()

    @Published var isPresented = false

    private init() {}

    enum Action: String {
        case review
        case exam
        case focus
        case map
        case none
    }

    struct Step: Identifiable {
        var id: String { title }
        var symbol: String
        var title: String
        var detail: String
        var minutes: Int
        var action: Action
        var colorName: String
    }

    var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 5 { return "سهرة مذاكرة يا عمر؟" }
        if hour < 12 { return "صباح الخير يا عمر" }
        if hour < 17 { return "نهارك سعيد يا عمر" }
        if hour < 21 { return "مساء الخير يا عمر" }
        return "ليلة مذاكرة هادئة يا عمر"
    }

    /// نسبة إنجاز اليوم: هدف التركيز + جاهزية الامتحان + خريطة
    /// المعرفة + خلوّ قائمة المستحق، بأوزان متساوية تقريباً.
    var dayScore: Int {
        let study = StudyStore.shared
        let focus = FocusStore.shared
        let map = KnowledgeMapStore.shared
        var parts: [Double] = []
        parts.append(focus.goalProgress)
        if !study.cards.isEmpty {
            parts.append(Double(study.readinessPercent) / 100.0)
            let cleared = study.dueCount == 0 ? 1.0 : 0.0
            parts.append(cleared)
        }
        if !map.nodes.isEmpty {
            parts.append(Double(map.progressPercent) / 100.0)
        }
        guard !parts.isEmpty else { return 0 }
        let sum = parts.reduce(0.0) { $0 + $1 }
        return Int((sum / Double(parts.count) * 100).rounded())
    }

    var steps: [Step] {
        let study = StudyStore.shared
        let focus = FocusStore.shared
        let map = KnowledgeMapStore.shared
        var result: [Step] = []

        if study.dueCount > 0 {
            let mins = max(2, min(20, study.dueCount))
            result.append(Step(
                symbol: "rectangle.stack.fill",
                title: "راجع \(study.dueCount) بطاقة مستحقة",
                detail: "المراجعة الآن تثبّت المعلومة قبل أن تُنسى.",
                minutes: mins, action: .review, colorName: "indigo"))
        }

        if let weak = study.weakestTopic, study.cards.count >= 4 {
            let pct = Int((weak.mastery * 100).rounded())
            result.append(Step(
                symbol: "target",
                title: "قوِّ أضعف موضوع: \(weak.topic)",
                detail: "إتقانه \(pct)٪ فقط — امتحان تجريبي قصير يرفعه أسرع من إعادة القراءة.",
                minutes: 10, action: .exam, colorName: "red"))
        }

        if !focus.goalReached {
            let left = max(1, focus.dailyGoalMinutes - focus.minutesToday)
            let session = min(25, left)
            let topic = study.weakestTopic?.topic ?? "درس اليوم"
            result.append(Step(
                symbol: "flame.fill",
                title: "جلسة تركيز \(session) دقيقة في \(topic)",
                detail: "أنجزت \(focus.minutesToday) من هدف \(focus.dailyGoalMinutes) دقيقة اليوم.",
                minutes: session, action: .focus, colorName: "teal"))
        }

        if map.nodes.isEmpty {
            if !study.cards.isEmpty {
                result.append(Step(
                    symbol: "point.3.connected.trianglepath.dotted",
                    title: "ابنِ خريطة معرفتك من بطاقاتك",
                    detail: "ترى بنية موادك كلها دفعة واحدة وتعرف أين الثغرات.",
                    minutes: 3, action: .map, colorName: "purple"))
            }
        } else if map.progressPercent < 100 {
            result.append(Step(
                symbol: "point.3.connected.trianglepath.dotted",
                title: "أكمل خريطة المعرفة (\(map.progressPercent)٪)",
                detail: "بقي \(map.nodes.count - map.learnedCount) مفهوماً لم تُتقنه بعد.",
                minutes: 5, action: .map, colorName: "purple"))
        }

        if result.isEmpty {
            result.append(Step(
                symbol: "checkmark.seal.fill",
                title: "يومك مكتمل يا بطل",
                detail: "لا بطاقات مستحقة وهدف التركيز تحقق. اطلب من Muse درساً جديداً أو امتحاناً أصعب.",
                minutes: 0, action: .none, colorName: "green"))
        }
        return result
    }

    var totalMinutes: Int {
        steps.reduce(0) { $0 + $1.minutes }
    }

    var statusText: String {
        let study = StudyStore.shared
        let focus = FocusStore.shared
        var lines: [String] = []
        lines.append("خطة اليوم الذكية: إنجاز اليوم \(dayScore)٪، "
            + "سلسلة المراجعة \(study.streakDays) يوم، "
            + "نقاط \(study.xp)، تركيز اليوم \(focus.minutesToday)/\(focus.dailyGoalMinutes) دقيقة.")
        lines.append("الخطوات مرتبة بالأولوية (المجموع نحو \(totalMinutes) دقيقة):")
        for (index, step) in steps.enumerated() {
            lines.append("\(index + 1). \(step.title) — \(step.detail) "
                + "(نحو \(step.minutes) دقيقة، إجراء: \(step.action.rawValue))")
        }
        lines.append("قُد عمر خطوة خطوة: افتح الأداة المناسبة لكل خطوة "
            + "(open_study/open_exam/start_focus/open_map) ولا تقفز للأصعب أولاً.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - واجهة خطة اليوم

struct DailyPlanView: View {
    @ObservedObject private var plan = DailyPlanStore.shared
    @ObservedObject private var study = StudyStore.shared
    @ObservedObject private var focus = FocusStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    ForEach(Array(plan.steps.enumerated()), id: \.element.id) { pair in
                        stepCard(pair.element, number: pair.offset + 1)
                    }
                    Text("الخطة تتحدث وحدها من بياناتك: كل مراجعة وجلسة تركيز وعقدة تُتقنها تغيّر خطوات الغد.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("خطة اليوم")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(plan.greeting)
                .font(.title2.bold())
            Text("إنجاز اليوم \(plan.dayScore)٪ · خطتك نحو \(plan.totalMinutes) دقيقة")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ProgressView(value: Double(plan.dayScore), total: 100)
                .tint(.orange)
            HStack(spacing: 8) {
                chip(symbol: "flame.fill", text: "سلسلة \(study.streakDays) يوم", color: .orange)
                chip(symbol: "star.fill", text: "\(study.xp) نقطة", color: .yellow)
                chip(symbol: "target", text: "تركيز \(focus.minutesToday)/\(focus.dailyGoalMinutes) د", color: .teal)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color.orange.opacity(0.16), Color.pink.opacity(0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18))
    }

    private func chip(symbol: String, text: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func color(for name: String) -> Color {
        switch name {
        case "indigo": return .indigo
        case "red": return .red
        case "teal": return .teal
        case "purple": return .purple
        case "green": return .green
        default: return .orange
        }
    }

    private func stepCard(_ step: DailyPlanStore.Step, number: Int) -> some View {
        let tint = color(for: step.colorName)
        return Button {
            open(step.action)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(tint.opacity(0.15)).frame(width: 46, height: 46)
                    Image(systemName: step.symbol)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(number). \(step.title)")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(step.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                if step.minutes > 0 {
                    Text("\(step.minutes) د")
                        .font(.caption.bold())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.12), in: Capsule())
                }
                if step.action != .none {
                    Image(systemName: "chevron.left")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(step.action == .none)
    }

    private func open(_ action: DailyPlanStore.Action) {
        guard action != .none else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            switch action {
            case .review:
                StudyStore.shared.isPresented = true
            case .exam:
                let study = StudyStore.shared
                study.examTopic = study.weakestTopic?.topic ?? ""
                study.examCount = 10
                study.examPresented = true
            case .focus:
                FocusStore.shared.isPresented = true
            case .map:
                KnowledgeMapStore.shared.isPresented = true
            case .none:
                break
            }
        }
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let planToolNames: [String] = ["daily_plan", "open_daily_plan"]

    static func planTool(name: String, args: [String: Any]) throws -> String? {
        guard planToolNames.contains(name) else { return nil }
        let store = DailyPlanStore.shared
        switch name {
        case "daily_plan":
            return store.statusText
        case "open_daily_plan":
            store.isPresented = true
            return "فُتحت خطة اليوم الذكية أمام عمر.\n" + store.statusText
        default:
            return nil
        }
    }
}
