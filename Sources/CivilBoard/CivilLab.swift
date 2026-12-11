import SwiftUI
import UIKit
import Combine

// MARK: - مختبر المهندس (Civil Lab)
// بتوجيه عمر ٢٠٢٦-١٢-١١: Muse أستاذ هندسة مدنية، وعمر في طريقه
// ليصبح أستاذاً. لا تطبيق ملاحظات في العالم فيه مختبر هندسة مدنية
// حي داخل صفحة الدرس: حاسبات إنشائية وخرسانة وهيدروليك ومساحة
// وتربة، كل نتيجة مع قانونها وخطواتها، وMuse يستدعي civil_calc
// فيحسب بدقة ثم يكتب الحل المفصل على الصفحة بالقلم الحي.

@MainActor
final class CivilLabStore: ObservableObject {
    static let shared = CivilLabStore()
    @Published var isPresented = false
    @Published var selectedKind: String = "beam_udl"
    private init() {}
}

// MARK: - محرك الحساب (دوال نقية، تُختبر خارجياً)

enum CivilCalc {

    struct Field {
        let key: String
        let label: String
        let unit: String
        let fallback: Double
    }

    struct Kind {
        let id: String
        let title: String
        let symbol: String
        let category: String
        let fields: [Field]
        let formula: String
    }

    static let kinds: [Kind] = [
        Kind(id: "beam_udl", title: "عارضة بسيطة — حمل موزع",
             symbol: "minus", category: "إنشاءات",
             fields: [Field(key: "w", label: "الحمل الموزع w", unit: "kN/m", fallback: 10),
                      Field(key: "L", label: "البحر L", unit: "m", fallback: 6)],
             formula: "R = wL/2 ، Vmax = wL/2 ، Mmax = wL²/8"),
        Kind(id: "beam_point", title: "عارضة بسيطة — حمل مركز",
             symbol: "arrow.down", category: "إنشاءات",
             fields: [Field(key: "P", label: "الحمل P", unit: "kN", fallback: 50),
                      Field(key: "L", label: "البحر L", unit: "m", fallback: 6),
                      Field(key: "a", label: "بعد الحمل عن اليسار a", unit: "m", fallback: 3)],
             formula: "RA = Pb/L ، RB = Pa/L ، M تحت الحمل = Pab/L"),
        Kind(id: "cantilever", title: "كابولي — حمل طرفي",
             symbol: "arrow.down.right", category: "إنشاءات",
             fields: [Field(key: "P", label: "الحمل P", unit: "kN", fallback: 20),
                      Field(key: "L", label: "الطول L", unit: "m", fallback: 3)],
             formula: "V = P ، M عند التثبيت = PL"),
        Kind(id: "deflection_udl", title: "هبوط عارضة بسيطة (UDL)",
             symbol: "waveform.path", category: "إنشاءات",
             fields: [Field(key: "w", label: "الحمل w", unit: "kN/m", fallback: 10),
                      Field(key: "L", label: "البحر L", unit: "m", fallback: 6),
                      Field(key: "E", label: "معامل المرونة E", unit: "GPa", fallback: 25),
                      Field(key: "I", label: "عزم القصور I", unit: "×10⁶ mm⁴", fallback: 500)],
             formula: "δmax = 5wL⁴/(384EI)"),
        Kind(id: "stress", title: "إجهاد وانفعال",
             symbol: "arrow.left.and.right", category: "إنشاءات",
             fields: [Field(key: "P", label: "القوة P", unit: "kN", fallback: 500),
                      Field(key: "A", label: "المساحة A", unit: "mm²", fallback: 10000),
                      Field(key: "E", label: "معامل المرونة E", unit: "GPa", fallback: 200)],
             formula: "σ = P/A ، ε = σ/E"),
        Kind(id: "rebar", title: "وزن حديد التسليح",
             symbol: "line.3.horizontal", category: "خرسانة",
             fields: [Field(key: "d", label: "القطر d", unit: "mm", fallback: 16),
                      Field(key: "length", label: "الطول الكلي", unit: "m", fallback: 12),
                      Field(key: "count", label: "عدد الأسياخ", unit: "سيخ", fallback: 10)],
             formula: "الوزن/م = d²/162.2 kg/m"),
        Kind(id: "concrete_mix", title: "كميات خلطة خرسانية",
             symbol: "cube.fill", category: "خرسانة",
             fields: [Field(key: "volume", label: "الحجم", unit: "m³", fallback: 1),
                      Field(key: "cement", label: "أسمنت (نسبة)", unit: "جزء", fallback: 1),
                      Field(key: "sand", label: "رمل (نسبة)", unit: "جزء", fallback: 1.5),
                      Field(key: "agg", label: "حصى (نسبة)", unit: "جزء", fallback: 3)],
             formula: "الحجم الجاف = 1.54 × الحجم الرطب؛ كيس الأسمنت 50kg"),
        Kind(id: "manning", title: "تصريف قناة (ماننغ)",
             symbol: "water.waves", category: "هيدروليك",
             fields: [Field(key: "n", label: "معامل الخشونة n", unit: "—", fallback: 0.013),
                      Field(key: "b", label: "عرض القاع b", unit: "m", fallback: 2),
                      Field(key: "y", label: "عمق الماء y", unit: "m", fallback: 1),
                      Field(key: "S", label: "الميل S", unit: "m/m", fallback: 0.001)],
             formula: "Q = (1/n)·A·R^(2/3)·√S (قناة مستطيلة)"),
        Kind(id: "earthwork", title: "حجم حفر/ردم (متوسط المساحتين)",
             symbol: "mountain.2.fill", category: "مساحة وتربة",
             fields: [Field(key: "A1", label: "المساحة الأولى A1", unit: "m²", fallback: 20),
                      Field(key: "A2", label: "المساحة الثانية A2", unit: "m²", fallback: 30),
                      Field(key: "L", label: "المسافة بينهما L", unit: "m", fallback: 20)],
             formula: "V = L(A1+A2)/2"),
        Kind(id: "slope", title: "ميل وفرق منسوب",
             symbol: "triangle.fill", category: "مساحة وتربة",
             fields: [Field(key: "rise", label: "الفرق الرأسي", unit: "m", fallback: 1.5),
                      Field(key: "run", label: "المسافة الأفقية", unit: "m", fallback: 30)],
             formula: "الميل ٪ = 100 × رأسي/أفقي ، الزاوية = atan(رأسي/أفقي)"),
        Kind(id: "units", title: "تحويل وحدات المهندس",
             symbol: "arrow.triangle.2.circlepath", category: "عام",
             fields: [Field(key: "value", label: "القيمة", unit: "—", fallback: 100)],
             formula: "kN↔kgf ، MPa↔kg/cm² ، m↔ft ، kN/m²↔t/m²"),
    ]

