#if false
import SwiftUI
import UIKit

// MARK: - Keyboard UI (SwiftUI)
struct LegacyKeyboardView: View {
    @Binding var text: String
    var title: String = ""
    let onDone: () -> Void
    
    @State private var isArabic = true
    @State private var isShifted = false
    @State private var isNumbers = false
    
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button(action: onDone) { Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 20)).foregroundStyle(.primary).padding(8) }
                Spacer()
                if !title.isEmpty { Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary) }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.top, 8)
            
            if isNumbers { numbersLayout } else if isArabic { arabicLayout } else { englishLayout }
            bottomRow
        }
        .padding(8)
        .background(Color(uiColor: .systemGray4).ignoresSafeArea(edges: .bottom))
    }
    
    @ViewBuilder
    private var arabicLayout: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(["ض", "ص", "ث", "ق", "ف", "غ", "ع", "ه", "خ", "ح", "ج"], id: \.self) { key in
                    KeyButton(label: isShifted ? key : key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
            HStack(spacing: 6) {
                ForEach(["ش", "س", "ي", "ب", "ل", "ا", "ت", "ن", "م", "ك"], id: \.self) { key in
                    KeyButton(label: isShifted ? key : key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
            HStack(spacing: 6) {
                KeyButton(label: "shift", isSpecial: true, text: $text, key: "shift", onShift: { isShifted.toggle() })
                ForEach(["ظ", "ط", "ذ", "د", "ز", "ر", "و", "ة", "ى"], id: \.self) { key in
                    KeyButton(label: isShifted ? key : key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
                KeyButton(label: "delete", isSpecial: true, text: $text, key: "delete", onShift: { isShifted.toggle() })
            }
        }
    }
    
    @ViewBuilder
    private var englishLayout: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"], id: \.self) { key in
                    KeyButton(label: isShifted ? key.uppercased() : key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
            HStack(spacing: 6) {
                ForEach(["a", "s", "d", "f", "g", "h", "j", "k", "l"], id: \.self) { key in
                    KeyButton(label: isShifted ? key.uppercased() : key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
            HStack(spacing: 6) {
                KeyButton(label: "shift", isSpecial: true, text: $text, key: "shift", onShift: { isShifted.toggle() })
                ForEach(["z", "x", "c", "v", "b", "n", "m"], id: \.self) { key in
                    KeyButton(label: isShifted ? key.uppercased() : key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
                KeyButton(label: "delete", isSpecial: true, text: $text, key: "delete", onShift: { isShifted.toggle() })
            }
        }
    }
    
    @ViewBuilder
    private var numbersLayout: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], id: \.self) { key in
                    KeyButton(label: key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
            HStack(spacing: 6) {
                ForEach(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""], id: \.self) { key in
                    KeyButton(label: key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
            HStack(spacing: 6) {
                KeyButton(label: "delete", isSpecial: true, text: $text, key: "delete", onShift: { isShifted.toggle() })
                ForEach([".", ",", "?", "!", "'", "[", "]", "{", "}"], id: \.self) { key in
                    KeyButton(label: key, isSpecial: false, text: $text, key: key, onShift: { isShifted.toggle() })
                }
            }
        }
    }
    
    private var bottomRow: some View {
        HStack(spacing: 6) {
            Button { isNumbers.toggle() } label: { Text(isNumbers ? "ABC" : "123").font(.system(size: 16, weight: .medium)).frame(width: 60, height: 50).background(Color(uiColor: .systemGray5)).cornerRadius(6) }.buttonStyle(.plain)
            Button { isArabic.toggle() } label: { Image(systemName: "globe").font(.system(size: 20)).frame(width: 60, height: 50).background(Color(uiColor: .systemGray5)).cornerRadius(6) }.buttonStyle(.plain)
            Button { text.append(" ") } label: { Text(isArabic ? "مسافة" : "space").font(.system(size: 16)).frame(maxWidth: .infinity, minHeight: 50).background(Color(uiColor: .systemBackground)).cornerRadius(6).shadow(color: .black.opacity(0.1), radius: 1, y: 1) }.buttonStyle(.plain)
            Button { text.append("\n") } label: { Image(systemName: "return").font(.system(size: 18, weight: .medium)).frame(width: 80, height: 50).background(Color(uiColor: .systemGray5)).cornerRadius(6) }.buttonStyle(.plain)
        }
    }
}

struct KeyButton: View {
    let label: String; let isSpecial: Bool; @Binding var text: String; let key: String; let onShift: () -> Void
    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if key == "shift" { onShift() }
            else if key == "delete" { if !text.isEmpty { text.removeLast() } }
            else { text.append(label) }
        } label: {
            Text(label == "delete" ? "⌫" : label).font(.system(size: 22, weight: isSpecial ? .medium : .regular)).frame(minWidth: isSpecial ? 44 : 30, minHeight: 50).background(isSpecial ? Color(uiColor: .systemGray5) : Color(uiColor: .systemBackground)).cornerRadius(6).shadow(color: .black.opacity(0.1), radius: 1, y: 1).foregroundStyle(.primary)
        }.buttonStyle(.plain)
    }
}

#endif
