// CI retry after macOS runner acquisition failure; documentation only, no code change.
import UIKit

extension EditorSession {

    /// يدرج نصاً محوَّلاً من خط اليد في صندوق نص مستقل مثبت عند موضع
    /// حبره بالضبط، لا داخل نص جسم الصفحة أبداً.
    ///
    /// سبب القفز القديم: الإدراج داخل نص الجسم كان يخضع النص المحوَّل
    /// لمحاذاة فقرة الجسم واتجاهها وإعادة تدفقها، فكلمة إنجليزية
    /// مكتوبة يساراً تظهر عند الهامش الأيمن، وكلمة وسط جملة عربية
    /// يعاد ترتيبها بيدي (bidi) فتنقلب مواقع الكلمات. الصندوق
    /// المستقل بعرض الكلمة المقاس نفسه لا يعرف هامشاً ينجذب إليه ولا
    /// نصاً حوله يعيد ترتيبه.
    ///
    /// عقد النقطة: `point` بإحداثيات المنطقة القابلة للكتابة (يطرح
    /// المستدعي أصلها)، وx هي حافة الحبر البادئة بالضبط (يسار الحبر
    /// للإنجليزي فيمتد النص يميناً منها، ويمين الحبر للعربي فيمتد
    /// يساراً منها)، وy هي خط أساس الحبر فيجلس النص على خط الأساس
    /// نفسه بلا قفز لسطر مجاور. الاتجاه يُحسم من أول حرف قوي في النص
    /// المحوَّل وحده، لا من لغة الصفحة.
    func insertRecognizedText(_ value: String, at point: CGPoint, documentID: UUID, pageIndex: Int) {
        let clean = value
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !clean.isEmpty,
              let di = documents.firstIndex(where: { $0.id == documentID }),
              documents[di].pages.indices.contains(pageIndex) else { return }
        let page = documents[di].pages[pageIndex]
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)
        let pageRect = page.pageSize.rect

        // أسلوب النص المحوَّل يتبع نص الجسم إن وُجد (حجم/خط)، لكن
        // الصندوق والاتجاه والمحاذاة مستقلة تماماً عنه.
        let body = page.extras.texts.first { $0.id == page.id }
        let fontSize = body?.fontSize ?? PageMetrics.fontSize
        let font = body?.font ?? TextFlow.appleFont(size: fontSize)
        let spacing = BoardSafe.spacing(page.lineSpacing)
        let lineHeight = max(BoardSafe.fontSize(font.pointSize) * spacing, 1)

        let arabic = TextFlow.isRightToLeft(clean)
            ?? (body?.isArabic
                ?? (UserDefaults.standard.object(forKey: "CivilBoard.KeyboardArabic") as? Bool ?? true))

        // حافة الحبر وخط أساسه بإحداثيات الصفحة. الحبر مسموح خارج
        // الهامش، فالقيد الوحيد حدود الورقة نفسها.
        let anchorX = min(max(writable.minX + BoardSafe.coord(point.x, fallback: 0),
                              pageRect.minX), pageRect.maxX)
        let baselineY = min(max(writable.minY + BoardSafe.coord(point.y, fallback: 0),
                                pageRect.minY), pageRect.maxY)
        // رسم BoardText يزيح الصندوق بمقدار baselineShift ثم يرسم
        // سطراً بارتفاع lineHeight خط أساسه قرب قاعه؛ عكس ذلك يضع
        // خط أساس النص على خط أساس الحبر نفسه.
        let boxY = baselineY - lineHeight
            - TextFlow.baselineShift(font: font, spacing: spacing)

        var texts = page.extras.texts

