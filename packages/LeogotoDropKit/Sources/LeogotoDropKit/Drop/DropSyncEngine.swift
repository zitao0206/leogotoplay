import Combine
import Foundation
import Network

// MARK: - 帧协议

/// 极简帧：4 字节大端长度 + JSON 载荷。
///
/// 传文件时连发两帧：先一帧声明 byteCount，再一帧原始字节。
/// 不引入 HTTP，是因为这里只需要「五条命令 + 一条流」，多一层协议只会多一处出错。
struct SyncRequest: Codable, Sendable {
    // Optional: older peers simply finish presence as usual.
    var returnSession: UUID?
    var transferID: UUID?
    var senderKind: String?
    var reuseFileChannel: Bool?
    var checkFileAccess: Bool?
    var method: String
    var path: String?
    var byteCount: Int64?
    var text: String?
    var sentAt: Date?
    var deviceID: String?
    var deviceName: String?
    var since: Date?
    /// 消息的原 ID：两端认同一条，重复拉取不会变成两条。
    var messageID: String?
    /// 发送方自己的监听端口。Mac 记下来，回推时不用再指望 mDNS。
    var listenPort: UInt16?

    init(method: String, path: String? = nil, byteCount: Int64? = nil, text: String? = nil,
         sentAt: Date? = nil, deviceID: String? = nil, deviceName: String? = nil, since: Date? = nil,
         messageID: String? = nil, listenPort: UInt16? = nil, senderKind: String? = nil) {
        self.transferID = DropSendAttempt.current?.traceID
        self.senderKind = senderKind
        self.method = method
        self.path = path
        self.byteCount = byteCount
        self.text = text
        self.sentAt = sentAt
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.since = since
        self.messageID = messageID
        self.listenPort = listenPort
    }
}

struct SyncResponse: Codable, Sendable {
    var returnReady: Bool?
    var reuseFileChannel: Bool?
    var fileAccess: DropFileAccess?
    var ok: Bool
    var error: String?
    var manifest: DropManifest?
    var byteCount: Int64?
    var digest: String?
    var messages: [DropMessage]?
    /// 应答方身份。扫描网段时靠这几个字段判断对面是不是 LeoDrop。
    var deviceID: String?
    var deviceName: String?
    var kind: String?
    var rootPath: String?
    /// 应答方自报的局域网 IPv4。连接可能落在 IPv6 链路本地地址上，
    /// 那个地址用户在自己机器的网络设置里对不上号。
    var address: String?
    var listenPort: UInt16?
}

public enum DropFileAccess: String, Codable, LocalizedError, Sendable {
    case revoked, unpaired

    public var errorDescription: String? {
        self == .revoked ? "对方已经解除与你的配对，无法发送" : "尚未配对，请先配对后再发送"
    }

    private static let key = "leodrop.revokedSenderIDs.v1"

    public static func record(_ id: String, revoked: Bool, defaults: UserDefaults = .standard) {
        var ids = Set(defaults.stringArray(forKey: key) ?? [])
        if revoked { ids.insert(id) } else { ids.remove(id) }
        defaults.set(Array(ids), forKey: key)
    }

    static func denial(for id: String, paired: Bool, defaults: UserDefaults = .standard) -> Self? {
        guard !paired else { return nil }
        return defaults.stringArray(forKey: key)?.contains(id) == true ? .revoked : .unpaired
    }
}

enum SyncMethod: String {
    case hello
    /// 轻量心跳：只换身份，不带清单，避免每几秒传一次文件列表。
    case presence
    case manifest
    case fetchFile
    case pushFile
    case pullMessages
    case pushMessage
    case pair
    /// 不用码的配对：对方弹框确认「某某想与你建立连接」，确认后才建立信任。
    case pairRequest
}

/// 所有候选连接的状态和超时都在同一个串行队列裁决。只给胜出的连接发送业务数据。
private final class RouteRace: @unchecked Sendable {
    private let queue = DispatchQueue(label: "LeoDrop.route")
    private var pending: [NWConnection]
    private var completion: CheckedContinuation<NWConnection, Error>?

    init(_ candidates: [NWConnection]) { pending = candidates }

    func run(timeout: TimeInterval, mode: DropTransferMode) async throws -> NWConnection {
        let attempt = DropSendAttempt.current
        let trace = attempt.map { String($0.traceID.uuidString.prefix(8)) }
        if let trace {
            DropTransferLog.write("tx \(trace) mode=\(mode.rawValue) routes=\(pending.map { DropTransferLog.route($0.endpoint) })")
        }
        guard !pending.isEmpty else { throw DropActionError.transferFailed(DropText("当前传输模式下没有可用路径")) }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                completion = continuation
                for candidate in pending {
                    candidate.stateUpdateHandler = { [self, weak candidate] state in
                        guard let candidate, completion != nil else { return }
                        if let trace {
                            let route = DropTransferLog.route(candidate.endpoint)
                            DropTransferLog.write("tx \(trace) \(route) \(state)")
                        }
                        switch state {
                        case .waiting(.posix(.ECONNREFUSED)) where attempt != nil:
                            reject(candidate, NWError.posix(.ECONNREFUSED))
                        case .ready:
                            if let trace {
                                DropTransferLog.write("tx \(trace) connected=\(DropTransferLog.route(candidate.currentPath?.remoteEndpoint))")
                            }
                            if !mode.permits(candidate.currentPath) {
                                reject(candidate, DropActionError.transferFailed(DropText("连接不符合当前传输模式")))
                            } else {
                                finish(.success(candidate), keeping: candidate)
                            }
                        case .failed(let error): reject(candidate, error)
                        case .cancelled: reject(candidate, CancellationError())
                        default: break
                        }
                    }
                    candidate.start(queue: queue)
                }
                queue.asyncAfter(deadline: .now() + timeout) { [weak self, weak attempt] in
                    guard let self, self.completion != nil else { return }
                    if let trace { DropTransferLog.write("tx \(trace) connect timeout") }
                    self.finish(.failure(DropActionError.transferFailed(DropText("对方没响应，连不上"))))
                    attempt?.cancel()
                }
            }
        }
    }

    private func reject(_ candidate: NWConnection, _ error: Error) {
        candidate.stateUpdateHandler = nil
        candidate.cancel()
        pending.removeAll { $0 === candidate }
        if pending.isEmpty { finish(.failure(error)) }
    }

    private func finish(_ result: Result<NWConnection, Error>, keeping winner: NWConnection? = nil) {
        for candidate in pending {
            candidate.stateUpdateHandler = nil
            if candidate !== winner { candidate.cancel() }
        }
        pending.removeAll()
        completion?.resume(with: result)
        completion = nil
    }
}

/// One queue attempt owns only its own probe and transfer connections.
/// Presence, pairing and incoming transfers run outside this task-local scope.
public final class DropSendAttempt: @unchecked Sendable {
    @TaskLocal public static var current: DropSendAttempt?
    let traceID = UUID()
    public let id: String
    public let deviceID: String
    private let lock = NSLock()
    private var connections: [NWConnection] = []
    private var stopped = false
    private let timer = DispatchSource.makeTimerSource()

    private let idleTimeout: TimeInterval

    public convenience init(id: String, deviceID: String) {
        self.init(id: id, deviceID: deviceID, idleTimeout: 20)
    }

    init(id: String, deviceID: String, idleTimeout: TimeInterval) {
        self.idleTimeout = idleTimeout
        self.id = id
        self.deviceID = deviceID
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            DropTransferLog.write("tx \(self.traceID.uuidString.prefix(8)) idle timeout")
            self.cancel()
        }
        timer.resume()
    }

    deinit { timer.cancel() }

    public enum QueueEvent: String { case offline, retry, removed, sent, failed }
    public func record(_ event: QueueEvent) {
        DropTransferLog.write("queue \(traceID.uuidString.prefix(8)) \(event.rawValue)")
    }

    public var interrupted: Bool { lock.withLock { stopped } }

    func track(_ candidates: [NWConnection], connecting: Bool = false) throws {
        try lock.withLock {
            guard !stopped else { throw CancellationError() }
            connections = candidates
            // RouteRace owns the connection deadline. Two 20s timers used to
            // race, replacing a useful failure with CancellationError.
            timer.schedule(deadline: connecting ? .distantFuture : .now() + idleTimeout)
        }
    }

    func didSend() {
        lock.withLock {
            if !stopped { timer.schedule(deadline: .now() + idleTimeout) }
        }
    }

    public func cancel() {
        let pending = lock.withLock { () -> [NWConnection] in
            stopped = true
            timer.cancel()
            defer { connections = [] }
            return connections
        }
        pending.forEach { $0.cancel() }
    }
}

/// 仅在 start 成功后收发数据。
final class FrameChannel {
    /// 单个帧的上限。命令与 JSON 帧都很小，文件内容帧是 1 MB 一块；
    /// 8 MB 留足余量，同时能在对端发来异常长度头时立刻断开，而不是把内存吃光。
    static let maxFrameBytes = 8 << 20
    /// 单个文件的上限。真正的大文件走流式落盘，但声明值本身也要有上限。
    static let maxFileBytes: Int64 = 8 << 30

    /// start 成功前是 nil；以前用隐式解包，start 之前误调 send 会直接崩进程。
    private var connection: NWConnection?
    private let candidates: [NWConnection]
    private var buffer = Data()

    private let mode: DropTransferMode
    // 接收、发现、配对和心跳不受本机发送偏好限制。
    init(connection: NWConnection) {
        mode = .smart
        candidates = [connection]
    }
    init(routes: [NWEndpoint], mode: DropTransferMode = .smart) {
        self.mode = mode
        candidates = DropNetwork.connections(routes, mode: mode)
    }

    static func checkFileAccess(routes: [NWEndpoint], sender: String) async throws {
        let probe = FrameChannel(routes: routes, mode: .current)
        defer { probe.close() }
        try await probe.start()
        _ = try await probe.probeFileAccess(sender: sender)
    }

