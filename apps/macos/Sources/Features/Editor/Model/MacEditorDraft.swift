import AppKit
import AVFoundation
import Foundation
import LeogotoPlayCore

/// 时间轴上的一个片段：某条素材里的 [start, end] 区间。
/// V2.8.6 起时间轴上可以有多条素材，片段用 sourceID 指回项目素材。
struct MacClip: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// 素材（MacProjectMaterial / MacProjectMaterialFile 的 id）
    var sourceID: UUID?
    var start: Double
    var end: Double
    /// 同一次拖入的一组素材共享同一个 group id：时间轴上组内无缝连成一条，
    /// 但每段仍是独立片段（可单独裁剪 / 分割 / 拖动）
    var groupID: UUID?
    /// 用户顺时针旋转的圈数（0…3）。可选是为了兼容旧草稿：老 JSON 里没有这个键。
    var rotationTurns: Int?
    /// 播放速度（0.25…10）。可选是为了兼容旧草稿：老 JSON 里没有这个键，按 1 倍处理。
    var speed: Double?
    /// 这一段自己的画面裁剪框。可选是为了兼容旧草稿：没有就按不裁剪处理。
    var crop: MacCropData?

    /// 归一化裁剪框（相对摆正 + 用户旋转后的画面，原点左上）；没有裁剪时是整块画面。
    var cropRect: CGRect { crop?.rect ?? CGRect(x: 0, y: 0, width: 1, height: 1) }
    var hasCrop: Bool {
        let r = cropRect
        return r.minX > 0.0005 || r.minY > 0.0005 || r.width < 0.9995 || r.height < 0.9995
    }

    /// 片段截取的源时长
    var duration: Double { max(0, end - start) }
    /// 归一化后的速度，越界值一律夹回 0.25…10
    var rate: Double { min(max(speed ?? 1, 0.25), 10) }
    /// 变速之后在时间轴 / 成片里占的时长
    var outputDuration: Double { duration / rate }
    /// 取模后的顺时针圈数，0 表示不旋转
    var rotation: Int { ((rotationTurns ?? 0) % 4 + 4) % 4 }
}

/// macOS 片段裁剪框（归一化，原点左上）。单独存四个 Double，避免依赖 CGRect 的编码格式。
struct MacCropData: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(rect: CGRect) {
        x = Double(rect.minX)
        y = Double(rect.minY)
        width = Double(rect.width)
        height = Double(rect.height)
    }
}

/// 缩略图槽位键（V2.8.6）：多素材时间轴里同一秒可能来自不同素材，
/// 所以缓存键必须带上片段 id，不能只按素材时间算槽位。
struct MacFilmKey: Hashable {
    var clipID: UUID
    var slot: Int
    /// V2.8.13：槽位间隔（毫秒）。每段的间隔 = 段时长 / 张数，裁剪后间隔会变，带上它避免复用旧帧
    var step: Int = 0

    static func token(_ step: Double) -> Int { Int((step * 1000).rounded()) }
}

/// macOS 剪辑草稿：V2.0~V2.8.5 的单素材现场（按视频库视频 id 存）。
/// V2.8.6 起现场改成整项目的 MacProjectRecord，这份只留着读旧数据做迁移。
struct MacEditorDraft: Codable, Equatable {
    var clips: [MacClip]
    var isMuted: Bool
    var updatedAt: Date
    /// 上次退出时播放头的位置（V2.7.12：从「最近编辑」进来要还原现场）
    var currentTime: Double?
    /// 上次退出时的缩放档位
    var zoomLevel: Double?

    var outputDuration: Double { clips.reduce(0) { $0 + $1.outputDuration } }

    init(
        clips: [MacClip],
        isMuted: Bool,
        updatedAt: Date,
        currentTime: Double? = nil,
        zoomLevel: Double? = nil
    ) {
        self.clips = clips
        self.isMuted = isMuted
        self.updatedAt = updatedAt
        self.currentTime = currentTime
        self.zoomLevel = zoomLevel
    }

    private enum CodingKeys: String, CodingKey {
        case clips, isMuted, updatedAt, currentTime, zoomLevel
        // V2.0 的旧草稿只有一条裁剪区间，读的时候降级成单片段
        case trimStart, trimEnd
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        currentTime = try container.decodeIfPresent(Double.self, forKey: .currentTime)
        zoomLevel = try container.decodeIfPresent(Double.self, forKey: .zoomLevel)