    static func kind(_ id: String) -> Kind? {
        kinds.first { $0.id == id }
    }

    static func fmt(_ v: Double) -> String {
        if v == v.rounded() && abs(v) < 100000 {
            return String(format: "%.0f", v)
        }
        if abs(v) >= 100 { return String(format: "%.1f", v) }
        if abs(v) >= 1 { return String(format: "%.2f", v) }
        return String(format: "%.4f", v)
    }

    /// يعيد أسطر الحل المفصل: المعطيات، القانون، التعويض، النتيجة.
    static func solve(_ id: String, _ p: [String: Double]) -> [String] {
        func v(_ key: String, _ fallback: Double) -> Double {
            p[key] ?? fallback
        }
        switch id {
        case "beam_udl":
            let w = v("w", 10), L = v("L", 6)
            let r = w * L / 2
            let m = w * L * L / 8
            return ["عارضة بسيطة الإسناد، حمل موزع منتظم",
                    "المعطيات: w = \(fmt(w)) kN/m ، L = \(fmt(L)) m",
                    "ردا الفعل: RA = RB = wL/2 = \(fmt(w))×\(fmt(L))/2 = \(fmt(r)) kN",
                    "أقصى قص عند المسند: Vmax = \(fmt(r)) kN",
                    "أقصى عزم عند المنتصف: Mmax = wL²/8 = \(fmt(w))×\(fmt(L))²/8 = \(fmt(m)) kN·m"]
        case "beam_point":
            let P = v("P", 50), L = v("L", 6)
            let a = min(max(v("a", L / 2), 0), L)
            let b = L - a
            let ra = L > 0 ? P * b / L : 0
            let rb = L > 0 ? P * a / L : 0
            let m = L > 0 ? P * a * b / L : 0
            return ["عارضة بسيطة، حمل مركز",
                    "المعطيات: P = \(fmt(P)) kN ، L = \(fmt(L)) m ، a = \(fmt(a)) m ، b = \(fmt(b)) m",
                    "RA = Pb/L = \(fmt(P))×\(fmt(b))/\(fmt(L)) = \(fmt(ra)) kN",
                    "RB = Pa/L = \(fmt(P))×\(fmt(a))/\(fmt(L)) = \(fmt(rb)) kN",
                    "تحقق: RA+RB = \(fmt(ra + rb)) = P ✓",
                    "العزم تحت الحمل: M = Pab/L = \(fmt(m)) kN·m"]
        case "cantilever":
            let P = v("P", 20), L = v("L", 3)
            return ["كابولي بحمل طرفي",
                    "المعطيات: P = \(fmt(P)) kN ، L = \(fmt(L)) m",
                    "القص ثابت على الطول: V = P = \(fmt(P)) kN",
                    "أقصى عزم عند التثبيت: M = PL = \(fmt(P))×\(fmt(L)) = \(fmt(P * L)) kN·m"]
        case "deflection_udl":
            let w = v("w", 10), L = v("L", 6)
            let E = v("E", 25), I = v("I", 500)
            // w: kN/m = N/mm، L بالمتر→mm، E GPa=N/mm²×1000، I ×10⁶ mm⁴
            let wNmm = w
            let Lmm = L * 1000
            let eNmm2 = E * 1000
            let iMm4 = I * 1000000
            let denom = 384 * eNmm2 * iMm4
            let delta = denom > 0 ? 5 * wNmm * pow(Lmm, 4) / denom : 0
            let limit = Lmm / 250
            let verdict = delta <= limit ? "مقبول ✓ (أقل من L/250)" : "غير مقبول ✗ (يتجاوز L/250)"
            return ["هبوط عارضة بسيطة تحت حمل موزع",
                    "المعطيات: w = \(fmt(w)) kN/m ، L = \(fmt(L)) m ، E = \(fmt(E)) GPa ، I = \(fmt(I))×10⁶ mm⁴",
                    "δmax = 5wL⁴/(384EI) = \(fmt(delta)) mm",
                    "الحد المسموح L/250 = \(fmt(limit)) mm ← \(verdict)"]
        case "stress":
            let P = v("P", 500), A = v("A", 10000), E = v("E", 200)
            let sigma = A > 0 ? P * 1000 / A : 0
            let eps = E > 0 ? sigma / (E * 1000) : 0
            return ["إجهاد وانفعال محوري",
                    "المعطيات: P = \(fmt(P)) kN ، A = \(fmt(A)) mm² ، E = \(fmt(E)) GPa",
                    "σ = P/A = \(fmt(P * 1000))/\(fmt(A)) = \(fmt(sigma)) MPa",
                    "ε = σ/E = \(fmt(eps)) (بلا وحدة)"]
        case "rebar":
            let d = v("d", 16), length = v("length", 12), count = v("count", 10)
            let perM = d * d / 162.2
            let total = perM * length * count
            return ["وزن حديد التسليح",
                    "المعطيات: قطر \(fmt(d)) mm ، طول السيخ \(fmt(length)) m ، العدد \(fmt(count))",
                    "الوزن للمتر = d²/162.2 = \(fmt(perM)) kg/m",
                    "الوزن الكلي = \(fmt(perM))×\(fmt(length))×\(fmt(count)) = \(fmt(total)) kg = \(fmt(total / 1000)) طن"]
        case "concrete_mix":
            let volume = v("volume", 1)
            let c = v("cement", 1), s = v("sand", 1.5), g = v("agg", 3)
            let sum = c + s + g
            let dry = 1.54 * volume
            let cementVol = sum > 0 ? dry * c / sum : 0
            let bags = cementVol * 1440 / 50
            let sandVol = sum > 0 ? dry * s / sum : 0
            let aggVol = sum > 0 ? dry * g / sum : 0
            return ["كميات خلطة \(fmt(c)) : \(fmt(s)) : \(fmt(g)) لحجم \(fmt(volume)) m³",
                    "الحجم الجاف = 1.54 × \(fmt(volume)) = \(fmt(dry)) m³",
                    "الأسمنت: \(fmt(cementVol)) m³ × 1440 = \(fmt(cementVol * 1440)) kg = \(fmt(bags)) كيس",
                    "الرمل: \(fmt(sandVol)) m³",
                    "الحصى: \(fmt(aggVol)) m³"]
        case "manning":
            let n = v("n", 0.013), b = v("b", 2), y = v("y", 1), S = v("S", 0.001)
            let area = b * y
            let perimeter = b + 2 * y
            let radius = perimeter > 0 ? area / perimeter : 0
            let q = n > 0 ? (1 / n) * area * pow(radius, 2.0 / 3.0) * sqrt(max(S, 0)) : 0
            let vel = area > 0 ? q / area : 0
            return ["تصريف قناة مستطيلة بمعادلة ماننغ",
                    "المعطيات: n = \(fmt(n)) ، b = \(fmt(b)) m ، y = \(fmt(y)) m ، S = \(fmt(S))",
                    "A = b·y = \(fmt(area)) m² ، المحيط المبلل P = \(fmt(perimeter)) m",
                    "نصف القطر الهيدروليكي R = A/P = \(fmt(radius)) m",
                    "Q = (1/n)·A·R^(2/3)·√S = \(fmt(q)) m³/s",
                    "السرعة المتوسطة V = Q/A = \(fmt(vel)) m/s"]
        case "earthwork":
            let A1 = v("A1", 20), A2 = v("A2", 30), L = v("L", 20)
            let vol = L * (A1 + A2) / 2
            return ["حجم الأعمال الترابية بمتوسط المساحتين",
                    "المعطيات: A1 = \(fmt(A1)) m² ، A2 = \(fmt(A2)) m² ، L = \(fmt(L)) m",
                    "V = L(A1+A2)/2 = \(fmt(L))×(\(fmt(A1))+\(fmt(A2)))/2 = \(fmt(vol)) m³"]
        case "slope":
            let rise = v("rise", 1.5), run = v("run", 30)
            let pct = run > 0 ? 100 * rise / run : 0
            let angle = run > 0 ? atan(rise / run) * 180 / Double.pi : 0
            let ratio = rise > 0 ? run / rise : 0
            return ["الميل وفرق المنسوب",
                    "المعطيات: رأسي \(fmt(rise)) m على أفقي \(fmt(run)) m",
                    "الميل = \(fmt(pct))٪  أي 1 : \(fmt(ratio))",
                    "الزاوية = \(fmt(angle))°"]
        case "units":
            let x = v("value", 100)
            return ["تحويلات لقيمة \(fmt(x))",
                    "\(fmt(x)) kN = \(fmt(x * 101.97)) kgf = \(fmt(x / 9.81)) طن قوة",
                    "\(fmt(x)) MPa = \(fmt(x * 10.2)) kg/cm²",
                    "\(fmt(x)) m = \(fmt(x * 3.281)) ft",
                    "\(fmt(x)) kN/m² = \(fmt(x / 9.81)) t/m²"]
        default:
            let names = kinds.map { $0.id }.joined(separator: ", ")
            return ["نوع حساب غير معروف: \(id). الأنواع المتاحة: \(names)"]
        }
    }
}

