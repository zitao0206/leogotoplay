import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorModel {
    // MARK: - 载入

    /// 读素材轨道 + 校验时间轴现场 + 还原播放头 / 缩放
    func load() async {
        guard !didLoad else { return }
        didLoad = true
        guard !materials.isEmpty || !pendingClips.isEmpty else { return }
        // 链接模式：原文件随时可能被移走 / 放回来，先把巡检挂上（有变化才刷新）
        startMissingMediaWatch()
        isLoading = true
        // 链接模式：先把「原文件还在不在」算出来，缺源的素材不用再去读轨道
        refreshMissingMaterials()
        for material in materials {
            await loadTracks(for: material)
            loadThumbnail(for: material)
        }
        isLoading = false

        clips = validated(pendingClips)
        guard !clips.isEmpty else { return }
        rebuildComposition(preserveTime: pendingTime ?? 0)
        player.isMuted = isMuted
        filmstrip = [:]
        filmstripInterval = 0
        filmAnchorDuration = pendingAnchor ?? clips.first?.duration
        setZoomLevel(pendingZoom ?? 0)
        restoredScrollTime = pendingTime
        updateVisibleWindow(offset: timelineScrollOffset)
    }

    func loadTracks(for material: MacProjectMaterial) async {
        // 原文件已经不在了：直接跳过，素材按存档里的时长留着，界面上标「媒体丢失」
        guard !isSourceMissing(material.id) else { return }
        defer { mediaPreparation = nil }
        let asset: AVURLAsset
        do {
            let resolved = try await CompatibleMedia.shared.resolve(material.url) { progress in
                if !Task.isCancelled { self.mediaPreparation = progress }
            }
            try Task.checkCancellation()
            asset = AVURLAsset(url: resolved)
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
            return
        }
        var duration = max(material.duration, 0.1)
        if let cmDuration = try? await asset.load(.duration) {
            duration = max(CMTimeGetSeconds(cmDuration), 0.1)
        }
        let video = try? await asset.loadTracks(withMediaType: .video).first
        let audio = try? await asset.loadTracks(withMediaType: .audio).first
        // 容器时长 ≠ 视频轨真实长度的情况（录屏中断、下载半截、moov 被改坏）
        // 以前直接信容器时长：时间轴显示 30 分钟，插进 composition 只有 5 分钟，导出就跟着截断。
        var videoRange = CMTimeRange.zero
        if let video, let range = try? await video.load(.timeRange), range.duration > .zero {
            videoRange = range
            let mediaEnd = CMTimeGetSeconds(range.end)
            if mediaEnd > 0.1, mediaEnd < duration - 1.0 {
                let container = duration
                duration = mediaEnd
                errorMessage = T("该文件容器标注 {1}，实际视频轨只有 {2}，已按实际时长导入",
                                 container.timecode, mediaEnd.timecode)
            }
        }
        var audioRange = CMTimeRange.zero
        if let audio, let range = try? await audio.load(.timeRange) {
            audioRange = range
        }
        let transform = (try? await video?.load(.preferredTransform)) ?? .identity
        var naturalSize = CGSize.zero
        var pixelSize = CGSize.zero
        var frameRate: Double = 30
        var codec = "h264"
        if let video {
            if let natural = try? await video.load(.naturalSize) {
                naturalSize = natural
                // 按 preferredTransform 摆正后的显示尺寸，竖屏素材才不会算成横屏分辨率
                let box = CGRect(origin: .zero, size: natural).applying(transform)
                pixelSize = CGSize(width: max(2, abs(box.width)), height: max(2, abs(box.height)))
            }
            if let fps = try? await video.load(.nominalFrameRate), fps > 1 {
                frameRate = Double(fps)
            }
            if let formats = try? await video.load(.formatDescriptions), let first = formats.first,
               CMFormatDescriptionGetMediaSubType(first) == kCMVideoCodecType_HEVC {
                codec = "hevc"
            }
        }
        let fileSize = Int64((try? FileManager.default.attributesOfItem(atPath: material.url.path)[.size] as? Int) ?? 0)
        let bitrateKbps = duration > 0.1 ? Double(fileSize) * 8 / duration / 1000 : 0
        materialTracks[material.id] = MaterialTracks(
            asset: asset,
            videoTrack: video,
            audioTrack: audio,
            audioRange: audioRange,
            videoRange: videoRange,
            transform: transform,
            duration: duration,
            naturalSize: naturalSize,
            pixelSize: pixelSize,
            frameRate: frameRate,
            codec: codec,
            bitrateKbps: bitrateKbps,
            fileSize: fileSize
        )
        if let index = materials.firstIndex(where: { $0.id == material.id }) {
            materials[index].duration = duration
        }
    }

    /// 首帧缩略图：优先用项目目录里缓存的那张，没有就现取并写回
    func loadThumbnail(for material: MacProjectMaterial) {
        // 音频没有画面可截：不生成、也不留占位首帧，时间轴那边按音符样式画
        guard !VideoItem.isAudioFileName(material.url.lastPathComponent) else { return }
        if let image = MacProjectStore.thumbnail(for: material.id),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            materialThumbnails[material.id] = cg
            return
        }
        let id = material.id
        let url = materialTracks[material.id]?.asset.url ?? material.url
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 400, height: 400)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let frame = try? await generator.image(at: .zero) {
                MacProjectStore.writeThumbnail(frame.image, for: id)
                self?.materialThumbnails[id] = frame.image
            }
        }
    }
}
