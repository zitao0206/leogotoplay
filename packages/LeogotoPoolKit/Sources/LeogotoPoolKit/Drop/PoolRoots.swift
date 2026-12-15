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
    /// 老版本按类型分的四个目录，只在升级时把文件提上来用一次。
    public static let legacySubdirectories = ["Images", "Medias", "Docs", "Others"]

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

    /// 建好根和两个方向目录。里面平铺，不再建 Images/Medias/Docs/Others。
    @discardableResult
    public func prepare(fileManager: FileManager = .default) throws -> [String] {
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

        flattenLegacy(fileManager: fileManager)
        return created
    }

    /// 把老版本四个分类目录里的文件提上来，空目录随后删掉。同名加序号，不覆盖。
    public func flattenLegacy(fileManager: FileManager = .default) {
        for kind in PoolRootKind.allCases {
            let base = directory(for: kind)
            for name in Self.legacySubdirectories {
                let legacy = base.appendingPathComponent(name, isDirectory: true)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: legacy.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                let children = (try? fileManager.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? []
                for child in children {
                    var childIsDirectory: ObjCBool = false
                    guard fileManager.fileExists(atPath: child.path, isDirectory: &childIsDirectory),
                          !childIsDirectory.boolValue else { continue }
                    var target = base.appendingPathComponent(child.lastPathComponent)
                    var index = 2
                    while fileManager.fileExists(atPath: target.path) {
                        let stem = child.deletingPathExtension().lastPathComponent
                        let ext = child.pathExtension
                        let candidate = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
                        target = base.appendingPathComponent(candidate)
                        index += 1
                    }
                    try? fileManager.moveItem(at: child, to: target)
                }
                if let left = try? fileManager.contentsOfDirectory(atPath: legacy.path), left.isEmpty {
                    try? fileManager.removeItem(at: legacy)
                }
            }
        }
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

}
