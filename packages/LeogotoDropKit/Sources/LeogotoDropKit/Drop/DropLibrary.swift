import Combine
import CryptoKit
import Foundation
import os

/// 池子的本机目录索引。
///
/// 只做三件事：扫描真实目录、把远端清单合进状态、执行本机文件动作。
/// 不做网络、不做消息——那是 `DropSyncEngine` 和 `DropMessageStore` 的事。
@MainActor
public final class DropLibrary: ObservableObject {
    // MARK: - 对外状态

    @Published public private(set) var files: [DropFile] = []
    @Published public private(set) var lastScanAt: Date?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var isScanning = false

    /// 本机。Mac 通常是常驻节点。
    @Published public private(set) var localDevice: DropDevice
    /// 局域网里见过的其他设备。
    @Published public private(set) var remoteDevices: [DropDevice] = []

    /// 配对过的设备。发现是所有人都能看到的，配对才是许可：只有这里面的人能往本机推文件。
    @Published public private(set) var pairedDeviceIDs: Set<String> = []

    /// 接收根里的文件：从别的设备收进来的。
    @Published public private(set) var incoming: [DropFile] = []

    /// 正在传输的相对路径 → 进度。
    @Published public private(set) var transferProgress: [String: Double] = [:]

    @Published public private(set) var paths: DropPaths
    public private(set) var state: DropState

    private let fileManager: FileManager
    /// 状态文件放在 `Share` 外面的 `State` 目录，避免被当成普通文件同步出去。
    private var stateFile: URL { paths.stateFile }
    /// 远端清单，key 是 deviceID。
    private var remoteManifests: [String: DropManifest] = [:]
    private var watcher: DropDirectoryWatcher?
    /// 收件根也要盯：对端把文件推进来之后，界面得自己亮起来。
    private var incomingWatcher: DropDirectoryWatcher?
    private var pendingAutoScan: Task<Void, Never>?
    /// 每次 scan 领一个号；回来后号变了说明有更新的一轮在跑，别让旧结果覆盖新结果。
    private var scanGeneration: UInt64 = 0
    private static let log = Logger(subsystem: "com.leogotocool.leodrop", category: "library")

    public init(paths: DropPaths = DropPaths(), fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
        self.state = DropState.makeFresh()
        self.localDevice = DropDevice(
            id: state.deviceID,
            name: state.deviceName,
            kind: .mac,
            rootPath: Self.displayRootPath(paths.root),
            isLocal: true,
            isOnline: true
        )
        loadState()
        loadPairedDevices()
        dedupePairedIdentities()
        localDevice = DropDevice(
            id: state.deviceID,
            name: state.deviceName,
            kind: .mac,
            rootPath: Self.displayRootPath(paths.root),
            isLocal: true,
            isOnline: true
        )
    }

    // MARK: - 首次准备

