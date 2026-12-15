import AVFoundation
import Foundation

/// 「文档即库」布局：视频库的根就是沙盒 `Documents`。
///
/// 之前视频库是「索引即真相」：文件躺在 `Documents/LeoCool/Media` 里、名字是 UUID，
/// 只有 `library.json` 里有记录才算存在。结果是 App 里建了文件夹、导入了视频，
/// 用爱思助手 / 文件 App 打开 Documents 却什么都对不上，而外部拷进去的文件也 Forever 看不到。
///
/// 现在反过来：目录就是文件夹、视频文件就是视频，App 每次进出前台把 Documents 扫一遍重建列表；
/// 建文件夹 / 改名 / 移动 / 删除 / 导入全都直接落到文件系统上。`library.json` 退化成一份缓存，
/// 只用来记住 id、时长、封面名和收藏，丢了也能从磁盘重建。
extension LibraryStore {

    /// 条目在库根下的真实地址。不用 `VideoItem.fileURL`，因为那是绑在 `.shared` 上的，
    /// 注入临时根的测试会指到别处。
    func documentURL(for item: VideoItem) -> URL {
        files.libraryFileURL(relativePath: item.relativePath ?? item.fileName)
    }

    // MARK: - 载入

    /// 载入：先把老布局的 Media 收编进 Documents，再从磁盘重建。
    func loadDocumentLibrary() {
        seedSnapshotCache()
        migrateFlatMediaIfNeeded()
        rebuildDocumentLibrary()
        backfillDocumentMetadata()
        purgeOrphanedFiles()
    }

    /// V6.50：文档库每次启动都从磁盘重建列表，而 `rebuildDocumentLibrary` 是拿内存里的
    /// `videos` / `folders` 当作「上一条记录」来继承 id、封面名、收藏的。这条路径此前
    /// 从没读过 `library.json`，启动时内存是空的 → 每个文件都拿到一个全新 UUID。
    /// 于是所有按 id 存的东西（播放位置、封面、收藏）在重启后全部对不上，
    /// 表现就是「记住播放位置」看似生效、重启 App 后进度归零。
    /// 先按快照铺一层缓存即可；真正的存在与否仍以磁盘扫描结果为准。
    private func seedSnapshotCache() {
        guard videos.isEmpty, folders.isEmpty else { return }
        guard let data = try? Data(contentsOf: files.libraryFileURL),
              let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else { return }
        folders = snapshot.folders
        videos = snapshot.videos
    }

    /// 清掉没人引用的缩略图 / 自定义封面，以及搬空了的空目录。
    /// - Parameters:
    ///   - keepingThumbnails: 视频库之外还在引用的缩略图名（例如剪辑草稿快照的封面）
    ///   - minimumAge: 只清理至少这么久没动过的文件，避免删掉正在生成的那一张
    public func purgeOrphanedFiles(
        keepingThumbnails extra: Set<String> = [],
        minimumAge: TimeInterval = 3600
    ) {
        let fm = FileManager.default
        var referenced = extra
        for item in videos {
            if let name = item.thumbnailName { referenced.insert(name) }
        }
        if let names = try? fm.contentsOfDirectory(atPath: files.thumbnailDirectory.path) {
            for name in names where !name.hasPrefix(".") {
                let url = files.thumbnailURL(named: name)
                // 刚生成、还没来得及写进快照的先留一小时，别自己删自己
                let age = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
                if !referenced.contains(name), age > minimumAge {
                    try? fm.removeItem(at: url)
                }
            }
        }
        files.removeIfEmpty(files.thumbnailDirectory)
        files.removeIfEmpty(files.draftDirectory)
        files.removeIfEmpty(files.mediaDirectory)
        // 只在操作真实的库时清理封面：注入临时根的测试不该动到真库
        if files.root.standardizedFileURL == VideoFileStore.shared.root.standardizedFileURL {
            VideoCoverStore.shared.purgeLibraryCovers(keeping: Set(videos.map(\.id)))
            files.removeIfEmpty(VideoCoverStore.shared.root)
        }
    }

