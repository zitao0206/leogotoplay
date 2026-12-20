import AVFoundation
import SwiftUI
import UIKit
import LeogotoCoolKit

/// V6.29 P0：在后台线程读音频路由。`AVAudioSession.currentRoute` 是同步跨进程调用，
/// 绝不能在主线程、也不能在 routeChange 通知线程上直接读 —— AirPlay 切换时
/// 主线程访问这个共享单例会抢锁卡在 __ulock_wait 上。
/// 只返回纯值（是否命中 AirPlay 端口），不触碰任何 @MainActor 状态。
/// V6.32：投屏面板删掉设备列表后不再需要端口名，快照精简为一个 Bool。
private func airPlayOutputPresent() -> Bool {
    AVAudioSession.sharedInstance().currentRoute.outputs
        .contains { $0.portType == .airPlay }
}

/// V1.1.0：循环模式。
/// V6.41：装机默认值与「记住上次选择」统一由 PlaybackPrefs 托管（默认 .stopAtEnd，
/// 即菜单第一项「单曲播放」），枚举本身不再承担默认值语义。
enum PlaybackMode: String, CaseIterable, Identifiable {
    /// 单曲播放，放完停止
    case stopAtEnd
    /// 单曲循环
    case repeatOne
    /// 列表顺序播放，放完停止
    case listOnce
    /// 列表循环播放
    case listLoop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stopAtEnd: L("单曲播放")
        case .repeatOne: L("单曲循环")
        case .listOnce: L("列表播放")
        case .listLoop: L("列表循环")
        }
    }

    var icon: String {
        switch self {
        case .repeatOne: "repeat.1"
        case .listLoop: "repeat"
        case .listOnce: "list.bullet"
        case .stopAtEnd: "stop.circle"
        }
    }
}

/// 播放页 ViewModel：播放 / 暂停 / 进度 / 倍速 / 循环模式 / 上一个下一个。
@MainActor
final class PlayerViewModel: ObservableObject {
    @Published private(set) var item: VideoItem
    let player: AVPlayer

    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double
    /// V6.24：手指正在拖动进度条。拖动期间暂停播放、只改显示值不真正 seek，
    /// 松手后精确跳一次并恢复播放；中央大播放按钮据此不冒出来。
    @Published private(set) var isScrubbing = false
    /// 0.25x ... 5x
    @Published var rate: Float = 1
    /// V6.49：长按快进中的临时倍速（nil 表示没在快进）。只改 `player.rate`，
    /// 不动 `rate` —— 否则倍速胶囊文案、锁屏 rate、回后台恢复的速率都会被污染。
    @Published private(set) var fastForwardRate: Float?
    /// V6.41：默认值取自 PlaybackPrefs（记住上次选择，装机默认 .stopAtEnd）。
    @Published var mode: PlaybackMode = PlaybackPrefs.currentPlaybackMode
    /// V2.3：默认按视频原始比例完整显示（不裁切）。
    @Published var isAspectFill = false
    /// 拿不到系统音量滑杆时用的播放器自身音量（0...1）。
    @Published var playerVolume: Float = 1

    // MARK: - V6.16 AirPlay 状态
    /// 当前音频输出是否走 AirPlay（选中 Apple TV / 音箱后为 true）。
    @Published private(set) var isAirPlaying = false
    /// V6.51：单曲播放 / 列表播放走到头了，播放页据此自动退出。
    @Published private(set) var didFinishPlayback = false
    /// 画面是否真的切到了外部播放（AirPlay 视频直出，V6.50 起会为 true）。
    /// 为 true 时本地 player 的画面层是黑的，UI 要换成「正在电视上播放」占位层。
    @Published private(set) var isExternalPlaybackActive = false
    /// V6.17：是否正在投屏（音频路由走 AirPlay；屏幕镜像也会把音频一起路由过去）。
    /// 播放页据此自动退出「整页旋转」的横屏布局，避免镜像画面跟着转。
    @Published private(set) var isCasting = false

    /// 当前播放队列（同一个文件夹内的视频），供列表循环 / 上一个下一个使用。
    @Published private(set) var queue: [VideoItem]
    private var index: Int

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    /// V6.40：后台播放开关变化监听（UserDefaults.didChangeNotification）。
    /// 用通知而非 SwiftUI onChange —— 在 Me 设置页改开关时播放器视图可能不在层级，
    /// onChange 不派发（V6.36 已踩过），通知是进程级必然触发的。
    private var prefsObserver: NSObjectProtocol?
    /// V6.33：锁屏信息 + 远程控制
    private let nowPlaying = NowPlayingController()
    /// V6.33：中断（来电等）前是否在播放，用于中断结束后恢复
    private var wasPlayingBeforeInterruption = false
    /// V6.39：用户的播放意图。与 isPlaying 分开维护 —— 后者会被
    /// syncPlayingStateFromPlayer() 按系统暂停后的 rate=0 改成 false，
    /// 而后台播放需要在系统暂停后仍能判断「用户本来是想继续播的」。
    private var userWantsPlayback = false
    /// V6.33：PiP 是否激活，由播放器页面同步；仅用于音频中断结束后的恢复判断。
    /// V6.36：切后台是否暂停只看「后台播放」开关，不再受 PiP 激活态影响。
    var isPiPActive = false
    /// V6.36：切后台由页面注入的 PiP 结算回调。与 pause 共用同一个已验证会触发的
    /// didEnterBackground observer，作为 onReceive 之外的第二通道兜底。
    var onEnterBackground: (() -> Void)?
    /// V6.29 P0：投屏状态刷新的合并任务（debounce），见 refreshAirPlayRoute(immediate:)。
    private var routeRefreshWorkItem: DispatchWorkItem?

