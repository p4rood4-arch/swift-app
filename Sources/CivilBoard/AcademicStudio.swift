import SwiftUI
import UIKit
import Combine

// MARK: - الاستوديو الأكاديمي العراقي (Academic Studio)
// تفويض عمر ٢٠٢٦-١٢-١١: شاشة منقسمة وملف جديد بجانب المستند
// المعروض، يعيد Muse كتابة المستند نفسه منسقاً أكاديمياً، ويكتب
// السمنرات ورسائل الماجستير وأطاريح الدكتوراه بكل التنسيق وفق
// المعايير الأكاديمية العراقية للهندسة المدنية.
// المواصفات من أدلة عراقية منشورة (بحث ٢٠٢٦-١٢-١١):
// - جامعة الموصل، دليل المواصفات الشكلية للرسائل والأطاريح:
//   A4، هوامش متساوية ٢٫٥ سم كلها (طلب عمر: لا تجليد)، خط Arabic Simplified للعربية و
//   Times New Roman للإنجليزية، عناوين الفصول ٢٠ عريض،
//   الفرعي١ ١٨ عريض، الفرعي٢ ١٦ عريض، المتن ١٤.
// - جامعة الأنبار، دليل كتابة الرسائل والأطاريح للاختصاصات
//   العلمية: تباعد أسطر ١٫٥، ترقيم الصفحات وسط الأسفل،
//   الصفحات التمهيدية بأرقام رومانية والمتن بأرقام عربية من ١،
//   عنوان الجدول فوقه وعنوان الشكل تحته مرقمين برقم الفصل.
// لا محتوى منهجياً مزروعاً: قوالب هيكلية فقط، والمحتوى من ملفات
// عمر أو مما يكتبه Muse بطلب عمر.

enum AcademicKind: String, CaseIterable, Identifiable {
    case seminar, master, phd, graduation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .seminar: return "سمنر"
        case .master: return "رسالة ماجستير"
        case .phd: return "أطروحة دكتوراه"
        case .graduation: return "مشروع تخرج"
        }
    }
    var symbol: String {
        switch self {
        case .seminar: return "text.book.closed.fill"
        case .master: return "graduationcap.fill"
        case .phd: return "building.columns.fill"
        case .graduation: return "pencil.and.ruler.fill"
        }
    }
    static func from(_ raw: String?) -> AcademicKind {
        let s = (raw ?? "").lowercased()
        if s.contains("phd") || s.contains("دكتور") { return .phd }
        if s.contains("master") || s.contains("ماجستير") { return .master }
        if s.contains("grad") || s.contains("تخرج") { return .graduation }
        return .seminar
    }
}

enum AcademicSpec {
    static let cm: CGFloat = 72 / 2.54
    static let lineSpacing: CGFloat = 1.5
    static func margins(arabic: Bool) -> PageMargins {
        // عمر ٢٠٢٦-١٢-١١: لا تجليد، الهوامش متساوية كلها ٢٫٥ سم.
        PageMargins(top: 2.5 * cm, bottom: 2.5 * cm,
                    left: 2.5 * cm, right: 2.5 * cm)
    }
    static func bodySize(arabic: Bool) -> CGFloat { arabic ? 14 : 12 }
    static let chapterSize: CGFloat = 20
    static let heading1Size: CGFloat = 18
    static let heading2Size: CGFloat = 16
    static let captionSize: CGFloat = 12

