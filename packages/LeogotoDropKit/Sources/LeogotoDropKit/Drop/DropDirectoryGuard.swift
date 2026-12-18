import Foundation

/// 目录自愈：池子的骨架目录只由 App 维护。
///
/// 用户可能在 Finder / 文件 App 里把 `Share`、`Accept` 或某台设备的收件目录删掉、
/// 改名、甚至换成指向别处的软链。池子不跟着这种改动走，下一次扫描一律按约定重建：
/// 挡路的普通文件或软链会被挪到同级的 `*.displaced-<时间>`，原件不删。
public enum DropDirectoryGuard {
    /// 确保 `url` 是一个真实目录。返回是否发生了重建。
    @discardableResult
    public static func ensure(_ url: URL, fileManager: FileManager = .default) throws -> Bool {
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
        var needsCreate = true

        if exists {
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            let isSymlink = values?.isSymbolicLink ?? false
            if isDirectory.boolValue, !isSymlink {
                needsCreate = false
            } else {
                // 普通文件、软链、或者坏掉的路径：挪开，别删用户的东西。
                let stamp = Int(Date().timeIntervalSince1970)
                let displaced = url
                    .deletingLastPathComponent()
                    .appendingPathComponent("\(url.lastPathComponent).displaced-\(stamp)")
                try? fileManager.moveItem(at: url, to: displaced)
            }
        }

        guard needsCreate else { return false }
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return true
    }
}
