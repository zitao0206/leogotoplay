import Foundation
import SwiftUI
import LeogotoPoolKit

// MARK: - 值类型

enum TransferState: Equatable, Hashable {
    case idle
    case sending(Double)
    case sent
    case failed(String)

    var isBusy: Bool {
        if case .sending = self { return true }
        return false
    }
}

struct PoolEntry: Identifiable, Hashable {
    let relativePath: String
    let name: String
    let subdirectory: String
    let kind: PoolRootKind
    let size: Int64
    let modified: Date
    var transfer: TransferState = .idle

    var id: String { relativePath }

    var isImage: Bool {
        ["jpg", "jpeg", "png", "heic", "gif", "webp"].contains(ext)
    }

    var ext: String { (name as NSString).pathExtension.lowercased() }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct PoolPeer: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var fingerprint: String
    var pairedAt: Date
    var isOnline: Bool
    var sharePath: String
}

struct PoolNote: Identifiable, Hashable {
    let id: String
    var body: String
    var isMine: Bool
    var at: Date
    var peerName: String
}

// MARK: - 模型

@MainActor
final class PoolAppModel: ObservableObject {
    @Published private(set) var entries: [PoolEntry] = []
    @Published private(set) var devices: [PoolPeer] = []
    @Published private(set) var nearbyCount: Int = 0
    @Published private(set) var messages: [PoolNote] = []

    @Published var rootsError: String?
    @Published var toast: String?

    @Published var allowDiscovery = true
    @Published var requirePairing = true
    @Published var openInFilesApp = true
    @Published var onlySameLAN = true

    let roots: PoolRoots
    private var watcher: PoolDirectoryWatcher?
    private var started = false

    init(roots: PoolRoots = .makeDefault()) {
        self.roots = roots
    }

    // MARK: 生命周期

    func start() {
        guard !started else { return }
        started = true
        bootstrap()
    }

    private func bootstrap() {
        do {
            try roots.prepare()
            rootsError = nil
        } catch {
            rootsError = error.localizedDescription
        }
        loadDevices()
        seedPreviewDataIfNeeded()
        reload()
        watchDirectories()
    }

