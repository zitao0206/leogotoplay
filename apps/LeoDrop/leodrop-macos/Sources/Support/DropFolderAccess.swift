import AppKit
import Foundation
import LeogotoDropKit

/// 接收目录的访问授权。
///
/// Share 已经收进 App 内部（Application Support），不再让用户选择或直接看到；
/// 这里只负责 `Accept` 这一侧。用户可以选一个目录作为接收根，默认 `~/Downloads/LeoDrop`。
@MainActor
final class DropFolderAccess: ObservableObject {
    @Published private(set) var acceptURL: URL
    @Published private(set) var needsAuthorization = false
    @Published private(set) var lastError: String?

    private let bookmarkKey = "leodrop.folder.bookmark"
    private let shareMigrationKey = "leodrop.share.migrated.v1"
    private let defaults: UserDefaults
    private var accessing: URL?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: bookmarkKey)
        var stale = false
        let restored = saved.flatMap {
            try? URL(resolvingBookmarkData: $0, options: [.withSecurityScope, .withoutUI],
                     relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        if let restored, restored.startAccessingSecurityScopedResource() {
            accessing = restored
        }
        let legacy = !defaults.bool(forKey: "leodrop.folder.exactRoot")
        acceptURL = restored.map { legacy ? Self.normalizedAcceptRoot(for: $0) : $0 }
            ?? Self.defaultRoot()
        if stale, let restored { try? saveBookmark(restored) }
        try? FileManager.default.createDirectory(at: Self.shareURL, withIntermediateDirectories: true)
        if legacy { migrateLegacyShareIfNeeded(restoredRoot: restored) }
        if saved != nil && restored == nil {
            needsAuthorization = true
            lastError = DropL("请选择原接收目录，或恢复默认位置。")
        } else {
            probeUsability()
        }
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
            .appendingPathComponent("LeoDrop", isDirectory: true)
            .appendingPathComponent(DropPaths.shareFolderName, isDirectory: true)
    }

    static func defaultRoot() -> URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(DropRoots.rootFolderName, isDirectory: true)
    }

    /// 旧版本记的是 `~/LeoDrop` 或 `~/LeoDrop/Share`，这里统一落到 `.../Accept`。
    static func normalizedAcceptRoot(for url: URL) -> URL {
        switch url.lastPathComponent {
        case DropPaths.shareFolderName:
            return url.deletingLastPathComponent()
                .appendingPathComponent(DropPaths.acceptFolderName, isDirectory: true)
        case DropRoots.rootFolderName:
            return url.appendingPathComponent(DropPaths.acceptFolderName, isDirectory: true)
        default:
            return url
        }
    }

    static func isAcceptable(_ url: URL) -> Bool {
        url.lastPathComponent != DropPaths.shareFolderName
    }

    private static func verifyWritable(_ url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        let probe = url.appendingPathComponent(".drop-write-probe-\(UUID().uuidString)")
        try Data().write(to: probe, options: .withoutOverwriting)
        try fm.removeItem(at: probe)
    }

    private func probeUsability() {
        do {
            try Self.verifyWritable(acceptURL)
        } catch {
            needsAuthorization = true
            lastError = DropL("当前构建没有权限写入 %@，请手动指定接收目录。", acceptURL.path)
        }
    }

    /// 只让用户选接收目录；Share 由 App 自己维护。
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = DropL("使用这个目录")
        panel.message = DropL("请选择接收目录。要继续使用旧文件，请选择原来的 Accept 文件夹。")
        panel.directoryURL = acceptURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        adopt(url: url)
    }

    func restoreDefault() {
        adopt(url: Self.defaultRoot())
    }

    func adopt(url: URL) {
        let useDefault = url.standardizedFileURL == Self.defaultRoot().standardizedFileURL
        let scoped = !useDefault && url.startAccessingSecurityScopedResource()
        do {
            try Self.verifyWritable(url)
            if useDefault {
                defaults.removeObject(forKey: bookmarkKey)
            } else {
                try saveBookmark(url)
            }
            defaults.set(true, forKey: "leodrop.folder.exactRoot")
        } catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            let alert = NSAlert(error: error)
            alert.runModal()
            return
        }
        accessing?.stopAccessingSecurityScopedResource()
        accessing = scoped ? url : nil
        lastError = nil
        needsAuthorization = false
        acceptURL = url
    }

    private func saveBookmark(_ url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope,
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: bookmarkKey)
    }

    /// 老版本的 Share 在 `~/LeoDrop/Share`。升级时把里面的东西复制进 App 内部，
    /// 旧目录原样留着，不做删除。
    private func migrateLegacyShareIfNeeded(restoredRoot: URL?) {
        // 只搬一次。用户随后删空内部 Share，也不能在下次启动时把旧文件又搬回来。
        guard !defaults.bool(forKey: shareMigrationKey) else { return }
        defaults.set(true, forKey: shareMigrationKey)

        let legacyShare: URL
        if let restoredRoot, DropFolderAccess.isAcceptable(restoredRoot) {
            if restoredRoot.lastPathComponent == DropPaths.shareFolderName {
                legacyShare = restoredRoot
            } else {
                let parent = restoredRoot.lastPathComponent == DropPaths.acceptFolderName
                    ? restoredRoot.deletingLastPathComponent()
                    : restoredRoot
                legacyShare = parent.appendingPathComponent(DropPaths.shareFolderName, isDirectory: true)
            }
        } else {
            legacyShare = DropRoots.defaultRoot()
                .appendingPathComponent(DropPaths.shareFolderName, isDirectory: true)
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
