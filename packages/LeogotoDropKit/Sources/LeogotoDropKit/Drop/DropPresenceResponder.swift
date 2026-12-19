import Combine
import Foundation
import Network
import os

/// 让这台设备「可被敲门」。
///
/// iPhone 侧要能被发现、能收消息，也要能接住 Mac 推来的文件；
/// 文件落到 `Accept/<发送方>/`，和 Mac 的接收根结构保持一致。
@MainActor
/// 别处推过来的一条消息（iPhone 侧只负责落地，怎么展示是上层的事）。
public struct DropIncomingMessage: Sendable {
    public let id: UUID
    public let text: String
    public let sentAt: Date
    public let senderID: String
    public let senderName: String
}

public final class DropPresenceResponder: ObservableObject {
    public static let serviceType = "_leodrop._tcp"
    static let probeLog = Logger(subsystem: "com.leogotocool.leodrop", category: "discovery")

    @Published public private(set) var isServing = false
    @Published public private(set) var listeningPort: UInt16?

    /// 收到一条推送来的消息。
    public var onMessage: ((DropIncomingMessage) -> Void)?
    /// 收到一个文件后回调，参数是落盘后的绝对路径。
    public var onFileReceived: ((URL) -> Void)?
    /// 收到对端心跳时回调：对端 ID、它连进来的地址、它自己的监听端口。
    /// iPhone 用它学习 Mac 重启后的新端口，不必等 mDNS 刷新。
    public var onPresence: ((_ senderID: String, _ host: String?, _ port: UInt16?) -> Void)?
    /// 接收根。Mac 推来的文件按发送方建目录，落在它下面。
    public var acceptRoot: URL?
    /// 只让白名单里的设备推消息/文件进来；没设置就当谁都不许。
    public var acceptsSender: ((String) -> Bool)?
    /// 有人请求和这台建立连接，等用户在弹框里点「确认 / 拒绝」。
    @Published public private(set) var pendingPairRequest: DropPairRequest?
    /// 用户确认后上层把对方写进已配对列表。
    public var onPairAccepted: ((DropPairRequest) -> Void)?
    @MainActor @Published public private(set) var pairingCode = ""
    @MainActor private var codeExpiry = Date.distantPast
    @MainActor private var attempts = 0
    @MainActor private var blockedUntil = Date.distantPast

    @MainActor public func showPairingCode() {
        guard pairingCode.isEmpty || Date() >= codeExpiry else { return }
        pairingCode = String(format: "%06d", Int.random(in: 0...999999))
        codeExpiry = Date().addingTimeInterval(300)
    }

    @MainActor public func hidePairingCode() { pairingCode = "" }

    @MainActor func consumePairingCode(_ code: String?) -> Bool {
        guard Date() >= blockedUntil, Date() < codeExpiry, !pairingCode.isEmpty else { return false }
        guard code == pairingCode else {
            attempts += 1
            if attempts >= 5 {
                attempts = 0
                blockedUntil = Date().addingTimeInterval(60)
            }
            return false
        }
        attempts = 0
        pairingCode = ""
        return true
    }

    private var pairContinuation: CheckedContinuation<Bool, Never>?

    private var listener: NWListener?
    private let deviceID: String
    private var deviceName: String
    private let kind: String
    private let rootPath: String
    private let preferredPort: UInt16
    /// 固定端口被别的进程占了（比如模拟器和 Mac 同一台机器）时，退到随机端口。
    private var fellBackToRandomPort = false

    public init(
        deviceID: String,
        deviceName: String,
        kind: String = "phone",
        rootPath: String,
        preferredPort: UInt16 = 59100
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.kind = kind
        self.rootPath = rootPath
        self.preferredPort = preferredPort
    }

    public func start() {
        guard listener == nil else { return }
        do {
            let listener: NWListener
            if let port = NWEndpoint.Port(rawValue: preferredPort),
               let fixed = try? NWListener(using: DropNetwork.tcp(), on: port) {
                listener = fixed
            } else {
                listener = try NWListener(using: DropNetwork.tcp())
            }

            var txt = NWTXTRecord()
            txt["deviceID"] = deviceID
            txt["name"] = deviceName
            txt["kind"] = kind
            txt["path"] = rootPath
            listener.service = NWListener.Service(
                name: DropBonjourName.make(deviceID: deviceID),
                type: Self.serviceType,
                txtRecord: txt.data
            )

            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        self.isServing = true
                        self.listeningPort = listener.port?.rawValue
                    case .failed:
                        self.isServing = false
                        self.retryOnRandomPortIfNeeded()
                    case .cancelled:
                        self.isServing = false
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
            isServing = false
        }
    }

