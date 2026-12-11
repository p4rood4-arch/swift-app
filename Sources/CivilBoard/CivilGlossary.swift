import SwiftUI
import UIKit
import Combine

// MARK: - قاموس ورموز المهندس (Civil Glossary)
// الأستاذ لا يتردد في مصطلح: كل رمز ومصطلح مدني أساسي في مكان
// واحد — عربي وإنجليزي ورمز ووحدة وقانون — قابل للبحث الفوري،
// ويتحول بلمسة إلى بطاقات ذاكرة حية حتى يرسخ. Muse يستعمله
// بـ glossary_lookup قبل شرح أي رمز حتى لا يخمّن.

struct GlossaryTerm: Identifiable {
    var id: String { symbol + "|" + arabic }
    let symbol: String
    let arabic: String
    let english: String
    let detail: String
    let category: String
}

enum CivilGlossary {
    static let categories: [String] = [
        "إنشاءات", "خرسانة وحديد", "تربة وأساسات",
        "هيدروليك", "مساحة وطرق", "إدارة وكميات",
    ]

    private static func t(_ symbol: String, _ arabic: String,
                          _ english: String, _ detail: String,
                          _ category: String) -> GlossaryTerm {
        GlossaryTerm(symbol: symbol, arabic: arabic, english: english,
                     detail: detail, category: category)
    }

