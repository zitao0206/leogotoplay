import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 导入

    func importFile(_ url: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let temp = try VideoImporter.prepare(from: url)
            try await importTemp(temp, source: .files, suggestedTitle: url.deletingPathExtension().lastPathComponent)
        } catch {
            library.lastErrorMessage = error.localizedDescription
            toast = error.localizedDescription
        }
    }

    func importPhoto(_ pickerItem: PhotosPickerItem) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let temp = try await VideoImporter.prepare(from: pickerItem)
            try await importTemp(temp, source: .photos, suggestedTitle: nil)
        } catch {
            toast = error.localizedDescription
        }
        photoPickerItem = nil
    }

    func importTemp(_ temp: URL, source: VideoSource, suggestedTitle: String?,
                    folderID: UUID? = nil, overrideFolder: Bool = false) async throws {
        let item = try await library.importVideo(
            fromTempURL: temp,
            source: source,
            folderID: overrideFolder ? folderID : openFolderID,
            suggestedTitle: suggestedTitle
        )
        VideoImporter.cleanTemporaryFile(at: temp)
        showToast(T("已导入「{1}」", item.title))
    }
}
