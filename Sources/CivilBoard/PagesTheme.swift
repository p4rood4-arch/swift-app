import SwiftUI
import UIKit

/// ثيم موحّد بألوان Apple Pages لكل واجهات المحرر: الشريط السفلي،
/// قائمة الإدراج، الإعدادات، الكيبورد وشريط تنسيقه، وخطوط الإرشاد.
/// القيم القائمة لم تتغير (لا حجم كيبورد ولا مواضع أزرار ولا تخطيط)؛
/// المضاف ثوابت جديدة للزوايا والمسافات والظلال والحركة تستخدمها
/// الواجهات الجديدة حتى تبدو كلها من عائلة واحدة راقية.
/// (توثيق الثيم: لا تغيير في السلوك أو التخطيط.)
enum PagesTheme {
    /// برتقالي Pages: التمييز والمفاتيح والاختيار.
    static let accent = Color.orange
    static let uiAccent = UIColor.systemOrange
    /// خلفية رمادية فاتحة للمجموعات والأوراق.
    static let groupedBackground = Color(uiColor: .systemGroupedBackground)
    /// أبيض للصفحة وبطاقات المجموعات والمفاتيح.
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let key = Color.white
    /// أزرق مقابض التحديد مثل Pages.
    static let selection = Color.blue
    static let uiSelection = UIColor.systemBlue
    /// أصفر خطوط إرشاد الحافة/الوسط/التباعد.
    static let guide = Color.yellow
    static let uiGuide = UIColor.systemYellow
    /// رمادي فاتح لخلفية الكيبورد (نفس درجته الحالية).
    static let keyboardBackground = Color(uiColor: .systemGray5)

    // MARK: ألوان مساندة (جديدة، لا تستبدل أي لون قائم)
    /// برتقالي خفيف جداً لخلفيات التمييز والبطاقة المختارة.
    static let accentSoft = Color.orange.opacity(0.12)
    /// حدّ شعري ناعم حول البطاقات بدل الظل الثقيل وحده.
    static let hairline = Color.primary.opacity(0.08)
    /// أخضر حالة «يعمل» (خادم/اتصال).
    static let success = Color.green
    /// رمادي حالة «متوقف».
    static let idle = Color.gray.opacity(0.55)

    // MARK: زوايا موحّدة
    static let radiusSmall: CGFloat = 10
    /// نفس زاوية زر «تم» السفلي ولوحة Muse الحالية.
    static let radiusMedium: CGFloat = 14
    static let radiusLarge: CGFloat = 18
    static let radiusExtraLarge: CGFloat = 24

    // MARK: مسافات موحّدة (شبكة 4 نقاط)
    static let spacingXS: CGFloat = 4
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 16
    static let spacingXL: CGFloat = 24

    // MARK: ظلال ناعمة موحّدة
    static let cardShadowColor = Color.black.opacity(0.08)
    static let cardShadowRadius: CGFloat = 12
    static let cardShadowY: CGFloat = 4
    static let floatingShadowColor = Color.black.opacity(0.18)
    static let floatingShadowRadius: CGFloat = 18
    static let floatingShadowY: CGFloat = 8

    // MARK: حركة ناعمة موحّدة
    /// نابض هادئ للاختيار والتوسيع، بلا ارتداد مزعج.
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
    /// تلاشٍ قصير لتغيّر الحالات الصغيرة (نسخ/حالة خادم).
    static let fade = Animation.easeInOut(duration: 0.22)
}

/// زر «تم» سفلي موحّد للأوراق: طلب عمر أن لا يكون أي زر في شريط علوي،
/// فالإغلاق/الحفظ دائماً في الأسفل.
struct PagesBottomDoneBar: View {
    var title: String = "تم"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(PagesTheme.accent, in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium))
                .shadow(color: PagesTheme.accent.opacity(0.28), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(PagesTheme.groupedBackground)
    }
}

extension View {
    /// يثبّت زر «تم» في أسفل الورقة بدل أي زر في الشريط العلوي.
    func pagesBottomDone(title: String = "تم", action: @escaping () -> Void) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            PagesBottomDoneBar(title: title, action: action)
        }
    }

    /// بطاقة بأسلوب Pages: سطح أبيض/داكن، زاوية موحّدة، حدّ شعري،
    /// وظل ناعم. للواجهات الجديدة فقط؛ لا يغيّر أي تخطيط قائم.
    func pagesCard(cornerRadius: CGFloat = PagesTheme.radiusLarge,
                   highlighted: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(highlighted ? PagesTheme.accentSoft : PagesTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(highlighted ? PagesTheme.accent.opacity(0.55) : PagesTheme.hairline,
                        lineWidth: highlighted ? 1.5 : 1)
        )
        .shadow(color: PagesTheme.cardShadowColor,
                radius: PagesTheme.cardShadowRadius,
                y: PagesTheme.cardShadowY)
    }
}
