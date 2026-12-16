import SwiftUI
import UIKit

// MARK: - Custom TextField & TextView

struct CustomUITextField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var font: UIFont = .systemFont(ofSize: 16)
    var alignment: NSTextAlignment = .right
    
    func makeUIView(context: Context) -> UITextField {
        let tf = UITextField()
        tf.inputView = UIView()
        tf.inputAccessoryView = UIView()
        tf.delegate = context.coordinator
        tf.font = font
        tf.textAlignment = alignment
        tf.placeholder = placeholder
        tf.backgroundColor = .clear
        return tf
    }
    
    func updateUIView(_ uiView: UITextField, context: Context) {
        if uiView.text != text { uiView.text = text }
    }
    
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    
    class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CustomUITextField
        init(_ parent: CustomUITextField) { self.parent = parent }
        func textFieldDidChangeSelection(_ textField: UITextField) { parent.text = textField.text ?? "" }
    }
}

struct CustomUITextView: UIViewRepresentable {
    @Binding var text: String
    var font: UIFont = .systemFont(ofSize: 16)
    var alignment: NSTextAlignment = .right
    var isFirstResponder: Bool = false
    var lineSpacing: CGFloat = 1.5
    var passPencil: Bool = false
    var onBlankLongPress: ((CGPoint) -> Void)? = nil
    var styleRuns: [TextStyleRun] = []
    var onStyleRunsChange: (([TextStyleRun]) -> Void)? = nil
    var onAlignmentChange: ((NSTextAlignment) -> Void)? = nil
    @AppStorage("CivilBoard.KeyboardArabic") private var keyboardArabic = true
    
    private static func direction(for alignment: NSTextAlignment) -> UISemanticContentAttribute {
        if alignment == NSTextAlignment.right { return .forceRightToLeft }
        return .forceLeftToRight
    }
    
    func makeUIView(context: Context) -> CustomTextView {
        let tv = CustomTextView()
        tv.inputView = UIView() // إخفاء كيبورد النظام
        tv.inputAccessoryView = UIView()
        tv.delegate = context.coordinator
        tv.addGestureRecognizer(UITapGestureRecognizer(target: tv, action: #selector(CustomTextView.handleLineTap)))
        tv.installSelectionGestures()
        tv.installCaretPan()
        // الصفحة وحدها تتمرّر؛ ممنوع تحريك النص أو سحبه داخل الحقل.
        tv.isScrollEnabled = false
        tv.showsVerticalScrollIndicator = false
        tv.showsHorizontalScrollIndicator = false
        tv.textDragInteraction?.isEnabled = false
        tv.font = font
        tv.textAlignment = alignment
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.semanticContentAttribute = Self.direction(for: alignment)
        tv.onTextChange = { newText in if text != newText { text = newText } }
        tv.styleRuns = styleRuns
        tv.onStyleRunsChange = onStyleRunsChange
        tv.paragraphAlignment = alignment
        tv.onAlignmentChange = onAlignmentChange
        return tv
    }
    
    func updateUIView(_ uiView: CustomTextView, context: Context) {
        if uiView.text != text { uiView.text = text }
        if uiView.textAlignment != alignment {
            uiView.textAlignment = alignment
            uiView.semanticContentAttribute = Self.direction(for: alignment)
        }
        uiView.passPencil = passPencil
        uiView.onBlankLongPress = onBlankLongPress
        uiView.onStyleRunsChange = onStyleRunsChange
        uiView.onAlignmentChange = onAlignmentChange
        if uiView.paragraphAlignment != alignment { uiView.paragraphAlignment = alignment; uiView.restyle() }
        if uiView.styleRuns != styleRuns { uiView.styleRuns = styleRuns }
        uiView.baseFont = font
        uiView.spacing = lineSpacing
        _ = keyboardArabic
        uiView.restyleIfNeeded()
        if isFirstResponder && !uiView.isFirstResponder && !CustomTextView.focusSuspended { _ = uiView.becomeFirstResponder() }
        else if !isFirstResponder && uiView.isFirstResponder { uiView.resignFirstResponder() }
    }
    
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    class Coordinator: NSObject, UITextViewDelegate {
        var parent: CustomUITextView
        init(_ parent: CustomUITextView) { self.parent = parent }
        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? CustomTextView)?.snapSelectionOutOfEquations()
            (textView as? CustomTextView)?.refreshTypingAttributes()
        }
        func textViewDidChange(_ textView: UITextView) {
            let current: String = textView.text ?? ""
            let previous: String = parent.text
            if current.elementsEqual(previous) { return }
            parent.text = current
        }
    }
}



extension BoardTextAlignment {
    init(nstextAlignment: NSTextAlignment) {
        switch nstextAlignment {
        case .left: self = .left
        case .center: self = .center
        case .right: self = .right
        case .justified: self = .justified
        default: self = .natural
        }
    }
}