// MARK: - الواجهة

struct CivilLabView: View {
    @ObservedObject private var store = CivilLabStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var inputs: [String: String] = [:]

    private var current: CivilCalc.Kind {
        CivilCalc.kind(store.selectedKind) ?? CivilCalc.kinds[0]
    }

    private var params: [String: Double] {
        var result: [String: Double] = [:]
        for field in current.fields {
            let text = (inputs[current.id + "." + field.key] ?? "")
                .replacingOccurrences(of: ",", with: ".")
            result[field.key] = Double(text) ?? field.fallback
        }
        return result
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    picker
                    inputsCard
                    solutionCard
                    Text("اطلب من Muse: «احسب لي عارضة بحرها ٦ أمتار وحملها ١٠ واكتب الحل على الصفحة» فيحسب هنا ويكتب الخطوات بقلمه الحي.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("مختبر المهندس")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "building.2.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(Color.white.opacity(0.25), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("مختبر المهندس المدني").font(.title3.bold())
                    .foregroundStyle(.white)
                Text("إنشاءات • خرسانة • هيدروليك • مساحة وتربة — كل نتيجة بقانونها وخطواتها")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.92))
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(LinearGradient(colors: [.teal, .blue, .indigo],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private var picker: some View {
        let categories = ["إنشاءات", "خرسانة", "هيدروليك", "مساحة وتربة", "عام"]
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(categories, id: \.self) { category in
                Text(category).font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CivilCalc.kinds.filter { $0.category == category },
                                id: \.id) { kind in
                            chip(kind)
                        }
                    }
                }
            }
        }
    }

    private func chip(_ kind: CivilCalc.Kind) -> some View {
        let selected = kind.id == store.selectedKind
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                store.selectedKind = kind.id
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kind.symbol).font(.caption.bold())
                Text(kind.title).font(.subheadline.bold())
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.teal : Color(uiColor: .secondarySystemBackground),
                        in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var inputsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(current.formula)
                .font(.callout.bold()).foregroundStyle(.teal)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(current.fields, id: \.key) { field in
                HStack(spacing: 10) {
                    Text(field.label).font(.body)
                    Spacer()
                    TextField(CivilCalc.fmt(field.fallback),
                              text: binding(for: field))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .frame(width: 96)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: .tertiarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 10))
                    Text(field.unit).font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .leading)
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 18))
    }

    private func binding(for field: CivilCalc.Field) -> Binding<String> {
        let key = current.id + "." + field.key
        return Binding(
            get: { inputs[key] ?? CivilCalc.fmt(field.fallback) },
            set: { inputs[key] = $0 })
    }

    private var solutionCard: some View {
        let lines = CivilCalc.solve(current.id, params)
        return VStack(alignment: .leading, spacing: 8) {
            Label("الحل خطوة بخطوة", systemImage: "list.number")
                .font(.headline).foregroundStyle(.teal)
            ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                Text(pair.element)
                    .font(pair.offset == 0 ? .headline : .body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(Color.teal.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let civilToolNames: [String] = ["open_civil_lab", "civil_calc"]

    static func civilTool(name: String, args: [String: Any]) -> String? {
        guard civilToolNames.contains(name) else { return nil }
        if name == "open_civil_lab" {
            if let kind = stringArg(args, "kind"),
               CivilCalc.kind(kind) != nil {
                CivilLabStore.shared.selectedKind = kind
            }
            CivilLabStore.shared.isPresented = true
            let names = CivilCalc.kinds
                .map { "\($0.id) (\($0.title))" }
                .joined(separator: "، ")
            return "فُتح مختبر المهندس أمام عمر على «\(CivilLabStore.shared.selectedKind)». "
                + "الحاسبات المتاحة: \(names)."
        }
        // civil_calc
        guard let kind = stringArg(args, "kind") else {
            let names = CivilCalc.kinds.map { $0.id }.joined(separator: ", ")
            return "الوسيط kind مطلوب. الأنواع: \(names)"
        }
        var params: [String: Double] = [:]
        if let raw = args["params"] as? [String: Any] {
            for (key, value) in raw {
                if let number = value as? NSNumber {
                    params[key] = number.doubleValue
                } else if let text = value as? String {
                    params[key] = Double(text)
                }
            }
        }
        // قبول المعطيات مسطحة أيضاً: civil_calc(kind, w:10, L:6)
        for (key, value) in args where key != "kind" && key != "params" {
            if let number = value as? NSNumber, params[key] == nil {
                params[key] = number.doubleValue
            }
        }
        let lines = CivilCalc.solve(kind, params)
        if boolArg(args, "open") == true {
            CivilLabStore.shared.selectedKind = kind
            CivilLabStore.shared.isPresented = true
        }
        return lines.joined(separator: "\n")
            + "\n(اكتب هذا الحل على صفحة عمر بالقلم الحي إن طلب، واشرح كل خطوة بصوتك متزامناً مع المؤشر.)"
    }
}
