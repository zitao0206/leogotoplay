import AVFoundation
import AppKit
import SwiftUI
import LeogotoCoolKit

extension Notification.Name {
    /// 封面换了：Cut 首页的「最近编辑」卡片跟着换图（编辑窗口还开着的时候也能立刻更新）
    static let macProjectCoverChanged = Notification.Name("leogotoplay.mac.projectCoverChanged")
}

/// 成片时间轴上的位置 → 哪条素材的第几秒
struct MacSourceHit {
    let materialID: UUID
    let url: URL
    let sourceTime: Double
}

extension MacEditorModel {
    // MARK: - 封面（V6.13）

    /// 自定义封面文件（每个项目一张，重设时覆盖）
    var coverURL: URL { MacProjectStore.coverURL(for: projectID) }

    /// 卡片式封面图：设过就用自定义封面；没设过取首条素材的第一帧（和以前一致）
    /// 时间轴封面按钮上显示的图：只有设过自定义封面才显示；
    /// 没设过 / 删掉了都是空的（不退回素材首帧，按钮就是个空封面位）
    var timelineCoverImage: NSImage? {
        guard coverFileName != nil else { return nil }
        return NSImage(contentsOf: coverURL)
    }

    var effectiveCoverImage: NSImage? {
        if let image = NSImage(contentsOf: coverURL) { return image }
        guard let id = materials.first?.id else { return nil }
        if let image = MacProjectStore.thumbnail(for: id) { return image }
        if let cgImage = materialThumbnails[id] {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return nil
    }

    /// 导出用的封面海报（JPEG 数据）：设过封面就用那张，没设过退回首条素材首帧，
    /// 和首页卡片、时间轴封面按钮上看到的是同一张图
    func coverArtworkData(maxSide: CGFloat = 1280) -> Data? {
        guard let image = effectiveCoverImage else { return nil }
        let scaled = image.resized(toMaxSide: maxSide)
        guard let cgImage = scaled.cgImageCopy() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    /// 导出用的封面首帧（CGImage）：整张图写进成片开头，播放器 / 相册 / 平台取第一帧时就是它
    func coverPosterCGImage() -> CGImage? {
        effectiveCoverImage?.cgImageCopy()
    }

    /// 成片时间轴上 time 秒对应的素材 / 源片时间
    func sourceHit(atTimeline time: Double) -> MacSourceHit? {
        guard !clips.isEmpty else { return nil }
        var accumulated = 0.0
        for (index, clip) in clips.enumerated() {
            let duration = clip.outputDuration
            let isLast = index == clips.count - 1
            if time < accumulated + duration || isLast {
                guard let sourceID = clip.sourceID,
                      let material = materials.first(where: { $0.id == sourceID })
                else { return nil }
                let local = min(max(0, time - accumulated), max(0, duration))
                return MacSourceHit(
                    materialID: sourceID,
                    url: materialTracks[material.id]?.asset.url ?? material.url,
                    sourceTime: clip.start + local * clip.rate
                )
            }
            accumulated += duration
        }
        return nil
    }

    /// 取成片时间轴某一时刻的完整画面（封面预览 / 缩略图条都用它）
    func coverFrame(atTimeline time: Double, maxSize: CGFloat, tolerance: Double = 0.02) async -> CGImage? {
        guard let hit = sourceHit(atTimeline: time) else { return nil }
        return await Self.frame(at: hit.url, seconds: hit.sourceTime, maxSize: maxSize, tolerance: tolerance)
    }

    /// 按成片时间批量取帧（缩略图条），最多 4 路并发，出图立刻回调，不等整条跑完
    func coverThumbs(
        atTimeline times: [Double],
        maxSize: CGFloat,
        onFrame: @escaping (Int, CGImage) -> Void
    ) async {
        let hits = times.map { sourceHit(atTimeline: $0) }
        let limit = 4
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            var next = 0
            while next < min(limit, times.count) {
                let index = next
                next += 1
                group.addTask {
                    guard let hit = hits[index] else { return (index, nil) }
                    let image = await Self.frame(at: hit.url, seconds: hit.sourceTime, maxSize: maxSize, tolerance: 0.35)
                    return (index, image)
                }
            }
            // 一个到货就补一个，窗口始终 4 个在跑
            while let (index, image) = await group.next() {
                if let image { onFrame(index, image) }
                if next < times.count {
                    let queued = next
                    next += 1
                    group.addTask {
                        guard let hit = hits[queued] else { return (queued, nil) }
                        let image = await Self.frame(at: hit.url, seconds: hit.sourceTime, maxSize: maxSize, tolerance: 0.35)
                        return (queued, image)
                    }
                }
            }
        }
    }

    /// 单帧解码（0 容差先试，极少数素材解不出来再放宽）
    static func frame(at url: URL, seconds: Double, maxSize: CGFloat, tolerance: Double) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxSize, height: maxSize)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(seconds: max(0.02, tolerance), preferredTimescale: 600)
            let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            if let image = try? generator.copyCGImage(at: time, actualTime: nil) { return image }
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)
            return try? generator.copyCGImage(at: time, actualTime: nil)
        }.value
    }

    /// 把选好的封面落盘 + 记进项目存档（卡片、下次打开封面页都用它）
    @discardableResult
    func saveCover(_ image: NSImage, at time: Double?) -> Bool {
        guard let data = Self.coverJPEGData(from: image) else { return false }
        do {
            try FileManager.default.createDirectory(at: MacProjectStore.thumbsRoot, withIntermediateDirectories: true)
            try data.write(to: coverURL)
        } catch {
            errorMessage = T("封面保存失败，请再试一次")
            return false
        }
        coverFileName = coverURL.lastPathComponent
        coverTime = time
        persist()
        NotificationCenter.default.post(name: .macProjectCoverChanged, object: nil, userInfo: ["id": projectID])
        return true
    }

    /// V6.16：项目里已经没有可对应的画面时把自定义封面清掉，否则卡片和封面按钮
    /// 还挂着一张对不上的图。三种情况都算「没有画面」：
    /// 时间轴被删空（clips 空）、素材被删光、原文件全部不在了。
    ///
    /// 这里只清状态 + 删文件，**不 persist、不发通知**：`persist()` 开头会调它，
    /// 而所有编辑操作（删片段 / 撤销 / 裁剪 / 删素材 / 缺源巡检）末尾都会 persist，
    /// 一处就能覆盖全部路径；`coverFileName` 是 @Published，改了按钮会自己重绘，
    /// 首页卡片则在编辑窗口关闭时 reloadProjects() 刷新。
    func dropCoverIfSourceGone() {
        // load() 期间 clips 还是空的（现场暂存在 pendingClips），此时判断会误删刚恢复的封面
        guard !isLoading else { return }
        let hasCoverFile = FileManager.default.fileExists(atPath: coverURL.path)
        guard coverFileName != nil || hasCoverFile else { return }
        let noFootage = materials.isEmpty
            || clips.isEmpty
            || materials.allSatisfy { missingMaterialIDs.contains($0.id) }
        guard noFootage else { return }
        try? FileManager.default.removeItem(at: coverURL)
        coverFileName = nil
        coverTime = nil
    }

    /// 恢复成「默认取首帧」：删掉自定义封面
    func clearCover() {
        try? FileManager.default.removeItem(at: coverURL)
        coverFileName = nil
        coverTime = nil
        persist()
        NotificationCenter.default.post(name: .macProjectCoverChanged, object: nil, userInfo: ["id": projectID])
    }

    static func coverJPEGData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }
}
