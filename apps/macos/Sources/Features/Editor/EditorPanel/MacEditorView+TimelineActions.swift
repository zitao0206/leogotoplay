import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 动作

    /// V2.7.6：按钮档位式缩放（放大一档分母 ×1.5、缩小一档间隔 ×2，由模型执行），以播放指针为锚点——
    /// 缩放前后指针在屏上的位置不动，同时把偏移夹进新内容范围。
    func zoomTimeline(zoomIn: Bool) {
        if zoomIn {
            model.zoomIn()
        } else {
            model.zoomOut()
        }

        // V2.7.8：缩放以时间轴 00:00 为锚，左边固定不动，只把滚动偏移夹回新范围
        let newPPS = model.pixelsPerSecond
        let maxOffset = max(0, CGFloat(model.outputDuration) * newPPS + timelineInset * 2 - timelineWidth)
        timelineOffset = min(max(0, timelineOffset), maxOffset)
        // 偏移可能没变（onChange 不触发），显式上报一次让缩略图按新档位重建
        model.updateVisibleWindow(offset: timelineOffset)
    }

    /// 内容落点：左端不留余量，片段起点（0.00）永远贴住面板左边，不随缩放漂移
    var timelineInset: CGFloat { MacTimelineView.leadingInset }

    /// Delete 键（V2.8.5）：素材区有选中就先删素材，否则删时间轴上选中的片段

    /// Delete 键（V2.8.5）：素材区有选中就先删素材，否则删时间轴上选中的片段
    func handleDeleteKey() {
        if !selectedMaterialIDs.isEmpty {
            deleteSelectedMaterials()
            return
        }
        guard model.isClipSelected, model.currentClipIndex != nil else { return }
        model.deleteClipAtPlayhead()
    }

    /// 添加本地视频：一次可以选多条，全部进素材列表（上不上时间轴由用户拖决定）
}