        if let stored = try container.decodeIfPresent([MacClip].self, forKey: .clips), !stored.isEmpty {
            clips = stored
        } else {
            let start = try container.decodeIfPresent(Double.self, forKey: .trimStart) ?? 0
            let end = try container.decodeIfPresent(Double.self, forKey: .trimEnd) ?? 0
            clips = [MacClip(start: start, end: end)]
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(clips, forKey: .clips)
        try container.encode(isMuted, forKey: .isMuted)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(currentTime, forKey: .currentTime)
        try container.encodeIfPresent(zoomLevel, forKey: .zoomLevel)
    }
}

enum MacEditorDraftStore {
    private static let storageKey = "leogotoplay.mac.editor.drafts"

    private static func all() -> [String: MacEditorDraft] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let drafts = try? JSONDecoder().decode([String: MacEditorDraft].self, from: data)
        else { return [:] }
        return drafts
    }

    private static func write(_ drafts: [String: MacEditorDraft]) {
        guard let data = try? JSONEncoder().encode(drafts) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private static func key(for id: UUID) -> String { id.uuidString }

    static func draft(for videoID: UUID) -> MacEditorDraft? {
        all()[key(for: videoID)]
    }

    static func save(_ draft: MacEditorDraft, for videoID: UUID) {
        var drafts = all()
        drafts[key(for: videoID)] = draft
        write(drafts)
    }

    static func clear(for videoID: UUID) {
        var drafts = all()
        drafts.removeValue(forKey: key(for: videoID))
        write(drafts)
    }
}

// MARK: - 项目存档（V2.8.6：多素材时间轴 + 最近编辑保留现场）

/// 项目里的一条素材。`fileName` 相对 `Projects/<项目 id>/`；以 `/` 开头的表示直接引用原路径
/// （从视频库视频进来的素材不复制文件）。
struct MacProjectMaterialFile: Codable, Equatable, Identifiable {
    var id: UUID
    var fileName: String
    var title: String
    var duration: Double
    /// 沙盒里引用容器外的文件（桌面、外置盘）必须靠这条书签换临时访问权，
    /// 只记绝对路径的话，App 重启 / 重新签名后就读不到了（表现为素材拖不进时间轴）。
    var bookmark: Data? = nil
}

/// 容器外素材的临时访问权：沙盒里读桌面 / 外置盘的文件，必须先用安全书签
/// `startAccessingSecurityScopedResource()`，否则 `AVURLAsset` 读不到轨道
/// （表现就是素材永远处于「拖不进时间轴」的假死状态）。
enum SecurityScopedMaterials {
    private static var active: [UUID: URL] = [:]

    /// 优先按书签解析（文件被移动过也能找回来），解析不出来就退回存档里的绝对路径
    static func resolve(_ file: MacProjectMaterialFile, projectID: UUID) -> URL {
        let fallback = MacProjectStore.materialURL(for: file, projectID: projectID)
        guard let data = file.bookmark else { return fallback }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: [.withSecurityScope],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return fallback }
        if url.startAccessingSecurityScopedResource() {
            active[file.id] = url
        }
        return url
    }

    /// 用户重新指定文件后换一条新书签，旧的要先放手
    static func replace(_ id: UUID, with url: URL) {
        stop(id)
        if url.startAccessingSecurityScopedResource() {
            active[id] = url
        }
    }

    static func stop(_ id: UUID) {
        active[id]?.stopAccessingSecurityScopedResource()
        active[id] = nil
    }
}

extension Notification.Name {
    /// 项目重命名：首页改名后，已经开着的编辑窗口跟着更新标题
    static let macProjectRenamed = Notification.Name("leogotoplay.mac.projectRenamed")
}

extension MacProjectRecord {
    /// V6.10：最近编辑的源素材是否还在。视频库删了视频、或外部文件被移走，这里就变成 true，
    /// 卡片改为「媒体丢失」占位，不再联动删除记录。
    /// 素材是链接不是副本，所以按「全部素材都找不到」才算整条记录失效。
    var isSourceMissing: Bool {
        guard !materials.isEmpty else { return true }
        return materials.allSatisfy {
            !FileManager.default.fileExists(atPath: MacProjectStore.materialURL(for: $0, projectID: id).path)
        }
    }
}

