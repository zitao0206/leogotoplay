import Photos
import SwiftUI
import UIKit
import LeogotoPlayCore

/// 长按菜单里的「保存」二级菜单：本地（文件 App）与相册两个落点。
/// 相册只收图片 / 视频，音频条目上「保存到相册」保持可见但置灰。
struct MediaSaveMenu: View {
    let item: VideoItem
    /// 保存结果回传给页面顶部的 toast
    let report: (String) -> Void

    var body: some View {
        Menu {
            Button {
                MediaExportPresenter.shared.export(item.fileURL) { saved in
                    if saved { report(L("已保存到本地")) }
                }
            } label: {
                Label(L("保存到本地"), systemImage: "folder")
            }

            Button {
                Task {
                    do {
                        try await VideoExporter.saveToAlbum(item.fileURL)
                        report(L("已保存到相册"))
                    } catch {
                        report(error.localizedDescription)
                    }
                }
            } label: {
                Label(L("保存到相册"), systemImage: "photo")
            }
            .disabled(item.isAudio)
        } label: {
            Label(L("保存"), systemImage: "square.and.arrow.down")
        }
    }
}

/// 用系统文档选择器把库内文件导出到「文件」App / iCloud Drive。
/// UIDocumentPicker 需要 delegate 活到选择结束，所以用单例持有。
@MainActor
final class MediaExportPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = MediaExportPresenter()

    private var completion: ((Bool) -> Void)?

    func export(_ url: URL, completion: @escaping (Bool) -> Void) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            completion(false)
            return
        }
        self.completion = completion
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        // 长按菜单正在收起，等它消失再弹，否则 presentation 会撞上转场
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.topViewController()?.present(picker, animated: true)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        completion?(true)
        completion = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion?(false)
        completion = nil
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
