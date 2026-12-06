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
    @Published var mode: PlaybackMode = .repeatOne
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

    init(item: VideoItem, queue: [VideoItem] = [], mode: PlaybackMode = .repeatOne, previewURL: URL? = nil) {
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
        observe()
        // V3.2.1：进来就是播放态（不等 .task 里的异步准备）
        player.playImmediately(atRate: 1)
        isPlaying = true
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
        routeRefreshWorkItem?.cancel()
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
        if autoplay {
            player.playImmediately(atRate: rate)
            isPlaying = true
            Task { await reloadDuration() }
        } else {
            isPlaying = false
        }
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
    }

    func pause() {
        player.pause()
        isPlaying = false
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
    }

    func setVolume(_ value: Float) {
        playerVolume = min(max(value, 0), 1)
        player.volume = playerVolume
    }

    func setMode(_ value: PlaybackMode) {
        mode = value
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
            Task { @MainActor in self?.refreshAirPlayRoute() }
        }
        refreshAirPlayRoute(immediate: true)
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
    }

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
        currentTime = duration
    }
}
