import SwiftUI
import UIKit

/// قائمة اختيار نموذج ذكاء اصطناعي لربطه بخادم MCP داخل التطبيق.
/// تُعرض ورقةً من الأسفل عند الضغط المطوّل على زر الذكاء في الشريط
/// السفلي (الربط في BoardEditorView)، وكل أزرارها في المحتوى أو
/// الأسفل؛ لا زر في أي شريط علوي، ولا تنبيهات.
///
/// حدود صريحة تظهر في الواجهة نفسها: الربط يتم من حساب عمر في موقع
/// النموذج، والتطبيق لا يربط أي نموذج تلقائياً. العنوان المحلي يعمل
/// من نفس الشبكة ولعملاء MCP المحليين؛ مواقع النماذج السحابية لا
/// تصل إليه مباشرة وتحتاج رابط HTTPS عاماً (نفق) يشير إلى الخادم،
/// عدا Muse الذي يتصل بالترحيل التلقائي بلا نفق. الدردشة دائماً
/// من واجهة النموذج نفسه؛ لا دردشة سريعة داخل التطبيق.
struct AIModelPickerView: View {
    @ObservedObject private var server = MCPServerManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selectedID: AIModelOption.ID? = .muse
    @State private var copiedKey: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PagesTheme.spacingL) {
                header
                serverCard
                honestyNote
                ForEach(AIModelOption.all) { model in
                    modelCard(model)
                }
                footerNote
            }
            .padding(.horizontal, PagesTheme.spacingL)
            .padding(.top, PagesTheme.spacingXL)
            .padding(.bottom, PagesTheme.spacingL)
        }
        .background(PagesTheme.groupedBackground)
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .pagesBottomDone(title: "إغلاق") { dismiss() }
    }

    // MARK: - رأس القائمة (عنوان فقط، بلا أزرار)

    private var header: some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingS) {
            HStack(spacing: PagesTheme.spacingM) {
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 46, height: 46)
                    .background(PagesTheme.accent,
                                in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
                    .shadow(color: PagesTheme.accent.opacity(0.30), radius: 10, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ربط نموذج ذكاء اصطناعي")
                        .font(.title2.weight(.bold))
                    Text("اختر النموذج، انسخ العنوان، والصقه في إعدادات حسابك عنده")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - حالة الخادم

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingM) {
            HStack(spacing: PagesTheme.spacingS) {
                Circle()
                    .fill(server.isRunning ? PagesTheme.success : PagesTheme.idle)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.isRunning ? "خادم MCP يعمل" : "خادم MCP متوقف")
                        .font(.headline)
                    Text(server.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { server.isRunning },
                    set: { $0 ? server.start() : server.stop() }
                ))
                .labelsHidden()
                .tint(PagesTheme.accent)
                .accessibilityLabel("تشغيل خادم MCP أو إيقافه")
            }
            Text(server.localAddress)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PagesTheme.spacingM)
                .padding(.vertical, PagesTheme.spacingS)
                .background(Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: PagesTheme.radiusSmall, style: .continuous))
                .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: PagesTheme.spacingS) {
                copyChip(title: "نسخ العنوان المحلي", key: "address") {
                    server.start()
                    UIPasteboard.general.string = server.localAddress
                }
                copyChip(title: "نسخ رمز الوصول", key: "token") {
                    UIPasteboard.general.string = server.token
                }
            }
        }
        .padding(PagesTheme.spacingL)
        .pagesCard()
        .animation(PagesTheme.fade, value: server.isRunning)
    }

    private var honestyNote: some View {
        HStack(alignment: .top, spacing: PagesTheme.spacingS) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(PagesTheme.accent)
            Text("الربط يتم من حسابك في موقع النموذج نفسه، والتطبيق لا يربط أي نموذج تلقائياً. العنوان المحلي يعمل من نفس الشبكة ولعملاء MCP المحليين؛ مواقع النماذج السحابية لا تصل إليه مباشرة وتحتاج رابط HTTPS عاماً (نفق) يشير إلى هذا الخادم، عدا Muse الذي يتصل بالترحيل التلقائي بلا نفق.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(PagesTheme.spacingM)
        .pagesCard(cornerRadius: PagesTheme.radiusMedium)
    }

    private var footerNote: some View {
        Text("اترك التطبيق مفتوحاً في المقدمة والخادم يعمل أثناء استخدام النموذج لأدوات التطبيق. لا تشارك رمز الوصول ولا معلومات الربط مع أحد غير النموذج الذي تربطه بنفسك.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, PagesTheme.spacingXS)
    }

    // MARK: - بطاقة نموذج

    private func modelCard(_ model: AIModelOption) -> some View {
        let expanded = selectedID == model.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(PagesTheme.spring) {
                    selectedID = expanded ? nil : model.id
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                modelCardHeader(model, expanded: expanded)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(model.name): \(model.tagline)")
            if expanded {
                Divider()
                    .padding(.horizontal, PagesTheme.spacingL)
                VStack(alignment: .leading, spacing: PagesTheme.spacingM) {
                    stepsView(model)
                    if let note = model.note {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    actionsView(model)
                }
                .padding(PagesTheme.spacingL)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .pagesCard(highlighted: expanded)
    }

    private func modelCardHeader(_ model: AIModelOption, expanded: Bool) -> some View {
        HStack(spacing: PagesTheme.spacingM) {
            Image(systemName: model.systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 44)
                .background(model.tint,
                            in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text(model.tagline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(PagesTheme.spacingL)
        .contentShape(Rectangle())
    }

    private func stepsView(_ model: AIModelOption) -> some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingS) {
            ForEach(Array(model.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: PagesTheme.spacingS) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 20, height: 20)
                        .background(model.tint, in: Circle())
                    Text(step)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private func actionsView(_ model: AIModelOption) -> some View {
        VStack(spacing: PagesTheme.spacingS) {
            HStack(spacing: PagesTheme.spacingS) {
                if let url = siteURL(for: model) {
                    Button {
                        openURL(url)
                    } label: {
                        Label(model.siteLabel, systemImage: "safari")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(model.tint,
                                        in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                copyChip(title: "نسخ العنوان المحلي", key: "address-\(model.id.rawValue)") {
                    server.start()
                    UIPasteboard.general.string = server.localAddress
                }
            }
            if model.copiesFullInfo {
                copyChip(title: "نسخ معلومات ربط Muse كاملة", key: "full-\(model.id.rawValue)") {
                    server.start()
                    server.copyConnectionInfo()
                }
            }
        }
    }

    /// زر نسخ هادئ يؤكد النسخ داخل الزر نفسه (بلا تنبيه).
    private func copyChip(title: String, key: String, action: @escaping () -> Void) -> some View {
        let copied = copiedKey == key
        return Button {
            action()
            withAnimation(PagesTheme.fade) { copiedKey = key }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                if copiedKey == key {
                    withAnimation(PagesTheme.fade) { copiedKey = nil }
                }
            }
        } label: {
            Label(copied ? "نُسخ" : title,
                  systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(copied ? PagesTheme.success : PagesTheme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(PagesTheme.accentSoft,
                            in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// موقع النموذج الرسمي: Muse من رابط محادثته المحفوظ في الكود/
    /// الإعدادات، والبقية روابط رسمية معروفة، والعام بلا موقع.
    private func siteURL(for model: AIModelOption) -> URL? {
        if model.id == .muse {
            return URL(string: MuseWebSession.shared.threadURLString)
        }
        return model.siteURL
    }
}

// MARK: - خيارات النماذج

private struct AIModelOption: Identifiable {
    enum ID: String {
        case muse, chatGPT, gemini, claude, generic
    }

    let id: ID
    let name: String
    let tagline: String
    let systemImage: String
    let tint: Color
    let siteURL: URL?
    let siteLabel: String
    let steps: [String]
    let note: String?
    /// Muse وحده يحتاج معلومات الربط الكاملة (الترحيل)، لا العنوان فقط.
    var copiesFullInfo: Bool = false

    static let all: [AIModelOption] = [
        AIModelOption(
            id: .muse,
            name: "Muse",
            tagline: "ربط تلقائي بالترحيل، بلا نفق",
            systemImage: "sparkles",
            tint: PagesTheme.accent,
            siteURL: nil,
            siteLabel: "فتح موقع Muse",
            steps: [
                "شغّل الخادم من البطاقة أعلاه واترك التطبيق مفتوحاً في المقدمة.",
                "انسخ «معلومات ربط Muse كاملة» والصقها في محادثتك مع Muse في موقعه (أول مرة فقط).",
                "بعدها يصل Muse إلى أدوات التطبيق بالترحيل التلقائي، ودردشتك معه من واجهته فقط."
            ],
            note: "العنوان المحلي وحده لا يكفي Muse؛ معلومات الربط الكاملة هي طريق ربطه، ولا تشاركها مع غيره.",
            copiesFullInfo: true
        ),
        AIModelOption(
            id: .chatGPT,
            name: "ChatGPT",
            tagline: "موصل MCP مخصص من إعدادات حسابك",
            systemImage: "text.bubble.fill",
            tint: Color(red: 0.06, green: 0.64, blue: 0.50),
            siteURL: URL(string: "https://chatgpt.com"),
            siteLabel: "فتح موقع ChatGPT",
            steps: [
                "افتح موقع ChatGPT وسجّل دخولك بحسابك.",
                "من الإعدادات ابحث عن «الموصلات» Connectors ثم إضافة موصل MCP مخصص (قد يتطلب وضع المطوّر أو خطة مؤهلة في حسابك).",
                "الصق رابط MCP هناك؛ وإن طلب مصادقة فالصق رمز الوصول من البطاقة أعلاه."
            ],
            note: "موقع ChatGPT سحابي فلا يصل إلى عنوان شبكتك المحلي مباشرة: الصق بدلاً منه رابط HTTPS عاماً (نفق) يشير إلى هذا الخادم إن توفر لديك."
        ),
        AIModelOption(
            id: .gemini,
            name: "Gemini",
            tagline: "أدوات MCP إن توفرت في حسابك",
            systemImage: "wand.and.stars",
            tint: Color.indigo,
            siteURL: URL(string: "https://gemini.google.com"),
            siteLabel: "فتح موقع Gemini",
            steps: [
                "افتح موقع Gemini وسجّل دخولك بحسابك.",
                "ابحث في الإعدادات عن الأدوات أو الموصلات MCP إن ظهرت في حسابك؛ ليست متاحة لكل الحسابات في الموقع.",
                "إن وجدتها الصق رابط MCP هناك، وإن لم تظهر فاستخدم «رابط MCP عام» مع عميل يدعم MCP."
            ],
            note: "موقع Gemini سحابي فلا يصل إلى عنوان شبكتك المحلي مباشرة: يحتاج رابط HTTPS عاماً (نفق) يشير إلى هذا الخادم إن توفر لديك."
        ),
        AIModelOption(
            id: .claude,
            name: "Claude",
            tagline: "موصل مخصص من إعدادات Connectors",
            systemImage: "asterisk",
            tint: Color(red: 0.85, green: 0.47, blue: 0.34),
            siteURL: URL(string: "https://claude.ai"),
            siteLabel: "فتح موقع Claude",
            steps: [
                "افتح موقع Claude وسجّل دخولك بحسابك.",
                "من الإعدادات ادخل «الموصلات» Connectors ثم إضافة موصل مخصص.",
                "الصق رابط MCP هناك؛ وإن طلب مصادقة فالصق رمز الوصول من البطاقة أعلاه."
            ],
            note: "موقع Claude سحابي فلا يصل إلى عنوان شبكتك المحلي مباشرة: الصق بدلاً منه رابط HTTPS عاماً (نفق) يشير إلى هذا الخادم إن توفر لديك."
        ),
        AIModelOption(
            id: .generic,
            name: "رابط MCP عام",
            tagline: "أي عميل يقبل MCP عبر HTTP",
            systemImage: "antenna.radiowaves.left.and.right",
            tint: Color.blue,
            siteURL: nil,
            siteLabel: "",
            steps: [
                "انسخ العنوان المحلي ورمز الوصول من البطاقة أعلاه.",
                "في أي عميل MCP يدعم HTTP الصق العنوان خادماً بعيداً (Streamable HTTP).",
                "أضف ترويسة Authorization بقيمة Bearer ثم رمز الوصول، واترك التطبيق مفتوحاً والخادم يعمل."
            ],
            note: "العنوان المحلي يعمل من نفس الشبكة؛ من خارجها تحتاج رابط HTTPS عاماً (نفق) يشير إلى هذا الخادم."
        )
    ]
}
