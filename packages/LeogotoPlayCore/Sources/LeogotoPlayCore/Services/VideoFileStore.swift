import Foundation

/// 视频库文件系统：负责视频文件、缩略图、library.json 的物理存取。
///
/// 根目录按平台选择：
/// - iOS：`Documents/LeoCool`（可从「文件」App 访问）
/// - macOS：`Application Support/LeoCool`（不污染用户的文稿目录）
/// 视频库的落盘布局。
public enum LibraryLayout: Sendable {
    /// 老布局：视频全在 `LeoCool/Media` 下平铺，靠 `library.json` 索引定位
    case flatMedia
    /// 「文档即库」（iOS 默认）：视频库的根就是沙盒 `Documents`，
    /// 文件夹是真实目录、视频是真实文件，用爱思助手 / 文件 App 打开 Documents 就能看到同样的结构
    case documentMirror
}

public struct VideoFileStore {
    public static let shared = VideoFileStore()

    public let root: URL
    /// 落盘布局。注入了自定义 root（自动化测试）或改了测试根目录时一律走老布局，
    /// 免得测试把整个临时目录当成视频库扫一遍。
    public let layout: LibraryLayout
    public let mediaDirectory: URL
    public let thumbnailDirectory: URL
    /// 草稿专用媒体目录：相册临时视频进剪辑后落在这里，不进视频库（V2.0.x 最近编辑修复）。
    public let draftDirectory: URL
    public let libraryFileURL: URL

    /// 传入 root 可自定义存储位置（测试或迁移时用）。
    /// 自动化测试可用环境变量 `LEOGOTO_TEST_LIBRARY_ROOT` 指向临时目录，
    /// 避免读写真实视频库、污染用户数据。
    public init(root: URL? = nil, layout: LibraryLayout? = nil) {
        let resolvedRoot: URL
        let customRoot = root != nil
        let testRoot = ProcessInfo.processInfo.environment["LEOGOTO_TEST_LIBRARY_ROOT"] ?? ""
        if let root {
            resolvedRoot = root
        } else if !testRoot.isEmpty {
            resolvedRoot = URL(fileURLWithPath: testRoot, isDirectory: true)
        } else {
            resolvedRoot = Self.defaultRoot()
        }
        self.root = resolvedRoot
        self.layout = layout ?? ((customRoot || !testRoot.isEmpty) ? .flatMedia : Self.defaultLayout())
        mediaDirectory = resolvedRoot.appendingPathComponent("Media", isDirectory: true)
        thumbnailDirectory = resolvedRoot.appendingPathComponent("Thumbnails", isDirectory: true)
        draftDirectory = resolvedRoot.appendingPathComponent("Drafts", isDirectory: true)
        libraryFileURL = resolvedRoot.appendingPathComponent("library.json")
        ensureDirectories()
    }

    static func defaultLayout() -> LibraryLayout {
        #if os(iOS)
        return .documentMirror
        #else
        return .flatMedia
        #endif
    }

    /// 「文档即库」布局下视频库的根：沙盒 Documents 本身。
    public var libraryRoot: URL {
        layout == .documentMirror ? root.deletingLastPathComponent() : mediaDirectory
    }

    public var usesDocumentLibrary: Bool { layout == .documentMirror }

    /// 把相对路径（`旅行/日本/a.mp4`）拼成库根下的绝对路径。
    public func libraryFileURL(relativePath: String) -> URL {
        guard !relativePath.isEmpty else { return libraryRoot }
        return relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .reduce(libraryRoot) { $0.appendingPathComponent(String($1)) }
    }

    public static func defaultRoot() -> URL {
        let fm = FileManager.default
        #if os(macOS)
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #else
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        let target = base.appendingPathComponent("LeoCool", isDirectory: true)
        // V6.3.3 改名：老目录（LeogotoPlay）整包搬一次，新目录已在就跳过
        let legacy = base.appendingPathComponent("LeogotoPlay", isDirectory: true)
        if !fm.fileExists(atPath: target.path), fm.fileExists(atPath: legacy.path) {
            try? fm.moveItem(at: legacy, to: target)
        }
        return target
    }

    public func ensureDirectories() {
        let fm = FileManager.default
        for dir in [root, mediaDirectory, thumbnailDirectory, draftDirectory] where !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public func videoURL(for fileName: String) -> URL {
        mediaDirectory.appendingPathComponent(fileName)
    }

    public func thumbnailURL(named name: String) -> URL {
        thumbnailDirectory.appendingPathComponent(name)
    }

    /// 把外部临时文件复制进沙盒视频库。
    public func copyVideo(from sourceURL: URL, to fileName: String) throws {
        let destination = videoURL(for: fileName)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: sourceURL, to: destination)
    }

