import AVFoundation
import UIKit

/// V2.3 / V2.4：App 本体固定竖屏，播放页的「横屏」是把播放页整页旋转 90°，
/// 不改设备方向，所以列表和其它页面永远不会跟着转。
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = .portrait
}

/// V6.50：启动图和播放器要盖住/隐藏状态栏。
/// 因为 SwiftUI 的 `.statusBarHidden` 在启动首帧要等一轮布局才生效，状态栏会闪一下
/// （黑底启动图上先出现时间，再消失）。这里关掉 VC 决定状态栏、改用 UIApplication 全局控制，
/// 配合 Info.plist 的 UIStatusBarHidden=true，让启动全程稳定隐藏，启动完成后再一次性显示。
enum AppStatusBar {
    static func setHidden(_ hidden: Bool, animated: Bool = true) {
        UIApplication.shared.setStatusBarHidden(hidden, with: animated ? .fade : .none)
    }
}

/// V6.8：全局音频会话。
/// 之前工程里没有任何 AVAudioSession 配置，App 落在默认的 `.soloAmbient`：
/// 手机静音拨片拨到静音位时整个 App 都会被静音（表现为「全程没有声音」），
/// 音量键也只会去调铃声。这里固定成 `.playback` + `.moviePlayback`，
/// 静音拨片不再影响播放，音量键调的就是媒体音量。
/// V6.29 P0：AVAudioSession 的 getter / setter 都是同步跨进程调用，且共享一把
/// 单例锁。AirPlay 投屏时系统连发 routeChange / interruption / didBecomeActive，
/// 若这些回调都在主线程读写单例，会互相抢锁把主线程卡在 __ulock_wait 上
/// （表现：投屏几次后 App 完全无响应）。这里把全部访问串行化到一条后台队列，
/// 通知也改在后台队列派发，主线程只负责更新 UI 状态。
enum AudioSessionConfigurator {
    /// 所有 AVAudioSession 同步访问共用这一条串行后台队列，杜绝并发抢锁。
    static let workQueue = DispatchQueue(label: "com.leocool.audiosession", qos: .utility)

    /// 通知监听专用队列（底层复用 workQueue，保证与读写串行）。
    static let notificationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.leocool.audiosession.notifications"
        queue.underlyingQueue = workQueue
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    /// 只改类别、不激活：启动时就激活会把用户正在听的其它 App 音乐掐掉。
    /// V6.29：改为异步投递到后台队列；AVPlayer 开始播放时系统会隐式激活会话，
    /// 因此调用处不必同步等待，主线程也不会被 setCategory 阻塞。
    static func configure() {
        workQueue.async {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
            } catch {
                // 配置失败就保持系统默认，不阻塞启动
            }
        }
    }

    /// 真正要出声前调用：改类别 + 激活会话，同样在后台队列串行执行。
    static func activate() {
        workQueue.async {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
            } catch {
                // 配置失败就保持系统默认
            }
            do {
                try session.setActive(true)
            } catch {
                // 激活失败（例如被其它 App 占用）不抛给播放器，继续尝试播放
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private var interruptionObserver: NSObjectProtocol?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        AudioSessionConfigurator.configure()
        observeInterruption()
        return true
    }

    /// 回到前台时再对齐一次类别（不激活，避免打断别人的播放）
    func applicationDidBecomeActive(_ application: UIApplication) {
        AudioSessionConfigurator.configure()
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        return OrientationLock.mask
    }

    /// V6.29 P0：中断通知也在后台队列派发，回调里不直接碰主线程音频会话。
    private func observeInterruption() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: AudioSessionConfigurator.notificationQueue
        ) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            AudioSessionConfigurator.activate()
        }
    }
}
