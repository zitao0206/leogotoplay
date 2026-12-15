import CoreServices
import Foundation
import os

/// 监听池子根目录的真实文件变化。
///
/// 产品定义是「写时零动作」：用户在 Finder 里把文件拖进 `~/LeoCool`，
/// 界面必须立刻看到，而不是等下一次手动同步才发现。
/// 这里用 FSEvents 盯整棵子树，而不是 `DispatchSource`——后者只认单个 fd、
/// 不递归，文件被替换（写临时文件再 rename）后还会失效。
public final class PoolDirectoryWatcher: @unchecked Sendable {
    /// 状态文件由 App 自己写，写一次会触发一次事件；
    /// 不过滤就会变成「扫描 → 写状态 → 再扫描」的死循环。
    /// 原子写会先落 `.<名字>.sb-<uuid>` 之类的临时文件，所以按前缀判断。
    private static let ignoredNamePrefixes = [
        ".pool-state.json",
        ".messages.json",
    ]

    private static let log = Logger(subsystem: "com.leogotocool.leopool", category: "watch")

    private let root: URL
    private let onChange: @MainActor () -> Void
    private let queue = DispatchQueue(label: "com.leogotocool.leopool.fsevents", qos: .utility)
    private var stream: FSEventStreamRef?

    /// - Parameter onChange: 有真实变化、且已按 latency 合并后，在主线程回调。
    public init(root: URL, onChange: @escaping @MainActor () -> Void) {
        self.root = root
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    /// 开始监听。重复调用无副作用；根目录不存在时静默失败（建目录由 `PoolPaths.prepare` 负责）。
    public func start() {
        guard stream == nil else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<PoolDirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            guard watcher.shouldReact(to: paths) else { return }
            watcher.notify(paths: paths, count: count)
        }
        let flags = UInt32(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagUseCFTypes
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,
            flags
        ) else {
            Self.log.error("FSEventStreamCreate failed for \(self.root.path, privacy: .public)")
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            Self.log.error("FSEventStreamStart failed for \(self.root.path, privacy: .public)")
            return
        }
        self.stream = stream
        Self.log.notice("watching \(self.root.path, privacy: .public)")
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    // MARK: - 过滤

    private func shouldReact(to paths: [String]) -> Bool {
        guard !paths.isEmpty else { return true }
        return paths.contains { path in
            let name = (path as NSString).lastPathComponent
            if Self.ignoredNamePrefixes.contains(where: { name.hasPrefix($0) }) { return false }
            // 密封区不在池子里，到点 move 进池时才该触发。
            if path.contains("/\(PoolPaths.timedFolderName)/") { return false }
            return true
        }
    }

    private func notify(paths: [String], count: Int) {
        Self.log.debug("fsevent count=\(count) sample=\(paths.first ?? "-", privacy: .public)")
        let handler = onChange
        Task { @MainActor in handler() }
    }
}
