import SwiftUI
import UIKit
import Combine

// MARK: - منهج المهندس (Civil Curriculum)
// عمر يريد أن يصبح أستاذاً في الهندسة المدنية، لا أن ينجح فقط.
// هذا هو المنهج الكامل مزروعاً في خريطة المعرفة: ثمانية فروع،
// وكل فرع ستة مواضيع تأسيسية، وثلاث بطاقات ذاكرة حية لكل فرع.
// الزرع آمن التكرار (الدمج يمنع التضاعف)، والتقدم يُحسب من
// العقد المُتقنة فعلاً، وClaude يعرف دائماً ما التالي.

struct CurriculumBranch: Identifiable {
    var id: String { title }
    let title: String
    let symbol: String
    let colorName: String
    let topics: [(String, String)]
    let cards: [(String, String)]

    var color: Color {
        switch colorName {
        case "red": return .red
        case "orange": return .orange
        case "gray": return .gray
        case "brown": return .brown
        case "green": return .green
        case "blue": return .blue
        case "purple": return .purple
        default: return .teal
        }
    }
}

enum CivilCurriculum {
    static let rootTitle = "الهندسة المدنية"

    static let branches: [CurriculumBranch] = [
        CurriculumBranch(
            title: "ميكانيكا الإنشاءات", symbol: "building.columns.fill",
            colorName: "red",
            topics: [
                ("ردود الأفعال والتوازن", "ΣFx=0 وΣFy=0 وΣM=0 لأي منشأ محدد استاتيكياً"),
                ("مخططات القص والعزم", "رسم V وM لأي حمل، وعلاقة dV/dx=-w وdM/dx=V"),
                ("الإجهاد والانفعال", "σ=P/A وε=ΔL/L وقانون هوك σ=Eε"),
                ("عزم القصور الذاتي", "I للمستطيل bh³/12 وللدائرة πd⁴/64 ونظرية المحاور المتوازية"),
                ("إجهاد الانحناء", "σ=My/I ومقاومة المقطع S=I/c"),
                ("الانحراف والترخيم", "ترخيم العارضة 5wL⁴/384EI وحدود L/250 وL/360"),
            ],
            cards: [
                ("عارضة بسيطة حمل موزع w وبحر L: أقصى عزم؟", "M = wL²/8 في المنتصف، ورد الفعل R = wL/2 عند كل مسند"),
                ("علاقة القص بالعزم والحمل؟", "dV/dx = −w و dM/dx = V؛ العزم الأقصى حيث القص صفر"),
                ("إجهاد الانحناء الأقصى في مقطع؟", "σ = M·c/I حيث c بعد أبعد ليف عن المحور المحايد"),
            ]),
        CurriculumBranch(
            title: "الخرسانة المسلحة", symbol: "square.stack.3d.up.fill",
            colorName: "orange",
            topics: [
                ("مكونات الخلطة ونسبة الماء", "نسبة w/c تحكم المقاومة؛ كلما قلّت زادت القوة"),
                ("مقاومة الضغط f'c", "فحص المكعب/الأسطوانة بعد ٢٨ يوماً ودرجات C25 وC30"),
                ("تسليح العارضة للانحناء", "حديد الشد أسفلاً حيث العزم موجب، وغطاء خرساني ٢٥مم"),
                ("القص والكانات", "كانات تقاوم القص القطري وتمنع الانهيار القصفي المفاجئ"),
                ("الأعمدة والانبعاج", "حمل محوري مع عزم، ونسبة النحافة KL/r تحكم الانبعاج"),
                ("البلاطات والأسقف", "بلاطة باتجاه واحد أو اتجاهين حسب نسبة البحرين"),
            ],
            cards: [
                ("وزن متر حديد التسليح قطر d مم؟", "d²/162.2 كغ/م؛ مثال ١٦مم = ١٫٥٨ كغ/م"),
                ("لماذا كانات في العارضة؟", "لمقاومة إجهادات القص القطرية ومنع الانهيار القصفي المفاجئ"),
                ("خلطة 1:1.5:3 كم كيس إسمنت للمتر المكعب؟", "نحو ٨ أكياس (٤٠٠ كغ) مع ٠٫٤٤ م³ رمل و٠٫٨٨ م³ حصى"),
            ]),
        CurriculumBranch(
            title: "المنشآت الفولاذية", symbol: "wrench.and.screwdriver.fill",
            colorName: "gray",
            topics: [
                ("خواص الفولاذ الإنشائي", "Fy=250 أو 345 MPa ومعامل المرونة E=200 GPa"),
                ("عناصر الشد", "المساحة الصافية بعد خصم ثقوب البراغي تحكم المقاومة"),
                ("عناصر الضغط والانبعاج", "حمل أويلر Pcr=π²EI/(KL)² ونحافة العمود"),
                ("الوصلات بالبراغي واللحام", "قص البرغي وحلق اللحام وحجم اللحام الزاوي"),
                ("الجمالونات", "عناصر صفرية القوة وطريقة العقد وطريقة القطع"),
                ("الكمرات المركبة", "قص أفقي ومسامير قص تربط البلاطة بالكمرة"),
            ],
            cards: [
                ("حمل انبعاج أويلر لعمود؟", "Pcr = π²EI/(KL)²؛ كلما زاد الطول الفعّال KL انهار الحمل"),
                ("معامل مرونة الفولاذ؟", "E = 200 GPa ثابت تقريباً لكل درجات الفولاذ"),
                ("أين ينهار عنصر الشد المبرغي؟", "عند أصغر مساحة صافية: المساحة الكلية ناقص ثقوب البراغي"),
            ]),
        CurriculumBranch(
            title: "ميكانيكا التربة والأسس", symbol: "layers.fill",
            colorName: "brown",
            topics: [
                ("تصنيف التربة", "حبيبي/طيني، حدود أتربرغ: السيولة واللدونة والانكماش"),
                ("الدمك ونسبة الفراغات", "بروكتور: أقصى كثافة جافة عند المحتوى الرطوبي الأمثل"),
                ("الإجهاد الفعّال", "σ' = σ − u؛ الماء يحمل جزءاً من الحمل فيضعف التربة"),
                ("قدرة تحمل الأساس", "معادلة ترزاكي وعمق التأسيس وعرض القاعدة"),
                ("الهبوط", "هبوط فوري وتوحيدي (consolidation) مع الزمن في الطين"),
                ("ضغط التربة الجانبي", "نشط Ka وساكن K0 وخامل Kp للجدران الساندة"),
            ],
            cards: [
                ("الإجهاد الفعّال في التربة؟", "σ' = σ − u؛ الإجهاد الكلي ناقص ضغط ماء المسام"),
                ("هدف اختبار بروكتور؟", "إيجاد أقصى كثافة جافة والمحتوى الرطوبي الأمثل للدمك"),
                ("متى يكون ضغط التربة نشطاً Ka؟", "عندما يبتعد الجدار عن التربة فتنزلق التربة خلفه"),
            ]),
        CurriculumBranch(
            title: "المساحة", symbol: "scope",
            colorName: "green",
            topics: [
                ("التسوية والميزانية", "منسوب = منسوب مرجعي + قراءة خلفية − قراءة أمامية"),
                ("الزوايا والاتجاهات", "السمت من الشمال مع عقارب الساعة، والانحراف المغناطيسي"),
                ("المضلعات والإغلاق", "خطأ إغلاق الزوايا والمسافات وتوزيعه على المحطات"),
                ("حساب المساحات", "إحداثيات رؤوس المضلع بطريقة shoelace"),
                ("الحجوم والحفر والردم", "طريقة المساحات الطرفية المتوسطة V=L(A1+A2)/2"),
                ("المنحنيات الأفقية والرأسية", "نصف قطر المنحنى وطول المماس ومنحنى القطع المكافئ"),
            ],
            cards: [
                ("منسوب نقطة من قراءات الميزان؟", "المنسوب = منسوب الجهاز − القراءة الأمامية، والجهاز = منسوب معلوم + قراءة خلفية"),
                ("حجم حفر بطريقة المساحتين الطرفيتين؟", "V = L × (A1 + A2) / 2"),
                ("السمت (Azimuth) يُقاس من؟", "من الشمال باتجاه عقارب الساعة من ٠ إلى ٣٦٠ درجة"),
            ]),
        CurriculumBranch(
            title: "الهيدروليك والموائع", symbol: "drop.fill",
            colorName: "blue",
            topics: [
                ("ضغط الموائع الساكنة", "P=ρgh ويزداد خطياً مع العمق"),
                ("الاستمرارية وبرنولي", "A1V1=A2V2 وطاقة الضغط والسرعة والارتفاع ثابتة"),
                ("معادلة ماننغ", "V=(1/n)R^(2/3)S^(1/2) للقنوات المفتوحة"),
                ("فقدان الاحتكاك بالأنابيب", "دارسي-فايسباخ وطول الأنبوب وقطره وخشونته"),
                ("المضخات والرفع", "القدرة P=ρgQH/η والرفع الكلي شاملاً الفواقد"),
                ("الهيدرولوجيا والمطر", "طريقة عقلانية Q=CiA لتصميم تصريف الأمطار"),
            ],
            cards: [
                ("معادلة ماننغ لسرعة قناة؟", "V = (1/n) × R^(2/3) × S^(1/2)، وQ = V × A"),
                ("معادلة الاستمرارية؟", "A1V1 = A2V2؛ التصريف ثابت عبر أي مقطع"),
                ("تصريف مطر بالطريقة العقلانية؟", "Q = C × i × A؛ معامل جريان × شدة مطر × مساحة"),
            ]),
        CurriculumBranch(
            title: "هندسة الطرق والنقل", symbol: "road.lanes",
            colorName: "purple",
            topics: [
                ("التصميم الهندسي للطريق", "سرعة تصميمية وعرض حارة ومسافة رؤية التوقف"),
                ("طبقات الرصف", "سطحية وأساس وقاعدة تحتية فوق تربة التأسيس"),
                ("اختبار CBR", "قدرة تحمل تربة التأسيس تحدد سمك الرصف"),
                ("المنحنيات والميول العرضية", "رفع الحافة الخارجية (superelevation) ضد الطرد المركزي"),
                ("حجم المرور ومستوى الخدمة", "AADT وسعة الطريق ومستويات خدمة A إلى F"),
                ("تصريف الطرق", "ميول طولية وعرضية وقنوات جانبية تمنع تجمع الماء"),
            ],
            cards: [
                ("ما اختبار CBR؟", "نسبة قدرة تحمل تربة التأسيس؛ كلما زادت قلّ سمك الرصف المطلوب"),
                ("لماذا superelevation في المنحنى؟", "رفع الحافة الخارجية لمقاومة قوة الطرد المركزي ومنع الانزلاق"),
                ("مسافة رؤية التوقف تعتمد على؟", "سرعة التصميم وزمن رد الفعل ومعامل الاحتكاك والميل"),
            ]),
        CurriculumBranch(
            title: "إدارة المشاريع والكميات", symbol: "chart.bar.doc.horizontal.fill",
            colorName: "teal",
            topics: [
                ("حصر الكميات", "حجم خرسانة ووزن حديد ومساحة قوالب من المخطط"),
                ("المسار الحرج CPM", "أطول سلسلة أنشطة تحدد مدة المشروع والسماحية"),
                ("الجدول الزمني والموارد", "مخطط غانت وتسوية الموارد وتسريع الأنشطة"),
                ("التكلفة والتسعير", "مواد وعمالة ومعدات ونفقات عامة وربح"),
                ("ضبط الجودة والفحوص", "فحص مكعبات وشد حديد ودمك تربة قبل الاعتماد"),
                ("السلامة في الموقع", "خوذة وحزام وسقالات آمنة وخطة طوارئ"),
            ],
            cards: [
                ("ما المسار الحرج؟", "أطول سلسلة أنشطة مترابطة؛ تأخير أي نشاط فيه يؤخر المشروع كله"),
                ("سماحية نشاط (Float)؟", "الوقت الذي يمكن تأخير النشاط به دون تأخير نهاية المشروع"),
                ("حصر حديد بلاطة بسرعة؟", "وزن المتر d²/162.2 مضروباً في الطول الكلي وعدد القضبان"),
            ]),
    ]

