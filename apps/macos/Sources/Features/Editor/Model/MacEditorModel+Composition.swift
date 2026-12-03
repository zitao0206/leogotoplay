import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorModel {
    // MARK: - composition

    /// 按时间轴顺序把每条片段的素材拼成一条 composition（播放与导出共用）。
    /// 导出时如果静音，干脆不入音轨（省得再走 audioMix）。
    func makeComposition(includeAudio: Bool = true,
                                 excludingClipID: UUID? = nil) -> (composition: AVMutableComposition, total: Double) {
        let composition = AVMutableComposition()
        // total 只统计「真的插进 composition 的时长」：源文件视频轨不够长时，
        // 时间轴数字和成片长度必须一致，不能各自算一套。
        var total: Double = 0
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return (composition, total)
        }
        // V2.9.0：音轨改成「有真实音频段才建」 —— 空音轨会让 AVAssetExportSession 直接
        // 以 AVFoundationErrorDomain -11838 收场（无声视频的时间轴以前根本导不出来）
        var compositionAudio: AVMutableCompositionTrack?

        var cursor = CMTime.zero
        var transformApplied = false
        for clip in clips {
            if clip.id == excludingClipID { continue }
            guard let tracks = tracks(for: clip), let videoTrack = tracks.videoTrack else { continue }
            if !transformApplied {
                compositionVideo.preferredTransform = tracks.transform
                transformApplied = true
            }
            // 源视频轨覆盖不到整段时（容器时长写着 30 分钟、轨道只到 5 分钟），
            // 按交集插，宁可如实变短也不留一段黑屏空档。
            let range = effectiveVideoRange(for: clip, tracks: tracks)
            try? compositionVideo.insertTimeRange(range, of: videoTrack, at: cursor)
            total += CMTimeGetSeconds(range.duration)

            if includeAudio, let audioTrack = tracks.audioTrack, tracks.audioRange.duration > .zero {
                let start = CMTimeMaximum(range.start, tracks.audioRange.start)
                let end = CMTimeMinimum(range.end, tracks.audioRange.end)
                if end > start {
                    if compositionAudio == nil {
                        compositionAudio = composition.addMutableTrack(
                            withMediaType: .audio,
                            preferredTrackID: kCMPersistentTrackID_Invalid
                        )
                    }
                    try? compositionAudio?.insertTimeRange(
                        CMTimeRange(start: start, end: end),
                        of: audioTrack,
                        at: cursor + (start - range.start)
                    )
                }
            }
            cursor = cursor + range.duration
        }

        return (composition, total)
    }

    /// 片段实际能插进 composition 的视频范围（导出失败位置映射也用它，保证两边口径一致）
    func effectiveVideoRange(for clip: MacClip, tracks: MaterialTracks) -> CMTimeRange {
        var range = CMTimeRange(
            start: CMTime(seconds: max(0, clip.start), preferredTimescale: 600),
            duration: CMTime(seconds: max(0.01, clip.duration), preferredTimescale: 600)
        )
        if tracks.videoRange.duration > .zero {
            let clipped = range.intersection(tracks.videoRange)
            if clipped.duration > .zero { range = clipped }
        }
        return range
    }

    /// 导出的时间轴位置 → 具体片段（用于「跳过该片段并导出」）
    func clip(atCompositionTime seconds: Double,
                      excludingClipID: UUID?) -> (index: Int, clip: MacClip)? {
        var cursor = 0.0
        var last: (index: Int, clip: MacClip)?
        for (index, clip) in clips.enumerated() {
            if clip.id == excludingClipID { continue }
            guard let tracks = tracks(for: clip), tracks.videoTrack != nil else { continue }
            let length = CMTimeGetSeconds(effectiveVideoRange(for: clip, tracks: tracks).duration)
            guard length > 0 else { continue }
            if seconds <= cursor + length + 1e-6 { return (index, clip) }
            cursor += length
            last = (index, clip)
        }
        return last
    }

    func tracks(for clip: MacClip) -> MaterialTracks? {
        if let sourceID = clip.sourceID, let tracks = materialTracks[sourceID] {
            return tracks
        }
        guard let first = materials.first else { return nil }
        return materialTracks[first.id]
    }

    func rebuildComposition(preserveTime: Double?) {
        player.pause()
        isPlaying = false
        guard !clips.isEmpty else {
            outputDuration = 0
            currentTime = 0
            filmstrip = [:]
            filmstripInterval = 0
            player.replaceCurrentItem(with: nil)
            return
        }

        let built = makeComposition()
        // 时间轴的排版长度按片段时长算：素材缺源时合成拼不出来，但片段还在轴上
        // （显示成「媒体丢失」），不能因为 total = 0 就把时间轴缩没
        outputDuration = hasMissingFootage
            ? max(built.total, clips.reduce(0) { $0 + $1.duration })
            : built.total
        guard !hasMissingFootage, built.composition.tracks(withMediaType: .video).first != nil else {
            // 缺源：不挂一条「少了半截」的合成去播（时间轴和播放时间会错位），
            // 预览区改用「媒体丢失」占位，等原文件回来了刷新一次就好
            player.replaceCurrentItem(with: nil)
            currentTime = min(max(preserveTime ?? 0, 0), outputDuration)
            return
        }

        // 播放指针停在用户原来的位置（裁剪后不留 0.02 秒的倒退感）；只有真正 seek 时
        // 才避开片的最后一帧，否则会黑屏/seek 不到
        let uiTarget = min(max(preserveTime ?? 0, 0), outputDuration)
        let seekTarget = min(uiTarget, max(0, outputDuration - 0.02))
        isRebuildingPlayer = true
        player.replaceCurrentItem(with: AVPlayerItem(asset: built.composition))
        player.isMuted = isMuted
        currentTime = uiTarget
        player.seek(
            to: CMTime(seconds: seekTarget, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = uiTarget
                self.isRebuildingPlayer = false
            }
        }
    }
}