    /// 给界面看的池子路径：主目录写成 `~`，别把 `/Users/xxx` 全吐出来。
    static func displayRootPath(_ url: URL) -> String {
        let home = NSHomeDirectory()
        let path = url.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    /// 建目录骨架、开始监听、做第一次扫描。首次启动时调用。
    public func start() async {
        do {
            let created = try paths.prepare(fileManager: fileManager)
            if !created.isEmpty {
                lastScanAt = nil
            }
        } catch {
            errorMessage = DropText("无法创建共享目录：%@", error.localizedDescription)
        }
        reconcileIncomingLayout(fileManager: fileManager)
        ensureIncomingFolders()
        startWatching()
        await scan()
    }

    /// 每台设备（含「来源不明」）在 Accept 下都有一个强制存在的目录。
    ///
    /// 用户在 Finder 里删了、换成文件都无所谓，下一次扫描或任何一次刷新都会补回来；
    /// 想改收件位置只能改根目录，不能自己重排这一层。
    @discardableResult
    public func ensureIncomingFolders(fileManager: FileManager = .default) -> Int {
        var repaired = 0
        let hidden = Set(state.hiddenIncomingFolders)
        let names = Set(
            remoteDevices
                .filter { !$0.isLocal && !hidden.contains($0.id) }
                .map { incomingFolderName(for: $0.id) }
        )
        .union([DropPaths.unknownSenderFolderName])
        for name in names {
            let url = paths.acceptRoot.appendingPathComponent(name, isDirectory: true)
            if (try? DropDirectoryGuard.ensure(url, fileManager: fileManager)) == true {
                repaired += 1
            }
        }
        return repaired
    }

    /// 盯住真实目录：用户直接在 Finder 里往池子丢文件也要立刻反映出来。
    public func startWatching() {
        guard watcher == nil else { return }
        let watcher = DropDirectoryWatcher(root: paths.root) { [weak self] in
            self?.scheduleAutoScan()
        }
        watcher.start()
        self.watcher = watcher

        restartIncomingWatcher()
    }

    /// 设置里换了接收目录后，不等重启：库里的 paths、Accept 监听和文件索引一起切过去。
    public func updateAcceptRoot(_ url: URL) async {
        incomingWatcher?.stop()
        incomingWatcher = nil
        paths = DropPaths(shareRoot: paths.root, acceptRoot: url)
        _ = try? paths.prepare(fileManager: fileManager)
        // 只建设备目录；不改、不搬、不删接受根里用户自己的其他目录。
        ensureIncomingFolders(fileManager: fileManager)
        restartIncomingWatcher()
        await scan()
    }

    private func restartIncomingWatcher() {
        incomingWatcher?.stop()
        let watcher = DropDirectoryWatcher(root: paths.acceptRoot) { [weak self] in
            self?.scheduleAutoScan()
        }
        watcher.start()
        incomingWatcher = watcher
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
        scanGeneration &+= 1
        let generation = scanGeneration
        // 外部删改目录后，任何一次刷新都先把骨架修回来。
        if (try? paths.prepare(fileManager: fileManager)) != nil {
            ensureIncomingFolders()
        }
        Self.log.notice("scan start")

        let root = paths.root
        let includeHidden = DropSettingsStore.shared.value.syncHiddenFiles
        let result = await Task.detached(priority: .utility) { () -> ScanResult in
            Self.readDirectory(root: root, includeHidden: includeHidden)
        }.value

        if let failure = result.errorMessage {
            errorMessage = failure
        } else {
            errorMessage = nil
        }

        var rebuilt: [DropFile] = []
        rebuilt.reserveCapacity(result.entries.count)

        // 先把远端清单和本地集合摊平成表，避免在每个文件上重新遍历一遍清单（O(n×m)）。
        let localPaths = Set(result.entries.map(\.relativePath))
        let receipts = Set(state.receipts)
        var holdersByPath: [String: Int] = [:]
        for manifest in remoteManifests.values {
            for entry in manifest.entries {
                holdersByPath[entry.relativePath, default: 0] += 1
            }
        }
        var pendingPaths: Set<String> = []
        for list in state.pendingTo.values { pendingPaths.formUnion(list) }

        for entry in result.entries {
            let holders = (holdersByPath[entry.relativePath] ?? 0) + 1
            let status = statusForLocalFile(relativePath: entry.relativePath, holders: holders)
            rebuilt.append(
                DropFile(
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
            for entry in manifest.entries where !localPaths.contains(entry.relativePath) {
                let name = (entry.relativePath as NSString).lastPathComponent
                let status: DropFileStatus = receipts.contains(entry.relativePath)
                    ? .localMissing(deviceID: deviceName(for: deviceID))
                    : .awaitingPickup(deviceCount: holdersByPath[entry.relativePath] ?? 0)
                rebuilt.append(
                    DropFile(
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

        // 记下第一次确认送达的时间，并按保留策略清理过期的 Share 文件。
        var stateChanged = false
        let now = Date()
        for file in rebuilt where file.originDeviceID == nil {
            guard case .synced(let count) = file.status, count > 1 else { continue }
            if state.sharedAt[file.relativePath] == nil {
                state.sharedAt[file.relativePath] = now
                stateChanged = true
            }
        }
        let policy = DropShareRetention.current
        var expired: [DropFile] = []
        for file in rebuilt where file.originDeviceID == nil {
            let url = paths.url(forRelativePath: file.relativePath)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            // 还有设备在等这份文件时不能删：离线设备会永远收不到。
            let stillPending = pendingPaths.contains(file.relativePath)
            if DropShareCleanup.shouldRemove(
                sentAt: state.sharedAt[file.relativePath],
                policy: policy,
                now: now,
                hasPendingDelivery: stillPending
            ) {
                try? fileManager.removeItem(at: url)
                state.sharedAt.removeValue(forKey: file.relativePath)
                state.receipts.removeAll { $0 == file.relativePath }
                forgetDelivered(file.relativePath)
                expired.append(file)
                stateChanged = true
            }
        }
        if !expired.isEmpty {
            let gone = Set(expired.map(\.relativePath))
            rebuilt.removeAll { gone.contains($0.relativePath) }
        }
        if stateChanged {
            saveState()
        }

        // 扫描期间目录可能又被改过；更晚的那一轮会给出更新的结果。
        guard generation == scanGeneration else { return }
        files = rebuilt.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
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
    private var incomingRevision: UInt64 = 0

    public func scanIncoming() async {
        incomingRevision &+= 1
        let revision = incomingRevision
        let root = paths.acceptRoot
        let includeHidden = DropSettingsStore.shared.value.syncHiddenFiles
        let result = await Task.detached(priority: .utility) { () -> ScanResult in
            Self.readDirectory(root: root, includeHidden: includeHidden)
        }.value

        // 扫描期间可能有新文件落盘，旧快照不能覆盖新收件。
        guard revision == incomingRevision, root == paths.acceptRoot else { return }
        let knownFolders = knownIncomingFolderNames
        incoming = result.entries.compactMap { entry in
            let parts = entry.relativePath.split(separator: "/", omittingEmptySubsequences: true)
            // 根下的散文件仍算「来源不明」；子目录只认每台设备的接收目录。
            if parts.count > 1, !knownFolders.contains(String(parts[0])) {
                return nil
            }
            return DropFile(
                relativePath: entry.relativePath,
                name: entry.name,
                byteCount: entry.byteCount,
                modifiedAt: entry.modifiedAt,
                originDeviceID: state.receivedFrom[entry.relativePath]
                    ?? deviceID(forSenderFolderOf: entry.relativePath),
                status: .synced(deviceCount: 1)
            )
        }
        Self.log.notice("incoming scan entries=\(result.entries.count, privacy: .public) unassigned=\(self.unassignedIncoming.count, privacy: .public)")
    }

    // MARK: - 查询

    /// 某台设备的收件目录名：`Accept/<设备名>/`。两台设备同名时后面补 4 位 ID，
    /// 否则两个手机的文件会混进同一个目录，"谁的"这件事就丢了。
    public func incomingFolderName(for deviceID: String) -> String {
        let base = DropPaths.deviceFolderName(from: deviceName(for: deviceID))
        let clash = remoteDevices.contains {
            !$0.isLocal && $0.id != deviceID && DropPaths.deviceFolderName(from: $0.name) == base
        }
        guard clash else { return base }
        return base + " " + String(deviceID.prefix(4)).uppercased()
    }

    /// 接收根第一层目录名 → 设备 ID。Finder 里手动挪进来的也算。
    private func deviceID(forIncomingFolder folder: String) -> String? {
        remoteDevices.first { !$0.isLocal && incomingFolderName(for: $0.id) == folder }?.id
    }

    private func deviceID(forSenderFolderOf relativePath: String) -> String? {
        guard let folder = DropPaths.senderFolder(ofIncoming: relativePath) else { return nil }
        return deviceID(forIncomingFolder: folder)
    }

    /// 对端报了自己的名字就跟着更新，别一直挂着配对那天的旧名。
    /// 对端来敲过门：记下它自报的监听端口和这条连接的来源地址，之后回推不用再靠 mDNS。
    public func noteContact(deviceID: String, host: String?, port: UInt16?) {
        guard let index = remoteDevices.firstIndex(where: { $0.id == deviceID }) else { return }
        let host = DropHostAddress.normalizedHost(host)
        var changed = !remoteDevices[index].isOnline
        if remoteDevices[index].lastKnownHost != host, let host {
            remoteDevices[index].lastKnownHost = host
            changed = true
        }
        if remoteDevices[index].lastKnownPort != port, let port {
            remoteDevices[index].lastKnownPort = port
            changed = true
        }
        remoteDevices[index].isOnline = true
        remoteDevices[index].lastSeenAt = Date()
        guard changed, pairedDeviceIDs.contains(deviceID) else { return }
        persistPairedSnapshot()
    }

    public func rememberName(_ name: String, for deviceID: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let index = remoteDevices.firstIndex(where: { $0.id == deviceID }),
              remoteDevices[index].name != cleaned else { return }
        remoteDevices[index].name = cleaned
        if pairedDeviceIDs.contains(deviceID) {
            persistPairedSnapshot()
        }
        // 名字就是收件目录名：改名后立刻把已收到的挪进新目录，别等下次启动。
        if reconcileIncomingLayout() > 0 {
            Task { await scan() }
        }
    }

    /// 改本机名字。局域网里对外报的就是它，Mac 上按它建 `Accept/<名字>/`。
    public func renameLocalDevice(_ name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 32, cleaned != localDevice.name else { return }
        localDevice.name = cleaned
        state.deviceName = cleaned
        saveState()
    }

    /// 接收根里允许被 Drop 识别的第一层目录：当前所有远端设备 + 「来源不明」。
    /// 其他目录（用户自己放的资料夹、旧备份等）不扫描、不整理、不删除。
    private var knownIncomingFolderNames: Set<String> {
        Set(remoteDevices.filter { !$0.isLocal }.map { incomingFolderName(for: $0.id) })
            .union([DropPaths.unknownSenderFolderName])
    }

    /// 把接收根整理成「一台设备一个目录」：`Accept/<设备名>/<文件>`。
    ///
    /// 处理三种历史遗留：平铺在接收根上的、按老结构落在「来源不明」里但其实记了发送方的、
    /// 目录名和当前设备名对不上的。整理完 `receivedFrom` 的键也统一成新相对路径。
    @discardableResult
    public func reconcileIncomingLayout(fileManager: FileManager = .default) -> Int {
        let base = paths.acceptRoot
        let knownFolders = knownIncomingFolderNames

        // 接收根只有两层：`Accept/<设备名>/<文件>`，手动递归比遍历器好推理。
        // 根下遇到不在已知设备清单里的目录就跳过，绝不搬动用户自己的目录。
        func regularFiles(in directory: URL, isRoot: Bool) -> [URL] {
            let children = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            var found: [URL] = []
            for child in children {
                let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDirectory {
                    if isRoot, !knownFolders.contains(child.lastPathComponent) {
                        continue
                    }
                    found.append(contentsOf: regularFiles(in: child, isRoot: false))
                } else {
                    found.append(child)
                }
            }
            return found
        }

        let files = regularFiles(in: base, isRoot: true)

        var moved = 0
        for url in files {
            guard let current = paths.acceptRelativePath(for: url) else { continue }
            let baseName = (current as NSString).lastPathComponent

            // 只认这条文件自己的完整相对路径。老版本曾用文件名兜底，
            // 结果两台设备各有一个 `photo.jpg` 时会把 B 的文件搬进 A 的目录。
            let senderID = state.receivedFrom[current]
                ?? deviceID(forSenderFolderOf: current)

            let folder: String
            if let senderID {
                folder = incomingFolderName(for: senderID)
            } else {
                folder = DropPaths.unknownSenderFolderName
            }

            let desired = folder + "/" + baseName
            guard desired != current else {
                if let senderID { state.receivedFrom[desired] = senderID }
                continue
            }

            let destination = paths.acceptURL(forRelativePath: desired)
            try? fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if fileManager.fileExists(atPath: destination.path) {
                // 同一台设备把同一份文件落在了新旧两个目录里：大小一致就当重复，留一份。
                let oldSize = (try? fileManager.attributesOfItem(atPath: url.path)[.size]) as? Int64
                let newSize = (try? fileManager.attributesOfItem(atPath: destination.path)[.size]) as? Int64
                if oldSize == newSize {
                    try? fileManager.removeItem(at: url)
                    state.receivedFrom.removeValue(forKey: current)
                    if let senderID { state.receivedFrom[desired] = senderID }
                    if state.receipts.contains(current) {
                        state.receipts.removeAll { $0 == current }
                        state.receipts.append(desired)
                    }
                }
                continue
            }
            guard (try? fileManager.moveItem(at: url, to: destination)) != nil else { continue }
            moved += 1

            state.receivedFrom.removeValue(forKey: current)
            if let senderID {
                state.receivedFrom[desired] = senderID
            }
            if state.receipts.contains(current) {
                state.receipts.removeAll { $0 == current }
                state.receipts.append(desired)
            }
        }

        // 清掉搬空的目录（接收根本身除外）。
        if let dirs = try? fileManager.contentsOfDirectory(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) {
            for dir in dirs {
                let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard isDir, knownFolders.contains(dir.lastPathComponent) else { continue }
                if let left = try? fileManager.contentsOfDirectory(atPath: dir.path), left.isEmpty {
                    try? fileManager.removeItem(at: dir)
                }
            }
        }

        // 老键（平铺时代的相对路径）已经没有对应文件了，留着只会越攒越乱。
        let existing = Set(regularFiles(in: base, isRoot: true).compactMap { paths.acceptRelativePath(for: $0) })
        let pruned = state.receivedFrom.filter { existing.contains($0.key) }
        if pruned.count != state.receivedFrom.count {
            state.receivedFrom = pruned
            saveState()
        }

        Self.log.notice("reconcile incoming moved=\(moved, privacy: .public)")
        if moved > 0 { saveState() }
        return moved
    }

    /// 某台设备送来的文件，按时间倒序。列表按设备分组用它。
    public func incomingFiles(from deviceID: String) -> [DropFile] {
        incoming
            .filter { $0.originDeviceID == deviceID }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// 来源不可考的老文件：升级之前收下的，没有发送方记录。
    public var unassignedIncoming: [DropFile] {
        incoming
            .filter { $0.originDeviceID == nil }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// 待取：要么在远端清单里、本机还没有。
    public var awaitingPickupFiles: [DropFile] {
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
        return remoteDevices.first(where: { $0.id == deviceID })?.displayName ?? "另一台设备"
    }

    /// 本机给一台设备起备注名，只影响这一端：列表、接收目录名都跟着换；
    /// 对端之后自报真名也不会把它盖掉。传空串等于清除备注，回到对端自报的名字。
    public static func alias(for id: String) -> String? {
        UserDefaults.standard.string(forKey: "leodrop.deviceAlias." + id)
    }

    public static func saveAlias(_ name: String?, for id: String) {
        UserDefaults.standard.set(name, forKey: "leodrop.deviceAlias." + id)
    }

    public func renameDevice(id deviceID: String, to name: String) {
        guard deviceID != localDevice.id,
              let index = remoteDevices.firstIndex(where: { $0.id == deviceID }) else { return }
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == remoteDevices[index].name {
            remoteDevices[index].localName = nil
        } else {
            guard cleaned.count <= 32 else { return }
            remoteDevices[index].localName = cleaned
        }
        Self.saveAlias(remoteDevices[index].localName, for: deviceID)
        if pairedDeviceIDs.contains(deviceID) {
            persistPairedSnapshot()
        }
        // 名字就是收件目录名：改完备注就地把已有文件挪过去。
        if reconcileIncomingLayout() > 0 {
            Task { await scan() }
        }
    }

    /// 哪几台设备持有这一份。删除前要据此判断「是不是还没人取走」。
    public func holders(of relativePath: String) -> [DropDevice] {        var result: [DropDevice] = []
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
    public func applyRemoteManifest(_ manifest: DropManifest, from deviceID: String) {
        guard deviceID != localDevice.id else { return }
        remoteManifests[deviceID] = manifest
        Task { await scan() }
    }

    // MARK: - 配对

    public func isPaired(_ deviceID: String) -> Bool {
        pairedDeviceIDs.contains(deviceID)
    }

    /// 配对：记住这台设备，并把它放进设备列表。
    public func pair(_ device: DropDevice) {
        // 对端重装 / 换了安装身份后会带着新的 deviceID 重新配对，
        // 本机旧的那条记录就成了一台「同名但永远离线」的幽灵设备。
        // 配对时先按「同名 + 同类型 + 地址对得上」把旧身份合并掉。
        let stale = staleIdentity(for: device)
        if let stale {
            forgetStaleIdentity(stale.id, replacingWith: device.id)
        }
        DropFileAccess.record(device.id, revoked: false)
        pairedDeviceIDs.insert(device.id)
        var fresh = device
        fresh.isLocal = false
        if fresh.pinnedAt == nil { fresh.pinnedAt = stale?.pinnedAt }
        fresh.localName = Self.alias(for: device.id) ?? device.localName
        restoreIncomingFolder(for: device.id)
        updateRemoteDevice(fresh)
        persistPairedDevices()
    }

    public func unpair(id: String) {
        if let alias = remoteDevices.first(where: { $0.id == id })?.localName {
            Self.saveAlias(alias, for: id)
        }
        if isPaired(id) { DropFileAccess.record(id, revoked: true) }
        pairedDeviceIDs.remove(id)
        removeRemoteDevice(id: id)
        persistPairedDevices()
    }

    /// 找到与新身份重复的旧记录：同名、同类型，且地址能对上（任一边没有地址时只按名字判断）。
    private func staleIdentity(for device: DropDevice) -> DropDevice? {
        guard !device.name.isEmpty, device.name != DropText("另一台设备") else { return nil }
        return remoteDevices.first { candidate in
            guard candidate.id != device.id, pairedDeviceIDs.contains(candidate.id) else { return false }
            guard candidate.name == device.name, candidate.kind == device.kind else { return false }
            guard let oldHost = candidate.lastKnownHost, let newHost = device.lastKnownHost else { return true }
            return oldHost == newHost
        }
    }

    /// 把旧身份从配对表里摘掉，但保留用户起的备注名、置顶和推进来的文件。
    private func forgetStaleIdentity(_ staleID: String, replacingWith newID: String) {
        if let alias = remoteDevices.first(where: { $0.id == staleID })?.localName {
            Self.saveAlias(alias, for: staleID)
            if Self.alias(for: newID) == nil { Self.saveAlias(alias, for: newID) }
        }
        // 置顶状态由调用方写进新记录（pair 会把 stale 的 pinnedAt 带过去）。
        DropFileAccess.record(staleID, revoked: true)
        pairedDeviceIDs.remove(staleID)
        remoteDevices.removeAll { $0.id == staleID }
        remoteManifests[staleID] = nil
        Self.log.notice("merged stale paired identity \(staleID, privacy: .public) into \(newID, privacy: .public)")
    }

    private static let pairedStorageKey = "leodrop.paired.devices.v1"
    private static let pairedSnapshotKey = "leodrop.paired.snapshots.v1"

    private func loadPairedDevices() {
        pairedDeviceIDs = Set(UserDefaults.standard.stringArray(forKey: Self.pairedStorageKey) ?? [])
        // 设备信息也要落地：只记 ID 的话，重启后列表是空的，配对过的东西看着像丢了。
        guard let data = UserDefaults.standard.data(forKey: Self.pairedSnapshotKey),
              let saved = try? JSONDecoder().decode([DropDevice].self, from: data) else { return }
        for var device in saved {
            device.isOnline = false
            if !remoteDevices.contains(where: { $0.id == device.id }) {
                remoteDevices.append(device)
            }
        }
    }

    /// 老版本留下的重复身份：同一台机器因为重装/换身份出现过两条配对记录。
    /// 启动时按「同名 + 同类型 + 地址对得上」合并，只留最近见过的一条。
    private func dedupePairedIdentities() {
        var seen: [String: DropDevice] = [:]
        var removed: [String] = []
        for device in remoteDevices where pairedDeviceIDs.contains(device.id) {
            guard !device.name.isEmpty, device.name != DropText("另一台设备") else { continue }
            let key = device.name + "|" + device.kind.rawValue
            guard let previous = seen[key] else {
                seen[key] = device
                continue
            }
            let hostConflict = previous.lastKnownHost != nil
                && device.lastKnownHost != nil
                && previous.lastKnownHost != device.lastKnownHost
            if hostConflict {
                // 地址对不上：两台不同的机器恰好同名，都保留。
                removed.append("")
                continue
            }
            let keepNewer = (device.lastSeenAt ?? .distantPast) >= (previous.lastSeenAt ?? .distantPast)
            let keep = keepNewer ? device : previous
            let drop = keepNewer ? previous : device
            seen[key] = keep
            removed.append(drop.id)
            if let alias = drop.localName, Self.alias(for: keep.id) == nil {
                Self.saveAlias(alias, for: keep.id)
            }
        }
        let dropped = removed.filter { !$0.isEmpty }
        guard !dropped.isEmpty else { return }
        for id in dropped {
            DropFileAccess.record(id, revoked: true)
            pairedDeviceIDs.remove(id)
            remoteDevices.removeAll { $0.id == id }
            remoteManifests[id] = nil
        }
        persistPairedDevices()
        Self.log.notice("deduped \(dropped.count, privacy: .public) duplicate paired identities")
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

    public func updateRemoteDevice(_ device: DropDevice) {
        if let index = remoteDevices.firstIndex(where: { $0.id == device.id }) {
            var merged = device
            merged.lastKnownHost = device.lastKnownHost ?? remoteDevices[index].lastKnownHost
            merged.lastKnownPort = device.lastKnownPort ?? remoteDevices[index].lastKnownPort
            // 发现/配对刷新的是对端自报的信息，本机起的备注名和置顶不能被冲掉。
            merged.localName = device.localName ?? remoteDevices[index].localName
            merged.pinnedAt = device.pinnedAt ?? remoteDevices[index].pinnedAt
            // mDNS 没带 TXT 时发现结果只能给「另一台设备」这类占位信息，
            // 不能拿它把配对时拿到的真名和真实类型盖掉。
            if device.name == "另一台设备", remoteDevices[index].name != "另一台设备" {
                // kind 不可变：直接以已知记录为底，只把这次新增的在线/地址信息贴上去。
                var kept = remoteDevices[index]
                kept.isOnline = device.isOnline
                kept.lastSeenAt = device.lastSeenAt
                kept.localName = merged.localName
                kept.pinnedAt = merged.pinnedAt
                if let host = device.lastKnownHost { kept.lastKnownHost = host }
                if let port = device.lastKnownPort { kept.lastKnownPort = port }
                if !device.rootPath.isEmpty { kept.rootPath = device.rootPath }
                if device.directorySummary != "—" { kept.directorySummary = device.directorySummary }
                remoteDevices[index] = kept
            } else {
                remoteDevices[index] = merged
            }
        } else {
            remoteDevices.append(device)
        }
        if pairedDeviceIDs.contains(device.id) {
            persistPairedSnapshot()
        }
    }

    /// 设备列表的展示顺序：在线的在前，其余按名字。
    ///
    /// 只影响展示，不改 `remoteDevices` 本体——同步逻辑按 ID 找设备，不能被顺序影响。
    public var prioritizedDevices: [DropDevice] {
        remoteDevices
            .filter { !$0.isLocal }
            .sorted { left, right in
                if left.isOnline != right.isOnline { return left.isOnline }
                return left.displayName.localizedStandardCompare(right.displayName) == .orderedAscending
            }
    }

    public func removeRemoteDevice(id: String) {
        state.pendingTo[id] = nil
        saveState()
        remoteDevices.removeAll { $0.id == id }
        remoteManifests[id] = nil
        Task { await scan() }
    }

    // MARK: - 按设备投递

    /// 当前设备视角下已经投递到这台设备的文件。
    /// 台账（重启后还在）和远端清单（刚同步到的）取并集，任一存在都算已投递。
    public func deliveredFiles(to deviceID: String) -> [DropFile] {
        let delivered = Set(state.deliveredTo[deviceID] ?? [])
            .union(remoteManifests[deviceID]?.entries.map(\.relativePath) ?? [])
        guard !delivered.isEmpty else { return [] }
        return files.filter {
            $0.originDeviceID == nil && delivered.contains($0.relativePath)
        }
    }

    public func isDelivered(_ relativePath: String, to deviceID: String) -> Bool {
        state.deliveredTo[deviceID]?.contains(relativePath) == true
            || remoteManifests[deviceID]?.entries.contains(where: { $0.relativePath == relativePath }) == true
    }

    /// 把文件加入某台设备的待投递队列。设备离线、App 重启都不会丢。
    public func enqueueDelivery(_ relativePaths: [String], to deviceID: String) {
        guard deviceID != localDevice.id, !relativePaths.isEmpty else { return }
        var queued = Set(state.pendingTo[deviceID] ?? [])
        queued.formUnion(relativePaths)
        state.pendingTo[deviceID] = queued.sorted()
        saveState()
    }

    /// 这台设备还没送达的文件。调用方应再过滤掉已投递或已不存在的路径。
    public func pendingDeliveries(to deviceID: String) -> [String] {
        state.pendingTo[deviceID] ?? []
    }

    /// 某台设备确认收到后记一笔。台账负责重启后的展示，远端清单负责状态列与立即删除。
    public func markDelivered(_ relativePath: String, to deviceID: String) {
        guard deviceID != localDevice.id else { return }
        var ledger = Set(state.deliveredTo[deviceID] ?? [])
        if ledger.insert(relativePath).inserted {
            state.deliveredTo[deviceID] = ledger.sorted()
        }
        if state.pendingTo[deviceID]?.contains(relativePath) == true {
            state.pendingTo[deviceID] = state.pendingTo[deviceID]?.filter { $0 != relativePath }
            if state.pendingTo[deviceID]?.isEmpty == true {
                state.pendingTo[deviceID] = nil
            }
        }

        var manifest = remoteManifests[deviceID]
            ?? DropManifest(deviceID: deviceID, version: 0, entries: [])
        if !manifest.entries.contains(where: { $0.relativePath == relativePath }),
           let file = files.first(where: { $0.relativePath == relativePath && $0.originDeviceID == nil }) {
            manifest.entries.append(
                DropManifest.Entry(
                    relativePath: relativePath,
                    byteCount: file.byteCount,
                    modifiedAt: file.modifiedAt,
                    fingerprint: file.fingerprint
                )
            )
            remoteManifests[deviceID] = manifest
        }
        saveState()
    }

    private func forgetDelivered(_ relativePath: String) {
        for (deviceID, paths) in state.deliveredTo where paths.contains(relativePath) {
            state.deliveredTo[deviceID] = paths.filter { $0 != relativePath }
        }
        for (deviceID, paths) in state.pendingTo where paths.contains(relativePath) {
            state.pendingTo[deviceID] = paths.filter { $0 != relativePath }
        }
    }

    /// 对某台设备来说，那些相对路径是我有它没有的——用来组装推送清单。
    public func entriesMissing(on deviceID: String) -> [DropManifest.Entry] {
        let remotePaths = Set((remoteManifests[deviceID]?.entries ?? []).map(\.relativePath))
        return files
            .filter { $0.originDeviceID == nil && !remotePaths.contains($0.relativePath) }
            .map {
                DropManifest.Entry(
                    relativePath: $0.relativePath,
                    byteCount: $0.byteCount,
                    modifiedAt: $0.modifiedAt,
                    fingerprint: Self.quickFingerprint(byteCount: $0.byteCount, modifiedAt: $0.modifiedAt)
                )
            }
    }

    public func manifest() -> DropManifest {
        state.manifestVersion += 1
        let entries = files
            .filter { $0.originDeviceID == nil }
            .map {
                DropManifest.Entry(
                    relativePath: $0.relativePath,
                    byteCount: $0.byteCount,
                    modifiedAt: $0.modifiedAt,
                    fingerprint: Self.quickFingerprint(byteCount: $0.byteCount, modifiedAt: $0.modifiedAt)
                )
            }
        return DropManifest(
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
    public func importFiles(_ urls: [URL]) async -> [String] {
        var imported: [String] = []
        var failures: [String] = []

        for source in urls {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                failures.append(source.lastPathComponent)
                continue
            }

            let targetDirectory = paths.root

            do {
                try fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
                let destination = uniqueURL(
                    for: targetDirectory.appendingPathComponent(source.lastPathComponent)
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
            errorMessage = DropText("有 %lld 个文件没能放进池子：%@", failures.count, failures.joined(separator: "、"))
        }
        saveState()
        await scan()
        return imported
    }

    /// 接收过程中的半成品位置。放在接收根下，move 到目标目录时是同卷操作。
    public func makeIncomingTempURL() throws -> URL {
        try fileManager.createDirectory(at: paths.acceptRoot, withIntermediateDirectories: true)
        return paths.acceptRoot.appendingPathComponent(".incoming-\(UUID().uuidString).part")
    }

    /// 收下对方传来的一份文件。
    ///
    /// 同名且大小一致视为同一份，直接跳过；同名但内容不同，**永不覆盖**，保留两份。
    @discardableResult
    public func acceptIncomingFile(
        _ data: Data,
        relativePath: String,
        byteCount: Int64,
        from deviceName: String = "另一台设备",
        senderID: String? = nil
    ) throws -> String {
        // 旧入口：数据已经在内存里，先落到临时文件，再走统一的落盘逻辑。
        let temp = try makeIncomingTempURL()
        defer { try? fileManager.removeItem(at: temp) }
        try data.write(to: temp, options: .atomic)
        return try acceptIncomingFile(
            at: temp,
            relativePath: relativePath,
            byteCount: byteCount,
            from: deviceName,
            senderID: senderID
        )
    }

    /// 收下一份已经流式写到临时文件的内容。
    ///
    /// 大文件不再整份读进内存：网络层边收边写 `.incoming-*.part`，这里只负责
    /// 校验路径、算冲突、move 到目标位置。
    @discardableResult
    public func acceptIncomingFile(
        at tempURL: URL,
        relativePath: String,
        byteCount: Int64,
        from deviceName: String = "另一台设备",
        senderID: String? = nil
    ) throws -> String {
        // 路径来自对端，`..` 会写到接收根外面，必须先拒绝。
        guard DropPaths.isSafeRelativePath(relativePath) else {
            throw DropActionError.transferFailed("对端传来的路径不合法")
        }
        // 收件按发送方分区：`Accept/<设备名>/<文件名>`；
        // 同名设备在这里会自动带上短 ID，不会共用一个目录。
        let folder = senderID.map { incomingFolderName(for: $0) }
            ?? DropPaths.deviceFolderName(from: deviceName)
        let nestedPath = folder + "/" + relativePath
        let destination = paths.acceptURL(forRelativePath: nestedPath)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        let actualSize = (try? fileManager.attributesOfItem(atPath: tempURL.path)[.size] as? Int64) ?? byteCount

        // 同名一律存成「名字（1）.扩展名」，不覆盖、也不静默丢掉重复的一份。
        var target = destination
        if fileManager.fileExists(atPath: destination.path) {
            let existingSize = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
            target = uniqueURL(for: destination)
            // 只有大小一致还不算重复：两张尺寸相同的照片就是不同内容。
            let sameContent = existingSize == actualSize
                && filesLookIdentical(tempURL, destination, size: actualSize)
            if !sameContent, let copyRelative = paths.acceptRelativePath(for: target) {
                registerConflict(
                    DropConflict(
                        relativePath: nestedPath,
                        copyRelativePath: copyRelative,
                        // 这个字段是设备 ID，不是名字；填名字会让冲突提示查不到设备。
                        remoteDeviceID: senderID ?? deviceName
                    )
                )
            }
        }

        try fileManager.moveItem(at: tempURL, to: target)
        let landed = paths.acceptRelativePath(for: target) ?? nestedPath
        if !state.receipts.contains(landed) {
            state.receipts.append(landed)
        }
        // 再记一份映射，老目录结构升级上来的也能对上设备。
        if let senderID {
            state.hiddenIncomingFolders.removeAll { $0 == senderID }
            state.receivedFrom[landed] = senderID
            // 不依赖 Finder 文件事件，在回复发送方前发布实际落盘的文件名。
            incomingRevision &+= 1
            let file = DropFile(relativePath: landed, name: target.lastPathComponent,
                                byteCount: actualSize, modifiedAt: Date(),
                                originDeviceID: senderID, status: .synced(deviceCount: 1))
            incoming = [file] + incoming.filter { $0.relativePath != landed }
            scheduleAutoScan()
        }
        saveState()
        return landed
    }

    /// 判断同名同大小的两份文件是不是真的同一份内容。
    ///
    /// 小文件整份比；大文件只比头尾各 64 KB，避免为了判重要把几个 G 读两遍。
    /// 头尾也一样就当成重复投递，不再弹冲突提示。
    private func filesLookIdentical(_ lhs: URL, _ rhs: URL, size: Int64) -> Bool {
        let sample = 64 * 1024
        if size <= Int64(sample * 2) {
            guard let a = try? Data(contentsOf: lhs),
                  let b = try? Data(contentsOf: rhs) else { return false }
            return a == b
        }
        guard let a = try? FileHandle(forReadingFrom: lhs),
              let b = try? FileHandle(forReadingFrom: rhs) else { return false }
        defer {
            try? a.close()
            try? b.close()
        }
        guard let headA = try? a.read(upToCount: sample),
              let headB = try? b.read(upToCount: sample),
              headA == headB else { return false }
        let offset = UInt64(max(0, size - Int64(sample)))
        try? a.seek(toOffset: offset)
        try? b.seek(toOffset: offset)
        guard let tailA = try? a.read(upToCount: sample),
              let tailB = try? b.read(upToCount: sample) else { return false }
        return tailA == tailB
    }

    /// 整文件删除。这是池内文件唯一允许的破坏性动作——不能编辑，只能删。
    public func remove(_ file: DropFile, fromIncoming: Bool = false) throws {
        let url = fromIncoming
            ? paths.acceptURL(forRelativePath: file.relativePath)
            : paths.url(forRelativePath: file.relativePath)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        // 设备目录是强制的，删空也不收；下一次扫描还会补回来。
        state.sharedAt.removeValue(forKey: file.relativePath)
        state.receipts.removeAll { $0 == file.relativePath }
        state.archived.removeAll { $0 == file.relativePath }
        state.conflicts.removeAll { $0.relativePath == file.relativePath || $0.copyRelativePath == file.relativePath }
        forgetDelivered(file.relativePath)
        saveState()
        Task { await scan() }
    }

    /// 移出池子：真的搬走，不是复制。
    public func moveOut(_ file: DropFile, to directory: URL, fromIncoming: Bool = false) throws {
        let source = fromIncoming
            ? paths.acceptURL(forRelativePath: file.relativePath)
            : paths.url(forRelativePath: file.relativePath)
        guard fileManager.fileExists(atPath: source.path) else {
            throw DropActionError.fileMissing(file.name)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = uniqueURL(
            for: directory.appendingPathComponent(file.name)
        )
        try fileManager.moveItem(at: source, to: destination)
        state.sharedAt.removeValue(forKey: file.relativePath)
        state.receipts.removeAll { $0 == file.relativePath }
        forgetDelivered(file.relativePath)
        saveState()
        Task { await scan() }
    }

    /// 某台设备的接收目录是否被用户从列表里移除。
    public func isIncomingFolderHidden(_ deviceID: String) -> Bool {
        state.hiddenIncomingFolders.contains(deviceID)
    }

    public var visibleTransferDevices: [DropDevice] {
        prioritizedDevices.filter { !isIncomingFolderHidden($0.id) }
    }

    public func restoreIncomingFolder(for deviceID: String) {
        guard isIncomingFolderHidden(deviceID) else { return }
        objectWillChange.send()
        state.hiddenIncomingFolders.removeAll { $0 == deviceID }
        saveState()
    }

    /// 处理某台设备的接收目录。
    ///
    /// - `deleteFiles == true`：删除目录和里面的文件，并从列表移除；
    /// - `deleteFiles == false`：只从列表移除，目录和文件原样保留。
    ///
    /// 两种情况都会保留设备记录和配对关系；对方再次发来文件时会自动解除隐藏。
    public func removeIncomingFolder(for deviceID: String, deleteFiles: Bool) throws {
        let folderName = incomingFolderName(for: deviceID)
        let url = paths.acceptRoot.appendingPathComponent(folderName, isDirectory: true)
        if deleteFiles {
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
            let prefix = folderName + "/"
            state.receipts.removeAll { $0.hasPrefix(prefix) }
            state.receivedFrom = state.receivedFrom.filter { key, value in
                value != deviceID && !key.hasPrefix(prefix)
            }
        }
        if !state.hiddenIncomingFolders.contains(deviceID) {
            objectWillChange.send()
            state.hiddenIncomingFolders.append(deviceID)
        }
        saveState()
        Task { await scanIncoming() }
    }

    /// 发送方目录空了就删掉；接收根本身永远留着。
    private func pruneEmptySenderFolder(containing url: URL, fileManager: FileManager = .default) {
        let folder = url.deletingLastPathComponent()
        let acceptPath = paths.acceptRoot.standardizedFileURL.path
        guard folder.standardizedFileURL.path != acceptPath else { return }
        guard let left = try? fileManager.contentsOfDirectory(atPath: folder.path), left.isEmpty else { return }
        try? fileManager.removeItem(at: folder)
    }

    /// 冲突文件名。永远不会覆盖原文件。
    public func conflictCopyName(for name: String, deviceName: String) -> String {
        let url = URL(fileURLWithPath: name)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let numbered = "\(base)（1）"
        return ext.isEmpty ? numbered : "\(numbered).\(ext)"
    }

    public func registerConflict(_ conflict: DropConflict) {
        state.conflicts.append(conflict)
        saveState()
    }

    public func markArchived(_ relativePath: String) {
        if !state.archived.contains(relativePath) {
            state.archived.append(relativePath)
            saveState()
        }
    }

    /// 每个文件上一次真正推给界面的进度，用来给高频回调做节流。
    private var lastProgressPush: [String: (at: Date, value: Double)] = [:]

    public func setTransferProgress(_ progress: Double?, for relativePath: String) {
        guard let progress else {
            transferProgress[relativePath] = nil
            lastProgressPush.removeValue(forKey: relativePath)
            return
        }
        transferProgress[relativePath] = progress

        // 传输回调每 1 MB 就来一次，每次都重建整棵文件列表会让界面一直重绘。
        // 100 ms 以内、变化不到 2% 的中间态只记数值；0 和 1 这两个边界一定推。
        let now = Date()
        if let last = lastProgressPush[relativePath],
           now.timeIntervalSince(last.at) < 0.1,
           abs(progress - last.value) < 0.02,
           progress > 0, progress < 1 {
            return
        }
        lastProgressPush[relativePath] = (now, progress)

        guard let index = files.firstIndex(where: { $0.relativePath == relativePath }) else { return }
        let old = files[index]
        files[index] = DropFile(
            relativePath: old.relativePath,
            name: old.name,
            byteCount: old.byteCount,
            modifiedAt: old.modifiedAt,
            fingerprint: old.fingerprint,
            originDeviceID: old.originDeviceID,
            status: .transferring(progress: progress)
        )
    }

    // MARK: - 存储

    private func loadState() {
        try? fileManager.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        migrateLegacyStateIfNeeded()
        guard let data = try? Data(contentsOf: stateFile),
              let decoded = try? JSONDecoder.drop.decode(DropState.self, from: data) else {
            return
        }
        state = decoded
    }

    /// 老版本的 `.drop-state.json` 在共享根里，升级后搬进 `State/`。
    private func migrateLegacyStateIfNeeded() {
        let legacy = paths.legacyStateFile
        guard !fileManager.fileExists(atPath: stateFile.path),
              fileManager.fileExists(atPath: legacy.path) else { return }
        if (try? fileManager.moveItem(at: legacy, to: stateFile)) == nil {
            // 跨卷或权限问题退回复制，至少别把台账丢了。
            try? fileManager.copyItem(at: legacy, to: stateFile)
            try? fileManager.removeItem(at: legacy)
        }
    }

    /// 送达台账只用来认「以前收过」，留最近的够用；老版本会一直追加到无限大。
    private static let maxReceipts = 5_000

    private func saveState() {
        if state.receipts.count > Self.maxReceipts {
            state.receipts.removeFirst(state.receipts.count - Self.maxReceipts)
        }
        do {
            try fileManager.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder.drop.encode(state)
            try data.write(to: stateFile, options: .atomic)
        } catch {
            errorMessage = DropText("状态没写成：%@", error.localizedDescription)
        }
    }

    // MARK: - 内部

    private func statusForLocalFile(relativePath: String, holders: Int) -> DropFileStatus {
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

    /// 同名文件不覆盖：第二个叫「名字（1）.扩展名」，第三个「名字（2）」。
    private func uniqueURL(for url: URL) -> URL {
        guard fileManager.fileExists(atPath: url.path) else { return url }
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var index = 1
        while true {
            let numbered = "\(base)（\(index)）"
            let candidateName = ext.isEmpty ? numbered : "\(numbered).\(ext)"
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
        var errorMessage: String?
    }

    nonisolated static func readDirectory(root: URL, includeHidden: Bool) -> ScanResult {
        let fileManager = FileManager.default
        var entries: [ScanEntry] = []

        guard fileManager.fileExists(atPath: root.path) else {
            return ScanResult(entries: [], errorMessage: DropText("共享目录还不存在"))
        }

        // macOS 沙盒的 Downloads 是符号链接，枚举器返回解析后的真实路径。
        let scanRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(
            at: scanRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return ScanResult(entries: [], errorMessage: DropText("读不动这个目录"))
        }

        let rootPath = scanRoot.path == "/" ? "/" : scanRoot.path + "/"

        for case let url as URL in enumerator {
            let name = url.lastPathComponent

            let values = try? url.resourceValues(forKeys: Set(keys))
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }

            // `skipDescendants()` 只能对目录调用：对文件调会连带跳过同一层的后面几个兄弟节点，
            // 曾经因此把「来源不明」整个目录漏掉。所以先判类型，再决定要不要剪枝。
            if isDirectory.boolValue {
                if name == DropPaths.timedFolderName || (name.hasPrefix(".") && !includeHidden) {
                    enumerator.skipDescendants()
                }
                continue
            }
            if name == ".DS_Store" || name == ".drop-state.json" { continue }
            if name.hasPrefix(".") && !includeHidden { continue }

            guard values?.isRegularFile == true else { continue }

            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath) else { continue }
            let relative = String(path.dropFirst(rootPath.count))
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

        return ScanResult(entries: entries, errorMessage: nil)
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

public enum DropActionError: LocalizedError {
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
    static var drop: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var drop: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
