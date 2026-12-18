import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 用系统「文件」浏览器直接打开某个目录，让用户看见发送池落在哪。
///
/// iPhone 没有 Finder，App 也不该自己造一个文件管理器；直接借系统 picker，
/// 从 `Documents/LeoDrop/Share` 起浏览，路径与「文件 → 我的 iPhone」完全一致。
struct DropFolderBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.directoryURL = url
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            controller.dismiss(animated: true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            controller.dismiss(animated: true)
        }
    }
}
