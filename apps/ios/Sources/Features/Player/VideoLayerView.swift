import AVFoundation
import SwiftUI
import LeogotoPlayCore

/// 用 AVPlayerLayer 渲染视频（比 AVPlayerViewController 更适合自定义控件）。
struct VideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    /// 顺时针旋转圈数（0…3）。固定容器内只旋转、等比缩放画面，不改容器尺寸。
    var rotationTurns: Int = 0
    /// 源画面显示尺寸（已应用 preferredTransform），用来算旋转后的等比缩放。
    var videoSize: CGSize = .zero
    /// 播放器底色。
    var backgroundColor: UIColor = .black
    /// 优先适配高度：缩放后高度填满容器，宽度超出部分裁切。
    var preferHeightFill: Bool = false
    /// V6.33：layer 就绪后回调，供 PiP 控制器绑定
    var onLayerReady: ((AVPlayerLayer) -> Void)?

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView(player: player)
        view.playerLayer.videoGravity = videoGravity
        view.backgroundColor = backgroundColor
        view.preferHeightFill = preferHeightFill
        view.rotationTurns = rotationTurns
        view.videoSize = videoSize
        // V6.33：layer 有真实尺寸（layoutSubviews）后再交给 PiP 控制器，
        // makeUIView 时 bounds 还是 0，过早创建会让 isPossible 一直为 false。
        view.onLayerReady = onLayerReady
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.videoGravity = videoGravity
        uiView.backgroundColor = backgroundColor
        uiView.preferHeightFill = preferHeightFill
        uiView.rotationTurns = rotationTurns
        uiView.videoSize = videoSize
        uiView.setNeedsLayout()
        uiView.onLayerReady = onLayerReady
    }
}

final class PlayerContainerView: UIView {
    let playerLayer = AVPlayerLayer()
    /// V6.33：首次拿到非零尺寸时回调一次
    var onLayerReady: ((AVPlayerLayer) -> Void)?
    var rotationTurns: Int = 0
    var videoSize: CGSize = .zero
    var preferHeightFill: Bool = false
    private var didNotifyLayerReady = false

    init(player: AVPlayer) {
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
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
        layoutPlayerLayer()
        if !didNotifyLayerReady, bounds.width > 0, bounds.height > 0 {
            didNotifyLayerReady = true
            onLayerReady?(playerLayer)
        }
    }

    private func layoutPlayerLayer() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        playerLayer.setAffineTransform(.identity)
        let turns = rotationTurns % 4

        guard videoSize.width > 0, videoSize.height > 0 else {
            playerLayer.frame = bounds
            return
        }
        guard turns != 0 || preferHeightFill else {
            playerLayer.frame = bounds
            return
        }

        // 旋转 90°/270° 后宽高互换。
        let swapped = turns % 2 == 1
        let fittedWidth = swapped ? videoSize.height : videoSize.width
        let fittedHeight = swapped ? videoSize.width : videoSize.height

        // 未旋转时优先适配高度：高度填满容器，超出宽度裁切。
        // 旋转后用等比适配，保持完整画面。
        let scale = (preferHeightFill && turns == 0)
            ? bounds.height / fittedHeight
            : min(bounds.width / fittedWidth, bounds.height / fittedHeight)
        let layerSize = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)

        playerLayer.bounds = CGRect(origin: .zero, size: layerSize)
        playerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        playerLayer.setAffineTransform(
            CGAffineTransform(rotationAngle: CGFloat(turns) * .pi / 2)
        )
    }
}
