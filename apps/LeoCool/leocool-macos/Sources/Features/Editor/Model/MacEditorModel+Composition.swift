import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorModel {
    // MARK: - composition

    /// 按时间轴顺序把每条片段的素材拼成一条 composition（播放与导出共用）。
    /// 导出时如果静音，干脆不入音轨（省得再走 audioMix）。
    func makeComposition(includeAudio: Bool = true,
                                 excludingClipID: UUID? = nil) -> (composition: AVMutableComposition, total: Double) {
        let composition = AVMutableComposition()
        // total 只统计「真的排进时间轴的时长」：源文件视频轨不够长时，
        // 时间轴数字和成片长度必须一致，不能各自算一套。
        var total: Double = 0
        // V2.9.0：音轨改成「有真实音频段才建」 —— 空音轨会让 AVAssetExportSession 直接
        // 以 AVFoundationErrorDomain -11838 收场（无声视频的时间轴以前根本导不出来）
        var compositionAudio: AVMutableCompositionTrack?
        // 纯音频时间轴没有视频轨：视频轨同样按需创建，一条音频都插不进去时就不建
        var compositionVideo: AVMutableCompositionTrack?

        var cursor = CMTime.zero
        var transformApplied = false
        var firstGeometry: (size: CGSize, transform: CGAffineTransform)?
        var mixedGeometry = false
        var hasUserRotation = false
        for clip in clips {
            if clip.id == excludingClipID { continue }
            guard let tracks = tracks(for: clip) else { continue }

            // 音频片段：只插音轨，画面留空（预览 / 成片里就是黑场）
            if tracks.videoTrack == nil {
                if includeAudio, let audioTrack = tracks.audioTrack {
                    let length = CMTime(seconds: max(0.01, clip.duration), preferredTimescale: 600)
                    let range = CMTimeRange(
                        start: CMTime(seconds: max(0, clip.start), preferredTimescale: 600),
                        duration: length
                    )
                    let start = CMTimeMaximum(range.start, tracks.audioRange.start)
                    let end = CMTimeMinimum(range.end, tracks.audioRange.end)
                    if end > start {
                        if compositionAudio == nil {
                            compositionAudio = composition.addMutableTrack(
                                withMediaType: .audio,
                                preferredTrackID: kCMPersistentTrackID_Invalid
                            )
                        }
                        let inserted = CMTimeRange(start: start, end: end)
                        let at = cursor + (start - range.start)
                        try? compositionAudio?.insertTimeRange(inserted, of: audioTrack, at: at)
                        if abs(clip.rate - 1) > 0.001 {
                            compositionAudio?.scaleTimeRange(
                                CMTimeRange(start: at, duration: inserted.duration),
                                toDuration: CMTime(seconds: max(0.01, CMTimeGetSeconds(inserted.duration) / clip.rate),
                                                   preferredTimescale: 600)
                            )
                        }
                    }
                    // 时间轴按片段输出的时长走：音频轨短一截就留静音，不能让后面的片段整体前移
                    let out = CMTime(seconds: max(0.01, clip.outputDuration), preferredTimescale: 600)
                    cursor = cursor + out
                    total += clip.outputDuration
                } else {
                    let out = CMTime(seconds: max(0.01, clip.outputDuration), preferredTimescale: 600)
                    cursor = cursor + out
                    total += clip.outputDuration
                }
                continue
            }

            guard let videoTrack = tracks.videoTrack else { continue }
            if compositionVideo == nil {
                compositionVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                )
            }
            guard let compositionVideo else { continue }
            // V2.10.0：多段尺寸 / 方向不一致时，轨道上的 transform 交给逐段 videoComposition 处理，
            // 这里必须留 identity，否则第一段会被「轨道 transform + 指令 transform」转两遍
            let geometry = (size: tracks.naturalSize, transform: tracks.transform)
            if let first = firstGeometry,
               abs(geometry.size.width - first.size.width) > 1
                || abs(geometry.size.height - first.size.height) > 1
                || !VideoGeometry.isSameTransform(geometry.transform, first.transform) {
                mixedGeometry = true
            }
            if firstGeometry == nil { firstGeometry = geometry }
            if clip.rotation != 0 { hasUserRotation = true }
            if !transformApplied {
                compositionVideo.preferredTransform = tracks.transform
                transformApplied = true
            }
            // 源视频轨覆盖不到整段时（容器时长写着 30 分钟、轨道只到 5 分钟），
            // 按交集插，宁可如实变短也不留一段黑屏空档。
            let range = effectiveVideoRange(for: clip, tracks: tracks)
            let outSeconds = max(0.01, CMTimeGetSeconds(range.duration) / clip.rate)
            let outDuration = CMTime(seconds: outSeconds, preferredTimescale: 600)
            try? compositionVideo.insertTimeRange(range, of: videoTrack, at: cursor)
            if abs(clip.rate - 1) > 0.001 {
                compositionVideo.scaleTimeRange(
                    CMTimeRange(start: cursor, duration: range.duration),
                    toDuration: outDuration
                )
            }
            total += outSeconds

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
                    let inserted = CMTimeRange(start: start, end: end)
                    let at = cursor + (start - range.start)
                    try? compositionAudio?.insertTimeRange(inserted, of: audioTrack, at: at)
                    if abs(clip.rate - 1) > 0.001 {
                        compositionAudio?.scaleTimeRange(
                            CMTimeRange(start: at, duration: inserted.duration),
                            toDuration: CMTime(seconds: max(0.01, CMTimeGetSeconds(inserted.duration) / clip.rate),
                                               preferredTimescale: 600)
                        )
                    }
                }
            }
            cursor = cursor + outDuration
        }
        // 用户旋转也交给逐段 videoComposition，轨道 transform 必须留 identity，避免转两遍
        if mixedGeometry || hasUserRotation { compositionVideo?.preferredTransform = .identity }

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
            guard let tracks = tracks(for: clip) else { continue }
            guard tracks.videoTrack != nil else {
                cursor += clip.outputDuration
                continue
            }
            let length = CMTimeGetSeconds(effectiveVideoRange(for: clip, tracks: tracks).duration) / clip.rate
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

    /// 逐段几何：每段在 composition 里的时间范围 + 自己的原始尺寸 / 方向（V2.10.0）
    /// 拼装顺序必须和 `makeComposition` 完全一致（跳过同一个 excludingClipID、同一套时长口径），
    /// 否则逐段变换会和画面错位。
    func compositionSegments(excludingClipID: UUID? = nil) -> [CompositionSegment] {
        var segments: [CompositionSegment] = []
        var cursor = CMTime.zero
        for clip in clips {
            if clip.id == excludingClipID { continue }
            guard let tracks = tracks(for: clip) else { continue }
            // 音频片段没有画面，但时间轴上照样占位：后面视频段的起始时间必须跟着往后推
            guard tracks.videoTrack != nil else {
                cursor = cursor + CMTime(seconds: max(0.01, clip.outputDuration), preferredTimescale: 600)
                continue
            }
            let range = effectiveVideoRange(for: clip, tracks: tracks)
            guard range.duration > .zero else { continue }
            let natural = tracks.naturalSize.width > 1 && tracks.naturalSize.height > 1
                ? tracks.naturalSize
                : tracks.pixelSize
            let outputDuration = CMTime(seconds: max(0.01, CMTimeGetSeconds(range.duration) / clip.rate),
                                        preferredTimescale: 600)
            segments.append(CompositionSegment(
                timeRange: CMTimeRange(start: cursor, duration: outputDuration),
                naturalSize: natural,
                preferredTransform: tracks.transform,
                rotationTurns: clip.rotation,
                cropRect: clip.cropRect
            ))
            cursor = cursor + outputDuration
        }
        return segments
    }

    /// 画布尺寸 = 第一条裁过片段的裁剪画面（都没裁就用第一段摆正后的显示尺寸）。
    /// 多段尺寸 / 裁剪框不同时都往这块画布里等比适配。
    var canvasSize: CGSize {
        let segments = compositionSegments()
        let reference = segments.first(where: { $0.hasCrop }) ?? segments.first
        let full = reference?.displaySize ?? CGSize(width: 1920, height: 1080)
        let crop = reference?.cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let even = { (value: CGFloat) in max(2, (value / 2).rounded() * 2) }
        return CGSize(width: even(full.width * crop.width),
                      height: even(full.height * crop.height))
    }

    /// 多段尺寸 / 方向不一致时才需要逐段重排；单一几何继续走原来的直通逻辑
    var needsPerSegmentFit: Bool {
        VideoGeometry.needsPerSegmentFit(compositionSegments())
    }

    /// 预览用的 videoComposition：和导出同一套「等比自适应 + 黑边」
    func previewVideoComposition(in composition: AVMutableComposition) -> AVMutableVideoComposition? {
        let segments = compositionSegments()
        guard VideoGeometry.needsPerSegmentFit(segments),
              let track = composition.tracks(withMediaType: .video).first else { return nil }
        let fps = Double(clips.first?.sourceID.flatMap { materialTracks[$0] }?.frameRate ?? 30)
        return VideoGeometry.makeVideoComposition(
            segments: segments,
            track: track,
            renderSize: canvasSize,
            frameRate: max(1, min(60, fps))
        )
    }

    // Swap only between edits, never replace a player item in the middle of a gesture.
    func adoptReadyProxies() {
        for (id, media) in decoding {
            guard let proxy = media.proxy, let video = media.proxyTrack else { continue }
            materialTracks[id]?.asset = proxy
            materialTracks[id]?.videoTrack = video
            materialTracks[id]?.videoRange = media.proxyVideoRange
            materialTracks[id]?.audioTrack = media.proxyAudio
            materialTracks[id]?.audioRange = media.proxyAudioRange
            decoding[id] = nil
        }
    }

    func rebuildComposition(preserveTime: Double?) {
        adoptReadyProxies()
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
            ? max(built.total, clips.reduce(0) { $0 + $1.outputDuration })
            : built.total
        // 纯音频时间轴没有视频轨，但只要音轨在就照样能播（预览区黑场 + 声音）
        let hasPlayableTrack = built.composition.tracks(withMediaType: .video).first != nil
            || built.composition.tracks(withMediaType: .audio).first != nil
        guard !hasMissingFootage, hasPlayableTrack else {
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
        let item = AVPlayerItem(asset: built.composition)
        // V2.10.0：多段素材尺寸 / 方向不一致时，按段等比适配到第一段的画布，
        // 否则第二段会被第一段的 transform 硬拉变形
        var readers: [URL: StreamingVideo] = [:]
        for media in decoding.values { readers[media.source.standardizedFileURL] = media.reader }
        if let video = built.composition.tracks(withMediaType: .video).first,
           let preview = EditorPreview.make(track: video, segments: compositionSegments(),
                                            readers: readers, size: canvasSize, fps: 30) {
            item.videoComposition = preview
        } else if let videoComposition = previewVideoComposition(in: built.composition) {
            item.videoComposition = videoComposition
        }
        player.replaceCurrentItem(with: item)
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