    /// 老布局（`LeoCool/Media` 平铺 + 索引）一次性搬进 Documents。
    /// Media 搬空后自然幂等，不需要额外的「已迁移」标记。
    func migrateFlatMediaIfNeeded() {
        let fm = FileManager.default
        let media = files.mediaDirectory
        guard let names = try? fm.contentsOfDirectory(atPath: media.path), !names.isEmpty else { return }

        // 旧索引：拿到标题、所属文件夹、收藏与 id，搬家时原样带过去
        var snapshot: LibrarySnapshot?
        if let data = try? Data(contentsOf: files.libraryFileURL) {
            snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data)
        }
        let oldFolders = snapshot?.folders ?? []
        let oldVideos = snapshot?.videos ?? []

        // 先把文件夹建成真实目录
        func folderRelativePath(_ id: UUID?) -> String {
            var parts: [String] = []
            var cursor = id
            var guardCount = 0
            while let current = cursor, guardCount < 64 {
                guard let folder = oldFolders.first(where: { $0.id == current }) else { break }
                parts.insert(Self.safeComponent(folder.name), at: 0)
                cursor = folder.parentID
                guardCount += 1
            }
            return parts.joined(separator: "/")
        }

        var overrides: [String: VideoItem] = [:]
        for item in oldVideos {
            let source = files.videoURL(for: item.fileName)
            guard fm.fileExists(atPath: source.path) else { continue }
            let folderRel = folderRelativePath(item.folderID)
            let ext = (item.fileName as NSString).pathExtension
            let base = Self.safeComponent(item.title.isEmpty
                ? (item.fileName as NSString).deletingPathExtension
                : item.title)
            let fileName = uniqueFileName(base: base, ext: ext, inFolderRelative: folderRel)
            let rel = folderRel.isEmpty ? fileName : folderRel + "/" + fileName
            let destination = files.libraryFileURL(relativePath: rel)
            try? fm.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            guard (try? fm.moveItem(at: source, to: destination)) != nil else { continue }
            var moved = item
            moved.fileName = fileName
            moved.relativePath = rel
            moved.title = (fileName as NSString).deletingPathExtension
            overrides[rel] = moved
        }

        // 索引里没有的遗留文件：直接放到根目录，别弄丢
        if let leftovers = try? fm.contentsOfDirectory(atPath: media.path) {
            for name in leftovers where !name.hasPrefix(".") {
                let source = media.appendingPathComponent(name)
                let ext = (name as NSString).pathExtension
                let base = Self.safeComponent((name as NSString).deletingPathExtension)
                let fileName = uniqueFileName(base: base, ext: ext, inFolderRelative: "")
                let destination = files.libraryFileURL(relativePath: fileName)
                try? fm.moveItem(at: source, to: destination)
            }
        }

