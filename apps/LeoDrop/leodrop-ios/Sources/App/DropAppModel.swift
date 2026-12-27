import Combine
import Foundation
import SwiftUI
import UIKit
import LeogotoDropKit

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

struct DropEntry: Identifiable, Hashable {
    let relativePath: String
    let name: String
    let kind: DropRootKind
    let size: Int64
    let modified: Date
    var transfer: TransferState = .idle

    var id: String { relativePath }

    var isImage: Bool {
        ["jpg", "jpeg", "png", "heic", "gif", "webp"].contains(ext)
    }

    var ext: String { (name as NSString).pathExtension.lowercased() }

    /// 跨设备传输用的根内相对路径，不带 Share/Accept 前缀。
    var transferPath: String {
        let parts = relativePath.split(separator: "/", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : relativePath
    }

    var sizeText: String {
        let style = ByteCountFormatStyle(style: .file)
        return size.formatted(style.locale(DropLocalization.locale))
    }
}

/// Accept 根下的一台发送方目录。目录名就是设备名；老收件和顶层散文件归到「来源不明」。
struct DropAcceptGroup: Identifiable, Hashable {
    let folderName: String
    let entries: [DropEntry]

    var id: String { folderName }
}

struct DropPeer: Identifiable, Hashable, Codable {
    let id: String
    /// 对端广播里的 deviceID，用来和发现结果对上。
    var peerID: String?
    var name: String
    var fingerprint: String
    var pairedAt: Date
    var isOnline: Bool
    var sharePath: String
    /// 手动添加的直连地址。mDNS 认出设备时这两项为空。
    var host: String? = nil
    var port: UInt16? = nil
    /// 最近一次是通过 mDNS 发现的；此时地址可能变，界面别再显示旧的手输地址。
    var discoveredByBonjour: Bool? = nil
}

extension DropPeer {
    /// 有 IP 就先给 IP：同名设备靠它才能分开。手输/探测都没拿到才退回「附近设备」。
    var addressText: String {
        if let host = DropHostAddress.normalizedHost(host) { return host }
        return isOnline ? "附近设备" : "未连接"
    }
}

struct DropNote: Identifiable, Hashable, Codable {
    let id: String
    var body: String
    var isMine: Bool
    var at: Date
    var peerName: String
    /// 这条消息属于哪台设备。存的是本机 `DropPeer.id`，不是对端广播的 deviceID；
    /// 旧数据没有这个字段，读入时按 `peerName` 补一次。
    var peerKey: String? = nil
}


// MARK: - 待发送队列

/// 待发送条目：文字和文件混排，设备离线时先存在本地，上线后自动发出。
struct DropOutboxItem: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case text
        case file
    }

    enum State: String, Codable {
        case waiting
        case sending
        case sent
        case failed
    }

    var id: String
    var kind: Kind
    var text: String = ""
    var fileName: String = ""
    /// 本地缓存的文件副本；文字条目为空。
    var storedPath: String = ""
    var byteCount: Int64 = 0
    var createdAt: Date
    /// 目标设备（本机 `DropPeer.id`）。
    var peerKey: String
    /// 目标设备广播里的 deviceID。
    var peerID: String
    var peerName: String
    var state: State = .waiting
    var progress: Double = 0
    var pairingRevoked: Bool?
    var errorText: String?

    var isText: Bool { kind == .text }

    var kindLabel: String {
        switch (kind, state) {
        case (.text, .waiting): return DropL("文本 · 待发")
        case (.text, .sending): return DropL("文本 · 发送中")
        case (.text, .sent): return DropL("文本 · 已送达")
        case (.text, .failed): return DropL("文本 · 发送失败")
        case (.file, .waiting): return DropL("文件 · 待发")
        case (.file, .sending): return DropL("文件 · 同步中")
        case (.file, .sent): return DropL("文件 · 已送达")
        case (.file, .failed): return DropL("文件 · 发送失败")
        }
    }

    var stateHint: String {
        switch state {
        case .waiting: return errorText ?? DropL("上线后自动发送")
        case .sending: return "\(Int((progress * 100).rounded()))%"
        case .sent: return DropL("即将移除")
        case .failed: return DropL(pairingRevoked == true ? "再试一次" : "传输失败")
        }
    }
}

// MARK: - 模型

@MainActor
final class DropAppModel: ObservableObject {
    @Published private(set) var entries: [DropEntry] = []
    /// Accept 根下按发送方目录分好的文件。
    @Published private(set) var acceptGroups: [DropAcceptGroup] = []
    /// 已经送达的设备 → Share 相对路径。Share 里每台在线设备看的就是这一份。
    @Published private(set) var deliveredTo: [String: Set<String>] = [:]
    /// 正在发 / 发失败的条目 → 目标设备 key。发送是广播给所有在线设备的，
    /// 但每台设备的 Send 只该看到发给自己的那份进度，不能一台在发、全列表都显示。
    private var sendTargets: [String: Set<String>] = [:]
    @Published private(set) var devices: [DropPeer] = []
    @Published private(set) var nearbyCount: Int = 0
    /// mDNS 是否在正常浏览。权限被拒时会一直是 false。
    @Published private(set) var isBrowsing = false
    /// 正在扫网段。mDNS 被挡时靠它发现设备。
    @Published private(set) var isScanning = false
    @Published private(set) var lastScanNote: String?
    @Published private(set) var messages: [DropNote] = []
    /// 有对端发来、还没点开消息页看过的消息。
    @Published private(set) var hasUnreadMessages = false
    /// Accept 里进了新文件、还没点开 Drop 看过。
    @Published private(set) var hasUnreadDropFiles = false
    /// 保留上次选择的目标，离线时也不切换到其他设备。
    @Published var selectedPeerID: String? {
        didSet {
            if oldValue != selectedPeerID {
                UserDefaults.standard.set(selectedPeerID, forKey: "leodrop.lastTarget")
            }
        }
    }
    /// 消息页当前正在对话的设备。存 `DropPeer.id`，设备被解除时自动回落到默认设备。
    @Published var selectedMessagePeerID: String? {
        didSet {
            UserDefaults.standard.set(selectedMessagePeerID, forKey: Self.selectedMessagePeerKey)
        }
    }

    @Published var rootsError: String?
    @Published var toast: String?
    /// 发现层诊断（浏览器句柄失效等）。只在设备页以灰字显示，不弹 toast。
    @Published var nearbyError: String?
    /// 界面语言偏好：语言码或 `system`。目录与持久化都在 LeoCore，
    /// 改这里只负责同步给 Store 并刷新界面。
    @Published var appLanguageCode: String {
        didSet {
            guard oldValue != appLanguageCode else { return }
            DropLocalization.set(code: appLanguageCode)
        }
    }

    /// 池子顶部分段（Send / Receive / Messages）的显示顺序。
    /// 存 rawValue 数组，老版本或损坏数据一律回退默认顺序。
    @Published var segmentOrder: [String] {
        didSet {
            guard oldValue != segmentOrder,
                  Set(segmentOrder) == Set(DropSegmentOrder.allRawValues) else { return }
            UserDefaults.standard.set(segmentOrder, forKey: Self.segmentOrderKey)
        }
    }

    /// 把界面语言选择映射成 SwiftUI 的 locale，让 Text / LocalizedStringKey 真正切语言。
    var interfaceLocale: Locale { DropLocalization.locale }

    @Published var allowDiscovery = true
    @Published var requirePairing = true
    @Published var openInFilesApp = true
    @Published var onlySameLAN = true
    /// 发送池保留策略：送达后立即 / 3 天 / 7 天删，或者一直留着。
    @Published var shareRetention: DropShareRetention = .current {
        didSet {
            guard oldValue != shareRetention else { return }
            DropShareRetention.current = shareRetention
            reload()
        }
    }

    /// 本机在局域网里报的名字，Mac 上按它建收件目录。用户可改。
    @Published private(set) var localDeviceName: String
    let roots: DropRoots
    /// 投递客户端：发现 + 把文件推到对端。
    let pusher: DropPushClient
    /// 让 iPhone 也能被敲门发现，否则 Mac 永远看不到它。
    let responder: DropPresenceResponder
    private let deviceID: String
    /// 给界面用的本机身份：设备码、徽标都按它派生。
    var localID: String { deviceID }
    private var watcher: DropDirectoryWatcher?
    private var heartbeatTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var didAutoSend = false
    private var didAutoPairCode = false
    private var started = false
    /// 已成功送到对端的文件（`相对路径|大小`），避免每次上线/启动重传。
    private var sentRecords: Set<String> = []
    /// 送达时间：同上键 → 时间戳。保留策略靠它算 3 天 / 7 天。
    private var sentDates: [String: Double] = [:]
    /// 上一轮在线的设备，用来判断「刚上线」这一刻。
    private var lastOnlinePeers: Set<String> = []
    /// 只有最近一次 presence 收到对端应答，才算在线。
    /// Bonjour 发现、配对记录、存过的 IP 都可能过期，不能单独作为在线依据。
    private var reachablePeerIDs: Set<String> = []
    /// 心跳确认在线后，补发待发文件的节流。
    private var lastPendingRetry: Date = .distantPast
    /// 失败过的条目退避重试：一直失败还每 10 秒重发，会把流量和电都烧掉。
    private var retryBackoff: [String: (attempts: Int, nextAt: Date)] = [:]
    /// 看过的消息 ID / 收件路径，跨启动保留。
    private var readMessageIDs: Set<String> = []
    private let removedMessages = DropMessageTombstones()
    private var seenIncomingPaths: Set<String> = []
    private var hasMessageReadBaseline = false
    private var hasIncomingBaseline = false

