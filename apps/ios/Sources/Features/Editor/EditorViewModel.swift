import AVFoundation
import SwiftUI
import LeogotoPlayCore

/// 剪辑器 ViewModel：分段式剪辑（分割 / 删除 / 变速 / 分段音量）+ 预览 + 导出。
///
/// 内部用一条 `AVMutableComposition` 把各段拼起来：预览和导出共用同一条 composition，
/// 所以播放看到的效果和导出的结果一致；变速用 `scaleTimeRange`、音量用 `AVAudioMix`。
@MainActor
final class EditorViewModel: ObservableObject {

    /// 剪辑来源：视频库已有视频，或从相册 / 文件临时导入的视频。
    struct Source {
        enum Kind {
            case library(VideoItem)
            /// draftID：相册草稿的稳定 id；草稿源视频已落盘到草稿目录时传 persistedURL。
            case temporary(URL, draftID: UUID?, persistedURL: URL?)
        }

        let kind: Kind
        let url: URL
        let title: String

        static func library(_ item: VideoItem) -> Source {
            Source(kind: .library(item), url: item.fileURL, title: item.title)
        }

        /// 相册新导入：还没有草稿，先进编辑器，退出时由 saveDraft 落盘。
        static func temporary(_ url: URL, title: String, draftID: UUID? = nil) -> Source {
            Source(kind: .temporary(url, draftID: draftID, persistedURL: nil), url: url, title: title)
        }

        /// 从最近编辑恢复相册草稿：url 指向已落盘的草稿源视频。
        static func restoredDraft(_ url: URL, title: String, draftID: UUID) -> Source {
            Source(kind: .temporary(url, draftID: draftID, persistedURL: url), url: url, title: title)
        }

        var libraryItem: VideoItem? {
            if case .library(let item) = kind { return item }
            return nil
        }

        var isTemporary: Bool {
            if case .temporary = kind { return true }
            return false
        }

        /// 草稿 id：视频库来源用 item.id，相册来源用创建时分配的 id。
        var draftID: UUID? {
            switch kind {
            case .library(let item): return item.id
            case .temporary(_, let draftID, _): return draftID
            }
        }

        /// 相册草稿是否已落盘（恢复进来时为真；新导入待保存时为假）。
        var persistedDraftURL: URL? {
            if case .temporary(_, _, let persistedURL) = kind { return persistedURL }
            return nil
        }
    }

    /// 一段素材：源文件里的 [start, end] 区间 + 倍速 + 音量。
    struct Clip: Identifiable, Equatable {
        var id = UUID()
        var start: Double
        var end: Double
        var speed: Double = 1
        var volume: Double = 1

        var sourceDuration: Double { max(0, end - start) }
        var outputDuration: Double { sourceDuration / max(speed, 0.01) }
    }

    /// 源片参数（V6.6.1 导出面板用）：尺寸按「转正后」的显示尺寸算，
    /// 竖屏视频的像素其实是横着存的，直接用 naturalSize 会算出横向的分辨率档位。
    struct SourceInfo {
        var displaySize: CGSize
        var frameRate: Double
        var bitrateMbps: Double
        var codec: String
        var container: IOSExportFormat
        /// V6.12：源片实际文件大小（字节）。probeSourceInfo 原本就读它算码率，这里顺手存下来，
        /// 导出面板「当前视频配置」最前面要显示成 `30M`。内部兜底构造没读盘，默认 0。
        var fileBytes: Int64 = 0

        var shortSide: Double { min(displaySize.width, displaySize.height) }
        var pixelText: String { "\(Int(displaySize.width))×\(Int(displaySize.height))" }

        /// 单位只用一位字母：30M / 1.2G；读不到大小时给个占位，不显示误导性的 0M
        var fileSizeText: String {
            guard fileBytes > 0 else { return "–" }
            let mb = Double(fileBytes) / 1_000_000
            if mb >= 1000 { return String(format: "%.1fG", mb / 1000) }
            if mb < 10 { return String(format: "%.1fM", mb) }
            return String(format: "%.0fM", mb)
        }
    }

    static func durationLabel(_ seconds: Double) -> String {
        String(format: "%.1fs", max(0, seconds))
    }

