import Foundation
import Network

/// 扫网段扫到的一台 LeoDrop。
public struct DropScannedPeer: Sendable, Hashable {
    public let host: String
    public let port: UInt16
    public let deviceID: String
    public let name: String
    public let kind: String
    public let rootPath: String
}

/// 不依赖组播的发现方式。
///
/// Bonjour 靠 mDNS 组播，很多路由器（尤其开了 AP 隔离或访客网络）会把它挡掉，
/// 表现就是浏览器 ready 但一台设备都收不到。这里改成「按端口挨个敲门」：
/// 连上就发 `hello`，回话了才认。
/// 线程安全的小盒子：主扫描和看门狗都可能写它。
/// 找到一台就记一台；看门狗超时也要能把已经找到的交出去，不能返回空表。
private final class ScanResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [DropScannedPeer] = []
    private var identities: Set<String> = []

    func append(_ peer: DropScannedPeer) {
        lock.lock(); defer { lock.unlock() }
        guard identities.insert(peer.deviceID).inserted else { return }
        stored.append(peer)
    }

    var value: [DropScannedPeer] {
        lock.lock(); defer { lock.unlock() }
        return stored.sorted { dropLocalizedLess($0.name, $1.name) }
    }
}

public enum DropSubnetScanner {
    /// 扫本机所在 /24，默认端口与 `DropSyncEngine.preferredPort` 一致。
    ///
    /// 外面套一个看门狗：254 个 TCP 连接里只要有一个不响应取消，整组就会卡住，
    /// 界面就会永远停在「正在扫」。超时就先把已找到的交出去。
    public static func scan(
        port: UInt16 = 59100,
        timeout: TimeInterval = 1.2,
        concurrency: Int = 24,
        localDeviceID: String
    ) async -> [DropScannedPeer] {
        let box = ScanResultBox()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let done = DispatchSemaphore(value: 0)
                Task {
                    await scanGroup(
                        port: port, timeout: timeout, concurrency: concurrency,
                        localDeviceID: localDeviceID,
                        onFound: { box.append($0) }
                    )
                    done.signal()
                }
                _ = done.wait(timeout: .now() + max(6, timeout * 15))
                // 超时直接交已找到的，别让界面白等一轮还看到空列表。
                continuation.resume(returning: box.value)
            }
        }
    }

    private static func scanGroup(
        port: UInt16,
        timeout: TimeInterval,
        concurrency: Int,
        localDeviceID: String,
        onFound: @Sendable (DropScannedPeer) -> Void
    ) async {
        guard let local = DropHostAddress.primaryIPv4() else { return }
        let parts = local.split(separator: ".")
        guard parts.count == 4 else { return }
        let prefix = "\(parts[0]).\(parts[1]).\(parts[2])."
        // 不排除本机地址：模拟器与 Mac 共用宿主 IP，排掉就永远敲不到对端。
        // 真机上敲到自己也没关系，`deviceID` 一致的结果会被丢掉。
        let hosts = (1...254).map { "\(prefix)\($0)" }

        await withTaskGroup(of: DropScannedPeer?.self) { group in
            var iterator = hosts.makeIterator()
            var running = 0
            while running < concurrency, let host = iterator.next() {
                group.addTask {
                    await probe(host: host, port: port, timeout: timeout, localDeviceID: localDeviceID)
                }
                running += 1
            }
            while let result = await group.next() {
                if let result { onFound(result) }
                if let host = iterator.next() {
                    group.addTask {
                        await probe(host: host, port: port, timeout: timeout, localDeviceID: localDeviceID)
                    }
                }
            }
        }
    }

    /// 单独探一台。连不上、超时、回话不是 LeoDrop，都返回 nil。
    public static func probe(
        host: String,
        port: UInt16,
        timeout: TimeInterval = 3,
        localDeviceID: String
    ) async -> DropScannedPeer? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let channel = FrameChannel(connection: connection)
        defer { channel.close() }

        let work = Task<DropScannedPeer?, Never> {
            do {
                try await channel.start()
                try await channel.sendJSON(SyncRequest(method: SyncMethod.hello.rawValue, deviceID: localDeviceID))
                let response = try await channel.receiveJSON(SyncResponse.self)
                guard response.ok,
                      let deviceID = response.deviceID,
                      deviceID != localDeviceID else { return nil }
                return DropScannedPeer(
                    host: host,
                    port: port,
                    deviceID: deviceID,
                    name: response.deviceName ?? host,
                    kind: response.kind ?? "mac",
                    rootPath: response.rootPath ?? "~/LeoDrop"
                )
            } catch {
                return nil
            }
        }

        // 关键：取消 Swift Task 不会断开 socket，必须真的 cancel 连接，
        // 否则一个不存在的 IP 会卡到 TCP 自己超时（几十秒），整个扫描没法结束。
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            channel.close()
            work.cancel()
        }
        let result = await work.value
        timeoutTask.cancel()
        return result
    }
}
