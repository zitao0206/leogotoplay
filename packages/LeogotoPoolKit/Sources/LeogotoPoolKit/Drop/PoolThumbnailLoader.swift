import CoreGraphics
import Foundation
import QuickLookThumbnailing

/// 图片与视频的缩略图。
///
/// QuickLook 在两端都能用，而且视频会取首帧；同一个文件只生成一次，
/// 之后按「路径 + 修改时间 + 尺寸」命中缓存，列表滚动不会反复算。
@MainActor
public final class PoolThumbnailLoader {
    public static let shared = PoolThumbnailLoader()

    private var cache: [String: CGImage] = [:]
    private var inflight: Set<String> = []
    private var misses: Set<String> = []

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
        cache.values.reduce(0) { $0 + $1.bytesPerRow * $1.height }
    }

    /// 清掉缩略图和「生成不出来」的记录，下次滚动按需重算。
    public func clear() {
        cache.removeAll()
        misses.removeAll()
    }

    public func cached(for url: URL, size: CGSize) -> CGImage? {
        cache[key(for: url, size: size)]
    }

    /// 已确认生成不出来的文件不再重试，避免每次滚动又排一遍队。
    public func knownMiss(for url: URL, size: CGSize) -> Bool {
        misses.contains(key(for: url, size: size))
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
        if misses.contains(cacheKey) {
            completion(nil)
            return
        }
        guard !inflight.contains(cacheKey) else { return }
        inflight.insert(cacheKey)

        let scale = 2.0
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
            Task { @MainActor in
                guard let self else { return }
                self.inflight.remove(cacheKey)
                guard let image = representation?.cgImage else {
                    self.misses.insert(cacheKey)
                    completion(nil)
                    return
                }
                self.cache[cacheKey] = image
                completion(image)
            }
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
        cache = cache.filter { !$0.key.hasPrefix(prefix) }
        misses = misses.filter { !$0.hasPrefix(prefix) }
    }
}
