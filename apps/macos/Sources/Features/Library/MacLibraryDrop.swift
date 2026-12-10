import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore


/// 页面空白区的拖放：Finder 文件拖进来 → 导入到当前文件夹；
/// 库内视频拖到文件夹 → 复制一份进目标文件夹，原文件留在原处。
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
        return info.hasItemsConforming(to: [.text, .fileURL])
    }

    /// 拖拽源是库内卡片时带的私有类型：有它就知道这是 App 内复制，不是 Finder 导入。
    func isInternalLibraryDrag(_ providers: [NSItemProvider]) -> Bool {
        providers.contains {
            $0.registeredTypeIdentifiers.contains(LibraryDragPayload.pasteboardType.rawValue)
        }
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
        // 库外文件是「导入」，库内视频是「复制」，两者都报 copy：
        // 报 move 会让 Finder 把原文件从它自己的目录里搬走，等于用剪贴板换了一次导入，很吓人。
        return DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted?.wrappedValue = false
        hover?.wrappedValue = nil
        let providers = info.itemProviders(for: [.text, .fileURL])
        guard !providers.isEmpty else { return false }
        let landed = resolve(info.location)
        // 落在某一行文件夹 = 进那一行；落在标题 / 空白处 = 进当前打开的文件夹。
        let target: UUID? = landed ?? folderID
        return perform(providers, target)
    }
}

/// 库内拖拽的载荷：`lib:<uuid>|<uuid>|…`
enum LibraryDragPayload {
    static let prefix = "lib:"
    /// 只有 App 自己发出的库内拖拽才带这个类型，用来把「内部移动」和「Finder 导入」分开。
    static let pasteboardType = NSPasteboard.PasteboardType("com.leogotocool.librarydrag")

    static func make(_ ids: [UUID]) -> String {
        prefix + ids.map(\.uuidString).joined(separator: "|")
    }

    static func parse(_ raw: String) -> [UUID] {
        guard raw.hasPrefix(prefix) else { return [] }
        return raw.dropFirst(prefix.count)
            .split(separator: "|")
            .compactMap { UUID(uuidString: String($0)) }
    }
}

extension MacLibraryView {
    // MARK: - 接收拖放

    /// SwiftUI 侧（页面空白区 / 标题）交过来的拖拽内容
    func acceptLibraryDrop(_ providers: [NSItemProvider], into folderID: UUID?) -> Bool {
        guard !providers.isEmpty else { return false }
        for provider in providers {
            if provider.registeredTypeIdentifiers.contains(LibraryDragPayload.pasteboardType.rawValue) {
                // 库内卡片：文件 URL 只是给 Finder 复制用的，页面只处理文本载荷的复制。
                if provider.hasPlainTextType {
                    provider.loadObject(ofClass: NSString.self) { object, _ in
                        guard let text = object as? NSString else { return }
                        Task { @MainActor in
                            await copyDroppedVideos(LibraryDragPayload.parse(text as String), into: folderID)
                        }
                    }
                }
            } else if provider.hasFileURLType {
                provider.loadObject(ofClass: NSURL.self) { object, _ in
                    guard let url = object as? URL else { return }
                    Task { @MainActor in await importDroppedFiles([url], into: folderID) }
                }
            } else if provider.hasPlainTextType {
                provider.loadObject(ofClass: NSString.self) { object, _ in
                    guard let text = object as? NSString else { return }
                    Task { @MainActor in
                        await copyDroppedVideos(LibraryDragPayload.parse(text as String), into: folderID)
                    }
                }
            }
        }
        return true
    }

    /// 库内视频拖到文件夹：真的复制文件到目标文件夹，原视频保持不动。
    func copyDroppedVideos(_ ids: [UUID], into folderID: UUID?) async {
        let targets = ids.filter { id in
            library.videos.contains(where: { $0.id == id })
        }
        guard !targets.isEmpty else {
            selectedVideoIDs.removeAll()
            return
        }
        isImporting = true
        defer { isImporting = false }
        var copied = 0
        var failed = 0
        for id in targets {
            do {
                try await library.duplicateVideo(id, to: folderID)
                copied += 1
            } catch {
                failed += 1
            }
        }
        selectedVideoIDs.removeAll()
        let targetName = folderID.flatMap { library.folder(with: $0)?.name } ?? T("根目录")
        if failed > 0 {
            showToast(T("已复制 {1} 个视频到「{2}」，{3} 个失败", copied, targetName, failed))
        } else if copied > 0 {
            showToast(T("已复制 {1} 个视频到「{2}」", copied, targetName))
        }
    }

    /// Finder 拖进来的视频 / 音频：逐个导入到落点文件夹（沙盒里要先拿临时访问权）
    func importDroppedFiles(_ urls: [URL], into folderID: UUID?) async {
        let videoURLs = urls.filter { Self.isSupportedMediaFile($0) }
        guard !videoURLs.isEmpty else {
            toast = T("这些文件不是视频或音频，没能导入")
            return
        }
        isImporting = true
        defer { isImporting = false }
        var imported: [String] = []
        var failed: [String] = []
        for url in videoURLs {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let temp = try VideoImporter.prepare(from: url)
                let item = try await library.importVideo(
                    fromTempURL: temp,
                    source: .files,
                    folderID: folderID,
                    suggestedTitle: url.deletingPathExtension().lastPathComponent
                )
                VideoImporter.cleanTemporaryFile(at: temp)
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
