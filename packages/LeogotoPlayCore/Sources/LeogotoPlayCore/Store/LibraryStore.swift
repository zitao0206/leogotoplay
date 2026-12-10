import AVFoundation
import Combine
import Foundation

/// 视频库核心 Store：文件夹 / 视频的增删改查、导入落盘、持久化。
@MainActor
public final class LibraryStore: ObservableObject {
    // 集合的写入在模块内开放：「文档即库」那套（LibraryStore+Documents.swift）要重建这两个数组，
    // 但 App / 其它模块仍然只能读。
    @Published public internal(set) var folders: [VideoFolder] = []
    @Published public internal(set) var videos: [VideoItem] = []
    @Published public private(set) var isImporting = false
    /// 正在扫沙盒里的外部视频（爱思助手 / 文件 App 放进去的那种）
    @Published public private(set) var isScanningExternal = false
    @Published public var lastErrorMessage: String?

    let files: VideoFileStore
    /// 「文档即库」下已经尝试过解时长 / 抽封面的相对路径：坏文件不反复重试
    var attemptedMetadataPaths: Set<String> = []
    private var saveTask: Task<Void, Never>?

    /// `files` 可注入临时目录，自动化测试不会读写真实视频库。
    public init(loadFromDisk: Bool = true, files: VideoFileStore = .shared) {
        self.files = files
        if loadFromDisk { load() }
    }

    // MARK: - 查询

