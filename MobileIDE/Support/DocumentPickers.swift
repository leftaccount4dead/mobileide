import UIKit
import UniformTypeIdentifiers

/// Presents UIKit document pickers from the top-most view controller.
///
/// Putting a `UIDocumentPickerViewController` inside a SwiftUI `.sheet` is
/// fragile: a picker inside a sheet inside another sheet (the New Project flow)
/// can fail to appear at all. Presenting the picker directly on the active view
/// controller is the reliable path on iOS 16 and later.
@MainActor
enum DocumentPicker {
    private static var retainedDelegates: [PickerDelegate] = []

    /// Lets the user choose a folder anywhere in Files.
    static func pickFolder(completion: @escaping (URL?) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        present(picker, completion: completion)
    }

    /// Lets the user choose a ZIP archive, copied into app storage.
    static func pickArchive(completion: @escaping (URL?) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
        picker.allowsMultipleSelection = false
        present(picker, completion: completion)
    }

    private static func present(_ picker: UIDocumentPickerViewController, completion: @escaping (URL?) -> Void) {
        var host = topViewController()
        // A controller that is mid-dismissal cannot present; use its presenter.
        if host?.isBeingDismissed == true {
            host = host?.presentingViewController
        }
        guard let host else {
            completion(nil)
            return
        }
        let delegate = PickerDelegate { url in
            completion(url)
        }
        retainedDelegates.append(delegate)
        picker.delegate = delegate
        host.present(picker, animated: true)
    }

    fileprivate static func release(_ delegate: PickerDelegate) {
        retainedDelegates.removeAll { $0 === delegate }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first,
              let root = window.rootViewController else {
            return nil
        }
        var top = root
        // Walk to the deepest presented controller, guarding against cycles.
        for _ in 0..<20 {
            if let presented = top.presentedViewController, !presented.isBeingDismissed {
                top = presented
            } else if let navigation = top as? UINavigationController, let visible = navigation.visibleViewController {
                top = visible
            } else if let tabs = top as? UITabBarController, let selected = tabs.selectedViewController {
                top = selected
            } else if let split = top as? UISplitViewController, let last = split.viewControllers.last {
                top = last
            } else {
                break
            }
        }
        return top
    }

    @MainActor
    fileprivate final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        private let completion: (URL?) -> Void
        private var finished = false

        init(completion: @escaping (URL?) -> Void) {
            self.completion = completion
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(nil)
        }

        private func finish(_ url: URL?) {
            guard !finished else { return }
            finished = true
            DocumentPicker.release(self)
            completion(url)
        }
    }
}
