import AppKit
import CoreGraphics
import SwiftUI

extension MacTimelineView {
    // MARK: - 缩放

    // V2.11.1（P0）：捏合改为「手势起点间隔 × 累计倍率」直接交给模型吸附离散档位
    // （见 MacTimelineView.swift 的 MagnificationGesture），原始间隔的夹取与跨档判定都在模型层完成。
}