    fileprivate func probeFileAccess(sender: String, target: String? = nil) async throws -> Bool {
        var request = SyncRequest(method: SyncMethod.hello.rawValue, deviceID: sender)
        request.checkFileAccess = true
        request.reuseFileChannel = target == nil ? nil : true
        try await sendJSON(request)
        let reply = try await receiveJSON(SyncResponse.self)
        if let target, reply.deviceID != target {
            throw DropActionError.transferFailed(DropText("设备地址已变化，请重新连接"))
        }
        if let denial = reply.fileAccess {
            if let attempt = DropSendAttempt.current {
                DropTransferLog.write("tx \(attempt.traceID.uuidString.prefix(8)) pairing \(denial.rawValue)")
            }
            throw denial
        }
        guard reply.ok else { throw DropActionError.transferFailed(reply.error ?? "无法确认接收状态") }
        return reply.reuseFileChannel == true
    }

    // 新版在验证过的连接上直接投递。旧版 iOS 在 hello 后关闭连接，仍需单独建连。
    static func openFileChannel(routes: [NWEndpoint], sender: String, target: String,
                                mode: DropTransferMode) async throws -> FrameChannel {
        let channel = FrameChannel(routes: routes, mode: mode)
        do {
            try await channel.start()
            if try await channel.probeFileAccess(sender: sender, target: target) { return channel }
        } catch {
            channel.close()
            throw error
        }
        channel.close()
        let legacy = FrameChannel(routes: routes, mode: mode)
        try await legacy.start()
        return legacy
    }

    // After a presence reply the outbox owns this channel. The listener must
    // neither read another frame nor close its connection in the meantime.
    var handedOff = false

    func trackDelivery() throws {
        try DropSendAttempt.current?.track(candidates)
    }

    var permitsLocalSend: Bool { DropTransferMode.current.permits(connection?.currentPath) }

    func start(timeout: TimeInterval = 20) async throws {
        let attempt = DropSendAttempt.current
        try attempt?.track(candidates, connecting: true)
        do {
            connection = try await RouteRace(candidates).run(timeout: timeout, mode: mode)
            attempt?.didSend()
        } catch {
            if error is NWError { attempt?.cancel() }
            throw error
        }
    }

    func close() {
        candidates.forEach { $0.cancel() }
    }

    /// 这条连进来的对方是从哪个地址来的。
    var remoteEndpoint: NWEndpoint? {
        connection?.currentPath?.remoteEndpoint
    }

