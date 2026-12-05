import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// V1.1.0：系统音量读写。用隐藏的 MPVolumeView 拿到系统音量滑杆，改它的 value 即改系统音量。
@MainActor
final class SystemVolumeController: ObservableObject {
    let volumeView: MPVolumeView
    @Published private(set) var value: Float = 0.5

    private var slider: UISlider? {
        Self.findSlider(in: volumeView)
    }

    /// 模拟器上 MPVolumeView 可能拿不到系统音量滑杆，此时退回播放器自身音量。
    var isAvailable: Bool { slider != nil }

    private static func findSlider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        for sub in view.subviews {
            if let found = findSlider(in: sub) { return found }
        }
        return nil
    }

    /// 等 MPVolumeView 完成布局再取滑杆；最多等 ~2s。
    /// V6.29：音量读取挪到后台串行队列，这里用 continuation 等结果回来再返回，
    /// 保证 .task 里拿到的是真实系统音量而不是初始占位值。
    func refreshWhenReady() async {
        for _ in 0..<20 {
            if slider != nil { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let current = await withCheckedContinuation { (continuation: CheckedContinuation<Float, Never>) in
            AudioSessionConfigurator.workQueue.async {
                continuation.resume(returning: AVAudioSession.sharedInstance().outputVolume)
            }
        }
        value = current
    }

    init() {
        volumeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 240, height: 44))
        volumeView.showsVolumeSlider = true
        volumeView.alpha = 0.01
    }

    /// 读真实系统音量。V6.23 改用 AVAudioSession.outputVolume：
    /// MPVolumeView 平时不在视图层级里，它的 slider.value 不保证跟着物理音量键更新。
    /// V6.29 P0：outputVolume 同样是 AVAudioSession 同步 getter，放后台串行队列读，
    /// 回主线程再更新 @Published，避免与投屏路由切换抢单例锁。
    func refresh() {
        AudioSessionConfigurator.workQueue.async { [weak self] in
            let current = AVAudioSession.sharedInstance().outputVolume
            Task { @MainActor in self?.value = current }
        }
    }

    func set(_ newValue: Float) {
        let clamped = min(max(newValue, 0), 1)
        value = clamped
        guard let slider else { return }
        if abs(slider.value - clamped) > 0.001 {
            slider.setValue(clamped, animated: false)
        }
    }
}

/// 把 MPVolumeView 挂进视图层级（不挂进去拿不到可用的 slider）。
struct SystemVolumeHost: UIViewRepresentable {
    let controller: SystemVolumeController

    func makeUIView(context: Context) -> MPVolumeView {
        controller.volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
