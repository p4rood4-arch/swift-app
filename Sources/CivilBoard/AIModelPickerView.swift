import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

/// قائمة اختيار نموذج ذكاء اصطناعي لربطه بخادم MCP داخل التطبيق.
/// تُعرض ورقةً من الأسفل عند الضغط المطوّل على زر الذكاء في الشريط
/// السفلي (الربط في BoardEditorView)، وكل أزرارها في محتوى البطاقات
/// أو الأسفل؛ لا زر في أي شريط علوي، ولا تنبيهات، ولا دردشة سريعة.
///
/// التسهيل الفعلي هنا: إعداد جاهز للنسخ بصيغة كل نموذج (حقول موصل
/// حيث واجهته حقول، وJSON حيث يقبل ملف إعداد)، وQR لعنوان الخادم
/// بأدوات النظام (CoreImage)، ونسخ الخطوات، وحقل لصق رابط HTTPS
/// العام إن أنشأه عمر بنفسه خارج التطبيق فتُبنى كل الإعدادات عليه.
///
/// حدود صريحة تظهر في الواجهة نفسها: الربط يتم من حساب عمر في موقع
/// النموذج أو عميله، والتطبيق لا يربط أي نموذج تلقائياً ولا يصنع
/// نفقاً ولا رابط HTTPS عاماً. العنوان المحلي يعمل من نفس الشبكة
/// ولعملاء MCP المحليين؛ مواقع النماذج السحابية لا تصل إليه مباشرة
/// وتحتاج رابط HTTPS عاماً (نفقاً) يشير إلى الخادم، عدا Muse الذي
/// يعمل بالترحيل بعد أن يلصق عمر معلومات الربط في محادثته بنفسه.
/// الدردشة دائماً من واجهة النموذج نفسه.
struct AIModelPickerView: View {
    @ObservedObject private var server = MCPServerManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selectedID: AIModelOption.ID? = .muse
    @State private var copiedKey: String?
    @State private var previewID: AIModelOption.ID?
    /// رابط HTTPS العام (النفق) الذي ينشئه عمر بنفسه خارج التطبيق
    /// ويلصقه هنا؛ يُحفظ ليُعاد استخدامه، ولا يحتوي رمز الوصول.
    @AppStorage("CivilBoard.MCP.PublicHTTPSURL") private var publicURLText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PagesTheme.spacingL) {
                header
                serverCard
                qrCard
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

    // MARK: - العنوان المستخدم في الإعدادات والـ QR

    /// رابط النفق بعد تطبيعه: HTTPS فقط، وبلا بيانات دخول في الرابط،
    /// ويُضاف ‎/mcp‎ إن لُصق الرابط الأساسي وحده. nil إن كان فارغاً
    /// أو غير صالح كرابط HTTPS عام.
    private var normalizedPublicAddress: String? {
        let raw = publicURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let candidate = raw.contains("://") ? raw : "https://" + raw
        guard var components = URLComponents(string: candidate),
              components.scheme?.lowercased() == "https",
              let host = components.host, host.contains(".") else { return nil }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        if components.path.isEmpty || components.path == "/" {
            components.path = "/mcp"
        }
        return components.string
    }

    private var publicURLIsInvalid: Bool {
        !publicURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && normalizedPublicAddress == nil
    }

    /// العنوان الذي تُبنى عليه كل الإعدادات والـ QR: رابط النفق إن
    /// وُجد، وإلا العنوان المحلي (لعملاء نفس الشبكة فقط).
    private var effectiveAddress: String {
        normalizedPublicAddress ?? server.localAddress
    }

    private var usesPublicAddress: Bool { normalizedPublicAddress != nil }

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
                    Text("اختر النموذج، انسخ إعداده الجاهز، وأكمل الربط من حسابك عنده")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - حالة الخادم ورابط النفق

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
            VStack(alignment: .leading, spacing: PagesTheme.spacingXS) {
                HStack(spacing: PagesTheme.spacingS) {
                    Text("العنوان المستخدم في الإعدادات والـ QR")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(usesPublicAddress ? "HTTPS عام (نفقك)" : "محلي — نفس الشبكة فقط")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(usesPublicAddress ? PagesTheme.success : PagesTheme.accent)
                        .padding(.horizontal, PagesTheme.spacingS)
                        .padding(.vertical, 2)
                        .background(PagesTheme.accentSoft, in: Capsule())
                }
                Text(effectiveAddress)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PagesTheme.spacingM)
                    .padding(.vertical, PagesTheme.spacingS)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: PagesTheme.radiusSmall, style: .continuous))
                    .environment(\.layoutDirection, .leftToRight)
                if usesPublicAddress {
                    Text("العنوان المحلي: \(server.localAddress)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            tunnelField
            HStack(spacing: PagesTheme.spacingS) {
                copyChip(title: usesPublicAddress ? "نسخ رابط HTTPS العام" : "نسخ العنوان المحلي",
                         key: "address") {
                    server.start()
                    UIPasteboard.general.string = effectiveAddress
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

    /// حقل لصق رابط النفق: التطبيق لا يصنع النفق، فقط يبني الإعدادات
    /// على الرابط الذي أنشأه عمر بنفسه خارج التطبيق.
    private var tunnelField: some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingXS) {
            Text("رابط HTTPS العام (النفق) — اختياري، للنماذج السحابية")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: PagesTheme.spacingS) {
                TextField("https://example.trycloudflare.com", text: $publicURLText)
                    .font(.system(.footnote, design: .monospaced))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, PagesTheme.spacingM)
                    .padding(.vertical, PagesTheme.spacingS)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: PagesTheme.radiusSmall, style: .continuous))
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel("رابط HTTPS العام للنفق")
                if !publicURLText.isEmpty {
                    Button {
                        publicURLText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("مسح رابط النفق")
                }
            }
            if publicURLIsInvalid {
                Label("هذا ليس رابط HTTPS عاماً صالحاً، فالإعدادات ما زالت على العنوان المحلي. الصق رابط النفق الأساسي أو رابطه الكامل المنتهي بـ ‎/mcp‎.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(PagesTheme.accent)
            } else if usesPublicAddress {
                Label("سيُستخدم هذا الرابط في كل الإعدادات والـ QR. تأكد أن نفقك يشير إلى خادم التطبيق وهو يعمل ومفتوح في المقدمة.",
                      systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(PagesTheme.success)
            } else {
                Text("التطبيق لا يصنع نفقاً ولا رابط HTTPS عاماً وحده. إن أردت وصول نموذج سحابي فأنشئ النفق بنفسك خارج التطبيق بخدمة تختارها، والصق رابطه هنا. لا تلصق رمز الوصول داخل الرابط.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - QR العنوان (أدوات النظام: CoreImage)

    private var qrCard: some View {
        VStack(spacing: PagesTheme.spacingM) {
            HStack(spacing: PagesTheme.spacingS) {
                Image(systemName: "qrcode")
                    .foregroundStyle(PagesTheme.accent)
                Text("QR عنوان الخادم")
                    .font(.headline)
                Spacer()
            }
            if let image = qrImage(for: effectiveAddress) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 176, height: 176)
                    .padding(PagesTheme.spacingM)
                    .background(Color.white,
                                in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
                    .accessibilityLabel("رمز QR لعنوان خادم MCP: \(effectiveAddress)")
            }
            Text(effectiveAddress)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .multilineTextAlignment(.center)
                .environment(\.layoutDirection, .leftToRight)
            Text("امسحه بجهاز آخر لنقل العنوان إليه. الـ QR يحمل العنوان فقط، بلا رمز الوصول، ومسحه أو فتح العنوان في المتصفح وحده لا يربط أي نموذج؛ الربط يتم بلصق الإعداد في حسابك عند النموذج.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !usesPublicAddress && server.localAddress.contains("localhost") {
                Label("لا عنوان شبكة حالياً (localhost) فلن يصل إليه جهاز آخر؛ اتصل بـ Wi-Fi أو الصق رابط نفق HTTPS أعلاه.",
                      systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(PagesTheme.accent)
                    .multilineTextAlignment(.center)
            }
            copyChip(title: "نسخ العنوان نفسه", key: "qr-address") {
                server.start()
                UIPasteboard.general.string = effectiveAddress
            }
        }
        .padding(PagesTheme.spacingL)
        .pagesCard()
    }

    /// توليد QR بأداة النظام CoreImage، بلا أي مكتبة خارجية.
    private func qrImage(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private var honestyNote: some View {
        HStack(alignment: .top, spacing: PagesTheme.spacingS) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(PagesTheme.accent)
            Text("صراحةً: التطبيق لا يربط أي نموذج تلقائياً، ولا يصنع نفقاً ولا رابط HTTPS عاماً وحده. الربط يتم من حسابك في موقع النموذج أو عميله بلصق الإعداد الجاهز هناك. العنوان المحلي يعمل من نفس الشبكة ولعملاء MCP المحليين؛ مواقع النماذج السحابية لا تصل إليه مباشرة وتحتاج رابط HTTPS عاماً (نفقاً تنشئه بنفسك) يشير إلى هذا الخادم، عدا Muse الذي يعمل بالترحيل بعد أن تلصق معلومات ربطه في محادثتك معه بنفسك.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(PagesTheme.spacingM)
        .pagesCard(cornerRadius: PagesTheme.radiusMedium)
    }

    private var footerNote: some View {
        Text("اترك التطبيق مفتوحاً في المقدمة والخادم يعمل أثناء استخدام النموذج لأدوات التطبيق. الإعدادات الجاهزة تحتوي رمز الوصول؛ لا تشاركها ولا رمز الوصول مع أحد غير النموذج الذي تربطه بنفسك من حسابك.")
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
                    if previewID == model.id {
                        configPreview(model)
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

    /// معاينة الإعداد قبل نسخه، والرمز مخفي فيها حتى لا يظهر في لقطة
    /// شاشة؛ النسخ نفسه ينقل الإعداد كاملاً برمزه.
    private func configPreview(_ model: AIModelOption) -> some View {
        VStack(alignment: .leading, spacing: PagesTheme.spacingXS) {
            Text("معاينة الإعداد الجاهز (رمز الوصول مخفي هنا، ويُنسخ كاملاً عند النسخ):")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView {
                Text(maskedConfigText(for: model))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .frame(maxHeight: 180)
            .padding(PagesTheme.spacingM)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: PagesTheme.radiusSmall, style: .continuous))
        }
    }

    @ViewBuilder
    private func actionsView(_ model: AIModelOption) -> some View {
        VStack(spacing: PagesTheme.spacingS) {
            copyChip(title: configLabel(for: model), key: "config-\(model.id.rawValue)",
                     filled: true, tint: model.tint) {
                server.start()
                UIPasteboard.general.string = configText(for: model)
            }
            if let secondary = secondaryConfig(for: model) {
                copyChip(title: secondary.label, key: "config2-\(model.id.rawValue)") {
                    server.start()
                    UIPasteboard.general.string = secondary.text
                }
            }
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
                copyChip(title: "نسخ العنوان", key: "address-\(model.id.rawValue)") {
                    server.start()
                    UIPasteboard.general.string = effectiveAddress
                }
            }
            HStack(spacing: PagesTheme.spacingS) {
                copyChip(title: "نسخ الخطوات", key: "steps-\(model.id.rawValue)") {
                    UIPasteboard.general.string = stepsText(for: model)
                }
                Button {
                    withAnimation(PagesTheme.fade) {
                        previewID = previewID == model.id ? nil : model.id
                    }
                } label: {
                    Label(previewID == model.id ? "إخفاء المعاينة" : "معاينة الإعداد",
                          systemImage: "eye")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PagesTheme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(PagesTheme.accentSoft,
                                    in: RoundedRectangle(cornerRadius: PagesTheme.radiusMedium, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("معاينة إعداد \(model.name) قبل نسخه")
            }
        }
    }

    /// زر نسخ هادئ يؤكد النسخ داخل الزر نفسه (بلا تنبيه).
    private func copyChip(title: String, key: String, filled: Bool = false,
                          tint: Color = PagesTheme.accent,
                          action: @escaping () -> Void) -> some View {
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
                .foregroundStyle(filled ? Color.white
                                 : (copied ? PagesTheme.success : PagesTheme.accent))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(filled ? tint : PagesTheme.accentSoft,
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

    // MARK: - الإعدادات الجاهزة بصيغة كل نموذج

    private func configLabel(for model: AIModelOption) -> String {
        switch model.id {
        case .muse: return "نسخ إعداد Muse الجاهز (معلومات الترحيل)"
        case .chatGPT: return "نسخ إعداد ChatGPT الجاهز (حقول الموصل)"
        case .gemini: return "نسخ إعداد Gemini الجاهز (JSON)"
        case .claude: return "نسخ إعداد Claude الجاهز (JSON)"
        case .generic: return "نسخ إعداد MCP العام الجاهز (JSON)"
        }
    }

    /// تنبيه يُختم به الإعداد المنسوخ حتى لا يُلصق عنوان محلي في موقع
    /// سحابي على أنه سيعمل.
    private var cloudWarningLine: String {
        usesPublicAddress
            ? "ملاحظة: هذا رابط HTTPS عام من نفقك؛ تأكد أن النفق يشير إلى خادم التطبيق وهو يعمل ومفتوح في المقدمة."
            : "تنبيه: هذا عنوان محلي يعمل من نفس الشبكة فقط؛ موقع النموذج السحابي لن يصل إليه. للوصول السحابي أنشئ نفق HTTPS بنفسك خارج التطبيق والصق رابطه في حقل النفق داخل التطبيق ثم انسخ الإعداد من جديد."
    }

    private func jsonConfig(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// حقول موصل جاهزة للصق حقلاً حقلاً حيث واجهة النموذج حقول لا ملف.
    private func connectorFieldsText(modelName: String) -> String {
        """
        CivilBoard MCP — إعداد \(modelName)
        Name: CivilBoard
        MCP Server URL: \(effectiveAddress)
        Authentication: Bearer token (إن أتاح حسابك ترويسة Authorization)
        Authorization: Bearer \(server.token)
        \(cloudWarningLine)
        الربط يتم من حسابك في موقع \(modelName)؛ التطبيق لا يربط تلقائياً. اترك التطبيق مفتوحاً في المقدمة والخادم يعمل.
        """
    }

    private func configText(for model: AIModelOption) -> String {
        switch model.id {
        case .muse:
            // معلومات الترحيل نفسها من الخادم، مع تنقية أي ادعاء ربط
            // تلقائي: الربط يبدأ بلصق عمر لها في محادثته من حسابه.
            return server.connectionInfo
                .replacingOccurrences(
                    of: "ربط تلقائي بلا نفق",
                    with: "ربط بالترحيل بلا نفق، يبدأ بلصقك هذه المعلومات في محادثة Muse من حسابك؛ التطبيق لا يربط تلقائياً")
                .replacingOccurrences(
                    of: "الربط التلقائي يعمل",
                    with: "الترحيل يعمل بعد لصقك هذه المعلومات")
        case .chatGPT:
            // واجهة موصلات ChatGPT حقول، لا تستورد JSON؛ فالإعداد
            // الجاهز بطاقة حقول تُنسخ قيمها إلى مواضعها.
            return connectorFieldsText(modelName: "ChatGPT")
        case .gemini:
            // صيغة Gemini CLI (settings.json): httpUrl + headers.
            // موقع Gemini نفسه قد لا يعرض موصلات MCP مخصصة أصلاً.
            return jsonConfig([
                "mcpServers": [
                    "civilboard": [
                        "httpUrl": effectiveAddress,
                        "headers": ["Authorization": "Bearer \(server.token)"]
                    ]
                ]
            ])
        case .claude:
            // صيغة Claude Code / ملفات mcpServers: type http + url.
            // موصل claude.ai على الويب حقول، وإعداده زر ثانٍ أدناه.
            return jsonConfig([
                "mcpServers": [
                    "civilboard": [
                        "type": "http",
                        "url": effectiveAddress,
                        "headers": ["Authorization": "Bearer \(server.token)"]
                    ]
                ]
            ])
        case .generic:
            return jsonConfig([
                "mcpServers": [
                    "civilboard": [
                        "type": "http",
                        "url": effectiveAddress,
                        "headers": ["Authorization": "Bearer \(server.token)"]
                    ]
                ]
            ])
        }
    }

    /// إعداد ثانٍ حيث للنموذج واجهتان: Claude على الويب حقول موصل،
    /// بينما إعداده الأساسي أعلاه JSON لعملائه المحليين.
    private func secondaryConfig(for model: AIModelOption) -> (label: String, text: String)? {
        guard model.id == .claude else { return nil }
        return ("نسخ حقول موصل Claude على الويب",
                connectorFieldsText(modelName: "Claude"))
    }

    private func maskedConfigText(for model: AIModelOption) -> String {
        configText(for: model)
            .replacingOccurrences(of: server.token, with: "••••••••")
    }

    /// الخطوات منسوخة نصاً (بلا رمز الوصول) لحفظها أو نقلها لجهاز آخر.
    private func stepsText(for model: AIModelOption) -> String {
        let numbered = model.steps.enumerated()
            .map { "\($0.offset + 1). \($0.element)" }
            .joined(separator: "\n")
        return """
        ربط \(model.name) بخادم MCP في CivilBoard
        العنوان المستخدم: \(effectiveAddress) (\(usesPublicAddress ? "HTTPS عام من نفقك" : "محلي، نفس الشبكة فقط"))
        \(numbered)
        صراحةً: الربط يتم من حسابك عند النموذج، والتطبيق لا يربط تلقائياً ولا يصنع نفقاً ولا رابط HTTPS عاماً وحده؛ الوصول السحابي يحتاج نفق HTTPS تنشئه بنفسك خارج التطبيق. اترك التطبيق مفتوحاً في المقدمة والخادم يعمل. هذه الخطوات بلا رمز الوصول؛ الإعداد الجاهز داخل التطبيق يحتويه فلا تشاركه مع غير النموذج الذي تربطه بنفسك.
        """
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

    static let all: [AIModelOption] = [
        AIModelOption(
            id: .muse,
            name: "Muse",
            tagline: "بالترحيل بعد لصقك الإعداد، بلا نفق",
            systemImage: "sparkles",
            tint: PagesTheme.accent,
            siteURL: nil,
            siteLabel: "فتح موقع Muse",
            steps: [
                "شغّل الخادم من البطاقة أعلاه واترك التطبيق مفتوحاً في المقدمة.",
                "انسخ «إعداد Muse الجاهز» والصقه بنفسك في محادثتك مع Muse في موقعه من حسابك (أول مرة فقط).",
                "بعد لصقك يصل Muse إلى أدوات التطبيق بالترحيل، ودردشتك معه من واجهته فقط؛ لا دردشة سريعة داخل التطبيق."
            ],
            note: "العنوان المحلي وحده لا يكفي Muse، ولا ربط تلقائياً: معلومات الترحيل في الإعداد الجاهز هي طريق ربطه بعد لصقك لها، ولا تشاركها مع غيره."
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
                "إن أردت وصول موقع ChatGPT السحابي فأنشئ نفق HTTPS بنفسك خارج التطبيق والصق رابطه في حقل النفق أعلاه أولاً؛ التطبيق لا يصنع النفق.",
                "افتح موقع ChatGPT وسجّل دخولك بحسابك، ومن الإعدادات ابحث عن «الموصلات» Connectors ثم إضافة موصل MCP مخصص (قد يتطلب وضع المطوّر أو خطة مؤهلة في حسابك).",
                "انسخ «إعداد ChatGPT الجاهز» والصق قيم حقوله في مواضعها: الاسم ورابط الخادم، وإن أتاح حسابك ترويسة Authorization فالصق قيمة Bearer كما هي."
            ],
            note: "موقع ChatGPT سحابي فلا يصل إلى عنوان شبكتك المحلي مباشرة: يحتاج رابط HTTPS عاماً (نفقاً تنشئه بنفسك). وإن لم يُتح حسابك مصادقة Bearer أصلاً فقد لا يكتمل الربط من الموقع رغم صحة الرابط؛ عندها جرّب عميل MCP محلياً بـ«رابط MCP عام»."
        ),
        AIModelOption(
            id: .gemini,
            name: "Gemini",
            tagline: "JSON لـ Gemini CLI، والموقع إن أتاح",
            systemImage: "wand.and.stars",
            tint: Color.indigo,
            siteURL: URL(string: "https://gemini.google.com"),
            siteLabel: "فتح موقع Gemini",
            steps: [
                "افتح موقع Gemini وسجّل دخولك بحسابك وابحث في الإعدادات عن الأدوات أو الموصلات MCP إن ظهرت في حسابك؛ ليست متاحة لكل الحسابات في الموقع.",
                "إن وجدتها فهي سحابية وتحتاج رابط HTTPS عاماً: أنشئ نفقاً بنفسك خارج التطبيق والصق رابطه في حقل النفق أعلاه، ثم الصق العنوان هناك.",
                "وإن لم تظهر، انسخ «إعداد Gemini الجاهز (JSON)» والصقه في ملف إعدادات Gemini CLI ‏(settings.json) على جهازك؛ عنوانه المحلي يعمل من نفس الشبكة."
            ],
            note: "لا ادعاء أن موقع Gemini يقبل موصل MCP مخصصاً لكل حساب؛ الإعداد الجاهز هنا بصيغة Gemini CLI حيث ينطبق JSON فعلاً."
        ),
        AIModelOption(
            id: .claude,
            name: "Claude",
            tagline: "موصل ويب من حسابك، أو JSON لعملائه",
            systemImage: "asterisk",
            tint: Color(red: 0.85, green: 0.47, blue: 0.34),
            siteURL: URL(string: "https://claude.ai"),
            siteLabel: "فتح موقع Claude",
            steps: [
                "للموقع: أنشئ نفق HTTPS بنفسك خارج التطبيق والصق رابطه في حقل النفق أعلاه، ثم افتح موقع Claude وسجّل دخولك بحسابك ومن الإعدادات ادخل «الموصلات» Connectors ثم إضافة موصل مخصص، وانسخ «حقول موصل Claude على الويب» والصق قيمها.",
                "لعميل محلي مثل Claude Code: انسخ «إعداد Claude الجاهز (JSON)» والصقه في ملف إعداد MCP عنده؛ العنوان المحلي يعمل من نفس الشبكة بلا نفق.",
                "اترك التطبيق مفتوحاً في المقدمة والخادم يعمل أثناء الاستخدام."
            ],
            note: "موقع Claude سحابي فلا يصل إلى عنوان شبكتك المحلي مباشرة: يحتاج رابط HTTPS عاماً (نفقاً تنشئه بنفسك). وإن لم يُتح حسابك مصادقة Bearer في موصل الويب فقد لا يكتمل الربط منه رغم صحة الرابط؛ JSON المحلي يعمل بترويسة Bearer كما هي."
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
                "انسخ «إعداد MCP العام الجاهز (JSON)» والصقه في ملف إعداد عميل MCP عندك؛ فيه العنوان وترويسة Authorization بقيمة Bearer ورمز الوصول جاهزة.",
                "إن كان عميلك حقولاً لا ملفاً، انسخ العنوان ورمز الوصول من البطاقة أعلاه والصقهما خادماً بعيداً (Streamable HTTP) مع ترويسة Authorization.",
                "اترك التطبيق مفتوحاً في المقدمة والخادم يعمل، أو امسح QR العنوان بجهاز آخر لنقل العنوان إليه."
            ],
            note: "العنوان المحلي يعمل من نفس الشبكة؛ من خارجها أو من موقع سحابي تحتاج رابط HTTPS عاماً (نفقاً تنشئه بنفسك خارج التطبيق) تلصقه في حقل النفق أعلاه فتُبنى الإعدادات عليه."
        )
    ]
}
