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
    /// 用户内容（文件夹 / 视频）的根。文档布局下是沙盒 `Documents`，老布局下是 `Media`。
    public let libraryRoot: URL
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
        let resolvedLayout = layout ?? ((customRoot || !testRoot.isEmpty) ? .flatMedia : Self.defaultLayout())
        self.root = resolvedRoot
        self.layout = resolvedLayout
        mediaDirectory = Self.resolveMediaDirectory(root: resolvedRoot, layout: resolvedLayout,
                                                    customRoot: customRoot || !testRoot.isEmpty)
        thumbnailDirectory = resolvedRoot.appendingPathComponent("Thumbnails", isDirectory: true)
        draftDirectory = resolvedRoot.appendingPathComponent("Drafts", isDirectory: true)
        libraryFileURL = resolvedRoot.appendingPathComponent("library.json")
        if customRoot {
            // 测试 / 迁移注入的根：库根就是它的上一级，行为与改造前一致
            libraryRoot = resolvedLayout == .documentMirror
                ? resolvedRoot.deletingLastPathComponent()
                : resolvedRoot.appendingPathComponent("Media", isDirectory: true)
        } else if resolvedLayout == .documentMirror {
            libraryRoot = Self.documentsDirectory()
        } else {
            libraryRoot = mediaDirectory
        }
        if !customRoot {
            // V6.18：内部数据（索引 / 封面 / 草稿 / 缩略图）搬出 Documents，
            // 「文件」App 和爱思助手就只看到用户的文件夹和视频
            relocateLegacyInternalDirectory()
        }
        ensureDirectories()
    }

    static func defaultLayout() -> LibraryLayout {
        #if os(iOS)
        return .documentMirror
        #else
        return .flatMedia
        #endif
    }


    public var usesDocumentLibrary: Bool { layout == .documentMirror }

    /// 把相对路径（`旅行/日本/a.mp4`）拼成库根下的绝对路径。
    public func libraryFileURL(relativePath: String) -> URL {
        guard !relativePath.isEmpty else { return libraryRoot }
        return relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .reduce(libraryRoot) { $0.appendingPathComponent(String($1)) }
    }

    /// 沙盒 `Documents`：用户可见，只放文件夹和视频。
    public static func documentsDirectory() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    public static func defaultRoot() -> URL {
        let fm = FileManager.default
        // V6.18：内部数据统一放 Application Support，两个平台一致；
        // iOS 的 Documents 留给用户内容（文件 App / 爱思助手可见）
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let target = base.appendingPathComponent("LeoCool", isDirectory: true)
        // V6.3.3 改名：老目录（LeogotoPlay）整包搬一次，新目录已在就跳过
        let legacy = base.appendingPathComponent("LeogotoPlay", isDirectory: true)
        if !fm.fileExists(atPath: target.path), fm.fileExists(atPath: legacy.path) {
            try? fm.moveItem(at: legacy, to: target)
        }
        return target
    }

    /// 视频文件放在哪。
    /// macOS：视频放应用沙盒内的 `Data/Media/Library`
    /// （`~/Library/Containers/com.leogotocool.app/Data/Media/Library`），
    /// 索引 / 缩略图 / 草稿仍留在 `Application Support/LeoCool`。
    /// 放在容器里就不需要任何目录授权，用户也碰不到、挪不走用户自己的资产；
    /// 界面只显示「应用内存储」，不再把 bundle id 这条长路径糊到用户脸上。
    /// iOS：沿用 Documents / Media 布局，不在这里判断。
    static func resolveMediaDirectory(root: URL, layout: LibraryLayout, customRoot: Bool) -> URL {
        #if os(macOS)
        if layout == .flatMedia, !customRoot {
            let storage = mediaStoreDirectory()
            let legacy = root.appendingPathComponent("Media", isDirectory: true)
            // 老目录还有东西没搬成功时返回老路径：宁可路径难看，也不能让视频库指到空目录
            if let leftover = migrateLegacyMedia(from: legacy, to: storage) { return leftover }
            // 过渡版本曾把视频放到 `~/Movies/LeoCool`，这里一次性收回容器
            let movies = realHomeDirectory()
                .appendingPathComponent("Movies", isDirectory: true)
                .appendingPathComponent("LeoCool", isDirectory: true)
            if let leftover = migrateLegacyMedia(from: movies, to: storage) { return leftover }
            return storage
        }
        #endif
        return root.appendingPathComponent("Media", isDirectory: true)
    }

    #if os(macOS)
    /// 真实用户 home。沙盒里 `NSHomeDirectory()` 是容器 `Data`，往上四级才回到 `/Users/<user>`；
    /// 过渡版本把视频放过 `~/Movies`，收回时需要真实路径。
    public static func realHomeDirectory() -> URL {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else { return home }
        return home.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 沙盒容器里的视频目录：`Data/Media/Library`。
    /// 沙盒里 `NSHomeDirectory()` 就是容器的 `Data`；非沙盒调试构建没有容器，
    /// 按 bundle id 拼到同一位置，保证开发与发布两条路径完全一致。
    static func mediaStoreDirectory() -> URL {
        let data: URL
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil {
            data = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        } else {
            let bundleID = Bundle.main.bundleIdentifier ?? "com.leogotocool.app"
            data = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Containers", isDirectory: true)
                .appendingPathComponent(bundleID, isDirectory: true)
                .appendingPathComponent("Data", isDirectory: true)
        }
        return data
            .appendingPathComponent("Media", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
    }

    /// 把容器里旧的 `Application Support/LeoCool/Media/*` 搬进 `Data/Media/Library`。
    /// 同卷是 rename，瞬时完成；跨卷时退化成复制 + 删源。
    /// - Returns: 还有文件留在老目录（搬失败）时返回老目录，否则 nil。
    static func migrateLegacyMedia(from legacy: URL, to storage: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacy.path),
              let names = try? fm.contentsOfDirectory(atPath: legacy.path)
        else { return nil }
        let files = names.filter { !$0.hasPrefix(".") }
        guard !files.isEmpty else {
            try? fm.removeItem(at: legacy)
            return nil
        }
        try? fm.createDirectory(at: storage, withIntermediateDirectories: true)
        var movedAll = true
        for name in files {
            let source = legacy.appendingPathComponent(name)
            let target = storage.appendingPathComponent(name)
            guard !fm.fileExists(atPath: target.path) else { continue }
            do {
                try fm.moveItem(at: source, to: target)
            } catch {
                do {
                    try fm.copyItem(at: source, to: target)
                    try fm.removeItem(at: source)
                } catch {
                    movedAll = false
                }
            }
        }
        guard movedAll else { return legacy }
        try? fm.removeItem(at: legacy)
        return nil
    }
    #endif

    public func ensureDirectories() {
        let fm = FileManager.default
        var dirs = [root, thumbnailDirectory, draftDirectory]
        // 文档布局下 Media 只是老布局的兜底，没内容就不建空目录
        if layout == .flatMedia { dirs.append(mediaDirectory) }
        for dir in dirs where !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if layout == .documentMirror { removeIfEmpty(mediaDirectory) }
    }

    /// 目录存在且为空就删掉，别在沙盒里留一堆空壳。
    public func removeIfEmpty(_ dir: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let names = try? fm.contentsOfDirectory(atPath: dir.path),
              names.isEmpty
        else { return }
        try? fm.removeItem(at: dir)
    }

    /// V6.18：旧版把内部数据放在 `Documents/LeoCool`，一次性合并进 `Application Support/LeoCool`。
    /// 只搬目标里没有的；两边都有同名目录就逐项合并，宁可留空壳也不删用户数据。
    func relocateLegacyInternalDirectory() {
        let fm = FileManager.default
        let docs = Self.documentsDirectory()
        for name in ["LeoCool", "LeogotoPlay"] {
            let legacy = docs.appendingPathComponent(name, isDirectory: true)
            guard fm.fileExists(atPath: legacy.path), legacy.path != root.path else { continue }
            mergeContents(of: legacy, into: root)
            if ((try? fm.contentsOfDirectory(atPath: legacy.path)) ?? []).isEmpty {
                try? fm.removeItem(at: legacy)
            }
        }
    }

    private func mergeContents(of source: URL, into destination: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let children = (try? fm.contentsOfDirectory(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        for child in children where !child.lastPathComponent.hasPrefix(".") {
            let target = destination.appendingPathComponent(child.lastPathComponent)
            let childIsDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if !fm.fileExists(atPath: target.path) {
                do {
                    try fm.moveItem(at: child, to: target)
                } catch {
                    // 跨卷（例如容器在别的 APFS 卷上）时 move 会失败，退化成复制
                    try? fm.copyItem(at: child, to: target)
                    try? fm.removeItem(at: child)
                }
            } else if childIsDir,
                      (try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                // 两边都有同名目录（比如 Media）：把里面的文件补进去，同名的以新目录为准
                mergeContents(of: child, into: target)
                try? fm.removeItem(at: child)
            }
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

    /// 复制一份封面：库内复制视频时不能让两条记录共用同一个文件，
    /// 否则删掉其中一条会把另一条的封面也带走。
    public func copyThumbnail(from name: String?, to newName: String) throws {
        guard let name else { return }
        let source = thumbnailURL(named: name)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let destination = thumbnailURL(named: newName)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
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
