import Combine
import Foundation
import Network
import os

/// 局域网里发现到的一台设备（只有发现信息，不含信任关系）。
public struct PoolPeerInfo: Identifiable, Hashable, Sendable {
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
enum PoolBonjourName {
    static let prefix = "LeoPool-"

    static func make(deviceID: String) -> String {
        prefix + deviceID
    }

    /// 新格式返回完整 UUID；旧格式（8 位前缀）返回 nil，由调用方按已知设备匹配。
    static func fullDeviceID(from name: String) -> String? {
        guard name.hasPrefix(prefix) else { return nil }
        let suffix = String(name.dropFirst(prefix.count))
        // mDNS 重名冲突时实例名会变成 "LeoPool-<uuid> (2)"（转义为 \032）。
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
/// 也不替用户判断该发什么——那是上层的事。协议和 `PoolSyncEngine` 共用同一套帧。
@MainActor
public final class PoolPushClient: ObservableObject {
    public static let serviceType = "_leopool._tcp"

    @Published public private(set) var peers: [PoolPeerInfo] = []
    @Published public private(set) var isBrowsing = false
    @Published public private(set) var lastError: String?

    private var browser: NWBrowser?
    private var endpoints: [String: NWEndpoint] = [:]
    /// 手输地址或扫码得到的端点。mDNS 被路由器挡住时靠它兜底。
    private var manualPeers: [String: PoolPeerInfo] = [:]
    private var manualEndpoints: [String: NWEndpoint] = [:]
    private var discovered: [PoolPeerInfo] = []
    /// hello 探测到的真实身份。浏览结果刷新时 TXT 仍然缺失，靠它避免名字被冲回占位。
    private var resolvedIdentities: [String: PoolPeerInfo] = [:]
    /// 占位身份（TXT 缺失）的候选需要连过去问一次 hello 才知道是 Mac 还是 iPhone。
    /// 记录探测时间，避免每次浏览结果刷新都重新拨一遍。
    private var identityProbedAt: [String: Date] = [:]
    private var identityProbeInFlight: Set<String> = []
    private let log = Logger(subsystem: "com.leogotocool.leopool", category: "discovery")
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
    }

    // MARK: 发现

    public func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isBrowsing = true
                    self.log.notice("browser ready local=\(self.localDeviceID, privacy: .public)")
                case .failed(let error):
                    self.isBrowsing = false
                    self.lastError = "搜索设备失败：\(error.localizedDescription)"
                    self.log.error("browser failed: \(error.localizedDescription, privacy: .public)")
                case .cancelled:
                    self.isBrowsing = false
                default:
                    break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self else { return }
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

    public func stop() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
        discovered = []
        endpoints = manualEndpoints
        rebuildPeers()
    }

