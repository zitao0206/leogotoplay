import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// 编辑器数据源（macOS）：视频库视频，或从文件导入的视频。
struct MacEditorSource: Identifiable {
    let id: UUID
    let url: URL
    let title: String
    let libraryVideoID: UUID?

    init(id: UUID = UUID(), url: URL, title: String, libraryVideoID: UUID?) {
        self.id = id
        self.url = url
        self.title = title
        self.libraryVideoID = libraryVideoID
    }
}

/// 编辑页里的项目素材（V2.8.5）：只属于当前项目，独立于视频库
struct MacProjectMaterial: Identifiable, Equatable {
    let id: UUID
    let url: URL
    var title: String
    var duration: Double
}

/// 自动恢复也救不回来的导出失败：记录时间轴位置和对应片段，供「跳过该片段」重导
struct MacExportFailure: Equatable {
    let position: Double
    let clipIndex: Int?
    let clipID: UUID?
}

@MainActor

final class MacEditorModel: ObservableObject {
    /// 项目 id / 标题（V2.8.6：编辑页的代表从「一条素材」变成「一个项目」）
    @Published private(set) var projectID: UUID
    @Published private(set) var title: String
    /// 项目素材（V2.8.5 起只属于本项目，独立于视频库）
    @Published private(set) var materials: [MacProjectMaterial] = []
    /// 素材首帧缩略图
    @Published private(set) var materialThumbnails: [UUID: CGImage] = [:]

    let player = AVPlayer()

    @Published var clips: [MacClip] = []
    @Published var outputDuration: Double = 0
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var isMuted = false
    @Published var isLoading = false
    @Published var isExporting = false
    @Published var exportProgress: Double = 0
    /// 导出阶段说明（重试 / 降级时告诉用户「为什么进度没动」）
    @Published var exportStatusText: String?
    /// 这一轮导出是被用户取消的：调用方据此静默收尾，不要弹「导出失败」
    @Published var exportCancelled = false
    /// 取消令牌：SwiftUI 的 Task 取消不一定传得到 Core 的读写循环，按钮改用它直接喊停
    let exportCancelToken = ExportCancelToken()
    @Published var errorMessage: String?
    @Published var exportedURL: URL?
    /// 导出成功但有降级（例如音轨解不出来、只导了画面），弹框里用黄字说明
    @Published var exportNotice: String?
    /// 视频坏到自动恢复也救不回来时，记下失败位置和片段，弹框里提供「跳过该片段并导出」
    @Published var pendingExportFailure: MacExportFailure?
    @Published var canUndo = false
    /// 只有撤过至少一次、还有现场可恢复时才亮起
    @Published var canRedo = false
    /// 时间轴胶片（V2.7.4）：缩略图缓存，key 带片段 id（多素材时间轴同一秒可能来自不同素材）
    @Published private(set) var filmstrip: [MacFilmKey: CGImage] = [:]
    /// 缩放档位：0 = 默认（整段 t 秒取 8 张，间隔 t/8），＋1 档分母 ×1.5，－1 档间隔 ×2（t/4、t/2）
    @Published private(set) var zoomLevel: Double = 0
    /// 胶片缓存对应的间隔，间隔一变就整块作废
    private var filmstripInterval = 0.0

