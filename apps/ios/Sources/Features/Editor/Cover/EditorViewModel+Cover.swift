import AVFoundation
import UIKit
import LeogotoPlayCore

/// 封面（V6.14，对齐 Mac 端 V6.13）：默认取首帧，用户可挑任意一帧或导入本地图片。
///
/// 落盘走 `VideoCoverStore`：视频库条目按条目 id、临时视频按文件路径哈希，重进剪辑页还在。
extension EditorViewModel {
    /// 这条项目的封面 key。
    /// V6.15：优先用草稿里快照下来的 key —— 相册草稿从「最近编辑」恢复后 source.url 变成草稿副本，
    /// 再按路径哈希算会得到另一个 key，原先设好的封面就凭空丢了。
    var coverKey: String {
        if let id = source.draftID,
           let saved = EditorDraftStore.draft(forDraftID: id)?.coverKey,
           !saved.isEmpty { return saved }
        if let item = source.libraryItem { return VideoCoverKeys.library(item.id) }
        return VideoCoverKeys.temporary(source.url)
    }

    var hasCustomCover: Bool { VideoCoverStore.shared.record(for: coverKey) != nil }

    /// V6.15（对齐 Mac 端 `dropCoverIfSourceGone`）：项目已经没有可用源片时，自定义封面跟着清掉，
    /// 否则卡片和时间轴上的封面按钮还挂着一张对应不上的图。
    /// 「没有可用源片」= 源文件不在 / 时间轴上一段视频都没有 / 视频没有可播放的画面（时长≈0）。
    /// 载入中 clips 暂时为空是正常的，isLoading 期间一律跳过，避免误删刚设好的封面。
    func dropCoverIfSourceGone() {
        guard !isLoading, VideoCoverStore.shared.record(for: coverKey) != nil else { return }
        let sourceAlive = FileManager.default.fileExists(atPath: source.url.path)
        guard !sourceAlive || clips.isEmpty || duration <= 0.01 else { return }
        clearCover()
        if let id = source.draftID {
            EditorDraftStore.clearCovers(forDraftID: id)
        }
    }

    /// 时间轴封面按钮上的图（只有设过封面才有，没设过就是空封面位）
    func coverBadgeImage(maxSide: CGFloat = 360) -> UIImage? {
        guard let data = VideoCoverStore.shared.imageData(for: coverKey) else { return nil }
        return UIImage(data: data)?.downsampled(maxSide: maxSide)
    }

    /// 取「成片时间轴」某一秒的完整画面：先映射回源素材时间，再零容差解一帧
    func coverFrame(atOutputTime time: Double, maxSide: CGFloat = 1920) async -> UIImage? {
        guard !clips.isEmpty else { return nil }
        let out = min(max(time, 0), max(outputDuration - 0.001, 0))
        let sourceSeconds = sourceTime(forCompositionTime: out)
        let clamped = min(max(sourceSeconds, 0), max(duration - 0.01, 0))
        let url = source.url
        let image = await Task.detached(priority: .userInitiated) {
            Self.decodeFrame(at: url, seconds: clamped, maxSide: maxSide)
        }.value
        return image.map { UIImage(cgImage: $0) }
    }