    init(roots: DropRoots = .makeDefault()) {
        self.roots = roots
        let key = "leodrop.deviceID.v1"
        let existing = UserDefaults.standard.string(forKey: key)
        let id = existing ?? UUID().uuidString
        if existing == nil { UserDefaults.standard.set(id, forKey: key) }
        self.deviceID = id
        // 设备名要能区分"这是谁的手机"：写死 iPhone 的话，
        // 两台手机在 Mac 上会撞成同一个收件目录、同一张设备卡。
        let name = Self.resolveDeviceName(deviceID: id)
        self.localDeviceName = name
        self.pusher = DropPushClient(localDeviceID: id, localDeviceName: name)
        self.responder = DropPresenceResponder(
            deviceID: id,
            deviceName: name,
            rootPath: "Documents/LeoDrop"
        )
        self.appLanguageCode = DropLocalization.selectionCode
        // 老版本存过 message，这里过滤掉，只留现在的两项。
        let savedOrder = (UserDefaults.standard.stringArray(forKey: Self.segmentOrderKey) ?? [])
            .filter { DropSegmentOrder.allRawValues.contains($0) }
        self.segmentOrder = Set(savedOrder) == Set(DropSegmentOrder.allRawValues)
            ? savedOrder
            : DropSegmentOrder.allRawValues
        self.selectedMessagePeerID = UserDefaults.standard.string(forKey: Self.selectedMessagePeerKey)
        loadSentRecords()
        if let saved = UserDefaults.standard.stringArray(forKey: Self.readMessagesKey) {
            readMessageIDs = Set(saved)
            hasMessageReadBaseline = true
        }
        if let saved = UserDefaults.standard.stringArray(forKey: Self.seenIncomingKey) {
            seenIncomingPaths = Set(saved)
            hasIncomingBaseline = true
        }
    }

    private static let deviceNameKey = "leodrop.device.name.v1"
    private static let segmentOrderKey = "leodrop.segment.order.v1"

    /// 池子分段顺序的合法取值；顺序由用户在设置里调整。
    enum DropSegmentOrder {
        static let allRawValues = ["share", "accept"]
    }
    private static let readMessagesKey = "leodrop.messages.read.v1"
    private static let selectedMessagePeerKey = "leodrop.messages.selectedPeer.v1"
    private static let seenIncomingKey = "leodrop.drop.seenIncoming.v1"

    /// 改名：落盘 + 广播 + 后续推送一起换，Mac 下次发现/推送就按新名字建目录。
    /// 返回是否真的改了。
    @discardableResult
    func renameLocalDevice(_ name: String) -> Bool {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 32, cleaned != localDeviceName else { return false }
        localDeviceName = cleaned
        UserDefaults.standard.set(cleaned, forKey: Self.deviceNameKey)
        pusher.updateLocalDeviceName(cleaned)
        responder.rename(cleaned)
        toast = DropL("本机名称改成 %@", cleaned)
        return true
    }

