import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 导入

    /// 本地文件：支持一次选多个，交给和 Finder 拖放共用的批量导入逻辑。
    func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        pinLibrarySelection()
        await importDroppedFiles(urls, into: openFolderID)
    }

    /// 相册：支持一次选多个，逐个转存并导入；结束时只弹一条汇总提示。
    func importPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        isImporting = true
        defer {
            isImporting = false
            photoPickerItems = []
        }
        var imported: [String] = []
        var failed = 0
        for item in items {
            do {
                let temp = try await VideoImporter.prepare(from: item)
                defer { VideoImporter.cleanTemporaryFile(at: temp) }
                let video = try await library.importVideo(
                    fromTempURL: temp,
                    source: .photos,
                    folderID: openFolderID,
                    suggestedTitle: Self.photoTitle()
                )
                imported.append(video.title)
            } catch {
                failed += 1
            }
        }
        reportImport(imported: imported, failed: failed)
    }

    /// 相册拿到的临时文件名是系统给的资源标识（一长串数字），直接当标题用户没法认。
    /// 用「导入时刻」拼一个和相机胶卷观感一致的名字，语言无关。
    private static func photoTitle() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH.mm"
        return "IMG " + formatter.string(from: Date())
    }

    private func reportImport(imported: [String], failed: Int) {
        if failed == 0 {
            if let folderID = openFolderID, let folder = library.folder(with: folderID) {
                showToast(imported.count == 1
                          ? T("已导入「{1}」到「{2}」", imported[0], folder.name)
                          : T("已导入 {1} 个视频到「{2}」", imported.count, folder.name))
            } else {
                showToast(imported.count == 1 ? T("已导入「{1}」", imported[0])
                                              : T("已导入 {1} 个视频", imported.count))
            }
        } else if imported.isEmpty {
            toast = T("{1} 个视频导入失败", failed)
        } else {
            showToast(T("已导入 {1} 个视频，{2} 个失败", imported.count, failed))
        }
    }
}


extension MacLibraryView {
    /// 导入面板是模态的，关闭后键盘/焦点可能落到侧栏，把分区切走。
    /// 从视频库发起的导入，结束时应仍停在视频库。
    func pinLibrarySelection() {
        UserDefaults.standard.set(MacSection.library.rawValue, forKey: "tab.selected")
    }
}
