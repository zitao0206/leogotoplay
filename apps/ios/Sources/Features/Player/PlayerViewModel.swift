import AVFoundation
import SwiftUI
import UIKit
import LeogotoPlayCore

/// V6.29 P0：在后台线程读音频路由。`AVAudioSession.currentRoute` 是同步跨进程调用，
/// 绝不能在主线程、也不能在 routeChange 通知线程上直接读 —— AirPlay 切换时
/// 主线程访问这个共享单例会抢锁卡在 __ulock_wait 上。
/// 只返回纯值，不触碰任何 @MainActor 状态。
/// V6.30：同时带出当前 AirPlay 端口名，供投屏面板罗列「当前播放设备」。
private struct AirPlayRouteSnapshot {
    let hasAirPlayOutput: Bool
    let deviceName: String?
}

private func airPlayRouteSnapshot() -> AirPlayRouteSnapshot {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    let airPlay = outputs.first { $0.portType == .airPlay }
    return AirPlayRouteSnapshot(
        hasAirPlayOutput: airPlay != nil,
        deviceName: airPlay?.portName
    )
}

/// V1.1.0：循环模式。
enum PlaybackMode: String, CaseIterable, Identifiable {
    /// 单曲循环（默认）
    case repeatOne
    /// 当前列表循环播放
    case listLoop
    /// 列表顺序播放，放完停止
    case listOnce
    /// 单曲播放，放完停止
    case stopAtEnd

    var id: String { rawValue }

