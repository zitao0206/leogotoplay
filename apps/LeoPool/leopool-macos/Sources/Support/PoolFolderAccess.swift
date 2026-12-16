import AppKit
import Foundation
import LeogotoPoolKit

/// 共享目录的访问授权。
///
/// 非沙盒构建直接写 `~/LeoPool`；沙盒构建下这个目录不在容器里，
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
        if let restored = PoolFolderAccess.restoreBookmark(defaults: defaults) {
            let root = PoolFolderAccess.normalizedRoot(for: restored)
            if PoolFolderAccess.isAcceptable(root) {
                rootURL = root
                // 旧版本可能把根记成了 .../Share 或 .../Accept，这里顺手迁回上一层。
                if root != restored { saveBookmark(root) }
            }
        }
        probeUsability()
    }

    static func defaultRoot() -> URL {
        PoolRoots.defaultRoot()
    }

    /// Share / Accept 都挂在根下，接口只暴露根。
    var shareURL: URL { rootURL.appendingPathComponent(PoolPaths.shareFolderName, isDirectory: true) }
    var acceptURL: URL { rootURL.appendingPathComponent(PoolPaths.acceptFolderName, isDirectory: true) }

    /// 根目录本身不能是 Share / Accept；这两个由 App 强制生成。
    static func isAcceptable(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name != "LeoCool" && !directionFolderNames.contains(name)
    }

    /// Share / Accept 不是根。用户若选到了它们，自动退回上一层。
    static func normalizedRoot(for url: URL) -> URL {
        directionFolderNames.contains(url.lastPathComponent)
            ? url.deletingLastPathComponent()
            : url
    }

    private static let directionFolderNames: Set<String> = [
        PoolPaths.shareFolderName,
        PoolPaths.acceptFolderName
    ]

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
                lastError = PoolL("当前构建没有权限写入 %@，请手动指定共享目录。", rootURL.path)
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
            lastError = PoolL("无法创建 %@，请手动指定共享目录。", rootURL.path)
        }
    }

    /// 只让用户选根目录（比如 `~/LeoPool`）；Share / Accept 由 App 在根下自动生成。
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = PoolL("使用这个目录")
        panel.message = PoolL("选一个作为池子根目录的文件夹（例如 ~/LeoPool）。Share 和 Accept 会自动建在它下面。")
        panel.directoryURL = rootURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        adopt(url: url)
    }

    func adopt(url: URL) {
        let root = Self.normalizedRoot(for: url)
        if let accessing {
            accessing.stopAccessingSecurityScopedResource()
        }
        _ = root.startAccessingSecurityScopedResource()
        accessing = root
        rootURL = root
        saveBookmark(root)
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