        // 搬完重建一次，把搬过去的 id / 收藏带进新列表
        rebuildDocumentLibrary(overrides: overrides)
    }

    // MARK: - 从磁盘重建

    /// 扫一遍 Documents，按目录结构重建 folders / videos。
    /// - Parameter overrides: 相对路径 → 已有条目，用于「改名 / 搬家」这种路径变了但要保住 id 的场景。
    func rebuildDocumentLibrary(overrides: [String: VideoItem] = [:]) {
        let fm = FileManager.default
        let libraryRoot = files.libraryRoot.standardizedFileURL.resolvingSymlinksInPath()
        let internalRoot = files.root.standardizedFileURL.resolvingSymlinksInPath()
        let libraryPath = libraryRoot.path
        let internalPath = internalRoot.path

        let cachedFolders = folders
        let cachedVideos = Dictionary(
            videos.compactMap { item -> (String, VideoItem)? in
                guard let rel = item.relativePath else { return nil }
                return (rel, item)
            },
            uniquingKeysWith: { first, _ in first }
        )

        var newFolders: [VideoFolder] = []
        var newVideos: [VideoItem] = []
        // 相对目录 → 文件夹 id，边扫边填，子目录才能挂到父级下
        var folderIDs: [String: UUID] = ["": UUID()]  // 根占位，不参与 folders
        var folderRelByID: [UUID: String] = [:]

        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: libraryRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }

        for case let url as URL in enumerator {
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            let path = resolved.path
            // 视频库自己的目录（Media / Thumbnails / Covers / Drafts / library.json）不是用户内容
            if path == internalPath || path.hasPrefix(internalPath + "/") {
                enumerator.skipDescendants()
                continue
            }
            guard path.hasPrefix(libraryPath + "/") else { continue }
            let rel = String(path.dropFirst(libraryPath.count + 1))
            guard !rel.isEmpty else { continue }

            let values = try? resolved.resourceValues(forKeys: Set(keys))
            let parentRel = (rel as NSString).deletingLastPathComponent
            // 根目录下的条目 parentID 为 nil；根占位 UUID 只用于占位，不能落到 parentID 里
            let parentID = parentRel.isEmpty ? nil : folderIDs[parentRel]

            if values?.isDirectory == true {
                let name = resolved.lastPathComponent
                let cached = cachedFolders.first { $0.parentID == parentID && $0.name == name }
                let folder = VideoFolder(
                    id: cached?.id ?? UUID(),
                    name: name,
                    parentID: parentID,
                    createdAt: cached?.createdAt ?? values?.creationDate ?? Date(),
                    updatedAt: values?.contentModificationDate ?? Date()
                )
                newFolders.append(folder)
                folderIDs[rel] = folder.id
                folderRelByID[folder.id] = rel
                continue
            }

            guard values?.isRegularFile == true,
                  Self.videoExtensions.contains(resolved.pathExtension.lowercased()) else { continue }

            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? Date()
            let previous = overrides[rel] ?? cachedVideos[rel]
            // 大小 / 修改时间没变就沿用缓存里的时长与封面，省掉每次启动都重新解码整库
            let metadataFresh = previous.map { $0.fileSize == size && $0.modifiedAt == modified } ?? false
            let base = (resolved.lastPathComponent as NSString).deletingPathExtension
            let item = VideoItem(
                id: previous?.id ?? UUID(),
                title: base,
                fileName: resolved.lastPathComponent,
                relativePath: rel,
                folderID: parentID,
                duration: metadataFresh ? (previous?.duration ?? 0) : 0,
                fileSize: size,
                createdAt: previous?.createdAt ?? values?.creationDate ?? modified,
                modifiedAt: modified,
                source: previous?.source ?? .files,
                thumbnailName: metadataFresh ? previous?.thumbnailName : nil,
                isFavorite: previous?.isFavorite ?? false
            )
            newVideos.append(item)
        }

        folders = newFolders.sorted { $0.createdAt < $1.createdAt }
        videos = newVideos.sorted { $0.createdAt > $1.createdAt }
        persistNow()
    }

    /// 补时长 / 封面：新进来的文件、被外部改过的文件都要重新解码一遍。
    func backfillDocumentMetadata() {
        let pending = videos.filter { item in
            guard let rel = item.relativePath else { return true }
            if attemptedMetadataPaths.contains(rel) { return false }
            if item.duration <= 0 { return true }
            // 音频永远没有封面：不算缺封面，否则每轮扫描都会重新解码一遍整库音频
            if item.isAudio { return false }
            guard let name = item.thumbnailName else { return true }
            return !FileManager.default.fileExists(atPath: files.thumbnailURL(named: name).path)
        }
        guard !pending.isEmpty else { return }

        for item in pending {
            if let rel = item.relativePath { attemptedMetadataPaths.insert(rel) }
        }

        Task { [weak self] in
            for item in pending {
                guard let self else { return }
                let url = documentURL(for: item)
                let duration = await VideoImporter.duration(of: url)
                // 音频没有画面，别去抽第 0 帧（抽不出来又白解码一次）
                let thumbnail = item.isAudio ? nil : await ThumbnailService.generateCover(forVideoAt: url, at: 0)
                guard let index = self.videos.firstIndex(where: { $0.id == item.id }) else { continue }
                if duration.isFinite, duration > 0 { self.videos[index].duration = duration }
                self.videos[index].fileSize = self.files.fileSize(relativePath: item.relativePath, fallback: item.fileName)
                if let thumbnail { self.videos[index].thumbnailName = thumbnail }
                self.persist()
            }
        }
    }

    // MARK: - 文件夹

    func documentCreateFolder(named name: String, parentID: UUID?) -> VideoFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastErrorMessage = "文件夹名称不能为空"
            return nil
        }
        let safe = Self.safeComponent(trimmed)
        guard !safe.isEmpty else {
            lastErrorMessage = "文件夹名称里有不可用的字符"
            return nil
        }
        let resolvedParent = parentID.flatMap { folder(with: $0)?.id }
        let parentRel = folderRelativePath(for: resolvedParent)
        let rel = parentRel.isEmpty ? safe : parentRel + "/" + safe
        let url = files.libraryFileURL(relativePath: rel)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            lastErrorMessage = "同名文件夹已存在"
            return nil
        }
        do {
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
        rebuildDocumentLibrary()
        return folders.first { $0.name == safe && $0.parentID == resolvedParent }
    }

    func documentMoveFolder(_ folderID: UUID, to parentID: UUID?) {
        guard let folder = folder(with: folderID) else { return }
        var cursor: UUID? = parentID
        var depth = 0
        while let current = cursor, depth < 128 {
            if current == folderID {
                lastErrorMessage = "不能把文件夹移动到它自己或它的子文件夹里"
                return
            }
            cursor = self.folder(with: current)?.parentID
            depth += 1
        }
        let sourceRel = folderRelativePath(for: folderID)
        let targetParentRel = folderRelativePath(for: parentID)
        let targetRel = targetParentRel.isEmpty ? folder.name : targetParentRel + "/" + folder.name
        guard sourceRel != targetRel else { return }
        let fm = FileManager.default
        let source = files.libraryFileURL(relativePath: sourceRel)
        let destination = files.libraryFileURL(relativePath: targetRel)
        guard !fm.fileExists(atPath: destination.path) else {
            lastErrorMessage = "目标位置已有同名文件夹"
            return
        }
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: destination)
        } catch {
            lastErrorMessage = error.localizedDescription
            return
        }
        rebuildDocumentLibrary()
    }

    func documentRenameFolder(_ folderID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let folder = folder(with: folderID) else { return }
        let safe = Self.safeComponent(trimmed)
        guard !safe.isEmpty else {
            lastErrorMessage = "文件夹名称里有不可用的字符"
            return
        }
        guard safe != folder.name else { return }
        let parentRel = folderRelativePath(for: folder.parentID)
        let oldRel = parentRel.isEmpty ? folder.name : parentRel + "/" + folder.name
        let newRel = parentRel.isEmpty ? safe : parentRel + "/" + safe
        let fm = FileManager.default
        let source = files.libraryFileURL(relativePath: oldRel)
        let destination = files.libraryFileURL(relativePath: newRel)
        guard !fm.fileExists(atPath: destination.path) else {
            lastErrorMessage = "同名文件夹已存在"
            return
        }
        do {
            try fm.moveItem(at: source, to: destination)
        } catch {
            lastErrorMessage = error.localizedDescription
            return
        }
        rebuildDocumentLibrary()
    }

    func documentDeleteFolder(_ folderID: UUID, deleteVideos: Bool) {
        guard let folder = folder(with: folderID) else { return }
        let rel = folderRelativePath(for: folderID)
        let url = files.libraryFileURL(relativePath: rel)
        let fm = FileManager.default

        var overrides: [String: VideoItem] = [:]
        if deleteVideos {
            for item in videos where item.relativePath?.hasPrefix(rel + "/") == true {
                files.deleteThumbnail(named: item.thumbnailName)
            }
            try? fm.removeItem(at: url)
        } else {
            // 只删文件夹：里面的视频（含子目录里的）先挪回根目录，别跟着目录一起消失
            for item in videos where item.relativePath?.hasPrefix(rel + "/") == true {
                let destination = uniqueDestination(
                    base: (item.fileName as NSString).deletingPathExtension,
                    ext: (item.fileName as NSString).pathExtension,
                    folderRelative: ""
                )
                guard (try? fm.moveItem(at: documentURL(for: item), to: destination)) != nil else { continue }
                var kept = item
                kept.relativePath = destination.lastPathComponent
                kept.fileName = destination.lastPathComponent
                kept.folderID = nil
                overrides[destination.lastPathComponent] = kept
            }
            try? fm.removeItem(at: url)
        }
        // 保住 id / 收藏 / 封面，否则「删文件夹保留视频」会把视频当成新条目
        rebuildDocumentLibrary(overrides: overrides)
    }

    /// 相对视频库根目录的文件夹路径，根目录 / nil 返回空串。
    func folderRelativePath(for folderID: UUID?) -> String {
        var parts: [String] = []
        var cursor = folderID
        var guardCount = 0
        while let current = cursor, guardCount < 64, let folder = folder(with: current) {
            parts.insert(folder.name, at: 0)
            cursor = folder.parentID
            guardCount += 1
        }
        return parts.joined(separator: "/")
    }

    /// 按目录层级建出文件夹（外部扫描 / 导入时用），返回最深一级的 id。
    @discardableResult
    func documentEnsureFolder(path: [String]) -> UUID? {
        var parentID: UUID?
        for raw in path {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = Self.safeComponent(trimmed)
        guard !safe.isEmpty else { continue }
            if let existing = folders.first(where: { $0.parentID == parentID && $0.name == safe }) {
                parentID = existing.id
                continue
            }
            let rel = folderRelativePath(for: parentID)
            let newRel = rel.isEmpty ? safe : rel + "/" + safe
            let url = files.libraryFileURL(relativePath: newRel)
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            } catch {
                lastErrorMessage = error.localizedDescription
                continue
            }
            let folder = VideoFolder(name: safe, parentID: parentID)
            folders.append(folder)
            parentID = folder.id
        }
        if !path.isEmpty { persist() }
        return parentID
    }

    // MARK: - 视频

    /// 快速导入：只校验路径并把文件移进 Documents，不读轨道 / 时长，也不抽封面。
    func documentImportRawVideo(
        fromTempURL tempURL: URL,
        source: VideoSource,
        folderID: UUID?,
        suggestedTitle: String?
    ) throws -> VideoItem {
        let folderRel = folderRelativePath(for: folderID.flatMap { folder(with: $0)?.id })
        let ext = tempURL.pathExtension.isEmpty ? "mp4" : tempURL.pathExtension.lowercased()
        let base = Self.safeComponent(suggestedTitle ?? Self.defaultTitle())
        let destination = uniqueDestination(base: base, ext: ext, folderRelative: folderRel)
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        let tmpRoot = fm.temporaryDirectory.standardizedFileURL.path
        let path = tempURL.standardizedFileURL.path
        let isOwnTemp = path.hasPrefix(tmpRoot + "/") && tempURL.lastPathComponent.hasPrefix("import-")
        do {
            if isOwnTemp {
                try fm.moveItem(at: tempURL, to: destination)
            } else {
                try fm.copyItem(at: tempURL, to: destination)
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            throw error
        }

        let rel = folderRel.isEmpty
            ? destination.lastPathComponent
            : folderRel + "/" + destination.lastPathComponent
        rebuildDocumentLibrary()
        guard var item = videos.first(where: { $0.relativePath == rel }) else {
            throw VideoImportError.missingFile
        }
        item.source = source
        item.duration = 0
        item.thumbnailName = nil
        item.fileSize = (try? fm.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value
            ?? item.fileSize
        if let index = videos.firstIndex(where: { $0.id == item.id }) { videos[index] = item }
        persist()
        return item
    }

    func documentImportVideo(
        fromTempURL tempURL: URL,
        source: VideoSource,
        folderID: UUID?,
        suggestedTitle: String?
    ) async throws -> VideoItem {
        // 校验照旧在后台跑：读不出视频轨 / 时长的临时文件直接拒绝，别在 Documents 里留垃圾
        let prepared: (duration: Double, size: Int64, thumbnail: String?) =
            try await Task.detached(priority: .userInitiated) {
                () -> (duration: Double, size: Int64, thumbnail: String?) in
                let duration = await VideoImporter.duration(of: tempURL)
                guard duration.isFinite, duration > 0.01 else {
                    throw VideoImportError.unsupported
                }
                // 音频（MP3 / M4A / WAV…）本来就没有画面：只要求读得出音频轨，不去抽封面，
                // 否则在 Documents 库模式下所有音频都会被当成坏文件拒收
                if VideoItem.isAudioFileName(tempURL.lastPathComponent) {
                    let hasAudioTrack = ((try? await AVURLAsset(url: tempURL)
                        .loadTracks(withMediaType: .audio))?.isEmpty == false)
                    guard hasAudioTrack else { throw VideoImportError.unsupported }
                    let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                    return (duration, size, nil)
                }
                let hasVideoTrack = ((try? await AVURLAsset(url: tempURL)
                    .loadTracks(withMediaType: .video))?.isEmpty == false)
                guard hasVideoTrack else { throw VideoImportError.unsupported }
                guard let thumbnail = await ThumbnailService.generateCover(forVideoAt: tempURL, at: 0) else {
                    throw VideoImportError.unsupported
                }
                let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                return (duration, size, thumbnail)
            }.value

        let folderRel = folderRelativePath(for: folderID.flatMap { folder(with: $0)?.id })
        let ext = tempURL.pathExtension.isEmpty ? "mp4" : tempURL.pathExtension.lowercased()
        let base = Self.safeComponent(suggestedTitle ?? Self.defaultTitle())
        let destination = uniqueDestination(base: base, ext: ext, folderRelative: folderRel)
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 自己生成的临时文件直接 move 收编，用户的原文件（文件 App / 导出）只能复制
        let tmpRoot = fm.temporaryDirectory.standardizedFileURL.path
        let stagingRoot = VideoImporter.stagingDirectory.standardizedFileURL.path
        let path = tempURL.standardizedFileURL.path
        let isOwnTemp = (path.hasPrefix(tmpRoot + "/") && tempURL.lastPathComponent.hasPrefix("import-"))
            || (path.hasPrefix(stagingRoot + "/") && tempURL.lastPathComponent.hasPrefix("staged-"))
        do {
            if isOwnTemp {
                try fm.moveItem(at: tempURL, to: destination)
            } else {
                try fm.copyItem(at: tempURL, to: destination)
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            throw error
        }

        let rel = folderRel.isEmpty
            ? destination.lastPathComponent
            : folderRel + "/" + destination.lastPathComponent
        rebuildDocumentLibrary()
        guard var item = videos.first(where: { $0.relativePath == rel }) else {
            throw VideoImportError.missingFile
        }
        // 刚校验过，元数据直接写回，省掉一次重新解码
        item.duration = prepared.duration
        item.fileSize = prepared.size
        item.thumbnailName = prepared.thumbnail
        item.source = source
        if let index = videos.firstIndex(where: { $0.id == item.id }) { videos[index] = item }
        persist()
        return item
    }

    func documentDeleteVideo(_ videoID: UUID) {
        guard let item = video(with: videoID) else { return }
        try? FileManager.default.removeItem(at: documentURL(for: item))
        files.deleteThumbnail(named: item.thumbnailName)
        rebuildDocumentLibrary()
    }

    func documentMoveVideo(_ videoID: UUID, to folderID: UUID?) {
        guard let item = video(with: videoID) else { return }
        let targetRel = folderRelativePath(for: folderID)
        let destination = uniqueDestination(
            base: (item.fileName as NSString).deletingPathExtension,
            ext: (item.fileName as NSString).pathExtension,
            folderRelative: targetRel
        )
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: documentURL(for: item), to: destination)
        } catch {
            lastErrorMessage = error.localizedDescription
            return
        }
        var moved = item
        moved.relativePath = targetRel.isEmpty
            ? destination.lastPathComponent
            : targetRel + "/" + destination.lastPathComponent
        moved.fileName = destination.lastPathComponent
        moved.folderID = folderID
        rebuildDocumentLibrary(overrides: [moved.relativePath ?? "": moved])
    }

    func documentRenameVideo(_ videoID: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let item = video(with: videoID) else { return }
        let safe = Self.safeComponent(trimmed)
        guard !safe.isEmpty else {
            lastErrorMessage = "标题里有不可用的字符"
            return
        }
        let ext = (item.fileName as NSString).pathExtension
        let folderRel = item.relativePath.map { ($0 as NSString).deletingLastPathComponent } ?? ""
        // 改名到同一个名字时不能把自己当成重名副本（否则会变成「山间 2.mp4」）
        let source = documentURL(for: item)
        let destination = uniqueDestination(base: safe, ext: ext, folderRelative: folderRel, excluding: source)
        guard destination.standardizedFileURL != source.standardizedFileURL else { return }
        do {
            try FileManager.default.moveItem(at: documentURL(for: item), to: destination)
        } catch {
            lastErrorMessage = error.localizedDescription
            return
        }
        var renamed = item
        renamed.title = safe
        renamed.fileName = destination.lastPathComponent
        renamed.relativePath = folderRel.isEmpty
            ? destination.lastPathComponent
            : folderRel + "/" + destination.lastPathComponent
        renamed.modifiedAt = Date()
        rebuildDocumentLibrary(overrides: [renamed.relativePath ?? "": renamed])
    }

    func documentRefreshMetadata(_ videoID: UUID) async {
        guard let item = video(with: videoID) else { return }
        let url = documentURL(for: item)
        let duration = await VideoImporter.duration(of: url)
        let thumbnail = await ThumbnailService.generateCover(forVideoAt: url, at: 0)
        guard let index = videos.firstIndex(where: { $0.id == videoID }) else { return }
        if duration.isFinite, duration > 0 { videos[index].duration = duration }
        if let thumbnail { videos[index].thumbnailName = thumbnail }
        videos[index].fileSize = files.fileSize(relativePath: item.relativePath, fallback: item.fileName)
        videos[index].modifiedAt = Date()
        persist()
    }

    // MARK: - 外部写入 / 工具

    /// 「文档即库」下外部文件本来就在库里，扫一遍重建就是全部工作，返回新增条数。
    func documentReconcile() async -> Int {
        let before = Set(videos.compactMap(\.relativePath))
        rebuildDocumentLibrary()
        backfillDocumentMetadata()
        let after = Set(videos.compactMap(\.relativePath))
        return after.subtracting(before).count
    }

    /// 文件名 / 文件夹名里不能带路径分隔符（FAT 上还禁 `:`），统一换成 `-`。
    static func safeComponent(_ text: String) -> String {
        var name = text
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix(".") { name = "-" + name.dropFirst() }
        if name.count > 120 { name = String(name.prefix(120)) }
        return name
    }

    /// 目标目录里不重名的文件名（重名加「 2」「 3」…）。
    func uniqueFileName(
        base: String,
        ext: String,
        inFolderRelative folderRel: String,
        excluding excluded: URL? = nil
    ) -> String {
        let folderURL = folderRel.isEmpty
            ? files.libraryRoot
            : files.libraryFileURL(relativePath: folderRel)
        let fm = FileManager.default
        let safeBase = base.isEmpty ? "视频" : base
        let suffix = ext.isEmpty ? "" : "." + ext
        var candidate = safeBase + suffix
        var counter = 2
        while fm.fileExists(atPath: folderURL.appendingPathComponent(candidate).path),
              folderURL.appendingPathComponent(candidate).standardizedFileURL != excluded?.standardizedFileURL {
            candidate = "\(safeBase) \(counter)" + suffix
            counter += 1
        }
        return candidate
    }

    func uniqueDestination(
        base: String,
        ext: String,
        folderRelative: String,
        excluding excluded: URL? = nil
    ) -> URL {
        let name = uniqueFileName(base: base, ext: ext, inFolderRelative: folderRelative, excluding: excluded)
        return folderRelative.isEmpty
            ? files.libraryRoot.appendingPathComponent(name)
            : files.libraryFileURL(relativePath: folderRelative + "/" + name)
    }

    static let videoExtensions: Set<String> = ExternalLibraryScanner.videoExtensions
}

extension VideoFileStore {
    /// 视频文件大小：文档布局按相对路径取，老布局按 Media 里的文件名取。
    func fileSize(relativePath: String?, fallback fileName: String) -> Int64 {
        let url = relativePath.map { libraryFileURL(relativePath: $0) } ?? videoURL(for: fileName)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
