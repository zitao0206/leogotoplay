import AppKit
import Foundation
import LeogotoPoolKit

/// 共享目录的访问授权。
///
/// 非沙盒构建直接写 `~/LeoPool/Share`；沙盒构建下这个目录不在容器里，
/// 需要用户手动选一次，再用 security-scoped bookmark 跨启动记住。
/// 两种情况都可能出现，所以这里先试默认目录，失败再引导选择。
@MainActor
final class PoolFolderAccess: ObservableObject {
    @Published private(set) var rootURL: URL
    @Published private(set) var needsAuthorization = false
    @Published private(set) var lastError: String?

    private let bookmarkKey = "leopool.folder.bookmark"
    private let defaults: UserDefaults
    private var accessing: URL?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.rootURL = PoolFolderAccess.defaultRoot()
        if let restored = PoolFolderAccess.restoreBookmark(defaults: defaults),
           PoolFolderAccess.isAcceptable(restored) {
            rootURL = restored
        }
        probeUsability()
    }

    static func defaultRoot() -> URL {
        PoolPaths.defaultRoot
    }

    /// 旧版本把根放在 `~/LeoCool`，那个位置已经不用了，读到就退回默认。
    static func isAcceptable(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name != "LeoCool" && name != PoolPaths.rootFolderName
    }

    /// 能不能在这个目录里建东西。沙盒下会失败，这时要引导用户选。
    private func probeUsability() {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDirectory)
        if exists && isDirectory.boolValue {
            let probe = rootURL.appendingPathComponent(".pool-write-probe")
            do {
                try Data().write(to: probe)
                try FileManager.default.removeItem(at: probe)
                needsAuthorization = false
                lastError = nil
            } catch {
                needsAuthorization = true
                lastError = "当前构建没有权限写入 \(rootURL.path)，请手动指定共享目录。"
            }
            return
        }
        // 不存在就试着建一层，建不出来说明被沙盒挡住了。
        do {
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            needsAuthorization = false
            lastError = nil
        } catch {
            needsAuthorization = true
            lastError = "无法创建 \(rootURL.path)，请手动指定共享目录。"
        }
    }

    /// 让用户选一个目录（比如 `~/LeoPool/Share`），并记住授权。
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "使用这个目录"
        panel.message = "选一个作为池子根目录的文件夹。Mac 上通常是 ~/LeoPool/Share。"
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser

        guard panel.runModal() == .OK, let url = panel.url else { return }
        adopt(url: url)
    }

    func adopt(url: URL) {
        if let accessing {
            accessing.stopAccessingSecurityScopedResource()
        }
        _ = url.startAccessingSecurityScopedResource()
        accessing = url
        rootURL = url
        saveBookmark(url)
        probeUsability()
    }

    private func saveBookmark(_ url: URL) {
        do {
            let data = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            defaults.set(data, forKey: bookmarkKey)
        } catch {
            // 非沙盒环境下拿不到 security scope 标记是正常的，不挡流程。
            if let plain = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(plain, forKey: bookmarkKey)
            }
        }
    }

    private static func restoreBookmark(defaults: UserDefaults) -> URL? {
        guard let data = defaults.data(forKey: "leopool.folder.bookmark") else { return nil }
        var stale = false
        if let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            _ = url.startAccessingSecurityScopedResource()
            return url
        }
        if let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return url
        }
        return nil
    }
}
