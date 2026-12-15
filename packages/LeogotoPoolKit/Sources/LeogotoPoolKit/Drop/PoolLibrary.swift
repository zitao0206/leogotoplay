import Combine
import CryptoKit
import Foundation
import os

/// 池子的本机目录索引。
///
/// 只做三件事：扫描真实目录、把远端清单合进状态、执行本机文件动作。
/// 不做网络、不做消息——那是 `PoolSyncEngine` 和 `PoolMessageStore` 的事。
@MainActor
public final class PoolLibrary: ObservableObject {
    // MARK: - 对外状态

    @Published public private(set) var files: [PoolFile] = []
    @Published public private(set) var subdirectories: [String] = PoolPaths.defaultSubdirectories
    @Published public private(set) var lastScanAt: Date?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var isScanning = false

    /// 本机。Mac 通常是常驻节点。
    @Published public private(set) var localDevice: PoolDevice
    /// 局域网里见过的其他设备。
    @Published public private(set) var remoteDevices: [PoolDevice] = []

    /// 配对过的设备。发现是所有人都能看到的，配对才是许可：只有这里面的人能往本机推文件。
    @Published public private(set) var pairedDeviceIDs: Set<String> = []

    /// 接收根里的文件：从别的设备收进来的。
    @Published public private(set) var incoming: [PoolFile] = []

    /// 正在传输的相对路径 → 进度。
    @Published public private(set) var transferProgress: [String: Double] = [:]

    public let paths: PoolPaths
    public private(set) var state: PoolState

    private let fileManager: FileManager
    private let stateFile: URL
    /// 远端清单，key 是 deviceID。
    private var remoteManifests: [String: PoolManifest] = [:]
    private var watcher: PoolDirectoryWatcher?
    /// 收件根也要盯：对端把文件推进来之后，界面得自己亮起来。
    private var incomingWatcher: PoolDirectoryWatcher?
    private var pendingAutoScan: Task<Void, Never>?
    private static let log = Logger(subsystem: "com.leogotocool.leopool", category: "library")

    public init(paths: PoolPaths = PoolPaths(), fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
        self.stateFile = paths.root.appendingPathComponent(".pool-state.json")
        self.state = PoolState.makeFresh()
        self.localDevice = PoolDevice(
            id: state.deviceID,
            name: state.deviceName,
            kind: .mac,
            rootPath: "~/LeoPool",
            isLocal: true,
            isOnline: true
        )
        loadState()
        loadPairedDevices()
        localDevice = PoolDevice(
            id: state.deviceID,
            name: state.deviceName,
            kind: .mac,
            rootPath: "~/LeoPool",
            isLocal: true,
            isOnline: true
        )
    }

    // MARK: - 首次准备

    /// 建目录骨架、开始监听、做第一次扫描。首次启动时调用。
    public func start() async {
        do {
            let created = try paths.prepare(fileManager: fileManager)
            if !created.isEmpty {
                lastScanAt = nil
            }
        } catch {
            errorMessage = "无法创建共享目录：\(error.localizedDescription)"
        }
        startWatching()
        await scan()
    }

    /// 盯住真实目录：用户直接在 Finder 里往池子丢文件也要立刻反映出来。
    public func startWatching() {
        guard watcher == nil else { return }
        let watcher = PoolDirectoryWatcher(root: paths.root) { [weak self] in
            self?.scheduleAutoScan()
        }
        watcher.start()
        self.watcher = watcher

        let incomingWatcher = PoolDirectoryWatcher(root: paths.acceptRoot) { [weak self] in
            self?.scheduleAutoScan()
        }
        incomingWatcher.start()
        self.incomingWatcher = incomingWatcher
    }