    static let terms: [GlossaryTerm] = [
        // إنشاءات
        t("M", "عزم الانحناء", "Bending Moment",
          "حاصل القوة في ذراعها؛ وحدته kN·m، وأقصاه حيث القص صفر", "إنشاءات"),
        t("V", "قوة القص", "Shear Force",
          "محصلة القوى الرأسية على جانب المقطع؛ وحدتها kN وdV/dx = −w", "إنشاءات"),
        t("σ", "الإجهاد", "Stress",
          "القوة على المساحة σ = P/A؛ وحدته MPa أو N/mm²", "إنشاءات"),
        t("ε", "الانفعال", "Strain",
          "التغير في الطول على الطول الأصلي ε = ΔL/L؛ بلا وحدة", "إنشاءات"),
        t("E", "معامل المرونة", "Modulus of Elasticity",
          "صلابة المادة σ = Eε؛ للفولاذ نحو 200 GPa وللخرسانة نحو 30 GPa", "إنشاءات"),
        t("I", "عزم القصور الذاتي", "Moment of Inertia",
          "مقاومة المقطع للانحناء؛ للمستطيل I = bh³/12 ووحدته mm⁴", "إنشاءات"),
        t("δ", "الترخيم", "Deflection",
          "إزاحة العارضة تحت الحمل؛ حدها غالباً L/250 أو L/360", "إنشاءات"),
        t("R", "رد الفعل", "Reaction",
          "قوة المسند على المنشأ؛ يُحسب من التوازن ΣF = 0 وΣM = 0", "إنشاءات"),
        // خرسانة وحديد
        t("f'c", "مقاومة ضغط الخرسانة", "Concrete Compressive Strength",
          "مقاومة الأسطوانة بعد 28 يوماً؛ C30 تعني 30 MPa", "خرسانة وحديد"),
        t("fy", "إجهاد خضوع الحديد", "Steel Yield Strength",
          "بداية الخضوع؛ للحديد الشائع 420 MPa", "خرسانة وحديد"),
        t("w/c", "نسبة الماء إلى الأسمنت", "Water-Cement Ratio",
          "كلما قلّت زادت المقاومة؛ غالباً بين 0.4 و0.6", "خرسانة وحديد"),
        t("As", "مساحة حديد التسليح", "Steel Area",
          "مساحة مقطع القضبان في المقطع؛ وحدتها mm²", "خرسانة وحديد"),
        t("ρ", "نسبة التسليح", "Reinforcement Ratio",
          "ρ = As/(b·d)؛ لها حد أدنى وحد أقصى في الكود", "خرسانة وحديد"),
        t("d", "العمق الفعّال", "Effective Depth",
          "من وجه الضغط إلى مركز حديد الشد؛ أساس حسابات الانحناء", "خرسانة وحديد"),
        t("Ø", "قطر القضيب", "Bar Diameter",
          "Ø16 تعني قضيباً قطره 16 مم؛ وزنه d²/162.2 كغ/م", "خرسانة وحديد"),
        t("الغطاء", "الغطاء الخرساني", "Concrete Cover",
          "حماية الحديد من الصدأ والحريق؛ غالباً 25 مم للعارضات", "خرسانة وحديد"),
        // تربة وأساسات
        t("qa", "قدرة تحمل التربة المسموحة", "Allowable Bearing Capacity",
          "أقصى إجهاد آمن على التربة؛ وحدته kPa أو t/m²", "تربة وأساسات"),
        t("φ", "زاوية الاحتكاك الداخلي", "Angle of Internal Friction",
          "مقاومة التربة للقص؛ للرمل غالباً 30°–38°", "تربة وأساسات"),
        t("c", "التماسك", "Cohesion",
          "مقاومة قص التربة الطينية عند إجهاد صفر؛ وحدته kPa", "تربة وأساسات"),
        t("γ", "الوزن الحجمي للتربة", "Unit Weight",
          "وزن وحدة الحجم؛ غالباً 16–20 kN/m³", "تربة وأساسات"),
        t("SPT", "اختبار الاختراق القياسي", "Standard Penetration Test",
          "عدد ضربات N لاختراق 30 سم؛ مؤشر كثافة التربة وقوتها", "تربة وأساسات"),
        t("الهبوط", "هبوط الأساس", "Settlement",
          "نزول الأساس تحت الحمل؛ التفاضلي منه أخطر من الكلي", "تربة وأساسات"),
        t("الخوازيق", "الأساسات العميقة", "Piles",
          "تنقل الحمل لطبقة قوية عميقة بالارتكاز أو الاحتكاك", "تربة وأساسات"),
        t("منسوب المياه", "منسوب المياه الجوفية", "Water Table",
          "يؤثر في قدرة التحمل والحفر؛ يُخفض بالنزح عند الحاجة", "تربة وأساسات"),
        // هيدروليك
        t("Q", "التصرف", "Discharge",
          "حجم الماء المار في الثانية Q = A·V؛ وحدته m³/s", "هيدروليك"),
        t("n", "معامل مانينغ", "Manning Roughness",
          "خشونة القناة؛ للخرسانة نحو 0.013 وللترابية نحو 0.025", "هيدروليك"),
        t("Rh", "نصف القطر الهيدروليكي", "Hydraulic Radius",
          "Rh = A/P حيث P المحيط المبلل", "هيدروليك"),
        t("S", "ميل خط الطاقة", "Energy Slope",
          "فقد الطاقة لكل متر طول؛ بلا وحدة (م/م)", "هيدروليك"),
        t("Re", "عدد رينولدز", "Reynolds Number",
          "يحدد نوع الجريان: صفحي تحت 2000 ومضطرب فوق 4000", "هيدروليك"),
        t("hf", "فقد الاحتكاك", "Friction Head Loss",
          "طاقة مفقودة باحتكاك الأنبوب؛ تُحسب بدارسي–فايسباخ", "هيدروليك"),
        t("المطرقة المائية", "المطرقة المائية", "Water Hammer",
          "موجة ضغط خطرة عند إغلاق صمام فجأة في خط مضغوط", "هيدروليك"),
        t("الهدّار", "الهدّار", "Weir",
          "منشأ لقياس التصرف أو رفعه؛ تصرفه يتناسب مع H^1.5", "هيدروليك"),
        // مساحة وطرق
        t("BM", "نقطة مرجعية", "Bench Mark",
          "نقطة ثابتة معلومة المنسوب تُبنى عليها التسويات", "مساحة وطرق"),
        t("HI", "منسوب خط النظر", "Height of Instrument",
          "HI = منسوب النقطة + القراءة الخلفية BS", "مساحة وطرق"),
        t("BS/FS", "قراءة خلفية وأمامية", "Backsight / Foresight",
          "BS على نقطة معلومة وFS على نقطة مجهولة في التسوية", "مساحة وطرق"),
        t("الأزيموث", "السمت", "Azimuth",
          "زاوية الاتجاه من الشمال باتجاه عقارب الساعة 0°–360°", "مساحة وطرق"),
        t("CBR", "نسبة تحمل كاليفورنيا", "California Bearing Ratio",
          "قوة طبقات الطريق؛ تحدد سماكات الرصف", "مساحة وطرق"),
        t("التعليق", "التعلية الجانبية", "Superelevation",
          "ميل الطريق في المنحنى لمقاومة الطرد المركزي", "مساحة وطرق"),
        t("الميل الطولي", "الميل الطولي", "Grade",
          "صعود الطريق أو نزوله كنسبة مئوية أو 1:n", "مساحة وطرق"),
        t("الكنتور", "خط الكنتور", "Contour Line",
          "يربط النقاط متساوية المنسوب؛ تقاربه يعني انحداراً شديداً", "مساحة وطرق"),
        // إدارة وكميات
        t("BOQ", "جدول الكميات", "Bill of Quantities",
          "بنود العمل وكمياتها وأسعارها؛ أساس العطاء والدفعات", "إدارة وكميات"),
        t("المسار الحرج", "المسار الحرج", "Critical Path",
          "أطول سلسلة أنشطة؛ تأخير أي نشاط فيه يؤخر المشروع كله", "إدارة وكميات"),
        t("Float", "السماح الزمني", "Total Float",
          "مقدار تأخير النشاط دون تأخير نهاية المشروع", "إدارة وكميات"),
        t("المستخلص", "المستخلص", "Interim Payment Certificate",
          "دفعة دورية مقابل أعمال منجزة معتمدة", "إدارة وكميات"),
        t("الاحتفاظ", "نسبة الاحتفاظ", "Retention",
          "نسبة تُحجز من الدفعات ضماناً لحسن التنفيذ حتى التسليم", "إدارة وكميات"),
        t("أمر التغيير", "أمر التغيير", "Variation Order",
          "تعديل رسمي على العقد بالكمية أو المواصفة والسعر", "إدارة وكميات"),
        t("التكسية", "حصر الكميات", "Quantity Takeoff",
          "استخراج كميات الخرسانة والحديد والحفر من المخططات", "إدارة وكميات"),
        t("الجدولة", "البرنامج الزمني", "Scheduling",
          "ترتيب الأنشطة ومددها وعلاقاتها حتى التسليم", "إدارة وكميات"),
    ]

