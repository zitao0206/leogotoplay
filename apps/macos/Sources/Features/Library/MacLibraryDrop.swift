import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore


/// 页面拖放只接收应用外拖进来的文件：Finder 文件拖到页面 / 文件夹行 → 导入到对应文件夹。
/// 应用内视频卡片不参与拖拽，避免被误拖出去或误移动。
/// 文件夹行和标题区不各自挂 onDrop——嵌套落点会互相抢，所以整页只有一个落点，
/// 由 `resolve` 按落点坐标判断落在哪一行。
struct MacLibraryDropDelegate: DropDelegate {
    /// 当前打开的文件夹（页面空白处的默认落点）
    let folderID: UUID?
    var isTargeted: Binding<Bool>?
    var hover: Binding<UUID?>?
    /// 按落点坐标判断落在哪一行文件夹；映射不到行返回 nil（根目录）
    let resolve: (CGPoint) -> UUID?
    let perform: ([NSItemProvider], UUID?) -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        isTargeted?.wrappedValue = true
        hover?.wrappedValue = resolve(info.location)
    }

    func dropExited(info: DropInfo) {
        isTargeted?.wrappedValue = false
        hover?.wrappedValue = nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let target = resolve(info.location)
        if hover?.wrappedValue != target { hover?.wrappedValue = target }
        // 从 Finder 拖进来是导入，永远报 copy，绝不让系统把原文件搬走。
        return DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted?.wrappedValue = false
        hover?.wrappedValue = nil
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        // 落在文件夹行 = 导入那一行；落在空白 / 标题处 = 导入当前打开的文件夹。
        return perform(providers, resolve(info.location) ?? folderID)
    }
}

extension MacLibraryView {
    // MARK: - 接收拖放

    /// SwiftUI 侧（页面空白区 / 标题）交过来的拖拽内容：只处理应用外的文件 URL。
    func acceptLibraryDrop(_ providers: [NSItemProvider], into folderID: UUID?) -> Bool {
        guard !providers.isEmpty else { return false }
        for provider in providers where provider.hasFileURLType {
            provider.loadObject(ofClass: NSURL.self) { object, _ in
                guard let url = object as? URL else { return }
                Task { @MainActor in await importDroppedFiles([url], into: folderID) }
            }
        }
        return true
    }

    /// Finder 拖进来的视频 / 音频：逐个导入到落点文件夹（沙盒里要先拿临时访问权）
    func importDroppedFiles(_ urls: [URL], into folderID: UUID?) async {
        let videoURLs = urls.filter { Self.isSupportedMediaFile($0) }
        guard !videoURLs.isEmpty else {
            toast = T("这些文件不是视频或音频，没能导入")
            return
        }
        pinLibrarySelection()
        isImporting = true
        defer { isImporting = false }
        var imported: [String] = []
        var failed: [String] = []
        for url in videoURLs {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let temp = try VideoImporter.prepare(from: url)
                defer { VideoImporter.cleanTemporaryFile(at: temp) }
                let item = try await library.importVideo(
                    fromTempURL: temp,
                    source: .files,
                    folderID: folderID,
                    suggestedTitle: url.deletingPathExtension().lastPathComponent
                )
                imported.append(item.title)
            } catch {
                failed.append(url.lastPathComponent)
            }
        }
        selectedVideoIDs.removeAll()
        if failed.isEmpty {
            if let folderID, let folder = library.folder(with: folderID) {
                showToast(imported.count == 1
                          ? T("已导入「{1}」到「{2}」", imported[0], folder.name)
                          : T("已导入 {1} 个视频到「{2}」", imported.count, folder.name))
            } else {
                showToast(imported.count == 1 ? T("已导入「{1}」", imported[0])
                                              : T("已导入 {1} 个视频", imported.count))
            }
        } else if imported.isEmpty {
            toast = T("导入失败：{1}", failed.joined(separator: "、"))
        } else {
            showToast(T("已导入 {1} 个视频，{2} 个失败", imported.count, failed.count))
        }
    }

    /// 库能收的文件：视频 + 音频（MP3 等只能播放，不能进剪辑页）
    static func isSupportedMediaFile(_ url: URL) -> Bool {
        if VideoItem.isAudioFileName(url.lastPathComponent) { return true }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audio)
    }
}

private extension NSItemProvider {
    var hasFileURLType: Bool {
        registeredTypeIdentifiers.contains { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .fileURL)
        }
    }

    var hasPlainTextType: Bool {
        registeredTypeIdentifiers.contains { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .text)
        }
    }
}