/// 一个剪辑项目的完整现场：素材清单 + 时间轴片段 + 播放状态。
struct MacProjectRecord: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var materials: [MacProjectMaterialFile]
    var clips: [MacClip]
    var isMuted: Bool
    var currentTime: Double?
    var zoomLevel: Double?
    /// V2.8.14：缩略图间隔的基准时长（= 第一次拖进时间轴的那条视频的时长），旧存档没有就按首段时长算
    var filmAnchor: Double? = nil

    /// V6.13：自定义封面（缩略图文件名，存 ProjectThumbs）。nil 表示还没设过，
    /// 卡片按老规矩取首条素材的第一帧
    var coverFileName: String? = nil
    /// 选封面时点的那一帧在成片时间轴上的位置，再打开封面页时用它把选中态放回去
    var coverTime: Double? = nil

    var outputDuration: Double { clips.reduce(0) { $0 + $1.outputDuration } }

    /// V6.16：卡片封面取哪条素材的首帧 —— 优先「当前视频」= 时间轴第一段引用的素材，
    /// 时间轴还空着（只导入了素材）、或旧存档里的 sourceID 已经对不上素材时，
    /// 一律退回首条导入的素材，避免卡片因为脏 id 变灰底。
    var coverMaterialID: UUID? {
        if let id = clips.first?.sourceID, materials.contains(where: { $0.id == id }) {
            return id
        }
        return materials.first?.id
    }
}

enum MacProjectStore {
    private static var dataRoot: URL {
        #if DEBUG
        // 调试参数 `-dataRoot <dir>`：把项目存档整个指到临时目录，
        // 验证「缺源 / 导入」这类会写盘的行为时不去动用户自己的项目
        if let root = UserDefaults.standard.string(forKey: "dataRoot"), !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("LeoCool", isDirectory: true)
    }

    static var projectsRoot: URL { dataRoot.appendingPathComponent("Projects", isDirectory: true) }
    static var thumbsRoot: URL { dataRoot.appendingPathComponent("ProjectThumbs", isDirectory: true) }
    private static var indexURL: URL { dataRoot.appendingPathComponent("projects.json") }

