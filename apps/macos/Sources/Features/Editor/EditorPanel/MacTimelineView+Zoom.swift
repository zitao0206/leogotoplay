import AppKit
import CoreGraphics
import SwiftUI

extension MacTimelineView {
    // MARK: - 缩放

    /// 以时间轴 00:00 为锚点缩放：左边保持不动，偏移由 `.onChange(of: pixelsPerSecond)` 统一夹回新范围
    func applyZoom(multiplying factor: Double) {
        guard factor > 0, factor.isFinite else { return }
        // 放大 = 间隔变小（分母 ×1.5）；缩小 = 间隔变大（×2）；下限 1/30s，上限由模型按 t/4 夹住
        let newInterval = max(thumbnailInterval / factor, MacEditorModel.minThumbnailInterval)
        guard abs(newInterval - thumbnailInterval) > 1e-9 else { return }
        onSetThumbnailInterval(newInterval)
    }
}