    /// 帧条：一批成片时间点上的小图，边出边上屏（最多 4 路并发）
    func coverStripImages(
        times: [Double],
        maxSide: CGFloat = 200,
        onFrame: @escaping (Int, UIImage) -> Void
    ) async {
        guard !clips.isEmpty else { return }
        let jobs: [(index: Int, url: URL, seconds: Double)] = times.enumerated().map { index, time in
            let out = min(max(time, 0), max(outputDuration - 0.001, 0))
            let sourceSeconds = sourceTime(forCompositionTime: out)
            // 贴片尾的那几秒常解不出帧（播放器停在最后一帧），往里留一点余量
            return (index, source.url, min(max(sourceSeconds, 0), max(duration - 0.15, 0)))
        }
        guard !jobs.isEmpty else { return }

        let limit = 4
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            var next = 0
            func add(_ job: (index: Int, url: URL, seconds: Double)) {
                group.addTask {
                    let image = await Task.detached(priority: .utility) {
                        Self.decodeFrame(at: job.url, seconds: job.seconds, maxSide: maxSide, tolerance: 0.35)
                    }.value
                    return (job.index, image)
                }
            }
            while next < min(limit, jobs.count) {
                add(jobs[next])
                next += 1
            }
            var missing: [Int] = []
            while let (index, image) = await group.next() {
                if let image, times.indices.contains(index) {
                    onFrame(index, UIImage(cgImage: image))
                } else {
                    missing.append(index)
                }
                if next < jobs.count {
                    add(jobs[next])
                    next += 1
                }
            }
            // 个别时间点解不出来（末帧 / 关键帧间隔）就往前挪一点重试一次，别留黑格
            for index in missing where times.indices.contains(index) {
                guard let job = jobs.first(where: { $0.index == index }) else { continue }
                let retrySeconds = max(job.seconds - 0.3, 0)
                let retried = await Task.detached(priority: .utility) {
                    Self.decodeFrame(at: job.url, seconds: retrySeconds, maxSide: maxSide, tolerance: 0.35)
                }.value
                if let retried {
                    onFrame(index, UIImage(cgImage: retried))
                }
            }
        }
    }

    /// 存封面：`time == nil` 表示导入的本地图片（不记取帧时间）
    @discardableResult
    func saveCover(_ image: UIImage, at time: Double?) -> Bool {
        guard let data = image.jpegData(maxSide: 1920, quality: 0.85) else {
            errorMessage = L("封面保存失败，请再试一次")
            return false
        }
        guard VideoCoverStore.shared.save(jpegData: data, time: time, for: coverKey) else {
            errorMessage = L("封面保存失败，请再试一次")
            return false
        }
        return true
    }

    func clearCover() {
        VideoCoverStore.shared.remove(for: coverKey)
    }

    /// 导出用的封面（CGImage）：整张图写进成片开头，播放器 / 相册取首帧时就是它
    func coverCGImage() -> CGImage? {
        guard let data = VideoCoverStore.shared.imageData(for: coverKey) else { return nil }
        return UIImage(data: data)?.cgImage
    }

    // MARK: - 单帧解码

    nonisolated private static func decodeFrame(
        at url: URL,
        seconds: Double,
        maxSide: CGFloat,
        tolerance: Double = 0
    ) -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: max(0.02, tolerance), preferredTimescale: 600)
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        if let image = try? generator.copyCGImage(at: time, actualTime: nil) { return image }
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)
        return try? generator.copyCGImage(at: time, actualTime: nil)
    }
}

// MARK: - 图片工具

extension UIImage {
    /// 长边压到 maxSide 以内（大图先压一遍，省内存也省盘）
    func downsampled(maxSide: CGFloat) -> UIImage? {
        guard let cgImage else { return nil }
        let longest = CGFloat(max(cgImage.width, cgImage.height))
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(
            width: max(1, (CGFloat(cgImage.width) * scale).rounded()),
            height: max(1, (CGFloat(cgImage.height) * scale).rounded())
        )
        guard let context = CGContext(
            data: nil,
            width: Int(target.width),
            height: Int(target.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return self }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(origin: .zero, size: target))
        guard let scaled = context.makeImage() else { return self }
        return UIImage(cgImage: scaled)
    }

    /// 导出 / 落盘用：压到 maxSide 再转 JPEG
    func jpegData(maxSide: CGFloat, quality: CGFloat) -> Data? {
        (downsampled(maxSide: maxSide) ?? self).jpegData(compressionQuality: quality)
    }

    /// 按归一化矩形（原点左上）裁一刀
    func cropped(toNormalized rect: CGRect) -> UIImage? {
        guard let cgImage else { return nil }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let pixelRect = CGRect(
            x: (rect.minX * width).rounded(),
            y: (rect.minY * height).rounded(),
            width: (rect.width * width).rounded(),
            height: (rect.height * height).rounded()
        ).intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard pixelRect.width >= 2, pixelRect.height >= 2,
              let cropped = cgImage.cropping(to: pixelRect)
        else { return nil }
        return UIImage(cgImage: cropped, scale: scale, orientation: imageOrientation)
    }
}
