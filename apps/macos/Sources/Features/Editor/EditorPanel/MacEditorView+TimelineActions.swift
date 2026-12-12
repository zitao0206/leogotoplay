import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 动作

    /// 按钮档位式缩放：以播放指针当前在屏幕上的位置为锚点。
    /// 时间轴放得下时保持 0 偏移、指针跟时间走；放不下时保留指针的屏幕位置，
    /// 只有指针会被推出视图时才平移时间轴，不强制居中。
    func zoomTimeline(zoomIn: Bool) {
        let oldPPS = model.pixelsPerSecond
        let time = min(max(model.currentTime, 0), max(model.outputDuration, 0))
        let anchorX = timelineInset + CGFloat(time) * oldPPS - timelineOffset

        if zoomIn {
            model.zoomIn()
        } else {
            model.zoomOut()
        }

        applyTimelineZoomAnchor(anchorX: anchorX, time: time, oldPPS: oldPPS)
    }

    /// 捏合缩放：模型把间隔吸附到离散档位后，仍按同一个屏幕锚点修正滚动偏移。
    func zoomTimeline(toThumbnailInterval interval: Double) {
        let oldPPS = model.pixelsPerSecond
        let time = min(max(model.currentTime, 0), max(model.outputDuration, 0))
        let anchorX = timelineInset + CGFloat(time) * oldPPS - timelineOffset

        model.setThumbnailInterval(interval)
        applyTimelineZoomAnchor(anchorX: anchorX, time: time, oldPPS: oldPPS)
    }

    /// 缩放后修正 offset：
    /// - 新内容宽度 <= 视口：回到适配状态，offset=0，指针恢复随时间移动；
    /// - 新内容宽度 > 视口：offset = 指针时间的新坐标 - 旧屏幕位置，让指针留在原位；
    ///   若这个值越界（靠近 00:00 或结尾），夹到轨道边界，指针仍留在视图内。
    private func applyTimelineZoomAnchor(anchorX: CGFloat, time: Double, oldPPS: CGFloat) {
        let newPPS = model.pixelsPerSecond
        guard abs(newPPS - oldPPS) > 0.0001 else { return }

        let viewport = max(timelineWidth, 1)
        let contentWidth = CGFloat(model.outputDuration) * newPPS
            + timelineInset + MacTimelineView.trailingInset

        if contentWidth <= viewport {
            timelineOffset = 0
        } else {
            let maxOffset = max(0, contentWidth - viewport)
            // 右侧边界保护：指针最多停在距视口右边 30pt 的安全线内。
            // 快靠近结尾时继续放大，时间轴会向右展开、指针固定在这条线上，
            // 而不是被推到窗口边缘或裁掉。
            let rightGuardX = max(0, viewport - MacTimelineView.trailingInset)
            let minOffsetForRightGuard = timelineInset + CGFloat(time) * newPPS - rightGuardX
            let desired = timelineInset + CGFloat(time) * newPPS - anchorX
            let clamped = max(desired, minOffsetForRightGuard)
            timelineOffset = min(max(0, clamped), maxOffset)
        }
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
