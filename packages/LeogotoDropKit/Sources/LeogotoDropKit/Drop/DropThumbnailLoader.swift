import AVFoundation
import ImageIO
import CoreGraphics
import Foundation
import QuickLookThumbnailing

/// 图片与视频的缩略图。
///
/// QuickLook 在两端都能用，而且视频会取首帧；同一个文件只生成一次，
/// 之后按「路径 + 修改时间 + 尺寸」命中缓存，列表滚动不会反复算。
@MainActor
public final class DropThumbnailLoader {
    public static let shared = DropThumbnailLoader()

    /// 内存里最多留这么多缩略图。超过就整表清掉，下次按需重算，
    /// 比让长列表把内存吃到被系统杀掉好。
    private static let maxCacheBytes = 64 << 20

    private var cache: [String: CGImage] = [:]
    private var cachedBytes = 0
    private var inflight: Set<String> = []
    /// 同一个文件可能同时出现在列表和详情里：后来者在这里排队，
    /// 等第一次生成结束后统一回调，不能直接丢掉（否则其中一处会永远空白）。
    private var waiting: [String: [@MainActor (CGImage?) -> Void]] = [:]
    private var misses: [String: Date] = [:]

    private init() {}

    /// 只有图片和视频值得画缩略图，其他类型直接返回 nil 让界面回退到图标。
    public nonisolated static func supports(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return Self.visualExtensions.contains(ext)
    }

    private nonisolated static let visualExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff", "tif",
        "mp4", "mov", "m4v", "mkv", "avi", "webm"
    ]

    /// 内存里缓存的缩略图大概占多少字节，设置页用来显示「本地缓存」。
    public var byteCount: Int {
        max(0, cachedBytes)
    }

    /// 清掉缩略图和「生成不出来」的记录，下次滚动按需重算。
    public func clear() {
        cache.removeAll()
        cachedBytes = 0
        misses.removeAll()
        inflight.removeAll()
        let pending = waiting
        waiting.removeAll()
        for callbacks in pending.values {
            for callback in callbacks { callback(nil) }
        }
    }

    public func cached(for url: URL, size: CGSize) -> CGImage? {
        cache[key(for: url, size: size)]
    }

    /// 短暂缓存失败，避免滚动时反复请求。
    public func knownMiss(for url: URL, size: CGSize) -> Bool {
        (misses[key(for: url, size: size)] ?? .distantPast) > Date()
    }

    public func load(
        for url: URL,
        size: CGSize,
        completion: @escaping @MainActor (CGImage?) -> Void
    ) {
        let cacheKey = key(for: url, size: size)
        if let image = cache[cacheKey] {
            completion(image)
            return
        }
        if let expiry = misses[cacheKey], expiry > Date() {
            completion(nil)
            return
        }
        if inflight.contains(cacheKey) {
            waiting[cacheKey, default: []].append(completion)
            return
        }
        inflight.insert(cacheKey)
        waiting[cacheKey] = [completion]

        Task {
            let image = await Self.generate(url, size: size)
            self.finish(cacheKey, image: image)
        }
    }

    nonisolated private static func generate(_ url: URL, size: CGSize) async -> CGImage? {
        let video = ["mp4", "mov", "m4v", "mkv", "avi", "webm"].contains(url.pathExtension.lowercased())
        if !video, let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(size.width, size.height) * 2),
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return image
            }
        }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        if let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            return result.cgImage
        }
        guard video else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size.width * 2, height: size.height * 2)
        return try? await generator.image(at: .zero).image
    }

    private func finish(_ cacheKey: String, image: CGImage?) {
        inflight.remove(cacheKey)
        if let image {
            store(image, for: cacheKey)
        } else {
            misses[cacheKey] = Date().addingTimeInterval(5)
        }
        let callbacks = waiting.removeValue(forKey: cacheKey) ?? []
        for callback in callbacks { callback(image) }
    }

    private func store(_ image: CGImage, for cacheKey: String) {
        if let old = cache[cacheKey] {
            cachedBytes -= old.bytesPerRow * old.height
        }
        cache[cacheKey] = image
        cachedBytes += image.bytesPerRow * image.height
        if cachedBytes > Self.maxCacheBytes {
            cache.removeAll()
            cachedBytes = 0
        }
    }

    private func key(for url: URL, size: CGSize) -> String {
        let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(Int(size.width))x\(Int(size.height))|\(stamp)"
    }

    /// 文件被删或换掉之后，缓存里的旧图要清掉。
    public func forget(_ url: URL) {
        let prefix = url.path + "|"
        let stale = cache.keys.filter { $0.hasPrefix(prefix) }
        for key in stale {
            if let image = cache.removeValue(forKey: key) {
                cachedBytes -= image.bytesPerRow * image.height
            }
        }
        misses = misses.filter { !$0.key.hasPrefix(prefix) }
        let dropped = waiting.filter { $0.key.hasPrefix(prefix) }
        for key in dropped.keys { waiting.removeValue(forKey: key) }
        for callbacks in dropped.values {
            for callback in callbacks { callback(nil) }
        }
    }
}