    static func speedLabel(_ speed: Double) -> String {
        if abs(speed - round(speed)) < 0.001 { return "\(Int(round(speed)))x" }
        if abs(speed * 10 - round(speed * 10)) < 0.001 {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2fx", speed)
    }

    let source: Source
    let player: AVPlayer

    /// 相册草稿源视频已落盘后的文件名。第一次落盘成功后记住，之后 saveDraft 重入
    /// 一律复用副本，不再从（可能已被 onDismiss 清理的）临时文件重新复制。
    private var persistedDraftFileName: String?

    @Published var duration: Double = 0
    /// 源素材是否带视频轨。false 就是纯音频（mp3 / m4a）：时间轴黑底音符条、预览留黑、导出成 m4a。
    @Published private(set) var hasVideoTrack = true
    @Published var clips: [Clip] = []
    @Published var selectedClipID: UUID?
    /// 播放头位置（源素材时间，用来画在时间轴上）
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var isAspectFill = true
    /// 胶片缓存每补上一帧就 +1，SwiftUI 靠它重绘时间轴（不再维护固定 8 格数组）
    @Published private(set) var frameRevision = 0
    @Published var isLoading = true
    @Published var isExporting = false
    @Published var exportProgress: Double = 0
    /// 用户已经点了「取消导出」，进度框据此切成「正在取消…」
    @Published var isCancellingExport = false
    /// 导出取消令牌：AVAssetExportSession 不看 Task.isCancelled，得显式传标记进去
    private let exportCancelToken = ExportCancelToken()
    @Published var errorMessage: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// 源片参数（导出面板「当前视频配置」那一行、以及默认档位都按它来）
    @Published private(set) var sourceInfo: SourceInfo?

    /// 一次可撤销的状态快照
    private struct Snapshot {
        var clips: [Clip]
        var selectedClipID: UUID?
        var currentTime: Double
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let historyLimit = 40

    // MARK: 胶片帧缓存（V6.18 一期）
    // key 仍是「源素材时间量化到 1/30s」的绝对 tick —— 与缩放档位无关，
    // 切割 / 撤销 / 变速后新胶片里的同一素材时刻仍能命中旧图，画面不会错。
    // 闪烁的根子不在这个 key，而在「取样时间点随 pps 漂移」：由时间轴把取样点
    // 吸附到离散档位格点（k·step）后，缩放换档时取样集合是嵌套的，跨档直接复用。
    private static let frameTickRate: Double = 30
    private static let frameCacheLimit = 1024
    /// 胶片缓存的内存预算。一格 @3x 约 200×200 的 RGBA ≈ 160KB，
    /// 旧实现只按「1024 张」封顶，最坏要占 160MB；长视频再叠上解码缓冲，
    /// 低端机很容易被系统直接杀掉。现在按字节淘汰，张数只当硬上限。
    private static let frameCacheBytes = 64 * 1024 * 1024
    private var filmstripCache: [Int: UIImage] = [:]
    /// 每张图占的字节数，用来算总预算
    private var filmstripCacheBytes: [Int: Int] = [:]
    private var filmstripCacheTotalBytes = 0
    /// LRU：命中的 tick 移到末尾，淘汰最久没用到的，基准帧不再被 FIFO 冲掉
    private var filmstripCacheOrder: [Int] = []
    private var frameRequestsInFlight: Set<Int> = []
    /// V6.52：常驻解码会话（同一个视频只解析一次容器），以及一个按「可视区优先」排队的待解队列
    private var stripSession: FrameStripSession?
    private var stripSessionURL: URL?
    private var stripQueue: [(tick: Int, source: Double)] = []
    private var stripBusy = false
    /// 批号：只用来让超时兜底认得出「我等的还是不是同一批」
    private var stripBatchID = 0
    /// 换档 / 片段结构变化时代次 +1，旧批次的解码回调一律丢弃（P0.5）
    private var filmstripGeneration = 0
    private var currentStepToken: Int?
    /// 当前档位一格代表的成片秒数，决定「借用邻帧」的半径
    private var currentStep: Double = 1.0 / 30
    /// 整段一张帧都没到时的兜底（首帧），避免灰格（P3）
    private var posterFrame: UIImage?
    /// 一批流式回调合并成一次重绘（P3）
    private var revisionTask: Task<Void, Never>?

    private var composition: AVMutableComposition?
    private var audioMix: AVAudioMix?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var isRebuilding = false
    /// 组装合成 / 程序化 seek 期间屏蔽播放器时间回调，避免 replaceCurrentItem 后的一帧 0 秒把播放头顶回去
    private var suppressTimeUpdates = false
    /// 连续 seek 时只认最后一次的回调
    private var seekGeneration = 0

    init(source: Source) {
        self.source = source
        // 恢复进来的相册草稿已经有落盘副本，记住文件名避免重入时重复落盘
        self.persistedDraftFileName = source.persistedDraftURL?.lastPathComponent
        // V6.8：剪辑页同样要能出声，静音拨片不再影响
        AudioSessionConfigurator.activate()
        self.player = AVPlayer(url: source.url)
        player.actionAtItemEnd = .pause
        observePlayer()
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    // MARK: - 派生状态

    /// 纯音频项目：导出走 m4a，界面上把画面区换成音频占位
    var isAudioSource: Bool { !hasVideoTrack }

    var selectedClip: Clip? {
        guard let selectedClipID else { return nil }
        return clips.first { $0.id == selectedClipID }
    }

    var selectedClipIndex: Int? {
        guard let selectedClipID else { return nil }
        return clips.firstIndex { $0.id == selectedClipID }
    }

    /// 剪辑后成片总时长（已经算进倍速）
    var outputDuration: Double {
        clips.reduce(0) { $0 + $1.outputDuration }
    }

    /// 播放头在「成片时间」上的位置（时间轴按成片时间画）
    var outputTime: Double {
        compositionTime(forSourceTime: currentTime) ?? 0
    }

    var minClipGap: Double {
        min(0.2, max(0.05, duration * 0.01))
    }

    var canExport: Bool {
        !clips.isEmpty && outputDuration > 0.1 && !isLoading && !isExporting
    }

    /// V6.7.18：时间轴至少保留一段，最后一段不允许删除
    var canDeleteClip: Bool { clips.count > 1 }

    // MARK: - 载入

    func load() async {
        isLoading = true
        let measured = await VideoImporter.duration(of: source.url)
        duration = max(measured, 0.01)
        hasVideoTrack = ((try? await AVURLAsset(url: source.url).loadTracks(withMediaType: .video))?.first) != nil
        let clip = Clip(start: 0, end: duration)
        clips = [clip]
        // 刚进页面不选中任何段，点时间轴或点功能键时才出现选中态
        selectedClipID = nil
        currentTime = 0

        // V4.0：有草稿就先还原上次的现场（分段、倍速、音量、播放头）
        // 相册来源草稿用独立 draftID 读；视频库来源 draftID 就是 item.id
        let draft = source.draftID.flatMap { EditorDraftStore.draft(forDraftID: $0) }
        var playhead: Double = 0
        if let restored = restoredClips(from: draft), let first = restored.first, let last = restored.last {
            clips = restored
            playhead = min(max(draft?.playhead ?? 0, first.start), last.end)
            currentTime = playhead
            isAspectFill = draft?.isAspectFill ?? isAspectFill
        }

        await rebuildComposition(playhead: playhead, resumePlayback: false)
        isLoading = false
        seek(sourceTime: playhead)

        await refreshFilmstrip()
        await probeSourceInfo()
    }

    /// 读源片的分辨率 / 帧率 / 码率 / 编码 / 容器，导出面板要显示这些
    private func probeSourceInfo() async {
        let asset = AVURLAsset(url: source.url)
        var display = CGSize(width: 1920, height: 1080)
        var fps: Double = 30
        var codec = "h264"

        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            let natural = (try? await track.load(.naturalSize)) ?? display
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let box = CGRect(origin: .zero, size: natural).applying(transform)
            display = CGSize(width: max(2, abs(box.width)), height: max(2, abs(box.height)))
            if let nominal = try? await track.load(.nominalFrameRate), nominal > 1 {
                fps = Double(nominal)
            }
            if let formats = try? await track.load(.formatDescriptions),
               let first = formats.first,
               CMFormatDescriptionGetMediaSubType(first) == kCMVideoCodecType_HEVC {
                codec = "hevc"
            }
        }

        let bytes = (try? FileManager.default.attributesOfItem(atPath: source.url.path)[.size] as? Int) ?? 0
        let mediaDuration = max(duration, 0.01)
        let bitrate = bytes > 0 ? Double(bytes) * 8 / mediaDuration / 1_000_000 : 0
        let container: IOSExportFormat = source.url.pathExtension.lowercased() == "mov" ? .mov : .mp4

        sourceInfo = SourceInfo(
            displaySize: display,
            frameRate: max(24, min(120, fps)),
            bitrateMbps: bitrate,
            codec: codec,
            container: container,
            fileBytes: Int64(bytes)
        )
    }

    /// 把草稿里的分段换成内部 Clip，顺便校验边界（视频被换过或时长变短就不认）
    private func restoredClips(from draft: EditorDraft?) -> [Clip]? {
        guard let draft, !draft.clips.isEmpty else { return nil }
        let mapped = draft.clips.compactMap { data -> Clip? in
            let start = min(max(data.start, 0), duration)
            let end = min(max(data.end, 0), duration)
            guard end - start > 0.05 else { return nil }
            return Clip(start: start, end: end,
                        speed: max(data.speed, 0.1),
                        volume: min(max(data.volume, 0), 1))
        }
        guard mapped.count == draft.clips.count, !mapped.isEmpty else { return nil }
        return mapped
    }

    // MARK: - 草稿

    /// 离开剪辑页时调用：只要打开过就存成草稿（V3.6 起「最近编辑」里一律是草稿，不再区分改没改过）
    /// V2.0.x：相册来源也存草稿——源视频落盘到草稿目录，不进视频库。
    /// V6.13：缩略图文件真的还在，这个名字才值得复用 / 快照。
    /// 视频库重建封面会换 UUID 并删掉旧图，盲信旧名字会把「灰底空块」写进草稿。
    private static func liveThumbnailName(_ name: String?) -> String? {
        guard let name, !name.isEmpty,
              FileManager.default.fileExists(atPath: VideoFileStore.shared.thumbnailURL(named: name).path)
        else { return nil }
        return name
    }

    func saveDraft() {
        guard let draftID = source.draftID else { return }
        // V6.15（1）：退出前再确认一次项目还有没有可用源片，没有就把自定义封面一起清掉
        dropCoverIfSourceGone()
        let fm = FileManager.default
        let files = VideoFileStore.shared
        let existing = EditorDraftStore.draft(forDraftID: draftID)
        let data = clips.map {
            EditorDraft.ClipData(start: $0.start, end: $0.end, speed: $0.speed, volume: $0.volume)
        }
        // 项目名一次定下来就不再变：同一条草稿再次进来还是叫 1205-01
        let projectTitle = existing?.title ?? EditorDraftStore.nextProjectName()
        // V6.15：load() 还没跑完就退出时 duration 仍是 0，存 nil 而不是把 0 写进草稿
        let recordedDuration: Double? = duration > 0.01 ? duration : nil

        // V6.15（3）：不再要求 duration > 0.1 且 clips 非空 —— 只要项目里有导入的视频
        // （源片还在），哪怕一段都没拖到时间轴上、或刚进页面就退出，也要留下这条编辑记录。
        // 视频库来源：文件名 / 缩略图都来自 item，草稿只存剪辑现场
        if let item = source.libraryItem {
            // V6.15（1）：源片被删了，封面一起清掉，记录留着显示「找不到源视频」
            guard fm.fileExists(atPath: item.fileURL.path) else {
                EditorDraftStore.clearCovers(forDraftID: draftID)
                return
            }
            // V6.13：封面文件可能已被视频库换名 / 清掉，先校验，失效就从源片现场重抽，
            // 别把死名字快照进草稿（否则卡片永远显示灰底摄像机占位）。
            let thumbName = Self.liveThumbnailName(item.thumbnailName)
                ?? ThumbnailService.generateCoverSync(forVideoAt: item.fileURL)
            EditorDraftStore.save(
                EditorDraft(
                    clips: data,
                    playhead: currentTime,
                    isAspectFill: isAspectFill,
                    updatedAt: Date(),
                    title: projectTitle,
                    duration: recordedDuration,
                    thumbnailName: thumbName,
                    sourceFileName: nil,
                    coverKey: coverKey
                ),
                draftID: draftID
            )
            return
        }

        // 相册来源：副本一旦落盘成功就记住文件名，后续 saveDraft 重入一律复用，
        // 不再从（可能已被 onDismiss 清理的）临时文件复制，避免删掉好副本。
        let sourceFileName: String?
        if let remembered = persistedDraftFileName,
           fm.fileExists(atPath: files.draftVideoURL(for: remembered).path) {
            // 已有完好副本：直接复用，不碰临时文件
            sourceFileName = remembered
        } else {
            // 首次落盘：源临时文件此时应还在
            let ext = source.url.pathExtension.isEmpty ? "mp4" : source.url.pathExtension
            let name = "\(draftID.uuidString).\(ext.lowercased())"
            sourceFileName = try? files.persistDraftVideo(from: source.url, fileName: name)
            if sourceFileName != nil { persistedDraftFileName = sourceFileName }
        }
        // V6.15（1）：临时文件和副本都不在 = 项目里已经没有视频，清封面、不写无源草稿
        guard let sourceFileName,
              fm.fileExists(atPath: files.draftVideoURL(for: sourceFileName).path) else {
            EditorDraftStore.clearCovers(forDraftID: draftID)
            return
        }

        // V6.13：旧快照失效（文件被删 / 换名）就重新抽，别一直复用死名字
        let thumbName = Self.liveThumbnailName(existing?.thumbnailName)
            ?? ThumbnailService.generateCoverSync(forVideoAt: files.draftVideoURL(for: sourceFileName))
        EditorDraftStore.save(
            EditorDraft(
                clips: data,
                playhead: currentTime,
                isAspectFill: isAspectFill,
                updatedAt: Date(),
                title: projectTitle,
                duration: recordedDuration,
                thumbnailName: thumbName,
                sourceFileName: sourceFileName,
                coverKey: coverKey
            ),
            draftID: draftID
        )
    }

    /// 时间轴取帧：成片时间 → 源素材时间 → 命中缓存。
    /// 借用半径跟着当前档位 step 走：粗档一格好几秒也能借到邻格旧帧，
    /// 细档一格 1/30s 也不会把半条片子认成同一张。全 miss 时退到首帧 poster。
    func frame(atOutputTime time: Double) -> UIImage? {
        guard !clips.isEmpty, outputDuration > 0.01 else { return nil }
        let out = min(max(time, 0), max(outputDuration - 0.001, 0))
        let src = sourceTime(forCompositionTime: out)
        return cachedFrame(
            atSourceTime: min(max(src, 0), max(duration - 0.01, 0)),
            tolerance: max(0.35, currentStep * 1.2)
        )
    }

    /// 进场 / 剪辑后只解首帧作 poster（并写进缓存），其余帧全部由时间轴按
    ///「可视窗口 + 当前档位」懒加载。V6.18：之前这里预取整条 9 个基准帧，
    /// 那些时间点不随档位走、缩放后基本命不中，白解码还和可视窗口抢解码队列。
    ///
    /// 这里刻意「不换代」：换代只交给 requestFrames 的档位变化（P0.5）。
    /// 缓存按源素材时间 tick 存，结构编辑前在飞的批次写的仍是正确源时刻的帧，
    /// 不会画错；而本方法和时间轴 .task 的 120ms 防抖存在先后竞态，若在这里
    /// 换代，晚到的这一代会误杀刚按新结构发出的取帧回调，且 .task 的 id 不含
    /// generation 不会再重启，那批帧就永久缺了。
    func refreshFilmstrip() async {
        guard !clips.isEmpty, outputDuration > 0.01, !isAudioSource else { return }
        let firstSource = sourceTime(forCompositionTime: 0)
        let clampedFirst = min(max(firstSource, 0), max(duration - 0.01, 0))
        await ThumbnailService.generateFramesStreaming(
            forVideoAt: source.url,
            times: [clampedFirst]
        ) { _, image in
            let frame = UIImage(cgImage: image)
            // 首帧与档位无关，不设 generation guard：换档换代也照样落地，
            // 保证任何时刻都至少有一张 poster 兜底，不出现灰格。
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.posterFrame = frame
                self.storeFrame(frame, atSourceTime: clampedFirst)
                self.scheduleRevisionBump()
            }
        }
    }

    /// 请求一批（已吸附到档位格点的）成片时间点上的胶片帧。
    /// V6.52：不再「每批新建 asset + generator」，改成常驻会话逐批提交，并按可视区优先级排队：
    /// - 滚动时每来一批新格子，先把队列里已经滚出屏幕的丢掉，新格子排到前面；
    /// - 一批只解到 48 张就交还给系统，期间不再插队取消，避免解一半被新批次打断反复重来；
    /// - 换档（缩放）才真正作废在途批次：旧档的时间点对新档已经没有意义（P0.5）。
    func requestFrames(atOutputTimes times: [Double], step: Double) {
        guard !clips.isEmpty, outputDuration > 0.01, !isAudioSource else { return }
        let token = Self.stepToken(step)
        if currentStepToken != token {
            // 首次进页面只是登记档位：此刻没有「旧档」在途批次需要作废，
            // 换代反而会清掉刚登记的在途 tick，让那批帧永远等不到回调。
            // 只有真正换档（已有登记档位）才换代作废在途批次。
            let isFirstRegistration = currentStepToken == nil
            currentStepToken = token
            currentStep = step
            if !isFirstRegistration {
                filmstripGeneration &+= 1
                frameRequestsInFlight.removeAll()
                stripQueue.removeAll()
                // 换档要真的停掉在飞的那一批，并且立刻释放泵：
                // 等它的回调回来再清 busy 的话，新档位的第一屏要白等好几秒。
                stripBatchID &+= 1
                stripBusy = false
                stripSession?.cancel()
            }
        }

        var pending: [(tick: Int, source: Double)] = []
        var seen: Set<Int> = []
        var needed: Set<Int> = []
        for outputTime in times {
            let out = min(max(outputTime, 0), max(outputDuration - 0.001, 0))
            let source = sourceTime(forCompositionTime: out)
            let clamped = min(max(source, 0), max(duration - 0.01, 0))
            let tick = Self.frameTick(clamped)
            needed.insert(tick)
            guard seen.insert(tick).inserted,
                  filmstripCache[tick] == nil,
                  !frameRequestsInFlight.contains(tick) else { continue }
            pending.append((tick, clamped))
        }

        // 滚出可视区的格子从队列里撤掉，把解码预算让给当前这一屏
        if !stripQueue.isEmpty {
            let stale = stripQueue.filter { !needed.contains($0.tick) }
            if !stale.isEmpty {
                stripQueue.removeAll { !needed.contains($0.tick) }
                for item in stale { frameRequestsInFlight.remove(item.tick) }
            }
        }
        for item in pending {
            stripQueue.append(item)
            frameRequestsInFlight.insert(item.tick)
        }
        // 上限兜底：极端快速拖动时别让队列无限长
        if stripQueue.count > 96 {
            let dropped = stripQueue.prefix(stripQueue.count - 96)
            for item in dropped { frameRequestsInFlight.remove(item.tick) }
            stripQueue.removeFirst(stripQueue.count - 96)
        }
        pumpFilmstripQueue()
    }

    /// 队列泵：一次只跑一批，跑完自动接下一批。
    /// 这样连续滚动时解码器始终在干活，不会像「每批都取消上一批」那样永远解不完第一张。
    /// 一批只取 6 张（不到一屏）：批次越大，换屏 / 换档的响应越慢，
    /// 2GB 的长视频上「一批解两秒」会让新滚进来的一屏一直排在旧批次后面。
    /// 6 张在实测里单批 250～380ms，滚动中一个格子的等待基本感觉不到。
    private func pumpFilmstripQueue() {
        guard !stripBusy, !stripQueue.isEmpty else { return }
        let url = source.url
        let session = stripSession(for: url)
        let batch = Array(stripQueue.prefix(6))
        stripQueue.removeFirst(batch.count)
        stripBusy = true
        stripBatchID &+= 1
        let batchID = stripBatchID
        let generation = filmstripGeneration
        let sourceTimes = batch.map(\.source)
        let tolerance = decodeTolerance(for: sourceTimes)

        session.request(times: sourceTimes, tolerance: tolerance) { index, image in
            guard sourceTimes.indices.contains(index) else { return }
            let frame = UIImage(cgImage: image)
            let sourceTime = sourceTimes[index]
            Task { @MainActor [weak self] in
                guard let self, self.filmstripGeneration == generation else { return }
                self.storeFrame(frame, atSourceTime: sourceTime)
                self.scheduleRevisionBump()
            }
        } onFinish: {
            Task { @MainActor [weak self] in
                guard let self, self.stripBatchID == batchID else { return }
                for item in batch { self.frameRequestsInFlight.remove(item.tick) }
                self.stripBusy = false
                if self.filmstripGeneration == generation {
                    self.pumpFilmstripQueue()
                }
            }
        }

        // 兜底：系统回调万一没回来（换档丢掉批次 / 素材异常），别让泵永远卡在 busy，
        // 否则时间轴后面再也取不到帧。6 秒足够解完一屏。
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard let self, self.stripBatchID == batchID, self.stripBusy else { return }
            for item in batch { self.frameRequestsInFlight.remove(item.tick) }
            self.stripBusy = false
            if self.filmstripGeneration == generation {
                self.pumpFilmstripQueue()
            }
        }
    }

