import Foundation

/// 池子的路径约定。
///
/// 池子不是同步盘：每台设备各有一个真实目录，同步的只是**相对路径**。
/// Mac 上是 `~/LeoCool`，iOS 上是 App 沙盒里的 `/LeoCool`。
public struct PoolPaths: Sendable {
    /// 默认共享目录名。刻意沿用 LeoCool，和既有的 `~/LeoCool` 约定保持一致。
    public static let rootFolderName = "LeoCool"

    /// 默认结构。可增删，但相对路径跨设备共用。
    public static let defaultSubdirectories = ["Medias", "Images", "Docs", "Others"]

    /// 定时投递的密封期目录，放在池外，Finder 默认看不见。
    public static let timedFolderName = ".timed"

    public let root: URL

    public init(root: URL? = nil) {
        self.root = root ?? Self.defaultRoot
    }

    public static var defaultRoot: URL {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(rootFolderName, isDirectory: true)
        #else
        PoolRoots.defaultRoot().appendingPathComponent(rootFolderName, isDirectory: true)
        #endif
    }

    public var timedDirectory: URL {
        root.appendingPathComponent(Self.timedFolderName, isDirectory: true)
    }

    /// 建好根目录、默认子目录和密封目录。已存在的不动，缺的补建。
    @discardableResult
    public func prepare(
        subdirectories: [String] = PoolPaths.defaultSubdirectories,
        fileManager: FileManager = .default
    ) throws -> [String] {
        var created: [String] = []
        for directory in [root, timedDirectory] {
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                created.append(directory.lastPathComponent)
            }
        }
        for name in subdirectories {
            let url = root.appendingPathComponent(name, isDirectory: true)
            if !fileManager.fileExists(atPath: url.path) {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
                created.append(name)
            }
        }
        return created
    }

    /// 池内相对路径 → 本机绝对路径。
    public func url(forRelativePath relativePath: String) -> URL {
        relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    /// 本机绝对路径 → 池内相对路径。不在池内的返回 nil。
    public func relativePath(for url: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        guard filePath.hasPrefix(rootPath) else { return nil }
        let trimmed = String(filePath.dropFirst(rootPath.count))
        return trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
    }

    /// 相对路径的第一段，也就是它属于哪个子目录。根目录下的文件返回空串。
    public func subdirectory(of relativePath: String) -> String {
        String(relativePath.split(separator: "/", maxSplits: 1).first ?? "")
    }

    public func isTimedPath(_ relativePath: String) -> Bool {
        relativePath == Self.timedFolderName || relativePath.hasPrefix(Self.timedFolderName + "/")
    }

    /// 按后缀建议落位的目录，对应「按类型自动归位」。
    public static func suggestedSubdirectory(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "svg", "raw", "dng":
            return "Images"
        case "mp4", "mov", "m4v", "mkv", "avi", "mp3", "m4a", "wav", "aiff", "flac":
            return "Medias"
        case "pdf", "doc", "docx", "md", "txt", "rtf", "pages", "key", "numbers", "psd", "fig", "sketch":
            return "Docs"
        default:
            return "Others"
        }
    }
}
