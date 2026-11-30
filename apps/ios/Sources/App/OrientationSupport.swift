import AVFoundation
import UIKit

/// V2.3 / V2.4：App 本体固定竖屏，播放页的「横屏」是把播放页整页旋转 90°，
/// 不改设备方向，所以列表和其它页面永远不会跟着转。
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = .portrait
}

/// V6.8：全局音频会话。
/// 之前工程里没有任何 AVAudioSession 配置，App 落在默认的 `.soloAmbient`：
/// 手机静音拨片拨到静音位时整个 App 都会被静音（表现为「全程没有声音」），
/// 音量键也只会去调铃声。这里固定成 `.playback` + `.moviePlayback`，
/// 静音拨片不再影响播放，音量键调的就是媒体音量。
enum AudioSessionConfigurator {
    /// 只改类别、不激活：启动时就激活会把用户正在听的其它 App 音乐掐掉
    static func configure() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        } catch {
            // 配置失败就保持系统默认，不阻塞启动
        }
    }

    /// 真正要出声前调用：改类别 + 激活会话
    static func activate() {
        configure()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // 激活失败（例如被其它 App 占用）不抛给播放器，继续尝试播放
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

    private func observeInterruption() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            AudioSessionConfigurator.activate()
        }
    }
}
