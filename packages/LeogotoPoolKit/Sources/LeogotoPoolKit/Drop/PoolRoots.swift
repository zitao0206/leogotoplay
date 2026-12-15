import Foundation

/// 池子两个根的语义。
///
/// - `share`：我放出去的东西，别人来取。
/// - `accept`：我从别人那儿拉回来的东西。
///
/// 两者必须是不同目录，且不能互为父子——否则"发出去"和"收回来"的语义会被混在一起。
public enum PoolRootKind: String, CaseIterable, Sendable, Codable {
    case share
    case accept

    public var folderName: String {
        switch self {
        case .share: return PoolRoots.shareFolderName
        case .accept: return PoolRoots.acceptFolderName
        }
    }

    public var title: String {
        switch self {
        case .share: return "发出去的"
        case .accept: return "收回来的"
        }
    }
}

public enum PoolRootsError: LocalizedError, Equatable {
    case sameDirectory
    case nested
    case cannotCreate(String)

    public var errorDescription: String? {
        switch self {
        case .sameDirectory:
            return "Share 和 Accept 不能指向同一个目录。"
        case .nested:
            return "Share 和 Accept 不能互相包含，必须是两个独立目录。"
        case .cannotCreate(let path):
            return "无法创建目录：\(path)"
        }
    }
}

/// 双根目录模型。
///
/// iOS 上是 `Documents/LeoPool/Share` 与 `Documents/LeoPool/Accept`；
/// 跨设备共用的是**带根前缀的相对路径**，例如 `Share/Images/IMG_4821.HEIC`，
/// 这样收到一条路径就知道它属于哪个方向。
public struct PoolRoots: Sendable {
    public static let rootFolderName = "LeoPool"
    public static let shareFolderName = "Share"
    public static let acceptFolderName = "Accept"
    public static let defaultSubdirectories = ["Images", "Medias", "Docs", "Others"]

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// iOS 默认位置：`Documents/LeoPool`。开了文件共享后，在「文件 → 我的 iPhone」里可见。
    public static func defaultRoot(fileManager: FileManager = .default) -> URL {
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            return documents.appendingPathComponent(rootFolderName, isDirectory: true)
        }
        #if os(macOS)
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(rootFolderName, isDirectory: true)
        #else
        return URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(rootFolderName, isDirectory: true)
        #endif
    }

    public static func makeDefault(fileManager: FileManager = .default) -> PoolRoots {
        PoolRoots(root: defaultRoot(fileManager: fileManager))
    }

    public var shareDirectory: URL { directory(for: .share) }
    public var acceptDirectory: URL { directory(for: .accept) }

    public func directory(for kind: PoolRootKind) -> URL {
        root.appendingPathComponent(kind.folderName, isDirectory: true)
    }

    // MARK: - 约束

    /// 校验两个根不是同一目录、也不互相包含。
    ///
    /// 先比路径（不要求目录已存在），目录存在时再比 inode——
    /// 这样软链到同一处也会被拦住。
    public func validate(fileManager: FileManager = .default) throws {
        let share = shareDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let accept = acceptDirectory.standardizedFileURL.resolvingSymlinksInPath().path

        if share == accept { throw PoolRootsError.sameDirectory }
        if share.hasPrefix(accept + "/") || accept.hasPrefix(share + "/") {
            throw PoolRootsError.nested
        }

        if let a = identity(of: share, fileManager: fileManager),
           let b = identity(of: accept, fileManager: fileManager),
           a == b {
            throw PoolRootsError.sameDirectory
        }
    }

    /// device + inode，用来识别"不同路径但其实是同一个目录"。
    private func identity(of path: String, fileManager: FileManager) -> String? {
        guard let attrs = try? fileManager.attributesOfItem(atPath: path) else { return nil }
        let device = (attrs[.systemNumber] as? NSNumber)?.stringValue ?? "-"
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.stringValue ?? "-"
        return device + ":" + inode
    }

    // MARK: - 建目录

    /// 建好根、两个方向目录和各自默认子目录。已存在的不动。
    @discardableResult
    public func prepare(
        subdirectories: [String] = PoolRoots.defaultSubdirectories,
        fileManager: FileManager = .default
    ) throws -> [String] {
        try validate(fileManager: fileManager)

        var created: [String] = []
        for base in [root, shareDirectory, acceptDirectory] {
            if !fileManager.fileExists(atPath: base.path) {
                do {
                    try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
                } catch {
                    throw PoolRootsError.cannotCreate(base.lastPathComponent)
                }
                created.append(base.lastPathComponent)
            }
        }

        for kind in PoolRootKind.allCases {
            for name in subdirectories {
                let url = directory(for: kind).appendingPathComponent(name, isDirectory: true)
                if !fileManager.fileExists(atPath: url.path) {
                    try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
                    created.append("\(kind.folderName)/\(name)")
                }
            }
        }
        return created
    }

    // MARK: - 路径换算

    /// `Share/Images/a.jpg` → 绝对路径。
    public func url(forRelativePath relativePath: String) -> URL {
        relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    /// 绝对路径 → `Share/Images/a.jpg`。不在池内的返回 nil。
    public func relativePath(for url: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        guard filePath.hasPrefix(rootPath) else { return nil }
        let trimmed = String(filePath.dropFirst(rootPath.count))
        let cleaned = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 从相对路径判断方向。
    public func kind(of relativePath: String) -> PoolRootKind? {
        let first = relativePath.split(separator: "/").first.map(String.init) ?? ""
        return PoolRootKind.allCases.first { $0.folderName == first }
    }

    /// 相对路径里的子目录名（`Images` / `Medias` / …），根下文件返回空串。
    public func subdirectory(of relativePath: String) -> String {
        let parts = relativePath.split(separator: "/").map(String.init)
        return parts.count >= 3 ? parts[1] : ""
    }

    /// 按扩展名建议落位，对应 iOS 上「丢进来自动归档」。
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