    /// 同一个视频复用同一个会话：容器只解析一次，之后每批只提交时间点。
    private func stripSession(for url: URL) -> FrameStripSession {
        if let stripSession, stripSessionURL == url { return stripSession }
        stripSession?.cancel()
        // 胶片格 69pt，@3x 约 207px；给 200 够清晰又不变重
        let session = FrameStripSession(url: url, maximumSize: CGSize(width: 200, height: 200))
        stripSession = session
        stripSessionURL = url
        return session
    }

    /// 解码容差（V6.52）：决定「每张缩略图有多贵」的唯一开关。
    /// 实测 002.mp4（651s / 1080p）同一批 7 张：容差 2.0s 用 255ms，
    /// 容差 1.67s 就要 3824ms —— 因为容差一旦没覆盖到关键帧间隔，
    /// 系统得从更早的关键帧一路解码过来，一格的代价翻十几倍。
    /// 所以这里宁可比「一格的间隔」再宽一点，也别收得太紧：
    /// - 粗档（一格好几秒）：直接 2s，命中最邻近关键帧；
    /// - 细档：下限放到 0.5s，相邻两格偶尔同一张，也好过整条迟迟不出图。
    private func decodeTolerance(for sources: [Double]) -> Double {
        guard sources.count > 1 else { return 0.5 }
        var deltas: [Double] = []
        for index in 1..<sources.count {
            let delta = abs(sources[index] - sources[index - 1])
            if delta > 0 { deltas.append(delta) }
        }
        guard !deltas.isEmpty else { return 0.5 }
        let typical = deltas.sorted()[deltas.count / 2]
        return min(2.0, max(0.5, typical * 0.9))
    }

