import Combine
import Foundation
import Network
import os

/// 局域网里发现到的一台设备（只有发现信息，不含信任关系）。
public struct DropPeerInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let kind: String
    public let rootPath: String
    /// 手动添加的设备才有地址；mDNS 认出来的靠端点解析。
    public let host: String?
    public let port: UInt16?

    public init(id: String, name: String, kind: String, rootPath: String,
                host: String? = nil, port: UInt16? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.rootPath = rootPath
        self.host = host
        self.port = port
    }
}

/// Bonjour 实例名里带完整设备 ID。
///
/// iOS 26 的 NWBrowser 有时只给 `.service`，不给 TXT metadata；只靠 TXT 取
/// deviceID 会让两台都在广播的机器互相“看不见”。实例名本身是稳定的 ASCII，
/// 所以把完整 ID 放进去，TXT 只作为名字等附加信息。
enum DropBonjourName {
    static let prefix = "LeoDrop-"

    static func make(deviceID: String) -> String {
        prefix + deviceID
    }

    /// 新格式返回完整 UUID；旧格式（8 位前缀）返回 nil，由调用方按已知设备匹配。
    static func fullDeviceID(from name: String) -> String? {
        guard name.hasPrefix(prefix) else { return nil }
        let suffix = String(name.dropFirst(prefix.count))
        // mDNS 重名冲突时实例名会变成 "LeoDrop-<uuid> (2)"（转义为 \032）。
        // 严格校验 UUID，避免把本机的冲突副本当成一台新设备。
        guard suffix.count == 36, UUID(uuidString: suffix) != nil else { return nil }
        return suffix
    }

    static func legacyPrefix(from name: String) -> String? {
        guard name.hasPrefix(prefix) else { return nil }
        let suffix = String(name.dropFirst(prefix.count))
        return suffix.count == 8 ? suffix : nil
    }
}

/// 投递端的推送客户端。
///
/// iOS 这一侧只做一件事：把共享根里的文件推到对端。它不拉、不同步全量，
/// 也不替用户判断该发什么——那是上层的事。协议和 `DropSyncEngine` 共用同一套帧。
@MainActor
public final class DropPushClient: ObservableObject {
    public static let serviceType = "_leodrop._tcp"

    @Published public private(set) var peers: [DropPeerInfo] = []
    @Published public private(set) var isBrowsing = false
    @Published public private(set) var lastError: String?

    private let proximity = DropNearbyDiscovery()
    private var nearbyPeers: [String: DropPeerInfo] = [:]
    private var browser: NWBrowser?
    private var browserRestartTask: Task<Void, Never>?
    private var browseFailureCount = 0
    private var endpoints: [String: [NWEndpoint]] = [:]
    /// 手输地址或扫码得到的端点。mDNS 被路由器挡住时靠它兜底。
    private var manualPeers: [String: DropPeerInfo] = [:]
    private var manualEndpoints: [String: NWEndpoint] = [:]
    private var discovered: [DropPeerInfo] = []
    /// hello 探测到的真实身份。浏览结果刷新时 TXT 仍然缺失，靠它避免名字被冲回占位。
    private var resolvedIdentities: [String: DropPeerInfo] = [:]
    /// 连过去取到的对端 IP。同名设备（都叫「iPhone」）只靠名字分不出来，地址才是唯一的。
    private var peerAddresses: [String: String] = [:]
    /// 占位身份（TXT 缺失）的候选需要连过去问一次 hello 才知道是 Mac 还是 iPhone。
    /// 记录探测时间，避免每次浏览结果刷新都重新拨一遍。
    private var identityProbedAt: [String: Date] = [:]
    private var identityProbeInFlight: Set<String> = []
    private let log = Logger(subsystem: "com.leogotocool.leodrop", category: "discovery")
    private var returnSessions: [String: UUID] = [:]
    private var activeReturns = Set<String>()
    private let localDeviceID: String
    private var localDeviceName: String
    /// 本机监听端口。每次请求都带上，对端才能反过来找到我们。
    public var localListenPort: UInt16?

