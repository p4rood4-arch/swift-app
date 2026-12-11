import SwiftUI
import UIKit
import Combine

// MARK: - استوديو الدراسة (Study Hub)
// إعادة تصميم: خمس أدوات دراسة جديدة كانت خمسة أزرار تزحم الشريط
// السفلي (١٣ زراً = فيض على عرض الآيفون). الآن زر واحد أنيق يفتح
// استوديو واحداً: تحية اليوم ونتيجته في الأعلى، وكل أداة بطاقة حية
// تعرض حالتها الحقيقية (مستحق، تركيز، خريطة...) وتفتح بلمسة.

@MainActor
final class StudyHubStore: ObservableObject {
    static let shared = StudyHubStore()
    @Published var isPresented = false
    private init() {}
}

struct StudyHubView: View {
    @ObservedObject private var plan = DailyPlanStore.shared
    @ObservedObject private var study = StudyStore.shared
    @ObservedObject private var focus = FocusStore.shared
    @ObservedObject private var map = KnowledgeMapStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)],
                              spacing: 12) {
                        card(symbol: "sun.max.fill", color: .orange,
                             title: "خطة اليوم",
                             detail: plan.steps.first?.title ?? "خطواتك مرتبة بالأولوية") {
                            DailyPlanStore.shared.isPresented = true
                        }
                        card(symbol: "rectangle.stack.fill", color: .indigo,
                             title: "الذاكرة الحية",
                             detail: study.dueCount > 0
                                ? "\(study.dueCount) بطاقة مستحقة الآن"
                                : "\(study.cards.count) بطاقة • سلسلة \(study.streakDays) يوم") {
                            StudyStore.shared.isPresented = true
                        }
                        card(symbol: "target", color: .red,
                             title: "مدرب الامتحان",
                             detail: study.cards.count >= 4
                                ? "جاهزيتك \(study.readinessPercent)٪"
                                : "يحتاج ٤ بطاقات على الأقل") {
                            StudyStore.shared.examPresented = true
                        }
                        card(symbol: focus.isActive ? "flame.fill" : "timer",
                             color: .teal, title: "محرك التركيز",
                             detail: focus.isActive
                                ? "جلسة جارية الآن"
                                : "\(focus.minutesToday) من \(focus.dailyGoalMinutes) دقيقة اليوم") {
                            FocusStore.shared.isPresented = true
                        }
                        card(symbol: "point.3.connected.trianglepath.dotted",
                             color: .purple, title: "خريطة المعرفة",
                             detail: map.nodes.isEmpty
                                ? "ابنِها من بطاقاتك بلمسة"
                                : "\(map.learnedCount) من \(map.nodes.count) مفهوماً أتقنته") {
                            KnowledgeMapStore.shared.isPresented = true
                        }
                        card(symbol: "building.2.fill", color: .teal,
                             title: "مختبر المهندس",
                             detail: "حاسبات إنشاءات وخرسانة وهيدروليك ومساحة بحلول مفصلة") {
                            CivilLabStore.shared.isPresented = true
                        }
                        card(symbol: "character.book.closed.fill", color: .brown,
                             title: "قاموس ورموز المهندس",
                             detail: "٤٨ رمزاً ومصطلحاً عربي/إنجليزي بوحداته وقوانينه") {
                            CivilGlossaryStore.shared.isPresented = true
                        }
                        card(symbol: "building.columns.fill", color: .indigo,
                             title: "الاستوديو الأكاديمي",
                             detail: "سمنر وماجستير ودكتوراه بمواصفات الجامعات العراقية بجانب مستندك") {
                            AcademicStudioStore.shared.isPresented = true
                        }
                        card(symbol: "bolt.fill", color: .cyan,
                             title: "الاستدعاء الفوري",
                             detail: "ابحث في صفحاتك وبطاقاتك وخريطتك معاً") {
                            InstantRecallStore.shared.isPresented = true
                        }
                    }
                    Text("Muse يقود كل هذا عنك أيضاً: اطلب خطتك أو امتحاناً أو تركيزاً بصوتك وسيفتح الأداة الصحيحة وحده.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 8)
                }
                .padding(16)
            }
            .navigationTitle("استوديو الدراسة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var hero: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.35), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(max(plan.dayScore, 2)) / 100)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(plan.dayScore)٪").font(.headline.bold())
                    .foregroundStyle(.white)
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.greeting).font(.title3.bold())
                    .foregroundStyle(.white)
                Text("إنجاز اليوم \(plan.dayScore)٪ • \(study.xp) نقطة • سلسلة \(study.streakDays) يوم")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.9))
                if let first = plan.steps.first {
                    Text("التالي: " + first.title)
                        .font(.footnote.bold()).foregroundStyle(.white)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(LinearGradient(colors: [.indigo, .purple, .orange],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private func card(symbol: String, color: Color, title: String,
                      detail: String, open: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { open() }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 46, height: 46)
                    .background(color.opacity(0.15), in: Circle())
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .padding(14)
            .background(Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let hubToolNames: [String] = ["open_study_hub"]

    static func hubTool(name: String) -> String? {
        guard hubToolNames.contains(name) else { return nil }
        StudyHubStore.shared.isPresented = true
        return "فُتح استوديو الدراسة أمام عمر: خطة اليوم والذاكرة الحية "
            + "ومدرب الامتحان والتركيز وخريطة المعرفة والاستدعاء الفوري "
            + "في شاشة واحدة بحالتها الحية."
    }
}