    /// 固定端口起不来时换随机端口再试一次，否则 iOS 模拟器和 Mac 会互相占端口。
    private func retryOnRandomPortIfNeeded() {
        guard !fellBackToRandomPort else { return }
        fellBackToRandomPort = true
        listener?.cancel()
        listener = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.startOnRandomPort()
        }
    }

    private func startOnRandomPort() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: DropNetwork.tcp())
            var txt = NWTXTRecord()
            txt["deviceID"] = deviceID
            txt["name"] = deviceName
            txt["kind"] = kind
            txt["path"] = rootPath
            listener.service = NWListener.Service(
                name: DropBonjourName.make(deviceID: deviceID),
                type: Self.serviceType,
                txtRecord: txt.data
            )
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        self.isServing = true
                        self.listeningPort = listener.port?.rawValue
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
            isServing = false
        }
    }

    /// 改名后必须重开广播：Bonjour 的 TXT 是注册时写死的。
    public func rename(_ name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != deviceName else { return }
        deviceName = cleaned
        guard listener != nil else { return }
        stop()
        start()
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isServing = false
        listeningPort = nil
    }

    /// 同名不覆盖：第二次落成「名字（1）.扩展名」。
    private func uniqueDestination(in folder: URL, name: String) -> URL {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let numbered = "\(base)（\(index)）"
            let fileName = ext.isEmpty ? numbered : "\(numbered).\(ext)"
            candidate = folder.appendingPathComponent(fileName)
            index += 1
        }
        return candidate
    }

    /// 用户点了确认或拒绝。
    @MainActor public func resolvePairRequest(accept: Bool) {
        guard let continuation = pairContinuation else { return }
        pairContinuation = nil
        pendingPairRequest = nil
        continuation.resume(returning: accept)
    }

    @MainActor private func waitForPairDecision(_ request: DropPairRequest, timeout: TimeInterval = 45) async -> Bool {
        guard pairContinuation == nil else { return false }
        pendingPairRequest = request
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            pairContinuation = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard self.pendingPairRequest?.id == request.id, self.pairContinuation != nil else { return }
                self.pairContinuation = nil
                self.pendingPairRequest = nil
                continuation.resume(returning: false)
            }
        }
    }

    private func accept(_ connection: NWConnection) {
        let channel = FrameChannel(connection: connection)
        Task { @MainActor in
            defer { channel.close() }
            do {
                // 从监听器拿到的连接也要显式 start，否则只能发不能收，读请求会一直挂着。
                try await channel.start()
                var request = try await channel.receiveJSON(SyncRequest.self)
                if request.method == SyncMethod.hello.rawValue, request.checkFileAccess == true,
                   request.reuseFileChannel == true, let sender = request.deviceID {
                    let denial = DropFileAccess.denial(for: sender, paired: acceptsSender?(sender) ?? false)
                    try await channel.sendJSON(SyncResponse(reuseFileChannel: true, fileAccess: denial,
                                                            ok: denial == nil, deviceID: deviceID))
                    guard denial == nil else { return }
                    request = try await channel.receiveJSON(SyncRequest.self)
                    guard request.method == SyncMethod.pushFile.rawValue, request.deviceID == sender else { return }
                }

                if request.method == SyncMethod.presence.rawValue,
                   let sender = request.deviceID, !sender.isEmpty, sender != deviceID {
                    var host: String?
                    if case let .hostPort(remoteHost, _)? = channel.remoteEndpoint {
                        host = "\(remoteHost)"
                    }
                    onPresence?(sender, host, request.listenPort)
                }

                if request.method == SyncMethod.pairRequest.rawValue || request.method == SyncMethod.pair.rawValue {
                    guard let sender = request.deviceID, !sender.isEmpty, sender != deviceID else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "缺设备身份"))
                        return
                    }
                    let requester = DropPairRequest(
                        deviceID: sender,
                        deviceName: request.deviceName ?? DropText("另一台设备"),
                        kind: "mac",
                        rootPath: request.path ?? "/LeoDrop"
                    )
                    let accepted: Bool
                    if request.method == SyncMethod.pair.rawValue {
                        guard consumePairingCode(request.text) else {
                            try await channel.sendJSON(SyncResponse(ok: false, error: "配对码不对，或者已经过期"))
                            return
                        }
                        accepted = true
                    } else {
                        accepted = await waitForPairDecision(requester)
                    }
                    guard accepted else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "对方拒绝了连接"))
                        return
                    }
                    guard let onPairAccepted else { return }
                    onPairAccepted(requester)
                    if case let .hostPort(host, _)? = channel.remoteEndpoint {
                        onPresence?(sender, String(describing: host), request.listenPort)
                    }
                    var response = SyncResponse(ok: true)
                    response.deviceID = deviceID
                    response.deviceName = deviceName
                    response.listenPort = listeningPort
                    response.kind = kind
                    response.rootPath = rootPath
                    try await channel.sendJSON(response)
                    return
                }

                if request.method == SyncMethod.pushMessage.rawValue {
                    let sender = request.deviceID ?? ""
                    guard acceptsSender?(sender) ?? false else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "还没和这台配对"))
                        return
                    }
                    if let text = request.text {
                        onMessage?(
                            DropIncomingMessage(
                                id: request.messageID.flatMap(UUID.init(uuidString:)) ?? UUID(),
                                text: text,
                                sentAt: request.sentAt ?? Date(),
                                senderID: sender,
                                senderName: request.deviceName ?? DropText("另一台设备")
                            )
                        )
                    }
                    try await channel.sendJSON(SyncResponse(ok: true))
                    return
                }

                if request.method == SyncMethod.pushFile.rawValue {
                    let sender = request.deviceID ?? ""
                    guard acceptsSender?(sender) ?? false else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "还没和这台配对"))
                        return
                    }
                    guard let acceptRoot,
                          let byteCount = request.byteCount,
                          byteCount >= 0,
                          byteCount <= FrameChannel.maxFileBytes else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "接收目录还没准备好"))
                        return
                    }

                    let senderName = request.deviceName ?? DropText("另一台设备")
                    let folder = acceptRoot.appendingPathComponent(
                        DropPaths.deviceFolderName(from: senderName),
                        isDirectory: true
                    )
                    try DropDirectoryGuard.ensure(folder)
                    let rawName = (request.path as NSString?)?.lastPathComponent
                    let fileName = (rawName?.isEmpty == false ? rawName! : DropText("未命名文件"))
                    guard DropPaths.isSafeComponent(fileName) else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "文件名不合法"))
                        return
                    }
                    // 边收边写半成品，收完再 move 到最终名字，避免整份文件占内存。
                    let temp = folder.appendingPathComponent(".incoming-\(UUID().uuidString).part")
                    defer { try? FileManager.default.removeItem(at: temp) }
                    try await channel.receiveFile(to: temp, count: byteCount)
                    if let denial = DropFileAccess.denial(for: sender, paired: acceptsSender?(sender) ?? false) {
                        try await channel.sendJSON(SyncResponse(fileAccess: denial, ok: false, error: denial.errorDescription))
                        return
                    }
                    let destination = uniqueDestination(in: folder, name: fileName)
                    try FileManager.default.moveItem(at: temp, to: destination)
                    onFileReceived?(destination)
                    try await channel.sendJSON(SyncResponse(ok: true))
                    return
                }

                guard request.method == SyncMethod.hello.rawValue
                        || request.method == SyncMethod.presence.rawValue else {
                    try await channel.sendJSON(
                        SyncResponse(ok: false, error: "这台只往外发消息，不接受这个请求")
                    )
                    return
                }
                var response = SyncResponse(ok: true)
                if request.checkFileAccess == true, let id = request.deviceID {
                    response.fileAccess = DropFileAccess.denial(for: id, paired: acceptsSender?(id) ?? false)
                    response.ok = response.fileAccess == nil
                }
                response.deviceID = deviceID
                response.deviceName = deviceName
                response.kind = kind
                response.rootPath = rootPath
                response.address = DropHostAddress.primaryIPv4()
                Self.probeLog.notice("hello reply id=\(response.deviceID ?? "", privacy: .public) address=\(response.address ?? "nil", privacy: .public)")
                try await channel.sendJSON(response)
            } catch {
                // 对端提前断开是常态（扫描会主动掐掉慢的），不记错误。
            }
        }
    }
}