    public init(localDeviceID: String, localDeviceName: String) {
        self.localDeviceID = localDeviceID
        self.localDeviceName = localDeviceName
    }

    /// 改了本机名字之后，后续的配对/推送就用新名字。
    public func updateLocalDeviceName(_ name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        localDeviceName = cleaned
        if browser != nil { refreshNearby() }
    }

    // MARK: 发现

    public func enableNearbyApproval(using responder: DropPresenceResponder) {
        proximity.responder = responder
    }

    public func refreshNearby() {
        nearbyPeers.removeAll()
        rebuildPeers()
        proximity.start(id: localDeviceID, name: localDeviceName, kind: "phone") { [weak self] peers in
            self?.nearbyPeers = peers
            self?.rebuildPeers()
        }
    }

    public func pauseNearby() {
        proximity.stop()
        nearbyPeers.removeAll()
        rebuildPeers()
    }

    public func start() {
        guard browser == nil else { return }
        refreshNearby()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: DropNetwork.tcp())
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isBrowsing = true
                    self.browseFailureCount = 0
                    self.browserRestartTask?.cancel()
                    self.browserRestartTask = nil
                    self.lastError = nil
                    self.log.notice("browser ready local=\(self.localDeviceID, privacy: .public)")
                case .failed(let error):
                    // 常见的两件事：从后台回来时 DNS-SD 守护进程把浏览句柄收掉了，
                    // 或者换了网络（Wi-Fi ↔ 蜂窝）。这类失败几十毫秒后重建就好，
                    // 以前直接写成 toast，用户会莫名其妙看到「搜索设备失败…」。
                    self.isBrowsing = false
                    self.log.error("browser failed: \(error.localizedDescription, privacy: .public)")
                    self.handleBrowserFailure(error)
                case .cancelled:
                    self.isBrowsing = false
                default:
                    break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor in
                guard let self, self.browser === browser else { return }
                self.log.notice("browse results=\(results.count, privacy: .public)")
                for result in results {
                    self.log.notice("candidate endpoint=\(String(describing: result.endpoint), privacy: .public) metadata=\(String(describing: result.metadata), privacy: .public)")
                }
                self.apply(results)
            }
        }
        browser.start(queue: .global(qos: .utility))
        self.browser = browser
    }

    /// 浏览句柄挂了就自己重建，指数退避 1s → 2s → 4s，最多 4 次。
    /// 连续失败才留一条诊断信息（设备页里以灰字提示），不再用 toast 打断用户。
    private func handleBrowserFailure(_ error: Error) {
        browseFailureCount += 1
        guard browseFailureCount <= 4 else {
            lastError = "搜索设备失败：\(error.localizedDescription)"
            return
        }
        browserRestartTask?.cancel()
        let delay = UInt64(1 << (browseFailureCount - 1)) * 1_000_000_000
        browserRestartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.log.notice("restarting browser attempt=\(self.browseFailureCount, privacy: .public)")
            self.teardownBrowser()
            self.start()
        }
    }

    /// 前后台切换用：iOS 挂起期间浏览句柄可能已经失效，回前台直接重建一次最稳。
    public func restartBrowsing() {
        browseFailureCount = 0
        browserRestartTask?.cancel()
        browserRestartTask = nil
        teardownBrowser()
        start()
    }

    private func teardownBrowser() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
        discovered = []
        endpoints.removeAll()
        rebuildPeers()
    }

    public func stop() {
        browseFailureCount = 0
        browserRestartTask?.cancel()
        browserRestartTask = nil
        pauseNearby()
        browser?.cancel()
        browser = nil
        isBrowsing = false
        discovered = []
        endpoints.removeAll()
        rebuildPeers()
    }

    private func apply(_ results: Set<NWBrowser.Result>) {
        var found: [DropPeerInfo] = []
        var map: [String: [NWEndpoint]] = [:]

        for result in results {
            guard case .service = result.endpoint else { continue }
            var deviceID: String?
            var displayName = "另一台设备"
            // TXT 缺失时不能猜类型：之前默认 "mac" 会把 iPhone 显示成 Mac。
            var kind = "unknown"
            var path = "~/LeoDrop"

            if case let .service(name, _, _, _) = result.endpoint {
                deviceID = DropBonjourName.fullDeviceID(from: name)
                if deviceID == nil, let legacy = DropBonjourName.legacyPrefix(from: name) {
                    deviceID = manualPeers.keys.first {
                        $0.replacingOccurrences(of: "-", with: "").hasPrefix(legacy)
                    }
                }
            }
            if case let .bonjour(txt) = result.metadata {
                if let value = txt["deviceID"] { deviceID = value }
                if let value = txt["name"] { displayName = value }
                if let value = txt["kind"] { kind = value }
                if let value = txt["path"] { path = value }
            }
            if let deviceID, let known = manualPeers[deviceID] ?? manualPeers.values.first(where: { $0.id == deviceID }) {
                if displayName == "另一台设备" { displayName = known.name }
                kind = known.kind
                path = known.rootPath
            }
            // TXT 这一轮没给到，就用之前 hello 问到的真实身份，别退回占位名。
            if let deviceID, let resolved = resolvedIdentities[deviceID] {
                if displayName == "另一台设备" { displayName = resolved.name }
                if kind == "unknown" { kind = resolved.kind }
                path = resolved.rootPath
            }

            // 自己广播的自己不认，否则会把文件推给自己。
            guard let deviceID, deviceID != localDeviceID else { continue }
            let routes = DropNetwork.routes(result)
            guard !routes.isEmpty else { continue }
            map[deviceID, default: []] += routes
            found.append(DropPeerInfo(id: deviceID, name: displayName, kind: kind, rootPath: path))
        }

        discovered = found
        // Bonjour 当场解析出来的地址比记住的旧 IP 可靠：对方换了网段/换了 Wi-Fi，
        // 记下的 host 就成了死地址，优先用它会永远连不上。
        endpoints = map
        rebuildPeers()
        probePeers()
    }

    /// iOS 26 的 NWBrowser 经常只给 `.service` 不给 TXT，候选就只剩占位名和未知类型。
    /// 对这些候选发一次 hello（协议里不需要配对即可应答），拿回真实的名字和类型。
    private func probePeers() {
        let now = Date()
        for peer in discovered {
            let needsIdentity = peer.name == "另一台设备" || peer.kind == "unknown"
            let needsAddress = peerAddresses[peer.id] == nil
            guard needsIdentity || needsAddress else { continue }
            guard !identityProbeInFlight.contains(peer.id) else { continue }
            if let last = identityProbedAt[peer.id], now.timeIntervalSince(last) < 60 { continue }
            identityProbeInFlight.insert(peer.id)
            identityProbedAt[peer.id] = now
            Task { [weak self] in
                guard let self else { return }
                await self.probeIdentity(of: peer)
                self.identityProbeInFlight.remove(peer.id)
            }
        }
    }

    /// 连一次拿两样东西：对端自报的地址（配对列表要认出是哪一台）和真实身份（TXT 没给到时）。
    private func probeIdentity(of peer: DropPeerInfo) async {
        guard let endpoint = endpoints[peer.id] else { return }
        let channel = FrameChannel(routes: endpoint)
        defer { channel.close() }
        do {
            try await channel.start(timeout: 3)
            try await channel.sendJSON(
                SyncRequest(
                    method: SyncMethod.hello.rawValue,
                    deviceID: localDeviceID,
                    deviceName: localDeviceName,
                    listenPort: localListenPort
                )
            )
            let response = try await channel.receiveJSON(SyncResponse.self)

            // 地址优先用对端自报的局域网 IPv4：这条连接可能落在 fe80:: 这类链路本地地址上，
            // 用户在自己机器的网络设置里根本对不上号。对端没报才退回连接地址。
            let reported = DropHostAddress.normalizedHost(response.address)
            let address = (reported?.isEmpty == false ? reported : nil)
                ?? Self.addressText(of: channel.remoteEndpoint)
            if let address, peerAddresses[peer.id] != address {
                peerAddresses[peer.id] = address
                rebuildPeers()
                log.notice("address resolved id=\(peer.id, privacy: .public) address=\(address, privacy: .public)")
            }

            // 应答身份必须对得上：模拟器里 127.0.0.1 可能连回自己或别的设备。
            guard response.ok, response.deviceID == peer.id else { return }
            let resolved = DropPeerInfo(
                id: peer.id,
                name: response.deviceName ?? peer.name,
                kind: response.kind ?? peer.kind,
                rootPath: response.rootPath ?? peer.rootPath,
                host: peerAddresses[peer.id] ?? peer.host,
                port: peer.port
            )
            resolvedIdentities[peer.id] = resolved
            if let index = discovered.firstIndex(where: { $0.id == peer.id }) {
                discovered[index] = resolved
                rebuildPeers()
                log.notice("identity resolved id=\(peer.id, privacy: .public) name=\(resolved.name, privacy: .public) kind=\(resolved.kind, privacy: .public)")
            }
        } catch {
            // 对方暂时不应答；60 秒后再试，不在 UI 上刷错误。
        }
    }

    /// 把 `NWEndpoint` 里的地址转成界面上能看的文本。IPv6 的 scope 后缀对用户没意义，去掉。
    static func addressText(of endpoint: NWEndpoint?) -> String? {
        guard case let .hostPort(host, _)? = endpoint else { return nil }
        let text: String
        switch host {
        case .ipv4(let address):
            text = "\(address)"
        case .ipv6(let address):
            text = "\(address)"
        case .name(let name, _):
            text = name
        @unknown default:
            return nil
        }
        return DropHostAddress.normalizedHost(text)
    }

    /// 发现层现在知道的地址（对端自报的 IPv4 优先）。界面拿它纠正旧的链路本地地址。
    public func knownAddress(for peerID: String) -> String? {
        if let address = peerAddresses[peerID] { return address }
        return peers.first { $0.id == peerID }?.host
    }

    /// 直接加一台知道地址的设备，不依赖 mDNS。
    public func addManualPeer(id: String, name: String, host: String, port: UInt16) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        manualEndpoints[id] = endpoint
        manualPeers[id] = DropPeerInfo(
            id: id, name: name, kind: "mac", rootPath: "~/LeoDrop", host: host, port: port
        )
        rebuildPeers()
    }

    public func removeManualPeer(id: String) {
        manualEndpoints[id] = nil
        manualPeers[id] = nil
        rebuildPeers()
    }

    private func rebuildPeers() {
        var merged = manualPeers
        merged.merge(nearbyPeers) { _, nearby in nearby }
        for peer in discovered {
            // 广播里没有地址，探测拿到的 IP 单独补上，界面才能认出是哪一台。
            if peer.host == nil, let address = peerAddresses[peer.id] {
                merged[peer.id] = DropPeerInfo(
                    id: peer.id, name: peer.name, kind: peer.kind,
                    rootPath: peer.rootPath, host: address, port: peer.port
                )
            } else {
                merged[peer.id] = peer
            }
        }
        // 自己广播的自己不认。
        merged[localDeviceID] = nil
        peers = merged.values.sorted { dropLocalizedLess($0.name, $1.name) }
    }

    private func routes(for id: String) -> [NWEndpoint]? {
        if let routes = endpoints[id] { return routes }
        let manual = manualEndpoints[id].map { [$0] }
        if nearbyPeers[id] != nil { return [DropNearbyDiscovery.route(id)] + (manual ?? []) }
        return manual
    }

    // MARK: 配对

    /// 不用配对码：连过去让对方弹框确认，用户点确认才算建立连接。
    public func requestPair(
        peerID: String
    ) async throws -> (deviceID: String, name: String, rootPath: String) {
        guard let endpoint = routes(for: peerID) else {
            throw DropActionError.transferFailed(DropText("这台设备已经不在附近了，重新扫一次"))
        }
        let channel = FrameChannel(routes: endpoint)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(
                method: SyncMethod.pairRequest.rawValue,
                deviceID: localDeviceID,
                deviceName: localDeviceName,
                listenPort: localListenPort
            )
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? "对方没有确认连接")
        }
        guard let deviceID = response.deviceID, !deviceID.isEmpty, deviceID != localDeviceID,
              peerID.hasPrefix("manual-") || peerID == deviceID else {
            throw DropActionError.transferFailed(DropText("对端没有回身份"))
        }
        return (deviceID, response.deviceName ?? "另一台设备", response.rootPath ?? "/LeoDrop")
    }

    /// 用配对码换信任。对端核验通过才会把本机写进白名单，之后才允许推文件。
    public func pair(
        peerID: String,
        code: String
    ) async throws -> (deviceID: String, name: String, rootPath: String) {
        guard let endpoint = routes(for: peerID) else {
            throw DropActionError.transferFailed(DropText("这台设备已经不在附近了，重新扫一次"))
        }
        let channel = FrameChannel(routes: endpoint)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(
                method: SyncMethod.pair.rawValue,
                text: code,
                deviceID: localDeviceID,
                deviceName: localDeviceName,
                listenPort: localListenPort
            )
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? "配对没成")
        }
        guard let deviceID = response.deviceID, !deviceID.isEmpty, deviceID != localDeviceID,
              peerID.hasPrefix("manual-") || peerID == deviceID else {
            throw DropActionError.transferFailed(DropText("对端没有回身份"))
        }
        return (deviceID, response.deviceName ?? "另一台设备", response.rootPath ?? "/LeoDrop")
    }

    private var announcing = Set<String>()

    // Only contact discovered LeoDrop services, never an arbitrary user-entered address.
    public func announceToNearbyMacs(excluding paired: Set<String>) {
        guard let port = localListenPort, port != 0 else { return }
        for peer in peers where peer.kind == "mac" && !paired.contains(peer.id)
            && !peer.id.hasPrefix("manual-") && peer.id != localDeviceID {
            guard announcing.insert(peer.id).inserted else { continue }
            Task { [weak self] in
                guard let self else { return }
                defer { self.announcing.remove(peer.id) }
                _ = await self.sendPresence(to: peer.id, expectedDeviceID: peer.id)
            }
        }
    }

    /// 轻量心跳：Mac 收到后会把本机标成在线；不拉清单，也不触发全量同步。
    /// 返回是否真的收到了「目标设备」的应答——只“发出去”不代表同一局域网。
    /// 找不到当前端点时，允许用配对时留下的 host/port 兜底。
    /// - Parameter expectedDeviceID: 期望的对端身份。模拟器里 127.0.0.1 可能连回自己，
    ///   或旧地址被别的设备占用；只有应答身份对得上才算在线。
    @discardableResult
    public func sendPresence(
        to peerID: String,
        host: String? = nil,
        port: UInt16? = nil,
        expectedDeviceID: String? = nil
    ) async -> Bool {
        var endpoint = routes(for: peerID)
        if endpoint == nil, let host, let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            endpoint = [.hostPort(host: NWEndpoint.Host(host), port: nwPort)]
        }
        guard let endpoint else { return false }

        let channel = FrameChannel(routes: endpoint)
        var transferred = false
        defer { if !transferred { channel.close() } }
        do {
            try await channel.start(timeout: 3)
            var request = SyncRequest(method: SyncMethod.presence.rawValue,
                                      deviceID: localDeviceID, deviceName: localDeviceName,
                                      listenPort: localListenPort)
            if expectedDeviceID == peerID, proximity.responder?.acceptsSender?(peerID) == true {
                if returnSessions[peerID] == nil {
                    returnSessions[peerID] = UUID()
                    DropTransferLog.write("presence offering paired return listener=\(localListenPort ?? 0)")
                }
                request.returnSession = returnSessions[peerID]
            }
            try await channel.sendJSON(request)
            let response = try await channel.receiveJSON(SyncResponse.self)
            guard response.ok, let responderID = response.deviceID,
                  responderID != localDeviceID,
                  expectedDeviceID == nil || responderID == expectedDeviceID else { return false }
            if response.returnReady == true, request.returnSession != nil,
               let receiver = proximity.responder, receiver.acceptsSender?(peerID) == true {
                transferred = true
                if activeReturns.insert(peerID).inserted { DropTransferLog.write("presence return ready") }
                receiver.receive(on: channel, from: peerID)
            } else if activeReturns.remove(peerID) != nil {
                DropTransferLog.write("presence return unavailable")
            }
            // 对端会在应答里报自己的局域网 IPv4；这条连接可能落在 fe80:: 上，拿它纠正设备卡地址。
            if let reported = DropHostAddress.normalizedHost(response.address),
               peerAddresses[peerID] != reported {
                peerAddresses[peerID] = reported
                rebuildPeers()
            }
            return true
        } catch {
            // 对方暂时不在线；下一轮心跳再试，不在 UI 上刷错误。
            return false
        }
    }

    // MARK: 消息

    /// 推一条消息。对端存下来就点头；重复推同一条不会变成两条（按 ID 去重）。
    public func pushMessage(id: String, text: String, sentAt: Date, to peerID: String) async throws {
        guard let endpoint = routes(for: peerID) else {
            DropSendAttempt.current?.cancel()
            throw DropActionError.transferFailed(DropText("对方不在线了"))
        }
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty else { return }
        let channel = FrameChannel(routes: endpoint, mode: .current)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(
                method: SyncMethod.pushMessage.rawValue,
                text: normalizedText,
                sentAt: sentAt,
                deviceID: localDeviceID,
                deviceName: localDeviceName,
                messageID: id,
                listenPort: localListenPort
            )
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? "对方没接收这条消息")
        }
    }

    /// 旧版 Mac 可能返回已确认送达的消息以及本机原文，接收端也检查一次。
    public func pullMessages(from peerID: String) async throws -> [DropMessage] {
        guard let endpoint = routes(for: peerID) else {
            DropSendAttempt.current?.cancel()
            throw DropActionError.transferFailed(DropText("对方不在线了"))
        }
        let channel = FrameChannel(routes: endpoint)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(method: SyncMethod.pullMessages.rawValue, deviceID: localDeviceID)
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? "拉不到消息")
        }
        let history = response.messages ?? []
        let pending = history.filter { $0.isAvailableForPull(by: localDeviceID) }
        if !history.isEmpty {
            DropTransferLog.write("pull received=\(history.count) eligible=\(pending.count)")
        }
        return pending
    }

    // MARK: 推送

    /// 把单个文件推到对端。对端会把它落进自己的接收根。
    public func push(
        fileAt url: URL,
        relativePath: String,
        to peerID: String,
        host: String? = nil,
        port: UInt16? = nil,
        onProgress: @MainActor @escaping (Double) -> Void
    ) async throws {
        var endpoint = routes(for: peerID)
        if endpoint == nil, let host, let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            endpoint = [.hostPort(host: NWEndpoint.Host(host), port: nwPort)]
        }
        guard let endpoint else {
            DropSendAttempt.current?.cancel()
            throw DropActionError.transferFailed(DropText("对方不在线了"))
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard size > 0 else {
            throw DropActionError.transferFailed(DropText("文件是空的"))
        }

        try await FrameChannel.checkFileAccess(routes: endpoint, sender: localDeviceID)
        let channel = FrameChannel(routes: endpoint, mode: .current)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(
                method: SyncMethod.pushFile.rawValue,
                path: relativePath,
                byteCount: size,
                deviceID: localDeviceID,
                deviceName: localDeviceName,
                listenPort: localListenPort
            )
        )

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw DropActionError.transferFailed(DropText("读不了这个文件"))
        }
        defer { try? handle.close() }

        var sent: Int64 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try await channel.send(chunk)
            sent += Int64(chunk.count)
            onProgress(min(1, Double(sent) / Double(size)))
        }

        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? "对方没接收")
        }
    }
}
