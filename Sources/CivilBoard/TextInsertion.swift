import UIKit

extension EditorSession {

    /// يدرج نصاً (من التعرف على خط اليد) في نص الصفحة عندما لا يكون الكيبورد مفتوحاً.
    /// الموضع بإحداثيات المنطقة القابلة للكتابة؛ يُحسب السطر ثم موضع الحرف ضمن السطر بنفس تنسيق الكتابة.
    func insertRecognizedText(_ value: String, at point: CGPoint, documentID: UUID, pageIndex: Int) {
        guard let di = documents.firstIndex(where: { $0.id == documentID }),
              documents[di].pages.indices.contains(pageIndex) else { return }
        let page = documents[di].pages[pageIndex]
        let writable = PageMetrics.writableRect(for: page.pageSize, margins: page.margins)

        var texts = page.extras.texts
        let bodyIndex: Int
        if let found = texts.firstIndex(where: { $0.id == page.id }) {
            bodyIndex = found
            texts[found].setRect(writable)
        } else {
            let isArabic = UserDefaults.standard.object(forKey: "CivilBoard.KeyboardArabic") as? Bool ?? true
            texts.append(BoardText(id: page.id, text: "", rect: writable, languageCode: isArabic ? "ar" : "en-US", fontSize: PageMetrics.fontSize))
            bodyIndex = texts.count - 1
        }

        let body = texts[bodyIndex]
        let font: UIFont = body.font
        // تباعد/نقطة غير منتهية كانت تنهار في Int(...) هنا؛ التحويل
        // يبقى صامتاً بلا أي تنبيه كما طلب عمر.
        let spacing: CGFloat = BoardSafe.spacing(page.lineSpacing)
        let lineHeight: CGFloat = max(BoardSafe.fontSize(font.pointSize) * spacing, 1)
        let rawLastRow = writable.height / lineHeight
        let lastRow: Int = rawLastRow.isFinite
            ? min(max(Int(min(rawLastRow, 100_000)) - 1, 0), 100_000) : 0
        let safePointY = BoardSafe.coord(point.y, fallback: 0)
        let rawRow = floor(safePointY / lineHeight)
        let row: Int = rawRow.isFinite
            ? min(max(Int(min(max(rawRow, 0), CGFloat(lastRow))), 0), lastRow) : 0

        var current: String = body.text
        var padded: String = current
        if padded.isEmpty || padded.hasSuffix("\n") { padded.append(" ") }

        let storage = NSTextStorage(attributedString: TextFlow.attributed(padded, font: font, spacing: spacing, color: .black, arabic: body.isArabic))
        let container = NSTextContainer(size: CGSize(width: writable.width, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        let rawUsedRows = (layout.usedRect(for: container).height / lineHeight).rounded()
        let usedRows: Int = rawUsedRows.isFinite
            ? min(max(Int(min(rawUsedRows, 100_000)), 1), 100_000) : 1
        var index: Int
        if row >= usedRows {
            current.append(String(repeating: "\n", count: row - usedRows + 1))
            index = (current as NSString).length
        } else {
            var fraction: CGFloat = 0
            let probe = CGPoint(x: min(max(BoardSafe.coord(point.x, fallback: 0), 0), writable.width), y: (CGFloat(row) + 0.5) * lineHeight)
            index = layout.characterIndex(for: probe, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
            let source = current as NSString
            index = min(max(index, 0), source.length)
            if index < source.length, source.character(at: index) != 0x0A, fraction > 0.5 { index += 1 }
        }

        let source = current as NSString
        func isBreak(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x0A || unit == 0x09 || unit == 0xA0 }
        var insertion: String = value
        if index > 0, !isBreak(source.character(at: index - 1)) { insertion = " " + insertion }
        if index < source.length, !isBreak(source.character(at: index)) { insertion += " " }

        let result: String = source.replacingCharacters(in: NSRange(location: index, length: 0), with: insertion)
        var measured: String = result
        if measured.hasSuffix("\n") { measured.append(" ") }
        let styled = TextFlow.attributed(measured, font: font, spacing: spacing, color: .clear, arabic: body.isArabic)
        let height = styled.boundingRect(with: CGSize(width: writable.width, height: CGFloat.greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height
        // سماح بسطر واحد فوق الحد: الكتابة على آخر سطر قد تتجاوز
        // القياس بتقريب بسيط، ورفضها هنا يضيّع النص بعد حذف حبره.
        guard height.isFinite,
              height <= writable.height.rounded(.up) + lineHeight else { return }

        texts[bodyIndex].text = result
        documents[di].pages[pageIndex].extras.texts = texts
        documents[di].modifiedAt = Date()
        scheduleSave()
    }
}