    /// 每条素材的轨道（按素材 id 缓存，第一次用到时才读）
    private struct MaterialTracks {
        let asset: AVURLAsset
        let videoTrack: AVAssetTrack?
        let audioTrack: AVAssetTrack?
        let audioRange: CMTimeRange
        /// 视频轨真实覆盖的范围（容器时长可能比它长，见 loadTracks 里的截断防护）
        var videoRange: CMTimeRange = .zero
        let transform: CGAffineTransform
        let duration: Double
        /// 源视频的像素尺寸（导出体积预估按它挑码率）
        var pixelSize: CGSize = .zero
        /// 源视频帧率
        var frameRate: Double = 30
        /// 源视频编码（"h264" / "hevc"）
        var codec: String = "h264"
        /// 源码率（kbps，按文件大小/时长粗算）
        var bitrateKbps: Double = 0
        /// 源文件字节数（导出面板「视频大小」用）
        var fileSize: Int64 = 0
    }
    private var materialTracks: [UUID: MaterialTracks] = [:]
    /// 哪些素材的 NV12 直读快路径会假报解码错（该素材用逐帧合成才稳定）：
    /// 记下来，下次同素材导出直接走慢路径，不用再白跑一遍几十万帧
    private var unreliableFastPathSources: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: MacEditorModel.fastPathBlacklistKey) ?? []
    )
    private static let fastPathBlacklistKey = "mac.export.fastPathUnreliableSources"

    private var undoStack: [[MacClip]] = []
    /// 撤销过的现场：点「重置」按后进先出恢复（和撤销正好相反）
    private var redoStack: [[MacClip]] = []
    private var timeObserver: Any?
    /// 重建 composition 期间屏蔽播放器的周期回调：新 item 在 seek 完成前会把时间报成 0，
    /// 不挡住的话切割完播放头会跳回第一帧，选中态也跟着跑到最左边那段
    private var isRebuildingPlayer = false
    private var endObserver: NSObjectProtocol?
    private var filmstripTask: Task<Void, Never>?
    /// 正在生成的槽位（滚动时复用，避免同一批帧被反复请求）
    private var pendingSlots: Set<MacFilmKey> = []
    /// 到货的帧先入缓冲，批量提交给视图，避免一帧一次重绘
    private var frameBuffer: [MacFilmKey: CGImage] = [:]
    /// 换档时用「最近邻帧」临时顶上的槽位：先上屏不空白，真实帧解出来后再换掉
    private var provisionalSlots: Set<MacFilmKey> = []
    private var flushTask: Task<Void, Never>?
    private var filmstripGenerator: AVAssetImageGenerator?
    private var filmstripGenerationID = 0

    // MARK: 帧缓存（V2.8.17）：以「素材 + 量化时间」为键，跨缩放档位复用

    /// 素材时间量化到 1/60s：不同档位取到同一时刻时共用一张图
    private static let frameQuantum = 1.0 / 60
    /// 内存上限（200×200 的 CGImage ≈ 160KB，500 张 ≈ 80MB）
    private static let frameCacheLimit = 500
    private static let frameCacheTrimCount = 100

    private struct SourceFrameKey: Hashable {
        let sourceID: UUID
        let tick: Int
    }

    private var sourceFrames: [SourceFrameKey: CGImage] = [:]
    private var sourceFrameOrder: [SourceFrameKey] = []

    private static func frameTick(_ seconds: Double) -> Int {
        Int((max(0, seconds) / frameQuantum).rounded())
    }

    private func cachedSourceFrame(_ sourceID: UUID, time: Double) -> CGImage? {
        sourceFrames[SourceFrameKey(sourceID: sourceID, tick: Self.frameTick(time))]
    }

    private func storeSourceFrame(_ image: CGImage, sourceID: UUID, time: Double) {
        let key = SourceFrameKey(sourceID: sourceID, tick: Self.frameTick(time))
        if sourceFrames[key] == nil {
            sourceFrameOrder.append(key)
            if sourceFrameOrder.count > Self.frameCacheLimit {
                let overflow = min(Self.frameCacheTrimCount, sourceFrameOrder.count - Self.frameCacheLimit)
                for stale in sourceFrameOrder.prefix(overflow) { sourceFrames[stale] = nil }
                sourceFrameOrder.removeFirst(overflow)
            }
        }
        sourceFrames[key] = image
    }

    /// 距 time 最近的已缓存帧（±tolerance 内，最多探 40 个刻度），用作换档时的占位图
    private func nearestSourceFrame(_ sourceID: UUID, time: Double, tolerance: Double) -> CGImage? {
        if let exact = cachedSourceFrame(sourceID, time: time) { return exact }
        let maxProbe = min(40, max(1, Int(tolerance / Self.frameQuantum)))
        for offset in 1...maxProbe {
            let delta = Double(offset) * Self.frameQuantum
            if let image = cachedSourceFrame(sourceID, time: time + delta) { return image }
            if let image = cachedSourceFrame(sourceID, time: time - delta) { return image }
        }
        return nil
    }
    private var timelineScrollOffset: CGFloat = 0

    /// 打开时的现场（load() 里消费）
    private let pendingClips: [MacClip]
    private let pendingTime: Double?
    private let pendingZoom: Double?
    /// V2.8.14：缩略图基准（第一次拖进时间轴的视频时长）
    private let pendingAnchor: Double?
    private let createdAt: Date
    private var didLoad = false

    init(project: MacProjectRecord) {
        projectID = project.id
        title = project.title
        pendingClips = project.clips
        pendingTime = project.currentTime
        pendingZoom = project.zoomLevel
        pendingAnchor = project.filmAnchor
        createdAt = project.createdAt
        isMuted = project.isMuted
        materials = project.materials.map { file in
            MacProjectMaterial(
                id: file.id,
                url: MacProjectStore.materialURL(for: file, projectID: project.id),
                title: file.title,
                duration: file.duration
            )
        }
        observePlayer()
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        filmstripTask?.cancel()
        filmstripGenerator?.cancelAllCGImageGeneration()
    }

    var hasClips: Bool { !clips.isEmpty }
    var hasMaterials: Bool { !materials.isEmpty }

    // MARK: - 时间轴缩放（V2.7.6：全部由缩略图间隔驱动）

    /// 正方形缩略图边长（= 轨道高度，MacTimelineView 的 trackHeight 用同一个常量）
    static let thumbnailSide: Double = 87
    /// 默认档：整段 t 秒取 8 张，即每 t/8 秒一张（从第一帧起算）
    static let thumbnailsAtDefault: Double = 8
    /// 缩小一档间隔 ×2：t/4、t/2（t/2 已是最小密度；再放大仍按 1.5 递进，逻辑不变）
    static let zoomOutStep: Double = 2
    static let maxZoomOutLevels: Double = 2
    /// 剪辑后为了保持「每秒像素不变」允许停到更稀的档位（界面上的缩小按钮仍只到 2 档）
    static let maxScaleOutLevels: Double = 5
    /// 放大一档按「当前档位 × 1.5」继续缩：t/(16·1.5)、t/(16·1.5²)…
    static let zoomInStep: Double = 1.5
    /// 最密：1/30s，即每秒 30 帧——到这一档就是极限
    static let minThumbnailInterval: Double = 1.0 / 30

    /// 时间轴可视宽度（由 MacTimelineView 上报，用于算可视窗口与内容落点）
    var timelineViewportWidth: CGFloat = 0
    /// 还原现场时希望时间轴滚到的播放头时间，视图拿到可视宽度后消费一次
    var restoredScrollTime: Double?

    /// 默认间隔：整段时长除以 8（只用于「每秒像素」这条全局尺度）
    /// V2.8.14：缩略图基准 —— 第一次拖进时间轴的那条视频的时长 t1，间隔固定为 t1/8；
    /// 之后拖进来的段按同一个间隔算张数（t2/(t1/8)），不再按整条时间轴摊 8 张
    @Published var filmAnchorDuration: Double?

    var baseThumbnailInterval: Double {
        let anchor = filmAnchorDuration ?? clips.first?.duration ?? outputDuration
        return max(anchor / Self.thumbnailsAtDefault, Self.minThumbnailInterval)
    }

    /// 当前间隔（秒）：由档位和整段时长算出来，不单独存，避免裁完片段后还留着旧时长的间隔
    var thumbnailInterval: Double {
        let base = baseThumbnailInterval
        let raw: Double
        if zoomLevel >= 0 {
            raw = base / pow(Self.zoomInStep, zoomLevel)
        } else {
            raw = base * pow(Self.zoomOutStep, -zoomLevel)
        }
        // 上限留宽一点：剪辑后为了「每秒像素不变」可能短暂越过按钮的缩小边界
        return min(max(raw, Self.minThumbnailInterval), base * pow(Self.zoomOutStep, Self.maxScaleOutLevels))
    }

    /// 每秒像素由间隔反推：一张正方形缩略图正好占一个间隔的宽度，胶片才严丝合缝
    var pixelsPerSecond: CGFloat { CGFloat(Self.thumbnailSide / thumbnailInterval) }
    private var pps: Double { Self.thumbnailSide / thumbnailInterval }

    var canZoomIn: Bool { thumbnailInterval > Self.minThumbnailInterval + 1e-9 }
    var canZoomOut: Bool { zoomLevel > -Self.maxZoomOutLevels + 1e-6 }

    /// 唯一缩放入口：档位与捏合都走这里
    func setZoomLevel(_ level: Double) {
        let base = baseThumbnailInterval
        // 剪辑后可能停在比按钮更稀的档位，捏合/按钮都不应该把它硬拽回来
        var lv = min(max(level, -max(Self.maxZoomOutLevels, -zoomLevel)), 0)
        if level > 0 {
            // 放大到 1/30s 就是极限，档位再高也夹住
            let ceiling = base > Self.minThumbnailInterval
                ? log(base / Self.minThumbnailInterval) / log(Self.zoomInStep)
                : 0
            lv = min(level, ceiling)
        }
        guard abs(lv - zoomLevel) > 1e-6 else { return }
        zoomLevel = lv
        updateVisibleWindow(offset: timelineScrollOffset)
    }

    /// 捏合手势给的是间隔本身，换算回档位
    func setThumbnailInterval(_ value: Double) {
        let base = baseThumbnailInterval
        guard value > 0, base > 0 else { return }
        let level = value <= base
            ? log(base / value) / log(Self.zoomInStep)
            : -log(value / base) / log(Self.zoomOutStep)
        setZoomLevel(level)
    }

    func zoomIn() { setZoomLevel(zoomLevel + 1) }
    func zoomOut() { setZoomLevel(zoomLevel - 1) }
    func resetZoom() { setZoomLevel(0) }

    // MARK: - 载入

    /// 读素材轨道 + 校验时间轴现场 + 还原播放头 / 缩放
    func load() async {
        guard !didLoad else { return }
        didLoad = true
        guard !materials.isEmpty || !pendingClips.isEmpty else { return }
        isLoading = true
        for material in materials {
            await loadTracks(for: material)
            loadThumbnail(for: material)
        }
        isLoading = false

        clips = validated(pendingClips)
        guard !clips.isEmpty else { return }
        rebuildComposition(preserveTime: pendingTime ?? 0)
        player.isMuted = isMuted
        filmstrip = [:]
        filmstripInterval = 0
        filmAnchorDuration = pendingAnchor ?? clips.first?.duration
        setZoomLevel(pendingZoom ?? 0)
        restoredScrollTime = pendingTime
        updateVisibleWindow(offset: timelineScrollOffset)
    }

    private func loadTracks(for material: MacProjectMaterial) async {
        let asset = AVURLAsset(url: material.url)
        var duration = max(material.duration, 0.1)
        if let cmDuration = try? await asset.load(.duration) {
            duration = max(CMTimeGetSeconds(cmDuration), 0.1)
        }
        let video = try? await asset.loadTracks(withMediaType: .video).first
        let audio = try? await asset.loadTracks(withMediaType: .audio).first
        // 容器时长 ≠ 视频轨真实长度的情况（录屏中断、下载半截、moov 被改坏）
        // 以前直接信容器时长：时间轴显示 30 分钟，插进 composition 只有 5 分钟，导出就跟着截断。
        var videoRange = CMTimeRange.zero
        if let video, let range = try? await video.load(.timeRange), range.duration > .zero {
            videoRange = range
            let mediaEnd = CMTimeGetSeconds(range.end)
            if mediaEnd > 0.1, mediaEnd < duration - 1.0 {
                let container = duration
                duration = mediaEnd
                errorMessage = T("该文件容器标注 {1}，实际视频轨只有 {2}，已按实际时长导入",
                                 container.timecode, mediaEnd.timecode)
            }
        }
        var audioRange = CMTimeRange.zero
        if let audio, let range = try? await audio.load(.timeRange) {
            audioRange = range
        }
        let transform = (try? await video?.load(.preferredTransform)) ?? .identity
        var pixelSize = CGSize.zero
        var frameRate: Double = 30
        var codec = "h264"
        if let video {
            if let natural = try? await video.load(.naturalSize) {
                // 按 preferredTransform 摆正后的显示尺寸，竖屏素材才不会算成横屏分辨率
                let box = CGRect(origin: .zero, size: natural).applying(transform)
                pixelSize = CGSize(width: max(2, abs(box.width)), height: max(2, abs(box.height)))
            }
            if let fps = try? await video.load(.nominalFrameRate), fps > 1 {
                frameRate = Double(fps)
            }
            if let formats = try? await video.load(.formatDescriptions), let first = formats.first,
               CMFormatDescriptionGetMediaSubType(first) == kCMVideoCodecType_HEVC {
                codec = "hevc"
            }
        }
        let fileSize = Int64((try? FileManager.default.attributesOfItem(atPath: material.url.path)[.size] as? Int) ?? 0)
        let bitrateKbps = duration > 0.1 ? Double(fileSize) * 8 / duration / 1000 : 0
        materialTracks[material.id] = MaterialTracks(
            asset: asset,
            videoTrack: video,
            audioTrack: audio,
            audioRange: audioRange,
            videoRange: videoRange,
            transform: transform,
            duration: duration,
            pixelSize: pixelSize,
            frameRate: frameRate,
            codec: codec,
            bitrateKbps: bitrateKbps,
            fileSize: fileSize
        )
        if let index = materials.firstIndex(where: { $0.id == material.id }) {
            materials[index].duration = duration
        }
    }

    /// 首帧缩略图：优先用项目目录里缓存的那张，没有就现取并写回
    private func loadThumbnail(for material: MacProjectMaterial) {
        if let image = MacProjectStore.thumbnail(for: material.id),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            materialThumbnails[material.id] = cg
            return
        }
        let id = material.id
        let url = material.url
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 400, height: 400)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let frame = try? await generator.image(at: .zero) {
                MacProjectStore.writeThumbnail(frame.image, for: id)
                self?.materialThumbnails[id] = frame.image
            }
        }
    }

    // MARK: - 素材

    /// 导入一条本地视频进项目（只进素材列表，不自动上时间轴，等用户拖）
    @discardableResult
    func importMaterial(from url: URL) async -> MacProjectMaterial? {
        do {
            let file = try await MacProjectStore.importMaterial(from: url, into: projectID)
            let material = MacProjectMaterial(
                id: file.id,
                url: MacProjectStore.materialURL(for: file, projectID: projectID),
                title: file.title,
                duration: file.duration
            )
            materials.append(material)
            if title == T("未命名项目") { title = file.title }
            await loadTracks(for: material)
            loadThumbnail(for: material)
            persist()
            return material
        } catch {
            errorMessage = T("导入失败：{1}", error.localizedDescription)
            return nil
        }
    }

    func material(id: UUID) -> MacProjectMaterial? {
        materials.first { $0.id == id }
    }

    /// 把素材拖进时间轴：按拖入顺序整段追加（时间轴依次排开）
    func appendMaterials(_ ids: [UUID], groupID: UUID? = nil) {
        let valid = ids.filter { id in
            materials.contains { $0.id == id } && materialTracks[id]?.videoTrack != nil
        }
        guard !valid.isEmpty else { return }
        // 空时间轴没有「每秒像素」可言，拿来换算档位会算出天价放大，这里单独回默认档
        let wasEmpty = clips.isEmpty
        let oldInterval = thumbnailInterval
        // 空时间轴：这一条视频就是缩略图基准（t1 → 间隔 t1/8）
        if wasEmpty, let first = valid.first, let duration = materialTracks[first]?.duration, duration > 0.05 {
            filmAnchorDuration = duration
        }
        pushUndo()
        var appended = false
        for id in valid {
            guard let duration = materialTracks[id]?.duration, duration > 0.05 else { continue }
            clips.append(MacClip(sourceID: id, start: 0, end: duration, groupID: groupID))
            appended = true
        }
        guard appended else {
            _ = undoStack.popLast()
            canUndo = !undoStack.isEmpty
            return
        }
        rebuildComposition(preserveTime: currentTime)
        if wasEmpty {
            setZoomLevel(0)
        } else {
            keepScale(oldInterval)
        }
        persist()
    }

    /// 删素材：连同引用它的片段一起删；素材文件留在项目目录里（只在删项目时清）
    func removeMaterials(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        materials.removeAll { ids.contains($0.id) }
        for id in ids {
            materialTracks[id] = nil
            materialThumbnails[id] = nil
        }
        let touchesTimeline = clips.contains { clip in
            guard let sourceID = clip.sourceID else { return false }
            return ids.contains(sourceID)
        }
        if touchesTimeline {
            let oldInterval = thumbnailInterval
            pushUndo()
            clips.removeAll { clip in
                guard let sourceID = clip.sourceID else { return false }
                return ids.contains(sourceID)
            }
            if clips.isEmpty { filmAnchorDuration = nil }
            rebuildComposition(preserveTime: currentTime)
            keepScale(oldInterval)
        }
        persist()
    }

    /// 拖到某个位置：把这一位移到 insertionIndex（插入前的下标）
    func moveClip(id: UUID, toInsertionIndex insertionIndex: Int) {
        guard let from = clips.firstIndex(where: { $0.id == id }) else { return }
        var target = min(max(insertionIndex, 0), clips.count)
        if from < target { target -= 1 }
        guard target != from else { return }
        pushUndo()
        let clip = clips.remove(at: from)
        clips.insert(clip, at: min(max(target, 0), clips.count))
        rebuildComposition(preserveTime: currentTime)
        persist()
    }

    // MARK: - 时间轴缩略图（V2.7.4：密度随缩放档位，只生成可视窗口）

    /// 视图上报可视窗口变化（滚动 / 缩放 / 窗口尺寸变化后调用），防抖后补帧
    func updateVisibleWindow(offset: CGFloat) {
        timelineScrollOffset = offset
        guard timelineViewportWidth > 1, outputDuration > 0.1 else { return }
        let interval = thumbnailInterval
        if abs(interval - filmstripInterval) > 1e-9 {
            filmstripInterval = interval
            requestFilmstrip(resetCache: true)
            return
        }
        requestFilmstrip()
    }

    /// 与 MacTimelineView 相同的内容落点规则：左端 0，片段起点就贴在面板左边
    private func timelineInset(pps: Double) -> CGFloat { MacTimelineView.leadingInset }

    /// 补帧入口：`resetCache` 只用于间隔变化（作废旧槽位、掐掉在飞的取帧）；
    /// 滚动只做防抖补帧，不打断已经在跑的批，避免来回滚动时反复取消重来
    private func requestFilmstrip(resetCache: Bool = false) {
        if resetCache {
            // V2.8.17：换档不再整块作废缓存——先用已缓存的素材帧（或最近邻帧）把新档位的槽位铺满，
            // 缺的那几张再异步补，所以缩小时看到的是旧图替换成新图，而不是一片空白闪烁
            filmstripGenerator?.cancelAllCGImageGeneration()
            pendingSlots.removeAll()
            provisionalSlots.removeAll()
            frameBuffer.removeAll()
            flushTask?.cancel()
            flushTask = nil
            let step = max(thumbnailInterval, Self.minThumbnailInterval)
            warmFilmstrip(fromCache: step)
            pruneFilmstrip(step: step)
            filmstripGenerationID += 1
        }
        let id = filmstripGenerationID
        filmstripTask?.cancel()
        filmstripTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.generateFilmstrip(generationID: id)
        }
    }

    /// 换档时把新槽位尽量用缓存帧填满（命中就立刻上屏）
    private func warmFilmstrip(fromCache step: Double) {
        guard !clips.isEmpty, !sourceFrames.isEmpty else { return }
        let token = MacFilmKey.token(step)
        var merged = filmstrip
        var filled = 0
        for clip in clips {
            guard let sourceID = clip.sourceID else { continue }
            for slot in Self.sourceSlots(from: clip.start, to: clip.end, step: step) {
                let key = MacFilmKey(clipID: clip.id, slot: slot, step: token)
                guard merged[key] == nil else { continue }
                let time = Double(slot) * step
                if let exact = cachedSourceFrame(sourceID, time: time) {
                    merged[key] = exact
                    filled += 1
                } else if let near = nearestSourceFrame(sourceID, time: time, tolerance: step / 2) {
                    merged[key] = near
                    provisionalSlots.insert(key)
                    filled += 1
                }
            }
        }
        if filled > 0 { filmstrip = merged }
    }

    /// 结构性编辑（切割 / 向左裁剪）后按「素材时间」把旧槽位搬到新槽位：
    /// 同一张画面在新片段的哪一格，就填到那一格，避免大片灰块和随后的闪烁。
    private func remapFilmstrip(clipID: UUID, oldStart: Double, newClip: MacClip, to newID: UUID? = nil) {
        let targetID = newID ?? newClip.id
        var moved: [MacFilmKey: CGImage] = [:]
        // 槽位按「素材时间」编号（slot·step 是源片里的绝对秒数），切割/裁剪不用重新编号，
        // 换到新片段的 id 下即可：两侧共用同一条刻度，缩略图在刀口处刚好被切断，不会错位。
        for (key, image) in filmstrip where key.clipID == clipID && key.step > 0 {
            let step = Double(key.step) / 1000
            let time = Double(key.slot) * step
            guard time >= newClip.start - step, time < newClip.end + step else { continue }
            moved[MacFilmKey(clipID: targetID, slot: key.slot, step: key.step)] = image
        }
        guard !moved.isEmpty else { return }
        var merged = filmstrip
        merged.merge(moved) { current, _ in current }
        filmstrip = merged
    }

    /// 槽位按素材绝对时间编号：第 k 格覆盖 [k·step, (k+1)·step)，与片段起点无关
    static func firstSourceSlot(_ start: Double, step: Double) -> Int {
        max(0, Int(floor(start / step + 1e-9)))
    }

    static func lastSourceSlot(_ end: Double, step: Double) -> Int {
        max(firstSourceSlot(end - 1e-9, step: step), Int(ceil(end / step - 1e-9)) - 1)
    }

    static func sourceSlots(from start: Double, to end: Double, step: Double) -> ClosedRange<Int> {
        let first = firstSourceSlot(start, step: step)
        let last = max(first, lastSourceSlot(end, step: step))
        return first...last
    }

    /// 旧档位的键已经没人渲染，条数过多时整批丢掉，只留当前档位
    private func pruneFilmstrip(step: Double) {
        let token = MacFilmKey.token(step)
        guard filmstrip.count > 400 else { return }
        let kept = filmstrip.filter { $0.key.step == token }
        if kept.count != filmstrip.count { filmstrip = kept }
    }

    /// 只解可视窗口 ± 一屏余量内的槽位；同档位下滚动复用缓存，不重复解码。
    /// 多素材（V2.8.6）：每个片段按自己的素材取帧，槽位键带上片段 id。
    private func generateFilmstrip(generationID: Int) async {
        guard timelineViewportWidth > 1, !clips.isEmpty else { return }
        let viewport = Double(timelineViewportWidth)
        let margin = max(2 * viewport / pps, 5)
        let visibleStart = Double(timelineScrollOffset - timelineInset(pps: pps)) / pps
        let visibleEnd = visibleStart + viewport
        let windowStart = max(0, visibleStart - margin)
        let windowEnd = visibleEnd + margin

        var cursor = 0.0
        var groups: [UUID: (asset: AVURLAsset, keys: [MacFilmKey], times: [Double])] = [:]
        for clip in clips {
            let clipStart = cursor
            let clipEnd = cursor + clip.duration
            cursor = clipEnd
            let from = max(windowStart, clipStart)
            let to = min(windowEnd, clipEnd)
            guard to > from, let sourceID = clip.sourceID,
                  let tracks = materialTracks[sourceID], tracks.videoTrack != nil else { continue }
            // V2.8.14：所有段共用同一个间隔（基准 t1/8，缩放档位在它上面乘倍数）
            let step = max(thumbnailInterval, Self.minThumbnailInterval)
            let token = MacFilmKey.token(step)
            // 槽位编号取「素材时间」绝对刻度：同一条素材切成的两段共用同一套槽位，
            // 刀口处不会重新起一格，缩略图是连续被切开的
            let absFrom = clip.start + (from - clipStart)
            let absTo = clip.start + (to - clipStart)
            let ownFirst = Self.firstSourceSlot(clip.start, step: step)
            let ownLast = Self.lastSourceSlot(clip.end, step: step)
            let first = max(ownFirst, Int(floor(absFrom / step)))
            let last = min(ownLast, Int(ceil(absTo / step)))
            guard last >= first else { continue }
            var group = groups[sourceID] ?? (asset: tracks.asset, keys: [], times: [])
            for slot in first...last {
                let key = MacFilmKey(clipID: clip.id, slot: slot, step: token)
                guard !pendingSlots.contains(key) else { continue }
                guard filmstrip[key] == nil || provisionalSlots.contains(key) else { continue }
                let time = Double(slot) * step
                // 缓存命中就直接上屏，不再走解码
                if let image = cachedSourceFrame(sourceID, time: time) {
                    provisionalSlots.remove(key)
                    frameBuffer[key] = image
                    continue
                }
                group.keys.append(key)
                group.times.append(time)
            }
            groups[sourceID] = group
        }
        guard !groups.isEmpty else { return }

        for (sourceID, group) in groups {
            guard !group.keys.isEmpty else { continue }
            pendingSlots.formUnion(group.keys)

            // 同一素材、同一时间可能被两个片段同时请求（复制成两段），同一次取帧要回填所有键
            var keysByTime: [String: [MacFilmKey]] = [:]
            var sourcesByKey: [MacFilmKey: (sourceID: UUID, time: Double)] = [:]
            var values: [NSValue] = []
            var seen: Set<String> = []
            for (key, seconds) in zip(group.keys, group.times) {
                sourcesByKey[key] = (sourceID: sourceID, time: seconds)
                let time = CMTime(seconds: max(0, seconds), preferredTimescale: 1800)
                let signature = "\(time.value)-\(time.timescale)"
                keysByTime[signature, default: []].append(key)
                guard !seen.contains(signature) else { continue }
                seen.insert(signature)
                values.append(NSValue(time: time))
            }

            let generator = AVAssetImageGenerator(asset: group.asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 200, height: 200)
            // 间隔可以细到 1/30s，容差跟着缩，避免相邻帧取重
            let tolerance = CMTime(seconds: min(0.05, thumbnailInterval / 3), preferredTimescale: 1800)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            filmstripGenerator = generator

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let lock = NSLock()
                var remaining = values.count
                generator.generateCGImagesAsynchronously(forTimes: values) { requested, image, _, _, _ in
                    let signature = "\(requested.value)-\(requested.timescale)"
                    if let keys = keysByTime[signature] {
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.pendingSlots.subtract(keys)
                            guard let image else { return }
                            // 素材帧缓存不受档位作废影响：即便这一批已经过期，解出来的帧也留着给下次换档用
                            for key in keys {
                                if let source = sourcesByKey[key] {
                                    self.storeSourceFrame(image, sourceID: source.sourceID, time: source.time)
                                }
                            }
                            guard self.filmstripGenerationID == generationID else { return }
                            for key in keys {
                                self.provisionalSlots.remove(key)
                                self.frameBuffer[key] = image
                            }
                            self.scheduleFrameFlush()
                        }
                    }
                    lock.lock()
                    remaining -= 1
                    let finished = remaining <= 0
                    lock.unlock()
                    if finished { continuation.resume() }
                }
            }
        }
        flushFrames()
    }

    /// 每 40ms 把缓冲里的帧一次性并进 filmstrip（一次发布 = 一次重绘）
    private func scheduleFrameFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard let self else { return }
            self.flushTask = nil
            self.flushFrames()
        }
    }

    private func flushFrames() {
        guard !frameBuffer.isEmpty else { return }
        var merged = filmstrip
        for (key, image) in frameBuffer { merged[key] = image }
        frameBuffer.removeAll()
        filmstrip = merged
    }

    /// 现场里的片段按素材时长校验，边界不对的一律丢掉
    private func validated(_ stored: [MacClip]) -> [MacClip] {
        var out: [MacClip] = []
        for clip in stored {
            let sourceID = clip.sourceID ?? materials.first?.id
            guard let sourceID, let duration = materialTracks[sourceID]?.duration, duration > 0.05 else { continue }
            let start = min(max(clip.start, 0), duration)
            let end = min(max(clip.end, 0), duration)
            guard end - start > 0.05 else { continue }
            out.append(MacClip(id: clip.id, sourceID: sourceID, start: start, end: end))
        }
        return out
    }

    // MARK: - 播放

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard outputDuration > 0 else { return }
        if currentTime >= outputDuration - 0.05 {
            seek(to: 0)
        }
        player.playImmediately(atRate: 1)
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), max(0, outputDuration))
        currentTime = clamped
        player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
        persist()
    }

    // MARK: - 编辑操作

    /// 撤销：片段表快照回退，退下来的现场压进重置栈
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        let oldInterval = thumbnailInterval
        redoStack.append(clips)
        clips = previous
        if clips.isEmpty { filmAnchorDuration = nil }
        canUndo = !undoStack.isEmpty
        canRedo = true
        rebuildComposition(preserveTime: currentTime)
        keepScale(oldInterval)
        persist()
    }

    /// 重置：撤销的反操作——把最近一次撤掉的现场按原样铺回来，可以一直恢复到最新
    func redo() {
        guard let next = redoStack.popLast() else { return }
        let oldInterval = thumbnailInterval
        undoStack.append(clips)
        if undoStack.count > 30 { undoStack.removeFirst() }
        clips = next
        if clips.isEmpty { filmAnchorDuration = nil }
        canUndo = true
        canRedo = !redoStack.isEmpty
        rebuildComposition(preserveTime: currentTime)
        keepScale(oldInterval)
        persist()
    }

    /// 在播放头处把当前片段切成两段
    func splitAtPlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let clip = clips[anchor.index]
        // 播放头正好压在片段端点（比如刚在这一刀切过）什么都不做，不弹提示
        guard anchor.sourceTime - clip.start > 0.05, clip.end - anchor.sourceTime > 0.05 else { return }
        pushUndo()
        // V2.7.13：左段沿用原 id，右段新建，切割只重画右段，不整条闪
        let right = MacClip(sourceID: clip.sourceID, start: anchor.sourceTime, end: clip.end, groupID: clip.groupID)
        clips[anchor.index] = MacClip(id: clip.id, sourceID: clip.sourceID, start: clip.start, end: anchor.sourceTime, groupID: clip.groupID)
        clips.insert(right, at: anchor.index + 1)
        // 右段换了 id，旧槽位不搬过去就会先灰一片再慢慢补图（用户看到的就是闪/消失）
        remapFilmstrip(clipID: clip.id, oldStart: clip.start, newClip: right, to: right.id)
        rebuildComposition(preserveTime: currentTime)
        requestFilmstrip()
        persist()
    }

    /// 播放头当前落在哪个片段（时间轴的选中框跟着它走）
    /// 是否选中了时间轴上的片段：点编辑区空白会取消，点时间轴/用工具按钮会重新选中
    @Published var isClipSelected = true
    /// 加一次就让时间轴滚回最左（向左分割后剩余内容顶头显示）
    @Published var scrollToStartToken = 0
    var currentClipIndex: Int? { isClipSelected ? clipAt(currentTime)?.index : nil }
    var clipCount: Int { clips.count }
    /// 播放头要落在某段「里面」（离两头都还有内容）才能裁剪：
    /// 刚 Cut 完播放头就压在刀口上，两边都裁不出东西，这时两个裁剪按钮都应该是灰的，
    /// 否则向右裁会把右段整段裁没、向左裁会把左段整段裁没。
    private var canTrimAtPlayhead: Bool {
        guard let anchor = clipAt(currentTime) else { return false }
        let clip = clips[anchor.index]
        return anchor.sourceTime - clip.start > 0.05 && clip.end - anchor.sourceTime > 0.05
    }
    var canTrimBefore: Bool { canTrimAtPlayhead }
    var canTrimAfter: Bool { canTrimAtPlayhead }

    /// 删除播放头所在的片段；删到一段不剩就回到「拖素材进来」的空状态
    func deleteClipAtPlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let oldInterval = thumbnailInterval
        pushUndo()
        clips.remove(at: anchor.index)
        if clips.isEmpty { filmAnchorDuration = nil }
        rebuildComposition(preserveTime: currentTime)
        keepScale(oldInterval)
        persist()
    }

    /// 向左裁剪（V2.7.17）：只裁「选中这一段」——把它从播放头处切掉左半，右半接着用，
    /// 前面、后面的片段一根汗毛都不动；播放指针停在（裁完后）这一段的起点。
    func trimBeforePlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let clip = clips[anchor.index]
        guard anchor.sourceTime - clip.start > 0.05, clip.end - anchor.sourceTime > 0.05 else { return }
        let oldInterval = thumbnailInterval
        pushUndo()
        let trimmed = MacClip(id: clip.id, sourceID: clip.sourceID, start: anchor.sourceTime, end: clip.end, groupID: clip.groupID)
        // 裁到只剩不到最短时长的碎屑，就当这整段被裁掉（用户看到的是「右边这段应该消失」）
        guard trimmed.duration >= Self.minClipDuration else {
            removeClipWithoutUndo(at: anchor.index)
            return
        }
        clips[anchor.index] = trimmed
        remapFilmstrip(clipID: clip.id, oldStart: clip.start, newClip: trimmed)
        // 播放头对准这一段的起点：它前面所有片段的时长之和
        let head = clips[..<anchor.index].reduce(0) { $0 + $1.duration }
        rebuildComposition(preserveTime: head)
        requestFilmstrip()
        keepScale(oldInterval)
        persist()
    }

    /// 向右裁剪（V2.7.17）：同样只裁「选中这一段」——从播放头处切掉右半，
    /// 后面的片段原地保留（整体往前接上）；播放指针停在原处（新的段末）。
    func trimAfterPlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let clip = clips[anchor.index]
        guard anchor.sourceTime - clip.start > 0.05, clip.end - anchor.sourceTime > 0.05 else { return }
        let oldInterval = thumbnailInterval
        pushUndo()
        let trimmed = MacClip(id: clip.id, sourceID: clip.sourceID, start: clip.start, end: anchor.sourceTime, groupID: clip.groupID)
        // 往右裁到几乎不留东西：整段删掉，不留一条几像素宽的碎条
        guard trimmed.duration >= Self.minClipDuration else {
            removeClipWithoutUndo(at: anchor.index)
            return
        }
        clips[anchor.index] = trimmed
        remapFilmstrip(clipID: clip.id, oldStart: clip.start, newClip: trimmed)
        rebuildComposition(preserveTime: currentTime)
        requestFilmstrip()
        keepScale(oldInterval)
        persist()
    }

    /// 短于这个时长的片段在时间轴上只会剩一条几像素的碎条，裁剪时直接整段去掉
    static let minClipDuration = 0.1

    /// 裁剪把一段裁没了：连段带缩略图一起清掉，播放头落在它原来的位置（已被前一段吸附）
    private func removeClipWithoutUndo(at index: Int) {
        let oldInterval = thumbnailInterval
        clips.remove(at: index)
        if clips.isEmpty {
            filmAnchorDuration = nil
            filmstrip = [:]
        } else {
            let head = clips[..<min(index, clips.count)].reduce(0) { $0 + $1.duration }
            rebuildComposition(preserveTime: min(currentTime, head))
        }
        requestFilmstrip()
        keepScale(oldInterval)
        persist()
    }

    /// 剪辑后把缩放换算回「每秒像素不变」的档位：剩下的时间轴只变短，不被重新拉伸
    private func keepScale(_ interval: Double) {
        guard outputDuration > 0.05, interval > 0 else { return }
        let base = baseThumbnailInterval
        let raw = interval <= base
            ? log(base / interval) / log(Self.zoomInStep)
            : -log(interval / base) / log(Self.zoomOutStep)
        let ceiling = base > Self.minThumbnailInterval
            ? log(base / Self.minThumbnailInterval) / log(Self.zoomInStep)
            : 0
        let level = raw > 0 ? min(raw, ceiling) : max(raw, -Self.maxScaleOutLevels)
        guard abs(level - zoomLevel) > 1e-6 else { return }
        zoomLevel = level
        updateVisibleWindow(offset: timelineScrollOffset)
    }

    private func pushUndo() {
        undoStack.append(clips)
        if undoStack.count > 30 { undoStack.removeFirst() }
        canUndo = true
        // 撤销之后再动一下时间轴，旧的「重置」分支就作废了
        if !redoStack.isEmpty {
            redoStack.removeAll()
            canRedo = false
        }
    }

    /// 输出时间 -> 落在哪个片段、对应源视频的哪一秒
    private func clipAt(_ outputTime: Double) -> (index: Int, sourceTime: Double)? {
        guard !clips.isEmpty else { return nil }
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            let end = cursor + clip.duration
            // 播放头正好压在片段交界（例如刚切完）时归右侧片段：
            // 切割后默认选中右边那一段，左侧自动变非选中
            if outputTime < end - 1e-6 || index == clips.count - 1 {
                let local = min(max(outputTime - cursor, 0), clip.duration)
                return (index, clip.start + local)
            }
            cursor = end
        }
        return nil
    }

    // MARK: - composition

    /// 按时间轴顺序把每条片段的素材拼成一条 composition（播放与导出共用）。
    /// 导出时如果静音，干脆不入音轨（省得再走 audioMix）。
    private func makeComposition(includeAudio: Bool = true,
                                 excludingClipID: UUID? = nil) -> (composition: AVMutableComposition, total: Double) {
        let composition = AVMutableComposition()
        // total 只统计「真的插进 composition 的时长」：源文件视频轨不够长时，
        // 时间轴数字和成片长度必须一致，不能各自算一套。
        var total: Double = 0
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return (composition, total)
        }
        // V2.9.0：音轨改成「有真实音频段才建」 —— 空音轨会让 AVAssetExportSession 直接
        // 以 AVFoundationErrorDomain -11838 收场（无声视频的时间轴以前根本导不出来）
        var compositionAudio: AVMutableCompositionTrack?

        var cursor = CMTime.zero
        var transformApplied = false
        for clip in clips {
            if clip.id == excludingClipID { continue }
            guard let tracks = tracks(for: clip), let videoTrack = tracks.videoTrack else { continue }
            if !transformApplied {
                compositionVideo.preferredTransform = tracks.transform
                transformApplied = true
            }
            // 源视频轨覆盖不到整段时（容器时长写着 30 分钟、轨道只到 5 分钟），
            // 按交集插，宁可如实变短也不留一段黑屏空档。
            let range = effectiveVideoRange(for: clip, tracks: tracks)
            try? compositionVideo.insertTimeRange(range, of: videoTrack, at: cursor)
            total += CMTimeGetSeconds(range.duration)

            if includeAudio, let audioTrack = tracks.audioTrack, tracks.audioRange.duration > .zero {
                let start = CMTimeMaximum(range.start, tracks.audioRange.start)
                let end = CMTimeMinimum(range.end, tracks.audioRange.end)
                if end > start {
                    if compositionAudio == nil {
                        compositionAudio = composition.addMutableTrack(
                            withMediaType: .audio,
                            preferredTrackID: kCMPersistentTrackID_Invalid
                        )
                    }
                    try? compositionAudio?.insertTimeRange(
                        CMTimeRange(start: start, end: end),
                        of: audioTrack,
                        at: cursor + (start - range.start)
                    )
                }
            }
            cursor = cursor + range.duration
        }

        return (composition, total)
    }

    /// 片段实际能插进 composition 的视频范围（导出失败位置映射也用它，保证两边口径一致）
    private func effectiveVideoRange(for clip: MacClip, tracks: MaterialTracks) -> CMTimeRange {
        var range = CMTimeRange(
            start: CMTime(seconds: max(0, clip.start), preferredTimescale: 600),
            duration: CMTime(seconds: max(0.01, clip.duration), preferredTimescale: 600)
        )
        if tracks.videoRange.duration > .zero {
            let clipped = range.intersection(tracks.videoRange)
            if clipped.duration > .zero { range = clipped }
        }
        return range
    }

    /// 导出的时间轴位置 → 具体片段（用于「跳过该片段并导出」）
    private func clip(atCompositionTime seconds: Double,
                      excludingClipID: UUID?) -> (index: Int, clip: MacClip)? {
        var cursor = 0.0
        var last: (index: Int, clip: MacClip)?
        for (index, clip) in clips.enumerated() {
            if clip.id == excludingClipID { continue }
            guard let tracks = tracks(for: clip), tracks.videoTrack != nil else { continue }
            let length = CMTimeGetSeconds(effectiveVideoRange(for: clip, tracks: tracks).duration)
            guard length > 0 else { continue }
            if seconds <= cursor + length + 1e-6 { return (index, clip) }
            cursor += length
            last = (index, clip)
        }
        return last
    }

    private func tracks(for clip: MacClip) -> MaterialTracks? {
        if let sourceID = clip.sourceID, let tracks = materialTracks[sourceID] {
            return tracks
        }
        guard let first = materials.first else { return nil }
        return materialTracks[first.id]
    }

    private func rebuildComposition(preserveTime: Double?) {
        player.pause()
        isPlaying = false
        guard !clips.isEmpty else {
            outputDuration = 0
            currentTime = 0
            filmstrip = [:]
            filmstripInterval = 0
            player.replaceCurrentItem(with: nil)
            return
        }

        let built = makeComposition()
        outputDuration = built.total
        guard built.composition.tracks(withMediaType: .video).first != nil else { return }

        // 播放指针停在用户原来的位置（裁剪后不留 0.02 秒的倒退感）；只有真正 seek 时
        // 才避开片的最后一帧，否则会黑屏/seek 不到
        let uiTarget = min(max(preserveTime ?? 0, 0), outputDuration)
        let seekTarget = min(uiTarget, max(0, outputDuration - 0.02))
        isRebuildingPlayer = true
        player.replaceCurrentItem(with: AVPlayerItem(asset: built.composition))
        player.isMuted = isMuted
        currentTime = uiTarget
        player.seek(
            to: CMTime(seconds: seekTarget, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = uiTarget
                self.isRebuildingPlayer = false
            }
        }
    }

    // MARK: - 存档 / 导出

    /// 把整项目现场（素材清单 + 片段表 + 播放状态）写回存档，最近编辑据此还原
    func persist() {
        guard !materials.isEmpty || !clips.isEmpty else {
            MacProjectStore.remove(projectID)
            return
        }
        let record = MacProjectRecord(
            id: projectID,
            title: title,
            createdAt: createdAt,
            updatedAt: Date(),
            materials: materials.map { material in
                MacProjectMaterialFile(
                    id: material.id,
                    fileName: storedFileName(for: material),
                    title: material.title,
                    duration: material.duration
                )
            },
            clips: clips,
            isMuted: isMuted,
            currentTime: currentTime,
            zoomLevel: zoomLevel,
            filmAnchor: filmAnchorDuration
        )
        MacProjectStore.save(record)
    }

    private func storedFileName(for material: MacProjectMaterial) -> String {
        let dir = MacProjectStore.directory(for: projectID).path
        let path = material.url.path
        if path.hasPrefix(dir + "/") {
            return material.url.lastPathComponent
        }
        return path
    }

    /// 导出画面/码率方案（V2.9.1）
    ///
    /// 以前用 `AVAssetExportPreset1280x720`，那是「固定码率档」：源码率再低也会按
    /// 720p 的高码率重灌一遍，于是 1080p 300MB 的片子导成 720p 反而 800MB。
    /// 现在码率跟着源码率走：目标码率 = 源码率 × (目标像素/源像素)^0.9，并且不超过源码率。
    func exportPlan(for quality: MacExportResolution,
                    frameRateChoice: MacExportFrameRate = .followSource,
                    bitrateChoice: MacExportBitrate = .recommended,
                    customMbps: Double = 0) -> VideoExporter.ExportPlan {
        let tracks = clips.first?.sourceID.flatMap { materialTracks[$0] }
            ?? materialTracks.values.first
        let srcW = max(2, Int(tracks?.pixelSize.width ?? 1920))
        let srcH = max(2, Int(tracks?.pixelSize.height ?? 1080))
        let srcFps = max(24, min(60, tracks?.frameRate ?? 30))
        let srcKbps = tracks?.bitrateKbps ?? 0
        let codec = tracks?.codec ?? "h264"

        let targetShortSide = quality.targetShortSide ?? Double(min(srcW, srcH))
        let shortSide = Double(min(srcW, srcH))
        let scale = min(1, targetShortSide / shortSide)
        let even = { (value: Double) in max(2, Int((value / 2).rounded()) * 2) }
        let width = even(Double(srcW) * scale)
        let height = even(Double(srcH) * scale)

        // 源码率优先；拿不到就给一个按像素量的兜底值
        let baseKbps = srcKbps > 0 ? srcKbps : Double(width * height) / 1000.0
        let areaRatio = (Double(width * height)) / (Double(srcW * srcH))
        var kbps = baseKbps * pow(min(1, areaRatio), 0.9)
        kbps = min(kbps, baseKbps)          // 推荐档绝不比源更费
        kbps = max(kbps, 700)               // 太低会糊，兜个底
        if codec == "h264" { kbps = min(kbps, 12_000) }

        // 用户手选的码率档：更低 / 更高 / 自定义（自定义按用户填的来，不再夹源码率）
        switch bitrateChoice {
        case .recommended:
            break
        case .lower:
            kbps = max(700, kbps * 0.6)
        case .higher:
            kbps = min(codec == "h264" ? 20_000 : 30_000, kbps * 1.6)
        case .custom:
            let custom = customMbps > 0 ? customMbps : kbps / 1000
            kbps = min(codec == "h264" ? 40_000 : 60_000, max(300, custom * 1000))
        }

        // 帧率只降不升：不插帧，选比源高的没有意义
        var fps = srcFps
        if case let .fps(value) = frameRateChoice, value > 0 {
            fps = min(srcFps, value)
        }

        return VideoExporter.ExportPlan(
            width: width,
            height: height,
            frameRate: fps,
            bitrate: Int(kbps * 1000),
            codec: codec
        )
    }

    /// 源帧率（给帧率菜单列选项用）
    var sourceFrameRate: Double {
        let tracks = clips.first?.sourceID.flatMap { materialTracks[$0] } ?? materialTracks.values.first
        return max(24, min(120, tracks?.frameRate ?? 30))
    }

    /// 源片的像素尺寸（「导入视频参数」那一行用）
    var sourcePixelSize: CGSize {
        let tracks = clips.first?.sourceID.flatMap { materialTracks[$0] } ?? materialTracks.values.first
        return tracks?.pixelSize ?? CGSize(width: 1920, height: 1080)
    }

    /// 首页重命名后同步编辑页顶部标题
    func applyRenamedTitle(_ newTitle: String) {
        title = newTitle
    }

    /// 源片编码（h264 / hevc）
    var sourceCodec: String {
        let tracks = clips.first?.sourceID.flatMap { materialTracks[$0] } ?? materialTracks.values.first
        return tracks?.codec ?? "h264"
    }

    /// 源片编码的展示名
    var sourceCodecLabel: String {
        sourceCodec == "hevc" ? "HEVC" : "H.264"
    }

    /// 源片码率（Mbps）
    var sourceBitrateMbps: Double {
        let tracks = clips.first?.sourceID.flatMap { materialTracks[$0] } ?? materialTracks.values.first
        return (tracks?.bitrateKbps ?? 0) / 1000
    }

    /// 源片的短边（默认分辨率档按它挑）
    var sourceShortSide: Double {
        min(sourcePixelSize.width, sourcePixelSize.height)
    }

    /// 「默认配置成源片参数」用的分辨率档：1080 附近→1080p、720 附近→720p，其它（含竖屏/方形）→原始
    var sourceMatchingQuality: MacExportResolution {
        let short = sourceShortSide
        if abs(short - 1080) <= 60 { return .p1080 }
        if abs(short - 720) <= 60 { return .p720 }
        if abs(short - 480) <= 40 { return .p480 }
        return .original
    }

    /// 源片容器：.mov 就默认 MOV，其余默认 MP4
    var sourceFormat: MacExportFormat {
        let path = clips.first?.sourceID
            .flatMap { id in materials.first(where: { $0.id == id }) }?
            .url.path.lowercased() ?? ""
        return path.hasSuffix(".mov") ? .mov : .mp4
    }

    /// 打开导出面板时的默认配置 = 源片参数（分辨率/帧率/码率/格式）
    func defaultExportOptions(title: String) -> MacExportOptions {
        var options = MacExportOptions.defaultOptions(title: title)
        options.quality = sourceMatchingQuality
        options.frameRate = .followSource
        options.bitrate = .recommended
        options.format = sourceFormat
        return options
    }

    /// 推荐档的码率（kbps），给「自定义」输入框做默认值
    func recommendedBitrateMbps(for quality: MacExportResolution) -> Double {
        Double(exportPlan(for: quality).bitrate) / 1_000_000
    }

    /// 导出面板的体积预估：直接用上面的码率方案 × 时长 + 128kbps 音轨，和实际产出基本一致
    func estimatedExportBytes(quality: MacExportResolution, duration: Double, options: MacExportOptions) -> Int64 {
        guard duration > 0 else { return 0 }
        let plan = exportPlan(for: quality,
                              frameRateChoice: options.frameRate,
                              bitrateChoice: options.bitrate,
                              customMbps: options.customMbps)
        // 「原始」档源码率本来就含音轨，再补 128kbps 会重复计算
        let audioKbps: Double = quality == .original ? 0 : 128
        let totalKbps = Double(plan.bitrate) / 1000 + audioKbps
        return Int64(totalKbps * 1000 * duration / 8)
    }

    /// 导出耗时预估（秒）：按「目标像素 × 帧率」折算硬件编码吞吐。
    /// 「原始」档只换封装，几乎不耗时；其它档随分辨率 / 帧率变化。
    func estimatedExportSeconds(quality: MacExportResolution, duration: Double, options: MacExportOptions) -> Double {
        guard duration > 0.1 else { return 0 }
        if quality == .original {
            // 换封装基本是磁盘 IO：按约 80 MB/s 估
            let bytes = estimatedExportBytes(quality: .original, duration: duration, options: options)
            return max(1, Double(bytes) / 80_000_000 + 0.5)
        }
        let plan = exportPlan(for: quality,
                              frameRateChoice: options.frameRate,
                              bitrateChoice: options.bitrate,
                              customMbps: options.customMbps)
        let pixelsPerSecond = Double(plan.width) * Double(plan.height) * max(1, plan.frameRate)
        // 硬件 H.264 编码吞吐约 260 MP/s，另加 15% 解码 / 合成开销
        let encodeSeconds = duration * pixelsPerSecond / 260_000_000
        return max(1, encodeSeconds * 1.15 + 0.5)
    }

    /// 源视频总大小：只算时间轴上真正用到的素材，多素材项目按文件累加
    var sourceSizeBytes: Int64 {
        var seen = Set<UUID>()
        var total: Int64 = 0
        for clip in clips {
            guard let id = clip.sourceID, seen.insert(id).inserted else { continue }
            total += materialTracks[id]?.fileSize ?? 0
        }
        guard total == 0 else { return total }
        // 时间轴还没铺内容时退回全部素材，面板里仍能看到一个有意义的大小
        return materials.reduce(Int64(0)) { $0 + (materialTracks[$1.id]?.fileSize ?? 0) }
    }

    /// 导出降级链：音轨解不出来 → 无声重导；NV12 直读路径假报解码错 → 换逐帧合成重导。
    /// 只有逐帧合成也解不出来，才交给上层提示「跳过该片段」。
    private func exportWithPlanOrSilentFallback(
        composition: AVMutableComposition,
        plan: VideoExporter.ExportPlan,
        fileType: AVFileType,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String?) {
        var repaired = false
        let recovery: @MainActor (ExportRecoveryInfo) -> Void = { _ in
            repaired = true
        }
        var notices: [String] = []

        let sourceKeys = Set(clips.compactMap { $0.sourceID?.uuidString })
        let skipFastPath = !sourceKeys.isDisjoint(with: unreliableFastPathSources)

        // 每一轮都从 0 渲染，但进度条不再往回跳：阶段说明负责讲清「为什么百分比停住了」
        func attempt(includeAudio: Bool, optimize: Bool, status: String?) async throws -> URL {
            exportStatusText = status
            return try await VideoExporter.exportWithPlan(
                composition: composition,
                plan: plan,
                fileType: fileType,
                useTrackTransform: true,
                includeAudio: includeAudio,
                optimizeForSpeed: optimize,
                cancelToken: exportCancelToken,
                progressHandler: progress,
                recoveryHandler: recovery
            )
        }

        let silentStatus = T("音轨无法解码，正在重新导出无声版本…")
        var url: URL?
        do {
            url = try await attempt(includeAudio: true, optimize: !skipFastPath, status: nil)
        } catch ExportError.audioDecodeFailed(let reason) {
            url = try await attempt(includeAudio: false, optimize: !skipFastPath, status: silentStatus)
            notices.append(T("源文件音轨无法解码（{1}），本片已跳过音频导出为无声版本", reason))
        } catch ExportError.videoDecodeFailed(let position, let detail, let canRetrySlow) {
            // 只有「快路径」才值得换条路重来：NV12 直读遇到个别 GOP 会把整段判成不可解，
            // 同一文件逐帧合成能正常解。已经在逐帧合成了还报错，重试同一条路只会白跑一遍。
            guard canRetrySlow else {
                throw ExportError.videoDecodeFailed(position: position, detail: detail, canRetrySlow: false)
            }
            repaired = false
            // 记下这个素材：下次不用再拿快路径试错
            unreliableFastPathSources.formUnion(sourceKeys)
            UserDefaults.standard.set(Array(unreliableFastPathSources), forKey: MacEditorModel.fastPathBlacklistKey)
            do {
                url = try await attempt(includeAudio: true, optimize: false,
                                        status: T("正在以兼容模式重新渲染…"))
                // 换成能解出画面的读取方式重导成功，对用户来说就是「损坏画面被修复了」
                repaired = true
            } catch ExportError.audioDecodeFailed(let reason) {
                url = try await attempt(includeAudio: false, optimize: false, status: silentStatus)
                notices.append(T("源文件音轨无法解码（{1}），本片已跳过音频导出为无声版本", reason))
            }
        }

        if repaired {
            notices.insert(T("已修复少量损坏画面"), at: 0)
        }
        guard let url else { throw ExportError.exportFailed("导出没有产出文件") }
        return (url, notices.isEmpty ? nil : notices.joined(separator: "\n"))
    }

    /// 取消当前导出：置位令牌，Core 的循环下一帧就会抛 .cancelled
    func cancelExport() {
        guard isExporting else { return }
        exportCancelToken.cancel()
        exportStatusText = T("正在取消导出…")
    }

    func export(quality: MacExportResolution = .p1080,
                fileType: AVFileType = .mp4,
                options: MacExportOptions? = nil,
                excludingClipID: UUID? = nil) async -> URL? {
        guard !clips.isEmpty, outputDuration > 0.1 else {
            errorMessage = T("时间轴里没有可导出的片段")
            return nil
        }
        guard !isExporting else { return nil }

        isExporting = true
        exportCancelToken.reset()
        exportProgress = 0
        exportNotice = nil
        exportStatusText = nil
        exportCancelled = false
        pendingExportFailure = nil
        defer {
            isExporting = false
            exportStatusText = nil
        }

        let built = makeComposition(includeAudio: !isMuted, excludingClipID: excludingClipID)
        guard built.total > 0.1 else {
            errorMessage = T("时间轴里没有可导出的片段")
            return nil
        }
        let plan = exportPlan(for: quality,
                              frameRateChoice: options?.frameRate ?? .followSource,
                              bitrateChoice: options?.bitrate ?? .recommended,
                              customMbps: options?.customMbps ?? 0)
        // 降级重导会从 0 再来一遍；进度条只许前进，别让用户以为任务被打回原点
        let progress: @MainActor (Double) -> Void = { [weak self] value in
            guard let self else { return }
            self.exportProgress = max(self.exportProgress, value)
        }
        do {
            let url: URL
            if quality == .original {
                // 原始：不重编码，换封装即可（体积≈源、最快）；素材编码混着来时退回重编码
                do {
                    url = try await VideoExporter.exportPassthrough(
                        composition: built.composition,
                        fileType: fileType,
                        progressHandler: progress
                    )
                } catch {
                    let result = try await exportWithPlanOrSilentFallback(
                        composition: built.composition,
                        plan: plan,
                        fileType: fileType,
                        progress: progress
                    )
                    url = result.0
                    exportNotice = result.1
                }
            } else {
                let result = try await exportWithPlanOrSilentFallback(
                    composition: built.composition,
                    plan: plan,
                    fileType: fileType,
                    progress: progress
                )
                url = result.0
                exportNotice = result.1
            }
            let expected = built.total
            let actual = (try? await AVURLAsset(url: url).load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            if expected > 1, actual > 0, actual < expected - max(2.0, expected * 0.005) {
                // 以前这里静默返回：文件短了也照样上报成功，用户只看到「30 分钟导成 5 分钟」。
                try? FileManager.default.removeItem(at: url)
                errorMessage = T("导出结果只有 {1}，时间轴是 {2}，已停止保存。多为源文件轨道数据不完整（容器时长与实际轨道不符），请重新导入或换一个源文件",
                                 actual.timecode, expected.timecode)
                return nil
            }
            exportedURL = url
            return url
        } catch ExportError.cancelled {
            // 用户点了「取消导出」：静默收尾，别弹「导出失败」
            exportCancelled = true
            exportProgress = 0
            return nil
        } catch ExportError.videoDecodeFailed(let position, _, _) {
            // 自动恢复也救不回来：记下位置和对应片段，弹框里让用户选择跳过该片段重导
            let mapped = clip(atCompositionTime: position, excludingClipID: excludingClipID)
            pendingExportFailure = MacExportFailure(position: position,
                                                    clipIndex: mapped?.index,
                                                    clipID: mapped?.clip.id)
            if let mapped {
                errorMessage = T("第 {1} 段在 {2} 处无法解码，已停止导出。可以跳过该片段后继续导出。",
                                 mapped.index + 1, position.timecode)
            } else {
                errorMessage = T("导出在 {1} 处遇到无法解码的画面，已停止导出。", position.timecode)
            }
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func observePlayer() {
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            Task { @MainActor in
                guard seconds.isFinite, !self.isRebuildingPlayer else { return }
                self.currentTime = min(max(0, seconds), self.outputDuration)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.isPlaying = false
                self.currentTime = self.outputDuration
            }
        }
    }
}
