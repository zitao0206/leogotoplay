import AVFoundation
import AppKit
import SwiftUI
import LeogotoCoolKit

struct MacPlayerProgressBar: View {
    let value: Double
    let duration: Double
    var onScrub: (Double, Bool) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let fraction = min(max(value / max(duration, 0.01), 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: 3)
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(2, width * fraction), height: 3)
                Circle()
                    .fill(Color.white)
                    .frame(width: 9, height: 9)
                    .offset(x: min(max(width * fraction - 4.5, 0), width - 9))
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let ratio = min(max(drag.location.x / width, 0), 1)
                        onScrub(ratio * duration, false)
                    }
                    .onEnded { drag in
                        let ratio = min(max(drag.location.x / width, 0), 1)
                        onScrub(ratio * duration, true)
                    }
            )
        }
        .frame(height: 18)
    }
}

// MARK: - 单击 / 双击捕获

/// 用一个 AppKit 视图区分单击与双击：单击播/暂停，双击全屏。
/// 单击动作延迟 0.25 秒执行，期间来了第二次点击就取消，避免双击顺带把播放切了两次。
