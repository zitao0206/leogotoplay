import Combine
import Foundation
import Network

/// 让这台设备「可被敲门」。
///
/// iPhone 侧要能被发现、能收消息，也要能接住 Mac 推来的文件；
/// 文件落到 `Accept/<发送方>/`，和 Mac 的接收根结构保持一致。
/// 别处推过来的一条消息（iPhone 侧只负责落地，怎么展示是上层的事）。
public struct DropIncomingMessage: Sendable {
    public let id: UUID
    public let text: String
    public let sentAt: Date
    public let senderID: String
    public let senderName: String
}

@MainActor
public final class DropPresenceResponder: ObservableObject {
    public static let serviceType = "_leodrop._tcp"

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
    private var restartTask: Task<Void, Never>?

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
        guard listener == nil, restartTask == nil else { return }
        listen(attempt: 0)
    }

    private func listen(attempt: Int) {
        do {
            let port = attempt == 0 ? NWEndpoint.Port(rawValue: preferredPort) : nil
            let listener = try NWListener(using: DropNetwork.tcp(), on: port ?? .any)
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
                        DropTransferLog.write("listener ready port=\(self.listeningPort ?? 0) attempt=\(attempt)")
                    case .failed(let error):
                        self.retryListener(attempt: attempt, error: error)
                    case .cancelled:
                        self.retryListener(attempt: attempt, error: CancellationError())
                    case .waiting(let error):
                        DropTransferLog.write("listener waiting \(DropTransferLog.code(error))")
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            self.listener = listener
            listener.start(queue: .global(qos: .utility))
        } catch {
            retryListener(attempt: attempt, error: error)
        }
    }

    // A failed NWListener cannot be restarted. Recreate it, including when
    // the fallback listener fails, and never advertise a dead port in presence.
    private func retryListener(attempt: Int, error: Error) {
        DropTransferLog.write("listener failed attempt=\(attempt) \(DropTransferLog.code(error))")
        stop()
        restartTask = Task { [weak self] in
            let delay = min(30, 1 << min(attempt, 5))
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.restartTask = nil
            self.listen(attempt: attempt + 1)
        }
    }

    public func resumeListening() {
        DropTransferLog.write("listener foreground previous=\(listeningPort ?? 0)")
        stop()
        start()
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
        restartTask?.cancel()
        restartTask = nil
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

    @MainActor func waitForPairDecision(_ request: DropPairRequest, timeout: TimeInterval = 45) async -> Bool {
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

    @MainActor private func handlePair(_ request: SyncRequest, over channel: FrameChannel) async throws {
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
    }

    private func accept(_ connection: NWConnection) {
        let channel = FrameChannel(connection: connection)
        receive(on: channel)
    }

    func receive(on channel: FrameChannel, from expected: String? = nil) {
        Task {
            defer { channel.close() }
            var trace: String?
            do {
                if expected == nil { try await channel.start() }
                let expiry = Task {
                    try await Task.sleep(nanoseconds: 18_000_000_000)
                    if !Task.isCancelled { channel.close() }
                }
                defer { expiry.cancel() }
                var request = try await channel.receiveJSON(SyncRequest.self)
                trace = request.transferID.map { String($0.uuidString.prefix(8)) }
                if let trace {
                    DropTransferLog.write("rx \(trace) \(expected == nil ? "direct" : "return") method=\(SyncMethod(rawValue: request.method)?.rawValue ?? "unknown")")
                }
                if let expected {
                    guard request.deviceID == expected, request.method == SyncMethod.hello.rawValue,
                          request.reuseFileChannel == true, request.checkFileAccess == true else { return }
                }
                if request.method == SyncMethod.hello.rawValue, request.checkFileAccess == true,
                   request.reuseFileChannel == true, let sender = request.deviceID {
                    let denial = DropFileAccess.denial(for: sender, paired: acceptsSender?(sender) ?? false)
                    try await channel.sendJSON(SyncResponse(reuseFileChannel: true, fileAccess: denial,
                                                            ok: denial == nil, deviceID: deviceID))
                    guard denial == nil else {
                        if let trace { DropTransferLog.write("rx \(trace) pairing denied") }
                        return
                    }
                    request = try await channel.receiveJSON(SyncRequest.self)
                    let isFile = request.method == SyncMethod.pushFile.rawValue
                    let isReturnText = expected != nil && request.method == SyncMethod.pushMessage.rawValue
                    guard isFile || isReturnText, request.deviceID == sender else { return }
                }

                expiry.cancel()
                if request.method == SyncMethod.presence.rawValue,
                   let sender = request.deviceID, !sender.isEmpty, sender != deviceID {
                    var host: String?
                    if case let .hostPort(remoteHost, _)? = channel.remoteEndpoint {
                        host = DropHostAddress.normalizedHost("\(remoteHost)")
                    }
                    onPresence?(sender, host, request.listenPort)
                }

                if request.method == SyncMethod.pairRequest.rawValue || request.method == SyncMethod.pair.rawValue {
                    try await handlePair(request, over: channel)
                    return
                }

                if request.method == SyncMethod.pushMessage.rawValue {
                    let sender = request.deviceID ?? ""
                    guard acceptsSender?(sender) ?? false else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "还没和这台配对"))
                        return
                    }
                    if let trace { DropTransferLog.write("rx \(trace) receiving text") }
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
                    if let trace { DropTransferLog.write("rx \(trace) ack") }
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

                    if let trace { DropTransferLog.write("rx \(trace) receiving file") }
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
                    if let trace { DropTransferLog.write("rx \(trace) ack") }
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
                try await channel.sendJSON(response)
            } catch {
                if let trace { DropTransferLog.write("rx \(trace) failed \(DropTransferLog.code(error))") }
            }
        }
    }
}