    /// V6.24：seek 是异步的，AVPlayer 跳到目标帧前仍用旧时间回调
    /// addPeriodicTimeObserver。抑制窗口内忽略 tick，否则进度条会在
    ///「目标值 ↔ 旧值」之间来回跳 —— 就是点快进/后退时看到的「闪」。
    private var isSeekPending = false
    private var seekGuardUntil: TimeInterval = 0
    /// 片尾是否已经处理过。投屏时系统不派发 DidPlayToEndTime，只能靠 tick 兜底；
    /// 两条路径共用一个闸门，避免列表循环在片尾被切两次。
    private var endHandled = false
    private var stallObserver: NSObjectProtocol?
    /// V6.51：投屏直出期间本地 periodic time observer 会停摆 —— 时间线、片尾判定、
    /// 进度落盘全靠它，所以投屏时用这个定时器按 player.currentTime() 自己喂 tick。
    private var castWatchdog: Timer?
    private var resumeAfterScrub = false
    private static let seekGuardDuration: TimeInterval = 0.32

    /// V6.48：播放位置落盘按整秒节流（30fps 不写盘），杀 App 最多丢最后 1 秒。
    private var lastSavedPositionBucket = -1

    // MARK: - V6.48 恢复位置：必须等 AVPlayerItem.readyToPlay 后再 seek

    /// V6.48：观察 item 状态。V6.46/47 在 init 里 AVPlayer(url:) 刚创建、item 还没
    /// readyToPlay 就 seek，紧接着 playImmediately() 从片头起播把 seek 冲掉 ——
    /// 这是「杀 App 后位置全部丢失」的真正断点，且与用 UserDefaults 还是文件无关。
    private var itemStatusObservation: NSKeyValueObservation?
    /// item 就绪后是否要自动起播
    private var pendingAutoplay = false
    /// item 就绪后要恢复的秒数（nil 表示没有缓存位置）
    private var pendingRestoreSeconds: Double?
    /// 防止 KVO 与超时兜底重复起播
    private var didStartPlayback = false
    /// V6.48：每次 arm 递增。换片后旧 arm 的延迟回调（0.5s 兜底 / 已投递的 KVO Task）
    /// 靠它失效，避免「上一个视频的定时器」把新片提前起播、绕过恢复 seek。
    private var playbackArmToken = 0

    /// 临时文件预览：直接用指定 URL 播放，不走视频库 Media 目录解析（分割片段等未入库结果）。
    private let previewURL: URL?

    static let minRate: Float = 0.25
    static let maxRate: Float = 5

    init(item: VideoItem, queue: [VideoItem] = [], mode: PlaybackMode = PlaybackPrefs.currentPlaybackMode, previewURL: URL? = nil) {
        self.item = item
        let resolved = queue.isEmpty ? [item] : queue
        self.queue = resolved
        self.index = resolved.firstIndex(where: { $0.id == item.id }) ?? 0
        self.previewURL = previewURL
        duration = max(item.duration, 0.01)
        // V6.8：进播放页先确保音频会话是 playback，静音拨片不再静音
        AudioSessionConfigurator.activate()
        player = AVPlayer()
        // V6.50：投屏必须把「画面」送到电视，所以 AirPlay 视频直出（external playback）要打开。
        // V6.30 曾经关掉它，原因是打开后本地 AVPlayer 会 dormant、系统不再派发
        // AVPlayerItemDidPlayToEndTime，导致列表播放 / 循环卡在最后一帧；但关掉之后
        // 电视只能当音箱用 —— 系统路由面板里电视只以音频端口出现，画面永远留在手机上，
        // 这就是「选中电视了、电视上什么都没播」的根因。
        // 现在两条回归点都单独修掉：
        // 1) 片尾：不依赖那个通知，tick 里按时间线自己判片尾（见 tick 里的 endHandled）；
        // 2) 锁屏 / 切后台：投屏直出期间不按「后台播放」开关暂停，交给系统会话（见 handleEnterBackground）。
        // 屏幕镜像仍走镜像：镜像时不要把本地播放切成远端会话，否则电视上会出现两次画面。
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = false
        self.mode = mode
        // V6.40：把「后台播放」开关写进系统级后台策略，必须在首次播放前设好。
        // 放在所有存储属性初始化之后，避免 Swift 的 self 未完全初始化检查。
        applyPlaybackPolicy()
        observe()
        installNowPlaying()
        // V6.48：不再在 init 里「立即 seek + 立即 playImmediately」——
        // AVPlayer(url:) 刚创建时 item 还没 readyToPlay，seek 会被随后的起播从片头冲掉，
        // 而且 duration 此时可能只有 0.01，seek 目标还会被 clamp 成 0。
        // 统一交给 armPlayback：等 item.readyToPlay 后先精确 seek、completion 里再起播。
        preparePlayback(autoplay: true)
    }

