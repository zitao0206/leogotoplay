import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorModel {
    // MARK: - 编辑操作

    /// 撤销：片段表快照回退，退下来的现场压进重置栈
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        let oldInterval = thumbnailInterval
        redoStack.append(clips)
        clips = previous
        if clips.isEmpty { filmAnchorDuration = nil }
        canUndo = !undoStack.isEmpty
        canRedo = true
        rebuildComposition(preserveTime: currentTime)
        keepScale(oldInterval)
        persist()
    }

    /// 重置：撤销的反操作——把最近一次撤掉的现场按原样铺回来，可以一直恢复到最新
    func redo() {
        guard let next = redoStack.popLast() else { return }
        let oldInterval = thumbnailInterval
        undoStack.append(clips)
        if undoStack.count > 30 { undoStack.removeFirst() }
        clips = next
        if clips.isEmpty { filmAnchorDuration = nil }
        canUndo = true
        canRedo = !redoStack.isEmpty
        rebuildComposition(preserveTime: currentTime)
        keepScale(oldInterval)
        persist()
    }

    /// 在播放头处把当前片段切成两段
    func splitAtPlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let clip = clips[anchor.index]
        // 播放头正好压在片段端点（比如刚在这一刀切过）什么都不做，不弹提示
        guard anchor.sourceTime - clip.start > 0.05, clip.end - anchor.sourceTime > 0.05 else { return }
        pushUndo()
        // V2.7.13：左段沿用原 id，右段新建，切割只重画右段，不整条闪
        let right = MacClip(sourceID: clip.sourceID, start: anchor.sourceTime, end: clip.end,
                            groupID: clip.groupID, rotationTurns: clip.rotationTurns, speed: clip.speed, crop: clip.crop)
        clips[anchor.index] = MacClip(id: clip.id, sourceID: clip.sourceID, start: clip.start, end: anchor.sourceTime,
                                      groupID: clip.groupID, rotationTurns: clip.rotationTurns, speed: clip.speed, crop: clip.crop)
        clips.insert(right, at: anchor.index + 1)
        // 右段换了 id，旧槽位不搬过去就会先灰一片再慢慢补图（用户看到的就是闪/消失）
        remapFilmstrip(clipID: clip.id, oldStart: clip.start, newClip: right, to: right.id)
        rebuildComposition(preserveTime: currentTime)
        requestFilmstrip()
        persist()
    }

    /// 播放头当前落在哪个片段（时间轴的选中框跟着它走）
    /// 是否选中了时间轴上的片段：点编辑区空白会取消，点时间轴/用工具按钮会重新选中
    /// 加一次就让时间轴滚回最左（向左分割后剩余内容顶头显示）
    var currentClipIndex: Int? { isClipSelected ? clipAt(currentTime)?.index : nil }
    var clipCount: Int { clips.count }
    /// 播放头要落在某段「里面」（离两头都还有内容）才能裁剪：
    /// 刚 Cut 完播放头就压在刀口上，两边都裁不出东西，这时两个裁剪按钮都应该是灰的，
    /// 否则向右裁会把右段整段裁没、向左裁会把左段整段裁没。
    var canTrimAtPlayhead: Bool {
        guard let anchor = clipAt(currentTime) else { return false }
        let clip = clips[anchor.index]
        return anchor.sourceTime - clip.start > 0.05 && clip.end - anchor.sourceTime > 0.05
    }
    var canTrimBefore: Bool { canTrimAtPlayhead }
    var canTrimAfter: Bool { canTrimAtPlayhead }

    /// 顺时针旋转当前片段 90°：只改画面，时间轴缩略图保持原样。
    /// 播放区域尺寸固定，旋转后的画面在区域内等比自适应。
    func rotateCurrentClip() {
        guard let anchor = clipAt(currentTime), isClipSelected else { return }
        pause()
        pushUndo()
        var clip = clips[anchor.index]
        clip.rotationTurns = (clip.rotation + 1) % 4
        clips[anchor.index] = clip
        rebuildComposition(preserveTime: currentTime)
        persist()
    }

    /// 删除播放头所在的片段；删到一段不剩就回到「拖素材进来」的空状态
    func deleteClipAtPlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let oldInterval = thumbnailInterval
        pushUndo()
        clips.remove(at: anchor.index)
        if clips.isEmpty { filmAnchorDuration = nil }
        rebuildComposition(preserveTime: currentTime)
        keepScale(oldInterval)
        persist()
    }

    /// 向左裁剪（V2.7.17）：只裁「选中这一段」——把它从播放头处切掉左半，右半接着用，
    /// 前面、后面的片段一根汗毛都不动；播放指针停在（裁完后）这一段的起点。
    func trimBeforePlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let clip = clips[anchor.index]
        guard anchor.sourceTime - clip.start > 0.05, clip.end - anchor.sourceTime > 0.05 else { return }
        let oldInterval = thumbnailInterval
        pushUndo()
        let trimmed = MacClip(id: clip.id, sourceID: clip.sourceID, start: anchor.sourceTime, end: clip.end,
                              groupID: clip.groupID, rotationTurns: clip.rotationTurns, speed: clip.speed, crop: clip.crop)
        // 裁到只剩不到最短时长的碎屑，就当这整段被裁掉（用户看到的是「右边这段应该消失」）
        guard trimmed.duration >= Self.minClipDuration else {
            removeClipWithoutUndo(at: anchor.index)
            return
        }
        clips[anchor.index] = trimmed
        remapFilmstrip(clipID: clip.id, oldStart: clip.start, newClip: trimmed)
        // 播放头对准这一段的起点：它前面所有片段的时长之和
        let head = clips[..<anchor.index].reduce(0) { $0 + $1.outputDuration }
        rebuildComposition(preserveTime: head)
        requestFilmstrip()
        keepScale(oldInterval)
        persist()
    }

    /// 向右裁剪（V2.7.17）：同样只裁「选中这一段」——从播放头处切掉右半，
    /// 后面的片段原地保留（整体往前接上）；播放指针停在原处（新的段末）。
    func trimAfterPlayhead() {
        guard let anchor = clipAt(currentTime) else { return }
        let clip = clips[anchor.index]
        guard anchor.sourceTime - clip.start > 0.05, clip.end - anchor.sourceTime > 0.05 else { return }
        let oldInterval = thumbnailInterval
        pushUndo()
        let trimmed = MacClip(id: clip.id, sourceID: clip.sourceID, start: clip.start, end: anchor.sourceTime,
                              groupID: clip.groupID, rotationTurns: clip.rotationTurns, speed: clip.speed, crop: clip.crop)
        // 往右裁到几乎不留东西：整段删掉，不留一条几像素宽的碎条
        guard trimmed.duration >= Self.minClipDuration else {
            removeClipWithoutUndo(at: anchor.index)
            return
        }
        clips[anchor.index] = trimmed
        remapFilmstrip(clipID: clip.id, oldStart: clip.start, newClip: trimmed)
        rebuildComposition(preserveTime: currentTime)
        requestFilmstrip()
        keepScale(oldInterval)
        persist()
    }

    /// 短于这个时长的片段在时间轴上只会剩一条几像素的碎条，裁剪时直接整段去掉
    static let minClipDuration = 0.1

    /// 裁剪把一段裁没了：连段带缩略图一起清掉，播放头落在它原来的位置（已被前一段吸附）
    func removeClipWithoutUndo(at index: Int) {
        let oldInterval = thumbnailInterval
        clips.remove(at: index)
        if clips.isEmpty {
            filmAnchorDuration = nil
            filmstrip = [:]
        } else {
            let head = clips[..<min(index, clips.count)].reduce(0) { $0 + $1.outputDuration }
            rebuildComposition(preserveTime: min(currentTime, head))
        }
        requestFilmstrip()
        keepScale(oldInterval)
        persist()
    }

    /// 剪辑后把缩放换算回「每秒像素不变」的档位：剩下的时间轴只变短，不被重新拉伸
    func keepScale(_ interval: Double) {
        guard outputDuration > 0.05, interval > 0 else { return }
        let base = baseThumbnailInterval
        let raw = interval <= base
            ? log(base / interval) / log(Self.zoomInStep)
            : -log(interval / base) / log(Self.zoomOutStep)
        let ceiling = base > Self.minThumbnailInterval
            ? log(base / Self.minThumbnailInterval) / log(Self.zoomInStep)
            : 0
        let level = raw > 0 ? min(raw, ceiling) : max(raw, -Self.maxScaleOutLevels)
        guard abs(level - zoomLevel) > 1e-6 else { return }
        zoomLevel = level
        updateVisibleWindow(offset: timelineScrollOffset)
    }

    func pushUndo() {
        undoStack.append(clips)
        if undoStack.count > 30 { undoStack.removeFirst() }
        canUndo = true
        // 撤销之后再动一下时间轴，旧的「重置」分支就作废了
        if !redoStack.isEmpty {
            redoStack.removeAll()
            canRedo = false
        }
    }

    /// 输出时间 -> 落在哪个片段、对应源视频的哪一秒（变速后本地时间要乘回速度）
    func clipAt(_ outputTime: Double) -> (index: Int, sourceTime: Double)? {
        guard !clips.isEmpty else { return nil }
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            let end = cursor + clip.outputDuration
            // 播放头正好压在片段交界（例如刚切完）时归右侧片段：
            // 切割后默认选中右边那一段，左侧自动变非选中
            if outputTime < end - 1e-6 || index == clips.count - 1 {
                let local = min(max(outputTime - cursor, 0), clip.outputDuration)
                return (index, clip.start + local * clip.rate)
            }
            cursor = end
        }
        return nil
    }

    /// 当前选中片段（工具栏「变速」面板用）
    var selectedClip: MacClip? {
        guard isClipSelected, let anchor = clipAt(currentTime) else { return nil }
        return clips[anchor.index]
    }

    /// 给当前片段设置播放速度（0.25…10 倍）。播放头下的画面保持不动，只改时间轴长度。
    func setSpeed(_ speed: Double) {
        guard let anchor = clipAt(currentTime), isClipSelected else { return }
        let clamped = min(max(speed, 0.25), 10)
        var clip = clips[anchor.index]
        guard abs(clip.rate - clamped) > 0.001 else { return }
        pause()
        pushUndo()
        let head = clips[..<anchor.index].reduce(0) { $0 + $1.outputDuration }
        let local = max(0, anchor.sourceTime - clip.start)
        clip.speed = clamped
        clips[anchor.index] = clip
        let newTime = head + local / clip.rate
        rebuildComposition(preserveTime: newTime)
        keepScale(thumbnailInterval)
        persist()
    }

    /// 速度文案：整数不带小数，其余保留 1~2 位
    static func speedLabel(_ speed: Double) -> String {
        if abs(speed - round(speed)) < 0.001 { return "\(Int(round(speed)))x" }
        if abs(speed * 10 - round(speed * 10)) < 0.001 {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2fx", speed)
    }
}