    /// 档位 token：step 已由时间轴吸附成离散值（base·2ⁿ），乘 1000 取整就是稳定档位号。
    /// 用它换代，避免 1/30、1/15 这类循环小数直接比较时抖出假换档。
    private static func stepToken(_ step: Double) -> Int {
        Int((max(step, 0.000001) * 1000).rounded())
    }

    /// P3：一批流式回调只让 frameRevision +1 一次。
    /// 24ms 的合并窗口 ≈ 一帧半，人眼看不出延迟，却能把「一屏 8 张帧陆续到达」
    /// 从 8 次整条胶片重算压成 1 次。
    private func scheduleRevisionBump() {
        guard revisionTask == nil else { return }
        revisionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard let self else { return }
            self.revisionTask = nil
            guard !Task.isCancelled else { return }
            self.frameRevision &+= 1
        }
    }

    private static func frameTick(_ seconds: Double) -> Int {
        Int((max(0, seconds) * frameTickRate).rounded())
    }

    /// 精确帧没解码好时，先从近到远借 ±tolerance 内最近的一帧顶上（P2.1 邻档借用），
    /// 借用半径跟着当前档位 step 走。命中一律 touch 到 LRU 末尾。
    ///
    /// V6.52：不再无条件退到首帧 poster —— 滚到中段时把整条胶片填成第 0 秒的画面，
    /// 等精确帧到达再整屏替换，正是用户说的「闪一下 / 像是没加载出来」。
    /// 只有目标时间本身就靠近片头（借用半径内）才用 poster 兜底，其余情况返回 nil，
    /// 由格子画同色占位底，等这一格的精确帧（通常几十毫秒）。
    private func cachedFrame(atSourceTime seconds: Double, tolerance: Double = 0) -> UIImage? {
        let tick = Self.frameTick(seconds)
        if let image = filmstripCache[tick] {
            touchFrame(tick)
            return image
        }
        // 半径按当前档位放宽，但封顶 300 tick（10s）：长视频缩到极限时
        // step 接近整片时长，不封顶会退化成上万次字典查找，反而卡住重绘。
        // 超出 10s 的借用画面差异本来就大，直接落到 poster 更一致。
        let radius = min(300, Int((tolerance * Self.frameTickRate).rounded()))
        if radius > 0 {
            for offset in 1...radius {
                if let image = filmstripCache[tick - offset] {
                    touchFrame(tick - offset)
                    return image
                }
                if let image = filmstripCache[tick + offset] {
                    touchFrame(tick + offset)
                    return image
                }
            }
        }
        return tick <= radius ? posterFrame : nil
    }

    /// 命中过的 tick 提到 LRU 末尾，基准帧不会被后来的一批帧 FIFO 冲掉。
    private func touchFrame(_ tick: Int) {
        guard filmstripCacheOrder.last != tick,
              let index = filmstripCacheOrder.firstIndex(of: tick) else { return }
        filmstripCacheOrder.remove(at: index)
        filmstripCacheOrder.append(tick)
    }

    /// 真 LRU：写入即 touch，超张数或超字节预算时淘汰最久没用到的 tick。
    private func storeFrame(_ image: UIImage, atSourceTime seconds: Double) {
        let tick = Self.frameTick(seconds)
        if let index = filmstripCacheOrder.firstIndex(of: tick) {
            filmstripCacheOrder.remove(at: index)
        }
        if let previous = filmstripCacheBytes.removeValue(forKey: tick) {
            filmstripCacheTotalBytes -= previous
        }
        let cost = Self.frameCost(image)
        filmstripCache[tick] = image
        filmstripCacheBytes[tick] = cost
        filmstripCacheTotalBytes += cost
        filmstripCacheOrder.append(tick)
        // 至少保留一张（当前播放头那一格），否则刚存进来就被自己淘汰掉
        while filmstripCacheOrder.count > 1,
              (filmstripCacheOrder.count > Self.frameCacheLimit
               || filmstripCacheTotalBytes > Self.frameCacheBytes) {
            let evicted = filmstripCacheOrder.removeFirst()
            filmstripCache[evicted] = nil
            if let reclaimed = filmstripCacheBytes.removeValue(forKey: evicted) {
                filmstripCacheTotalBytes -= reclaimed
            }
        }
    }

    /// 一张胶片帧大概占多少内存：优先按 CGImage 的实际行宽算，拿不到再退回 size × 4。
    private static func frameCost(_ image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }
        return Int(max(image.size.width, 1) * max(image.size.height, 1) * 4)
    }

    // MARK: - 播放控制

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard !clips.isEmpty, !isLoading else { return }
        if currentTime >= clips[clips.count - 1].end - 0.02 {
            seek(sourceTime: clips[0].start)
        }
        player.playImmediately(atRate: 1)
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// 拖动 / 点按时间轴：正在播放就先停住（只在真的在播时才动，轻点不播时无副作用）。
    func pauseForScrub() {
        guard isPlaying else { return }
        pause()
    }

    /// 后退 / 前进：按成片时间走一步（已经算进倍速和删除）。
    func step(by seconds: Double) {
        guard !clips.isEmpty else { return }
        seek(outputTime: outputTime + seconds)
    }

    /// 跳到某个成片时间。
    func seek(outputTime seconds: Double) {
        guard !clips.isEmpty else { return }
        let total = max(outputDuration, 0.001)
        // V6.7.17：允许指针真正落到片段 / 成片的最右边缘，不再固定留 1ms
        let clamped = min(max(0, seconds), total)
        seek(sourceTime: sourceTime(forCompositionTime: clamped))
    }

    /// 跳到某段素材时间；落在被删掉的空隙里就吸附到最近的段首。
    func seek(sourceTime seconds: Double) {
        guard !clips.isEmpty else { return }
        var target = min(max(0, seconds), duration)

        if let clip = clips.first(where: { target >= $0.start - 0.001 && target <= $0.end + 0.001 }) {
            // V6.7.17：片段右边缘也允许对齐；播放器仍停在成片末尾前 1ms 以保住最后一帧
            target = min(max(target, clip.start), clip.end)
        } else {
            let next = clips.first { $0.start > target }
            target = next?.start ?? (clips.last?.end ?? 0)
        }

        currentTime = target
        seekGeneration += 1
        let generation = seekGeneration
        suppressTimeUpdates = true
        if let compTime = compositionTime(forSourceTime: target) {
            let playerTime = min(compTime, max(0, outputDuration - 0.001))
            player.seek(
                to: CMTime(seconds: playerTime, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.seekGeneration == generation else { return }
                    self.currentTime = target
                    self.suppressTimeUpdates = false
                }
            }
        } else {
            suppressTimeUpdates = false
        }
    }

    /// 保证有一段被选中：优先用当前选中段（且播放头落在里面），否则选播放头所在或最近的一段。
    @discardableResult
    func ensureSelectedClip() -> Clip? {
        if let clip = selectedClip,
           currentTime >= clip.start - 0.001,
           currentTime <= clip.end + 0.001 {
            return clip
        }
        guard !clips.isEmpty else {
            selectedClipID = nil
            return nil
        }
        // V6.7.17：交界处跟 Mac 一样归右段，避免“站在分割线上却选中左边”
        if let index = clipIndex(atSourceTime: currentTime) {
            selectedClipID = clips[index].id
            return clips[index]
        }
        let nearest = clips.min { lhs, rhs in
            distance(from: currentTime, to: lhs) < distance(from: currentTime, to: rhs)
        }
        selectedClipID = nearest?.id
        return nearest
    }

    private func distance(from time: Double, to clip: Clip) -> Double {
        if time < clip.start { return clip.start - time }
        if time > clip.end { return time - clip.end }
        return 0
    }

    /// 点时间轴选区以外的地方时取消选中
    func clearSelection() {
        selectedClipID = nil
    }

    // MARK: - 撤销 / 重做

    private func pushHistory() {
        undoStack.append(Snapshot(clips: clips, selectedClipID: selectedClipID, currentTime: currentTime))
        if undoStack.count > historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
        syncHistoryFlags()
    }

    private func syncHistoryFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(Snapshot(clips: clips, selectedClipID: selectedClipID, currentTime: currentTime))
        syncHistoryFlags()
        apply(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(clips: clips, selectedClipID: selectedClipID, currentTime: currentTime))
        syncHistoryFlags()
        apply(next)
    }

    private func apply(_ snapshot: Snapshot) {
        clips = snapshot.clips
        selectedClipID = snapshot.selectedClipID
        if clips.isEmpty {
            pause()
            player.replaceCurrentItem(with: nil)
            composition = nil
            currentTime = 0
            return
        }
        currentTime = min(max(0, snapshot.currentTime), duration)
        let playhead = currentTime
        Task {
            await rebuildComposition(playhead: playhead)
            await refreshFilmstrip()
        }
    }

    func selectClip(_ id: UUID) {
        selectedClipID = id
        if let clip = clips.first(where: { $0.id == id }), !(currentTime >= clip.start && currentTime <= clip.end) {
            seek(sourceTime: clip.start)
        }
    }

    // MARK: - 剪辑操作

    /// 切点落在片段交界时归右段（Mac `clipAt` 的语义）。
    private func clipIndex(atSourceTime time: Double) -> Int? {
        guard !clips.isEmpty else { return nil }
        for (index, clip) in clips.enumerated() {
            if time < clip.end - 0.001 || index == clips.count - 1 {
                return time >= clip.start - 0.001 ? index : nil
            }
        }
        return nil
    }

    /// 在播放头处把所在的段一分为二（Mac 端逻辑：不做「挪到中点再切」，避免时间轴自己跳）。
    func split() {
        guard !clips.isEmpty else { return }
        let cut = currentTime
        // V6.7.16：跟 Mac 的 clipAt 一样，切点正好压在交界时归右侧片段；
        // 这样连点两次分割，第二次会落在右段起点，安静地什么都不做。
        guard let index = clipIndex(atSourceTime: cut) else { return }
        let clip = clips[index]
        // Mac 在端点上直接 return，不弹提示；iOS 也保持安静，避免连点分割冒错误框。
        if cut <= clip.start + 0.001 || cut >= clip.end - 0.001 {
            return
        }
        guard cut > clip.start + minClipGap, cut < clip.end - minClipGap else {
            errorMessage = L("时间段太短，无法再继续分割")
            return
        }
        // V6.7.16：只有真的在播时才冻结时钟；校验失败不会误停播放。
        // 复用 seek 的零容差定位，把 AVPlayer 钉在「界面上的切点」，
        // 避免暂停时观察器还落后一帧，重新播放时指针再往前窜一下。
        if isPlaying {
            pause()
            seek(sourceTime: cut)
        }
        // 分割前时间轴是否有选中态，不再影响结果
        var head = clip
        head.end = cut
        var tail = clip
        tail.id = UUID()
        tail.start = cut
        pushHistory()
        // V6.7.15：先把新片段表拼好，再一次性赋值。
        // 之前先写 head 再 insert，@Published 会先发一次「总时长只有左半段」的中间态，
        // 时间轴的 maxOffset 被这次中间态夹小，缩放后偏移就永久跳一段。
        var updated = clips
        updated[index] = head
        updated.insert(tail, at: index + 1)
        clips = updated
        // V6.7.18：指针原地不动，默认只选中右边新段，方便马上删除。
        // 两段拼起来和原片一致，所以不重建 composition、不重刷胶片，时间轴不会跳。
        selectedClipID = tail.id
    }

    /// 删除当前选中的段；没有选中时按播放头位置删（交界处归右段）。
    /// 播放头落到被删段原来的起点，且删除后不自动选中任何片段。
    func deleteSelectedClip() {
        // V6.7.18：至少保留一段，最后一段不允许删除
        guard canDeleteClip else { return }
        let index: Int
        if let selectedClipIndex {
            index = selectedClipIndex
        } else if let atPlayhead = clipIndex(atSourceTime: currentTime) {
            index = atPlayhead
        } else {
            return
        }
        deleteClip(at: index)
    }

    private func deleteClip(at index: Int) {
        guard canDeleteClip, clips.indices.contains(index) else { return }
        // 被删段在成片时间轴上的起点 = 它前面所有段的成片时长之和
        let deleteStart = clips.prefix(index).reduce(0) { $0 + $1.outputDuration }
        pushHistory()
        clips.remove(at: index)
        if clips.isEmpty {
            pause()
            player.replaceCurrentItem(with: nil)
            composition = nil
            currentTime = 0
            selectedClipID = nil
            return
        }
        let newTotal = outputDuration
        // V6.7.17：删到末尾时指针就贴新成片的右边缘，不再留 0.02
        let targetOutput = min(max(0, deleteStart), newTotal)
        selectedClipID = nil
        let playhead = sourceTime(forCompositionTime: targetOutput)
        currentTime = playhead
        Task {
            await rebuildComposition(playhead: playhead)
            await refreshFilmstrip()
        }
    }

    /// 当前段倍速（1 表示原速）。
    func setSpeed(_ speed: Double) {
        guard let index = selectedClipIndex else { return }
        guard abs(clips[index].speed - speed) > 0.001 else { return }
        pushHistory()
        clips[index].speed = min(max(0.25, speed), 5)
        Task {
            await rebuildComposition(playhead: currentTime)
            await refreshFilmstrip()
        }
    }

    /// 当前段音量（0…1）。
    func setVolume(_ volume: Double) {
        guard let index = selectedClipIndex else { return }
        guard abs(clips[index].volume - volume) > 0.001 else { return }
        pushHistory()
        clips[index].volume = min(max(0, volume), 1)
        Task { await rebuildComposition(playhead: currentTime) }
    }

    // MARK: - 时间映射

    /// 源素材时间 → composition 时间（被删掉的空隙返回 nil）
    func compositionTime(forSourceTime seconds: Double) -> Double? {
        var acc: Double = 0
        for clip in clips {
            if seconds >= clip.start - 0.001 && seconds <= clip.end + 0.001 {
                let local = min(max(seconds - clip.start, 0), clip.sourceDuration)
                return acc + local / clip.speed
            }
            acc += clip.outputDuration
        }
        return nil
    }

    /// composition 时间 → 源素材时间
    func sourceTime(forCompositionTime seconds: Double) -> Double {
        guard !clips.isEmpty else { return 0 }
        var acc: Double = 0
        for (index, clip) in clips.enumerated() {
            let end = acc + clip.outputDuration
            if seconds <= end || index == clips.count - 1 {
                let local = min(max(seconds - acc, 0), clip.outputDuration)
                return clip.start + local * clip.speed
            }
            acc = end
        }
        return clips[0].start
    }

    // MARK: - 组装 composition

    private func rebuildComposition(playhead: Double, resumePlayback: Bool? = nil) async {
        guard !clips.isEmpty else { return }
        if isRebuilding { return }
        isRebuilding = true
        defer { isRebuilding = false }

        let wasPlaying = resumePlayback ?? isPlaying
        let asset = AVURLAsset(url: source.url)
        let comp = AVMutableComposition()

        // 视频轨按需创建：mp3 这类纯音频素材只有音轨，时间轴照样能剪，
        // 预览画面留黑（由界面上的音频占位层负责）。
        let videoTrack = try? await asset.loadTracks(withMediaType: .video).first
        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first
        guard videoTrack != nil || audioTrack != nil else {
            errorMessage = L("该视频没有可用的视频轨道")
            return
        }
        var compVideo: AVMutableCompositionTrack?
        if let videoTrack {
            guard let track = comp.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                errorMessage = L("该视频没有可用的视频轨道")
                return
            }
            if let transform = try? await videoTrack.load(.preferredTransform) {
                track.preferredTransform = transform
            }
            compVideo = track
        }
        let compAudio = audioTrack == nil ? nil : comp.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        // 素材真实时长是插入的硬边界，区间越界会让导出直接失败（AVFoundationErrorDomain -11800）
        let loadedDuration = (try? await asset.load(.duration).seconds) ?? duration
        let mediaEnd = loadedDuration.isFinite && loadedDuration > 0 ? loadedDuration : duration
        let audioTimeRange = try? await audioTrack?.load(.timeRange)
        let audioStart = max(0, audioTimeRange?.start.seconds ?? 0)
        let audioEnd = audioTimeRange?.end.seconds ?? mediaEnd

        let parameters = compAudio.map { AVMutableAudioMixInputParameters(track: $0) }
        var cursor = CMTime.zero

        for clip in clips {
            let start = max(0, min(clip.start, mediaEnd))
            let end = min(clip.end, mediaEnd)
            guard end - start > 0.01 else { continue }

            let range = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                end: CMTime(seconds: end, preferredTimescale: 600)
            )
            if let compVideo, let videoTrack {
                do {
                    try compVideo.insertTimeRange(range, of: videoTrack, at: cursor)
                } catch {
                    errorMessage = L("组装视频轨失败：{1}", error.localizedDescription)
                    return
                }
            }

            // 音轨可能比视频短，只插入它真正覆盖到的部分，并保留段内偏移
            if let audioTrack, let compAudio {
                let aStart = max(start, audioStart)
                let aEnd = min(end, audioEnd)
                if aEnd - aStart > 0.01 {
                    let offset = CMTime(seconds: aStart - start, preferredTimescale: 600)
                    let audioRange = CMTimeRange(
                        start: CMTime(seconds: aStart, preferredTimescale: 600),
                        end: CMTime(seconds: aEnd, preferredTimescale: 600)
                    )
                    try? compAudio.insertTimeRange(audioRange, of: audioTrack, at: cursor + offset)
                }
            }

            // 倍速：把这整段的 composition 区间压缩 / 拉伸（音轨同上，保证音画同步）
            if abs(clip.speed - 1) > 0.001 {
                comp.scaleTimeRange(
                    CMTimeRange(start: cursor, duration: range.duration),
                    toDuration: CMTime(seconds: range.duration.seconds / clip.speed, preferredTimescale: 600)
                )
            }
            parameters?.setVolume(Float(clip.volume), at: cursor)
            cursor = cursor + CMTime(seconds: range.duration.seconds / clip.speed, preferredTimescale: 600)
        }

        if let parameters {
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            audioMix = mix
        } else {
            audioMix = nil
        }

        composition = comp
        let item = AVPlayerItem(asset: comp)
        item.audioMix = audioMix
        suppressTimeUpdates = true
        player.replaceCurrentItem(with: item)
        isPlaying = false

        seek(sourceTime: playhead)
        if wasPlaying {
            player.playImmediately(atRate: 1)
            isPlaying = true
        }
    }

    // MARK: - 导出（V6.6.1：先弹参数面板，和 Mac 端同一套参数）

    /// 面板默认配置 = 源片参数：分辨率挑与源匹配的档位，帧率跟随源，码率按源码率折算，
    /// 容器与编码跟源文件（和 Mac 端同一套口径）
    func defaultExportOptions() -> IOSExportOptions {
        // V6.31：默认落点读 Me → Cut 里的配置；选了视频库但 Library 已关时回退相册
        // （导出面板此时 allowLibrary=false，给不了视频库选项）
        var destination = IOSExportDestination(
            rawValue: UserDefaults.standard.string(forKey: PlaybackPrefs.exportDestinationKey) ?? ""
        ) ?? .album
        if destination == .library && !TabPrefs.isVisible(.list) {
            destination = .album
        }
        var options = IOSExportOptions(
            title: L("{1} 剪辑版", source.title),
            destination: destination,
            resolution: sourceMatchingResolution,
            frameRate: .followSource,
            bitrate: .recommended,
            customMbps: 0,
            format: sourceInfo?.container ?? .mp4,
            codec: IOSExportCodec(sourceCodec: sourceInfo?.codec ?? "h264")
        )
        // 上一次在面板里确认过的参数优先：分辨率 / 码率这些不再每次被源片覆盖
        IOSExportSettingsStore.apply(to: &options)
        if isAudioSource {
            options.exportsVideo = false
            options.exportsAudio = true
        }
        return options
    }

    /// 默认分辨率档：短边 1080 / 720 / 480 附近对应各档，其余（竖屏 / 方形 / 竖直 4K）→ 原始
    var sourceMatchingResolution: IOSExportResolution {
        IOSExportResolution(shortSide: sourceInfo?.shortSide ?? 1080)
    }

    /// 导出画面 / 码率方案：目标码率 = 源码率 × (目标像素/源像素)^0.9，且不超过源码率，
    /// 避免像 `AVAssetExportPreset1280x720` 那样把小片重新灌成大体积
    func exportPlan(for resolution: IOSExportResolution,
                    frameRateChoice: IOSExportFrameRate = .followSource,
                    bitrateChoice: IOSExportBitrate = .recommended,
                    customMbps: Double = 0,
                    codecChoice: IOSExportCodec? = nil) -> VideoExporter.ExportPlan {
        let info = sourceInfo ?? SourceInfo(
            displaySize: CGSize(width: 1920, height: 1080),
            frameRate: 30,
            bitrateMbps: 0,
            codec: "h264",
            container: .mp4
        )
        let srcW = max(2, Int(info.displaySize.width.rounded()))
        let srcH = max(2, Int(info.displaySize.height.rounded()))
        let srcFps = max(24, min(60, info.frameRate))
        let srcKbps = max(0, info.bitrateMbps) * 1000
        let srcCodec = info.codec
        // 面板里选了就按选的那一项导；没选（内部兜底）跟随源片编码
        let targetCodec = codecChoice ?? IOSExportCodec(sourceCodec: srcCodec)

        let shortSide = Double(min(srcW, srcH))
        let targetShortSide = resolution.targetShortSide ?? shortSide
        let scale = min(1, targetShortSide / shortSide)
        let even = { (value: Double) in max(2, Int((value / 2).rounded()) * 2) }
        let width = even(Double(srcW) * scale)
        let height = even(Double(srcH) * scale)

        let baseKbps = srcKbps > 0 ? srcKbps : Double(width * height) / 1000.0
        let areaRatio = Double(width * height) / Double(srcW * srcH)
        // 下限不能高过源码率：源码率本来就很低的小片，推荐档不该反而把它灌大
        let floorKbps = min(700, baseKbps)
        var kbps = baseKbps * pow(min(1, areaRatio), 0.9)
        kbps = min(kbps, baseKbps)
        kbps = max(kbps, floorKbps)
        if targetCodec == .h264 { kbps = min(kbps, max(12_000, floorKbps)) }
        // 源是 H.264、这次要导 HEVC：同画质大约只要七成码率，按这个折算才是真的更省空间。
        // 源本来就是 HEVC 就不再打折，免得 HEVC→HEVC 掉一代画质。
        if targetCodec == .hevc, srcCodec.lowercased() != "hevc" {
            kbps = max(floorKbps, kbps * 0.7)
        }

        switch bitrateChoice {
        case .recommended:
            break
        case .lower:
            kbps = max(floorKbps * 0.6, kbps * 0.6)
        case .higher:
            kbps = min(targetCodec == .h264 ? 20_000 : 30_000, kbps * 1.6)
        case .custom:
            let custom = customMbps > 0 ? customMbps : kbps / 1000
            kbps = min(targetCodec == .h264 ? 40_000 : 60_000, max(300, custom * 1000))
        }

        // 帧率只降不升：不插帧，选比源高的档位没有意义
        var fps = srcFps
        if case let .fps(value) = frameRateChoice, value > 0 {
            fps = min(srcFps, value)
        }

        return VideoExporter.ExportPlan(
            width: width,
            height: height,
            frameRate: fps,
            bitrate: Int(kbps * 1000),
            codec: targetCodec.coreValue
        )
    }

    /// 分辨率菜单当前值（和 Mac 端一致，直接标出具体像素）
    func resolutionTitle(_ resolution: IOSExportResolution) -> String {
        switch resolution {
        case .original:
            let plan = exportPlan(for: .original)
            return L("原始（{1}×{2}）", plan.width, plan.height)
        case .p1080: return "1920×1080p"
        case .p720: return "1280×720p"
        case .p480: return "854×480p"
        }
    }

    /// 帧率菜单当前值
    func frameRateTitle(_ choice: IOSExportFrameRate) -> String {
        if let value = choice.value { return IOSExportFrameRate.label(value) }
        return L("跟随源（{1}）", IOSExportFrameRate.label(sourceInfo?.frameRate ?? 30))
    }

    /// 码率菜单当前值
    func bitrateTitle(_ choice: IOSExportBitrate, resolution: IOSExportResolution,
                      codec: IOSExportCodec, customMbps: Double) -> String {
        switch choice {
        case .recommended:
            return L("推荐（{1}）", formatMbps(recommendedBitrateMbps(for: resolution, codec: codec)))
        case .lower: return L("更低")
        case .higher: return L("更高")
        case .custom:
            return customMbps > 0 ? L("自定义（{1}）", formatMbps(customMbps)) : L("自定义")
        }
    }

    /// V6.12：「当前视频配置」那一行：大小 | 分辨率 | 帧率 | 码率 | 容器 | 编码。
    /// 源片实际大小放最前面，分隔符统一 ` | `，容器和编码拆成独立两段。
    var sourceConfigSummary: String {
        guard let info = sourceInfo else { return L("读取中…") }
        let pixels = "\(Int(info.displaySize.width))*\(Int(info.displaySize.height))"
        let fps = "\(IOSExportFrameRate.label(info.frameRate))fps"
        let mbps = String(format: "%.2f Mbps", info.bitrateMbps)
        let codec = info.codec == "hevc" ? "HEVC" : "H.264"
        return "\(info.fileSizeText) | \(pixels) | \(fps) | \(mbps) | \(info.container.shortTitle) | \(codec)"
    }

    func recommendedBitrateMbps(for resolution: IOSExportResolution, codec: IOSExportCodec?) -> Double {
        let plan = exportPlan(for: resolution, codecChoice: codec)
        return Double(plan.bitrate) / 1_000_000
    }

    /// 面板里的体积预估：码率方案 × 时长 + 128kbps 音轨
    func estimatedExportBytes(resolution: IOSExportResolution, duration: Double,
                              options: IOSExportOptions) -> Int64 {
        guard duration > 0 else { return 0 }
        let plan = exportPlan(for: resolution,
                              frameRateChoice: options.frameRate,
                              bitrateChoice: options.bitrate,
                              customMbps: options.customMbps,
                              codecChoice: options.codec)
        let totalKbps = Double(plan.bitrate) / 1000 + 128
        return Int64(totalKbps * 1000 * duration / 8)
    }

    /// 面板里的导出耗时粗估：按成片时长折算（重编码比换封装慢，和 Mac 端口径一致）
    func estimatedExportSeconds(duration: Double, options: IOSExportOptions) -> Double {
        guard duration > 0 else { return 0 }
        let untouched = clips.allSatisfy { abs($0.speed - 1) < 0.001 && abs($0.volume - 1) < 0.001 }
        let keepsSourceCodec = IOSExportCodec(sourceCodec: sourceInfo?.codec ?? "h264") == options.codec
        let passthrough = options.resolution == .original && untouched && !hasCustomCover && keepsSourceCodec
        // 实测 iPhone 上重编码约 0.4× 实时，直接换封装约 0.06× 实时
        return max(1, duration * (passthrough ? 0.06 : 0.4))
    }

    private func formatMbps(_ value: Double) -> String {
        value >= 10 ? String(format: "%.1f Mbps", value) : String(format: "%.2f Mbps", value)
    }

    /// 一次导出的产物：勾了视频就有 `videoURL`，勾了音频就多一个 `audioURL`（m4a）。
    struct IOSExportResult {
        let videoURL: URL?
        let audioURL: URL?
    }

    /// 按面板参数导出成片到临时目录，返回文件 URL。
    /// 导出进度到 100%（成功拿到成片）后，处理页再额外停留 1 秒。
    func export(options: IOSExportOptions) async -> IOSExportResult? {
        guard !clips.isEmpty else {
            errorMessage = L("当前没有可导出的内容")
            return nil
        }
        guard outputDuration > 0.1 else {
            errorMessage = L("成片太短，至少需要 0.1 秒")
            return nil
        }
        guard !isExporting, let composition else {
            errorMessage = L("时间轴还没准备好，请稍后再试")
            return nil
        }

        pause()
        errorMessage = nil
        isExporting = true
        isCancellingExport = false
        exportProgress = 0
        exportCancelToken.reset()
        defer {
            isExporting = false
            isCancellingExport = false
        }

        // 两个 section 各管各的：视频段出 mp4/mov，音频段单独出 m4a；
        // 都勾时先导视频（进度占前 90%），再导一条「-音频」文件。
        let wantsVideo = options.exportsVideo
            && !isAudioSource
            && !composition.tracks(withMediaType: .video).isEmpty
        let wantsAudio = options.exportsAudio || isAudioSource
        guard wantsVideo || wantsAudio else {
            errorMessage = L("请至少勾选视频导出或音频导出")
            return nil
        }

        var videoURL: URL?
        if wantsVideo {
            videoURL = await performExport(options: options,
                                           composition: composition,
                                           progressScale: wantsAudio ? 0.9 : 1)
            guard videoURL != nil else { return nil }
        }

        var audioURL: URL?
        if wantsAudio {
            let audioComposition = isAudioSource
                ? composition
                : Self.audioOnlyComposition(from: composition)
            guard !audioComposition.tracks(withMediaType: .audio).isEmpty else {
                errorMessage = L("时间轴里没有可导出的音轨")
                return nil
            }
            audioURL = await performAudioExport(composition: audioComposition,
                                                bitrate: options.audioBitrate.rawValue * 1000,
                                                sampleRate: options.audioSampleRate.rawValue,
                                                progressOffset: videoURL == nil ? 0 : 0.9)
            guard audioURL != nil else {
                // 视频已经导出来了，别让它留在临时目录
                if let videoURL { try? FileManager.default.removeItem(at: videoURL) }
                return nil
            }
        }

        if videoURL != nil || audioURL != nil {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return IOSExportResult(videoURL: videoURL, audioURL: audioURL)
    }

    /// 从整条合成里只抽音轨：用户在下拉里选 M4A 时，视频项目也只导声音
    private static func audioOnlyComposition(from composition: AVMutableComposition) -> AVMutableComposition {
        let output = AVMutableComposition()
        for track in composition.tracks(withMediaType: .audio) {
            guard let copy = output.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            let range = CMTimeRange(start: .zero, duration: track.timeRange.duration)
            try? copy.insertTimeRange(range, of: track, at: .zero)
        }
        return output
    }

    /// 只导音频：按面板选的码率 / 采样率写成 m4a（纯音频项目和只勾音频段都走这里）。
    private func performAudioExport(composition: AVMutableComposition,
                                    bitrate: Int,
                                    sampleRate: Int,
                                    progressOffset: Double) async -> URL? {
        do {
            let url = try await VideoExporter.exportAudioOnly(
                composition: composition,
                bitrate: bitrate,
                sampleRate: sampleRate,
                audioMix: audioMix,
                cancelToken: exportCancelToken,
                progressHandler: { [weak self] value in
                    self?.exportProgress = progressOffset + (1 - progressOffset) * value
                }
            )
            exportProgress = 1
            return url
        } catch {
            if isExportCancelled(error) {
                return nil
            }
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// 真正的导出写盘逻辑；处理页展示时长与 isExporting 状态由 export(options:) 负责。
    private func performExport(options: IOSExportOptions,
                               composition: AVMutableComposition,
                               progressScale: Double = 1) async -> URL? {
        let plan = exportPlan(for: options.resolution,
                              frameRateChoice: options.frameRate,
                              bitrateChoice: options.bitrate,
                              customMbps: options.customMbps,
                              codecChoice: options.codec)
        // 没有任何倍速 / 音量改动、编码也没改时，「原始」可以直接换封装，不重编码
        let untouched = clips.allSatisfy { abs($0.speed - 1) < 0.001 && abs($0.volume - 1) < 0.001 }
        let progress: @MainActor (Double) -> Void = { [weak self] value in
            self?.exportProgress = value * progressScale
        }

        // 设过封面：把封面图写进成片开头（和 Mac 端一致），这种情况下不能走「直接换封装」
        let coverFrame = coverCGImage()
        let keepsSourceCodec = IOSExportCodec(sourceCodec: sourceInfo?.codec ?? "h264") == options.codec
        let canPassthrough = options.resolution == .original && untouched
            && coverFrame == nil && keepsSourceCodec

        do {
            let url: URL
            if canPassthrough {
                do {
                    url = try await VideoExporter.exportPassthrough(
                        composition: composition,
                        fileType: options.format.fileType,
                        cancelToken: exportCancelToken,
                        progressHandler: progress
                    )
                } catch {
                    // 取消不是失败：别再兜底重导一遍
                    if isExportCancelled(error) { return nil }
                    url = try await VideoExporter.exportWithPlan(
                        composition: composition,
                        plan: plan,
                        fileType: options.format.fileType,
                        audioMix: VideoExporter.ExportAudioMix(audioMix),
                        useTrackTransform: true,
                        cancelToken: exportCancelToken,
                        progressHandler: progress,
                        coverFrame: coverFrame
                    )
                }
            } else {
                url = try await VideoExporter.exportWithPlan(
                    composition: composition,
                    plan: plan,
                    fileType: options.format.fileType,
                    audioMix: VideoExporter.ExportAudioMix(audioMix),
                    useTrackTransform: true,
                    cancelToken: exportCancelToken,
                    progressHandler: progress,
                    coverFrame: coverFrame
                )
            }
            if exportCancelToken.isCancelled {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            // 导出后自检：文件必须能被 AVFoundation 正常读出来；源片有声音时成片也得有音轨，
            // 否则宁可直接报错，也不要把一条无声的片子存进相册 / 视频库。
            if let problem = await exportProblem(with: url) {
                try? FileManager.default.removeItem(at: url)
                if exportCancelToken.isCancelled { return nil }
                errorMessage = problem
                return nil
            }
            return url
        } catch {
            // 用户主动取消：静默收尾，别弹「已取消导出」这种错误
            if isExportCancelled(error) { return nil }
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// 进度框里的「取消导出」：置取消标记，导出循环下一轮就停
    func cancelExport() {
        guard isExporting else { return }
        isCancellingExport = true
        exportCancelToken.cancel()
    }

    private func isExportCancelled(_ error: Error) -> Bool {
        if exportCancelToken.isCancelled { return true }
        if case ExportError.cancelled = error { return true }
        if error is CancellationError { return true }
        return false
    }

    /// 导出结果自检，返回 nil 表示没问题，否则返回给用户看的错误文案。
    private func exportProblem(with url: URL) async -> String? {
        let output = AVURLAsset(url: url)
        let duration = (try? await output.load(.duration).seconds) ?? 0
        let videoCount = (try? await output.loadTracks(withMediaType: .video))?.count ?? 0
        guard videoCount > 0, duration.isFinite, duration > 0.05 else {
            return L("导出的视频无法正常读取，请重试")
        }
        let sourceHasAudio = ((try? await AVURLAsset(url: source.url).loadTracks(withMediaType: .audio))?.isEmpty == false)
        let wantsAudio = sourceHasAudio && clips.contains { $0.volume > 0.001 }
        if wantsAudio {
            let outputHasAudio = ((try? await output.loadTracks(withMediaType: .audio))?.isEmpty == false)
            if !outputHasAudio {
                return L("导出的视频没有声音轨道，请重试")
            }
        }
        return nil
    }

    // MARK: - 播放监听

    private func observePlayer() {
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            guard seconds.isFinite, let self else { return }
            Task { @MainActor in self.handleTick(seconds) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let playingItem = note.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self, playingItem === self.player.currentItem else { return }
                self.isPlaying = false
            }
        }
    }

    private func handleTick(_ compositionSeconds: Double) {
        guard !clips.isEmpty, !suppressTimeUpdates, !isRebuilding else { return }
        currentTime = sourceTime(forCompositionTime: compositionSeconds)
        if isPlaying, compositionSeconds >= outputDuration - 0.05 {
            seek(sourceTime: clips[0].start)
        }
    }
}
