import Foundation

/// 一条视频的「自定义封面」记录：落盘一张 JPEG，外加取帧的时间点。
///
/// - `time == nil` 表示这张封面是用户导入的本地图片（不是视频里某一帧），重进封面页不用回退到画面。
/// - 没设过封面的视频没有记录，调用方自己退回「首帧」。
public struct VideoCoverRecord: Codable, Equatable {
    /// 封面文件名（相对 `VideoCoverStore.root`）
    public var fileName: String
    /// 取帧所在的时间点（成片时间轴，秒）；导入图片时为 nil
    public var time: Double?
    public var updatedAt: Date

    public init(fileName: String, time: Double?, updatedAt: Date = Date()) {
        self.fileName = fileName
        self.time = time
        self.updatedAt = updatedAt
    }
}

/// 封面在磁盘上的家：`<视频库根>/Covers/<key>.jpg` + 一份 `covers.json` 索引。
///
/// key 由 `VideoCoverKeys` 统一生成：视频库里的视频用条目 id，临时视频用文件路径的稳定哈希。
public struct VideoCoverStore {
    public static let shared = VideoCoverStore()

    public let root: URL
    private let indexURL: URL

    public init(root: URL? = nil) {
        let resolved = root ?? VideoFileStore.shared.root.appendingPathComponent("Covers", isDirectory: true)
        self.root = resolved
        indexURL = resolved.appendingPathComponent("covers.json")
        // 目录按需创建：没有任何自定义封面时不留空文件夹
    }

    // MARK: - 读

    public func record(for key: String) -> VideoCoverRecord? {
        index()[key]
    }

    public func fileURL(for key: String) -> URL? {
        guard let record = record(for: key) else { return nil }
        let url = root.appendingPathComponent(record.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    public func imageData(for key: String) -> Data? {
        guard let url = fileURL(for: key) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// 有封面文件就返回它的修改时间，UI 用它判断要不要重新读图
    public func updatedAt(for key: String) -> Date? {
        fileURL(for: key) == nil ? nil : record(for: key)?.updatedAt
    }

    // MARK: - 写

    @discardableResult
    public func save(jpegData: Data, time: Double?, for key: String) -> Bool {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fileName = "\(key).jpg"
        let url = root.appendingPathComponent(fileName)
        do {
            try jpegData.write(to: url, options: .atomic)
        } catch {
            return false
        }
        var map = index()
        map[key] = VideoCoverRecord(fileName: fileName, time: time, updatedAt: Date())
        writeIndex(map)
        return true
    }

    public func remove(for key: String) {
        if let record = record(for: key) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(record.fileName))
        }
        var map = index()
        map[key] = nil
        writeIndex(map)
    }

    // MARK: - 索引

    private func index() -> [String: VideoCoverRecord] {
        guard let data = try? Data(contentsOf: indexURL),
              let map = try? JSONDecoder().decode([String: VideoCoverRecord].self, from: data)
        else { return [:] }
        return map
    }

    private func writeIndex(_ map: [String: VideoCoverRecord]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: indexURL, options: .atomic)
    }

    /// 清掉视频库里已经不存在的视频留下的自定义封面（`item-<id>`）。
    /// 临时视频（`temp-<hash>`）不归这里管，草稿还可能在用。
    public func purgeLibraryCovers(keeping validIDs: Set<UUID>) {
        var map = index()
        var purged = false
        for (key, record) in map where key.hasPrefix("item-") {
            let id = UUID(uuidString: String(key.dropFirst("item-".count)))
            guard let id, !validIDs.contains(id) else { continue }
            try? FileManager.default.removeItem(at: root.appendingPathComponent(record.fileName))
            map[key] = nil
            purged = true
        }
        guard purged else { return }
        writeIndex(map)
        if ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).isEmpty {
            try? FileManager.default.removeItem(at: root)
        }
    }
}

/// 封面记录用的 key：同一个视频每次进来都要算出同一个值。
public enum VideoCoverKeys {
    public static func library(_ id: UUID) -> String { "item-\(id.uuidString)" }

    public static func temporary(_ url: URL) -> String {
        "temp-\(fnv1a(url.standardizedFileURL.path))"
    }

    /// FNV-1a 64：稳定（不像 `hashValue` 每次启动都变），够短，能直接当文件名
    private static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}