    static func search(_ query: String) -> [GlossaryTerm] {
        let q = MCPTools.normalizeForMatch(query)
        guard !q.isEmpty else { return terms }
        return terms.filter { term in
            let hay = MCPTools.normalizeForMatch(
                term.symbol + " " + term.arabic + " " + term.english
                + " " + term.detail + " " + term.category)
            return hay.contains(q)
        }
    }

    static func describe(_ term: GlossaryTerm) -> String {
        "\(term.symbol) — \(term.arabic) (\(term.english)) [\(term.category)]: \(term.detail)"
    }
}

@MainActor
final class CivilGlossaryStore: ObservableObject {
    static let shared = CivilGlossaryStore()
    @Published var isPresented = false
    @Published var query: String = ""
    @Published var category: String = "الكل"
    @Published var favorites: Set<String> = []
    private let key = "CivilBoard.Glossary.Favorites"

    private init() {
        if let saved = UserDefaults.standard.array(forKey: key) as? [String] {
            favorites = Set(saved)
        }
    }

    var visible: [GlossaryTerm] {
        var list = CivilGlossary.search(query)
        if category == "المفضلة" {
            list = list.filter { favorites.contains($0.id) }
        } else if category != "الكل" {
            list = list.filter { $0.category == category }
        }
        return list.sorted {
            let a = favorites.contains($0.id)
            let b = favorites.contains($1.id)
            if a != b { return a }
            return $0.arabic < $1.arabic
        }
    }

    func toggleFavorite(_ term: GlossaryTerm) {
        if favorites.contains(term.id) { favorites.remove(term.id) }
        else { favorites.insert(term.id) }
        UserDefaults.standard.set(Array(favorites), forKey: key)
    }

    /// يحول مصطلحات فئة (أو الكل) إلى بطاقات ذاكرة حية؛ يعيد عدد الجديد.
    func makeCards(category wanted: String?) -> Int {
        let study = StudyStore.shared
        let before = study.cards.count
        for term in CivilGlossary.terms {
            if let wanted, !wanted.isEmpty, term.category != wanted { continue }
            _ = study.add(front: "ما \(term.arabic) (\(term.symbol))؟",
                          back: "\(term.english): \(term.detail)",
                          topic: "قاموس المهندس — \(term.category)",
                          source: "قاموس ورموز المهندس")
        }
        return study.cards.count - before
    }
}

