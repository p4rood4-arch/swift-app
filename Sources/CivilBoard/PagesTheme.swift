import SwiftUI
import UIKit

/// ثيم موحّد بألوان Apple Pages لكل واجهات المحرر: الشريط السفلي،
/// قائمة الإدراج، الإعدادات، الكيبورد وشريط تنسيقه، وخطوط الإرشاد.
/// لا يغيّر أي حجم أو تخطيط؛ ألوان فقط.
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
                .background(PagesTheme.accent, in: RoundedRectangle(cornerRadius: 14))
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
}