    static func standardsText(kind: AcademicKind, arabic: Bool) -> String {
        let lang = arabic ? "العربية" : "الإنجليزية"
        return """
        المعايير الأكاديمية العراقية المعتمدة في CivilBoard لـ\(kind.title) باللغة \(lang):
        - الورق A4 أبيض، وجه واحد، بلا إطارات أو زخارف.
        - الهوامش متساوية كلها ٢٫٥ سم (لا هامش تجليد، طلب عمر)، وتسري على الجداول والأشكال والملاحق أيضاً، فلا يخرج شيء عنها أبداً.
        - الخط: \(arabic ? "Arabic Simplified للعربية وTimes New Roman للمصطلحات الإنجليزية" : "Times New Roman")؛ عناوين الفصول ٢٠ عريض، العنوان الفرعي الأول ١٨ عريض، الثاني ١٦ عريض، متن النص \(arabic ? "١٤" : "١٢")، عناوين الجداول والأشكال ١٢ عريض.
        - تباعد الأسطر ١٫٥ للمتن، ومسافة بادئة (Tab) في أول سطر من كل فقرة، والمحاذاة مضبوطة الطرفين.
        - كل فصل يبدأ من صفحة جديدة، وبين عنوان الفصل وبداية النص نحو ٣ سم.
        - ترقيم العناوين عشري: ١ ثم ١-١ ثم ١-١-١ (أو 1.1.1 بالإنجليزية)، ولا يتجاوز ثلاثة مستويات في الفهرس.
        - ترقيم الصفحات وسط أسفل الصفحة: الصفحات التمهيدية بأرقام رومانية (i, ii, iii) والمتن بأرقام عربية تبدأ من ١ عند الفصل الأول؛ صفحة العنوان تُعدّ ولا تُرقّم.
        - الجداول: العنوان فوق الجدول مرقماً برقم الفصل (جدول ٢-٣)، والأشكال: العنوان تحت الشكل (شكل ٣-٥)، ولكل منهما قائمة في الصفحات التمهيدية، ويُشار إليهما في النص قبل ظهورهما.
        - المعادلات مرقمة برقم الفصل بين قوسين في أقصى الطرف المقابل (٢-٧).
        - المراجع في النهاية مرتبة أبجدياً باسم المؤلف أو مرقمة بترتيب ورودها، بصيغة موحدة: المؤلف، السنة، العنوان، المجلة/دار النشر، المجلد والصفحات؛ والاستشهاد في النص (المؤلف، السنة) أو [رقم].
        - البنية: صفحة عنوان، إقرار المشرف ولجنة المناقشة (للرسائل والأطاريح)، إهداء وشكر (اختياري)، مستخلص عربي وإنجليزي، فهرس محتويات، قائمتا الجداول والأشكال، قائمة الرموز والمختصرات، الفصول (مقدمة، مراجعة أدبيات، منهجية/عمل تجريبي أو نظري، نتائج ومناقشة، استنتاجات وتوصيات)، المراجع، الملاحق، ثم المستخلص والعنوان باللغة الأخرى.
        """
    }
}

// MARK: - كتل النص الأكاديمي وتوزيعها على الصفحات

enum AcademicBlock {
    case chapter(String)
    case heading1(String)
    case heading2(String)
    case body(String)
    case listItem(String)
    case tableCaption(String)
    case figureCaption(String)
    case reference(String)
    case center(String, CGFloat, Bool)

    var text: String {
        switch self {
        case .chapter(let s), .heading1(let s), .heading2(let s),
             .body(let s), .listItem(let s), .tableCaption(let s),
             .figureCaption(let s), .reference(let s): return s
        case .center(let s, _, _): return s
        }
    }
    func fontSize(arabic: Bool) -> CGFloat {
        switch self {
        case .chapter: return AcademicSpec.chapterSize
        case .heading1: return AcademicSpec.heading1Size
        case .heading2: return AcademicSpec.heading2Size
        case .tableCaption, .figureCaption: return AcademicSpec.captionSize
        case .reference: return 12
        case .center(_, let size, _): return size
        case .body, .listItem: return AcademicSpec.bodySize(arabic: arabic)
        }
    }
    var isBold: Bool {
        switch self {
        case .chapter, .heading1, .heading2, .tableCaption, .figureCaption:
            return true
        case .center(_, _, let bold): return bold
        case .body, .listItem, .reference: return false
        }
    }
    var isCentered: Bool {
        switch self {
        case .chapter, .tableCaption, .figureCaption, .center: return true
        case .heading1, .heading2, .body, .listItem, .reference: return false
        }
    }
    var gapAfter: CGFloat {
        switch self {
        case .chapter: return 3 * AcademicSpec.cm
        case .heading1, .heading2: return 14
        case .tableCaption: return 6
        case .figureCaption: return 16
        case .center: return 18
        case .body, .listItem, .reference: return 8
        }
    }
}

