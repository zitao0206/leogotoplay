import AppKit
import CoreGraphics
import SwiftUI

extension MacTimelineView {
    // MARK: - 播放指针

    /// 顶部小圆帽 + 通长指针，从刻度尺顶贯穿到拖动条上沿
    var playhead: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.white)
                .frame(width: 10, height: 7)
            Rectangle()
                .fill(Color.white)
                .frame(width: 2)
        }
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        .allowsHitTesting(false)
    }
}
