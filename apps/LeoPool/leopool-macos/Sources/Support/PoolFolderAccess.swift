import AppKit
import Foundation
import LeogotoPoolKit

/// 接收目录的访问授权。
///
/// Share 已经收进 App 内部（Application Support），不再让用户选择或直接看到；
/// 这里只负责 `Accept` 这一侧。用户可以选一个目录作为接收根，默认 `~/LeoPool/Accept`。
@MainActor
final class PoolFolderAccess: ObservableObject {
    @Published private(set) var acceptURL: URL
    @Published private(set) var needsAuthorization = false
    @Published private(set) var lastError: String?

    private let bookmarkKey = "leopool.folder.bookmark"
    private let shareMigrationKey = "leopool.share.migrated.v1"
    private let defaults: UserDefaults
    private var accessing: URL?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let restored = PoolFolderAccess.restoreBookmark(defaults: defaults)
        let accept = restored.map(PoolFolderAccess.normalizedAcceptRoot)
            ?? PoolFolderAccess.defaultRoot()
        self.acceptURL = accept
        if let restored, accept != restored {
            saveBookmark(accept)
        }
        try? FileManager.default.createDirectory(at: Self.shareURL, withIntermediateDirectories: true)
        migrateLegacyShareIfNeeded(restoredRoot: restored)
        probeUsability()
    }

    /// 兼容旧调用：现在根目录就是接收目录。
    var rootURL: URL { acceptURL }

    /// Share 永远在 App 内部，用户不直接操作。
    var shareURL: URL { Self.shareURL }

    static var shareURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("LeoPool", isDirectory: true)
            .appendingPathComponent(PoolPaths.shareFolderName, isDirectory: true)
    }

    static func defaultRoot() -> URL {
        PoolRoots.defaultRoot()
            .appendingPathComponent(PoolPaths.acceptFolderName, isDirectory: true)
    }

    /// 旧版本记的是 `~/LeoPool` 或 `~/LeoPool/Share`，这里统一落到 `.../Accept`。
    static func normalizedAcceptRoot(for url: URL) -> URL {
        switch url.lastPathComponent {
        case PoolPaths.shareFolderName:
            return url.deletingLastPathComponent()
                .appendingPathComponent(PoolPaths.acceptFolderName, isDirectory: true)
        case PoolRoots.rootFolderName:
            return url.appendingPathComponent(PoolPaths.acceptFolderName, isDirectory: true)
        default:
            return url
        }
    }

    static func isAcceptable(_ url: URL) -> Bool {
        url.lastPathComponent != PoolPaths.shareFolderName
    }

    /// 能不能在这个目录里建东西。沙盒下会失败，这时要引导用户选。
    private func probeUsability() {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: acceptURL.path, isDirectory: &isDirectory)
        if exists && isDirectory.boolValue {
            let probe = acceptURL.appendingPathComponent(".pool-write-probe")
            do {
                try Data().write(to: probe)
                try FileManager.default.removeItem(at: probe)
                needsAuthorization = false
                lastError = nil
            } catch {
                needsAuthorization = true
                lastError = PoolL("当前构建没有权限写入 %@，请手动指定接收目录。", acceptURL.path)
            }
            return
        }
        do {
            try FileManager.default.createDirectory(at: acceptURL, withIntermediateDirectories: true)
            needsAuthorization = false
            lastError = nil
        } catch {
            needsAuthorization = true
            lastError = PoolL("无法创建 %@，请手动指定接收目录。", acceptURL.path)
        }
    }

    /// 只让用户选接收目录；Share 由 App 自己维护。
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = PoolL("使用这个目录")
        panel.message = PoolL("选一个接收目录（例如 ~/LeoPool/Accept）。Share 已收进 App 内部，不需要选择。")
        panel.directoryURL = acceptURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        adopt(url: url)
    }

    func adopt(url: URL) {
        let accept = Self.normalizedAcceptRoot(for: url)
        if let accessing {
            accessing.stopAccessingSecurityScopedResource()
        }
        _ = accept.startAccessingSecurityScopedResource()
        accessing = accept
        acceptURL = accept
        saveBookmark(accept)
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

    /// 老版本的 Share 在 `~/LeoPool/Share`。升级时把里面的东西复制进 App 内部，
    /// 旧目录原样留着，不做删除。
    private func migrateLegacyShareIfNeeded(restoredRoot: URL?) {
        // 只搬一次。用户随后删空内部 Share，也不能在下次启动时把旧文件又搬回来。
        guard !defaults.bool(forKey: shareMigrationKey) else { return }
        defaults.set(true, forKey: shareMigrationKey)

        let legacyShare: URL
        if let restoredRoot, PoolFolderAccess.isAcceptable(restoredRoot) {
            if restoredRoot.lastPathComponent == PoolPaths.shareFolderName {
                legacyShare = restoredRoot
            } else {
                let parent = restoredRoot.lastPathComponent == PoolPaths.acceptFolderName
                    ? restoredRoot.deletingLastPathComponent()
                    : restoredRoot
                legacyShare = parent.appendingPathComponent(PoolPaths.shareFolderName, isDirectory: true)
            }
        } else {
            legacyShare = PoolRoots.defaultRoot()
                .appendingPathComponent(PoolPaths.shareFolderName, isDirectory: true)
        }

        guard legacyShare.standardizedFileURL != Self.shareURL.standardizedFileURL,
              FileManager.default.fileExists(atPath: legacyShare.path) else { return }

        let existing = (try? FileManager.default.contentsOfDirectory(
            at: Self.shareURL,
            includingPropertiesForKeys: nil
        )) ?? []
        guard existing.isEmpty else { return }

        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: legacyShare, includingPropertiesForKeys: nil) else { return }
        for item in items {
            let destination = Self.shareURL.appendingPathComponent(item.lastPathComponent)
            guard !fm.fileExists(atPath: destination.path) else { continue }
            try? fm.copyItem(at: item, to: destination)
        }
    }
}