    private func apply(_ results: Set<NWBrowser.Result>) {
        var found: [PoolPeerInfo] = []
        var map: [String: NWEndpoint] = [:]

        for result in results {
            guard case .service = result.endpoint else { continue }
            var deviceID: String?
            var displayName = "另一台设备"
            // TXT 缺失时不能猜类型：之前默认 "mac" 会把 iPhone 显示成 Mac。
            var kind = "unknown"
            var path = "~/LeoPool"

            if case let .service(name, _, _, _) = result.endpoint {
                deviceID = PoolBonjourName.fullDeviceID(from: name)
                if deviceID == nil, let legacy = PoolBonjourName.legacyPrefix(from: name) {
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
            map[deviceID] = result.endpoint
            found.append(PoolPeerInfo(id: deviceID, name: displayName, kind: kind, rootPath: path))
        }

        discovered = found
        // Bonjour 当场解析出来的地址比记住的旧 IP 可靠：对方换了网段/换了 Wi-Fi，
        // 记下的 host 就成了死地址，优先用它会永远连不上。
        for (id, endpoint) in manualEndpoints where map[id] == nil { map[id] = endpoint }
        endpoints = map
        rebuildPeers()
        probePlaceholderIdentities()
    }

    /// iOS 26 的 NWBrowser 经常只给 `.service` 不给 TXT，候选就只剩占位名和未知类型。
    /// 对这些候选发一次 hello（协议里不需要配对即可应答），拿回真实的名字和类型。
    private func probePlaceholderIdentities() {
        let now = Date()
        for peer in discovered where peer.name == "另一台设备" || peer.kind == "unknown" {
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

    private func probeIdentity(of peer: PoolPeerInfo) async {
        guard let endpoint = endpoints[peer.id] else { return }
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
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
            // 应答身份必须对得上：模拟器里 127.0.0.1 可能连回自己或别的设备。
            guard response.ok, response.deviceID == peer.id else { return }
            let resolved = PoolPeerInfo(
                id: peer.id,
                name: response.deviceName ?? peer.name,
                kind: response.kind ?? peer.kind,
                rootPath: response.rootPath ?? peer.rootPath,
                host: peer.host,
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

    /// 直接加一台知道地址的设备，不依赖 mDNS。
    public func addManualPeer(id: String, name: String, host: String, port: UInt16) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        manualEndpoints[id] = endpoint
        manualPeers[id] = PoolPeerInfo(
            id: id, name: name, kind: "mac", rootPath: "~/LeoPool", host: host, port: port
        )
        endpoints[id] = endpoint
        rebuildPeers()
    }

    public func removeManualPeer(id: String) {
        manualEndpoints[id] = nil
        manualPeers[id] = nil
        endpoints[id] = nil
        rebuildPeers()
    }

    private func rebuildPeers() {
        var merged = Dictionary(uniqueKeysWithValues: manualPeers.map { ($0.key, $0.value) })
        for peer in discovered { merged[peer.id] = peer }
        // 自己广播的自己不认。
        merged[localDeviceID] = nil
        peers = merged.values.sorted { $0.name < $1.name }
    }

    // MARK: 配对

    /// 不用配对码：连过去让对方弹框确认，用户点确认才算建立连接。
    public func requestPair(
        peerID: String
    ) async throws -> (deviceID: String, name: String, rootPath: String) {
        guard let endpoint = endpoints[peerID] ?? manualEndpoints[peerID] else {
            throw PoolActionError.transferFailed("这台设备已经不在附近了，重新扫一次")
        }
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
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
            throw PoolActionError.transferFailed(response.error ?? "对方没有确认连接")
        }
        guard let deviceID = response.deviceID else {
            throw PoolActionError.transferFailed("对端没有回身份")
        }
        return (deviceID, response.deviceName ?? "另一台设备", response.rootPath ?? "/LeoPool")
    }

    /// 用配对码换信任。对端核验通过才会把本机写进白名单，之后才允许推文件。
    public func pair(
        peerID: String,
        code: String
    ) async throws -> (deviceID: String, name: String, rootPath: String) {
        guard let endpoint = endpoints[peerID] ?? manualEndpoints[peerID] else {
            throw PoolActionError.transferFailed("这台设备已经不在附近了，重新扫一次")
        }
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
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
            throw PoolActionError.transferFailed(response.error ?? "配对没成")
        }
        guard let deviceID = response.deviceID else {
            throw PoolActionError.transferFailed("对端没有回身份")
        }
        return (deviceID, response.deviceName ?? "另一台设备", response.rootPath ?? "/LeoPool")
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
        var endpoint = endpoints[peerID] ?? manualEndpoints[peerID]
        if endpoint == nil, let host, let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            endpoint = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
        }
        guard let endpoint else { return false }

        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
        defer { channel.close() }
        do {
            try await channel.start(timeout: 3)
            try await channel.sendJSON(
                SyncRequest(
                    method: SyncMethod.presence.rawValue,
                    deviceID: localDeviceID,
                    deviceName: localDeviceName,
                    listenPort: localListenPort
                )
            )
            let response = try await channel.receiveJSON(SyncResponse.self)
            guard response.ok, let responderID = response.deviceID else { return false }
            // 连回自己不算对端在线。
            guard responderID != localDeviceID else { return false }
            if let expectedDeviceID {
                return responderID == expectedDeviceID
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
        guard let endpoint = endpoints[peerID] ?? manualEndpoints[peerID] else {
            throw PoolActionError.transferFailed("对方不在线了")
        }
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty else { return }
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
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
            throw PoolActionError.transferFailed(response.error ?? "对方没接收这条消息")
        }
    }

    /// 拉对方的非本机消息。Mac 里的消息只有它自己能发，拉回来就能看到。
    public func pullMessages(from peerID: String) async throws -> [PoolMessage] {
        guard let endpoint = endpoints[peerID] ?? manualEndpoints[peerID] else {
            throw PoolActionError.transferFailed("对方不在线了")
        }
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(method: SyncMethod.pullMessages.rawValue, deviceID: localDeviceID)
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw PoolActionError.transferFailed(response.error ?? "拉不到消息")
        }
        return response.messages ?? []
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
        var endpoint = endpoints[peerID] ?? manualEndpoints[peerID]
        if endpoint == nil, let host, let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            endpoint = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
        }
        guard let endpoint else {
            throw PoolActionError.transferFailed("对方不在线了")
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard size > 0 else {
            throw PoolActionError.transferFailed("文件是空的")
        }

        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = FrameChannel(connection: connection)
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
            throw PoolActionError.transferFailed("读不了这个文件")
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
            throw PoolActionError.transferFailed(response.error ?? "对方没接收")
        }
    }
}
