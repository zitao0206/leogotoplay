import Foundation

/// 池子的路径约定。
///
/// 每台设备有一个**共享根**（对外的东西都放这儿）和一个**接收根**（别人送来的东西落这儿）：
///
/// - Mac：`~/LeoPool/Share` / `~/LeoPool/Accept`
/// - iOS：`Documents/LeoPool/Share` / `Documents/LeoPool/Accept`
///
/// 池子不是同步盘：跨设备传的只是**根内相对路径**（`Images/IMG_4821.HEIC`），
/// 方向不进路径——往谁那儿放，就落在谁那儿对应的根里。
public struct PoolPaths: Sendable {
    public static let rootFolderName = "LeoPool"
    public static let shareFolderName = "Share"
    public static let acceptFolderName = "Accept"

    /// 默认结构。可增删，但相对路径跨设备共用。
    public static let defaultSubdirectories = ["Images", "Medias", "Docs", "Others"]

    /// 定时投递的密封期目录，放在共享根里但被隐藏。
    public static let timedFolderName = ".timed"

    /// 共享根：本机放出去的内容。
    public let root: URL
    /// 接收根：从别的设备来的内容。
    public let acceptRoot: URL

    public init(shareRoot: URL? = nil, acceptRoot: URL? = nil) {
        let share = shareRoot ?? Self.defaultRoot
        self.root = share
        self.acceptRoot = acceptRoot
            ?? share
                .deletingLastPathComponent()
                .appendingPathComponent(Self.acceptFolderName, isDirectory: true)
    }

    /// 兼容旧调用：传进来的就是共享根。
    public init(root: URL? = nil) {
        self.init(shareRoot: root)
    }

    public static var defaultRoot: URL {
        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(rootFolderName, isDirectory: true)
            .appendingPathComponent(shareFolderName, isDirectory: true)
        #else
        return PoolRoots.defaultRoot()
            .appendingPathComponent(shareFolderName, isDirectory: true)
        #endif
    }

    public var timedDirectory: URL {
        root.appendingPathComponent(Self.timedFolderName, isDirectory: true)
    }

    /// 建好共享根、接收根、默认子目录和密封目录。已存在的不动。
    @discardableResult
    public func prepare(
        subdirectories: [String] = PoolPaths.defaultSubdirectories,
        fileManager: FileManager = .default
    ) throws -> [String] {
        var created: [String] = []
        for directory in [root, acceptRoot, timedDirectory] {
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                created.append(directory.lastPathComponent)
            }
        }
        for base in [root, acceptRoot] {
            for name in subdirectories {
                let url = base.appendingPathComponent(name, isDirectory: true)
                if !fileManager.fileExists(atPath: url.path) {
                    try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
                    created.append(name)
                }
            }
        }
        return created
    }

    /// 两个根不能是同一处，否则「发出去的」和「收回来的」会混在一起。
    public func validateRoots(fileManager: FileManager = .default) throws {
        let share = root.standardizedFileURL.resolvingSymlinksInPath().path
        let accept = acceptRoot.standardizedFileURL.resolvingSymlinksInPath().path
        if share == accept { throw PoolRootsError.sameDirectory }
        if share.hasPrefix(accept + "/") || accept.hasPrefix(share + "/") {
            throw PoolRootsError.nested
        }
    }

    // MARK: - 共享根

    /// 根内相对路径 → 共享根下的绝对路径。
    public func url(forRelativePath relativePath: String) -> URL {
        relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    /// 共享根下的绝对路径 → 根内相对路径。不在共享根内返回 nil。
    public func relativePath(for url: URL) -> String? {
        Self.relativePath(for: url, under: root)
    }

    // MARK: - 接收根

    /// 根内相对路径 → 接收根下的绝对路径。别人送来的东西落这里。
    public func acceptURL(forRelativePath relativePath: String) -> URL {
        relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .reduce(acceptRoot) { $0.appendingPathComponent(String($1)) }
    }

    /// 接收根下的绝对路径 → 根内相对路径。
    public func acceptRelativePath(for url: URL) -> String? {
        Self.relativePath(for: url, under: acceptRoot)
    }

    private static func relativePath(for url: URL, under base: URL) -> String? {
        let basePath = base.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        guard filePath.hasPrefix(basePath) else { return nil }
        let trimmed = String(filePath.dropFirst(basePath.count))
        let cleaned = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - 查询

    /// 相对路径的第一段，也就是它属于哪个子目录。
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
