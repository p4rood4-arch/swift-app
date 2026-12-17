import UIKit

// MARK: - Files exporter (native Files picker — works on iPad without popover issues)

/// Export and share presenters; both anchor popovers for iPad.
@MainActor
enum FileExporter {
    
    /// Presents the native Files picker to export one or more items (files or folders).
    static func export(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            presentAlert("تعذّر العثور على الملف المطلوب للتصدير.")
            return
        }
        
        let picker = UIDocumentPickerViewController(forExporting: existing, asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.modalPresentationStyle = .formSheet
        present(picker)
    }
    
    static func export(_ url: URL) {
        export([url])
    }
    
    // MARK: - Present helpers
    
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let root = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController else {
            return nil
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
    
    private static func present(_ controller: UIViewController) {
        topViewController()?.present(controller, animated: true)
    }
    
    private static func presentAlert(_ message: String) {
        let alert = UIAlertController(title: "تنبيه", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "حسناً", style: .default))
        present(alert)
    }
}

// MARK: - Share sheet presenter (proper iPad popover)

@MainActor
enum ShareSheetPresenter {
    
    static func present(_ items: [Any]) {
        guard !items.isEmpty, let top = topViewController() else { return }
        
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        
        top.present(controller, animated: true)
    }
    
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let root = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController else {
            return nil
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
