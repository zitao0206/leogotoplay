import AVFoundation
import SwiftUI
import LeogotoPlayCore

/// 用 AVPlayerLayer 渲染视频（比 AVPlayerViewController 更适合自定义控件）。
struct VideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    /// V6.33：layer 就绪后回调，供 PiP 控制器绑定
    var onLayerReady: ((AVPlayerLayer) -> Void)?

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView(player: player)
        view.playerLayer.videoGravity = videoGravity
        // V6.33：layer 有真实尺寸（layoutSubviews）后再交给 PiP 控制器，
        // makeUIView 时 bounds 还是 0，过早创建会让 isPossible 一直为 false。
        view.onLayerReady = onLayerReady
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.videoGravity = videoGravity
        uiView.onLayerReady = onLayerReady
    }
}

final class PlayerContainerView: UIView {
    let playerLayer = AVPlayerLayer()
    /// V6.33：首次拿到非零尺寸时回调一次
    var onLayerReady: ((AVPlayerLayer) -> Void)?
    private var didNotifyLayerReady = false

    init(player: AVPlayer) {
        super.init(frame: .zero)
        backgroundColor = .black
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        layer.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
        if !didNotifyLayerReady, bounds.width > 0, bounds.height > 0 {
            didNotifyLayerReady = true
            onLayerReady?(playerLayer)
        }
    }
}