    func send(_ payload: Data) async throws {
        guard payload.count <= Self.maxFrameBytes else {
            throw DropActionError.transferFailed(DropText("单帧数据过大，已中止传输"))
        }
        guard let connection else {
            throw DropActionError.transferFailed(DropText("连接尚未建立"))
        }
        var frame = Data()
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(payload)
        let attempt = DropSendAttempt.current
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error {
                    attempt?.cancel()
                    continuation.resume(throwing: error)
                } else {
                    attempt?.didSend()
                    continuation.resume()
                }
            })
        }
    }

    func sendJSON<T: Encodable>(_ value: T) async throws {
        try await send(try JSONEncoder.drop.encode(value))
    }

    func receiveFrame() async throws -> Data {
        while buffer.count < 4 {
            guard let chunk = try await receiveChunk() else {
                throw DropActionError.transferFailed(DropText("对端提前断开了连接"))
            }
            buffer.append(chunk)
        }
        let length = buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        // 长度头是对端自己写的，必须先设上限，否则一个 0xFFFFFFFF 就能把内存拖爆。
        guard length <= UInt32(Self.maxFrameBytes) else {
            throw DropActionError.transferFailed("数据帧长度异常（\(length) 字节），已断开连接")
        }
        while buffer.count < 4 + Int(length) {
            guard let chunk = try await receiveChunk() else {
                throw DropActionError.transferFailed(DropText("数据没传完"))
            }
            buffer.append(chunk)
        }
        let payload = buffer.subdata(in: 4..<(4 + Int(length)))
        buffer.removeSubrange(0..<(4 + Int(length)))
        return payload
    }

    func receiveJSON<T: Decodable>(_ type: T.Type) async throws -> T {
        let payload = try await receiveFrame()
        return try JSONDecoder.drop.decode(type, from: payload)
    }

    /// 直接读 N 个字节，用于接收文件内容。
    func receiveBytes(count: Int64) async throws -> Data {
        guard count >= 0, count <= Self.maxFileBytes else {
            throw DropActionError.transferFailed("文件大小超出上限（\(count) 字节）")
        }
        var result = Data()
        if !buffer.isEmpty {
            let take = min(Int64(buffer.count), count)
            result.append(buffer.prefix(Int(take)))
            buffer.removeSubrange(0..<Int(take))
        }
        while result.count < Int(count) {
            guard let chunk = try await receiveChunk() else {
                throw DropActionError.transferFailed(DropText("文件内容没传完"))
            }
            let need = Int(count) - result.count
            result.append(chunk.prefix(need))
            if chunk.count > need {
                buffer.append(chunk.dropFirst(need))
            }
        }
        return result
    }

    /// 分块发文件内容：每块一个帧。
    ///
    /// 早先这里直接 `send(data)` 却让对端按裸字节读，会把 4 字节长度头当成内容，
    /// 结果每个文件都错位 4 字节、尾部截断。内容和命令必须走同一套帧。
    func sendFileBytes(
        _ data: Data,
        chunkSize: Int = 1 << 20,
        onProgress: ((Double) -> Void)? = nil
    ) async throws {
        var offset = data.startIndex
        let total = max(data.count, 1)
        while offset < data.endIndex {
            let end = min(offset + chunkSize, data.endIndex)
            try await send(Data(data[offset..<end]))
            offset = end
            onProgress?(Double(offset - data.startIndex) / Double(total))
        }
    }

    /// 按声明的字节数收齐所有分块。
    func receiveFileBytes(count: Int64) async throws -> Data {
        guard count >= 0, count <= Self.maxFileBytes else {
            throw DropActionError.transferFailed("文件大小超出上限（\(count) 字节）")
        }
        let target = Int(count)
        var result = Data()
        if target == 0 { return result }
        while result.count < target {
            let frame = try await receiveFrame()
            if frame.isEmpty {
                throw DropActionError.transferFailed(DropText("文件内容没传完"))
            }
            result.append(frame)
        }
        return result
    }

    /// 把声明的字节数流式写到 `url`，整份文件不驻留内存。
    ///
    /// 之前的实现把每一帧 append 进 `Data` 再一次性写盘，收 1–2 GB 的视频会直接
    /// 把 iOS 的内存吃满被杀。这里改成边收边写，失败时由调用方删除半成品。
    func receiveFile(
        to url: URL,
        count: Int64,
        onProgress: ((Double) -> Void)? = nil
    ) async throws {
        guard count >= 0, count <= Self.maxFileBytes else {
            throw DropActionError.transferFailed("文件大小超出上限（\(count) 字节）")
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 先看磁盘余量，避免把对端的整份文件收一半才失败。
        if let available = try? url.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage,
           available < count {
            throw DropActionError.transferFailed(DropText("接收目录空间不足"))
        }
        guard fileManager.createFile(atPath: url.path, contents: nil) else {
            throw DropActionError.transferFailed(DropText("无法创建接收临时文件"))
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var written: Int64 = 0
        do {
            while written < count {
                let frame = try await receiveFrame()
                if frame.isEmpty {
                    throw DropActionError.transferFailed(DropText("文件内容没传完"))
                }
                let take = min(Int64(frame.count), count - written)
                try handle.write(contentsOf: frame.prefix(Int(take)))
                written += take
                // 对端多发的那几个字节属于下一帧，塞回缓冲区，别丢。
                if Int64(frame.count) > take {
                    buffer = Data(frame.suffix(Int(Int64(frame.count) - take))) + buffer
                }
                onProgress?(Double(written) / Double(max(count, 1)))
            }
            try handle.synchronize()
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
    }

    /// 从磁盘分块发送，避免整份文件读进内存。
    @discardableResult
    func sendFile(
        from url: URL,
        chunkSize: Int = 1 << 20,
        onProgress: ((Double) -> Void)? = nil
    ) async throws -> Int64 {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            throw DropActionError.fileMissing(url.lastPathComponent)
        }
        let total = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard total <= Self.maxFileBytes else {
            throw DropActionError.transferFailed("文件大小超出上限（\(total) 字节）")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var sent: Int64 = 0
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            try await send(chunk)
            sent += Int64(chunk.count)
            onProgress?(min(1, Double(sent) / Double(max(total, 1))))
        }
        return sent
    }

    private func receiveChunk() async throws -> Data? {
        guard let connection else {
            throw DropActionError.transferFailed(DropText("连接尚未建立"))
        }
        let attempt = DropSendAttempt.current
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                if error != nil || (data?.isEmpty ?? true) { attempt?.cancel() }
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// 一条等待用户确认的配对请求。两端共用。
public struct DropPairRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let deviceID: String
    public let deviceName: String
    public let kind: String
    public let rootPath: String

    public init(id: UUID = UUID(), deviceID: String, deviceName: String,
                kind: String = "phone", rootPath: String = "/LeoDrop") {
        self.id = id
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.kind = kind
        self.rootPath = rootPath
    }
}

// MARK: - 同步引擎

/// 局域网同步引擎。
///
/// 核心决定：**手动触发**。接收端点「同步」才开始传输，不静默轮询、不后台推送。
/// 一次点击拉所有来源的待取内容，部分成功优于整体失败。
@MainActor
public final class DropSyncEngine: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case syncing(String)
        case done(Date)
        case failed(String)

        public var isBusy: Bool {
            if case .syncing = self { return true }
            return false
        }
    }

    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var lastSummary: String?
    @Published public private(set) var isBroadcasting = false
    @Published public private(set) var listeningPort: UInt16?
    @Published public private(set) var errorMessage: String?

    /// 点同步前的可读原因。按钮置灰时直接显示这句。
    @Published public private(set) var blockingReason: String?

    /// 别的设备请求与这台建立连接，等用户点「确认 / 拒绝」。
    @Published public private(set) var pendingPairRequest: DropPairRequest?
    private var pairRequestContinuation: CheckedContinuation<Bool, Never>?

    private let library: DropLibrary
    private let messages: DropMessageStore
    private let serviceType = "_leodrop._tcp"

    private var listener: NWListener?
    /// 固定端口被占用时退到随机端口，避免和同机的模拟器/旧实例互相抢 59100。
    private var usingFallbackPort = false
    private let proximity = DropNearbyDiscovery()
    private var nearbyPeers: [String: DropPeerInfo] = [:]
    private var browser: NWBrowser?
    private var peers: [String: NWEndpoint] = [:]
    private var currentDeviceID: String = ""
    /// 扫网段扫到的设备。它们不在 Bonjour 结果里，不能被当成「消失了」。
    private var scannedDevices: Set<String> = []
    private var scanTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    /// Mac 也会向已配对的 iPhone 发心跳：iPhone 换了端口/重启后，
    /// 它反过来也能从 Mac 的这次连接里学到 Mac 当前的新端口。
    private var peerHeartbeatTask: Task<Void, Never>?
    /// 收到过心跳的设备 → 最后一次心跳时间。只对这类设备做快速离线判定，
    /// 不误伤还在用旧版、只靠 Bonjour 的客户端。
    // Link-local addresses are valid only with the original NWInterface.
    // Keep them in memory, never in the persistent/display host field.
    private var liveRoutes: [String: [NWEndpoint: Date]] = [:]
    private struct ReturnSession {
        let id: UUID
        var seen: Date
        var idle: FrameChannel?
    }
    private var returns: [String: ReturnSession] = [:]
    private var heartbeatSeen: [String: Date] = [:]
    // 服务端点随 Bonjour 快照更新，避免心跳和网段扫描用旧 IP 覆盖它。
    private var services: [String: [NWEndpoint]] = [:]
    @Published public private(set) var isScanning = false

    /// 附近能看见、但还没配对的设备。看见 ≠ 能连：配对才是许可。
    @Published public private(set) var nearbyDevices: [DropDevice] = []
    /// 局域网里扫到/看到的全部设备，含已配对的。设备页拿它列「局域网里的设备」，
    /// 已配对的标「已连接」，没配对的给个配对入口。
    @Published public private(set) var lanDevices: [DropDevice] = []
    /// 本机当前的配对码，别的设备拿它来换配对。
    @Published public private(set) var pairingCode: String = ""
    /// 这个码什么时候自动换。UI 用它写「还剩几天」。
    @Published public private(set) var pairingCodeExpiresAt: Date?
    private var browsedDevices: [String: DropDevice] = [:]
    private var announcements: [String: DropDevice] = [:]
    private var scannedDeviceMap: [String: DropDevice] = [:]
    private var pairingTimer: Task<Void, Never>?
    /// 自动投递的节流，别让浏览回调每跳一次就开一轮连接。
    private var lastAutoFlush: Date = .distantPast
    /// 文件自动补发的节流：同一台设备至少隔 5 秒再试，失败后下一轮心跳还能重来。
    private var lastAutoFileFlush: [String: Date] = [:]
    private var autoFileTask: Task<Void, Never>?

    public init(library: DropLibrary, messages: DropMessageStore) {
        self.library = library
        self.messages = messages
    }

    public var onlinePeerCount: Int {
        library.remoteDevices.filter(\.isOnline).count
    }

    /// 双端开机 + 同一局域网。不满足时按钮要置灰并写明原因。
    public func refreshBlockingReason() {
        if onlinePeerCount == 0 {
            blockingReason = "还没有设备在线。同步需要双端开机并在同一个局域网。"
        } else {
            blockingReason = nil
        }
    }

    // MARK: - 广播与发现

    public func start() {
        currentDeviceID = library.localDevice.id
        usingFallbackPort = false
        startListener()
        startBrowser()
        startPresenceMonitor()
        scheduleSubnetScan()
        // 联调时可以把码固定住，省得命令行里的码和界面上的对不上。
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-pairingCode"), index + 1 < args.count {
            pairingCode = args[index + 1]
        } else {
            loadPairingCode()
        }
    }

    public func stop() {
        pairingTimer?.cancel()
        scanTask?.cancel()
        presenceTask?.cancel()
        presenceTask = nil
        peerHeartbeatTask?.cancel()
        peerHeartbeatTask = nil
        autoFileTask?.cancel()
        autoFileTask = nil
        lastAutoFileFlush.removeAll()
        announcements.removeAll()
        for session in returns.values { session.idle?.close() }
        returns.removeAll()
        heartbeatSeen.removeAll()
        liveRoutes.removeAll()
        services.removeAll()
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        proximity.stop()
        nearbyPeers.removeAll()
        isBroadcasting = false
        listeningPort = nil
    }

    /// 改了本机名字之后重启一次广播，TXT 里的 name 才会换。
    public func restartBroadcasting() {
        refreshNearby()
        listener?.cancel()
        listener = nil
        isBroadcasting = false
        listeningPort = nil
        usingFallbackPort = false
        // 固定端口刚释放就重绑会撞上 TIME_WAIT，等一下再起。
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self?.startListener()
        }
    }

    /// 固定端口：手输过地址的设备下次还能找到这台机器。
    /// 被占用时退回随机端口，Bonjour 发现不受影响。
    public static let preferredPort: UInt16 = 59100

    func startListener(preferFixedPort: Bool = true) {
        do {
            let listener: NWListener
            if preferFixedPort,
               let port = NWEndpoint.Port(rawValue: Self.preferredPort),
               let fixed = try? NWListener(using: DropNetwork.tcp(), on: port) {
                listener = fixed
            } else {
                listener = try NWListener(using: DropNetwork.tcp())
            }
            var txt = NWTXTRecord()
            txt["deviceID"] = library.localDevice.id
            txt["name"] = library.localDevice.name
            txt["kind"] = "mac"
            txt["path"] = library.localDevice.rootPath

            // 实例名只做兜底称呼：真实名字走 TXT。带空格/中文的实例名
            // 在个别解析路径上会被转义搞坏，所以这里用一段稳定 ASCII。
            listener.service = NWListener.Service(
                name: DropBonjourName.make(deviceID: library.localDevice.id),
                type: serviceType,
                txtRecord: txt.data
            )

            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        self.isBroadcasting = true
                        self.listeningPort = listener.port?.rawValue
                        self.startPeerHeartbeat()
                    case .failed(let error):
                        self.isBroadcasting = false
                        self.listeningPort = nil
                        // 固定端口常被同机模拟器或上一个实例占住；自动退到随机端口，
                        // 否则这台机器会看起来“在线”，实际一个文件也收不到。
                        if preferFixedPort, !self.usingFallbackPort {
                            self.usingFallbackPort = true
                            self.listener?.cancel()
                            self.listener = nil
                            Task { [weak self] in
                                try? await Task.sleep(nanoseconds: 300_000_000)
                                self?.startListener(preferFixedPort: false)
                            }
                        } else {
                            self.errorMessage = DropText("无法广播本机：%@", error.localizedDescription)
                        }
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.accept(connection)
                }
            }

            listener.start(queue: .global(qos: .utility))
            self.listener = listener
        } catch {
            errorMessage = DropText("起不来监听端口：%@", error.localizedDescription)
        }
    }

    /// 只对真正发过心跳的设备做 15 秒超时判定；Bonjour 结果仍会随时把在线状态拉回来。
    private func startPresenceMonitor() {
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.expirePresenceHeartbeats()
                self.expireAnnouncements()
            }
        }
    }

    /// Mac 侧也主动向已配对的 iPhone 发一次 presence。
    /// iPhone 收到后会把 Mac 的 host/端口更新成这次连接的真实来源，
    /// 于是 Mac 重启换端口、或 mDNS 结果过期时，两边仍能自动重新连上。
    private func startPeerHeartbeat() {
        guard peerHeartbeatTask == nil else { return }
        peerHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.listeningPort != nil {
                    let targets = self.library.remoteDevices.filter {
                        !$0.isLocal && self.library.isPaired($0.id)
                    }
                    for device in targets {
                        if Task.isCancelled { return }
                        _ = await self.sendPeerPresence(to: device.id)
                    }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func sendPeerPresence(to deviceID: String) async -> Bool {
        guard let device = library.remoteDevices.first(where: { $0.id == deviceID }),
              let endpoint = endpoint(for: device) else { return false }
        let channel = FrameChannel(routes: endpoint)
        do {
            try await channel.start(timeout: 5)
            defer { channel.close() }
            try await channel.sendJSON(
                SyncRequest(
                    method: SyncMethod.presence.rawValue,
                    deviceID: library.localDevice.id,
                    deviceName: library.localDevice.name,
                    listenPort: listeningPort, senderKind: "mac"
                )
            )
            let response = try await channel.receiveJSON(SyncResponse.self)
            guard response.ok, response.deviceID == deviceID, library.isPaired(deviceID) else { return false }
            if case let .hostPort(host, _)? = channel.remoteEndpoint {
                library.noteContact(deviceID: deviceID, host: String(describing: host), port: response.listenPort)
            }
            return true
        } catch {
            channel.close()
            return false
        }
    }

    private func expirePresenceHeartbeats() {
        let now = Date()
        let expired = heartbeatSeen
            .filter { now.timeIntervalSince($0.value) > 15 }
            .map(\.key)
        guard !expired.isEmpty else { return }

        for id in expired {
            returns.removeValue(forKey: id)?.idle?.close()
            heartbeatSeen[id] = nil
            liveRoutes[id] = nil
            guard library.isPaired(id),
                  let index = library.remoteDevices.firstIndex(where: { $0.id == id }),
                  library.remoteDevices[index].isOnline else { continue }
            var device = library.remoteDevices[index]
            device.isOnline = false
            library.updateRemoteDevice(device)
        }
        refreshBlockingReason()
    }

    @Published public private(set) var discoveryError: String?

    public func refreshNearby() {
        nearbyPeers.removeAll()
        proximity.start(id: library.localDevice.id, name: library.localDevice.name, kind: "mac") { [weak self] peers in
            self?.nearbyPeers = peers
            self?.rebuildNearby()
        }
        rebuildNearby()
    }

    private func startBrowser() {
        refreshNearby()
        browser?.cancel()
        discoveryError = nil
        let parameters = DropNetwork.tcp()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: parameters)

        browser.stateUpdateHandler = { [weak self, weak browser] state in
            Task { @MainActor in
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready:
                    self.discoveryError = nil
                case .waiting(let error), .failed(let error):
                    self.discoveryError = DropText("找不到局域网里的其他设备：%@", error.localizedDescription)
                default: break
                }
            }
        }

        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor in
                guard let browser, self?.browser === browser else { return }
                self?.handleBrowseResults(results)
            }
        }

        self.browser = browser
        browser.start(queue: .global(qos: .utility))
    }

    // MARK: - 网段扫描

    /// mDNS 被路由器挡住时的兜底：按固定端口挨个敲门，回话的才算一台。
    public func rescanSubnet() {
        startBrowser()
        // 已有扫描仍在进行时复用结果，避免取消后新任务又被 isScanning 拦截。
        guard !isScanning else { return }
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            await self?.scanSubnet()
        }
    }

    /// 开张后试几轮，发现到东西就停手，避免一直扫。
    private func scheduleSubnetScan() {
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            for attempt in 0..<3 {
                if attempt > 0 {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                }
                guard !Task.isCancelled, let self else { return }
                await self.scanSubnet()
                if !self.scannedDevices.isEmpty { return }
            }
        }
    }

    private func scanSubnet() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let found = await DropSubnetScanner.scan(
            port: DropSyncEngine.preferredPort,
            localDeviceID: currentDeviceID
        )
        guard !Task.isCancelled else { return }

        for item in found {
            guard item.deviceID != currentDeviceID else { continue }
            let paired = library.isPaired(item.deviceID)
            if paired, let port = NWEndpoint.Port(rawValue: item.port) {
                peers[item.deviceID] = .hostPort(host: NWEndpoint.Host(item.host), port: port)
                scannedDevices.insert(item.deviceID)
            }
            scannedDeviceMap[item.deviceID] = DropDevice(
                id: item.deviceID,
                name: item.name,
                kind: DropDevice.Kind(rawValue: item.kind) ?? .mac,
                rootPath: item.rootPath,
                isLocal: false,
                isOnline: true,
                lastSeenAt: Date(),
                lastKnownHost: item.host,
                lastKnownPort: item.port
            )
        }
        rebuildNearby()
    }

    // MARK: - 配对码

    private static let pairingCodeKey = "leodrop.pairing.code.v1"
    private static let pairingCodeIssuedKey = "leodrop.pairing.code.issuedAt.v1"

    /// 配对码只有 6 位，一百万种组合。不加节流的话，局域网里任何人都能慢慢试出来。
    /// 连续错 5 次就锁一分钟，成功一次清零。
    private var pairFailures = 0
    private var pairBlockedUntil: Date?

    public static let pairingCodeLifetime: TimeInterval = 24 * 60 * 60

    public func loadPairingCode() {
        let defaults = UserDefaults.standard
        let now = Date()
        if let cached = defaults.string(forKey: Self.pairingCodeKey),
           cached.count == 6,
           let issued = defaults.object(forKey: Self.pairingCodeIssuedKey) as? Date,
           issued <= now, now.timeIntervalSince(issued) < Self.pairingCodeLifetime {
            pairingCode = cached
            pairingCodeExpiresAt = issued.addingTimeInterval(Self.pairingCodeLifetime)
        } else {
            issuePairingCode(at: now)
        }
        scheduleCodeRenewal()
    }

    /// 手动换一个：立刻作废旧码，有效期重新计算 24 小时。
    public func rotatePairingCode() {
        issuePairingCode(at: Date())
        scheduleCodeRenewal()
    }

    /// 还剩几天自动换，给界面写文案用。
    public var pairingCodeDaysLeft: Int {
        guard let expires = pairingCodeExpiresAt else { return 1 }
        let seconds = expires.timeIntervalSinceNow
        guard seconds > 0 else { return 0 }
        return max(1, Int(ceil(seconds / (24 * 60 * 60))))
    }

    private func issuePairingCode(at date: Date) {
        pairingCode = String(format: "%06d", Int.random(in: 0...999_999))
        pairingCodeExpiresAt = date.addingTimeInterval(Self.pairingCodeLifetime)
        let defaults = UserDefaults.standard
        defaults.set(pairingCode, forKey: Self.pairingCodeKey)
        defaults.set(date, forKey: Self.pairingCodeIssuedKey)
    }

    /// 到期自己换号，不用用户重启。
    private func scheduleCodeRenewal() {
        pairingTimer?.cancel()
        pairingTimer = Task { [weak self] in
            while !Task.isCancelled {
                let expires = await MainActor.run { self?.pairingCodeExpiresAt }
                let target = expires ?? Date().addingTimeInterval(Self.pairingCodeLifetime)
                let seconds = max(0.1, target.timeIntervalSinceNow)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.loadPairingCode() }
            }
        }
    }

    public func unpair(id: String) {
        library.unpair(id: id)
        rebuildNearby()
    }

    public func requestPairNearby(id: String, code: String? = nil) async throws -> (deviceID: String, name: String, rootPath: String) {
        guard let candidate = (lanDevices + nearbyDevices + library.remoteDevices).first(where: { $0.id == id }),
              candidate.id != library.localDevice.id else {
            throw DropActionError.transferFailed("这台设备已经不在附近了，重新扫一次")
        }
        if code == nil, let peer = try await proximity.requestApproval(id: id) {
            var device = candidate
            device.name = peer.name
            device.isOnline = true
            device.lastSeenAt = Date()
            library.pair(device)
            library.rememberName(peer.name, for: id)
            rebuildNearby()
            refreshBlockingReason()
            return (id, peer.name, peer.rootPath)
        }
        guard let routes = endpoint(for: candidate) else {
            throw DropActionError.transferFailed("这台设备已经不在附近了，重新扫一次")
        }
        let channel = FrameChannel(routes: routes, mode: .smart)
        try await channel.start()
        defer { channel.close() }

        try await channel.sendJSON(
            SyncRequest(
                method: code == nil ? SyncMethod.pairRequest.rawValue : SyncMethod.pair.rawValue,
                text: code,
                deviceID: library.localDevice.id,
                deviceName: library.localDevice.name,
                listenPort: listeningPort, senderKind: "mac"
            )
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? "对方没有确认连接")
        }
        guard let deviceID = response.deviceID, deviceID == id else {
            throw DropActionError.transferFailed(DropText("对端没有回身份"))
        }
        var host = candidate.lastKnownHost
        if case let .hostPort(remote, _)? = channel.remoteEndpoint { host = DropHostAddress.normalizedHost(String(describing: remote)) }
        let device = DropDevice(
            id: deviceID,
            name: response.deviceName ?? DropText("另一台设备"),
            kind: DropDevice.Kind(rawValue: response.kind ?? "") ?? .phone,
            rootPath: response.rootPath ?? "/LeoDrop",
            isLocal: false,
            isOnline: true,
            lastSeenAt: Date(), lastKnownHost: host, lastKnownPort: response.listenPort ?? candidate.lastKnownPort
        )
        library.pair(device)
        if let reported = response.deviceName { library.rememberName(reported, for: deviceID) }
        nearbyDevices.removeAll { $0.id == deviceID }
        rebuildNearby()
        refreshBlockingReason()
        return (deviceID, device.name, device.rootPath)
    }

    /// 用户点了确认或拒绝。
    public func resolvePendingPairRequest(accept: Bool) {
        guard let continuation = pairRequestContinuation else { return }
        pairRequestContinuation = nil
        pendingPairRequest = nil
        continuation.resume(returning: accept)
    }

    /// 弹框等用户决定，超时按拒绝处理，免得对方一直挂着。
    private func waitForPairDecision(_ request: DropPairRequest, timeout: TimeInterval = 45) async -> Bool {
        guard pairRequestContinuation == nil else { return false }
        pendingPairRequest = request
        let accepted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            pairRequestContinuation = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard self.pendingPairRequest?.id == request.id, self.pairRequestContinuation != nil else { return }
                self.pairRequestContinuation = nil
                self.pendingPairRequest = nil
                continuation.resume(returning: false)
            }
        }
        return accepted
    }

    /// 把「浏览器看到的」和「扫网段敲到的」合成一张附近列表；已配对的更新在线状态。
    // Inbound discovery is an expiring hint, never a paired device or a trusted file route.
    func expireAnnouncements(now: Date = Date()) {
        let oldCount = announcements.count
        announcements = announcements.filter {
            now.timeIntervalSince($0.value.lastSeenAt ?? .distantPast) < 20
        }
        if announcements.count != oldCount { rebuildNearby() }
    }

    private func rebuildNearby() {
        var all: [String: DropDevice] = [:]
        for (id, device) in browsedDevices { all[id] = device }
        for (id, device) in scannedDeviceMap {
            if all[id] == nil { all[id] = device }
            else if all[id]?.lastKnownHost == nil {
                all[id]?.lastKnownHost = device.lastKnownHost
                all[id]?.lastKnownPort = device.lastKnownPort
            }
        }
        for (id, device) in announcements where !library.isPaired(id) && browsedDevices[id] == nil {
            all[id] = device
        }
        for (id, peer) in nearbyPeers where all[id] == nil {
            all[id] = DropDevice(id: id, name: peer.name, kind: DropDevice.Kind(rawValue: peer.kind) ?? .phone,
                                 rootPath: peer.rootPath, isLocal: false, isOnline: true, lastSeenAt: Date())
        }
        for id in Array(all.keys) { all[id]?.localName = DropLibrary.alias(for: id) }
        // mDNS 拿不到 TXT 时会先叫「另一台设备」；配对记录里有真名就用真名，
        // 否则刚连上的设备会一直显示占位名。
        for device in library.remoteDevices where !device.isLocal {
            guard var existing = all[device.id] else { continue }
            if isUnknownDeviceName(existing.name) {
                existing.name = device.name
                all[device.id] = existing
            }
        }

        let now = Date()
        // 十分钟内见过的都留着：扫一次网段不容易，不该两分钟就从列表里消失。
        var fresh = all.values.filter { device in
            guard browsedDevices[device.id] == nil, let last = device.lastSeenAt else { return true }
            return now.timeIntervalSince(last) < 600
        }
        // 组播/扫网段都不通时，只要对方敲过门（noteContact 已标在线），
        // 也把它算进局域网清单，界面上就不会一片空白。
        for device in library.remoteDevices where !device.isLocal && device.isOnline {
            if !fresh.contains(where: { $0.id == device.id }) {
                fresh.append(device)
            }
        }
        nearbyDevices = fresh
            .filter { !library.isPaired($0.id) }
            .sorted { dropLocalizedLess($0.name, $1.name) }

        // 局域网清单要「全」：本轮扫到/浏览到的，加上已经配对过的（哪怕这次没露面，
        // 也按离线列出来），这样列表不会因为对方切后台就凭空少一台。
        var lan = fresh
        for device in library.remoteDevices where !device.isLocal {
            if !lan.contains(where: { $0.id == device.id }) {
                lan.append(device)
            }
        }
        lanDevices = lan.sorted { left, right in
            let leftPaired = library.isPaired(left.id)
            let rightPaired = library.isPaired(right.id)
            if leftPaired != rightPaired { return leftPaired }
            if left.isOnline != right.isOnline { return left.isOnline }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }

        for (id, device) in all where library.isPaired(id) {
            var fresh = device
            fresh.isOnline = true
            fresh.lastSeenAt = now
            library.updateRemoteDevice(fresh)
        }

        for index in library.remoteDevices.indices where !library.remoteDevices[index].isLocal {
            let id = library.remoteDevices[index].id
            if all[id] == nil {
                guard let last = library.remoteDevices[index].lastSeenAt,
                      now.timeIntervalSince(last) > 120 else { continue }
                var offline = library.remoteDevices[index]
                offline.isOnline = false
                library.updateRemoteDevice(offline)
            }
        }
        refreshBlockingReason()

        // 配对过、又同时在线的设备：消息和文件都自己补发，不用等用户点同步。
        if library.remoteDevices.contains(where: { !$0.isLocal && $0.isOnline }) {
            autoFlushMessages()
            autoFlushFiles()
        }
    }

    /// 设备上线/心跳到达后，把它缺失的 Share 文件补发一次。
    /// 不依赖用户点「同步」，也不依赖导入时对端刚好在线。
    private func autoFlushFiles() {
        guard autoFileTask == nil, !phase.isBusy else { return }
        let now = Date()
        var work: [(String, [String])] = []

        for device in library.remoteDevices where !device.isLocal && device.isOnline && library.isPaired(device.id) {
            guard endpoint(for: device) != nil else { continue }
            if let last = lastAutoFileFlush[device.id], now.timeIntervalSince(last) < 5 { continue }
            let existing = Set(library.files.map(\.relativePath))
            let paths = library.pendingDeliveries(to: device.id).filter {
                existing.contains($0) && !library.isDelivered($0, to: device.id)
            }
            guard !paths.isEmpty else { continue }
            lastAutoFileFlush[device.id] = now
            work.append((device.id, paths))
        }
        guard !work.isEmpty else { return }

        autoFileTask = Task { [weak self] in
            guard let self else { return }
            defer { self.autoFileTask = nil }
            for (deviceID, paths) in work {
                if Task.isCancelled { return }
                while self.phase.isBusy {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                }
                await self.pushFiles(paths, to: deviceID)
            }
        }
    }

    /// 同一台设备上线后最多每 15 秒补发一次，且不打断正在进行的同步。
    private func autoFlushMessages() {
        let now = Date()
        guard now.timeIntervalSince(lastAutoFlush) > 15, !phase.isBusy else { return }
        lastAutoFlush = now
        Task { [weak self] in
            await self?.flushMessages()
        }
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        services.removeAll()
        var browsed: [String: DropDevice] = [:]

        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            var deviceID = DropBonjourName.fullDeviceID(from: name)
            var displayName = DropText("另一台设备")
            var kind = "mac"
            var path = "/LeoDrop"

            if deviceID == nil, let legacy = DropBonjourName.legacyPrefix(from: name) {
                deviceID = library.remoteDevices.first {
                    $0.id.replacingOccurrences(of: "-", with: "").hasPrefix(legacy)
                }?.id ?? library.pairedDeviceIDs.first {
                    $0.replacingOccurrences(of: "-", with: "").hasPrefix(legacy)
                }
            }
            if case let .bonjour(txt) = result.metadata {
                if let value = txt["deviceID"] { deviceID = value }
                if let value = txt["name"] { displayName = value }
                if let value = txt["kind"] { kind = value }
                if let value = txt["path"] { path = value }
            }
            if let deviceID, let known = library.remoteDevices.first(where: { $0.id == deviceID }) {
                if isUnknownDeviceName(displayName) { displayName = known.name }
                kind = known.kind.rawValue
                path = known.rootPath
            }

            guard let deviceID, deviceID != currentDeviceID else { continue }
            let routes = DropNetwork.routes(result)
            guard !routes.isEmpty else { continue }
            services[deviceID, default: []] += routes
            browsed[deviceID] = DropDevice(
                id: deviceID,
                name: displayName,
                kind: DropDevice.Kind(rawValue: kind) ?? .mac,
                rootPath: path,
                isLocal: false,
                isOnline: true,
                lastSeenAt: Date()
            )
        }

        browsedDevices = browsed
        rebuildNearby()
    }

    // MARK: - 服务端

    private func accept(_ connection: NWConnection) {
        let channel = FrameChannel(connection: connection)
        Task {
            do {
                try await channel.start()
                try await serve(channel)
            } catch {
                // 单条连接失败不影响别的设备。
            }
            if !channel.handedOff { channel.close() }
        }
    }

    private func serve(_ channel: FrameChannel) async throws {
        while true {
            let payload: Data
            do {
                payload = try await channel.receiveFrame()
            } catch {
                return
            }
            guard let request = try? JSONDecoder.drop.decode(SyncRequest.self, from: payload) else {
                try? await channel.sendJSON(SyncResponse(ok: false, error: "看不懂这条请求"))
                continue
            }

            // 发现和配对可以公开，文件与消息只允许已配对设备访问。
            switch SyncMethod(rawValue: request.method) {
            case .manifest, .fetchFile, .pullMessages, .pushMessage:
                guard let sender = request.deviceID, library.isPaired(sender) else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "请先配对"))
                    return
                }
            default: break
            }

            // 远端主动拉取时，本机仍是内容发送方。禁止通过反向请求绕开本机设置。
            switch SyncMethod(rawValue: request.method) {
            case .manifest, .fetchFile, .pullMessages:
                guard channel.permitsLocalSend else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "当前路径不符合发送端设置"))
                    continue
                }
            default: break
            }

            var contactHost: String?
            if case let .hostPort(host, _)? = channel.remoteEndpoint { contactHost = DropHostAddress.normalizedHost(String(describing: host)) }
            // 谁来敲过门，就顺手记下它的地址和监听端口，回推不用再等 mDNS。
            if let sender = request.deviceID, !sender.isEmpty, sender != library.localDevice.id {
                var host: String?
                if case let .hostPort(remoteHost, _)? = channel.remoteEndpoint {
                    host = DropHostAddress.normalizedHost("\(remoteHost)")
                }
                if !library.isPaired(sender), let host, let port = request.listenPort, port > 0,
                   let name = request.deviceName, !name.isEmpty,
                   request.method == SyncMethod.presence.rawValue ||
                   (request.method == SyncMethod.hello.rawValue && request.checkFileAccess != true) {
                    let previous = announcements[sender]
                    if previous != nil || announcements.count < 128 {
                        announcements[sender] = DropDevice(
                            id: sender, name: name, kind: request.senderKind == "mac" ? .mac : .phone,
                            rootPath: "/LeoDrop", isLocal: false, isOnline: true,
                            lastSeenAt: Date(), lastKnownHost: host, lastKnownPort: port
                        )
                        if previous?.lastKnownHost != host || previous?.lastKnownPort != port || previous?.name != name {
                            rebuildNearby()
                        }
                    }
                }
                library.noteContact(deviceID: sender, host: host, port: request.listenPort)
                if request.method == SyncMethod.presence.rawValue, library.isPaired(sender) {
                    let now = Date()
                    heartbeatSeen[sender] = now
                    if case let .hostPort(remote, _)? = channel.remoteEndpoint,
                       let port = request.listenPort, port > 0,
                       let listen = NWEndpoint.Port(rawValue: port) {
                        let route = NWEndpoint.hostPort(host: remote, port: listen)
                        var live = (liveRoutes[sender] ?? [:]).filter { entry in
                            guard case let .hostPort(_, oldPort) = entry.key else { return false }
                            return oldPort == listen && now.timeIntervalSince(entry.value) < 25
                        }
                        if live[route] == nil {
                            DropTransferLog.write("presence paired route=\(DropTransferLog.route(route))")
                        }
                        live[route] = now
                        liveRoutes[sender] = live
                    } else {
                        liveRoutes[sender] = nil
                        DropTransferLog.write("presence no listener or remote endpoint")
                    }
                }
                // 对方主动连进来时，remoteHost 只是它连过来的出口地址（模拟器里常是
                // 127.0.0.1），不能当成它监听的地址。已经有 Bonjour 端点就保留，
                // 只有完全没发现过时才用这次接触兜底。
                if peers[sender] == nil,
                   let host, let port = request.listenPort,
                   let endpointPort = NWEndpoint.Port(rawValue: port) {
                    peers[sender] = .hostPort(host: NWEndpoint.Host(host), port: endpointPort)
                }
                rebuildNearby()
            }

            switch SyncMethod(rawValue: request.method) {
            case .hello:
                var response = SyncResponse(ok: true)
                if request.checkFileAccess == true, let id = request.deviceID {
                    response.fileAccess = DropFileAccess.denial(for: id, paired: library.isPaired(id))
                    response.ok = response.fileAccess == nil
                    response.reuseFileChannel = request.reuseFileChannel
                }
                response.deviceID = library.localDevice.id
                response.deviceName = library.localDevice.name
                response.kind = "mac"
                response.rootPath = library.localDevice.rootPath
                response.address = DropHostAddress.primaryIPv4()
                try await channel.sendJSON(response)

            case .presence:
                var response = SyncResponse(ok: true)
                response.deviceID = library.localDevice.id
                response.deviceName = library.localDevice.name
                response.kind = "mac"
                response.rootPath = library.localDevice.rootPath
                response.address = DropHostAddress.primaryIPv4()
                response.listenPort = listeningPort
                if let id = request.deviceID, let token = request.returnSession,
                   library.isPaired(id), DropTransferMode.current == .smart,
                   channel.permitsLocalSend {
                    let now = Date()
                    // Bind to the previously observed paired phone session. Do not
                    // let an unrelated connection replace a live return route.
                    if let prior = returns[id], prior.id == token,
                       now.timeIntervalSince(prior.seen) < 25 {
                        response.returnReady = true
                        try await channel.sendJSON(response)
                        guard library.isPaired(id), returns[id]?.id == token else { return }
                        returns[id]?.idle?.close()
                        returns[id] = ReturnSession(id: token, seen: now, idle: channel)
                        channel.handedOff = true
                        Task { [weak self, weak channel] in
                            try? await Task.sleep(nanoseconds: 13_000_000_000)
                            guard let self, let channel, self.returns[id]?.idle === channel else { return }
                            self.returns[id]?.idle = nil
                            channel.close()
                        }
                        return
                    }
                    if returns[id].map({ now.timeIntervalSince($0.seen) >= 25 }) ?? true {
                        returns[id]?.idle?.close()
                        returns[id] = ReturnSession(id: token, seen: now, idle: nil)
                        DropTransferLog.write("presence paired return session registered")
                    }
                }
                try await channel.sendJSON(response)

            case .pair:
                guard let deviceID = request.deviceID, !deviceID.isEmpty, deviceID != library.localDevice.id else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "缺设备身份"))
                    continue
                }
                if let blocked = pairBlockedUntil, blocked > Date() {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "配对码试错次数太多，请稍后再试"))
                    continue
                }
                if let expiry = pairingCodeExpiresAt, expiry <= Date() { loadPairingCode() }
                guard !pairingCode.isEmpty, let code = request.text, code == pairingCode else {
                    pairFailures += 1
                    if pairFailures >= 5 {
                        pairFailures = 0
                        pairBlockedUntil = Date().addingTimeInterval(60)
                        try await channel.sendJSON(SyncResponse(ok: false, error: "配对码试错次数太多，请稍后再试"))
                        continue
                    }
                    try await channel.sendJSON(SyncResponse(ok: false, error: "配对码不对，或者已经过期"))
                    continue
                }
                pairFailures = 0
                pairBlockedUntil = nil
                library.pair(
                    DropDevice(
                        id: deviceID,
                        name: request.deviceName ?? DropText("另一台设备"),
                        kind: request.senderKind == "mac" ? .mac : .phone,
                        rootPath: request.path ?? "/LeoDrop",
                        isLocal: false,
                        isOnline: true,
                        lastSeenAt: Date(), lastKnownHost: contactHost, lastKnownPort: request.listenPort
                    )
                )
                if let reported = request.deviceName {
                    library.rememberName(reported, for: deviceID)
                }
                // 一台设备用码进来之后立刻换号：旧码已经泄露给了它，不能继续有效。
                rotatePairingCode()
                nearbyDevices.removeAll { $0.id == deviceID }
                rebuildNearby()
                var response = SyncResponse(ok: true)
                if channel.permitsLocalSend { response.manifest = library.manifest() }
                response.deviceID = library.localDevice.id
                response.deviceName = library.localDevice.name
                response.kind = "mac"
                response.listenPort = listeningPort
                response.rootPath = library.localDevice.rootPath
                try await channel.sendJSON(response)

            case .pairRequest:
                guard let deviceID = request.deviceID, !deviceID.isEmpty, deviceID != library.localDevice.id else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "缺设备身份"))
                    continue
                }
                let requester = DropPairRequest(
                    deviceID: deviceID,
                    deviceName: request.deviceName ?? DropText("另一台设备"),
                    kind: request.senderKind ?? "phone",
                    rootPath: request.path ?? "/LeoDrop"
                )
                let accepted = await waitForPairDecision(requester)
                guard accepted else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "对方拒绝了连接"))
                    continue
                }
                library.pair(
                    DropDevice(
                        id: deviceID,
                        name: requester.deviceName,
                        kind: requester.kind == "mac" ? .mac : .phone,
                        rootPath: requester.rootPath,
                        isLocal: false,
                        isOnline: true,
                        lastSeenAt: Date(), lastKnownHost: contactHost, lastKnownPort: request.listenPort
                    )
                )
                library.rememberName(requester.deviceName, for: deviceID)
                nearbyDevices.removeAll { $0.id == deviceID }
                rebuildNearby()
                refreshBlockingReason()
                var response = SyncResponse(ok: true)
                response.deviceID = library.localDevice.id
                response.deviceName = library.localDevice.name
                response.kind = "mac"
                response.listenPort = listeningPort
                response.rootPath = library.localDevice.rootPath
                try await channel.sendJSON(response)

            case .manifest:
                var response = SyncResponse(ok: true)
                if channel.permitsLocalSend { response.manifest = library.manifest() }
                try await channel.sendJSON(response)

            case .fetchFile:
                guard let path = request.path else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "缺路径"))
                    continue
                }
                // 路径来自对端，`..` 会读到共享根外面。
                guard DropPaths.isSafeRelativePath(path) else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "路径不合法"))
                    continue
                }
                let url = library.paths.url(forRelativePath: path)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "本机没有这个文件"))
                    continue
                }
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                var header = SyncResponse(ok: true)
                header.byteCount = size
                try await channel.sendJSON(header)
                if let handle = try? FileHandle(forReadingFrom: url) {
                    defer { try? handle.close() }
                    while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                        try await channel.send(chunk)
                    }
                }

            case .pushFile:
                // 门禁：发现是公开的，收东西只认已配对的人。
                guard let sender = request.deviceID, library.isPaired(sender) else {
                    try await channel.sendJSON(
                        SyncResponse(ok: false, error: "还没配对：请在对方的设备页用配对码配对后再发")
                    )
                    return
                }
                guard let path = request.path, let byteCount = request.byteCount else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "缺路径或长度"))
                    continue
                }
                guard DropPaths.isSafeRelativePath(path) else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "路径不合法"))
                    return
                }
                guard byteCount >= 0, byteCount <= FrameChannel.maxFileBytes else {
                    try await channel.sendJSON(SyncResponse(ok: false, error: "文件大小超出上限"))
                    return
                }
                // 边收边写，整份文件不再驻留内存；半成品留在接收根下，失败就删。
                let temp = try library.makeIncomingTempURL()
                var landed = false
                defer { if !landed { try? FileManager.default.removeItem(at: temp) } }
                try await channel.receiveFile(to: temp, count: byteCount)
                if let denial = DropFileAccess.denial(for: sender, paired: library.isPaired(sender)) {
                    try await channel.sendJSON(SyncResponse(fileAccess: denial, ok: false, error: denial.errorDescription))
                    return
                }
                do {
                    // 每次推文件都顺手把名字对齐，改名后不用重新配对。
                    if let reported = request.deviceName {
                        library.rememberName(reported, for: sender)
                    }
                    try library.acceptIncomingFile(
                        at: temp,
                        relativePath: path,
                        byteCount: byteCount,
                        from: library.deviceName(for: sender),
                        senderID: sender
                    )
                    landed = true
                    try await channel.sendJSON(SyncResponse(ok: true))
                } catch {
                    try await channel.sendJSON(SyncResponse(ok: false, error: error.localizedDescription))
                }

            case .pullMessages:
                let requester = request.deviceID ?? ""
                var response = SyncResponse(ok: true)
                response.messages = messages.messages.filter { $0.isAvailableForPull(by: requester) }
                try await channel.sendJSON(response)

            case .pushMessage:
                #if DEBUG
                logFlush("recv pushMessage sender=\(request.deviceID ?? "-") text=\(request.text ?? "")")
                #endif
                if let text = request.text {
                    let incoming = request.messageID.flatMap(UUID.init(uuidString:)) ?? UUID()
                    messages.receive(
                        id: incoming,
                        text: text,
                        from: request.deviceID ?? "unknown",
                        deviceName: request.deviceID.map { library.deviceName(for: $0) }
                            ?? request.deviceName ?? DropText("另一台设备"),
                        sentAt: request.sentAt ?? Date()
                    )
                }
                try await channel.sendJSON(SyncResponse(ok: true))

            default:
                try await channel.sendJSON(SyncResponse(ok: false, error: "没有这个方法"))
            }
        }
    }

    // MARK: - 定向投递：按设备发送刚拖进来的文件

    /// 只把指定文件推给一台设备，不做整轮清单交换。
    /// `force == true` 用于右键「再次投递」：即使台账里已经记过，也强制再发一次。
    public func pushFiles(
        _ relativePaths: [String],
        to deviceID: String,
        force: Bool = false
    ) async {
        guard let device = library.remoteDevices.first(where: { $0.id == deviceID }) else {
            errorMessage = DropText("找不到这台设备")
            return
        }
        guard let endpoint = endpoint(for: device) else {
            // 文件留在 Share / 未发送里，等对端上线后由 autoFlushFiles 补发。
            for path in relativePaths {
                library.setTransferProgress(nil, for: path)
            }
            lastSummary = DropText("%@ 离线，文件已放入未发送", device.name)
            errorMessage = DropText("%@ 当前离线", device.name)
            return
        }
        // 正在同步时不要静默丢掉用户刚点的投递：等当前这轮收尾，最多等 10 秒。
        for _ in 0..<100 where phase.isBusy {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !phase.isBusy else {
            errorMessage = DropText("正在同步，稍后再试")
            return
        }

        do {
            try await FrameChannel.checkFileAccess(routes: endpoint, sender: library.localDevice.id)
            let channel = FrameChannel(routes: endpoint, mode: .current)
            try await channel.start()
            defer { channel.close() }

            var sent = 0
            for path in relativePaths {
                if !force, library.isDelivered(path, to: deviceID) { continue }
                let url = library.paths.url(forRelativePath: path)
                guard FileManager.default.fileExists(atPath: url.path),
                      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) else {
                    continue
                }
                phase = .syncing("把 \(path) 投递给 \(device.name)")
                let startedAt = Date()
                library.setTransferProgress(0.02, for: path)
                try await channel.sendJSON(
                    SyncRequest(
                        method: SyncMethod.pushFile.rawValue,
                        path: path,
                        byteCount: size,
                        deviceID: library.localDevice.id,
                        deviceName: library.localDevice.name,
                        listenPort: listeningPort
                    )
                )
                // 分块发，别把整份文件读进内存。
                try await channel.sendFile(from: url) { [weak self] fraction in
                    // 小文件会瞬间传完；进度至少走满这一格，别让条一闪而过。
                    self?.library.setTransferProgress(0.05 + fraction * 0.9, for: path)
                }
                library.setTransferProgress(0.98, for: path)
                let ack = try await channel.receiveJSON(SyncResponse.self)
                guard ack.ok else {
                    throw DropActionError.transferFailed(ack.error ?? "对方没接收这个文件")
                }
                // 需求：重发也要看得见进度条，至少展示 1 秒。
                let elapsed = Date().timeIntervalSince(startedAt)
                if elapsed < 1.0 {
                    try? await Task.sleep(nanoseconds: UInt64((1.0 - elapsed) * 1_000_000_000))
                }
                library.setTransferProgress(1.0, for: path)
                library.markDelivered(path, to: deviceID)
                // 交付完成就收掉进度，状态列随即变成「已投递」；
                // 进度本身在传输中已经展示，且小文件至少停留 1 秒。
                library.setTransferProgress(nil, for: path)
                sent += 1
            }

            lastSummary = sent > 0
                ? DropText("已投递给 %@ %lld 个文件", device.name, sent)
                : DropText("没有需要投递的文件")
            phase = .done(Date())
            await library.scan()
        } catch {
            for path in relativePaths {
                library.setTransferProgress(nil, for: path)
            }
            lastSummary = DropText("投递失败：%@", error.localizedDescription)
            phase = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
            await library.scan()
        }
    }

    // MARK: - 待发送队列用的单条投递

    // Resolve the paired service as well as any live interface-scoped routes.
    private func deliveryRoutes(for device: DropDevice) -> [NWEndpoint]? {
        let routes = endpoint(for: device) ?? []
        guard !routes.isEmpty || (DropTransferMode.current == .smart && returns[device.id] != nil) else {
            DropTransferLog.write("tx no endpoint mode=\(DropTransferMode.current.rawValue)")
            return nil
        }
        if DropTransferMode.current == .p2p {
            return routes + [DropNearbyDiscovery.route(device.id)]
        }
        return routes
    }

    // Only the Mac outbox can consume an offered socket. It is single-use,
    // and the phone must reconfirm its identity and pairing before any payload.
    private func returnChannel(for id: String) async throws -> FrameChannel? {
        guard let attempt = DropSendAttempt.current, attempt.deviceID == id,
              DropTransferMode.current == .smart, let session = returns[id],
              Date().timeIntervalSince(session.seen) < 15 else { return nil }
        let trace = attempt.traceID.uuidString.prefix(8)
        if session.idle == nil { DropTransferLog.write("tx \(trace) awaiting paired heartbeat") }
        // Multiple queued items can consume more than one heartbeat.
        for _ in 0..<120 {
            guard !attempt.interrupted, !Task.isCancelled else { throw CancellationError() }
            guard library.isPaired(id) else { throw DropFileAccess.unpaired }
            guard DropTransferMode.current == .smart, returns[id]?.id == session.id else { return nil }
            if let channel = returns[id]?.idle {
                returns[id]?.idle = nil
                do {
                    try channel.trackDelivery()
                    DropTransferLog.write("tx \(trace) smart return=\(DropTransferLog.route(channel.remoteEndpoint))")
                    guard try await channel.probeFileAccess(sender: library.localDevice.id, target: id),
                          library.isPaired(id), DropTransferMode.current == .smart else {
                        throw DropActionError.transferFailed(DropText("连接不符合当前传输模式"))
                    }
                    return channel
                } catch {
                    channel.close()
                    throw error
                }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        DropTransferLog.write("tx \(trace) no fresh return channel")
        return nil
    }

    /// 把池子外的一个文件直接推给一台设备，不进 Share 台账。
    /// 返回 nil 表示对方确认收到；否则返回可以直接展示的错误文案。
    public func sendFile(
        at url: URL,
        to deviceID: String,
        progress: @escaping (Double) -> Void = { _ in }
    ) async -> String? {
        guard let device = library.remoteDevices.first(where: { $0.id == deviceID }) else {
            DropSendAttempt.current?.cancel()
            return "找不到这台设备"
        }
        guard let endpoint = deliveryRoutes(for: device) else {
            DropSendAttempt.current?.cancel()
            return "\(device.name) 离线"
        }
        guard FileManager.default.fileExists(atPath: url.path),
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) else {
            return "读不到这个文件"
        }
        let trace = DropSendAttempt.current.map { String($0.traceID.uuidString.prefix(8)) } ?? "-"
        DropTransferLog.write("tx \(trace) file start mode=\(DropTransferMode.current.rawValue)")
        let name = url.lastPathComponent
        do {
            let channel: FrameChannel
            if let ready = try await returnChannel(for: deviceID) {
                channel = ready
            } else {
                channel = try await FrameChannel.openFileChannel(
                    routes: endpoint, sender: library.localDevice.id, target: deviceID, mode: .current
                )
            }
            defer { channel.close() }
            try await channel.sendJSON(
                SyncRequest(
                    method: SyncMethod.pushFile.rawValue,
                    path: name,
                    byteCount: size,
                    deviceID: library.localDevice.id,
                    deviceName: library.localDevice.name,
                    listenPort: listeningPort, senderKind: "mac"
                )
            )
            try await channel.sendFile(from: url) { fraction in
                progress(fraction)
            }
            DropTransferLog.write("tx \(trace) file sent awaiting ack")
            let ack = try await channel.receiveJSON(SyncResponse.self)
            guard ack.ok else {
                DropTransferLog.write("tx \(trace) file denied")
                return ack.error ?? "对方没接收这个文件"
            }
            progress(1)
            DropTransferLog.write("tx \(trace) ack")
            return nil
        } catch {
            DropTransferLog.write("tx \(trace) failed \(DropTransferLog.code(error))")
            return error.localizedDescription
        }
    }

    /// 发一条文字消息。返回 nil 表示对方确认收到。
    public func sendText(_ text: String, to deviceID: String) async -> String? {
        let trace = DropSendAttempt.current.map { String($0.traceID.uuidString.prefix(8)) } ?? "-"
        DropTransferLog.write("tx \(trace) text start mode=\(DropTransferMode.current.rawValue)")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "内容是空的" }
        guard let device = library.remoteDevices.first(where: { $0.id == deviceID }) else {
            DropSendAttempt.current?.cancel()
            return "找不到这台设备"
        }
        // The outbox owns retries. Avoid adding another pending sync message and
        // use the same identifier when the previous acknowledgement was lost.
        let note: DropMessage
        if let attempt = DropSendAttempt.current, let id = UUID(uuidString: attempt.id) {
            note = DropMessage(id: id, text: trimmed, senderDeviceID: library.localDevice.id,
                               senderName: library.localDevice.name, isMine: true)
        } else if let queued = messages.send(trimmed, pendingDeviceIDs: [deviceID]) {
            note = queued
        } else {
            return "消息没能进队列"
        }
        guard let endpoint = deliveryRoutes(for: device) else {
            DropSendAttempt.current?.cancel()
            return "\(device.name) 离线"
        }
        do {
            let channel: FrameChannel
            if let ready = try await returnChannel(for: deviceID) {
                channel = ready
            } else {
                channel = FrameChannel(routes: endpoint, mode: .current)
                try await channel.start()
            }
            defer { channel.close() }
            try await push(message: note, over: channel, to: deviceID)
            DropTransferLog.write("tx \(trace) ack")
            return nil
        } catch {
            DropTransferLog.write("tx \(trace) failed \(DropTransferLog.code(error))")
            return error.localizedDescription
        }
    }

    // MARK: - 客户端：点一次，拉所有来源

    public func syncNow() async {
        guard !phase.isBusy else { return }
        refreshBlockingReason()
        if onlinePeerCount == 0 {
            phase = .failed(blockingReason ?? "没有设备在线")
            return
        }

        // 手机端只接收投递，没有清单服务；把它当同步目标会让整轮失败。
        let targets = library.remoteDevices.filter {
            !$0.isLocal && $0.supportsManifest && ($0.isOnline || $0.lastKnownPort != nil)
        }
        guard !targets.isEmpty else {
            lastSummary = DropText("没有可交换清单的电脑端（手机只接收投递）")
            phase = .done(Date())
            return
        }
        var pulled = 0
        var pushed = 0
        var offlineNotes: [String] = []
        var failures: [String] = []

        for (index, device) in targets.enumerated() {
            phase = .syncing("正在和 \(device.name) 交换清单（\(index + 1)/\(targets.count)）")
            guard let endpoint = endpoint(for: device) else {
                offlineNotes.append(DropText("%@ 离线", device.name))
                continue
            }
            do {
                let result = try await sync(with: device, endpoint: endpoint)
                pulled += result.pulled
                pushed += result.pushed
            } catch {
                failures.append(DropText("%@：%@", device.name, error.localizedDescription))
            }
        }

        // 离线但有未取内容的，必须写清楚，不能只报成功。
        for device in library.remoteDevices where !device.isOnline && services[device.id] == nil && peers[device.id] == nil {
            let pending = library.awaitingPickupFiles.filter { $0.originDeviceID == device.id }.count
            if pending > 0 {
                offlineNotes.append(DropText("%@ 离线，另有 %lld 个待取", device.name, pending))
            }
        }

        let summary = Self.summaryText(pulled: pulled, pushed: pushed, notes: offlineNotes, failures: failures)
        lastSummary = summary

        await library.scan()
        if failures.isEmpty {
            phase = .done(Date())
        } else {
            phase = .failed(failures.joined(separator: "；"))
        }
    }

    private struct PeerResult {
        var pulled = 0
        var pushed = 0
    }

    private func sync(with device: DropDevice, endpoint: [NWEndpoint]) async throws -> PeerResult {
        let channel = FrameChannel(routes: endpoint)
        try await channel.start()
        defer { channel.close() }

        var result = PeerResult()

        // 1 · 换清单
        try await channel.sendJSON(SyncRequest(method: SyncMethod.manifest.rawValue, deviceID: library.localDevice.id))
        let manifestResponse = try await channel.receiveJSON(SyncResponse.self)
        guard manifestResponse.ok else {
            throw DropActionError.transferFailed(manifestResponse.error ?? "对方拒绝了清单请求")
        }
        if let remote = manifestResponse.manifest {
            library.applyRemoteManifest(remote, from: device.id)
        }

        // 2 · 拉本机缺的
        let remoteEntries = manifestResponse.manifest?.entries ?? []
        let localPaths = library.localPaths
        let missing = remoteEntries.filter { !localPaths.contains($0.relativePath) }
        let total = max(missing.count, 1)

        for (index, entry) in missing.enumerated() {
            phase = .syncing("从 \(device.name) 取 \(entry.relativePath)")
            library.setTransferProgress(Double(index) / Double(total), for: entry.relativePath)
            do {
                try await channel.sendJSON(SyncRequest(method: SyncMethod.fetchFile.rawValue, path: entry.relativePath, deviceID: library.localDevice.id))
                let header = try await channel.receiveJSON(SyncResponse.self)
                guard header.ok, let size = header.byteCount else {
                    throw DropActionError.transferFailed(header.error ?? "对方没发这个文件")
                }
                guard size >= 0, size <= FrameChannel.maxFileBytes else {
                    throw DropActionError.transferFailed(DropText("文件大小超出上限"))
                }
                // 边收边写，不把整份文件读进内存。
                let temp = try library.makeIncomingTempURL()
                do {
                    try await channel.receiveFile(to: temp, count: size)
                    try library.acceptIncomingFile(at: temp, relativePath: entry.relativePath, byteCount: size)
                } catch {
                    try? FileManager.default.removeItem(at: temp)
                    throw error
                }
                result.pulled += 1
            } catch {
                library.setTransferProgress(nil, for: entry.relativePath)
                throw error
            }
            library.setTransferProgress(nil, for: entry.relativePath)
        }

        // 3 · 推送使用独立连接，避免沿用反向拉取的路径。
        let outbound = FrameChannel(routes: endpoint, mode: .current)
        defer { outbound.close() }
        // 3 · 推对方没有的
        let outgoing = library.entriesMissing(on: device.id)
        let pendingMessages = messages.messagesPending(for: device.id)
        if !outgoing.isEmpty || !pendingMessages.isEmpty { try await outbound.start() }
        for entry in outgoing {
            phase = .syncing("把 \(entry.relativePath) 推给 \(device.name)")
            let url = library.paths.url(forRelativePath: entry.relativePath)
            guard FileManager.default.fileExists(atPath: url.path),
                  let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) else {
                continue
            }
            try await outbound.sendJSON(
                SyncRequest(
                    method: SyncMethod.pushFile.rawValue,
                    path: entry.relativePath,
                    byteCount: size, deviceID: library.localDevice.id
                )
            )
            try await outbound.sendFile(from: url)
            let ack = try await outbound.receiveJSON(SyncResponse.self)
            guard ack.ok else {
                throw DropActionError.transferFailed(ack.error ?? "对方没接收这个文件")
            }
            library.markDelivered(entry.relativePath, to: device.id)
            result.pushed += 1
        }

        // 4 · 消息：先拉对方的，再推本机发但还没送到的
        try await channel.sendJSON(
            SyncRequest(
                method: SyncMethod.pullMessages.rawValue,
                deviceID: library.localDevice.id
            )
        )
        if let response = try? await channel.receiveJSON(SyncResponse.self), let remoteMessages = response.messages {
            for remote in remoteMessages where !messages.contains(id: remote.id) {
                messages.receive(
                    id: remote.id,
                    text: remote.text,
                    from: remote.senderDeviceID,
                    deviceName: remote.senderName,
                    sentAt: remote.sentAt
                )
            }
        }

        for message in pendingMessages {
            try? await push(message: message, over: outbound, to: device.id)
        }

        return result
    }

    /// 消息页的「同步」按钮：逐台交换消息，不触发文件清单和传输。
    public func syncMessagesNow() async {
        let targets = library.remoteDevices.filter {
            !$0.isLocal && ($0.isOnline || $0.lastKnownPort != nil)
        }
        for device in targets {
            guard let endpoint = endpoint(for: device) else { continue }
            let channel = FrameChannel(routes: endpoint)
            do {
                try await channel.start(timeout: 3)
                // 先拉对方发出来的，再推本机待发的；和 sync(with:) 的第 4 步一致。
                try await channel.sendJSON(
                    SyncRequest(method: SyncMethod.pullMessages.rawValue, deviceID: library.localDevice.id)
                )
                if let response = try? await channel.receiveJSON(SyncResponse.self),
                   let remoteMessages = response.messages {
                    for remote in remoteMessages where !messages.contains(id: remote.id) {
                        messages.receive(
                            id: remote.id,
                            text: remote.text,
                            from: remote.senderDeviceID,
                            deviceName: remote.senderName,
                            sentAt: remote.sentAt
                        )
                    }
                }

            } catch {
                // 这台暂时够不着，继续下一台；不在 UI 上刷错误。
            }
            channel.close()
        }
        await flushMessages()
    }

    /// 每台设备最近一次发消息失败的时间与连续失败次数，用来做指数退避。
    /// 长年离线的设备不该被每十几秒敲一次。
    private var messageRetryState: [String: (nextAttempt: Date, streak: Int)] = [:]

    private func retryDelay(forStreak streak: Int) -> TimeInterval {
        let capped = min(max(streak, 1), 6)
        return min(15 * pow(2, Double(capped - 1)), 300)
    }

    /// 发完消息立刻推一次，不用等用户点同步。离线的那几台留在待发里。
    public func flushMessages() async {
        let targets = library.remoteDevices.filter {
            !$0.isLocal && ($0.isOnline || $0.lastKnownPort != nil)
        }
        let now = Date()
        for device in targets {
            // 上次失败后退避期内的设备直接跳过；一旦它重新在线，立刻再试一次。
            if !device.isOnline,
               let state = messageRetryState[device.id],
               state.nextAttempt > now {
                continue
            }
            let pending = messages.messagesPending(for: device.id)
            guard !pending.isEmpty, let endpoint = endpoint(for: device) else { continue }
            // 对端一条连接只处理一条请求，所以一条消息开一条连接，别复用。
            for message in pending {
                let channel = FrameChannel(routes: endpoint, mode: .current)
                do {
                    try await channel.start()
                    try await push(message: message, over: channel, to: device.id)
                    messageRetryState[device.id] = nil
                } catch {
                    #if DEBUG
                    logFlush("push \(message.id) to \(device.id) failed: \(error)")
                    #endif
                    let streak = (messageRetryState[device.id]?.streak ?? 0) + 1
                    messageRetryState[device.id] = (
                        nextAttempt: Date().addingTimeInterval(retryDelay(forStreak: streak)),
                        streak: streak
                    )
                    channel.close()
                    break
                }
                channel.close()
            }
        }
    }

    #if DEBUG
    /// 联调期把消息投递的每一步写下来，出问题能直接看到断在哪。
    private func logFlush(_ text: String) {
        let line = "\(Date()) \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/leodrop-flush.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
    #endif

    /// 能连到这台设备的端点：优先用 mDNS 认到的，其次用它上次自己报的地址。
    private func endpoint(for device: DropDevice) -> [NWEndpoint]? {
        var routes = services[device.id] ?? []
        if nearbyPeers[device.id] != nil && routes.isEmpty {
            routes.append(DropNearbyDiscovery.route(device.id))
        }
        if let live = liveRoutes[device.id] {
            routes += live.compactMap { Date().timeIntervalSince($0.value) < 25 ? $0.key : nil }
        }
        if !routes.isEmpty {
            if services[device.id] == nil, let known = peers[device.id], liveRoutes[device.id] == nil {
                routes.append(known)
            }
            return routes
        }
        if let endpoint = peers[device.id] { return [endpoint] }
        if let host = device.lastKnownHost, let port = device.lastKnownPort,
           let endpointPort = NWEndpoint.Port(rawValue: port) {
            return [.hostPort(host: NWEndpoint.Host(host), port: endpointPort)]
        }
        return nil
    }

    /// 一条消息走一次 pushMessage；对方点头就把这条从待发里摘掉。
    private func push(message: DropMessage, over channel: FrameChannel, to deviceID: String) async throws {
        try await channel.sendJSON(
            SyncRequest(
                method: SyncMethod.pushMessage.rawValue,
                text: message.text,
                sentAt: message.sentAt,
                deviceID: library.localDevice.id,
                deviceName: library.localDevice.name,
                messageID: message.id.uuidString
            )
        )
        let response = try await channel.receiveJSON(SyncResponse.self)
        guard response.ok else {
            throw DropActionError.transferFailed(response.error ?? DropText("对方没接收这条消息"))
        }
        if DropSendAttempt.current != nil {
            messages.recordDelivery(message, to: deviceID)
        } else {
            messages.markDelivered(message.id, to: deviceID)
        }
    }

    private static func summaryText(pulled: Int, pushed: Int, notes: [String], failures: [String]) -> String {
        var parts: [String] = []
        if pulled > 0 { parts.append(DropText("取回 %lld 个文件", count: pulled)) }
        if pushed > 0 { parts.append(DropText("送出 %lld 个文件", count: pushed)) }
        if pulled == 0 && pushed == 0 { parts.append(DropText("没有新内容")) }
        if !notes.isEmpty { parts.append(contentsOf: notes) }
        if !failures.isEmpty { parts.append(DropText("失败 %lld 项", count: failures.count)) }
        return parts.joined(separator: " · ")
    }
}