    /// V6.33：锁屏信息 + 远程控制接线
    private func installNowPlaying() {
        nowPlaying.onTogglePlay = { [weak self] in self?.togglePlay() }
        nowPlaying.onNext = { [weak self] in self?.playNext() }
        nowPlaying.onPrevious = { [weak self] in self?.playPrevious() }
        nowPlaying.onSeek = { [weak self] seconds in self?.seek(to: seconds) }
        nowPlaying.install()
        pushNowPlaying()
    }

    /// V6.33：把当前播放状态写进锁屏 / 控制中心
    private func pushNowPlaying() {
        nowPlaying.update(
            title: item.title,
            duration: duration,
            elapsed: currentTime,
            rate: rate,
            isPlaying: isPlaying,
            coverName: item.thumbnailName
        )
    }

    deinit {
        preparation?.cancel()
        // V6.46：这里不做进度落盘 —— deinit 是 nonisolated 上下文，读不到
        // @MainActor 隔离的 @Published currentTime / duration / item（编译报错）。
        // 落盘统一交给主线程上的时机：onDisappear / willResignActive /
        // didEnterBackground / tick 节流 / load 换片，覆盖已足够。
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        if let prefsObserver {
            NotificationCenter.default.removeObserver(prefsObserver)
        }
        if let stallObserver {
            NotificationCenter.default.removeObserver(stallObserver)
        }
        // V6.48：注销 item.status KVO，避免反复进出播放器时泄漏观察
        itemStatusObservation?.invalidate()
        castWatchdog?.invalidate()
        routeRefreshWorkItem?.cancel()
        // V6.33：退出播放页清空锁屏信息
        nowPlaying.clear()
    }

    // MARK: - 文案

    var rateLabel: String {
        var text = String(format: "%.2f", rate)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + "x"
    }

    var hasQueue: Bool { queue.count > 1 }

    /// 有多段时给标题加个「2 / 3」，让列表播放的上下文一眼可见
    var queuePositionText: String? {
        guard hasQueue else { return nil }
        return "\(index + 1) / \(queue.count)"
    }

    // MARK: - 队列

    /// 进入播放器后由页面注入同目录视频列表。
    func setQueue(_ items: [VideoItem]) {
        guard !items.isEmpty else { return }
        queue = items
        index = items.firstIndex(where: { $0.id == item.id }) ?? 0
    }

    func playPrevious() {
        guard hasQueue else {
            seek(to: 0)
            return
        }
        index = (index - 1 + queue.count) % queue.count
        load(queue[index], autoplay: true)
    }

    func playNext() {
        guard hasQueue else {
            seek(to: 0)
            return
        }
        index = (index + 1) % queue.count
        load(queue[index], autoplay: true)
    }

    private func advanceIfPossible(wrapping: Bool) {
        if index + 1 < queue.count {
            index += 1
            load(queue[index], autoplay: true)
        } else if wrapping, !queue.isEmpty {
            index = 0
            load(queue[index], autoplay: true)
        } else {
            stopAtEnd()
        }
    }

    // MARK: - V6.48 记住播放位置

    /// 把当前进度落盘。V6.48：duration 尚未回填（<=1s）时只跳过、**不再 clearPosition**
    /// —— 旧实现用 `t < max(duration,1)-0.5` 判上界，duration=0.01 时条件恒假，
    /// 每次 tick 都会把已有位置删掉，这是「位置全丢」的帮凶之一。
    func savePlaybackPosition() {
        guard previewURL == nil, PlaybackPrefs.isRememberPositionEnabled else { return }
        let t = currentTime
        guard t.isFinite, t > 0.5 else { return }
        if duration > 1, t >= duration - 0.5 {
            // 明确接近片尾：视为已看完，下次从头播
            PlaybackPrefs.clearPosition(for: item.id)
            return
        }
        PlaybackPrefs.savePosition(t, for: item.id)
    }