    /// 设备名只取一次并落地：系统名改了就跟着改，用户改过的版本优先。
    /// 没申请 user-assigned-device-name 权限时 `UIDevice.current.name` 只会给
    /// 泛型 "iPhone"，这时补上 4 位设备 ID，免得两台手机撞成同一个名字。
    static func resolveDeviceName(deviceID: String) -> String {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: deviceNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            return saved
        }
        let system = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let generic: Set<String> = ["iPhone", "iPad", "iPod touch", "iPhone 手机"]
        let name: String
        if system.isEmpty || generic.contains(system) {
            name = "iPhone " + String(deviceID.prefix(4)).uppercased()
        } else {
            name = system
        }
        defaults.set(name, forKey: deviceNameKey)
        return name
    }

    // MARK: 生命周期

    func start() {
        guard !started else { return }
        started = true
        // 联调用：带着 -deviceName <名字> 启动，等价于用户在设备页改一次名。
        #if DEBUG
        if let name = launchValue("-deviceName") {
            renameLocalDevice(name)
        }
        #endif
        bootstrap()
        #if DEBUG
        // 联调：-sendMessage <文字>，等监听端口就绪再发一条。
        if let text = launchValue("-sendMessage") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.sendMessage(text)
            }
        }
        #endif
    }

    private func bootstrap() {
        do {
            try roots.prepare()
            rootsError = nil
        } catch {
            rootsError = error.localizedDescription
        }
        loadDevices()
        loadMessages()
        loadOutbox()
        restoreManualPeers()
        seedPreviewDataIfNeeded()
        reload()
        watchDirectories()
        // 配对过的设备才能推消息进来；收到就直接落进消息流。
        responder.acceptsSender = { [weak self] senderID in
            guard let self else { return false }
            return self.devices.contains { $0.peerID == senderID }
        }
        responder.acceptRoot = roots.acceptDirectory
        responder.onMessage = { [weak self] incoming in
            self?.receiveMessage(incoming)
        }
        responder.onFileReceived = { [weak self] _ in
            self?.reload()
        }
        responder.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        responder.onPairAccepted = { [weak self] request in
            self?.acceptPairRequestFromPeer(request)
        }
        responder.onPresence = { [weak self] senderID, host, port in
            Task { @MainActor in
                guard let self,
                      let index = self.devices.firstIndex(where: { $0.peerID == senderID }) else { return }
                if let host { self.devices[index].host = host }
                if let port { self.devices[index].port = port }
                self.devices[index].isOnline = true
                self.devices[index].discoveredByBonjour = false
                self.reachablePeerIDs.insert(senderID)
                self.saveDevices()
                self.applyOnlineState()
            }
        }
        responder.$listeningPort
            .receive(on: DispatchQueue.main)
            .sink { [weak self] port in
                self?.pusher.localListenPort = port
            }
            .store(in: &cancellables)
        pusher.enableNearbyApproval(using: responder)
        responder.start()
        startDiscovery()
        startHeartbeat()
        refreshMessages()
    }

    // MARK: - 在线心跳

    /// 回前台/启动后，每 5 秒向已配对设备发一次轻量 presence。
    /// Mac 收到后立即把本机标成在线；不拉清单，也不触发文件同步。
    private func startHeartbeat() {
        guard started, heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            var beat = 0
            while !Task.isCancelled {
                guard let self else { return }
                let peers: [(String, String?, UInt16?)] = self.devices.compactMap { peer in
                    guard let id = peer.peerID else { return nil }
                    return (id, peer.host, peer.port)
                }
                self.pusher.announceToNearbyMacs(excluding: Set(peers.map { $0.0 }))
                var reachable: Set<String> = []
                for (id, host, port) in peers {
                    if Task.isCancelled { break }
                    // 必须收到对端应答才算在线；配过对、存过地址都不算。
                    // 手输地址在配对前没有真实身份，只能退一步要求「不是自己」。
                    let expected = id.hasPrefix("manual-") ? nil : id
                    self.pusher.localListenPort = self.responder.listeningPort
                    if await self.pusher.sendPresence(
                        to: id,
                        host: host,
                        port: port,
                        expectedDeviceID: expected
                    ) {
                        reachable.insert(id)
                        // 对端自报的 IPv4 比连接落到的那条链路本地地址更像用户认得出的 IP。
                        if let reported = self.pusher.knownAddress(for: id),
                           let index = self.devices.firstIndex(where: { $0.peerID == id }),
                           self.devices[index].host != reported {
                            self.devices[index].host = reported
                            self.saveDevices()
                        }
                    }
                }
                // 退后台时任务被取消；这一轮迟到的结果不能再把在线状态写回来。
                if Task.isCancelled { return }
                let wasReachable = self.reachablePeerIDs
                self.reachablePeerIDs = reachable
                self.applyOnlineState()
                self.retryPendingTransfersIfNeeded()
                beat += 1
                // 对端推送失败时也要靠这里补拉，红点才不会等到下次进消息页才出现。
                // 全量拉取降到 30 秒一次；有新设备上线时立刻补一次。
                let newlyReached = !reachable.subtracting(wasReachable).isEmpty
                if newlyReached || beat % 6 == 0 {
                    self.refreshMessages()
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    private var listenerWasSuspended = false

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // 挂起期间浏览句柄可能已经失效，回前台重建一次，避免出现「搜不到设备」的假死。
            if started {
                if listenerWasSuspended { responder.resumeListening() }
                pusher.restartBrowsing()
            }
            listenerWasSuspended = false
            startHeartbeat()
        case .background:
            listenerWasSuspended = true
            pusher.pauseNearby()
            stopHeartbeat()
            // 退后台就断开确认链路，别把最后一次在线状态带到另一张网络里。
            reachablePeerIDs.removeAll()
            lastOnlinePeers.removeAll()
            applyOnlineState()
        default:
            break
        }
    }

    func reload() {
        // 骨架目录被外部删改时先修回来，再读内容。
        do {
            try roots.prepare()
            try roots.validate()
            rootsError = nil
        } catch {
            rootsError = error.localizedDescription
        }
        var found: [DropEntry] = []
        var discovered: [String] = []
        let fm = FileManager.default
        for kind in DropRootKind.allCases {
            let base = roots.directory(for: kind)
            let names = (try? fm.contentsOfDirectory(atPath: base.path)) ?? []
            for name in names where !name.hasPrefix(".") {
                let url = base.appendingPathComponent(name)
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]),
                      values.isDirectory != true,
                      let rel = roots.relativePath(for: url) else { continue }
                let previous = entries.first { $0.relativePath == rel }?.transfer ?? .idle
                if kind == .share, !entries.contains(where: { $0.relativePath == rel }) {
                    discovered.append(rel)
                }
                found.append(DropEntry(
                    relativePath: rel,
                    name: name,
                    kind: kind,
                    size: Int64(values.fileSize ?? 0),
                    modified: values.contentModificationDate ?? .distantPast,
                    transfer: previous
                ))
            }
        }
        var refreshed = found
            .map { entry in
                var copy = entry
                // 已经送到过的别再自动重发一遍，否则每次启动都白传一遍文件。
                if entry.kind == .share,
                   copy.transfer == .idle,
                   sentRecords.contains(Self.sentKey(for: entry)) {
                    copy.transfer = .sent
                }
                return copy
            }
        refreshed = purgeExpiredShareEntries(refreshed)
        entries = refreshed.sorted { $0.modified > $1.modified }
        rebuildAcceptGroups()
        refreshDropUnread()

        // 「写时零动作」：文件出现在 Share 里就该走，不管是从 App 里放的
        // 还是别的 App 拷进来的。
        for rel in discovered {
            if let entry = entries.first(where: { $0.relativePath == rel }) {
                send(entry)
            }
        }
    }

    /// 接收根按 `<设备名>/<文件>` 展示。顶层散文件算老收件，归进「来源不明」。
    private func rebuildAcceptGroups() {
        let fm = FileManager.default
        let base = roots.acceptDirectory
        var buckets: [String: [DropEntry]] = [:]

        let names = (try? fm.contentsOfDirectory(atPath: base.path)) ?? []
        for name in names where !name.hasPrefix(".") {
            let url = base.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }

            if isDirectory.boolValue {
                let children = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
                for child in children where !child.hasPrefix(".") {
                    let childURL = url.appendingPathComponent(child)
                    var childIsDirectory: ObjCBool = false
                    guard fm.fileExists(atPath: childURL.path, isDirectory: &childIsDirectory),
                          !childIsDirectory.boolValue,
                          let entry = acceptEntry(at: childURL) else { continue }
                    buckets[name, default: []].append(entry)
                }
            } else if let entry = acceptEntry(at: url) {
                buckets[DropPaths.unknownSenderFolderName, default: []].append(entry)
            }
        }

        acceptGroups = buckets.map { name, files in
            DropAcceptGroup(
                folderName: name,
                entries: files.sorted { $0.modified > $1.modified }
            )
        }
        .sorted { lhs, rhs in
            if lhs.folderName == DropPaths.unknownSenderFolderName { return false }
            if rhs.folderName == DropPaths.unknownSenderFolderName { return true }
            return lhs.folderName.localizedStandardCompare(rhs.folderName) == .orderedAscending
        }
    }

    /// Accept 里所有收件的相对路径。
    private var incomingPaths: Set<String> {
        Set(acceptGroups.flatMap { $0.entries.map(\.relativePath) })
    }

    /// 第一次启动把已有收件当基线，之后只有新进来的才亮红点。
    private func refreshDropUnread() {
        let current = incomingPaths
        guard hasIncomingBaseline else {
            hasIncomingBaseline = true
            seenIncomingPaths = current
            persistSeenIncoming()
            hasUnreadDropFiles = false
            return
        }
        seenIncomingPaths.formIntersection(current)
        hasUnreadDropFiles = !current.subtracting(seenIncomingPaths).isEmpty
    }

    func unreadFiles(in group: DropAcceptGroup?) -> Int {
        group?.entries.filter { !seenIncomingPaths.contains($0.relativePath) }.count ?? 0
    }

    func markInboxRead(_ peer: DropPeer, group: DropAcceptGroup?) {
        seenIncomingPaths.formUnion(group?.entries.map(\.relativePath) ?? [])
        persistSeenIncoming()
        refreshDropUnread()
        markMessagesRead(for: peer)
    }

    private func persistSeenIncoming() {
        UserDefaults.standard.set(Array(seenIncomingPaths), forKey: Self.seenIncomingKey)
    }

    private func acceptEntry(at url: URL) -> DropEntry? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let relativePath = roots.relativePath(for: url) else { return nil }
        return DropEntry(
            relativePath: relativePath,
            name: url.lastPathComponent,
            kind: .accept,
            size: Int64(values.fileSize ?? 0),
            modified: values.contentModificationDate ?? .distantPast
        )
    }

    // MARK: 目录监听

    /// 复用 kit 里的监听器：macOS 走 FSEvents，iOS 走 vnode source，对外同一个 API。
    private func watchDirectories() {
        let watcher = DropDirectoryWatcher(root: roots.root) { [weak self] in
            self?.reload()
        }
        watcher.start()
        self.watcher = watcher
    }

    // MARK: 分组

    func entries(for kind: DropRootKind) -> [DropEntry] {
        entries.filter { $0.kind == kind }
    }

    // MARK: Share / Accept 目录

    var onlineShareDevices: [DropPeer] {
        devices.filter(\.isOnline)
    }

    func peer(id: String) -> DropPeer? {
        devices.first { $0.id == id }
    }

    /// 设备名 → Accept 目录名，和 Mac 的命名规则保持一致。
    func peer(forAcceptFolder folder: String) -> DropPeer? {
        devices.first {
            DropPaths.deviceFolderName(from: $0.name) == folder
                || DropPaths.deviceFolderName(from: shortName($0.name)) == folder
        }
    }

    func acceptGroup(folder: String) -> DropAcceptGroup? {
        acceptGroups.first { $0.folderName == folder }
    }

    func deliveredEntries(for peer: DropPeer) -> [DropEntry] {
        let key = peer.peerID ?? peer.id
        let paths = deliveredTo[key] ?? []
        return entries
            .filter {
                guard $0.kind == .share else { return false }
                // 已送达的按设备记录；正在发/发失败的要先看这条是发给谁的，
                // 否则切到别的设备还会看到这台在传的文件。
                if paths.contains($0.relativePath) { return true }
                guard $0.transfer.isBusy || isFailed($0.transfer) else { return false }
                let targets = sendTargets[$0.relativePath] ?? []
                return targets.isEmpty || targets.contains(key)
            }
            .map { entry in
                var copy = entry
                // 已送达只是历史记录；重新发送时正在进行的进度不能被它盖成“已送达”。
                if paths.contains(entry.relativePath),
                   !entry.transfer.isBusy,
                   !isFailed(entry.transfer) {
                    copy.transfer = .sent
                }
                return copy
            }
    }

    func deliveredCount(for peer: DropPeer) -> Int {
        deliveredEntries(for: peer).count
    }

    /// Accept 文件改名：只动文件名，不跨目录，也不覆盖同名文件。
    @discardableResult
    func renameAcceptEntry(_ entry: DropEntry, to newName: String) -> Bool {
        guard entry.kind == .accept else { return false }
        let cleaned = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              cleaned != ".",
              cleaned != "..",
              !cleaned.contains("/"),
              !cleaned.contains(":") else {
            toast = DropL("文件名不能为空，也不能包含 / 或 :")
            return false
        }
        let source = roots.url(forRelativePath: entry.relativePath)
        let destination = source.deletingLastPathComponent().appendingPathComponent(cleaned)
        guard destination.standardizedFileURL != source.standardizedFileURL else { return true }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            toast = DropL("已经有同名文件了")
            return false
        }
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            toast = DropL("改名失败：%@", error.localizedDescription)
            return false
        }
        reload()
        toast = DropL("已改名为 %@", cleaned)
        return true
    }

    func removeAcceptEntry(_ entry: DropEntry) {
        guard entry.kind == .accept else { return }
        deleteFiles(relativePaths: [entry.relativePath], summary: DropL("已删除 %@", entry.name))
    }

    var shareCount: Int { entries.filter { $0.kind == .share }.count }
    var sentCount: Int { entries.filter { $0.kind == .share && $0.transfer == .sent }.count }
    var sendingCount: Int { entries.filter { $0.kind == .share && $0.transfer.isBusy }.count }

    var summaryText: String {
        let total = shareCount
        guard total > 0 else { return DropL("池子是空的") }
        if sendingCount > 0 {
            return DropL("%lld 个文件 · %lld 个已发送 · 正在发送", total, sentCount)
        }
        return DropL("%lld 个文件 · %lld 个已发送", total, sentCount)
    }

    // MARK: 导入

    /// 相册取回的数据落到 Share/Images 或 Share/Medias。
    @discardableResult
    func importPhotoData(_ data: Data, preferredName: String, isVideo: Bool) -> DropEntry? {
        let ext = isVideo ? "mov" : "jpg"
        let dir = roots.shareDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = uniqueURL(in: dir, name: preferredName, ext: ext)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            toast = DropL("写入失败：%@", error.localizedDescription)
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
    func importExternalFile(at source: URL) -> DropEntry? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let ext = source.pathExtension
        let dir = roots.shareDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let name = source.deletingPathExtension().lastPathComponent
        let target = uniqueURL(in: dir, name: name, ext: ext)

        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            toast = DropL("导入失败：%@", error.localizedDescription)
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

    /// 池内条目对应的真文件，列表拿它画缩略图。
    func fileURL(for entry: DropEntry) -> URL {
        roots.url(forRelativePath: entry.relativePath)
    }

    // MARK: 发送

    /// 放进池子即自动开始，走真实的 Bonjour 连接推给所有已配对且在线设备。
    /// 立即删除策略要等这一批在线设备都回执后才删，离线设备不拖住删除。
    func send(_ entry: DropEntry) {
        guard entry.kind == .share else { return }
        guard !entry.transfer.isBusy else { return }
        let peers = devices.filter { $0.isOnline && $0.peerID != nil }
        guard !peers.isEmpty else {
            // 没人在线：先挂在当前设备的 Send 里，切走就不该再占别人的列表。
            if let key = currentPeer.map({ $0.peerID ?? $0.id }) {
                sendTargets[entry.relativePath] = [key]
            }
            update(entry.relativePath) { $0.transfer = .failed("没有在线设备") }
            return
        }

        sendTargets[entry.relativePath] = Set(peers.map { $0.peerID ?? $0.id })
        update(entry.relativePath) { $0.transfer = .sending(0) }
        let path = entry.relativePath
        Task { [weak self] in
            await self?.push(path: path, to: peers)
        }
    }

    private func push(path: String, to peers: [DropPeer]) async {
        guard let entry = entries.first(where: { $0.relativePath == path }) else { return }
        let startedAt = Date()
        let fileURL = roots.url(forRelativePath: path)
        var delivered: [DropPeer] = []
        var failures: [String] = []

        for (index, peer) in peers.enumerated() {
            guard let peerID = peer.peerID else { continue }
            do {
                try await pusher.push(
                    fileAt: fileURL,
                    relativePath: entry.transferPath,
                    to: peerID,
                    host: peer.host,
                    port: peer.port
                ) { [weak self] progress in
                    let overall = (Double(index) + progress) / Double(peers.count)
                    self?.update(path) { $0.transfer = .sending(min(0.99, overall)) }
                }
                delivered.append(peer)
                if let current = entries.first(where: { $0.relativePath == path }) {
                    rememberDelivery(current, to: peer)
                }
            } catch {
                failures.append("\(shortName(peer.name))：\(error.localizedDescription)")
            }
        }

        if delivered.count == peers.count {
            await holdProgress(since: startedAt)
            update(path) { $0.transfer = .sent }
            if let entry = entries.first(where: { $0.relativePath == path }) {
                rememberSent(entry)
            }
            if shareRetention == .immediate {
                deleteFiles(relativePaths: [path], summary: DropL("已送达并从池子删除"))
            } else if peers.count == 1, let peer = peers.first {
                toast = DropL("已发送到 %@", shortName(peer.name))
            } else {
                toast = DropL("已发送到 %lld 台设备", count: delivered.count)
            }
        } else if delivered.isEmpty {
            let reason = failures.first ?? "发送失败"
            update(path) { $0.transfer = .failed(reason) }
            toast = reason
        } else {
            // 已经送到一部分：留个记录，避免刷新后又自动给成功的设备重发一遍。
            if let entry = entries.first(where: { $0.relativePath == path }) {
                rememberSent(entry)
            }
            update(path) { $0.transfer = .failed("只送达 \(delivered.count)/\(peers.count) 台") }
        }
    }

    /// 在 Share 的设备目录里再次投递。
    func resend(_ entry: DropEntry, to peer: DropPeer) {
        guard entry.kind == .share, peer.isOnline, let peerID = peer.peerID else {
            toast = DropL("这台设备不在线")
            return
        }
        let startedAt = Date()
        sendTargets[entry.relativePath] = [peerID]
        update(entry.relativePath) { $0.transfer = .sending(0) }
        let path = entry.relativePath
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.pusher.push(
                    fileAt: self.roots.url(forRelativePath: path),
                    relativePath: entry.transferPath,
                    to: peerID,
                    host: peer.host,
                    port: peer.port
                ) { [weak self] progress in
                    self?.update(path) { $0.transfer = .sending(min(0.98, progress)) }
                }
                // 小文件一秒内就传完；进度条至少留 1 秒再切到「已送达」。
                await self.holdProgress(since: startedAt)
                self.update(path) { $0.transfer = .sent }
                if let current = self.entries.first(where: { $0.relativePath == path }) {
                    self.rememberDelivery(current, to: peer)
                    self.rememberSent(current)
                }
                self.toast = DropL("已发送到 %@", self.shortName(peer.name))
            } catch {
                self.update(path) { $0.transfer = .failed(error.localizedDescription) }
            }
        }
    }

    func retry(_ entry: DropEntry) {
        send(entry)
    }

    /// 进度条至少展示一段时间，避免瞬间完成时一闪而过。
    private func holdProgress(since start: Date, minimum: TimeInterval = 1.05) async {
        let remaining = minimum - Date().timeIntervalSince(start)
        if remaining > 0 {
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
        }
    }

    func remove(_ entry: DropEntry) {
        deleteFiles(relativePaths: [entry.relativePath], summary: DropL("已移出池子"))
    }

    /// Share 多选删除。全选删除的二次确认由界面负责，这里只落盘。
    func removeShareEntries(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        deleteFiles(relativePaths: ids, summary: DropL("已删除 %lld 个文件", count: ids.count))
    }

    private func deleteFiles(relativePaths: Set<String>, summary: String) {
        for path in relativePaths {
            let url = roots.url(forRelativePath: path)
            try? FileManager.default.removeItem(at: url)
            forgetSent(relativePath: path)
        }
        reload()
        toast = summary
    }

    private func forgetSent(relativePath: String) {
        sentRecords = sentRecords.filter { !$0.hasPrefix(relativePath + "|") }
        sentDates = sentDates.filter { !$0.key.hasPrefix(relativePath + "|") }
        deliveredTo = deliveredTo.mapValues { $0.filter { $0 != relativePath } }
        sendTargets.removeValue(forKey: relativePath)
        UserDefaults.standard.set(Array(sentRecords), forKey: Self.sentKey)
        UserDefaults.standard.set(sentDates, forKey: Self.sentDatesKey)
        persistDeliveries()
    }

    func url(for entry: DropEntry) -> URL {
        roots.url(forRelativePath: entry.relativePath)
    }

    // MARK: 发现

    #if DEBUG
    /// 真机上没法看 console，把发现状态写进 Documents，拉回来就能判断卡在哪。
    func writeDiagnostic(_ note: String) {
        let line = "\(Date().formatted(.iso8601)) \(note)\n"
        let url = roots.directory(for: .share)
            .deletingLastPathComponent()
            .appendingPathComponent("diag.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    private func snapshotDiagnostics() {
        Task { [weak self] in
            for delay in [2, 6, 12] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                guard let self else { return }
                let peers = self.pusher.peers.map { "\($0.name)/\($0.id)" }.joined(separator: ",")
                self.writeDiagnostic(
                    "browsing=\(self.isBrowsing) nearby=\(self.nearbyCount) peers=[\(peers)] " +
                    "error=\(self.pusher.lastError ?? "-") devices=\(self.devices.count)"
                )
            }
        }
    }
    #endif

    private func startDiscovery() {
        // 联调/兜底：带 -peerHost 192.168.x.x -peerPort 58417 启动时直连，不依赖 mDNS。
        if let host = launchValue("-peerHost"),
           let portText = launchValue("-peerPort"),
           let port = UInt16(portText) {
            pusher.addManualPeer(id: "manual-mac", name: "MacBook Pro", host: host, port: port)
        }
        // 走一遍真实的「按地址添加」链路，用来验证持久化。
        if let host = launchValue("-manualHost"), let portText = launchValue("-manualPort") {
            _ = addManualDevice(host: host, port: portText)
        }
        pusher.start()
        #if DEBUG
        snapshotDiagnostics()
        #endif
        pusher.$peers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] peers in
                self?.syncPeers(peers)
            }
            .store(in: &cancellables)
        pusher.$isBrowsing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] browsing in
                self?.isBrowsing = browsing
            }
            .store(in: &cancellables)
        // 发现层偶尔的失败（回前台、切网络）只记一条诊断，不弹 toast 打断用户；
        // 设备页里以灰字展示，方便排查又不会误打扰。
        pusher.$lastError
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                self?.nearbyError = message
            }
            .store(in: &cancellables)
        // 订阅之前加进来的设备（手输地址）不会收到发布事件，主动同步一次。
        syncPeers(pusher.peers)
        scheduleSubnetScan()
        autoScanIfRequested()
    }

    // MARK: 扫网段

    /// 路由器挡掉 mDNS 时唯一的自动发现路径。
    func scanNearby() {
        pusher.refreshNearby()
        Task { await runScan() }
    }

    /// 联调用：带着 -scanNow 启动，直接扫一次网段，把结果写进日志。
    func autoScanIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-scanNow") else { return }
        scanNearby()
    }

    private func scheduleSubnetScan() {
        Task { [weak self] in
            for attempt in 0..<3 {
                if attempt > 0 {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                }
                guard let self else { return }
                if !self.pusher.peers.isEmpty { return }
                await self.runScan()
                if !self.pusher.peers.isEmpty { return }
            }
        }
    }

    private func runScan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let found = await DropSubnetScanner.scan(
            port: DropSyncEngine.preferredPort,
            localDeviceID: deviceID
        )
        for item in found {
            // 用对端的真身份登记，配对之后不用再换一次端点。
            pusher.addManualPeer(id: item.deviceID, name: item.name, host: item.host, port: item.port)
        }
        lastScanNote = found.isEmpty
            ? "扫了一遍，这个网段里没有其他 LeoDrop"
            : "扫到 \(found.count) 台"
        let base = DropHostAddress.primaryIPv4() ?? "-"
        writeDiagnosticIfNeeded("scan base=\(base) found=\(found.count) peers=\(pusher.peers.count)")
    }

    #if DEBUG
    private func writeDiagnosticIfNeeded(_ note: String) {
        writeDiagnostic(note)
    }
    #else
    private func writeDiagnosticIfNeeded(_ note: String) {}
    #endif

    private func syncPeers(_ peers: [DropPeerInfo]) {
        let byID = Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) })
        for index in devices.indices {
            if let peerID = devices[index].peerID {
                if let info = byID[peerID] {
                    // mDNS 端点会随着端口/网段变化；只把「是不是直连地址」更新给界面，
                    // host/port 仍留作 Bonjour 不可用时的兜底。
                    devices[index].discoveredByBonjour = (info.host == nil)
                    if let host = info.host { devices[index].host = host }
                    if let port = info.port { devices[index].port = port }
                } else {
                    devices[index].discoveredByBonjour = false
                }
            }
        }

        // 手输地址只是“备用的路”，Bonjour 结果也只是“附近可能有谁”；
        // 真正在线与否统一由心跳应答决定。
        let paired = Set(devices.compactMap(\.peerID))
        nearbyCount = peers.filter { !paired.contains($0.id) }.count

        applyOnlineState()

        // 联调参数：发现了就自动配一台，省去手输配对码。
        if ProcessInfo.processInfo.arguments.contains("-autoPair"),
           devices.isEmpty,
           let first = peers.first {
            devices = [DropPeer(
                id: "paired-\(first.id)",
                peerID: first.id,
                name: first.name,
                fingerprint: Self.fingerprint(for: first.id),
                pairedAt: Date(),
                isOnline: true,
                sharePath: first.rootPath,
                host: first.host,
                port: first.port
            )]
            saveDevices()
            nearbyCount = max(0, nearbyCount - 1)
            toast = DropL("已配对：%@", shortName(first.name))
        }

        // 联调用：带着 -pairCode <码> 启动时，发现到设备就用这个码真配一次。
        if let code = launchValue("-pairCode"),
           !didAutoPairCode,
           !peers.isEmpty {
            didAutoPairCode = true
            Task {
                let ok = await self.completePairing(pin: code)
                self.writeDiagnosticIfNeeded("pair ok=\(ok) code=\(code) toast=\(self.toast ?? "-")")
            }
        }

        // 联调用：带着 -autoSendAll 启动时，把池子里的文件真发一遍。
        if ProcessInfo.processInfo.arguments.contains("-autoSendAll"),
           !didAutoSend,
           devices.contains(where: \.isOnline) {
            didAutoSend = true
            for entry in entries where entry.kind == .share {
                if case .idle = entry.transfer {
                    send(entry)
                }
            }
        }

        ensureSelection()
    }

    /// 在线 = presence 真收到应答。mDNS 只负责找路，不负责证明对方还在。
    private func applyOnlineState() {
        let online = reachablePeerIDs
        // 发现阶段拿到的局域网地址回填到已配对记录：设备卡上要能看见对方 IP。
        var addresses: [String: String] = [:]
        for info in pusher.peers {
            if let host = info.host, !host.isEmpty { addresses[info.id] = host }
        }
        for index in devices.indices {
            let isOnline = devices[index].peerID.map { online.contains($0) } ?? false
            devices[index].isOnline = isOnline
            if let id = devices[index].peerID,
               let address = addresses[id],
               devices[index].host != address {
                devices[index].host = address
            }
        }

        if let activeSend, !devices.contains(where: { $0.id == activeSend.deviceID && $0.isOnline }) {
            stopSend(activeSend)
        }

        // 配对过、又同时在线的设备：不用再点任何按钮，池子里的东西直接往外走。
        if online != lastOnlinePeers {
            lastOnlinePeers = online
            sendPendingEntries()
            retryFailed()
            flushOutbox()
        }
        ensureSelection()
    }

    /// 心跳每轮确认完在线后，把仍处于 idle / failed 的 Share 文件补发一次。
    /// 这样不依赖「在线集合刚好发生变化」，对端先在线、这台后上线也能追上。
    private func retryPendingTransfersIfNeeded() {
        guard devices.contains(where: \.isOnline) else { return }
        let now = Date()
        guard now.timeIntervalSince(lastPendingRetry) > 10 else { return }
        lastPendingRetry = now
        sendPendingEntries()
        retryFailed()
        flushOutbox()
    }

    private func launchValue(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static func fingerprint(for deviceID: String) -> String {
        let cleaned = deviceID.replacingOccurrences(of: "-", with: "").uppercased()
        return String(cleaned.prefix(4))
    }

    private func isFailed(_ state: TransferState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    func shortName(_ name: String) -> String {
        // 设备名常是「某某的 MacBook Pro」：提示里只留机型，别把用户名带上。
        let home = (NSHomeDirectory() as NSString).lastPathComponent
        var text = name
        for prefix in ["\(home) 的 ", "\(home)'s "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if let range = text.range(of: " 的 "), text[..<range.lowerBound].count <= 20 {
            text = String(text[range.upperBound...])
        }
        return text
    }

    private func update(_ relativePath: String, _ mutate: (inout DropEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.relativePath == relativePath }) else { return }
        mutate(&entries[index])
    }

    // MARK: 设备与配对

    var onlinePeerCount: Int { devices.filter(\.isOnline).count }

    var currentPeer: DropPeer? {
        if let selectedPeerID, let peer = devices.first(where: { $0.id == selectedPeerID }) {
            return peer
        }
        return devices.first(where: \.isOnline) ?? devices.first
    }

    var onlinePeers: [DropPeer] {
        devices.filter(\.isOnline)
    }

    // 单方解除后本机仍可能保留记录，允许用户明确选择这台设备重新配对。
    var pairingPeers: [DropPeerInfo] {
        pusher.peers.map { info in
            let alias = DropLibrary.alias(for: info.id) ?? devices.first { $0.peerID == info.id }?.name
            return DropPeerInfo(id: info.id, name: alias ?? info.name, kind: info.kind,
                                rootPath: info.rootPath, host: info.host, port: info.port)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func ensureSelection() {
        if let selectedPeerID, devices.contains(where: { $0.id == selectedPeerID }) {
            return
        }
        selectedPeerID = devices.first(where: \.isOnline)?.id ?? devices.first?.id
    }

    func renamePeer(_ peer: DropPeer, to rawName: String) {
        let cleaned = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 32 else {
            toast = DropL("设备名称不能为空，最多 32 个字")
            return
        }
        guard let index = devices.firstIndex(where: { $0.id == peer.id }) else { return }
        if let id = peer.peerID { DropLibrary.saveAlias(cleaned, for: id) }
        devices[index].name = cleaned
        saveDevices()
        toast = DropL("设备名称已更新")
    }

    func unpair(_ peer: DropPeer) {
        if let activeSend, activeSend.deviceID == peer.id { stopSend(activeSend) }
        devices.removeAll { $0.id == peer.id }
        if let key = peer.peerID {
            // 旧版本只在设备记录里保存备注。解除前保留用户看到的名称。
            if DropLibrary.alias(for: key) == nil, !key.hasPrefix("manual-"),
               pusher.peers.first(where: { $0.id == key })?.name != peer.name {
                DropLibrary.saveAlias(peer.name, for: key)
            }
            DropFileAccess.record(key, revoked: true)
            deliveredTo.removeValue(forKey: key)
            persistDeliveries()
        }
        if selectedPeerID == peer.id {
            selectedPeerID = devices.first(where: \.isOnline)?.id ?? devices.first?.id
        }
        saveDevices()
        toast = DropL("已解除与 %@ 的配对", shortName(peer.name))
    }

    /// 不做码的配对：直接请对方弹框确认，确认后两边各记一份。
    func requestPair(peer: DropPeerInfo) async -> Bool {
        do {
            let result = try await pusher.requestPair(peerID: peer.id)
            finishPairing(result: result, via: peer)
            ensureSelection()
            return true
        } catch {
            toast = error.localizedDescription
            return false
        }
    }

    /// 别的设备请求和这台建立连接：弹框内容。
    var pendingPairRequest: DropPairRequest? {
        responder.pendingPairRequest
    }

    /// 用户在弹框里点了确认或拒绝。
    func respondToPairRequest(accept: Bool) {
        responder.resolvePairRequest(accept: accept)
    }

    /// 用户确认后，把对方写进本机已配对列表。
    private func acceptPairRequestFromPeer(_ request: DropPairRequest) {
        DropFileAccess.record(request.deviceID, revoked: false)
        // 请求进来的这条只知道身份，地址从发现结果里补，设备卡才能显示 IP。
        let known = pusher.peers.first { $0.id == request.deviceID }
        reachablePeerIDs.insert(request.deviceID)
        let displayName = DropLibrary.alias(for: request.deviceID) ?? devices.first { $0.peerID == request.deviceID }?.name ?? request.deviceName
        let peer = DropPeer(
            id: "paired-\(request.deviceID)",
            peerID: request.deviceID,
            name: displayName,
            fingerprint: Self.fingerprint(for: request.deviceID),
            pairedAt: Date(),
            isOnline: true,
            sharePath: request.rootPath,
            host: known?.host,
            port: known?.port
        )
        mergeStaleIdentities(for: peer)
        if let index = devices.firstIndex(where: { $0.peerID == request.deviceID }) {
            devices[index].name = displayName
            devices[index].isOnline = true
            devices[index].sharePath = request.rootPath
        } else {
            devices.append(peer)
        }
        saveDevices()
        applyOnlineState()
        nearbyCount = max(0, nearbyCount - 1)
        ensureSelection()
        toast = DropL("已与 %@ 建立连接", shortName(request.deviceName))
    }

    /// 配对：把码发给一台设备，由它自己核验。核验通过两边各记一份。
    /// 附近列表经常只有「按地址直连」那几条，甚至一条都没有，
    /// 所以不能只认第一条：先把候选排好，一个都不行就先扫一遍网段再试。
    func completePairing(pin: String, peer: DropPeerInfo) async -> Bool {
        do {
            let result = try await pusher.pair(peerID: peer.id, code: pin)
            finishPairing(result: result, via: peer)
            ensureSelection()
            return true
        } catch {
            toast = error.localizedDescription
            return false
        }
    }

    /// 附近有多台设备时，不允许拿配对码盲试，必须先选中目标。
    static let multiplePairCandidatesHint = "附近有多台设备。请先在列表里选中要配对的那台，再输入配对码。"

    func completePairing(pin: String) async -> Bool {
        var candidates = pairingCandidates()
        if candidates.isEmpty {
            await runScan()
            candidates = pairingCandidates()
        }
        guard !candidates.isEmpty else {
            toast = DropL("附近没有设备。先扫一下局域网，或者按地址直连一台。")
            return false
        }
        // 配对码是明文发出去的。附近有多台设备时必须先选中目标，
        // 不能把码轮流发给每一台（别人能看到你的码，也能用它来配对）。
        guard candidates.count == 1 else {
            toast = Self.multiplePairCandidatesHint
            return false
        }

        let candidate = candidates[0]
        do {
            let result = try await pusher.pair(peerID: candidate.id, code: pin)
            finishPairing(result: result, via: candidate)
            return true
        } catch {
            toast = error.localizedDescription
            return false
        }
    }

    /// 能用配对码直接连的设备数。多于一台时界面要先让用户选目标。
    var codePairingCandidateCount: Int {
        pairingCandidates().count
    }

    /// 先试真身份（mDNS / 扫网段拿到的），再试手输地址的兜底端点。
    /// 已经配对过的不再算候选：它们不需要码，也不该收到别人的配对码。
    private func pairingCandidates() -> [DropPeerInfo] {
        let paired = Set(devices.compactMap(\.peerID))
        return pusher.peers
            .filter { !paired.contains($0.id) }
            .sorted { lhs, rhs in
                let lhsManual = lhs.id.hasPrefix("manual-")
                let rhsManual = rhs.id.hasPrefix("manual-")
                if lhsManual != rhsManual { return !lhsManual }
                return lhs.name < rhs.name
            }
    }

    private func finishPairing(
        result: (deviceID: String, name: String, rootPath: String),
        via discovered: DropPeerInfo
    ) {
        DropFileAccess.record(result.deviceID, revoked: false)
        reachablePeerIDs.insert(result.deviceID)
        let displayName = DropLibrary.alias(for: result.deviceID) ?? devices.first { $0.peerID == result.deviceID }?.name ?? result.name
        let peer = DropPeer(
            id: "paired-\(result.deviceID)",
            peerID: result.deviceID,
            name: displayName,
            fingerprint: Self.fingerprint(for: result.deviceID),
            pairedAt: Date(),
            isOnline: true,
            sharePath: result.rootPath,
            host: discovered.host,
            port: discovered.port
        )
        // 之前按地址手输过的兜底条目，配对后合并成一条：端点改成真身份，
        // 否则列表里会出现两台一样的机器，发送也可能走错 peerID。
        if let host = discovered.host, let port = discovered.port {
            pusher.addManualPeer(id: result.deviceID, name: result.name, host: host, port: port)
            // 扫描登记的就是这个真身份时不能删，否则刚配好就把端点删了。
            if discovered.id != result.deviceID {
                pusher.removeManualPeer(id: discovered.id)
            }
            devices.removeAll { $0.peerID?.hasPrefix("manual-") == true }
        }
        mergeStaleIdentities(for: peer)
        if !devices.contains(where: { $0.peerID == result.deviceID }) {
            devices.append(peer)
            saveDevices()
        } else if let index = devices.firstIndex(where: { $0.peerID == result.deviceID }) {
            // 重复配对同一台：名字和地址跟着对端走，别留旧值。
            devices[index].name = displayName
            devices[index].isOnline = true
            if let host = discovered.host { devices[index].host = host }
            if let port = discovered.port { devices[index].port = port }
            saveDevices()
        }
        nearbyCount = max(0, nearbyCount - 1)
        toast = DropL("配对完成：%@", shortName(peer.name))
        ensureSelection()
        refreshMessages()

        // 刚配上：之前卡住的、还没动的，都补发一次。
        for entry in entries where entry.kind == .share {
            if entry.transfer == .sent || entry.transfer.isBusy { continue }
            send(entry)
        }
    }

    /// 消息页当前对话的设备：优先用用户选中的，设备被解除后回落到在线设备。
    var messagePeer: DropPeer? {
        if let selectedMessagePeerID,
           let peer = devices.first(where: { $0.id == selectedMessagePeerID }) {
            return peer
        }
        return devices.first(where: \.isOnline) ?? devices.first
    }

    func selectMessagePeer(_ peer: DropPeer) {
        selectedMessagePeerID = peer.id
        markMessagesRead(for: peer)
    }

    func unreadMessageCount(for peer: DropPeer) -> Int {
        receivedNotes(for: peer).filter {
            !readMessageIDs.contains($0.id)
        }.count
    }

    /// 某台设备自己的对话。旧消息没有 `peerKey` 时按当时的设备名归档。
    func messages(for peer: DropPeer?) -> [DropNote] {
        guard let peer else { return [] }
        return messages.filter { note in
            if let key = note.peerKey { return key == peer.id }
            if note.peerName == peer.name || note.peerName == shortName(peer.name) {
                return true
            }
            // 只有一个对端时，早期没有设备归属的消息也只能是它的。
            return devices.count == 1
        }
    }

    func sendMessage(_ body: String) {
        guard let peer = messagePeer else {
            toast = DropL("先在设备页配对一台设备")
            return
        }
        sendMessage(body, to: peer)
    }

    func sendMessage(_ body: String, to peer: DropPeer) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let target = peer.peerID else {
            toast = "这台设备还没完成配对"
            return
        }

        let note = DropNote(
            id: UUID().uuidString,
            body: trimmed,
            isMine: true,
            at: Date(),
            peerName: peer.name,
            peerKey: peer.id
        )
        messages.append(note)
        readMessageIDs.insert(note.id)
        saveMessages()
        refreshMessageUnread()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await pusher.pushMessage(id: note.id, text: note.body, sentAt: note.at, to: target)
                writeDiagnosticIfNeeded("message sent to \(target)")
            } catch {
                writeDiagnosticIfNeeded("message failed \(target): \(error.localizedDescription)")
                toast = "没送到，稍后再试"
            }
        }
    }

    /// 还没配对的直连设备不算投递目标。
    private func messagePeerIDs() -> [String] {
        devices.compactMap { $0.peerID }
    }

    private func peerKey(forSenderID senderID: String, name: String) -> String? {
        if let peer = devices.first(where: { $0.peerID == senderID }) {
            return peer.id
        }
        return devices.first(where: { $0.name == name || shortName($0.name) == name })?.id
    }

    /// 拉一次对方的消息。Mac 那边能发的它自己发，我们只补拉。
    func refreshMessages() {
        Task { @MainActor [weak self] in
            await self?.syncAllMessages()
        }
    }

    /// 同步所有消息会话：逐个已配对设备拉取对方发来的消息。
    /// 供消息页的「同步」按钮直接等待完成。
    func syncAllMessages() async {
        let targets = messagePeerIDs()
        guard !targets.isEmpty else { return }
        for peerID in targets {
            guard let incoming = try? await pusher.pullMessages(from: peerID) else { continue }
            var added = false
            for remote in incoming {
                if appendIncoming(id: remote.id, text: remote.text, at: remote.sentAt,
                                  senderID: remote.senderDeviceID, name: remote.senderName) {
                    added = true
                }
            }
            if added {
                saveMessages()
                refreshMessageUnread()
            }
        }
    }

    func receiveMessage(_ incoming: DropIncomingMessage) {
        guard appendIncoming(id: incoming.id, text: incoming.text, at: incoming.sentAt,
                             senderID: incoming.senderID, name: incoming.senderName) else { return }
        saveMessages()
        refreshMessageUnread()
    }

    /// 推送和补拉共用同一个入口。请求发出后、返回前发生的删除也必须生效。
    private func appendIncoming(id: UUID, text: String, at date: Date,
                                senderID: String, name: String) -> Bool {
        guard !removedMessages.contains(id), !messages.contains(where: { $0.id == id.uuidString }) else {
            return false
        }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        messages.append(DropNote(id: id.uuidString, body: body, isMine: false, at: date,
                                 peerName: name, peerKey: peerKey(forSenderID: senderID, name: name)))
        return true
    }

    func removeMessages(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        rememberRemoved(ids)
        messages.removeAll { ids.contains($0.id) }
        saveMessages()
        refreshMessageUnread()
    }

    private func rememberRemoved(_ ids: Set<String>) {
        removedMessages.record(ids)
        readMessageIDs.subtract(ids)
        persistReadMessages()
    }

    private static let messagesKey = "leodrop.messages.v1"

    private func saveMessages() {
        // 只留最近 200 条，别让偏好文件无限长。
        if messages.count > 200 {
            let overflow = messages.count - 200
            rememberRemoved(Set(messages.prefix(overflow).map(\.id)))
            messages.removeFirst(overflow)
        }
        guard let data = try? JSONEncoder().encode(messages) else { return }
        UserDefaults.standard.set(data, forKey: Self.messagesKey)
    }

    private func loadMessages() {
        if let data = UserDefaults.standard.data(forKey: Self.messagesKey),
           let decoded = try? JSONDecoder().decode([DropNote].self, from: data) {
            var migrated = false
            messages = decoded.map { note in
                guard note.peerKey == nil else { return note }
                var copy = note
                if let peer = devices.first(where: {
                    $0.name == note.peerName || shortName($0.name) == note.peerName
                }) {
                    copy.peerKey = peer.id
                    migrated = true
                }
                return copy
            }
            if migrated { saveMessages() }
        }
        if !hasMessageReadBaseline {
            hasMessageReadBaseline = true
            readMessageIDs = Set(messages.map(\.id))
            persistReadMessages()
        }
        refreshMessageUnread()
    }

    func markMessagesRead() {
        markMessagesRead(for: messagePeer)
    }

    /// 只清当前对话的红点；其他设备的新消息仍然留红，切过去再清。
    func markMessagesRead(for peer: DropPeer?) {
        guard let peer else {
            refreshMessageUnread()
            return
        }
        let ids = messages(for: peer).map(\.id)
        guard !ids.isEmpty else {
            refreshMessageUnread()
            return
        }
        readMessageIDs.formUnion(ids)
        persistReadMessages()
        refreshMessageUnread()
    }

    private func refreshMessageUnread() {
        hasUnreadMessages = messages.contains {
            !$0.isMine && !readMessageIDs.contains($0.id)
        }
    }

    private func persistReadMessages() {
        UserDefaults.standard.set(Array(readMessageIDs), forKey: Self.readMessagesKey)
    }

    // MARK: 演示数据

    /// 首次启动放一条配对设备，让界面不是空的；用户解绑后不再回填。
    private func seedPreviewDataIfNeeded() {
        // 早先版本会伪造一台演示设备；现在设备只来自真实发现，见到就清掉。
        if let index = devices.firstIndex(where: { $0.peerID == nil }) {
            devices.remove(at: index)
            saveDevices()
        }
    }

    // MARK: 设备持久化

    // MARK: 直连地址

    /// mDNS 被路由器隔离或权限未开时的活路：按地址连。
    @discardableResult
    func addManualDevice(host rawHost: String, port rawPort: String) -> String? {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let portText = rawPort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return "地址不能空" }
        guard let port = UInt16(portText), port > 0 else { return "端口不对" }

        let peerID = Self.manualPeerID(host: host, port: port)
        if devices.contains(where: { $0.peerID == peerID }) { return "这台已经加过了" }

        pusher.addManualPeer(id: peerID, name: "Mac \(host)", host: host, port: port)
        devices.append(
            DropPeer(
                id: "paired-\(peerID)",
                peerID: peerID,
                name: "Mac \(host)",
                fingerprint: Self.fingerprint(for: peerID),
                pairedAt: Date(),
                isOnline: true,
                sharePath: "~/LeoDrop",
                host: host,
                port: port
            )
        )
        saveDevices()
        nearbyCount = max(0, nearbyCount - 1)
        ensureSelection()
        retryFailed()
        toast = "已按地址加好设备"
        return nil
    }

    static func manualPeerID(host: String, port: UInt16) -> String {
        "manual-\(host):\(port)"
    }

    private func restoreManualPeers() {
        for peer in devices {
            guard let host = peer.host, let port = peer.port, let peerID = peer.peerID else { continue }
            pusher.addManualPeer(id: peerID, name: peer.name, host: host, port: port)
        }
    }

    /// 条件一变就把之前失败的补发一次。同一条目连续失败按 10s → 20s → … → 5min 退避。
    private func retryFailed() {
        guard devices.contains(where: \.isOnline) else { return }
        let now = Date()
        for entry in entries where entry.kind == .share && isFailed(entry.transfer) {
            if let slot = retryBackoff[entry.relativePath], slot.nextAt > now { continue }
            let attempts = (retryBackoff[entry.relativePath]?.attempts ?? 0) + 1
            let delay = min(pow(2.0, Double(attempts - 1)) * 10, 300)
            retryBackoff[entry.relativePath] = (attempts, now.addingTimeInterval(delay))
            send(entry)
        }
    }

    private static let devicesKey = "leodrop.devices.v1"
    private static let sentKey = "leodrop.sent.records.v1"
    private static let sentDatesKey = "leodrop.sent.dates.v1"
    private static let deliveredKey = "leodrop.delivered.records.v1"

    private static func sentKey(for entry: DropEntry) -> String {
        "\(entry.relativePath)|\(entry.size)"
    }

    /// 还没发过的（新放进来、或上次没赶上在线）统一推一遍。
    private func sendPendingEntries() {
        guard devices.contains(where: \.isOnline) else { return }
        for entry in entries where entry.kind == .share && entry.transfer == .idle {
            send(entry)
        }
    }

    private func rememberSent(_ entry: DropEntry) {
        let key = Self.sentKey(for: entry)
        sentDates[key] = Date().timeIntervalSince1970
        guard !sentRecords.contains(key) else {
            UserDefaults.standard.set(sentDates, forKey: Self.sentDatesKey)
            return
        }
        sentRecords.insert(key)
        UserDefaults.standard.set(Array(sentRecords), forKey: Self.sentKey)
        UserDefaults.standard.set(sentDates, forKey: Self.sentDatesKey)
    }

    /// 每台设备各自记一份「已经投递给它」的 Share 路径。
    private func rememberDelivery(_ entry: DropEntry, to peer: DropPeer) {
        let key = peer.peerID ?? peer.id
        deliveredTo[key, default: []].insert(entry.relativePath)
        persistDeliveries()
    }

    private func persistDeliveries() {
        let raw = deliveredTo.mapValues { Array($0) }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        UserDefaults.standard.set(data, forKey: Self.deliveredKey)
    }

    private func loadDeliveries() {
        guard let data = UserDefaults.standard.data(forKey: Self.deliveredKey),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: data) else { return }
        deliveredTo = raw.mapValues(Set.init)
    }

    /// 3 天 / 7 天策略在每次刷新时清一遍；立即删除在送达那一刻做。
    private func purgeExpiredShareEntries(_ list: [DropEntry]) -> [DropEntry] {
        let policy = shareRetention
        guard policy != .never, policy != .immediate else { return list }
        var kept: [DropEntry] = []
        for entry in list where entry.kind == .share && entry.transfer == .sent {
            let key = Self.sentKey(for: entry)
            let sentAt = sentDates[key].map { Date(timeIntervalSince1970: $0) }
            if DropShareCleanup.shouldRemove(sentAt: sentAt, policy: policy) {
                try? FileManager.default.removeItem(at: roots.url(forRelativePath: entry.relativePath))
                sentRecords.remove(key)
                sentDates.removeValue(forKey: key)
                continue
            }
            kept.append(entry)
        }
        UserDefaults.standard.set(Array(sentRecords), forKey: Self.sentKey)
        UserDefaults.standard.set(sentDates, forKey: Self.sentDatesKey)
        return list.filter { entry in
            entry.kind != .share || entry.transfer != .sent || kept.contains(entry)
        }
    }

    private func loadSentRecords() {
        let list = UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? []
        sentRecords = Set(list)
        sentDates = UserDefaults.standard.dictionary(forKey: Self.sentDatesKey) as? [String: Double] ?? [:]
        loadDeliveries()
    }


    // MARK: - 待发送队列

    @Published private(set) var outboxItems: [DropOutboxItem] = []
    private var activeSend: DropSendAttempt?
    private var outboxFlushing = false

    private func stopSend(_ attempt: DropSendAttempt) {
        attempt.cancel()
        guard let index = outboxItems.firstIndex(where: { $0.id == attempt.id && $0.state == .sending }) else { return }
        outboxItems[index].state = .waiting
        outboxItems[index].progress = 0
        outboxItems[index].errorText = nil
        saveOutbox()
    }
    private var outboxPurgeTasks: [String: Task<Void, Never>] = [:]
    private static let outboxKey = "leodrop.outbox.v1"

    private var outboxDirectory: URL {
        roots.root.appendingPathComponent("Outbox", isDirectory: true)
    }

    /// 当前设备看到的待发送条目。
    func outboxList(for peer: DropPeer?) -> [DropOutboxItem] {
        guard let peer else { return [] }
        return outboxItems.filter { $0.peerKey == peer.id }
    }

    var outboxWaitingCount: Int {
        outboxItems.filter { $0.state == .waiting || $0.state == .sending || $0.state == .failed }.count
    }

    func enqueueText(_ text: String, to peer: DropPeer) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = DropOutboxItem(
            id: UUID().uuidString,
            kind: .text,
            text: trimmed,
            createdAt: Date(),
            peerKey: peer.id,
            peerID: peer.peerID ?? "",
            peerName: peer.name
        )
        outboxItems.append(item)
        saveOutbox()
        // 文字进队列时顺手记进消息流，收件端和自己的记录都能对上。
        recordOwnMessage(trimmed, id: item.id, at: item.createdAt, peer: peer)
        flushOutbox()
    }

    /// 「文件」App 或别的 App 交来的地址是 security-scoped 的，不声明访问权限就拷不动；
    /// iCloud 里还没下载到本机的文件还需要协调器去取。两件事都在这里做掉。
    private func copyExternalFile(at url: URL, to target: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var readError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &readError) { readURL in
            if FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.removeItem(at: target)
            }
            do {
                try FileManager.default.copyItem(at: readURL, to: target)
            } catch {
                copyError = error
            }
        }
        if let copyError { throw copyError }
        if let readError { throw readError }
    }

    @discardableResult
    func enqueueFile(at url: URL, to peer: DropPeer) -> Bool {
        try? FileManager.default.createDirectory(at: outboxDirectory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let target = outboxDirectory.appendingPathComponent(id + "-" + url.lastPathComponent)
        do {
            try copyExternalFile(at: url, to: target)
        } catch {
            #if DEBUG
            print("[LeoDrop] enqueueFile copy failed:", error)
            #endif
            toast = DropL("读取文件失败")
            return false
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
        outboxItems.append(DropOutboxItem(
            id: id,
            kind: .file,
            fileName: url.lastPathComponent,
            storedPath: target.path,
            byteCount: size,
            createdAt: Date(),
            peerKey: peer.id,
            peerID: peer.peerID ?? "",
            peerName: peer.name
        ))
        saveOutbox()
        flushOutbox()
        return true
    }

    /// 相册选出来的内容：先落临时文件，再进待发送队列。
    @discardableResult
    func enqueuePhotoData(_ data: Data, preferredName: String, isVideo: Bool, to peer: DropPeer) -> Bool {
        let ext = isVideo ? "mov" : "jpg"
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent(preferredName + "." + ext)
        do {
            try data.write(to: temp, options: .atomic)
        } catch {
            toast = "读取相册内容失败"
            return false
        }
        let ok = enqueueFile(at: temp, to: peer)
        try? FileManager.default.removeItem(at: temp)
        return ok
    }

    func retryOutbox(_ id: String) {
        guard let index = outboxItems.firstIndex(where: { $0.id == id }) else { return }
        guard outboxItems[index].state != .sent else { return }
        if activeSend?.id == id { activeSend?.cancel() }
        outboxItems[index].progress = 0
        outboxItems[index].pairingRevoked = nil
        outboxItems[index].state = .waiting
        outboxItems[index].errorText = nil
        saveOutbox()
        flushOutbox(includeFailed: false)
    }

    func removeOutbox(_ id: String) {
        if activeSend?.id == id { activeSend?.cancel() }
        outboxPurgeTasks[id]?.cancel()
        outboxPurgeTasks[id] = nil
        if let item = outboxItems.first(where: { $0.id == id }), !item.storedPath.isEmpty {
            try? FileManager.default.removeItem(atPath: item.storedPath)
        }
        outboxItems.removeAll { $0.id == id }
        saveOutbox()
    }

    /// 把排队中的条目发给已经上线的目标设备。
    func flushOutbox(includeFailed: Bool = true) {
        guard !outboxFlushing else { return }
        let pending = outboxItems.filter { $0.state == .waiting || (includeFailed && $0.state == .failed && $0.pairingRevoked != true) }
        guard !pending.isEmpty else { return }

        outboxFlushing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            var interruptedPeers = Set<String>()
            for snapshot in pending {
                guard !interruptedPeers.contains(snapshot.peerKey) else { continue }
                guard let peer = self.devices.first(where: { $0.id == snapshot.peerKey }),
                      peer.isOnline,
                      let peerID = peer.peerID else { continue }
                guard let index = self.outboxItems.firstIndex(where: { $0.id == snapshot.id }) else { continue }
                self.outboxItems[index].state = .sending
                self.outboxItems[index].progress = 0
                self.outboxItems[index].errorText = nil
                self.saveOutbox()
                let attempt = DropSendAttempt(id: snapshot.id, deviceID: snapshot.peerKey)
                self.activeSend = attempt
                await DropSendAttempt.$current.withValue(attempt) {
                    await self.deliver(snapshot, to: peer, peerID: peerID)
                }
                self.activeSend = nil
                if attempt.interrupted, self.outboxItems.contains(where: { $0.id == snapshot.id && $0.state == .sending }) {
                    self.stopSend(attempt)
                    interruptedPeers.insert(snapshot.peerKey)
                }
            }
            self.outboxFlushing = false
            self.saveOutbox()
            // 传输期间新增的任务不在快照中。只续发在线设备的待发项，失败项留给心跳重试。
            if self.outboxItems.contains(where: { item in
                item.state == .waiting && !interruptedPeers.contains(item.peerKey) && self.devices.contains {
                    $0.id == item.peerKey && $0.isOnline && $0.peerID != nil
                }
            }) {
                self.flushOutbox(includeFailed: false)
            }
        }
    }

    private func deliver(_ item: DropOutboxItem, to peer: DropPeer, peerID: String) async {
        switch item.kind {
        case .text:
            do {
                try await pusher.pushMessage(id: item.id, text: item.text, sentAt: item.createdAt, to: peerID)
                finishOutbox(item.id, error: nil)
            } catch {
                finishOutbox(item.id, error: error.localizedDescription)
            }
        case .file:
            let url = URL(fileURLWithPath: item.storedPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                finishOutbox(item.id, error: DropL("本地缓存已丢失"))
                return
            }
            do {
                try await pusher.push(
                    fileAt: url,
                    relativePath: item.fileName,
                    to: peerID,
                    host: peer.host,
                    port: peer.port
                ) { [weak self] progress in
                    guard let self, let attempt = DropSendAttempt.current, !attempt.interrupted,
                          self.activeSend === attempt,
                          let index = self.outboxItems.firstIndex(where: { $0.id == item.id }) else { return }
                    self.outboxItems[index].progress = min(0.99, max(0, progress))
                }
                finishOutbox(item.id, error: nil)
            } catch {
                finishOutbox(item.id, error: error.localizedDescription)
            }
        }
    }

    private func finishOutbox(_ id: String, error: String?) {
        guard activeSend?.interrupted == false else { return }
        guard let index = outboxItems.firstIndex(where: { $0.id == id }) else { return }
        if let error {
            outboxItems[index].state = .failed
            outboxItems[index].errorText = error
            if error == DropFileAccess.revoked.localizedDescription {
                outboxItems[index].pairingRevoked = true
                toast = error
            }
            saveOutbox()
            return
        }
        outboxItems[index].state = .sent
        outboxItems[index].progress = 1
        saveOutbox()

        // 发送完即清空：留一会儿让用户看到「已送达」，再连缓存一起删。
        let storedPath = outboxItems[index].storedPath
        outboxPurgeTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, let self else { return }
            self.outboxPurgeTasks[id] = nil
            self.outboxItems.removeAll { $0.id == id }
            if !storedPath.isEmpty {
                try? FileManager.default.removeItem(atPath: storedPath)
            }
            self.saveOutbox()
        }
    }

    private func recordOwnMessage(_ body: String, id: String, at date: Date, peer: DropPeer) {
        guard !messages.contains(where: { $0.id == id }) else { return }
        messages.append(DropNote(
            id: id,
            body: body,
            isMine: true,
            at: date,
            peerName: peer.name,
            peerKey: peer.id
        ))
        readMessageIDs.insert(id)
        saveMessages()
        refreshMessageUnread()
    }

    /// 收件箱里的文字：对端发来、属于这台设备的。
    func receivedNotes(for peer: DropPeer) -> [DropNote] {
        messages.filter { !$0.isMine && $0.peerKey == peer.id }
    }

    func removeNote(id: String) {
        removeMessages(ids: [id])
    }

    private func loadOutbox() {
        defer {
            // 上次退出时正在发的回到待发；已送达的直接丢掉。
            for index in outboxItems.indices where outboxItems[index].state == .sending {
                outboxItems[index].state = .waiting
                outboxItems[index].progress = 0
            }
            outboxItems.removeAll { $0.state == .sent }
        }
        guard let data = UserDefaults.standard.data(forKey: Self.outboxKey),
              let list = try? JSONDecoder().decode([DropOutboxItem].self, from: data) else { return }
        outboxItems = list.filter { item in
            item.kind == .text || FileManager.default.fileExists(atPath: item.storedPath)
        }
    }

    private func saveOutbox() {
        guard let data = try? JSONEncoder().encode(outboxItems) else { return }
        UserDefaults.standard.set(data, forKey: Self.outboxKey)
    }

    private func loadDevices() {
        guard let data = UserDefaults.standard.data(forKey: Self.devicesKey),
              let list = try? JSONDecoder().decode([DropPeer].self, from: data) else { return }
        // 上次退出时的在线状态不能信：先一律离线，等发现或心跳确认。
        devices = list.map { peer in
            var copy = peer
            copy.isOnline = false
            // 旧版本把 `fe80::…%en0` 这类链路本地地址存了进来，这一条跨设备既连不上也看不懂，清掉。
            copy.host = DropHostAddress.normalizedHost(copy.host)
            return copy
        }
        dedupeLoadedDevices()
        selectedPeerID = UserDefaults.standard.string(forKey: "leodrop.lastTarget")
        ensureSelection()
    }

    /// 同一台机器因为重装/换安装身份会带着新的 deviceID 再来配一次，
    /// 本机旧记录就成了一台永远离线的「同名幽灵设备」。配对时按
    /// 「同名 + 同地址（或一方没地址）」把旧身份合并掉，只留新的这条。
    private func mergeStaleIdentities(for peer: DropPeer) {
        guard !peer.name.isEmpty else { return }
        let stale = devices.filter { candidate in
            guard candidate.peerID != peer.peerID, candidate.name == peer.name else { return false }
            guard let oldHost = candidate.host, let newHost = peer.host else { return true }
            return oldHost == newHost
        }
        guard !stale.isEmpty else { return }
        for old in stale {
            if let key = old.peerID {
                if DropLibrary.alias(for: key) != nil, let newKey = peer.peerID,
                   DropLibrary.alias(for: newKey) == nil {
                    DropLibrary.saveAlias(old.name, for: newKey)
                }
                DropFileAccess.record(key, revoked: true)
                deliveredTo.removeValue(forKey: key)
            }
            devices.removeAll { $0.id == old.id }
            if selectedPeerID == old.id { selectedPeerID = peer.id }
            if selectedMessagePeerID == old.id { selectedMessagePeerID = peer.id }
        }
        persistDeliveries()
        saveDevices()
    }

    /// 老数据里同一台机器可能有两条配对记录，启动时合并：只留最近那条，备注名跟着走。
    /// 这里只按「同名 + 同一 IP」合并——没有地址的记录不参与，免得把两台同名设备并掉。
    private func dedupeLoadedDevices() {
        var kept: [DropPeer] = []
        for peer in devices {
            let duplicateIndex = kept.firstIndex { existing in
                existing.peerID != peer.peerID
                    && existing.name == peer.name
                    && existing.host != nil
                    && existing.host == peer.host
            }
            guard let index = duplicateIndex else {
                kept.append(peer)
                continue
            }
            let newer = peer.pairedAt >= kept[index].pairedAt ? peer : kept[index]
            let older = newer.id == peer.id ? kept[index] : peer
            if let olderKey = older.peerID {
                DropFileAccess.record(olderKey, revoked: true)
                deliveredTo.removeValue(forKey: olderKey)
                if DropLibrary.alias(for: olderKey) != nil, let newKey = newer.peerID,
                   DropLibrary.alias(for: newKey) == nil {
                    DropLibrary.saveAlias(older.name, for: newKey)
                }
            }
            kept[kept.firstIndex { $0.id == older.id }!] = newer
        }
        if kept.count != devices.count {
            devices = kept
            persistDeliveries()
            saveDevices()
        }
    }

    private func saveDevices() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        UserDefaults.standard.set(data, forKey: Self.devicesKey)
    }
}