    private static func ensureDirectories() {
        let fm = FileManager.default
        for dir in [dataRoot, projectsRoot, thumbsRoot] where !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func directory(for projectID: UUID) -> URL {
        projectsRoot.appendingPathComponent(projectID.uuidString, isDirectory: true)
    }

    static func materialURL(for file: MacProjectMaterialFile, projectID: UUID) -> URL {
        if file.fileName.hasPrefix("/") {
            return URL(fileURLWithPath: file.fileName)
        }
        return directory(for: projectID).appendingPathComponent(file.fileName)
    }

    /// 给容器外的素材存一条安全书签：下次启动靠它换回临时读写权
    static func bookmarkData(for url: URL) -> Data? {
        guard url.path.hasPrefix("/") else { return nil }
        return try? url.bookmarkData(options: [.withSecurityScope],
                                     includingResourceValuesForKeys: nil,
                                     relativeTo: nil)
    }

    static func thumbnailURL(for materialID: UUID) -> URL {
        thumbsRoot.appendingPathComponent("\(materialID.uuidString).jpg")
    }

    /// 项目自定义封面落盘位置（每个项目一张，重设时直接覆盖）
    static func coverURL(for projectID: UUID) -> URL {
        thumbsRoot.appendingPathComponent("\(projectID.uuidString)-cover.jpg")
    }

    /// 卡片要显示的那张封面：设过就用自定义封面，没设过退回「当前视频」的第一帧
    static func cover(for record: MacProjectRecord) -> NSImage? {
        if let name = record.coverFileName,
           let image = NSImage(contentsOf: thumbsRoot.appendingPathComponent(name)) {
            return image
        }
        if let id = record.coverMaterialID {
            return thumbnail(for: id)
        }
        return nil
    }

    /// V6.16：卡片专用异步封面解析 —— 自定义封面优先；没设过就取「当前视频」首帧，
    /// 缩略图缓存不在（老项目 / 缓存被清 / 异步生成还没落盘）就从源片现场抽一帧并写回。
    /// 抽帧放在后台，卡片不会卡住；这样灰底占位只在源片真的解不出画面时才出现。
    static func resolveCover(for record: MacProjectRecord) async -> NSImage? {
        if let name = record.coverFileName,
           let image = NSImage(contentsOf: thumbsRoot.appendingPathComponent(name)) {
            return image
        }
        guard let materialID = record.coverMaterialID,
              let material = record.materials.first(where: { $0.id == materialID })
        else { return nil }
        if let cached = thumbnail(for: materialID) { return cached }

        let url = materialURL(for: material, projectID: record.id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let frame: CGImage? = await Task.detached(priority: .utility) { () -> CGImage? in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            guard let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
            writeThumbnail(cg, for: materialID)
            return cg
        }.value
        guard let frame else { return nil }
        return NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
    }

    // MARK: 索引

    static func projects() -> [MacProjectRecord] {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([MacProjectRecord].self, from: data)
        else { return [] }
        return list.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// V6.16：最近编辑展示「项目里还有东西」的记录 —— 只要导入了素材就留一条，
    /// 哪怕一段都没拖上时间轴。之前只认 clips，导入完没上轨的项目在首页凭空消失。
    static func recentProjects() -> [MacProjectRecord] {
        projects().filter { !$0.materials.isEmpty || !$0.clips.isEmpty }
    }

    static func project(id: UUID) -> MacProjectRecord? {
        projects().first { $0.id == id }
    }

    /// 已经在剪的视频库视频（同一个文件只开一个项目）
    static func project(referencingFileAt path: String) -> MacProjectRecord? {
        projects().first { $0.materials.contains { $0.fileName == path } }
    }

    static func save(_ record: MacProjectRecord) {
        ensureDirectories()
        var list = projects()
        var updated = record
        updated.updatedAt = Date()
        if let index = list.firstIndex(where: { $0.id == record.id }) {
            list[index] = updated
        } else {
            list.append(updated)
        }
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: indexURL)
    }

    static func remove(_ projectID: UUID) {
        var list = projects()
        let materials = list.first { $0.id == projectID }?.materials ?? []
        list.removeAll { $0.id == projectID }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: indexURL)
        }
        try? FileManager.default.removeItem(at: directory(for: projectID))
        for material in materials {
            try? FileManager.default.removeItem(at: thumbnailURL(for: material.id))
        }
        try? FileManager.default.removeItem(at: coverURL(for: projectID))
    }