struct CivilGlossaryView: View {
    @ObservedObject private var store = CivilGlossaryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var message: String = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                searchField
                categoryChips
                if !message.isEmpty {
                    Text(message).font(.footnote.bold())
                        .foregroundStyle(.green)
                        .multilineTextAlignment(.center)
                }
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.visible) { term in
                            termCard(term)
                        }
                        if store.visible.isEmpty {
                            Text("لا مصطلح يطابق بحثك؛ جرّب رمزاً مثل σ أو كلمة مثل عزم.")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .padding(.top, 30)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
            .padding(.top, 10)
            .navigationTitle("قاموس ورموز المهندس")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("بطاقات") {
                        let wanted = (store.category == "الكل"
                                      || store.category == "المفضلة")
                            ? nil : store.category
                        let made = store.makeCards(category: wanted)
                        message = made > 0
                            ? "أُضيفت \(made) بطاقة جديدة إلى الذاكرة الحية."
                            : "كل هذه المصطلحات موجودة أصلاً في بطاقاتك."
                        UINotificationFeedbackGenerator()
                            .notificationOccurred(.success)
                    }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("ابحث برمز أو مصطلح عربي أو إنجليزي…",
                      text: $store.query)
                .autocorrectionDisabled()
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["الكل", "المفضلة"] + CivilGlossary.categories,
                        id: \.self) { name in
                    Button(name) {
                        store.category = name
                        UIImpactFeedbackGenerator(style: .light)
                            .impactOccurred()
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(store.category == name
                                ? Color.indigo
                                : Color(.secondarySystemBackground),
                                in: Capsule())
                    .foregroundStyle(store.category == name
                                     ? Color.white : Color.primary)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func termCard(_ term: GlossaryTerm) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(term.symbol)
                .font(.title3.bold())
                .foregroundStyle(.indigo)
                .frame(minWidth: 52)
                .padding(.vertical, 8)
                .background(Color.indigo.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(term.arabic).font(.headline)
                Text(term.english).font(.caption)
                    .foregroundStyle(.secondary)
                Text(term.detail).font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.85))
                Text(term.category).font(.caption2.bold())
                    .foregroundStyle(.indigo)
            }
            Spacer(minLength: 0)
            Button {
                store.toggleFavorite(term)
            } label: {
                Image(systemName: store.favorites.contains(term.id)
                      ? "star.fill" : "star")
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let glossaryToolNames: [String] = [
        "open_glossary", "glossary_lookup", "glossary_cards",
    ]

    static func glossaryTool(name: String, args: [String: Any]) -> String? {
        guard glossaryToolNames.contains(name) else { return nil }
        let store = CivilGlossaryStore.shared
        if name == "open_glossary" {
            if let query = stringArg(args, "query") { store.query = query }
            if let category = stringArg(args, "category") {
                store.category = category
            }
            store.isPresented = true
            return "فُتح قاموس ورموز المهندس أمام عمر: \(CivilGlossary.terms.count) مصطلحاً ورمزاً في \(CivilGlossary.categories.count) فئات، بحث فوري ومفضلة وتحويل لبطاقات."
        }
        if name == "glossary_cards" {
            let made = store.makeCards(category: stringArg(args, "category"))
            return made > 0
                ? "حُوّلت مصطلحات القاموس إلى \(made) بطاقة جديدة في الذاكرة الحية ليراجعها عمر بجدولة SM-2."
                : "كل مصطلحات القاموس المطلوبة موجودة أصلاً في بطاقات عمر؛ لا تكرار."
        }
        // glossary_lookup
        let query = stringArg(args, "query") ?? ""
        let hits = CivilGlossary.search(query)
        if hits.isEmpty {
            return "لا مصطلح في القاموس يطابق «\(query)». اشرحه أنت من علمك ثم اصنع له بطاقة بـ add_flashcards."
        }
        var lines = ["قاموس المهندس — \(hits.count) نتيجة لـ«\(query)»:"]
        for term in hits.prefix(8) {
            lines.append("• " + CivilGlossary.describe(term))
        }
        lines.append("اشرح الرمز لعمر بهذا التعريف الدقيق، واكتبه على صفحته بالقلم الحي بجانب السطر الذي ورد فيه.")
        return lines.joined(separator: "\n")
    }
}
