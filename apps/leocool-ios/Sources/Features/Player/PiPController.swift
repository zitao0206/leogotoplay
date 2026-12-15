import AVFoundation
import AVKit
import SwiftUI

/// V6.33：画中画（Picture-in-Picture）控制器。
/// 绑定播放器的 AVPlayerLayer，管理 AVPictureInPictureController 的可用时态、
/// 激活/停止、以及从 PiP 返回 App 时的 UI 恢复。
///
/// 注意：
/// - PiP 只能由系统/用户触发，代码不能凭空 start；`canStartPictureInPictureAutomaticallyFromInline`
///   打开后切到后台或按 Home 时系统会按用户系统设置自动进入小窗（iOS 14.2+）。
/// - **V6.36：小窗是系统按 `canStart...` 自动拉起的，与 AVPlayer 的 play/pause 完全独立。**
///   `AVPlayer.pause()` 拦不住小窗，只停画面。
/// - **V6.38：交互式上滑（Home 手势）时，系统对自动 PiP 的判定早于
///   `willResignActive`，仅把 `canStart...` 置 false 来不及（上一轮对普通切后台够用，
///   对上滑仍会冒小窗）。因此开关关闭时直接「销毁整个 controller」：系统里没有
///   AVPictureInPictureController，无论多早判定都无从自动拉起小窗，上滑就正常进后台。
///   开关重新打开时，用缓存的 layer 重建 controller。**
/// - V6.36 起开关状态的唯一真源是 `applySettings()` 直接读 UserDefaults，
///   不依赖 SwiftUI 的 onAppear / onChange / @AppStorage 刷新。
/// - PiP 激活时 AVFoundation 停止向原 AVPlayerLayer 供帧，主界面需要用占位图盖住黑屏。
/// - 模拟器对 PiP 支持不完整，必须真机验证。
/// - AVPictureInPictureControllerDelegate 是 @objc 协议，本类不标 @MainActor，
///   所有 UI 状态写入都显式切到主线程，避免协议一致性冲突。
final class PiPController: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    /// 系统是否支持 PiP（真机基本都支持；模拟器可能返回 false 或行为不完整）
    static func isSupported() -> Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// 当前 layer 能否进入 PiP（KVO）
    @Published private(set) var isPossible = false
    /// 是否正在小窗播放（KVO）
    @Published private(set) var isActive = false

    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var activeObservation: NSKeyValueObservation?
    /// V6.38：缓存 layer，开关重新打开时用它重建 controller。强持有，
    /// AVPlayerLayer 不反向引用本类，无循环；PlayerContainerView 也持有它。
    private var cachedLayer: AVPlayerLayer?
    /// V6.36：是否允许（自动或手动）进入小窗。由 applySettings() 从 UserDefaults 结算。
    private var allowAutomaticStart = false
    /// 从 PiP 点回「完成 / 放大」时，让页面恢复控制层 UI
    var onRestoreUI: (() -> Void)?
    /// PiP 停止（含用户点小窗关闭）后通知页面，把 UI 播放态同步回 player 真实状态
    var onDidStop: (() -> Void)?

    /// V6.38：开关结算的唯一入口。**必须主线程同步调用**。
    /// - 后台播放 或 画中画 任一关闭 → 销毁 controller（系统无从自动进小窗，上滑直接进后台）
    /// - 两个都开 → 需要时重建 controller 并允许自动启动
    func applySettings() {
        let backgroundPlay = UserDefaults.standard.bool(forKey: PlaybackPrefs.backgroundPlayKey)
        let pictureInPicture = UserDefaults.standard.bool(forKey: PlaybackPrefs.pictureInPictureKey)
        let allow = backgroundPlay && pictureInPicture
        allowAutomaticStart = allow
        if allow {
            rebuildControllerIfNeeded()
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
        } else {
            // 关键：不是只置 canStart=false，而是把 controller 整个移除。
            // 交互式上滑时系统提前锁定 PiP 决策，只有「没有 controller」才绝对可靠。
            teardownController()
        }
    }

    /// 缓存 layer；是否创建 controller 由当前开关决定。从 SwiftUI（主线程）调用。
    func attach(playerLayer: AVPlayerLayer) {
        guard Self.isSupported() else { return }
        if cachedLayer !== playerLayer {
            cachedLayer = playerLayer
            // layer 变化（视图/旋转重建）：旧 controller 作废，避免系统里残留
            // 带自动启动标志的「幽灵 controller」。
            teardownController()
        }
        if allowAutomaticStart { rebuildControllerIfNeeded() }
    }

    /// 只有开关允许、且 controller 不存在时才创建。
    private func rebuildControllerIfNeeded() {
        guard controller == nil, let layer = cachedLayer,
              let pip = AVPictureInPictureController(playerLayer: layer) else { return }
        pip.delegate = self
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        controller = pip
        possibleObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial]) { [weak self] ctrl, _ in
            let value = ctrl.isPictureInPicturePossible
            DispatchQueue.main.async { self?.isPossible = value }
        }
        activeObservation = pip.observe(\.isPictureInPictureActive, options: [.initial]) { [weak self] ctrl, _ in
            let value = ctrl.isPictureInPictureActive
            DispatchQueue.main.async { self?.isActive = value }
        }
    }

    /// 彻底移除 controller（KVO / delegate / 系统注册），但保留 cachedLayer 供重建。
    private func teardownController() {
        possibleObservation?.invalidate()
        possibleObservation = nil
        activeObservation?.invalidate()
        activeObservation = nil
        // 先摘 delegate，避免 stop 触发 didStop 回调把 UI 播放态误同步。
        controller?.delegate = nil
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        controller?.stopPictureInPicture()
        controller = nil
        // controller 没了，占位图/手动按钮状态一并归零。
        isPossible = false
        isActive = false
    }

    /// 用户主动点「启动画中画」。开关未同时开启时不允许手动绕过设置。
    func start() {
        guard allowAutomaticStart,
              let controller, controller.isPictureInPicturePossible,
              !controller.isPictureInPictureActive else { return }
        controller.startPictureInPicture()
    }

    /// 无条件尝试停窗（controller 为 nil 时是 no-op）。
    func stop() {
        controller?.stopPictureInPicture()
    }

    deinit {
        possibleObservation?.invalidate()
        activeObservation?.invalidate()
    }

    // MARK: - AVPictureInPictureControllerDelegate（@objc）
    // delegate 回调默认在主线程，直接更新 @Published；保险起见用主线程投递。

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isActive = true }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.isActive = false
            self.onDidStop?()
        }
    }

    /// 用户从小窗点「返回 App」：系统要求恢复 UI 后回调 completion(true)
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        DispatchQueue.main.async {
            self.onRestoreUI?()
            completionHandler(true)
        }
    }
}