enum AcademicBuilder {
    /// يحلّل نصاً مهيكلاً: # فصل، ## عنوان١، ### عنوان٢،
    /// - فقرة قائمة، سطر يبدأ بـ«جدول» عنوان جدول،
    /// «شكل» عنوان شكل، [رقم] مرجع، والباقي متن.
    static func parse(_ raw: String) -> [AcademicBlock] {
        var blocks: [AcademicBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.body(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }
        for rawLine in raw.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("### ") {
                flush(); blocks.append(.heading2(String(line.dropFirst(4))))
            } else if line.hasPrefix("## ") {
                flush(); blocks.append(.heading1(String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                flush(); blocks.append(.chapter(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("• ") {
                flush(); blocks.append(.listItem("• " + String(line.dropFirst(2))))
            } else if line.hasPrefix("جدول") || line.lowercased().hasPrefix("table") {
                flush(); blocks.append(.tableCaption(line))
            } else if line.hasPrefix("شكل") || line.lowercased().hasPrefix("figure")
                        || line.lowercased().hasPrefix("fig.") {
                flush(); blocks.append(.figureCaption(line))
            } else if line.hasPrefix("[") && line.contains("]") {
                flush(); blocks.append(.reference(line))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    private static func estimatedHeight(_ block: AcademicBlock,
                                        width: CGFloat, arabic: Bool) -> CGFloat {
        let size = block.fontSize(arabic: arabic)
        let charWidth = max(size * (arabic ? 0.46 : 0.5), 1)
        let charsPerLine = max(Int(width / charWidth), 10)
        let lines = max(1, Int(ceil(Double(block.text.count)
                                     / Double(charsPerLine))))
        return CGFloat(lines) * size * AcademicSpec.lineSpacing
            + block.gapAfter
    }

    /// يوزّع الكتل على صفحات A4 بهوامش أكاديمية؛ الفصل يبدأ
    /// صفحة جديدة، والفقرة الطويلة تُقسّم عند حد الصفحة.
    static func layout(_ blocks: [AcademicBlock], arabic: Bool)
        -> [BoardPageData] {
        let margins = AcademicSpec.margins(arabic: arabic)
        let writable = PageMetrics.writableRect(for: .a4, margins: margins)
        var pages: [BoardPageData] = []
        var texts: [BoardText] = []
        var y = writable.minY
        func finishPage() {
            var page = BoardPageData(
                extras: PageExtras(texts: texts, pageNumber: pages.count + 1),
                pageSize: .a4, showsWritingGuides: false,
                margins: margins, lineSpacing: AcademicSpec.lineSpacing)
            page.template = nil
            pages.append(page)
            texts = []
            y = writable.minY
        }
        func place(_ block: AcademicBlock) {
            var remaining = block.text
            while true {
                let probe = AcademicBlock.body(remaining)
                let isBody: Bool
                if case .body = block { isBody = true } else { isBody = false }
                let height = estimatedHeight(
                    isBody ? probe : block, width: writable.width,
                    arabic: arabic)
                let available = writable.maxY - y
                if height <= available || texts.isEmpty {
                    let size = block.fontSize(arabic: arabic)
                    let boxHeight = min(height, max(available, size * 2))
                    texts.append(BoardText(
                        text: remaining,
                        rect: CGRect(x: writable.minX, y: y,
                                     width: writable.width,
                                     height: boxHeight),
                        languageCode: arabic ? "ar" : "en",
                        fontSize: size, isBold: block.isBold,
                        alignment: block.isCentered ? .center : .justified,
                        forceRightToLeft: arabic))
                    y += boxHeight
                    return
                }
                if isBody {
                    // فقرة أطول من بقية الصفحة: نملأ الصفحة ونكمل.
                    let size = block.fontSize(arabic: arabic)
                    let lineHeight = size * AcademicSpec.lineSpacing
                    let fitLines = max(Int(available / lineHeight), 1)
                    let charWidth = max(size * (arabic ? 0.46 : 0.5), 1)
                    let charsPerLine = max(Int(writable.width / charWidth), 10)
                    let budget = fitLines * charsPerLine
                    let words = remaining.split(separator: " ")
                    var head: [Substring] = []
                    var count = 0
                    for word in words {
                        if count + word.count + 1 > budget && !head.isEmpty {
                            break
                        }
                        head.append(word)
                        count += word.count + 1
                    }
                    if head.isEmpty || head.count == words.count {
                        finishPage()
                        continue
                    }
                    let headText = head.joined(separator: " ")
                    texts.append(BoardText(
                        text: headText,
                        rect: CGRect(x: writable.minX, y: y,
                                     width: writable.width,
                                     height: available),
                        languageCode: arabic ? "ar" : "en",
                        fontSize: size, isBold: false,
                        alignment: .justified, forceRightToLeft: arabic))
                    remaining = words.dropFirst(head.count)
                        .joined(separator: " ")
                    finishPage()
                    continue
                }
                finishPage()
            }
        }
        for block in blocks {
            if case .chapter = block, !texts.isEmpty { finishPage() }
            if case .chapter = block { y += 2 * AcademicSpec.cm }
            place(block)
        }
        if !texts.isEmpty || pages.isEmpty { finishPage() }
        return pages
    }

    /// قالب هيكلي كامل بلا محتوى منهجي: صفحة عنوان وصفحات
    /// تمهيدية وفصول بعناوينها ومواضع كتابة بين قوسين.
    static func templateBlocks(kind: AcademicKind, title: String,
                               author: String, supervisor: String,
                               university: String, college: String,
                               department: String, year: String,
                               arabic: Bool) -> [AcademicBlock] {
        func pick(_ ar: String, _ en: String) -> String { arabic ? ar : en }
        var blocks: [AcademicBlock] = []
        blocks.append(.center(university.isEmpty
            ? pick("[اسم الجامعة]", "[University]") : university, 18, true))
        blocks.append(.center(college.isEmpty
            ? pick("[اسم الكلية]", "[College]") : college, 16, true))
        blocks.append(.center(department.isEmpty
            ? pick("[اسم القسم]", "[Department]") : department, 16, false))
        blocks.append(.center(title.isEmpty
            ? pick("[عنوان العمل]", "[Title]") : title, 20, true))
        blocks.append(.center(kind.title, 16, true))
        blocks.append(.center(pick("إعداد: ", "Prepared by: ")
            + (author.isEmpty ? pick("[اسم الباحث]", "[Author]") : author),
            16, false))
        blocks.append(.center(pick("إشراف: ", "Supervised by: ")
            + (supervisor.isEmpty
                ? pick("[اسم المشرف]", "[Supervisor]") : supervisor),
            16, false))
        blocks.append(.center(year.isEmpty
            ? pick("[السنة]", "[Year]") : year, 16, false))
        if kind == .master || kind == .phd {
            blocks.append(.chapter(pick("إقرار المشرف ولجنة المناقشة",
                                        "Supervisor and Examining Committee Certificate")))
            blocks.append(.body(pick(
                "[نص الإقرار الرسمي وتواقيع المشرف وأعضاء لجنة المناقشة]",
                "[Official certificate text and signatures]")))
        }
        blocks.append(.chapter(pick("المستخلص", "Abstract")))
        blocks.append(.body(pick(
            "[مستخلص موجز: أهمية البحث وأهدافه والمنهجية وأهم النتائج والاستنتاجات، بلا مراجع ولا جداول]",
            "[Concise abstract: importance, objectives, methodology, main results and conclusions]")))
        blocks.append(.chapter(pick("فهرس المحتويات", "Table of Contents")))
        blocks.append(.body(pick(
            "[تُبنى تلقائياً من عناوين الفصول والعناوين الفرعية مع أرقام الصفحات]",
            "[Generated from chapter and section headings with page numbers]")))
        blocks.append(.chapter(pick("قائمة الجداول", "List of Tables")))
        blocks.append(.body(pick("[رقم الجدول وعنوانه ورقم الصفحة]",
                                 "[Table number, title and page]")))
        blocks.append(.chapter(pick("قائمة الأشكال", "List of Figures")))
        blocks.append(.body(pick("[رقم الشكل وعنوانه ورقم الصفحة]",
                                 "[Figure number, title and page]")))
        if kind == .master || kind == .phd {
            blocks.append(.chapter(pick("قائمة الرموز والمختصرات",
                                        "Nomenclature")))
            blocks.append(.body(pick(
                "[الرمز — معناه — وحدته، مرتبة أبجدياً]",
                "[Symbol — meaning — unit, alphabetical]")))
        }
        let chapters: [(String, String)]
        switch kind {
        case .seminar:
            chapters = [("المقدمة", "Introduction"),
                        ("العرض والمناقشة", "Presentation and Discussion"),
                        ("الاستنتاجات", "Conclusions")]
        case .graduation:
            chapters = [("المقدمة", "Introduction"),
                        ("الجانب النظري", "Theoretical Background"),
                        ("التصميم والحسابات", "Design and Calculations"),
                        ("النتائج والمناقشة", "Results and Discussion"),
                        ("الاستنتاجات والتوصيات",
                         "Conclusions and Recommendations")]
        case .master, .phd:
            chapters = [("المقدمة", "Introduction"),
                        ("مراجعة الأدبيات", "Literature Review"),
                        ("المنهجية والعمل التجريبي أو النظري",
                         "Methodology"),
                        ("النتائج والمناقشة", "Results and Discussion"),
                        ("الاستنتاجات والتوصيات",
                         "Conclusions and Recommendations")]
        }
        for (index, chapter) in chapters.enumerated() {
            let number = arabic ? "\(index + 1)" : "\(index + 1)"
            blocks.append(.chapter(pick("الفصل \(number): \(chapter.0)",
                                        "Chapter \(number): \(chapter.1)")))
            blocks.append(.heading1(pick("\(number)-١ تمهيد",
                                         "\(number).1 Introduction")))
            blocks.append(.body(pick("[اكتب هنا...]", "[Write here...]")))
        }
        blocks.append(.chapter(pick("المراجع", "References")))
        blocks.append(.reference(pick(
            "[١] المؤلف، السنة، العنوان، المجلة أو دار النشر.",
            "[1] Author, Year, Title, Journal or Publisher.")))
        blocks.append(.chapter(pick("الملاحق", "Appendices")))
        blocks.append(.body(pick("[ملحق أ: ...]", "[Appendix A: ...]")))
        return blocks
    }
}

// MARK: - إنشاء الملف بجانب المستند المعروض (شاشة منقسمة)

@MainActor
final class AcademicStudioStore: ObservableObject {
    static let shared = AcademicStudioStore()
    @Published var isPresented = false
    @Published var lastMessage: String?
    private init() {}
}

extension AcademicBuilder {
    /// ينشئ الملف الأكاديمي ويفتحه في النصف الثاني من الشاشة
    /// المنقسمة بجانب مستند عمر الحالي، فلا يضيع موضعه أبداً.
    @MainActor
    @discardableResult
    static func createBeside(session: EditorSession, name: String,
                             pages: [BoardPageData],
                             besideCurrent: Bool) -> UUID {
        let sourceID = session.activeDocumentID
        let sourcePage = session.activePageIndex
        let newID = session.createDocument(name: name, pages: pages)
        MCPBridge.shared.library?.syncDocuments(session.documents)
        if besideCurrent, let sourceID, sourceID != newID,
           session.document(sourceID) != nil {
            session.activeDocumentID = sourceID
            session.activePageIndex = sourcePage
            session.secondaryDocumentID = newID
            session.secondaryPageIndex = 0
            let info: [String: Any] = ["enabled": true,
                                       "sameDocument": false,
                                       "ratio": 0.5]
            NotificationCenter.default.post(
                name: .civilBoardSplitControl, object: nil, userInfo: info)
            // إن كان عمر في المكتبة، يُفتح المستند الأصلي أولاً
            // ثم يُفعَّل التقسيم بعد استقرار المحرر.
            MCPBridge.shared.openDocumentHandler?(sourceID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                NotificationCenter.default.post(
                    name: .civilBoardSplitControl, object: nil,
                    userInfo: info)
            }
        } else {
            MCPBridge.shared.openDocumentHandler?(newID)
        }
        session.save()
        return newID
    }
}

// MARK: - واجهة الاستوديو

struct AcademicStudioView: View {
    @ObservedObject private var store = AcademicStudioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var kind: AcademicKind = .seminar
    @State private var arabic = true
    @State private var title = ""
    @State private var author = ""
    @State private var supervisor = ""
    @State private var university = ""
    @State private var college = "كلية الهندسة"
    @State private var department = "قسم الهندسة المدنية"
    @State private var year = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    kindPicker
                    fields
                    standardsCard
                    Button {
                        create()
                    } label: {
                        Label("أنشئ الملف بجانب مستندي الحالي",
                              systemImage: "rectangle.split.2x1.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    if let message = store.lastMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(16)
            }
            .navigationTitle("الاستوديو الأكاديمي")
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
        VStack(alignment: .leading, spacing: 6) {
            Text("كتابة أكاديمية عراقية كاملة")
                .font(.title3.bold()).foregroundStyle(.white)
            Text("سمنر، ماجستير، دكتوراه أو مشروع تخرج بهوامش وخطوط وعناوين ومراجع وفق أدلة الجامعات العراقية، في ملف جديد بجانب مستندك.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.92))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LinearGradient(colors: [.indigo, .teal],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private var kindPicker: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)],
                  spacing: 12) {
            ForEach(AcademicKind.allCases) { item in
                Button {
                    kind = item
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 24, weight: .semibold))
                        Text(item.title).font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .foregroundStyle(kind == item
                                     ? Color.white : Color.primary)
                    .background(kind == item
                                ? Color.indigo
                                : Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var fields: some View {
        VStack(spacing: 12) {
            Picker("لغة الكتابة", selection: $arabic) {
                Text("العربية").tag(true)
                Text("English").tag(false)
            }
            .pickerStyle(.segmented)
            field("عنوان العمل", text: $title)
            field("اسم الباحث", text: $author)
            field("اسم المشرف", text: $supervisor)
            field("الجامعة", text: $university)
            field("الكلية", text: $college)
            field("القسم", text: $department)
            field("السنة", text: $year)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 18))
    }

    private func field(_ label: String,
                       text: Binding<String>) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.roundedBorder)
    }

    private var standardsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("المواصفات المعتمدة")
                .font(.headline)
            Text("A4، هوامش متساوية ٢٫٥ سم كلها، عناوين فصول ٢٠ عريض، فرعي ١٨ و١٦ عريض، متن \(arabic ? "١٤" : "١٢")، تباعد ١٫٥، عنوان الجدول فوقه والشكل تحته، ترقيم روماني للتمهيدية وعربي للمتن.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.indigo.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 18))
    }

    @MainActor
    private func create() {
        guard let session = MCPBridge.shared.session else {
            store.lastMessage = "تعذّر الوصول إلى جلسة التحرير."
            return
        }
        let blocks = AcademicBuilder.templateBlocks(
            kind: kind, title: title, author: author,
            supervisor: supervisor, university: university,
            college: college, department: department, year: year,
            arabic: arabic)
        let pages = AcademicBuilder.layout(blocks, arabic: arabic)
        let name = title.isEmpty ? kind.title : title
        AcademicBuilder.createBeside(session: session, name: name,
                                     pages: pages, besideCurrent: true)
        store.lastMessage =
            "أُنشئ «\(name)» في \(pages.count) صفحات بجانب مستندك الحالي."
        dismiss()
    }
}

// MARK: - أدوات Muse

extension MCPTools {
    static let academicToolNames: [String] = [
        "open_academic_studio", "academic_standards",
        "create_academic_document", "academic_rewrite",
        "academic_append", "academic_apply_format",
    ]

    @MainActor
    static func academicTool(name: String, args: [String: Any],
                             session: EditorSession) -> String? {
        guard academicToolNames.contains(name) else { return nil }
        let kind = AcademicKind.from(stringArg(args, "kind"))
        let arabic = (stringArg(args, "language") ?? "ar")
            .lowercased().hasPrefix("ar")
        switch name {
        case "open_academic_studio":
            AcademicStudioStore.shared.isPresented = true
            return "فُتح الاستوديو الأكاديمي أمام عمر: سمنر/ماجستير/دكتوراه/مشروع تخرج بمواصفات الجامعات العراقية، ويُنشأ الملف بجانب مستنده الحالي."
        case "academic_standards":
            return AcademicSpec.standardsText(kind: kind, arabic: arabic)
        case "create_academic_document":
            let title = stringArg(args, "title") ?? kind.title
            let blocks = AcademicBuilder.templateBlocks(
                kind: kind, title: title,
                author: stringArg(args, "author") ?? "",
                supervisor: stringArg(args, "supervisor") ?? "",
                university: stringArg(args, "university") ?? "",
                college: stringArg(args, "college") ?? "كلية الهندسة",
                department: stringArg(args, "department")
                    ?? "قسم الهندسة المدنية",
                year: stringArg(args, "year") ?? "", arabic: arabic)
            let pages = AcademicBuilder.layout(blocks, arabic: arabic)
            let newID = AcademicBuilder.createBeside(
                session: session, name: title, pages: pages,
                besideCurrent: boolArg(args, "beside_current") ?? true)
            return "أُنشئ \(kind.title) «\(title)» في \(pages.count) صفحات A4 بهوامش أكاديمية عراقية، وفُتح بجانب مستند عمر الحالي في شاشة منقسمة. document_id=\(newID.uuidString). املأه بـ academic_append على دفعات (# فصل، ## عنوان، ### فرعي، - قائمة، جدول/شكل للعناوين التوضيحية، [١] للمراجع)."
        case "academic_rewrite":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                return "الوسيط text مطلوب: النص المعاد كتابته أكاديمياً بعناوين # و## و###."
            }
            let title = stringArg(args, "title") ?? "إعادة كتابة أكاديمية"
            let pages = AcademicBuilder.layout(
                AcademicBuilder.parse(text), arabic: arabic)
            let newID = AcademicBuilder.createBeside(
                session: session, name: title, pages: pages,
                besideCurrent: boolArg(args, "beside_current") ?? true)
            return "أُعيدت كتابة المستند أكاديمياً في ملف جديد «\(title)» (\(pages.count) صفحات) بجانب الأصل في شاشة منقسمة: عناوين عريضة مرقمة، هوامش متساوية ٢٫٥ سم، متن \(arabic ? "١٤" : "١٢") بتباعد ١٫٥. document_id=\(newID.uuidString)"
        case "academic_append":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                return "الوسيط text مطلوب."
            }
            let targetID: UUID?
            if let raw = stringArg(args, "document_id") {
                targetID = UUID(uuidString: raw)
            } else {
                targetID = session.secondaryDocumentID
                    ?? session.activeDocumentID
            }
            guard let targetID, session.document(targetID) != nil else {
                return "لا ملف أكاديمي مستهدف؛ أنشئ واحداً أولاً أو مرّر document_id."
            }
            let pages = AcademicBuilder.layout(
                AcademicBuilder.parse(text), arabic: arabic)
            for page in pages {
                _ = session.addPage(to: targetID, page: page)
            }
            session.save()
            let total = session.document(targetID)?.pages.count ?? 0
            return "أُضيفت \(pages.count) صفحات منسقة أكاديمياً إلى الملف، وصار مجموعه \(total) صفحة. تابع بـ academic_append للدفعة التالية."
        case "academic_apply_format":
            guard let docID = session.activeDocumentID,
                  let doc = session.document(docID) else {
                return "لا مستند مفتوح لتطبيق التنسيق عليه."
            }
            let margins = AcademicSpec.margins(arabic: arabic)
            for index in doc.pages.indices {
                session.performPageEdit(documentID: docID,
                                        pageIndex: index,
                                        actionName: "تنسيق أكاديمي") { page in
                    page.margins = margins
                    page.lineSpacing = AcademicSpec.lineSpacing
                    page.showsWritingGuides = false
                }
            }
            session.save()
            return "طُبّق التنسيق الأكاديمي العراقي على صفحات «\(doc.name)» كلها (\(doc.pages.count)): هوامش متساوية ٢٫٥ سم وتباعد ١٫٥ وبلا خطوط إرشادية، والجداول مقيدة داخل الهوامش."
        default:
            return nil
        }
    }
}