        // كلمة تالية على السطر نفسه وبالاتجاه نفسه تُلحق بصندوق
        // الكلمة السابقة المحوَّلة بدل صندوق جديد لكل كلمة، مع تثبيت
        // حافة البدء فلا يتحرك ما كُتب قبلها أبداً. الفجوة الضيقة
        // جداً تعني أن الكلمة الواحدة انقسمت تحويلاً (Khai ثم ry)
        // فتُوصَل بلا مسافة، والأوسع كلمة جديدة بمسافة واحدة.
        if let index = mergeCandidateIndex(in: texts, pageID: page.id, arabic: arabic,
                                           anchorX: anchorX, baselineY: baselineY,
                                           lineHeight: lineHeight, fontSize: fontSize) {
            var box = texts[index]
            let gap = arabic ? box.rect.minX - anchorX : anchorX - box.rect.maxX
            let joined = gap < fontSize * 0.9 ? box.text + clean : box.text + " " + clean
            let available = arabic ? box.rect.maxX - pageRect.minX
                                   : pageRect.maxX - box.rect.minX
            let measured = TextFlow.measuredSize(joined, font: box.font, spacing: spacing,
                                                 arabic: arabic, maxWidth: available)
            let width = min(max(measured.width + 2, 8), max(available, 8))
            let height = max(measured.height, lineHeight)
            let x = arabic ? box.rect.maxX - width : box.rect.minX
            box.text = joined
            box.setRect(CGRect(x: x, y: box.rect.minY, width: width, height: height))
            texts[index] = box
            documents[di].pages[pageIndex].extras.texts = texts
            documents[di].modifiedAt = Date()
            scheduleSave()
            return
        }

        // عرض الصندوق = عرض الكلمة المقاس كما تُرسم، مقيداً بما تبقى
        // من الورقة في اتجاه الامتداد؛ الأطول يلتف داخل صندوقه نزولاً
        // ولا يُدفع أفقياً نحو أي هامش.
        let available = arabic ? anchorX - pageRect.minX : pageRect.maxX - anchorX
        let measured = TextFlow.measuredSize(clean, font: font, spacing: spacing,
                                             arabic: arabic, maxWidth: available)
        let width = min(max(measured.width + 2, 8), max(available, 8))
        let height = max(measured.height, lineHeight)
        var x = arabic ? anchorX - width : anchorX
        x = min(max(x, pageRect.minX), max(pageRect.maxX - width, pageRect.minX))
        let y = min(max(boxY, pageRect.minY), max(pageRect.maxY - height, pageRect.minY))

        texts.append(BoardText(
            text: clean,
            rect: CGRect(x: x, y: y, width: width, height: height),
            languageCode: arabic ? "ar" : "en-US",
            fontSize: fontSize,
            isBold: body?.isBold ?? false,
            isItalic: body?.isItalic ?? false,
            alignment: arabic ? .right : .left,
            forceRightToLeft: arabic,
            fontName: body?.fontName))
        documents[di].pages[pageIndex].extras.texts = texts
        documents[di].modifiedAt = Date()
        scheduleSave()
    }

    /// صندوق محوَّل سابق يصلح لإلحاق الكلمة الجديدة به: ليس نص
    /// الجسم، بالاتجاه نفسه وحجم الخط نفسه، على خط الأساس نفسه
    /// تقريباً، والكلمة الجديدة بعده في اتجاه الكتابة بفجوة معقولة.
    /// الأقرب أفقياً يفوز. أي شك يعني صندوقاً جديداً عند الحبر.
    private func mergeCandidateIndex(in texts: [BoardText], pageID: UUID, arabic: Bool,
                                     anchorX: CGFloat, baselineY: CGFloat,
                                     lineHeight: CGFloat, fontSize: CGFloat) -> Int? {
        var best: (index: Int, gap: CGFloat)?
        for (index, box) in texts.enumerated() {
            guard box.id != pageID,
                  box.isArabic == arabic,
                  abs(box.fontSize - fontSize) < 0.5,
                  box.rect.height <= lineHeight * 2.5,
                  !box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  box.text.unicodeScalars.contains(where: {
                      CharacterSet.alphanumerics.contains($0)
                  }) else { continue }
            // خط أساس الصندوق كما رُسم: قاعه تقريباً.
            guard abs(box.rect.maxY - baselineY) <= lineHeight * 0.6 else { continue }
            let gap = arabic ? box.rect.minX - anchorX : anchorX - box.rect.maxX
            guard gap >= -fontSize * 0.5, gap <= lineHeight * 2.5 else { continue }
            if best == nil || gap < best!.gap { best = (index, gap) }
        }
        return best?.index
    }
}
