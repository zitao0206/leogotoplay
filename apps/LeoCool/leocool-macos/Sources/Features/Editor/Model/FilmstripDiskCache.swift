import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// V2.11.2（P2.2）：缩略图磁盘缓存——内存素材帧缓存（MacEditorModel.sourceFrames）的落盘版。
///
/// 键与内存层同一把尺：素材 id + 1/60s 量化时间（tick），所以跨缩放档位天然复用，
/// 极限缩放（1/30s 档）和重开项目时不再全量重新解码。
///
/// 设计要点：
/// - 存放于 Caches 目录：可再生数据，系统磁盘紧张时可清理，语义正确；
/// - 目录名带「素材指纹」（文件大小 + 修改时间）：源文件被替换 / 重新导出后，
///   目录名自然不同 → 全部 miss，旧目录交给容量淘汰回收，无需元数据管理；
/// - 目录级 LRU：超过容量上限时按目录修改时间从旧到新删，不精确到单张文件；
/// - 全部 IO 在串行后台队列，主线程只做「排任务 / 等结果」。
@MainActor
final class FilmstripDiskCache {
    static let shared = FilmstripDiskCache()

    /// 容量上限 200MB（10 分钟素材全档位约 30MB，够装多个项目）
    nonisolated static let capacityLimit: UInt64 = 200 * 1024 * 1024
    /// 清理目标：删到 120MB 为止（留余量，避免贴着上限反复触发清理）
    nonisolated static let trimTarget: UInt64 = 120 * 1024 * 1024
    /// JPEG 压缩质量：200px 缩略图对伪影不敏感，0.75 单张约 10~20KB
    nonisolated static let jpegQuality: Double = 0.75

    let root: URL
    private let ioQueue = DispatchQueue(label: "leocool.filmstrip.diskcache", qos: .utility)
    /// 本会话已排过写盘的文件（避免同一帧反复写盘）
    private var scheduledWrites = Set<String>()
    /// 素材目录名备忘（含指纹），每个素材只 stat 一次源文件
    private var directoryNames: [UUID: String] = [:]
    private var bootstrapped = false

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        root = caches.appendingPathComponent("FilmstripCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: - 键（与 MacEditorModel.frameQuantum = 1/60s 完全一致）

    static func tick(_ seconds: Double) -> Int { Int((max(0, seconds) * 60).rounded()) }

    /// 素材缓存目录名：uuid-大小-修改时间。拿不到源文件信息时退回纯 uuid（不做指纹校验）。
    private func directoryName(sourceID: UUID, sourceURL: URL?) -> String {
        if let cached = directoryNames[sourceID] { return cached }
        let name: String
        if let sourceURL,
           let values = try? sourceURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
           let size = values.fileSize {
            let mtime = Int((values.contentModificationDate ?? Date()).timeIntervalSince1970)
            name = "\(sourceID.uuidString)-\(size)-\(mtime)"
        } else {
            name = sourceID.uuidString
        }
        directoryNames[sourceID] = name
        return name
    }

    private func fileURL(dir: String, tick: Int) -> URL {
        root.appendingPathComponent(dir, isDirectory: true)
            .appendingPathComponent("t\(tick).jpg")
    }

    private func directoryURL(dir: String) -> URL {
        root.appendingPathComponent(dir, isDirectory: true)
    }

    // MARK: - 写

    /// 解码出新帧后排一次后台写盘（同一路径本会话只写一次）。sourceURL 用于目录指纹。
    func scheduleStore(_ image: CGImage, sourceID: UUID, sourceURL: URL?, tick: Int) {
        bootstrapTrimIfNeeded()
        let url = fileURL(dir: directoryName(sourceID: sourceID, sourceURL: sourceURL), tick: tick)
        let signature = url.path
        guard !scheduledWrites.contains(signature) else { return }
        scheduledWrites.insert(signature)
        ioQueue.async { Self.writeJPEG(image, to: url) }
    }

    // MARK: - 读

    /// 批量读一个素材的若干 tick（后台读盘 + 并行解码），命中返回 [tick: 图]。
    func loadImages(sourceID: UUID, sourceURL: URL?, times: [Double]) async -> [Int: CGImage] {
        let ticks = Array(Set(times.map { Self.tick($0) }))
        guard !ticks.isEmpty else { return [:] }
        let directory = directoryURL(dir: directoryName(sourceID: sourceID, sourceURL: sourceURL))
        return await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: Self.readJPEGs(directory: directory, ticks: ticks))
            }
        }
    }

    // MARK: - 首次访问时触发容量清理（fire-and-forget）

    private func bootstrapTrimIfNeeded() {
        guard !bootstrapped else { return }
        bootstrapped = true
        let rootURL = root
        ioQueue.async { Self.trimCapacity(root: rootURL) }
    }

    // MARK: - 后台执行体（nonisolated 静态函数，不碰任何实例状态）

    private nonisolated static func writeJPEG(_ image: CGImage, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: jpegQuality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    private nonisolated static func readJPEGs(directory: URL, ticks: [Int]) -> [Int: CGImage] {
        var result: [Int: CGImage] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: ticks.count) { index in
            let tick = ticks[index]
            let url = directory.appendingPathComponent("t\(tick).jpg")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            lock.lock()
            result[tick] = image
            lock.unlock()
        }
        return result
    }

    private nonisolated static func trimCapacity(root: URL) {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles) else { return }
        var items: [(url: URL, size: UInt64, mtime: Date)] = []
        var total: UInt64 = 0
        for dir in dirs {
            guard let values = try? dir.resourceValues(
                forKeys: [.totalFileAllocatedSizeKey, .contentModificationDateKey]) else { continue }
            let size = UInt64(values.totalFileAllocatedSize ?? 0)
            total += size
            items.append((dir, size, values.contentModificationDate ?? .distantPast))
        }
        guard total > capacityLimit else { return }
        var remaining = total
        for item in items.sorted(by: { $0.mtime < $1.mtime }) {
            guard remaining > trimTarget else { break }
            try? fm.removeItem(at: item.url)
            remaining -= item.size
        }
    }
}