    func reload() {
        var found: [PoolEntry] = []
        var discovered: [String] = []
        let fm = FileManager.default
        for kind in PoolRootKind.allCases {
            let base = roots.directory(for: kind)
            for sub in PoolRoots.defaultSubdirectories {
                let dir = base.appendingPathComponent(sub, isDirectory: true)
                let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
                for name in names where !name.hasPrefix(".") {
                    let url = dir.appendingPathComponent(name)
                    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]),
                          values.isDirectory != true,
                          let rel = roots.relativePath(for: url) else { continue }
                    let previous = entries.first { $0.relativePath == rel }?.transfer ?? .idle
                    if kind == .share, !entries.contains(where: { $0.relativePath == rel }) {
                        discovered.append(rel)
                    }
                    found.append(PoolEntry(
                        relativePath: rel,
                        name: name,
                        subdirectory: sub,
                        kind: kind,
                        size: Int64(values.fileSize ?? 0),
                        modified: values.contentModificationDate ?? .distantPast,
                        transfer: previous
                    ))
                }
            }
        }
        entries = found.sorted { $0.modified > $1.modified }

        // 「写时零动作」：文件出现在 Share 里就该走，不管是从 App 里放的
        // 还是别的 App 拷进来的。
        for rel in discovered {
            if let entry = entries.first(where: { $0.relativePath == rel }) {
                send(entry)
            }
        }
    }

    // MARK: 目录监听

    /// 复用 kit 里的监听器：macOS 走 FSEvents，iOS 走 vnode source，对外同一个 API。
    private func watchDirectories() {
        let watcher = PoolDirectoryWatcher(root: roots.root) { [weak self] in
            self?.reload()
        }
        watcher.start()
        self.watcher = watcher
    }

    // MARK: 分组

    func entries(for kind: PoolRootKind) -> [PoolEntry] {
        entries.filter { $0.kind == kind }
    }

    func grouped(_ kind: PoolRootKind) -> [(String, [PoolEntry])] {
        let all = entries(for: kind)
        return PoolRoots.defaultSubdirectories.compactMap { sub in
            let items = all.filter { $0.subdirectory == sub }
            return items.isEmpty ? nil : (sub, items)
        }
    }

    var shareCount: Int { entries.filter { $0.kind == .share }.count }
    var sentCount: Int { entries.filter { $0.kind == .share && $0.transfer == .sent }.count }
    var sendingCount: Int { entries.filter { $0.kind == .share && $0.transfer.isBusy }.count }

    var summaryText: String {
        let total = shareCount
        guard total > 0 else { return "池子是空的" }
        if sendingCount > 0 {
            return "\(total) 个文件 · \(sentCount) 个已发送 · 正在发送"
        }
        return "\(total) 个文件 · \(sentCount) 个已发送"
    }

    // MARK: 导入

    /// 相册取回的数据落到 Share/Images 或 Share/Medias。
    @discardableResult
    func importPhotoData(_ data: Data, preferredName: String, isVideo: Bool) -> PoolEntry? {
        let sub = isVideo ? "Medias" : "Images"
        let ext = isVideo ? "mov" : "jpg"
        let dir = roots.shareDirectory.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = uniqueURL(in: dir, name: preferredName, ext: ext)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            toast = "写入失败：\(error.localizedDescription)"
            return nil
        }
        reload()
        if let entry = entries.first(where: { $0.relativePath == roots.relativePath(for: url) }) {
            send(entry)
            return entry
        }
        return nil
    }

    /// 从「文件」选来的外部文件，拷进 Share。
    @discardableResult
    func importExternalFile(at source: URL) -> PoolEntry? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let ext = source.pathExtension
        let sub = PoolRoots.suggestedSubdirectory(forExtension: ext)
        let dir = roots.shareDirectory.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let name = source.deletingPathExtension().lastPathComponent
        let target = uniqueURL(in: dir, name: name, ext: ext)

        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            toast = "导入失败：\(error.localizedDescription)"
            return nil
        }

        reload()
        if let entry = entries.first(where: { $0.relativePath == roots.relativePath(for: target) }) {
            send(entry)
            return entry
        }
        return nil
    }

    /// 同名不覆盖，落成 `名字 (1).ext`。
    private func uniqueURL(in dir: URL, name: String, ext: String) -> URL {
        let fm = FileManager.default
        func build(_ suffix: String) -> URL {
            let filename = ext.isEmpty ? name + suffix : name + suffix + "." + ext
            return dir.appendingPathComponent(filename)
        }
        var candidate = build("")
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = build(" (\(index))")
            index += 1
        }
        return candidate
    }

    // MARK: 发送

    /// 放进池子即自动开始。
    ///
    /// 目前只有一台真机，跨设备链路尚未接通：这里跑的是状态机，
    /// 进度按文件大小估时推进。接入 Bonjour 传输后，把 `simulate` 换成
    /// 真实 `PoolSyncEngine` 的回调即可，视图层不用改。
    func send(_ entry: PoolEntry) {
        guard entry.kind == .share else { return }
        guard let peer = devices.first(where: { $0.isOnline }) else {
            update(entry.relativePath) { $0.transfer = .failed("没有在线设备") }
            return
        }
        guard !entry.transfer.isBusy else { return }

        update(entry.relativePath) { $0.transfer = .sending(0) }
        Task { [weak self] in
            await self?.simulateSend(relativePath: entry.relativePath, size: entry.size, peer: peer)
        }
    }

    private func simulateSend(relativePath: String, size: Int64, peer: PoolPeer) async {
        // 按体积给一个大致时长：小文件 1.2 秒起，大文件封顶 6 秒（仅用于演示节奏）。
        let megabytes = Double(size) / 1_048_576.0
        let duration = min(max(1.2 + megabytes * 0.35, 1.2), 6.0)
        let steps = 24
        for step in 1...steps {
            try? await Task.sleep(nanoseconds: UInt64(duration / Double(steps) * 1_000_000_000))
            if Task.isCancelled { return }
            let progress = Double(step) / Double(steps)
            update(relativePath) { $0.transfer = .sending(progress) }
        }
        update(relativePath) { $0.transfer = .sent }
        toast = "已发送到 \(shortName(peer.name))"
    }

    func retry(_ entry: PoolEntry) {
        send(entry)
    }

    func remove(_ entry: PoolEntry) {
        let url = roots.url(forRelativePath: entry.relativePath)
        try? FileManager.default.removeItem(at: url)
        reload()
        toast = "已移出池子"
    }

    func url(for entry: PoolEntry) -> URL {
        roots.url(forRelativePath: entry.relativePath)
    }

    private func isFailed(_ state: TransferState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    func shortName(_ name: String) -> String {
        name.replacingOccurrences(of: "lizitao 的 ", with: "")
    }

    private func update(_ relativePath: String, _ mutate: (inout PoolEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.relativePath == relativePath }) else { return }
        mutate(&entries[index])
    }

    // MARK: 设备与配对

    var onlinePeerCount: Int { devices.filter(\.isOnline).count }

    func unpair(_ peer: PoolPeer) {
        devices.removeAll { $0.id == peer.id }
        saveDevices()
        toast = "已解除与 \(shortName(peer.name)) 的配对"
    }

    /// 配对码校验。真机接入后由对端生成并核验，这里用演示码顶上。
    static let demoPIN = "482913"

    func completePairing(pin: String) -> Bool {
        guard pin == Self.demoPIN else { return false }
        let peer = PoolPeer(
            id: UUID().uuidString,
            name: "lizitao 的 MacBook Pro",
            fingerprint: "7F3A",
            pairedAt: Date(),
            isOnline: true,
            sharePath: "~/LeoPool"
        )
        if !devices.contains(where: { $0.fingerprint == peer.fingerprint }) {
            devices.append(peer)
            saveDevices()
        }
        nearbyCount = max(0, nearbyCount - 1)
        toast = "配对完成：\(shortName(peer.name))"

        // 之前因为没设备而失败的那些，现在有条件发了。
        for entry in entries.filter({ $0.kind == .share && isFailed($0.transfer) }) {
            send(entry)
        }
        return true
    }

    func sendMessage(_ body: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        messages.append(PoolNote(
            id: UUID().uuidString,
            body: trimmed,
            isMine: true,
            at: Date(),
            peerName: devices.first?.name ?? "未配对设备"
        ))
    }

    // MARK: 演示数据

    /// 首次启动放一条配对设备，让界面不是空的；用户解绑后不再回填。
    private func seedPreviewDataIfNeeded() {
        nearbyCount = allowDiscovery ? 1 : 0
        let key = "leopool.seeded.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard devices.isEmpty else { return }
        devices = [PoolPeer(
            id: "seed-mac",
            name: "lizitao 的 MacBook Pro",
            fingerprint: "7F3A",
            pairedAt: Calendar.current.date(byAdding: .day, value: -3, to: Date()) ?? Date(),
            isOnline: true,
            sharePath: "~/LeoPool"
        )]
        saveDevices()
    }

    // MARK: 设备持久化

    private static let devicesKey = "leopool.devices.v1"

    private func loadDevices() {
        guard let data = UserDefaults.standard.data(forKey: Self.devicesKey),
              let list = try? JSONDecoder().decode([PoolPeer].self, from: data) else { return }
        devices = list
    }

    private func saveDevices() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        UserDefaults.standard.set(data, forKey: Self.devicesKey)
    }
}
