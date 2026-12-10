import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 导入

    /// 本地文件：支持一次选多个，交给和 Finder 拖放共用的批量导入逻辑。
    func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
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
                    suggestedTitle: nil
                )
                imported.append(video.title)
            } catch {
                failed += 1
            }
        }
        reportImport(imported: imported, failed: failed)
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