    /// 重命名（不刷新 updatedAt，避免首页按时间重排）
    static func rename(_ projectID: UUID, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = projects()
        guard let index = list.firstIndex(where: { $0.id == projectID }) else { return }
        list[index].title = trimmed
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: indexURL)
        NotificationCenter.default.post(
            name: .macProjectRenamed,
            object: nil,
            userInfo: ["id": projectID, "title": trimmed]
        )
    }

    // MARK: 新建

    /// 新项目默认标题：`11-27 (01)` —— 「月-日」+ 当天第几个项目（两位，从 01 起）
    static func defaultTitle(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M-d"
        let prefix = formatter.string(from: date)

        // 已经用掉的最大编号（改名过的项目也保留它的号，避免和还叫旧名的撞号）
        var maxIndex = 0
        for record in projects() where record.title.hasPrefix(prefix + " (") && record.title.hasSuffix(")") {
            let digits = record.title.dropFirst(prefix.count + 2).dropLast()
            if let number = Int(digits) { maxIndex = max(maxIndex, number) }
        }
        // 当天新建过几个（含已改名的），编号从它的下一个开始
        let calendar = Calendar.current
        let todayCount = projects().filter { calendar.isDate($0.createdAt, inSameDayAs: date) }.count
        let next = max(maxIndex, todayCount) + 1
        return "\(prefix) (\(String(format: "%02d", next)))"
    }

    static func newBlankProject() -> MacProjectRecord {
        MacProjectRecord(
            id: UUID(),
            title: defaultTitle(),
            createdAt: Date(),
            updatedAt: Date(),
            materials: [],
            clips: [],
            isMuted: false,
            currentTime: nil,
            zoomLevel: nil
        )
    }

    /// 视频库视频进剪辑：一条引用原文件的素材；旧单素材草稿迁移成片段表
    /// `fallbackDuration`：视频库里已经有这条视频的时长，第一次进来没有草稿时用它，
    /// 否则素材时长是 0，时间轴上会出现一段 0 长的片段（等于空时间轴）。
    static func newProject(libraryFile url: URL, title: String, videoID: UUID,
                           fallbackDuration: Double = 0) -> MacProjectRecord {
        let draftDuration = MacEditorDraftStore.draft(for: videoID)?.clips.reduce(0) { $0 + $1.duration } ?? 0
        let duration = draftDuration > 0.1 ? draftDuration : max(fallbackDuration, 0)
        let material = MacProjectMaterialFile(
            id: videoID,
            fileName: url.path,
            title: title,
            duration: duration,
            bookmark: bookmarkData(for: url)
        )
        var clips: [MacClip] = []
        if let draft = MacEditorDraftStore.draft(for: videoID), !draft.clips.isEmpty {
            clips = draft.clips.map { MacClip(sourceID: videoID, start: $0.start, end: $0.end) }
        } else {
            clips = [MacClip(sourceID: videoID, start: 0, end: duration)]
        }
        return MacProjectRecord(
            id: UUID(),
            title: defaultTitle(),
            createdAt: Date(),
            updatedAt: Date(),
            materials: [material],
            clips: clips,
            isMuted: MacEditorDraftStore.draft(for: videoID)?.isMuted ?? false,
            currentTime: MacEditorDraftStore.draft(for: videoID)?.currentTime,
            zoomLevel: MacEditorDraftStore.draft(for: videoID)?.zoomLevel
        )
    }

    // MARK: 素材文件

    /// 导入一条本地视频：只记原文件路径（链接，不复制一份到项目目录），顺手存一张首帧缩略图。
    /// 项目里存的是绝对路径，源文件被移走 / 删掉时这条素材变成「媒体丢失」，不会带着项目一起坏。
    static func importMaterial(from url: URL, into projectID: UUID) async throws -> MacProjectMaterialFile {
        ensureDirectories()
        let id = UUID()
        let linked = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: linked.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let title = linked.deletingPathExtension().lastPathComponent
        // macOS AVFoundation 解不了 HEVC `hev1` 封装（-12906）。剪辑页是链接模式，
        // 不能改用户的原文件，所以这类素材复制一份到项目目录，把副本规范化成 hvc1 再链接。
        var playbackURL = linked
        var bookmark: Data? = bookmarkData(for: linked)
        if HEVCSampleEntryNormalizer.needsNormalization(at: linked) {
            let dir = directory(for: projectID)
            if !FileManager.default.fileExists(atPath: dir.path) {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let ext = linked.pathExtension.isEmpty ? "mp4" : linked.pathExtension
            let copy = dir.appendingPathComponent("\(id.uuidString).\(ext)")
            try? FileManager.default.removeItem(at: copy)
            do {
                try FileManager.default.copyItem(at: linked, to: copy)
                if HEVCSampleEntryNormalizer.normalize(at: copy) {
                    playbackURL = copy
                    bookmark = nil
                } else {
                    try? FileManager.default.removeItem(at: copy)
                }
            } catch {
                try? FileManager.default.removeItem(at: copy)
            }
        }
        let duration = await VideoImporter.duration(of: playbackURL)
        ensureThumbnail(for: id, url: playbackURL)
        return MacProjectMaterialFile(id: id, fileName: playbackURL.path, title: title,
                                      duration: duration, bookmark: bookmark)
    }

    // MARK: 缩略图（首帧）

    static func thumbnail(for materialID: UUID) -> NSImage? {
        guard let image = NSImage(contentsOf: thumbnailURL(for: materialID)) else { return nil }
        return image
    }

    static func writeThumbnail(_ image: CGImage, for materialID: UUID) {
        ensureDirectories()
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return }
        // V6.16：导入时的异步首帧生成和卡片自愈可能同时写同一张图，原子写避免写坏半张 jpg
        try? data.write(to: thumbnailURL(for: materialID), options: .atomic)
    }

    /// 没有缩略图就补一张首帧（异步，失败就算了）
    static func ensureThumbnail(for materialID: UUID, url: URL) {
        guard !FileManager.default.fileExists(atPath: thumbnailURL(for: materialID).path) else { return }
        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let frame = try? await generator.image(at: .zero) {
                writeThumbnail(frame.image, for: materialID)
            }
        }
    }
}
