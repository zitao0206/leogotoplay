import Foundation

/// 池子的路径约定。
///
/// 每台设备有一个**共享根**（对外的东西都放这儿）和一个**接收根**（别人送来的东西落这儿）：
///
/// - Mac：`~/LeoPool/Share` / `~/LeoPool/Accept`
/// - iOS：`Documents/LeoPool/Share` / `Documents/LeoPool/Accept`
///
/// **共享根里是平铺的文件**——自己放进去的东西不再分 Images/Medias/Docs/Others。
/// **接收根里按发送方分一层子目录**：`Accept/<设备名>/<文件>`。
/// 一是 Finder 里一眼能看出"这是谁给的"，二是不用另存一份映射表也能对上设备；
/// 共享根不跟着分，是因为发出去的文件是对所有人可见的，没有"收件人"这一层。
public struct PoolPaths: Sendable {
    public static let rootFolderName = "LeoPool"
    public static let shareFolderName = "Share"
    public static let acceptFolderName = "Accept"

    /// 老版本按类型分的四个目录。只用于升级时把里面的文件提上来。
    public static let legacySubdirectories = ["Images", "Medias", "Docs", "Others"]

    /// 定时投递的密封期目录，放在共享根里但被隐藏。
    public static let timedFolderName = ".timed"

    /// 老版本收下、没记发送方的文件，统一挪进接收根的这个目录。
    public static let unknownSenderFolderName = "来源不明"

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

    // MARK: - 接收根分区

    /// 设备显示名 → 接收根里的目录名。只做最小清洗：去掉路径分隔符和首尾空白。
    public static func deviceFolderName(from deviceName: String) -> String {
        let cleaned = deviceName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "未知设备" : cleaned
    }

    /// 某台设备发来的东西落在 `Accept/<设备名>/`。
    public func incomingDirectory(forDeviceName deviceName: String) -> URL {
        acceptRoot.appendingPathComponent(Self.deviceFolderName(from: deviceName), isDirectory: true)
    }

    /// 接收根相对路径里的第一层目录名，也就是发送方目录。
    public static func senderFolder(ofIncoming relativePath: String) -> String? {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count > 1 else { return nil }
        return String(parts[0])
    }

    /// 建好共享根、接收根和密封目录。已存在的不动。
    @discardableResult
    public func prepare(fileManager: FileManager = .default) throws -> [String] {
        var created: [String] = []
        for directory in [root, acceptRoot, timedDirectory] {
            // 被删掉、被换成文件或软链都算「用户改了目录」，这里无条件修回约定结构。
            if try PoolDirectoryGuard.ensure(directory, fileManager: fileManager) {
                created.append(directory.lastPathComponent)
            }
        }
        flattenLegacySubdirectories(fileManager: fileManager)
        return created
    }

    /// 升级清理：把共享根里老版本 Images/Medias/Docs/Others 的文件提到根上。
    ///
    /// Accept 可能是用户选的任意目录，不能因为里面恰好有 `Images` 之类的名字就去搬动
    /// 用户自己的内容；接收根这里只负责建目录，不整理其他目录。
    public func flattenLegacySubdirectories(fileManager: FileManager = .default) {
        for base in [root] {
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
                // 只剩空目录才删；里面还有子目录就留着，不替用户做决定。
                if let left = try? fileManager.contentsOfDirectory(atPath: legacy.path), left.isEmpty {
                    try? fileManager.removeItem(at: legacy)
                }
            }
        }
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

    public func isTimedPath(_ relativePath: String) -> Bool {
        relativePath == Self.timedFolderName || relativePath.hasPrefix(Self.timedFolderName + "/")
    }
}
