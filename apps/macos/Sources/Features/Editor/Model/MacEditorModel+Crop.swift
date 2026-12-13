import AVFoundation
import AppKit
import CoreGraphics
import Foundation

extension MacEditorModel {
    // MARK: - 画面裁剪

    /// 当前播放头所在片段；裁剪作用在这一段自己的画面上。
    var cropTargetIndex: Int? {
        clipAt(currentTime)?.index ?? (isClipSelected ? currentClipIndex : nil)
    }

    /// 当前片段的裁剪框（归一化到摆正 + 用户旋转后的画面）
    var currentCropRect: CGRect {
        guard let index = cropTargetIndex else { return Self.fullCropRect }
        return clips[index].cropRect
    }

    /// 只有当前片段带视频轨才能裁剪：纯音频段没有画面。
    var canCrop: Bool {
        guard let index = cropTargetIndex else { return false }
        return tracks(for: clips[index])?.videoTrack != nil
    }

    /// 当前片段是否裁过（编辑页预览据此切换）
    var hasPreviewCrop: Bool {
        guard let index = cropTargetIndex else { return false }
        return clips[index].hasCrop
    }

    /// 时间轴里是否有任意一段裁过（导出 / 画布判断用）
    var hasAnyCrop: Bool { clips.contains { $0.hasCrop } }

    static let fullCropRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// 归一化裁剪框夹在 0…1 内，并至少保留 2% 画面，避免拖成一条线后导出失败。
    static func sanitizedCrop(_ rect: CGRect) -> CGRect {
        var r = rect.standardized.intersection(fullCropRect)
        if r.isNull || r.width < 0.02 || r.height < 0.02 { return fullCropRect }
        r.origin.x = min(max(0, r.origin.x), 1 - r.width)
        r.origin.y = min(max(0, r.origin.y), 1 - r.height)
        return r
    }

    static func isSameCrop(_ a: CGRect, _ b: CGRect) -> Bool {
        let eps: CGFloat = 0.0005
        return abs(a.minX - b.minX) < eps && abs(a.minY - b.minY) < eps
            && abs(a.width - b.width) < eps && abs(a.height - b.height) < eps
    }

    /// 应用裁剪框到当前片段；重建合成后播放区域和导出都只显示框内画面。
    func applyCrop(_ rect: CGRect) {
        guard let index = cropTargetIndex else { return }
        let clean = Self.sanitizedCrop(rect)
        guard !Self.isSameCrop(clean, clips[index].cropRect) else { return }
        pause()
        pushUndo()
        var clip = clips[index]
        clip.crop = Self.isSameCrop(clean, Self.fullCropRect) ? nil : MacCropData(rect: clean)
        clips[index] = clip
        rebuildComposition(preserveTime: currentTime)
        persist()
    }

    func resetCrop() { applyCrop(Self.fullCropRect) }

    /// 裁剪页用：取当前播放头那一帧，按源片方向 + 当前片段旋转摆正。
    func currentCropFrame(maxSize: CGFloat = 2400) async -> NSImage? {
        guard let index = cropTargetIndex else { return nil }
        let clip = clips[index]
        guard let tracks = tracks(for: clip), tracks.videoTrack != nil else { return nil }
        let url = tracks.asset.url
        let seconds = clipAt(currentTime)?.sourceTime ?? clip.start
        let turns = clip.rotation
        let cg = await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxSize, height: maxSize)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)
            let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            return try? generator.copyCGImage(at: time, actualTime: nil)
        }.value
        guard let cg else { return nil }
        return Self.rotatedImage(cg, quarterTurns: turns)
    }

    /// 顺时针旋转 CGImage（用户旋转档位）。返回的 NSImage 尺寸也跟着换过来。
    private static func rotatedImage(_ image: CGImage, quarterTurns: Int) -> NSImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        let source = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        guard turns != 0 else { return source }

        let swapped = turns % 2 == 1
        let targetW = swapped ? image.height : image.width
        let targetH = swapped ? image.width : image.height
        guard let ctx = CGContext(
            data: nil,
            width: targetW, height: targetH,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return source }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(targetW) / 2, y: CGFloat(targetH) / 2)
        // CGContext 是 y 向上的，顺时针旋转在它里面要取负角。
        ctx.rotate(by: -CGFloat(turns) * .pi / 2)
        ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2,
                                   y: -CGFloat(image.height) / 2,
                                   width: CGFloat(image.width),
                                   height: CGFloat(image.height)))
        guard let out = ctx.makeImage() else { return source }
        return NSImage(cgImage: out, size: NSSize(width: targetW, height: targetH))
    }
}
