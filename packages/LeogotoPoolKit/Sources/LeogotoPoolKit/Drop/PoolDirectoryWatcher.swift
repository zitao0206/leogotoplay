#if os(macOS)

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

#else

import Foundation
import os

/// iOS 上的目录监听。
///
/// iOS 没有 FSEvents，`NSFilePresenter` 又要求文件在 iCloud/文档提供者的协调体系里，
/// 对 App 自己的沙盒目录反而更绕。这里用 vnode source：给池子的每个目录各开一个 fd，
/// 395ms 合并一次事件后回主线程——和 macOS 侧保持同一个对外 API。
public final class PoolDirectoryWatcher: @unchecked Sendable {
    private static let log = Logger(subsystem: "com.leogotocool.leopool", category: "watch")

    private let root: URL
    private let onChange: @MainActor () -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private let lock = NSLock()

    public init(root: URL, onChange: @escaping @MainActor () -> Void) {
        self.root = root
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        guard sources.isEmpty else { return }

        for directory in Self.directories(under: root) {
            let fd = open(directory.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend, .attrib],
                queue: DispatchQueue.global(qos: .utility)
            )
            source.setEventHandler { [weak self] in
                self?.scheduleNotify()
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        pending?.cancel()
        pending = nil
        sources.forEach { $0.cancel() }
        sources.removeAll()
    }

    private func scheduleNotify() {
        lock.lock()
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.onChange() }
        }
        pending = item
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private static func directories(under root: URL) -> [URL] {
        var result: [URL] = [root]
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return result }
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                result.append(url)
            }
        }
        return result
    }
}

#endif