    static var topicCount: Int {
        branches.reduce(0) { $0 + $1.topics.count }
    }

    static var cardCount: Int {
        branches.reduce(0) { $0 + $1.cards.count }
    }
}

@MainActor
final class CivilCurriculumStore: ObservableObject {
    static let shared = CivilCurriculumStore()
    @Published var isPresented = false
    private init() {}

    var isSeeded: Bool {
        KnowledgeMapStore.shared.node(titled: CivilCurriculum.rootTitle) != nil
    }

    /// تقدم فرع: مواضيع مُتقنة من مجموع مواضيعه في الخريطة.
    func progress(of branch: CurriculumBranch) -> (learned: Int, total: Int) {
        let map = KnowledgeMapStore.shared
        guard let node = map.node(titled: branch.title) else {
            return (0, branch.topics.count)
        }
        let children = map.children(of: node.id)
        let learned = children.filter { $0.learned }.count
        return (learned, max(children.count, branch.topics.count))
    }

    var overallPercent: Int {
        var learned = 0
        var total = 0
        for branch in CivilCurriculum.branches {
            let p = progress(of: branch)
            learned += p.learned
            total += p.total
        }
        guard total > 0 else { return 0 }
        return Int((Double(learned) / Double(total) * 100).rounded())
    }

    /// أضعف فرع والمواضيع التالية غير المُتقنة فيه — نقطة بدء الدرس.
    func nextTopics(limit: Int) -> [(branch: String, topic: String)] {
        let map = KnowledgeMapStore.shared
        var result: [(String, String)] = []
        let sorted = CivilCurriculum.branches.sorted {
            progress(of: $0).learned < progress(of: $1).learned
        }
        for branch in sorted {
            guard let node = map.node(titled: branch.title) else { continue }
            for child in map.children(of: node.id) where !child.learned {
                result.append((branch.title, child.title))
                if result.count >= limit { return result }
            }
        }
        return result
    }