    /// V6.15：把「本 App 自己生成的一次性导入文件」收进视频库。
    /// 相册 / 文件导入会先落到 `tmp/import-UUID.ext`，再复制进 Media —— 几百 MB 的片要整份拷两遍，
    /// 大文件导入时明显卡一下。这类文件用 moveItem 直接收编（同盘 O(1)），调用方之后的
    /// cleanTemporaryFile 自然空跑；其它来源（文件 App 原件、导出成片）仍走 copy，绝不改动用户原文件。
    public func adoptVideo(from sourceURL: URL, to fileName: String) throws {
        let destination = videoURL(for: fileName)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        let tmpRoot = fm.temporaryDirectory.standardizedFileURL.path
        let sourcePath = sourceURL.standardizedFileURL.path
        let isOwnTemporary = sourcePath.hasPrefix(tmpRoot + "/")
            && sourceURL.lastPathComponent.hasPrefix("import-")
        if isOwnTemporary {
            try fm.moveItem(at: sourceURL, to: destination)
        } else {
            try fm.copyItem(at: sourceURL, to: destination)
        }
    }

    /// 把用户放在沙盒文档目录里的视频「搬进」Media（外部文件收编用）。
    /// 同盘 move 是 O(1)、不多占空间；跨卷或权限原因搬不动时退回「拷贝 + 删源」，
    /// 两条路都不成功就抛错，绝不留下半个文件。
    public func moveVideo(from sourceURL: URL, to fileName: String) throws {
        let destination = videoURL(for: fileName)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        do {
            try fm.moveItem(at: sourceURL, to: destination)
        } catch {
            try fm.copyItem(at: sourceURL, to: destination)
            try? fm.removeItem(at: sourceURL)
        }
    }

    public func fileSize(of fileName: String) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: videoURL(for: fileName).path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    public func deleteVideo(named fileName: String) {
        try? FileManager.default.removeItem(at: videoURL(for: fileName))
    }

    public func deleteThumbnail(named name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: thumbnailURL(named: name))
    }

    // MARK: - 草稿媒体（相册来源的剪辑草稿，独立于视频库）

    public func draftVideoURL(for fileName: String) -> URL {
        draftDirectory.appendingPathComponent(fileName)
    }

    /// 把相册来源的临时视频复制到草稿目录，返回落盘后的文件名。
    /// 幂等：目标副本已存在且源临时文件已被清理时直接复用，绝不「先删后复制」——
    /// saveDraft 会被关闭按钮 / onDisappear / 切后台多处重入，一旦某次在临时文件
    /// 删除之后调用，旧逻辑会删掉好副本又复制失败，草稿就变成「找不到源视频」。
    public func persistDraftVideo(from sourceURL: URL, fileName: String) throws -> String {
        try ensureDirectories()
        let destination = draftVideoURL(for: fileName)
        let fm = FileManager.default
        let sourceAlive = fm.fileExists(atPath: sourceURL.path)
        if fm.fileExists(atPath: destination.path) {
            // 副本已在：源没了就复用副本（不删），源还在才原子替换
            if !sourceAlive { return fileName }
            try fm.removeItem(at: destination)
        }
        guard sourceAlive else { throw VideoImportError.missingFile }
        try fm.copyItem(at: sourceURL, to: destination)
        return fileName
    }

    public func deleteDraftVideo(named fileName: String?) {
        guard let fileName else { return }
        try? FileManager.default.removeItem(at: draftVideoURL(for: fileName))
    }

    /// 素材目录总占用。
    public func mediaSize() -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: mediaDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return urls.reduce(into: Int64(0)) { result, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            result += Int64(values?.fileSize ?? 0)
        }
    }

    public func clearThumbnailCache() {
        try? FileManager.default.removeItem(at: thumbnailDirectory)
        try? FileManager.default.createDirectory(at: thumbnailDirectory, withIntermediateDirectories: true)
    }

    /// 生成安全的文件名。
    public func makeFileName(fileExtension: String) -> String {
        let ext = fileExtension.isEmpty ? "mp4" : fileExtension.lowercased()
        return "\(UUID().uuidString).\(ext)"
    }
}