    /// 合并短时间内的连续事件——拖进一个文件夹会连打几十次。
    public func scheduleAutoScan() {
        pendingAutoScan?.cancel()
        pendingAutoScan = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.scan()
        }
    }

    // MARK: - 扫描

    /// 重新扫描本机目录，并把结果合进状态。
    public func scan() async {
        isScanning = true
        defer { isScanning = false }
        Self.log.notice("scan start")

        let root = paths.root
        let includeHidden = PoolSettingsStore.shared.value.syncHiddenFiles
        let result = await Task.detached(priority: .utility) { () -> ScanResult in
            Self.readDirectory(root: root, includeHidden: includeHidden)
        }.value

        if let failure = result.errorMessage {
            errorMessage = failure
        } else {
            errorMessage = nil
        }

        subdirectories = result.subdirectories.isEmpty
            ? PoolPaths.defaultSubdirectories
            : result.subdirectories

        var rebuilt: [PoolFile] = []
        rebuilt.reserveCapacity(result.entries.count)

        for entry in result.entries {
            let holders = holderCount(for: entry.relativePath, localHasFile: true)
            let status = statusForLocalFile(relativePath: entry.relativePath, holders: holders)
            rebuilt.append(
                PoolFile(
                    relativePath: entry.relativePath,
                    name: entry.name,
                    byteCount: entry.byteCount,
                    modifiedAt: entry.modifiedAt,
                    originDeviceID: nil,
                    status: status
                )
            )
        }

        // 远端有、本机没有的，也要出现在列表里，否则用户永远不知道该去取什么。
        for (deviceID, manifest) in remoteManifests {
            let localPaths = Set(result.entries.map(\.relativePath))
            for entry in manifest.entries where !localPaths.contains(entry.relativePath) {
                let name = (entry.relativePath as NSString).lastPathComponent
                let status: PoolFileStatus = state.receipts.contains(entry.relativePath)
                    ? .localMissing(deviceID: deviceName(for: deviceID))
                    : .awaitingPickup(deviceCount: holderCount(for: entry.relativePath, localHasFile: false))
                rebuilt.append(
                    PoolFile(
                        relativePath: entry.relativePath,
                        name: name,
                        byteCount: entry.byteCount,
                        modifiedAt: entry.modifiedAt,
                        originDeviceID: deviceID,
                        status: status
                    )
                )
            }
        }

        files = rebuilt.sorted {
            if $0.subdirectory != $1.subdirectory { return $0.subdirectory < $1.subdirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        lastScanAt = Date()
        Self.log.notice("scan done files=\(self.files.count, privacy: .public)")

        // 持有状态：本机实际存在的都记一笔，方便删除后回传「我不再持有」。
        let presentPaths = Set(result.entries.map(\.relativePath))
        let merged = Set(state.receipts).union(presentPaths)
        if merged.count != state.receipts.count {
            state.receipts = Array(merged)
            saveState()
        }

        await scanIncoming()
    }

    /// 扫接收根。别人送来的东西落在这里，和「我放出去的」分开列。
    public func scanIncoming() async {
        let root = paths.acceptRoot
        let includeHidden = PoolSettingsStore.shared.value.syncHiddenFiles
        let result = await Task.detached(priority: .utility) { () -> ScanResult in
            Self.readDirectory(root: root, includeHidden: includeHidden)
        }.value

        incoming = result.entries.map { entry in
            PoolFile(
                relativePath: entry.relativePath,
                name: entry.name,
                byteCount: entry.byteCount,
                modifiedAt: entry.modifiedAt,
                status: .synced(deviceCount: 1)
            )
        }
    }

    // MARK: - 查询

    public func files(in subdirectory: String?) -> [PoolFile] {
        guard let subdirectory else { return files }
        return files.filter { $0.subdirectory == subdirectory }
    }

    /// 待取：要么在远端清单里、本机还没有。
    public var awaitingPickupFiles: [PoolFile] {
        files.filter {
            if case .awaitingPickup = $0.status { return true }
            return false
        }
    }

    /// 本机持有一份完整副本的相对路径。
    public var localPaths: Set<String> {
        Set(files.filter { $0.originDeviceID == nil }.map(\.relativePath))
    }

    public func holderCount(for relativePath: String, localHasFile: Bool) -> Int {
        var count = localHasFile ? 1 : 0
        for manifest in remoteManifests.values where manifest.entries.contains(where: { $0.relativePath == relativePath }) {
            count += 1
        }
        return count
    }

    public func deviceName(for deviceID: String) -> String {
        if deviceID == localDevice.id { return localDevice.name }
        return remoteDevices.first(where: { $0.id == deviceID })?.name ?? "另一台设备"
    }

    /// 哪几台设备持有这一份。删除前要据此判断「是不是还没人取走」。
    public func holders(of relativePath: String) -> [PoolDevice] {        var result: [PoolDevice] = []
        if localPaths.contains(relativePath) {
            result.append(localDevice)
        }
        for (deviceID, manifest) in remoteManifests
        where manifest.entries.contains(where: { $0.relativePath == relativePath }) {
            if let device = remoteDevices.first(where: { $0.id == deviceID }) {
                result.append(device)
            }
        }
        return result
    }

    // MARK: - 远端清单

    /// 合入一台设备的清单，重算状态。
    public func applyRemoteManifest(_ manifest: PoolManifest, from deviceID: String) {
        guard deviceID != localDevice.id else { return }
        remoteManifests[deviceID] = manifest
        Task { await scan() }
    }

    /// 那台设备的清单里出现过哪些子目录。用来算「目录一致数」。
    public func subdirectoryNames(on deviceID: String) -> Set<String> {
        guard let manifest = remoteManifests[deviceID] else { return [] }
        return Set(manifest.entries.compactMap { entry in
            let first = entry.relativePath.split(separator: "/", maxSplits: 1).first
            return first.map(String.init)
        })
    }

    /// 结构比对结果：一致几个、缺哪些。结构不一致不阻塞同步，缺的会自动补建。
    public func directoryConsistency(on deviceID: String) -> (matched: Int, missing: [String]) {
        let local = Set(subdirectories)
        let remote = subdirectoryNames(on: deviceID)
        let missing = local.subtracting(remote).sorted()
        return (local.count - missing.count, missing)
    }

    // MARK: - 配对

    public func isPaired(_ deviceID: String) -> Bool {
        pairedDeviceIDs.contains(deviceID)
    }

    /// 配对：记住这台设备，并把它放进设备列表。
    public func pair(_ device: PoolDevice) {
        pairedDeviceIDs.insert(device.id)
        var fresh = device
        fresh.isLocal = false
        updateRemoteDevice(fresh)
        persistPairedDevices()
    }

    public func unpair(id: String) {
        pairedDeviceIDs.remove(id)
        removeRemoteDevice(id: id)
        persistPairedDevices()
    }

    private static let pairedStorageKey = "leopool.paired.devices.v1"
    private static let pairedSnapshotKey = "leopool.paired.snapshots.v1"

    private func loadPairedDevices() {
        pairedDeviceIDs = Set(UserDefaults.standard.stringArray(forKey: Self.pairedStorageKey) ?? [])
        // 设备信息也要落地：只记 ID 的话，重启后列表是空的，配对过的东西看着像丢了。
        guard let data = UserDefaults.standard.data(forKey: Self.pairedSnapshotKey),
              let saved = try? JSONDecoder().decode([PoolDevice].self, from: data) else { return }
        for var device in saved {
            device.isOnline = false
            if !remoteDevices.contains(where: { $0.id == device.id }) {
                remoteDevices.append(device)
            }
        }
    }

    private func persistPairedDevices() {
        UserDefaults.standard.set(Array(pairedDeviceIDs), forKey: Self.pairedStorageKey)
        persistPairedSnapshot()
    }

    private func persistPairedSnapshot() {
        let paired = remoteDevices.filter { pairedDeviceIDs.contains($0.id) }
        guard let data = try? JSONEncoder().encode(paired) else { return }
        UserDefaults.standard.set(data, forKey: Self.pairedSnapshotKey)
    }

    public func updateRemoteDevice(_ device: PoolDevice) {
        if let index = remoteDevices.firstIndex(where: { $0.id == device.id }) {
            remoteDevices[index] = device
        } else {
            remoteDevices.append(device)
        }
        if pairedDeviceIDs.contains(device.id) {
            persistPairedSnapshot()
        }
    }

    public func removeRemoteDevice(id: String) {
        remoteDevices.removeAll { $0.id == id }
        remoteManifests[id] = nil
        Task { await scan() }
    }

    /// 对某台设备来说，那些相对路径是我有它没有的——用来组装推送清单。
    public func entriesMissing(on deviceID: String) -> [PoolManifest.Entry] {
        let remotePaths = Set((remoteManifests[deviceID]?.entries ?? []).map(\.relativePath))
        return files
            .filter { $0.originDeviceID == nil && !remotePaths.contains($0.relativePath) }
            .map {
                PoolManifest.Entry(
                    relativePath: $0.relativePath,
                    byteCount: $0.byteCount,
                    modifiedAt: $0.modifiedAt,
                    fingerprint: Self.quickFingerprint(byteCount: $0.byteCount, modifiedAt: $0.modifiedAt)
                )
            }
    }

    public func manifest() -> PoolManifest {
        state.manifestVersion += 1
        let entries = files
            .filter { $0.originDeviceID == nil }
            .map {
                PoolManifest.Entry(
                    relativePath: $0.relativePath,
                    byteCount: $0.byteCount,
                    modifiedAt: $0.modifiedAt,
                    fingerprint: Self.quickFingerprint(byteCount: $0.byteCount, modifiedAt: $0.modifiedAt)
                )
            }
        return PoolManifest(
            deviceID: localDevice.id,
            version: state.manifestVersion,
            entries: entries
        )
    }

    // MARK: - 文件动作

    /// 把文件放进池子。
    ///
    /// **必须是真拷贝**，不能用硬链接或书签：否则删池内的那份会连带丢掉池外的原文件。
    @discardableResult
    public func importFiles(_ urls: [URL], subdirectory: String?) async -> [String] {
        let settings = PoolSettingsStore.shared.value
        var imported: [String] = []
        var failures: [String] = []

        for source in urls {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                failures.append(source.lastPathComponent)
                continue
            }

            let targetDirectoryName = subdirectory
                ?? (settings.autoGroupByType
                    ? PoolPaths.suggestedSubdirectory(forExtension: source.pathExtension)
                    : PoolPaths.defaultSubdirectories.first ?? "Others")
            let targetDirectory = paths.root.appendingPathComponent(targetDirectoryName, isDirectory: true)

            do {
                try fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
                let destination = uniqueURL(
                    for: targetDirectory.appendingPathComponent(source.lastPathComponent),
                    remoteDeviceName: nil
                )
                try fileManager.copyItem(at: source, to: destination)
                if let relative = paths.relativePath(for: destination) {
                    imported.append(relative)
                    if !state.receipts.contains(relative) {
                        state.receipts.append(relative)
                    }
                }
            } catch {
                failures.append(source.lastPathComponent)
            }
        }

        if !failures.isEmpty {
            errorMessage = "有 \(failures.count) 个文件没能放进池子：\(failures.joined(separator: "、"))"
        }
        saveState()
        await scan()
        return imported
    }

    /// 收下对方传来的一份文件。
    ///
    /// 同名且大小一致视为同一份，直接跳过；同名但内容不同，**永不覆盖**，保留两份。
    @discardableResult
    public func acceptIncomingFile(
        _ data: Data,
        relativePath: String,
        byteCount: Int64,
        from deviceName: String = "另一台设备"
    ) throws -> String {
        let destination = paths.acceptURL(forRelativePath: relativePath)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        var target = destination
        if fileManager.fileExists(atPath: destination.path) {
            let existingSize = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
            if existingSize == byteCount {
                return relativePath
            }
            target = uniqueURL(for: destination, remoteDeviceName: deviceName)
            if let copyRelative = paths.acceptRelativePath(for: target) {
                registerConflict(
                    PoolConflict(
                        relativePath: relativePath,
                        copyRelativePath: copyRelative,
                        remoteDeviceID: deviceName
                    )
                )
            }
        }

        try data.write(to: target, options: .atomic)
        let landed = paths.acceptRelativePath(for: target) ?? relativePath
        if !state.receipts.contains(landed) {
            state.receipts.append(landed)
            saveState()
        }
        return landed
    }

    /// 整文件删除。这是池内文件唯一允许的破坏性动作——不能编辑，只能删。
    public func remove(_ file: PoolFile, fromIncoming: Bool = false) throws {
        let url = fromIncoming
            ? paths.acceptURL(forRelativePath: file.relativePath)
            : paths.url(forRelativePath: file.relativePath)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        state.receipts.removeAll { $0 == file.relativePath }
        state.archived.removeAll { $0 == file.relativePath }
        state.conflicts.removeAll { $0.relativePath == file.relativePath || $0.copyRelativePath == file.relativePath }
        saveState()
        Task { await scan() }
    }

    /// 移出池子：真的搬走，不是复制。
    public func moveOut(_ file: PoolFile, to directory: URL, fromIncoming: Bool = false) throws {
        let source = fromIncoming
            ? paths.acceptURL(forRelativePath: file.relativePath)
            : paths.url(forRelativePath: file.relativePath)
        guard fileManager.fileExists(atPath: source.path) else {
            throw PoolActionError.fileMissing(file.name)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = uniqueURL(
            for: directory.appendingPathComponent(file.name),
            remoteDeviceName: nil
        )
        try fileManager.moveItem(at: source, to: destination)
        state.receipts.removeAll { $0 == file.relativePath }
        saveState()
        Task { await scan() }
    }

    /// 冲突文件名。永远不会覆盖原文件。
    public func conflictCopyName(for name: String, deviceName: String) -> String {
        let url = URL(fileURLWithPath: name)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let suffix = "(\(deviceName) 冲突)"
        return ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
    }

    public func registerConflict(_ conflict: PoolConflict) {
        state.conflicts.append(conflict)
        saveState()
    }

    public func markArchived(_ relativePath: String) {
        if !state.archived.contains(relativePath) {
            state.archived.append(relativePath)
            saveState()
        }
    }

    public func setTransferProgress(_ progress: Double?, for relativePath: String) {
        if let progress {
            transferProgress[relativePath] = progress
        } else {
            transferProgress[relativePath] = nil
        }
        if let index = files.firstIndex(where: { $0.relativePath == relativePath }), let progress {
            let old = files[index]
            files[index] = PoolFile(
                relativePath: old.relativePath,
                name: old.name,
                byteCount: old.byteCount,
                modifiedAt: old.modifiedAt,
                fingerprint: old.fingerprint,
                originDeviceID: old.originDeviceID,
                status: .transferring(progress: progress)
            )
        }
    }

    // MARK: - 存储

    private func loadState() {
        guard let data = try? Data(contentsOf: stateFile),
              let decoded = try? JSONDecoder.pool.decode(PoolState.self, from: data) else {
            return
        }
        state = decoded
    }

    private func saveState() {
        do {
            let data = try JSONEncoder.pool.encode(state)
            try data.write(to: stateFile, options: .atomic)
        } catch {
            errorMessage = "状态没写成：\(error.localizedDescription)"
        }
    }

    // MARK: - 内部

    private func statusForLocalFile(relativePath: String, holders: Int) -> PoolFileStatus {
        if let conflict = state.conflicts.first(where: { $0.copyRelativePath == relativePath || $0.relativePath == relativePath }) {
            return .conflict(copyName: conflict.copyRelativePath)
        }
        if let progress = transferProgress[relativePath] {
            return .transferring(progress: progress)
        }
        if state.archived.contains(relativePath) {
            return .archived
        }
        return .synced(deviceCount: holders)
    }

    private func uniqueURL(for url: URL, remoteDeviceName: String?) -> URL {
        guard fileManager.fileExists(atPath: url.path) else { return url }
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var index = 2
        while true {
            let candidateName: String
            if let remoteDeviceName {
                let suffix = index == 2 ? "(\(remoteDeviceName) 冲突)" : "(\(remoteDeviceName) 冲突 \(index))"
                candidateName = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            } else {
                candidateName = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            }
            let candidate = directory.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    // MARK: - 静态

    struct ScanEntry: Sendable {
        var relativePath: String
        var name: String
        var byteCount: Int64
        var modifiedAt: Date
    }

    struct ScanResult: Sendable {
        var entries: [ScanEntry]
        var subdirectories: [String]
        var errorMessage: String?
    }

    nonisolated static func readDirectory(root: URL, includeHidden: Bool) -> ScanResult {
        let fileManager = FileManager.default
        var entries: [ScanEntry] = []
        var subdirectories: [String] = []

        guard fileManager.fileExists(atPath: root.path) else {
            return ScanResult(entries: [], subdirectories: [], errorMessage: "共享目录还不存在")
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return ScanResult(entries: [], subdirectories: [], errorMessage: "读不动这个目录")
        }

        let rootPath = root.standardizedFileURL.path

        for case let url as URL in enumerator {
            let name = url.lastPathComponent

            // 密封期目录不进池，Finder 也不该看见。
            if name == PoolPaths.timedFolderName {
                enumerator.skipDescendants()
                continue
            }
            if name == ".DS_Store" || name == ".pool-state.json" {
                enumerator.skipDescendants()
                continue
            }
            if name.hasPrefix(".") && !includeHidden {
                enumerator.skipDescendants()
                continue
            }

            let values = try? url.resourceValues(forKeys: Set(keys))
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }

            if isDirectory.boolValue {
                let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !relative.contains("/") {
                    subdirectories.append(relative)
                }
                continue
            }

            guard values?.isRegularFile == true else { continue }

            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !relative.isEmpty else { continue }

            entries.append(
                ScanEntry(
                    relativePath: relative,
                    name: name,
                    byteCount: Int64(values?.fileSize ?? 0),
                    modifiedAt: values?.contentModificationDate ?? Date.distantPast
                )
            )
        }

        subdirectories = Array(Set(subdirectories)).sorted()
        return ScanResult(entries: entries, subdirectories: subdirectories, errorMessage: nil)
    }

    nonisolated static func quickFingerprint(byteCount: Int64, modifiedAt: Date) -> String {
        "\(byteCount)-\(Int(modifiedAt.timeIntervalSince1970))"
    }

    /// 传输完成后的完整性校验。hash 对不上就不算送达。
    nonisolated static func digest(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public enum PoolActionError: LocalizedError {
    case fileMissing(String)
    case permissionDenied(String)
    case transferFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let name):
            return "“\(name)” 已经不在这个目录里了。"
        case .permissionDenied(let name):
            return "没有权限改动 “\(name)”。"
        case .transferFailed(let detail):
            return "传输没有完成：\(detail)"
        }
    }
}

extension JSONEncoder {
    static var pool: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var pool: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
