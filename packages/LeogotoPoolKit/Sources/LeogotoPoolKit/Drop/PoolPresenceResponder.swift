import Combine
import Foundation
import Network

/// 让这台设备「可被敲门」。
///
/// iPhone 这一版不做接收，但必须能被发现：否则 Mac 的浏览器永远看不到它，
/// 加上路由器常挡 mDNS，两边就成了互相盲。这里只做一件事——
/// 监听固定端口、回一个带身份的 `hello`，别的请求一律礼貌拒绝。
@MainActor
/// 别处推过来的一条消息（iPhone 侧只负责落地，怎么展示是上层的事）。
public struct PoolIncomingMessage: Sendable {
    public let id: UUID
    public let text: String
    public let sentAt: Date
    public let senderID: String
    public let senderName: String
}

public final class PoolPresenceResponder: ObservableObject {
    public static let serviceType = "_leopool._tcp"

    @Published public private(set) var isServing = false
    @Published public private(set) var listeningPort: UInt16?

    /// 收到一条推送来的消息。
    public var onMessage: ((PoolIncomingMessage) -> Void)?
    /// 只让白名单里的设备推消息进来；没设置就当谁都不许。
    public var acceptsSender: ((String) -> Bool)?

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
               let fixed = try? NWListener(using: .tcp, on: port) {
                listener = fixed
            } else {
                listener = try NWListener(using: .tcp)
            }

            var txt = NWTXTRecord()
            txt["deviceID"] = deviceID
            txt["name"] = deviceName
            txt["kind"] = kind
            txt["path"] = rootPath
            listener.service = NWListener.Service(
                name: "LeoPool-" + String(deviceID.prefix(8)),
                type: Self.serviceType,
                txtRecord: txt.data
            )

            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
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
            let listener = try NWListener(using: .tcp)
            var txt = NWTXTRecord()
            txt["deviceID"] = deviceID
            txt["name"] = deviceName
            txt["kind"] = kind
            txt["path"] = rootPath
            listener.service = NWListener.Service(
                name: "LeoPool-" + String(deviceID.prefix(8)),
                type: Self.serviceType,
                txtRecord: txt.data
            )
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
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

    private func accept(_ connection: NWConnection) {
        let channel = FrameChannel(connection: connection)
        Task {
            defer { channel.close() }
            do {
                // 从监听器拿到的连接也要显式 start，否则只能发不能收，读请求会一直挂着。
                try await channel.start()
                let request = try await channel.receiveJSON(SyncRequest.self)

                if request.method == SyncMethod.pushMessage.rawValue {
                    let sender = request.deviceID ?? ""
                    guard acceptsSender?(sender) ?? false else {
                        try await channel.sendJSON(SyncResponse(ok: false, error: "还没和这台配对"))
                        return
                    }
                    if let text = request.text {
                        onMessage?(
                            PoolIncomingMessage(
                                id: request.messageID.flatMap(UUID.init(uuidString:)) ?? UUID(),
                                text: text,
                                sentAt: request.sentAt ?? Date(),
                                senderID: sender,
                                senderName: request.deviceName ?? "另一台设备"
                            )
                        )
                    }
                    try await channel.sendJSON(SyncResponse(ok: true))
                    return
                }

                guard request.method == SyncMethod.hello.rawValue
                        || request.method == SyncMethod.presence.rawValue else {
                    try await channel.sendJSON(
                        SyncResponse(ok: false, error: "这台只往外发，不接受投递")
                    )
                    return
                }
                var response = SyncResponse(ok: true)
                response.deviceID = deviceID
                response.deviceName = deviceName
                response.kind = kind
                response.rootPath = rootPath
                try await channel.sendJSON(response)
            } catch {
                // 对端提前断开是常态（扫描会主动掐掉慢的），不记错误。
            }
        }
    }
}