    /// زرع المنهج كاملاً في خريطة المعرفة وبطاقات الذاكرة الحية.
    /// آمن التكرار: الإضافة تدمج المكرر ولا تضاعفه أبداً.
    @discardableResult
    func seed() -> (nodes: Int, cards: Int) {
        let map = KnowledgeMapStore.shared
        let study = StudyStore.shared
        let nodesBefore = map.nodes.count
        let cardsBefore = study.cards.count
        map.add(title: CivilCurriculum.rootTitle,
                detail: "طريق عمر من طالب إلى أستاذ: ثمانية فروع، وكل فرع يُتقن موضوعاً موضوعاً",
                parentTitle: "")
        for branch in CivilCurriculum.branches {
            map.add(title: branch.title,
                    detail: "\(branch.topics.count) مواضيع تأسيسية",
                    parentTitle: CivilCurriculum.rootTitle)
            for topic in branch.topics {
                map.add(title: topic.0, detail: topic.1,
                        parentTitle: branch.title)
            }
            for card in branch.cards {
                _ = study.add(front: card.0, back: card.1,
                              topic: branch.title, source: "منهج المهندس")
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return (map.nodes.count - nodesBefore, study.cards.count - cardsBefore)
    }
}

struct CivilCurriculumView: View {
    @ObservedObject private var store = CivilCurriculumStore.shared
    @ObservedObject private var map = KnowledgeMapStore.shared
    @ObservedObject private var study = StudyStore.shared
    @State private var expanded: String = ""
    @State private var seededMessage: String = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    hero
                    if !seededMessage.isEmpty {
                        Text(seededMessage)
                            .font(.footnote.bold()).foregroundStyle(.green)
                            .multilineTextAlignment(.center)
                    }
                    ForEach(CivilCurriculum.branches) { branch in
                        branchCard(branch)
                    }
                    Text("كل موضوع تُتقنه هنا ينعكس في خريطة المعرفة، وكل بطاقة تراجعها في الذاكرة الحية تقرّبك من الأستاذية.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 8)
                }
                .padding(16)
            }
            .navigationTitle("منهج المهندس")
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.35), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(store.overallPercent, 2)) / 100)
                        .stroke(Color.white,
                                style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(store.overallPercent)٪").font(.headline.bold())
                        .foregroundStyle(.white)
                }
                .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("طريقك إلى الأستاذية")
                        .font(.title3.bold()).foregroundStyle(.white)
                    Text("٨ فروع • \(CivilCurriculum.topicCount) موضوعاً • \(CivilCurriculum.cardCount) بطاقة تأسيسية")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.9))
                    if let next = store.nextTopics(limit: 1).first {
                        Text("التالي: \(next.topic) — \(next.branch)")
                            .font(.footnote.bold()).foregroundStyle(.white)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            Button {
                let result = store.seed()
                if result.nodes == 0 && result.cards == 0 {
                    seededMessage = "المنهج مزروع كاملاً من قبل — لا شيء مكرر، تقدمك محفوظ."
                } else {
                    seededMessage = "زُرع المنهج: \(result.nodes) عقدة في الخريطة و\(result.cards) بطاقة في الذاكرة الحية."
                }
            } label: {
                Label(store.isSeeded ? "تحديث زرع المنهج" : "ازرع المنهج في خريطتي وذاكرتي",
                      systemImage: "graduationcap.fill")
                    .font(.headline).foregroundStyle(.indigo)
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(LinearGradient(colors: [.indigo, .teal, .green],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private func branchCard(_ branch: CurriculumBranch) -> some View {
        let progress = store.progress(of: branch)
        let percent = progress.total > 0
            ? Int((Double(progress.learned) / Double(progress.total) * 100).rounded())
            : 0
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    expanded = expanded == branch.title ? "" : branch.title
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: branch.symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(branch.color)
                        .frame(width: 44, height: 44)
                        .background(branch.color.opacity(0.15), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(branch.title).font(.headline)
                            .foregroundStyle(.primary)
                        Text("أتقنت \(progress.learned) من \(progress.total) مواضيع • \(percent)٪")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded == branch.title
                          ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            ProgressView(value: Double(percent), total: 100)
                .tint(branch.color)
            if expanded == branch.title {
                ForEach(branch.topics, id: \.0) { topic in
                    topicRow(branch: branch, title: topic.0, detail: topic.1)
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 18))
    }

    private func topicRow(branch: CurriculumBranch, title: String,
                          detail: String) -> some View {
        let node = map.node(titled: title)
        let learned = node?.learned ?? false
        return Button {
            if let node {
                map.toggleLearned(id: node.id)
            } else {
                _ = store.seed()
                if let created = map.node(titled: title) {
                    map.toggleLearned(id: created.id)
                }
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: learned
                      ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(learned ? .green : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    Text(detail).font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let curriculumToolNames: [String] = [
        "open_curriculum", "seed_curriculum", "curriculum_status",
    ]

    static func curriculumTool(name: String, args: [String: Any]) -> String? {
        guard curriculumToolNames.contains(name) else { return nil }
        let store = CivilCurriculumStore.shared
        if name == "seed_curriculum" {
            let result = store.seed()
            if boolArg(args, "open") ?? true {
                store.isPresented = true
            }
            return "زُرع منهج المهندس: \(result.nodes) عقدة جديدة في خريطة المعرفة و\(result.cards) بطاقة جديدة في الذاكرة الحية (المكرر يُدمج ولا يتضاعف). المنهج: ٨ فروع، \(CivilCurriculum.topicCount) موضوعاً، \(CivilCurriculum.cardCount) بطاقة تأسيسية. تقدّم عمر الكلي \(store.overallPercent)٪."
        }
        if name == "open_curriculum" {
            store.isPresented = true
            return "فُتح منهج المهندس أمام عمر: طريق الأستاذية في ٨ فروع، تقدّمه الكلي \(store.overallPercent)٪."
        }
        // curriculum_status
        var lines: [String] = []
        lines.append("منهج المهندس — تقدّم عمر الكلي \(store.overallPercent)٪، مزروع: \(store.isSeeded ? "نعم" : "لا (ازرعه بـ seed_curriculum)")")
        for branch in CivilCurriculum.branches {
            let p = store.progress(of: branch)
            lines.append("• \(branch.title): أتقن \(p.learned) من \(p.total)")
        }
        let next = store.nextTopics(limit: 5)
        if !next.isEmpty {
            lines.append("المواضيع التالية المقترحة (الأضعف أولاً):")
            for item in next {
                lines.append("- \(item.topic) (\(item.branch))")
            }
            lines.append("علّم عمر الموضوع التالي على صفحته بالقلم الحي، ثم اصنع بطاقاته وعلّم العقدة مُتقنة بعد أن يجيب.")
        }
        return lines.joined(separator: "\n")
    }
}