    public func videos(in folderID: UUID?) -> [VideoItem] {
        videos
            .filter { $0.folderID == folderID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public var uncategorizedVideos: [VideoItem] { videos(in: nil) }

    public func videoCount(in folderID: UUID) -> Int {
        videos.filter { $0.folderID == folderID }.count
    }

    public func coverThumbnails(for folderID: UUID, limit: Int = 3) -> [String?] {
        videos
            .filter { $0.folderID == folderID }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(limit)
            .map { $0.thumbnailName }
    }

    public var recentVideos: [VideoItem] {
        Array(videos.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(8))
    }

    public var totalSize: Int64 { videos.reduce(into: Int64(0)) { $0 += $1.fileSize } }
    public var totalDuration: Double { videos.reduce(0) { $0 + $1.duration } }

    public func folder(with id: UUID?) -> VideoFolder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    // MARK: - 文件夹层级（V1.0.3）

    /// 根目录下的文件夹（`parentID == nil`）。
    public var rootFolders: [VideoFolder] {
        sortedFolders { $0.parentID == nil }
    }

    /// 指定文件夹下的子文件夹；传 nil 等于根目录。
    public func subfolders(in parentID: UUID?) -> [VideoFolder] {
        sortedFolders { $0.parentID == parentID }
    }

    public func subfolderCount(in parentID: UUID) -> Int {
        folders.filter { $0.parentID == parentID }.count
    }

    /// 从根到当前文件夹的路径，例如「旅行 / 日本」。
    public func folderPath(for folderID: UUID, separator: String = " / ") -> String {
        var parts: [String] = []
        var cursor: VideoFolder? = folder(with: folderID)
        var guardCount = 0
        while let current = cursor, guardCount < 64 {
            parts.insert(current.name, at: 0)
            cursor = folder(with: current.parentID)
            guardCount += 1
        }
        return parts.joined(separator: separator)
    }

    /// 某文件夹的全部后代文件夹（含多层）。
    public func descendantFolderIDs(of folderID: UUID) -> [UUID] {
        var result: [UUID] = []
        var queue: [UUID] = [folderID]
        var guardCount = 0
        while let current = queue.popLast(), guardCount < 4096 {
            let children = folders.filter { $0.parentID == current }.map(\.id)
            result.append(contentsOf: children)
            queue.append(contentsOf: children)
            guardCount += 1
        }
        return result
    }

    /// 含所有子文件夹在内的视频总数。
    public func totalVideoCount(in folderID: UUID) -> Int {
        let ids = Set([folderID] + descendantFolderIDs(of: folderID))
        return videos.filter { item in
            guard let folderID = item.folderID else { return false }
            return ids.contains(folderID)
        }.count
    }

    private func sortedFolders(matching predicate: (VideoFolder) -> Bool) -> [VideoFolder] {
        folders.filter(predicate).sorted { $0.createdAt < $1.createdAt }
    }

    public func video(with id: UUID) -> VideoItem? {
        videos.first { $0.id == id }
    }

    /// 按标题搜索。
    public func searchVideos(keyword: String) -> [VideoItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return videos }
        return videos.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    // MARK: - 文件夹

    @discardableResult
    public func createFolder(named name: String, parentID: UUID? = nil) -> VideoFolder? {
        if files.usesDocumentLibrary {
            return documentCreateFolder(named: name, parentID: parentID)
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastErrorMessage = "文件夹名称不能为空"
            return nil
        }
        // 父文件夹必须真实存在，避免出现悬空节点
        let resolvedParent: UUID? = parentID.flatMap { self.folder(with: $0)?.id }
        let newFolder = VideoFolder(name: trimmed, parentID: resolvedParent)
        folders.append(newFolder)
        touchFolder(resolvedParent)
        persist()
        return newFolder
    }

    /// 把文件夹移到另一个父级下（`nil` = 根目录）。不允许移到自己或自己的子孙里。
    public func moveFolder(_ folderID: UUID, to parentID: UUID?) {
        if files.usesDocumentLibrary {
            documentMoveFolder(folderID, to: parentID)
            return
        }
        guard let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        if let parentID {
            var cursor: UUID? = parentID
            var depth = 0
            while let current = cursor, depth < 128 {
                if current == folderID {
                    lastErrorMessage = "不能把文件夹移动到它自己或它的子文件夹里"
                    return
                }
                cursor = folder(with: current)?.parentID
                depth += 1
            }
        }
        folders[index].parentID = parentID
        folders[index].updatedAt = Date()
        touchFolder(folderID)
        touchFolder(parentID)
        persist()
    }

    public func renameFolder(_ folderID: UUID, to name: String) {
        if files.usesDocumentLibrary {
            documentRenameFolder(folderID, to: name)
            return
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[index].name = trimmed
        folders[index].updatedAt = Date()
        persist()
    }

    /// 删除文件夹：连同其所有子文件夹一起处理。
    /// `deleteVideos == true` 时删除子树里的全部视频文件，否则这些视频回到「未分类」。
    public func deleteFolder(_ folderID: UUID, deleteVideos: Bool) {
        if files.usesDocumentLibrary {
            documentDeleteFolder(folderID, deleteVideos: deleteVideos)
            return
        }
        guard folders.contains(where: { $0.id == folderID }) else { return }
        let parentID = folder(with: folderID)?.parentID
        let removedIDs = Set([folderID] + descendantFolderIDs(of: folderID))
        folders.removeAll { removedIDs.contains($0.id) }

        if deleteVideos {
            for item in videos {
                guard let target = item.folderID, removedIDs.contains(target) else { continue }
                files.deleteVideo(named: item.fileName)
                files.deleteThumbnail(named: item.thumbnailName)
            }
            videos.removeAll { item in
                guard let target = item.folderID else { return false }
                return removedIDs.contains(target)
            }
        } else {
            for i in videos.indices {
                if let target = videos[i].folderID, removedIDs.contains(target) {
                    videos[i].folderID = nil
                }
            }
        }
        touchFolder(parentID)
        persist()
    }

    // MARK: - 视频

    /// 导入一个临时文件到视频库，成功后返回入库的 VideoItem。
    @discardableResult
    public func importVideo(
        fromTempURL tempURL: URL,
        source: VideoSource,
        folderID: UUID? = nil,
        suggestedTitle: String? = nil
    ) async throws -> VideoItem {
        isImporting = true
        defer { isImporting = false }

        if files.usesDocumentLibrary {
            return try await documentImportVideo(
                fromTempURL: tempURL,
                source: source,
                folderID: folderID,
                suggestedTitle: suggestedTitle
            )
        }

        let fileName = files.makeFileName(fileExtension: tempURL.pathExtension)
        let storeFiles = files
        // V6.15：搬文件 / 探轨道 / 抽首帧全部放到后台，主线程只留最后一步写数组。
        // 之前这些活都在 @MainActor 上同步跑（尤其 copyItem 整份大文件），
        // 从相册「添加视频到文件夹」时界面会明显停一下，视频越大越明显。
        // 临时导入文件用 adoptVideo 直接 move 收编，少拷一遍。
        let prepared: (duration: Double, size: Int64, thumbnail: String?) =
            try await Task.detached(priority: .userInitiated) {
                () -> (duration: Double, size: Int64, thumbnail: String?) in
                try storeFiles.adoptVideo(from: tempURL, to: fileName)
                let storedURL = storeFiles.videoURL(for: fileName)
                let duration = await VideoImporter.duration(of: storedURL)
                // 音频（MP3 等）没有画面，不抽封面，只要求能读出音频轨 + 时长；
                // 视频仍按「有视频轨 + 抽得出首帧」筛掉坏文件
                if VideoItem.isAudioFileName(fileName) {
                    let hasAudioTrack = ((try? await AVURLAsset(url: storedURL)
                        .loadTracks(withMediaType: .audio))?.isEmpty == false)
                    guard hasAudioTrack, duration.isFinite, duration > 0.01 else {
                        storeFiles.deleteVideo(named: fileName)
                        throw VideoImportError.unsupported
                    }
                    return (duration, storeFiles.fileSize(of: fileName), nil)
                }
                // 入库前先确认文件真能读：没有视频轨 / 时长读不出来的一律拒绝，
                // 否则视频库里会出现一条点开黑屏、拖进剪辑页也导不出的坏记录。
                let hasVideoTrack = ((try? await AVURLAsset(url: storedURL)
                    .loadTracks(withMediaType: .video))?.isEmpty == false)
                guard hasVideoTrack, duration.isFinite, duration > 0.01 else {
                    storeFiles.deleteVideo(named: fileName)
                    throw VideoImportError.unsupported
                }
                let size = storeFiles.fileSize(of: fileName)
                // 连封面都抽不出来的文件，基本都是坏文件（下载中断、导出被截断）；
                // 这种条目入库后就是黑屏 + 打不开，直接拒掉比留个坏记录好。
                guard let thumbnail = await ThumbnailService.generateCover(forVideoAt: storedURL, at: 0) else {
                    storeFiles.deleteVideo(named: fileName)
                    throw VideoImportError.unsupported
                }
                return (duration, size, thumbnail)
            }.value

        let item = VideoItem(
            title: suggestedTitle ?? Self.defaultTitle(),
            fileName: fileName,
            folderID: folderID,
            duration: prepared.duration,
            fileSize: prepared.size,
            source: source,
            thumbnailName: prepared.thumbnail
        )
        videos.insert(item, at: 0)
        touchFolder(folderID)
        persist()
        return item
    }

    /// 相册导入的快速路径：只把文件移进库，不读时长、不抽封面。
    /// 元数据留给下次启动的 backfill 在后台补。
    @discardableResult
    public func importVideoWithoutMetadata(
        fromTempURL tempURL: URL,
        source: VideoSource,
        folderID: UUID? = nil,
        suggestedTitle: String? = nil
    ) throws -> VideoItem {
        if files.usesDocumentLibrary {
            return try documentImportRawVideo(
                fromTempURL: tempURL,
                source: source,
                folderID: folderID,
                suggestedTitle: suggestedTitle
            )
        }

        let fileName = files.makeFileName(fileExtension: tempURL.pathExtension)
        try files.adoptVideo(from: tempURL, to: fileName)
        let item = VideoItem(
            title: suggestedTitle ?? Self.defaultTitle(),
            fileName: fileName,
            folderID: folderID,
            duration: 0,
            fileSize: files.fileSize(of: fileName),
            source: source,
            thumbnailName: nil
        )
        videos.insert(item, at: 0)
        touchFolder(folderID)
        persist()
        return item
    }

    /// 快速导入没有解析元数据，导入结束后在后台补时长与封面。
    public func fillMissingVideoMetadata() {
        guard files.usesDocumentLibrary else { return }
        backfillDocumentMetadata()
    }

    /// 编辑器导出后「存入视频库」。
    @discardableResult
    public func importExport(fileURL: URL, title: String? = nil, folderID: UUID? = nil) async throws -> VideoItem {
        try await importVideo(fromTempURL: fileURL, source: .editor, folderID: folderID, suggestedTitle: title)
    }

    // MARK: - 外部文件收编

    /// 把用户从外部写进沙盒的视频（爱思助手、文件 App、隔空投送落到文档目录的）收编进视频库。
    ///
    /// 跟相册导入的区别只有两点，都是外部文件特有的：
    /// 1. **先校验再搬**：读不出视频轨 / 时长的文件直接放弃，绝不因为校验失败去删用户的文件
    ///    （相册导入的文件是 App 自己的临时副本，删了无所谓）。
    /// 2. **搬而不是拷**：文件本来就躺在自己的容器里，move 进 Media 不会多占一份空间；
    ///    搬完原目录就空了，下一轮扫描天然不会重复导入。
    @discardableResult
    public func importExternalVideo(
        fromFileURL sourceURL: URL,
        folderID: UUID? = nil,
        title: String? = nil
    ) async throws -> VideoItem {
        isImporting = true
        defer { isImporting = false }

        let fileName = files.makeFileName(fileExtension: sourceURL.pathExtension)
        let storeFiles = files
        let prepared: (duration: Double, size: Int64, thumbnail: String?) =
            try await Task.detached(priority: .userInitiated) {
                () -> (duration: Double, size: Int64, thumbnail: String?) in
                // 校验阶段只读源文件，不动它
                let duration = await VideoImporter.duration(of: sourceURL)
                let isAudio = VideoItem.isAudioFileName(fileName)
                let hasTrack = isAudio
                    ? ((try? await AVURLAsset(url: sourceURL)
                        .loadTracks(withMediaType: .audio))?.isEmpty == false)
                    : ((try? await AVURLAsset(url: sourceURL)
                        .loadTracks(withMediaType: .video))?.isEmpty == false)
                guard hasTrack, duration.isFinite, duration > 0.01 else {
                    throw VideoImportError.unsupported
                }
                // 音频没有画面可抽，直接留空封面
                let thumbnail: String? = isAudio
                    ? nil
                    : await ThumbnailService.generateCover(forVideoAt: sourceURL, at: 0)
                if !isAudio, thumbnail == nil { throw VideoImportError.unsupported }
                try storeFiles.moveVideo(from: sourceURL, to: fileName)
                return (duration, storeFiles.fileSize(of: fileName), thumbnail)
            }.value

        let item = VideoItem(
            title: title ?? sourceURL.deletingPathExtension().lastPathComponent,
            fileName: fileName,
            folderID: folderID,
            duration: prepared.duration,
            fileSize: prepared.size,
            source: .files,
            thumbnailName: prepared.thumbnail
        )
        videos.insert(item, at: 0)
        touchFolder(folderID)
        persist()
        return item
    }

    /// 按目录层级找到（没有就建）视频库里的文件夹，返回最深那一级的 id。
    /// 外部目录 `旅行/日本` 就对应库里的「旅行」下再挂一个「日本」，跟 App 内建的结构一致。
    @discardableResult
    public func ensureFolder(path: [String]) -> UUID? {
        if files.usesDocumentLibrary {
            return documentEnsureFolder(path: path)
        }
        var parentID: UUID?
        var created = false
        for raw in path {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let existing = folders.first(where: { $0.parentID == parentID && $0.name == name }) {
                parentID = existing.id
            } else {
                let folder = VideoFolder(name: name, parentID: parentID)
                folders.append(folder)
                parentID = folder.id
                created = true
            }
        }
        if created { persist() }
        return parentID
    }

    /// 扫一遍指定根目录（iOS 是沙盒 Documents）并把新出现的外部视频收编进库，返回导入条数。
    /// 跳过库自己的目录，避免把 Media 里的文件当成新的又搬一遍。
    @discardableResult
    public func importExternalVideos(
        root: URL,
        minimumAge: TimeInterval = 3
    ) async -> Int {
        guard !isScanningExternal else { return 0 }
        isScanningExternal = true
        defer { isScanningExternal = false }

        // 文档即库：外部文件本来就在库里（Documents 就是库），扫一遍重建即可
        if files.usesDocumentLibrary {
            return await documentReconcile()
        }

        let found = ExternalLibraryScanner.collectVideoFiles(
            root: root,
            excluding: [files.root],
            minimumAge: minimumAge
        )
        guard !found.isEmpty else { return 0 }

        var imported = 0
        for entry in found {
            let folderID = ensureFolder(path: entry.folderPath)
            do {
                try await importExternalVideo(
                    fromFileURL: entry.url,
                    folderID: folderID,
                    title: entry.url.deletingPathExtension().lastPathComponent
                )
                imported += 1
            } catch {
                // 单个文件读不出来（不支持的编码 / 半个文件）就跳过，不打断整轮扫描
                lastErrorMessage = error.localizedDescription
            }
        }
        return imported
    }

    public func deleteVideo(_ videoID: UUID) {
        if files.usesDocumentLibrary {
            documentDeleteVideo(videoID)
            return
        }
        guard let index = videos.firstIndex(where: { $0.id == videoID }) else { return }
        let item = videos[index]
        files.deleteVideo(named: item.fileName)
        files.deleteThumbnail(named: item.thumbnailName)
        videos.remove(at: index)
        touchFolder(item.folderID)
        persist()
    }

    public func moveVideo(_ videoID: UUID, to folderID: UUID?) {
        if files.usesDocumentLibrary {
            documentMoveVideo(videoID, to: folderID)
            return
        }
        guard let index = videos.firstIndex(where: { $0.id == videoID }) else { return }
        let oldFolder = videos[index].folderID
        videos[index].folderID = folderID
        videos[index].modifiedAt = Date()
        touchFolder(folderID)
        touchFolder(oldFolder)
        persist()
    }

    /// 库内复制：拖到文件夹时保留原条目，在新文件夹里生成一份独立副本。
    /// 文件本体真的复制一份（不是两条记录指向同一个文件），之后删任一份都不会影响另一份。
    @discardableResult
    public func duplicateVideo(_ videoID: UUID, to folderID: UUID?) async throws -> VideoItem {
        guard !files.usesDocumentLibrary,
              let source = videos.first(where: { $0.id == videoID }) else {
            throw VideoImportError.missingFile
        }
        let newFileName = files.makeFileName(fileExtension: (source.fileName as NSString).pathExtension)
        let newThumbnailName = source.thumbnailName == nil ? nil : "\(UUID().uuidString).jpg"
        let storeFiles = files
        let sourceFileName = source.fileName
        let sourceThumbnail = source.thumbnailName
        let newThumb = newThumbnailName
        try await Task.detached(priority: .userInitiated) {
            let sourceURL = storeFiles.videoURL(for: sourceFileName)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                throw VideoImportError.missingFile
            }
            try storeFiles.copyVideo(from: sourceURL, to: newFileName)
            if let newThumb {
                try? storeFiles.copyThumbnail(from: sourceThumbnail, to: newThumb)
            }
        }.value

        let item = VideoItem(
            title: source.title,
            fileName: newFileName,
            folderID: folderID,
            duration: source.duration,
            fileSize: source.fileSize,
            source: source.source,
            thumbnailName: newThumbnailName,
            isFavorite: source.isFavorite
        )
        videos.insert(item, at: 0)
        touchFolder(folderID)
        persist()
        return item
    }

    public func renameVideo(_ videoID: UUID, to title: String) {
        if files.usesDocumentLibrary {
            documentRenameVideo(videoID, to: title)
            return
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = videos.firstIndex(where: { $0.id == videoID }) else { return }
        videos[index].title = trimmed
        videos[index].modifiedAt = Date()
        persist()
    }

    public func toggleFavorite(_ videoID: UUID) {
        guard let index = videos.firstIndex(where: { $0.id == videoID }) else { return }
        videos[index].isFavorite.toggle()
        persist()
    }

    /// 剪辑完成 / 元数据变化时刷新。
    public func refreshMetadata(for videoID: UUID) async {
        if files.usesDocumentLibrary {
            await documentRefreshMetadata(videoID)
            return
        }
        guard let index = videos.firstIndex(where: { $0.id == videoID }) else { return }
        let storedURL = files.videoURL(for: videos[index].fileName)
        let duration = await VideoImporter.duration(of: storedURL)
        if videos[index].thumbnailName == nil {
            videos[index].thumbnailName = await ThumbnailService.generateCover(forVideoAt: storedURL, at: 0)
        }
        videos[index].duration = duration
        videos[index].fileSize = files.fileSize(of: videos[index].fileName)
        videos[index].modifiedAt = Date()
        persist()
    }

    // MARK: - 存储

    public func clearThumbnailCache() {
        files.clearThumbnailCache()
    }

    private func touchFolder(_ folderID: UUID?) {
        guard let folderID, let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[index].updatedAt = Date()
    }

    static func defaultTitle() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return "视频 \(formatter.string(from: Date()))"
    }

    // MARK: - 落盘

    private func load() {
        if files.usesDocumentLibrary {
            loadDocumentLibrary()
            return
        }
        guard let data = try? Data(contentsOf: files.libraryFileURL),
              let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else {
            return
        }
        folders = snapshot.folders
        videos = snapshot.videos

        // 清理已不存在的文件（被外部清理 / 手动删除）
        let existing = videos.filter { FileManager.default.fileExists(atPath: files.videoURL(for: $0.fileName).path) }
        if existing.count != videos.count {
            videos = existing
            persistNow()
        }
        backfillMissingThumbnails()
        migrateCoversToFirstFrame()
    }

    /// V2.7.16：历史封面取的是 1s 附近的帧。这里做一次性迁移，把所有封面重抽成第一帧，
    /// 素材墙里看到的就是视频开头那一画面（旧封面文件顺手删掉，避免沙盒里堆垃圾）。
    private func migrateCoversToFirstFrame() {
        let key = "leogotoplay.library.firstFrameCovers"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let items = videos
        guard !items.isEmpty else { return }
        Task { [weak self] in
            for item in items {
                guard let self else { return }
                let url = self.files.videoURL(for: item.fileName)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                guard let name = await ThumbnailService.generateCover(forVideoAt: url, at: 0) else { continue }
                if let index = self.videos.firstIndex(where: { $0.id == item.id }) {
                    let old = self.videos[index].thumbnailName
                    self.videos[index].thumbnailName = name
                    if let old, old != name { self.files.deleteThumbnail(named: old) }
                }
            }
            self?.persistNow()
        }
    }

    /// 老数据 / 剪辑导出可能缺封面（或封面文件被清掉），这里异步补齐，列表里就不会出现灰底空块。
    private func backfillMissingThumbnails() {
        let missing = videos.filter { item in
            guard let name = item.thumbnailName else { return true }
            return !FileManager.default.fileExists(atPath: files.thumbnailURL(named: name).path)
        }
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            for item in missing {
                guard let self else { return }
                let url = self.files.videoURL(for: item.fileName)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                guard let name = await ThumbnailService.generateCover(forVideoAt: url, at: 0) else { continue }
                if let index = self.videos.firstIndex(where: { $0.id == item.id }) {
                    self.videos[index].thumbnailName = name
                }
            }
            self?.persistNow()
        }
    }

    func persist() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    func persistNow() {
        let snapshot = LibrarySnapshot(folders: folders, videos: videos)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: files.libraryFileURL, options: .atomic)
    }
}
