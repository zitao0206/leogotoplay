import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

@MainActor
final class MacEditorModel: ObservableObject {
    /// 项目 id / 标题（V2.8.6：编辑页的代表从「一条素材」变成「一个项目」）
    @Published var projectID: UUID
    @Published var title: String
    /// 项目素材（V2.8.5 起只属于本项目，独立于视频库）
    @Published var materials: [MacProjectMaterial] = []
    /// 素材首帧缩略图
    @Published var materialThumbnails: [UUID: CGImage] = [:]
    /// V6.13：自定义封面（ProjectThumbs 里的文件名）。nil 表示没设过，卡片退回首帧
    @Published var coverFileName: String?
    /// 封面取自成片时间轴的第几秒（再打开封面页时把选中态放回去）
    @Published var coverTime: Double?
    /// 原文件已经不在了的素材（链接模式下文件随时可能被移走 / 删掉）
    @Published var missingMaterialIDs: Set<UUID> = []
    /// 缺源巡检：链接模式拿不到「文件被删」的系统通知，只能隔一会儿 stat 一遍
    var missingWatchTask: Task<Void, Never>?

    let player = AVPlayer()

    @Published var clips: [MacClip] = []
    @Published var outputDuration: Double = 0
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var isMuted = false
    @Published var mediaPreparation: Progress?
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
    /// 视频 + 音频同时导出时，音频文件的落点（成功页里多显示一行）
    @Published var exportedCompanionURL: URL?
    /// 导出成功但有降级（例如音轨解不出来、只导了画面），弹框里用黄字说明
    @Published var exportNotice: String?
    /// 视频坏到自动恢复也救不回来时，记下失败位置和片段，弹框里提供「跳过该片段并导出」
    @Published var pendingExportFailure: MacExportFailure?
    @Published var canUndo = false
    /// 只有撤过至少一次、还有现场可恢复时才亮起
    @Published var canRedo = false
    /// 时间轴胶片（V2.7.4）：缩略图缓存，key 带片段 id（多素材时间轴同一秒可能来自不同素材）
    @Published var filmstrip: [MacFilmKey: CGImage] = [:]
    /// 缩放档位：0 = 默认（整段 t 秒取 8 张，间隔 t/8），＋1 档分母 ×1.5，－1 档间隔 ×2（t/4、t/2）
    @Published var zoomLevel: Double = 0
    /// 胶片缓存对应的间隔，间隔一变就整块作废
    var filmstripInterval = 0.0
    /// 同一窗口补帧的重试次数（解码失败 / 超时时最多再来 3 轮，见 generateFilmstrip）
    var filmstripRetryCount = 0

    /// 每条素材的轨道（按素材 id 缓存，第一次用到时才读）
    struct MaterialTracks {
        var asset: AVURLAsset
        var videoTrack: AVAssetTrack?
        var audioTrack: AVAssetTrack?
        var audioRange: CMTimeRange
        /// 视频轨真实覆盖的范围（容器时长可能比它长，见 loadTracks 里的截断防护）
        var videoRange: CMTimeRange = .zero
        let transform: CGAffineTransform
        let duration: Double
        /// 源视频轨的原始像素尺寸（未摆正；多段尺寸不一致时逐段等比适配要用）
        var naturalSize: CGSize = .zero
        /// 源视频的像素尺寸（摆正后，导出体积预估按它挑码率）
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
    var decoding: [UUID: EditorMedia] = [:]
    var materialTracks: [UUID: MaterialTracks] = [:]
    /// 哪些素材的 NV12 直读快路径会假报解码错（该素材用逐帧合成才稳定）：
    /// 记下来，下次同素材导出直接走慢路径，不用再白跑一遍几十万帧
    var unreliableFastPathSources: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: MacEditorModel.fastPathBlacklistKey) ?? []
    )
    static let fastPathBlacklistKey = "mac.export.fastPathUnreliableSources"

    var undoStack: [[MacClip]] = []
    /// 撤销过的现场：点「重置」按后进先出恢复（和撤销正好相反）
    var redoStack: [[MacClip]] = []
    var timeObserver: Any?
    /// 重建 composition 期间屏蔽播放器的周期回调：新 item 在 seek 完成前会把时间报成 0，
    /// 不挡住的话切割完播放头会跳回第一帧，选中态也跟着跑到最左边那段
    var isRebuildingPlayer = false
    var endObserver: NSObjectProtocol?
    var filmstripTask: Task<Void, Never>?
    /// 正在生成的槽位（滚动时复用，避免同一批帧被反复请求）
    var pendingSlots: Set<MacFilmKey> = []
    /// 到货的帧先入缓冲，批量提交给视图，避免一帧一次重绘
    var frameBuffer: [MacFilmKey: CGImage] = [:]
    /// 换档时用「最近邻帧」临时顶上的槽位：先上屏不空白，真实帧解出来后再换掉
    var provisionalSlots: Set<MacFilmKey> = []
    var flushTask: Task<Void, Never>?
    var filmstripGenerator: AVAssetImageGenerator?
    var filmstripGenerationID = 0

    init(project: MacProjectRecord) {
        projectID = project.id
        title = project.title
        pendingClips = project.clips
        pendingTime = project.currentTime
        pendingZoom = project.zoomLevel
        pendingAnchor = project.filmAnchor
        createdAt = project.createdAt
        isMuted = project.isMuted
        coverFileName = project.coverFileName
        coverTime = project.coverTime
        materials = project.materials.map { file in
            MacProjectMaterial(
                id: file.id,
                url: SecurityScopedMaterials.resolve(file, projectID: project.id),
                title: file.title,
                duration: file.duration,
                bookmark: file.bookmark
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
        missingWatchTask?.cancel()
    }

    var sourceFrames: [SourceFrameKey: CGImage] = [:]
    var sourceFrameOrder: [SourceFrameKey] = []
    var timelineScrollOffset: CGFloat = 0
    let pendingClips: [MacClip]
    let pendingTime: Double?
    let pendingZoom: Double?
    let pendingAnchor: Double?
    let createdAt: Date
    var didLoad = false
    var timelineViewportWidth: CGFloat = 0
    var restoredScrollTime: Double?

    @Published var isClipSelected = true
    @Published var scrollToStartToken = 0
    @Published var filmAnchorDuration: Double?
}
