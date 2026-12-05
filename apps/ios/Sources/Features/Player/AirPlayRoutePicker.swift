import AVKit
import SwiftUI
import LeogotoPlayCore

/// V2.3 / V6.16：投屏用的系统 AirPlay 设备选择按钮。
///
/// V6.16 补上 delegate 与透明背景：之前没有任何回调，播放页不知道用户
/// 是否点开了系统路由面板，控件会在 3 秒后照常自动隐藏；系统按钮在深色
/// 卡片上也会带默认底色。
struct AirPlayRoutePicker: UIViewRepresentable {
    /// 系统路由面板弹出 / 收起时回调（播放页据此暂停控件自动隐藏、刷新路由状态）。
    var onPresentationChange: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onPresentationChange: onPresentationChange)
    }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.accent)
        // 视频设备排在列表最上面（Apple TV / 支持 AirPlay 的电视）
        view.prioritizesVideoDevices = true
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        context.coordinator.onPresentationChange = onPresentationChange
    }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onPresentationChange: ((Bool) -> Void)?

        init(onPresentationChange: ((Bool) -> Void)?) {
            self.onPresentationChange = onPresentationChange
        }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            onPresentationChange?(true)
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            onPresentationChange?(false)
        }
    }
}