    /// V6.48：登记「item 就绪后恢复位置并起播」。init / load 换片都走这里。
    ///
    /// 前几轮的根因：V6.46/47 在 `init` 里 `AVPlayer(url:)` 刚创建、item 尚未
    /// `.readyToPlay` 就 `seek(to: saved)`，紧接着 `playImmediately()` 从片头起播，
    /// seek 被冲掉；随后 periodic tick 把「接近 0 的新进度」每 5 秒写盘，反过来把
    /// 上次保存的位置覆盖掉。加上恢复 guard 用 `saved < max(duration,1)-0.5`、
    /// 而 init 时 duration 可能只有 0.01，条件恒假 —— 三个缺陷都与存储方式无关，
    /// 所以换成文件原子写后「仍旧是老样子」。
    ///
    /// 现在改为：等 `AVPlayerItem.status == .readyToPlay` → 用 item 真实时长 clamp
    /// → 精确 seek → completion 里才 `playImmediately`。恢复不再依赖 item.duration，
    /// 也不与起播抢时序。
    private func armPlayback(autoplay: Bool) {
        playbackArmToken += 1
        let token = playbackArmToken
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        didStartPlayback = false
        pendingAutoplay = autoplay
        pendingRestoreSeconds = (previewURL == nil && PlaybackPrefs.isRememberPositionEnabled)
            ? PlaybackPrefs.savedPosition(for: item.id)
            : nil
        // 乐观置位：与旧 init 行为一致，避免 item 就绪前的几十毫秒里
        // 中央大播放按钮闪一下。真正的 playImmediately 仍在 ready 之后。
        if autoplay {
            isPlaying = true
            userWantsPlayback = true
        }
        guard autoplay, let currentItem = player.currentItem else {
            isPlaying = false
            userWantsPlayback = false
            return
        }
        itemStatusObservation = currentItem.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .readyToPlay || item.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.playbackArmToken == token else { return }
                self.startPlaybackIfNeeded()
            }
        }
        // 兜底：状态回调万一没来（极少数本地文件），0.5s 后照常起播。
        // token 校验拦住「换片后旧定时器」误触发；didStartPlayback 防同次重复。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard self.playbackArmToken == token else { return }
            self.startPlaybackIfNeeded()
        }
    }

    private func startPlaybackIfNeeded() {
        guard pendingAutoplay, !didStartPlayback else { return }
        didStartPlayback = true
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil

        // 用 AVPlayerItem 的真实时长校正 duration：避免 item.duration 为 0 时
        // 进度条分母错误、save 判上界误清缓存。
        let realDuration = player.currentItem?.duration.seconds ?? 0
        if realDuration.isFinite, realDuration > 1, abs(realDuration - duration) > 0.05 {
            duration = realDuration
        }

        let restore = pendingRestoreSeconds
        pendingRestoreSeconds = nil
        pendingAutoplay = false

        if let saved = restore, saved > 0.5 {
            // 恢复目标只按真实时长 clamp，不再拿 init 的 0.01 做上界排除
            let target = realDuration > 1 ? min(saved, max(realDuration - 0.25, 0)) : saved
            seek(to: target) { [weak self] in
                guard let self else { return }
                self.player.playImmediately(atRate: self.rate)
                self.isPlaying = true
                self.userWantsPlayback = true
                self.pushNowPlaying()
            }
        } else {
            player.playImmediately(atRate: rate)
            isPlaying = true
            userWantsPlayback = true
            pushNowPlaying()
        }

        // V6.51：投屏直出时 replaceCurrentItem 之后接收端不一定立刻接手，
        // 列表自动续播会停在新片的第一帧。1.2s 后仍在暂停就再推一次。
        if isExternalPlaybackActive {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let self, self.isExternalPlaybackActive,
                      self.userWantsPlayback, self.player.rate <= 0 else { return }
                self.player.playImmediately(atRate: self.rate)
            }
        }
    }

    @Published var scrubPreview: Double?
    @Published var streaming: StreamingVideo?
    @Published var mediaPreparation: Progress?
    @Published private(set) var preparingMedia = false
    @Published private(set) var preparationError: String?
    private var preparation: Task<Void, Never>?

    func streamingFailed(_ error: Error) {
        isPlaying = false
        preparationError = error.localizedDescription
    }

    private func preparePlayback(autoplay: Bool) {
        preparation?.cancel()
        playbackArmToken += 1
        itemStatusObservation?.invalidate()
        player.replaceCurrentItem(with: nil)
        streaming = nil
        scrubPreview = nil
        mediaPreparation = nil
        preparingMedia = true
        preparationError = nil
        let source = previewURL ?? item.fileURL
        preparation = Task { [weak self] in
            do {
                let (asset, decoder) = try await CompatibleMedia.shared.playback(source) { progress in
                    if !Task.isCancelled { self?.mediaPreparation = progress }
                }
                guard let self, !Task.isCancelled else { return }
                self.streaming = decoder
                self.player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
                self.preparingMedia = false
                self.refreshAirPlayRoute()
                self.armPlayback(autoplay: autoplay)
                if autoplay { await self.reloadDuration() }
            } catch {
                guard !Task.isCancelled else { return }
                self?.preparingMedia = false
                self?.preparationError = error.localizedDescription
                self?.isPlaying = false
            }
        }
    }

    private func load(_ newItem: VideoItem, autoplay: Bool) {
        // V6.46：换片前先把当前视频的进度落盘（列表播放 / 上一个下一个）
        savePlaybackPosition()
        player.pause()
        // V6.49：换片一律清掉长按快进
        fastForwardRate = nil
        item = newItem
        duration = max(newItem.duration, 0.01)
        currentTime = 0
        // V6.24：换片时清掉上一首残留的 seek 抑制 / 拖动态
        isSeekPending = false
        isScrubbing = false
        resumeAfterScrub = false
        endHandled = false
        didFinishPlayback = false
        lastNowPlayingSecond = -1
        lastSavedPositionBucket = -1
        preparePlayback(autoplay: autoplay)
        pushNowPlaying()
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
        endHandled = false
        didFinishPlayback = false
        if currentTime >= duration - 0.05 {
            seek(to: 0)
        }
        player.playImmediately(atRate: fastForwardRate ?? rate)
        isPlaying = true
        userWantsPlayback = true
        pushNowPlaying()
    }

    func pause() {
        // V6.49：暂停时结束长按快进，避免恢复播放时还带着临时倍速
        fastForwardRate = nil
        player.pause()
        isPlaying = false
        userWantsPlayback = false
        pushNowPlaying()
    }

    /// V6.34：把 UI 播放态同步回 AVPlayer 的真实状态。
    /// PiP 关闭后系统可能暂停 player，此处以 rate 为准校正 isPlaying，
    /// 保证「按钮图标」与「画面是否真的在动」一致；不主动 play/pause，只对齐显示。
    func syncPlayingStateFromPlayer() {
        // 投屏时 rate 可能停在 0（画面在电视上跑，本地时间线 dormant），
        // 这时按 rate 校正会把 UI 误判成「已暂停」，用户一按就是重复起播。
        let reallyPlaying = player.rate > 0 || (isExternalPlaybackActive && userWantsPlayback)
        if isPlaying != reallyPlaying {
            isPlaying = reallyPlaying
            pushNowPlaying()
        }
    }

    /// V6.40：把「后台播放」开关写进 AVPlayer 的系统级后台策略 —— 这是
    /// 「带画面的视频播放器切后台是否继续」的真正总闸，也是前几轮一直没碰到的根因。
    ///
    /// iOS 15+ 的 `AVPlayer.audiovisualBackgroundPlaybackPolicy` 默认是 `.automatic`：
    /// 当 AVPlayer 的当前 item 正在屏幕上显示视频时，系统转后台会**把 rate 强制置 0**
    /// （Apple QA1668 与公开案例描述的症状与本项目完全一致）。此时
    /// `UIBackgroundModes=audio`、`AVAudioSession(.playback)` 都配好了也没用，
    /// V6.39 在 willResignActive / didEnterBackground / didBecomeActive /
    /// interruption.ended 四处 `playImmediately` 也追不上 —— 系统策略是持续强制的，
    /// App 挂起后再没有回调能把它拉回来，所以补丁永远慢一步。
    ///
    /// - 开 → `.continuesIfPossible`：明确告诉系统后台继续播放（音频持续）
    /// - 关 → `.pauses`：系统转后台自动暂停，与 handleEnterBackground() 的 pause() 双保险
    ///
    /// 这是声明式系统级设置，不依赖任何生命周期通知的时序；配合保留的
    /// ensureBackgroundAudio()（会话激活 + rate 恢复）形成完整闭环。
    func applyPlaybackPolicy() {
        if #available(iOS 15.0, *) {
            // 投屏时必须 continuesIfPossible：.pauses 会在锁屏时把远端播放一起停掉
            let enabled = UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey)
                || isExternalPlaybackActive || player.isExternalPlaybackActive
            player.audiovisualBackgroundPlaybackPolicy = enabled ? .continuesIfPossible : .pauses
        }
    }

    /// V6.39：后台播放开关开启时，主动把音频会话与播放速率拉回正确状态。
    /// iOS 在 App 挂起 / 音频中断（appWasSuspended）时会把 AVPlayer 暂停，且中断
    /// .ended 常常不带 .shouldResume；仅「不调用 pause()」不足以让声音在后台持续。
    /// 用 userWantsPlayback 记录用户意图，避免被 syncPlayingStateFromPlayer() 按
    /// 系统暂停后的 rate=0 把「本来想继续播」抹掉。
    func ensureBackgroundAudio() {
        // V6.40：策略先于 guard 结算 —— 用户主动暂停（userWantsPlayback=false）时
        // 下面的 guard 会提前 return，但系统策略仍必须按开关保持正确。
        applyPlaybackPolicy()
        let backgroundPlay = UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey)
        guard backgroundPlay || isExternalPlaybackActive || player.isExternalPlaybackActive,
              userWantsPlayback, !isScrubbing else { return }
        // 会话必须在后台保持 active；补一次激活是幂等的。
        AudioSessionConfigurator.activate()
        guard player.currentItem != nil, player.rate <= 0 else { return }
        player.playImmediately(atRate: rate)
        isPlaying = true
        pushNowPlaying()
    }

    func seek(to seconds: Double, completion: (() -> Void)? = nil) {
        let clamped = min(max(0, seconds), duration)
        currentTime = clamped
        // 拖回中间 / 重播都要重新允许判片尾
        if clamped < duration - 1 { endHandled = false }
        // V6.24：先抑制 tick，等 AVPlayer 真正跳到目标帧再恢复 —— 否则
        // periodic observer 在这期间回调的旧时间会把进度条拽回去，肉眼就是闪。
        isSeekPending = true
        seekGuardUntil = Date().timeIntervalSinceReferenceDate + Self.seekGuardDuration
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self else { return }
                // 只解除抑制，不主动回写 player.currentTime() —— 某些时刻它仍可能
                // 是旧值，反而把进度条拉回去再闪一次；交给后续 tick 自然接上即可。
                if finished, self.isSeekPending {
                    self.isSeekPending = false
                    self.seekGuardUntil = 0
                }
                // V6.48：恢复用起播回调必须无条件执行 —— 即使 seek 被打断/失败，
                // 也不能让播放器卡在「不播」状态。其它调用点传 nil，行为不变。
                completion?()
            }
        }
    }

    /// V6.24：拖动中只改显示值，不发起连续 seek（那会让画面和进度条一起抖）。
    func scrub(to seconds: Double) {
        if streaming != nil { scrubPreview = seconds }
        currentTime = min(max(0, seconds), duration)
    }

    /// 手指按下进度条：记住播放态并暂停，避免边播边拖时进度被播放推进顶走。
    func beginScrub() {
        guard !isScrubbing else { return }
        isScrubbing = true
        resumeAfterScrub = isPlaying
        if isPlaying { pause() }
    }

    /// 手指松开：精确跳一次，再按拖动前的状态恢复播放。
    func endScrub(at seconds: Double) {
        guard isScrubbing else { return }
        isScrubbing = false
        scrubPreview = nil
        seek(to: seconds)
        if resumeAfterScrub {
            resumeAfterScrub = false
            play()
        }
    }

    /// 前进 / 倒退，传负数即倒退。
    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }

    func setRate(_ value: Float) {
        rate = min(max(value, Self.minRate), Self.maxRate)
        // V6.49：长按快进中改倍速，等松手再按新倍速恢复，别把快进打断
        if isPlaying, fastForwardRate == nil {
            player.rate = rate
        }
        pushNowPlaying()
    }

    // MARK: - V6.49 长按快进

    /// 长按画面：临时切到设置页选定的倍速。只在播放中生效 —— 暂停时长按不应该
    /// 突然开始播，误触代价太大。
    func beginFastForward() {
        guard isPlaying, !isScrubbing, fastForwardRate == nil else { return }
        let target = Float(PlaybackPrefs.currentLongPressRate)
        guard target > 0 else { return }
        fastForwardRate = target
        if player.rate > 0 {
            player.rate = target
        } else {
            // 被系统暂停但仍处于「想播」状态，拉回来再加速
            player.playImmediately(atRate: target)
            isPlaying = true
        }
    }

    /// 松手：回到用户自己选的播放倍速；若期间已经不在播放则保持暂停。
    func endFastForward() {
        guard fastForwardRate != nil else { return }
        fastForwardRate = nil
        guard isPlaying else { return }
        player.rate = rate
    }

    func setVolume(_ value: Float) {
        playerVolume = min(max(value, 0), 1)
        player.volume = playerVolume
    }

    func setMode(_ value: PlaybackMode) {
        mode = value
        // V6.41：记住上一次选择，下次打开播放器沿用（装机无缓存时默认 .stopAtEnd）。
        PlaybackPrefs.savePlaybackMode(value)
    }

    func reloadDuration() async {
        let latest = await VideoImporter.duration(of: item.fileURL)
        if latest > 0, abs(latest - duration) > 0.05 {
            duration = latest
        }
    }

    // MARK: - 监听

    private func observe() {
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            Task { @MainActor in self.tick(seconds) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let endedItem = note.object as? AVPlayerItem
            Task { @MainActor in
                guard endedItem === self.player.currentItem else { return }
                self.handleEnd()
            }
        }

        // V6.36：切后台 —— 这里只负责「声音」：关后台播放就暂停，开了就继续出声。
        // 「会不会冒出小窗」由 VideoPlayerView 在 willResignActive / didEnterBackground
        // 调用 PiPController.applySettings() 在系统层单独结算，pause() 拦不住小窗。
        // 通知在后台队列到达（避免碰撞音频会话锁），处理统一切回主线程。
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: AudioSessionConfigurator.notificationQueue
        ) { [weak self] _ in
            Task { @MainActor in self?.handleEnterBackground() }
        }

        // V6.50：投屏时接收端缓冲耗尽，本地 player 会静静变成暂停态（rate = 0），
        // 系统不会自己恢复，表现为「电视上画面定住」。这里按用户意图补一次起播。
        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recoverFromStall() }
        }

        // V6.33：来电 / Siri 等音频中断，结束后按需要恢复播放
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: AudioSessionConfigurator.notificationQueue
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let shouldResume = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            Task { @MainActor in self?.handleInterruption(type: type, shouldResume: shouldResume) }
        }

        // V6.16：用户从系统路由面板选中 / 断开 AirPlay 时刷新状态，
        // 播放页据此显示「已连接但画面送不出」提示以及旋转禁用态。
        // V6.29 P0：系统本来就在子线程发 routeChange，这里改到后台串行队列派发；
        // 回调里不读任何 AVAudioSession 属性，只排一次合并刷新 —— 真正的
        // currentRoute 读取统一走 AudioSessionConfigurator.workQueue。
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: AudioSessionConfigurator.notificationQueue
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAirPlayRoute() }
        }

        // V6.17：从控制中心开镜像再回 App 时，路由变化通知可能发生在后台；
        // 回到前台补刷一次，保证横屏按钮的禁用状态及时更新。
        // （不用 UIScreen.didConnect / .screens —— 这两个在 iOS 16 已弃用）
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAirPlayRoute()
                // V6.39：后台播放开启时先把被系统暂停的播放拉回来，再对齐 UI 状态。
                // 否则 sync 只会把 UI 改成「已暂停」，声音再也不会回来。
                if UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey) {
                    self?.ensureBackgroundAudio()
                }
                self?.syncPlayingStateFromPlayer()
            }
        }

        // V6.40：开关（Me 设置页 / 播放器内「其他」面板）一改动就同步系统级
        // 后台策略。UserDefaults.didChangeNotification 是进程级通知，不依赖
        // SwiftUI 视图是否在层级内，也不依赖 @AppStorage 的 onChange 是否派发。
        // [weak self]：VM 释放后 block 弱引用变 nil，不会向已释放对象发消息。
        prefsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applyPlaybackPolicy() }
        }
        refreshAirPlayRoute(immediate: true)
        startCastWatchdog()
    }

    // MARK: - V6.33 后台播放 / 中断恢复

    /// V6.36：切到后台 —— 「后台播放」开关只管声音，是总闸。
    /// - 关：无条件暂停（画面/声音都停），严格满足「关后台播放即停」。
    /// - 开：让 AVPlayer 继续出声。
    /// 小窗完全交给 PiPController.applySettings()：两个开关都开才创建 controller
    /// 并允许自动启动；任一关闭就销毁整个 controller（V6.38，避免上滑手势
    /// 抢在生命周期通知之前被系统拉起小窗）。
    /// 早期版本把两个开关 OR 在一起、且只在 onAppear/onChange 写这个系统属性，
    /// 导致在 Me 设置页改开关后旧 controller 仍留着 true —— 这就是「开关无效」的根因。
    private func handleEnterBackground() {
        // V6.46：切后台前把进度落盘（后台播放开启时，后台仍会走 tick 持续更新）
        savePlaybackPosition()
        // V6.40：切后台前最后一次按 UserDefaults 结算系统级后台策略。
        // 这是必然触发的生命周期路径，覆盖「在 Me 设置页改开关 → 回播放器 → 切后台」
        // 且 didChangeNotification 万一漏掉的情况。
        applyPlaybackPolicy()
        // 先按当前开关结算系统级 PiP（关后台播放 / 关画中画就禁自动启动并停窗），
        // 再决定声音是否继续。两件事互不替代：pause() 拦不住小窗。
        onEnterBackground?()
        let backgroundPlay = UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey)
        // V6.50：投屏直出时电视端由系统会话接管，锁屏 / 切后台不该把电视上的播放掐掉。
        // V6.51：这里读 player 的实时值，不读可能还没被 route 通知刷新的镜像属性。
        guard backgroundPlay || isExternalPlaybackActive || player.isExternalPlaybackActive else {
            if isPlaying { pause() }
            return
        }
        // V6.39：开 = 主动维持音频。原实现在这里「什么都不做」，但 iOS 会在
        // App 挂起 / 音频中断时把 AVPlayer 暂停，一旦暂停就没人拉回来 → 声音断。
        // 重新激活会话并恢复 rate，才能真正「切后台继续播放声音」。
        ensureBackgroundAudio()
    }

    /// 播放卡顿（多见于投屏）：用户还期望在播、但本地 player 已经停住时补一次起播。
    /// 延迟 0.6s 再补，避开系统自己正在做的恢复，防止两边抢 rate。
    private func recoverFromStall() {
        guard userWantsPlayback, isPlaying == false || player.rate <= 0, !isScrubbing else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, self.userWantsPlayback, !self.isScrubbing else { return }
            guard self.player.rate <= 0, self.player.currentItem != nil else { return }
            self.player.playImmediately(atRate: self.fastForwardRate ?? self.rate)
            self.isPlaying = true
            self.pushNowPlaying()
        }
    }

    /// 音频中断：记录中断前播放态；结束时按 shouldResume 恢复
    private func handleInterruption(type: AVAudioSession.InterruptionType, shouldResume: Bool) {
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
        case .ended:
            let backgroundPlay = UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey)
            // V6.39：App 挂起类中断（appWasSuspended）的 .ended 常不带 .shouldResume。
            // 后台播放开着且用户意图是播放时无条件恢复，否则切后台声音就断了。
            let shouldRestore = (wasPlayingBeforeInterruption && shouldResume)
                || (backgroundPlay && userWantsPlayback && !isScrubbing)
            // PiP 期间中断结束交给系统 PiP 自行续播。
            guard shouldRestore, !isPiPActive else { return }
            wasPlayingBeforeInterruption = false
            AudioSessionConfigurator.activate()
            play()
        @unknown default:
            break
        }
    }

    /// V6.16：从音频路由 + player 状态刷新投屏信息。
    /// 选中 Apple TV 后 `currentRoute.outputs` 会出现 `.airPlay` 端口，并带出设备名；
    /// V6.50 起 `allowsExternalPlayback = true`：选中电视时画面由接收端接管，
    /// `isExternalPlaybackActive` 为 true，面板提示「画面在电视上播放」；
    /// 只连了音箱（纯音频端口）时为 false，面板会提示画面仍在手机上。
    ///
    /// V6.29 P0：一次投屏会连发多个 routeChange / interruption / didBecomeActive，
    /// 原先每次都在主线程同步读 `AVAudioSession.currentRoute`，既抢单例锁卡死
    /// 主线程，又让 3 个 @Published 连续触发整页重绘。现在：
    /// 1) 同步读取放到后台串行队列；2) 通知密集到达时合并成 120ms 内的一次；
    /// 3) 只有结果回主线程写 @Published。用户主动触发用 immediate 跳过等待。
    func refreshAirPlayRoute(immediate: Bool = false) {
        routeRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            let hasAirPlayOutput = airPlayOutputPresent()
            Task { @MainActor in
                self?.applyAirPlayRoute(hasAirPlayOutput: hasAirPlayOutput)
            }
        }
        routeRefreshWorkItem = work
        if immediate {
            AudioSessionConfigurator.workQueue.async(execute: work)
        } else {
            AudioSessionConfigurator.workQueue.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    /// 只在主线程执行：AVPlayer 属性保持主线程访问，写 @Published 只触发一次重绘。
    private func applyAirPlayRoute(hasAirPlayOutput: Bool) {
        isExternalPlaybackActive = player.isExternalPlaybackActive
        isAirPlaying = hasAirPlayOutput || isExternalPlaybackActive
        // 屏幕镜像会把系统音频一起送到 AirPlay 设备，路由命中即视为投屏中
        isCasting = isAirPlaying
    }

    /// V6.51：投屏直出时本地 AVPlayer 是 dormant，addPeriodicTimeObserver 不再回调，
    /// 于是 tick 里的片尾判定、列表自动续播、进度落盘、锁屏进度全部停摆 ——
    /// 表现就是「投屏后不会播下一条」。
    ///
    /// 这个表只建一次、活到 deinit，**不跟着投屏状态开关**：切后台那一刻 route 通知
    /// 会让 isExternalPlaybackActive 短暂抖动，按它建/拆表会正好把后台这一段弄丢。
    /// 非投屏时 castTick 直接返回，开销只有一次布尔判断。
    private func startCastWatchdog() {
        guard castWatchdog == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.castTick() }
        }
        // .common：用户拖着面板 / 菜单展开（tracking mode）时也要继续走
        RunLoop.main.add(timer, forMode: .common)
        castWatchdog = timer
    }

    private func castTick() {
        // isAirPlaying 也认：视频直出标志抖动时，音频路由那条还在
        guard isExternalPlaybackActive || isAirPlaying || player.isExternalPlaybackActive,
              isPlaying, player.currentItem != nil else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return }
        tick(seconds)
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, !isScrubbing else { return }
        if isSeekPending {
            if Date().timeIntervalSinceReferenceDate >= seekGuardUntil {
                // completion 没来（seek 被打断 / 系统没回调）时兜底解除，避免进度条永久冻结
                isSeekPending = false
            } else {
                return
            }
        }
        currentTime = seconds
        // V6.50：投屏（AirPlay 视频直出）时接收端接管时间线，本地 AVPlayer 进入 dormant，
        // AVPlayerItemDidPlayToEndTime 不再派发 —— 列表播放 / 单曲循环会卡在最后一帧。
        // tick 是这条路径上唯一还会持续推进的时间线，所以在这里补一次片尾判定。
        if isPlaying, duration > 0.5, !endHandled, seconds >= duration - 0.12 {
            handleEnd()
            return
        }
        // 单曲循环 / 无队列列表循环是「原地重播」，没有 load() 来重置闸门，
        // 靠时间线回到开头来放开：否则第二次片尾就不处理了。
        if endHandled, seconds < duration - 1 {
            endHandled = false
        }
        // V6.48：按整秒落盘（30fps 不写盘），杀 App 最多丢最后 1 秒。
        // 存储层有内存缓存 + 原子写 + UserDefaults 镜像，每秒一次开销可忽略。
        let bucket = Int(seconds)
        if bucket != lastSavedPositionBucket {
            lastSavedPositionBucket = bucket
            savePlaybackPosition()
        }
        // V6.33：锁屏进度按整秒更新，避免 30fps 每次都写 MPNowPlayingInfoCenter
        let whole = Int(seconds)
        if whole != lastNowPlayingSecond {
            lastNowPlayingSecond = whole
            pushNowPlaying()
        }
    }

    /// V6.33：上次写锁屏信息的整秒，用于节流
    private var lastNowPlayingSecond = -1

    private func handleEnd() {
        // tick 与 DidPlayToEndTime 都可能走到这里，只放行第一次
        guard !endHandled else { return }
        endHandled = true
        // V6.49：播到片尾就结束快进，否则下一次起播会带着临时倍速
        fastForwardRate = nil
        switch mode {
        case .repeatOne:
            player.seek(to: .zero)
            player.playImmediately(atRate: rate)
            isPlaying = true
        case .listLoop:
            if hasQueue {
                advanceIfPossible(wrapping: true)
            } else {
                player.seek(to: .zero)
                player.playImmediately(atRate: rate)
                isPlaying = true
            }
        case .listOnce:
            if hasQueue {
                advanceIfPossible(wrapping: false)
            } else {
                stopAtEnd()
            }
        case .stopAtEnd:
            stopAtEnd()
        }
    }

    private func stopAtEnd() {
        // V6.51：单曲播放 / 列表播放放完是「看完了」，不该停在最后一帧等用户点返回
        didFinishPlayback = true
        player.pause()
        isPlaying = false
        userWantsPlayback = false
        currentTime = duration
        // V6.46：播完就清掉续播位置，下次打开从头播
        PlaybackPrefs.clearPosition(for: item.id)
    }
}