    var title: String {
        switch self {
        case .repeatOne: L("单曲循环")
        case .listLoop: L("文件夹循环")
        case .listOnce: L("列表播放")
        case .stopAtEnd: L("单曲停止")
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
    /// V6.41：默认值取自 PlaybackPrefs（记住上次选择，装机默认 .stopAtEnd）。
    @Published var mode: PlaybackMode = PlaybackPrefs.currentPlaybackMode
    /// V2.3：默认按视频原始比例完整显示（不裁切）。
    @Published var isAspectFill = false
    /// 拿不到系统音量滑杆时用的播放器自身音量（0...1）。
    @Published var playerVolume: Float = 1

    // MARK: - V6.16 AirPlay 状态
    /// 当前音频输出是否走 AirPlay（选中 Apple TV / 音箱后为 true）。
    @Published private(set) var isAirPlaying = false
    /// 画面是否真的切到了外部播放。V6.30 关掉直出后恒为 false，保留作状态兼容。
    @Published private(set) var isExternalPlaybackActive = false
    /// V6.30：当前 AirPlay 输出端口名（如「客厅的小米电视」）；nil 表示输出在本机。
    /// 由后台串行队列读出，投屏面板据此罗列当前播放设备。
    @Published private(set) var airPlayDeviceName: String?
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
    private var resumeAfterScrub = false
    private static let seekGuardDuration: TimeInterval = 0.32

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
        player = AVPlayer(url: previewURL ?? item.fileURL)
        // V6.30：AirPlay 视频直出必须关掉。开启时 iOS 把媒体 URL 整个交给接收端，
        // 由接收端接管播放时间线，本地 AVPlayer 进入 dormant：
        // AVPlayerItemDidPlayToEndTime 不再派发 → handleEnd() 永不执行 →
        // 列表播放 / 循环播放 / 单曲循环全部失效（真机反馈「播完一段就停」）。
        // 关掉后音频仍经 AVAudioSession 路由到 AirPlay 设备，画面留在手机 layer，
        // 本地 player 重新掌控时间线；也顺带消除接收端解释 preferredTransform
        // 造成的 90° 旋转。要在电视上看画面，走控制中心「屏幕镜像」（castSheet 已引导）。
        player.allowsExternalPlayback = false
        player.usesExternalPlaybackWhileExternalScreenIsActive = false
        self.mode = mode
        // V6.40：把「后台播放」开关写进系统级后台策略，必须在首次播放前设好。
        // 放在所有存储属性初始化之后，避免 Swift 的 self 未完全初始化检查。
        applyPlaybackPolicy()
        observe()
        installNowPlaying()
        // V3.2.1：进来就是播放态（不等 .task 里的异步准备）
        player.playImmediately(atRate: 1)
        isPlaying = true
        userWantsPlayback = true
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

    private func load(_ newItem: VideoItem, autoplay: Bool) {
        player.pause()
        item = newItem
        duration = max(newItem.duration, 0.01)
        currentTime = 0
        // V6.24：换片时清掉上一首残留的 seek 抑制 / 拖动态
        isSeekPending = false
        isScrubbing = false
        resumeAfterScrub = false
        player.replaceCurrentItem(with: AVPlayerItem(url: previewURL ?? newItem.fileURL))
        // V6.16：换片后 external playback 状态可能变化（本地文件 vs 已连接的设备）
        refreshAirPlayRoute()
        lastNowPlayingSecond = -1
        if autoplay {
            player.playImmediately(atRate: rate)
            isPlaying = true
            userWantsPlayback = true
            Task { await reloadDuration() }
        } else {
            isPlaying = false
            userWantsPlayback = false
        }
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
        if currentTime >= duration - 0.05 {
            seek(to: 0)
        }
        player.playImmediately(atRate: rate)
        isPlaying = true
        userWantsPlayback = true
        pushNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        userWantsPlayback = false
        pushNowPlaying()
    }

    /// V6.34：把 UI 播放态同步回 AVPlayer 的真实状态。
    /// PiP 关闭后系统可能暂停 player，此处以 rate 为准校正 isPlaying，
    /// 保证「按钮图标」与「画面是否真的在动」一致；不主动 play/pause，只对齐显示。
    func syncPlayingStateFromPlayer() {
        let reallyPlaying = player.rate > 0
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
            let enabled = UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey)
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
        guard UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey),
              userWantsPlayback, !isScrubbing else { return }
        // 会话必须在后台保持 active；补一次激活是幂等的。
        AudioSessionConfigurator.activate()
        guard player.currentItem != nil, player.rate <= 0 else { return }
        player.playImmediately(atRate: rate)
        isPlaying = true
        pushNowPlaying()
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), duration)
        currentTime = clamped
        // V6.24：先抑制 tick，等 AVPlayer 真正跳到目标帧再恢复 —— 否则
        // periodic observer 在这期间回调的旧时间会把进度条拽回去，肉眼就是闪。
        isSeekPending = true
        seekGuardUntil = Date().timeIntervalSinceReferenceDate + Self.seekGuardDuration
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                // 只解除抑制，不主动回写 player.currentTime() —— 某些时刻它仍可能
                // 是旧值，反而把进度条拉回去再闪一次；交给后续 tick 自然接上即可。
                guard let self, finished, self.isSeekPending else { return }
                self.isSeekPending = false
                self.seekGuardUntil = 0
            }
        }
    }

    /// V6.24：拖动中只改显示值，不发起连续 seek（那会让画面和进度条一起抖）。
    func scrub(to seconds: Double) {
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
        if isPlaying {
            player.rate = rate
        }
        pushNowPlaying()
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
        // V6.40：切后台前最后一次按 UserDefaults 结算系统级后台策略。
        // 这是必然触发的生命周期路径，覆盖「在 Me 设置页改开关 → 回播放器 → 切后台」
        // 且 didChangeNotification 万一漏掉的情况。
        applyPlaybackPolicy()
        // 先按当前开关结算系统级 PiP（关后台播放 / 关画中画就禁自动启动并停窗），
        // 再决定声音是否继续。两件事互不替代：pause() 拦不住小窗。
        onEnterBackground?()
        guard UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey) else {
            if isPlaying { pause() }
            return
        }
        // V6.39：开 = 主动维持音频。原实现在这里「什么都不做」，但 iOS 会在
        // App 挂起 / 音频中断时把 AVPlayer 暂停，一旦暂停就没人拉回来 → 声音断。
        // 重新激活会话并恢复 rate，才能真正「切后台继续播放声音」。
        ensureBackgroundAudio()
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
    /// V6.30 起 `allowsExternalPlayback = false`，画面留在手机 layer、
    /// 音频经 AVAudioSession 路由到设备，`isExternalPlaybackActive` 恒为 false，
    /// 面板据此引导用户用控制中心「屏幕镜像」在电视上看画面。
    ///
    /// V6.29 P0：一次投屏会连发多个 routeChange / interruption / didBecomeActive，
    /// 原先每次都在主线程同步读 `AVAudioSession.currentRoute`，既抢单例锁卡死
    /// 主线程，又让 3 个 @Published 连续触发整页重绘。现在：
    /// 1) 同步读取放到后台串行队列；2) 通知密集到达时合并成 120ms 内的一次；
    /// 3) 只有结果回主线程写 @Published。用户主动触发用 immediate 跳过等待。
    func refreshAirPlayRoute(immediate: Bool = false) {
        routeRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            let snapshot = airPlayRouteSnapshot()
            Task { @MainActor in
                self?.applyAirPlayRoute(snapshot)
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
    private func applyAirPlayRoute(_ snapshot: AirPlayRouteSnapshot) {
        isExternalPlaybackActive = player.isExternalPlaybackActive
        isAirPlaying = snapshot.hasAirPlayOutput || isExternalPlaybackActive
        airPlayDeviceName = snapshot.deviceName
        // 屏幕镜像会把系统音频一起送到 AirPlay 设备，路由命中即视为投屏中
        isCasting = isAirPlaying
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
        player.pause()
        isPlaying = false
        userWantsPlayback = false
        currentTime = duration
    }
}
