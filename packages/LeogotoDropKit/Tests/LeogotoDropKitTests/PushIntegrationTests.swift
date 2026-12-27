import Network
import XCTest
@testable import LeogotoDropKit

@MainActor
final class PushIntegrationTests: XCTestCase {
    private var root: URL!

    func testSenderModeFiltering() async {
        XCTAssertTrue(DropTransferMode.onLocalSubnet("127.0.0.1", interfaces: ["lo0"]))
        XCTAssertTrue(DropTransferMode.onLocalSubnet("::1", interfaces: ["lo0"]))
        XCTAssertFalse(DropTransferMode.onLocalSubnet("192.0.2.1", interfaces: ["lo0"]))
        XCTAssertFalse(DropNetwork.tcp(.lan).includePeerToPeer)
        XCTAssertTrue(DropNetwork.tcp(.p2p).includePeerToPeer)
        XCTAssertFalse(DropTransferMode.lan.allows("awdl0"))
        XCTAssertTrue(DropTransferMode.lan.allows("en0"))
        XCTAssertTrue(DropTransferMode.p2p.allows("awdl0"))
        XCTAssertFalse(DropTransferMode.p2p.allows("en0"))
        let address = NWEndpoint.hostPort(host: "127.0.0.1", port: 59100)
        XCTAssertTrue(DropNetwork.connections([address], mode: .p2p).isEmpty)
        let nearby = DropNearbyDiscovery.route(UUID().uuidString)
        let candidates = DropNetwork.connections([nearby, nearby, address], mode: .p2p)
        XCTAssertEqual(candidates.map(\.endpoint), [nearby])
        XCTAssertFalse(DropTransferMode.p2p.permits(nil))
        XCTAssertEqual(DropNetwork.connections([address, address], mode: .smart).count, 1)
    }

    func testPeerNetworkingAlsoAllowsLAN() async {
        let parameters = DropNetwork.tcp()
        XCTAssertTrue(parameters.includePeerToPeer)
        XCTAssertEqual(parameters.requiredInterfaceType, .other)
        XCTAssertNil(parameters.requiredInterface)
    }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoDropPush-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    func testIosClientPushesFileToReceiver() async throws {
        let paths = DropPaths(
            shareRoot: root.appendingPathComponent("Share", isDirectory: true),
            acceptRoot: root.appendingPathComponent("Accept", isDirectory: true)
        )
        let library = DropLibrary(paths: paths)
        await library.start()
        library.pair(
            DropDevice(
                id: "IOS-TEST",
                name: "iPhone 测试机",
                kind: .phone,
                rootPath: "Documents/LeoDrop",
                isLocal: false,
                isOnline: true,
                lastSeenAt: Date()
            )
        )

        let messages = DropMessageStore(
            paths: paths,
            deviceID: "MAC-TEST",
            deviceName: "Mac 测试机"
        )
        let engine = DropSyncEngine(library: library, messages: messages)
        engine.start()
        defer { engine.stop() }

        var port: UInt16?
        for _ in 0..<100 {
            if let listening = engine.listeningPort {
                port = listening
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if port == nil {
            print("engine error=\(engine.errorMessage ?? "-") broadcasting=\(engine.isBroadcasting)")
        }
        let listeningPort = try XCTUnwrap(port)

        // 发现服务无需配对，但未配对的请求不能获取清单或读写内容。
        for method in [SyncMethod.hello, .manifest, .fetchFile, .pullMessages, .pushMessage] {
            let channel = FrameChannel(connection: NWConnection(
                host: "127.0.0.1", port: try XCTUnwrap(NWEndpoint.Port(rawValue: listeningPort)),
                using: DropNetwork.tcp()
            ))
            defer { channel.close() }
            try await channel.start(timeout: 3)
            try await channel.sendJSON(SyncRequest(method: method.rawValue, deviceID: "UNPAIRED-TEST"))
            let response = try await channel.receiveJSON(SyncResponse.self)
            XCTAssertEqual(response.ok, method == .hello)
            XCTAssertNil(response.manifest)
            if method != .hello { XCTAssertEqual(response.error, "请先配对") }
        }

        // 本机只允许 P2P 发出时，仍接受从普通本地连接发来的内容。
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: DropTransferMode.key)
        defer { defaults.set(previous, forKey: DropTransferMode.key) }
        defaults.set("p2p", forKey: DropTransferMode.key)
        let portValue = try XCTUnwrap(NWEndpoint.Port(rawValue: listeningPort))
        let incoming = FrameChannel(routes: [
            .hostPort(host: "127.0.0.1", port: portValue),
            .hostPort(host: "127.0.0.1", port: 1)
        ], mode: .smart)
        defer { incoming.close() }
        try await incoming.start(timeout: 3)
        try await incoming.sendJSON(SyncRequest(method: "pushMessage", text: "incoming", deviceID: "IOS-TEST"))
        let ack = try await incoming.receiveJSON(SyncResponse.self)
        XCTAssertTrue(ack.ok)
        try await incoming.sendJSON(SyncRequest(method: "pullMessages", deviceID: "IOS-TEST"))
        let denied = try await incoming.receiveJSON(SyncResponse.self)
        XCTAssertFalse(denied.ok)
        XCTAssertNil(denied.messages)
        defaults.set("lan", forKey: DropTransferMode.key)
        let client = DropPushClient(localDeviceID: "IOS-TEST", localDeviceName: "iPhone 测试机")

        let payload = Data(repeating: 0x5A, count: 3 * 1024 * 1024)
        let source = root.appendingPathComponent("payload.bin")
        try payload.write(to: source)

        // 只靠配对时落下的 host/port，不依赖 Bonjour 端点。
        try await client.push(
            fileAt: source,
            relativePath: "payload.bin",
            to: "MAC-TEST",
            host: "127.0.0.1",
            port: listeningPort
        ) { _ in }

        let enumerator = FileManager.default.enumerator(
            at: paths.acceptRoot,
            includingPropertiesForKeys: nil
        )
        var acceptedURL: URL?
        while let url = enumerator?.nextObject() as? URL {
            if url.lastPathComponent == "payload.bin" {
                acceptedURL = url
                break
            }
        }
        let fileURL = try XCTUnwrap(acceptedURL)
        XCTAssertEqual(try Data(contentsOf: fileURL), payload)
    }

    func testMacPushesFileAndMessageToIPhoneResponder() async throws {
        let accept = root.appendingPathComponent("iPhoneAccept", isDirectory: true)
        try FileManager.default.createDirectory(at: accept, withIntermediateDirectories: true)

        var receivedFile: URL?
        var receivedMessage: String?
        let responder = DropPresenceResponder(
            deviceID: "IOS-TEST",
            deviceName: "iPhone 测试机",
            rootPath: "Documents/LeoDrop",
            preferredPort: 59217
        )
        responder.acceptRoot = accept
        responder.acceptsSender = { _ in true }
        responder.onFileReceived = { receivedFile = $0 }
        responder.onMessage = { receivedMessage = $0.text }
        responder.start()
        defer { responder.stop() }

        var port: UInt16?
        for _ in 0..<100 {
            if let listening = responder.listeningPort {
                port = listening
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let listeningPort = try XCTUnwrap(port)

        let client = DropPushClient(localDeviceID: "MAC-TEST", localDeviceName: "Mac 测试机")
        client.addManualPeer(
            id: "IOS-TEST",
            name: "iPhone 测试机",
            host: "127.0.0.1",
            port: listeningPort
        )

        // presence 必须拿到对端应答；仅握着地址不算在线。
        let reachable = await client.sendPresence(to: "IOS-TEST")
        XCTAssertTrue(reachable)
        // 应答身份必须和配对身份一致，避免旧地址连到别的设备也显示在线。
        let matched = await client.sendPresence(to: "IOS-TEST", expectedDeviceID: "IOS-TEST")
        XCTAssertTrue(matched)
        let mismatched = await client.sendPresence(to: "IOS-TEST", expectedDeviceID: "OTHER")
        XCTAssertFalse(mismatched)
        // 模拟器里 127.0.0.1 可能连回自己：同一个 deviceID 的应答不能算对端在线。
        let loopbackClient = DropPushClient(localDeviceID: "IOS-TEST", localDeviceName: "自己")
        loopbackClient.addManualPeer(
            id: "IOS-TEST",
            name: "自己",
            host: "127.0.0.1",
            port: listeningPort
        )
        let loopback = await loopbackClient.sendPresence(to: "IOS-TEST")
        XCTAssertFalse(loopback)

        let payload = Data(repeating: 0x33, count: 2 * 1024 * 1024)
        let source = root.appendingPathComponent("mac-to-iphone.bin")
        try payload.write(to: source)
        try await client.push(
            fileAt: source,
            relativePath: "mac-to-iphone.bin",
            to: "IOS-TEST"
        ) { _ in }

        let fileURL = try XCTUnwrap(receivedFile)
        XCTAssertEqual(try Data(contentsOf: fileURL), payload)
        XCTAssertTrue(fileURL.path.contains("Mac 测试机"))

        try await client.pushMessage(
            id: UUID().uuidString,
            text: "Mac 到 iPhone",
            sentAt: Date(),
            to: "IOS-TEST"
        )
        for _ in 0..<50 where receivedMessage == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(receivedMessage, "Mac 到 iPhone")

        // Exercise the Mac outbox's real engine, including its task-local cancellation timer.
        let paths = DropPaths(shareRoot: root.appendingPathComponent("MacShare"),
                              acceptRoot: root.appendingPathComponent("MacAccept"))
        let library = DropLibrary(paths: paths)
        await library.start()
        library.pair(DropDevice(id: "IOS-TEST", name: "Phone", kind: .phone,
                                rootPath: "Documents/LeoDrop", isLocal: false,
                                isOnline: true, lastSeenAt: Date()))
        library.noteContact(deviceID: "IOS-TEST", host: "127.0.0.1", port: listeningPort)
        let store = DropMessageStore(paths: paths, deviceID: library.localDevice.id, deviceName: "Mac")
        let engine = DropSyncEngine(library: library, messages: store)
        receivedFile = nil
        let fileAttempt = DropSendAttempt(id: UUID().uuidString, deviceID: "IOS-TEST")
        let fileError = await DropSendAttempt.$current.withValue(fileAttempt) {
            await engine.sendFile(at: source, to: "IOS-TEST") { _ in }
        }
        XCTAssertNil(fileError)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(receivedFile)), payload)
        let textAttempt = DropSendAttempt(id: UUID().uuidString, deviceID: "IOS-TEST")
        let textError = await DropSendAttempt.$current.withValue(textAttempt) {
            await engine.sendText("Mac outbox", to: "IOS-TEST")
        }
        XCTAssertNil(textError)
        XCTAssertEqual(receivedMessage, "Mac outbox")

        responder.stop()
        let stillReachable = await client.sendPresence(to: "IOS-TEST")
        XCTAssertFalse(stillReachable)
    }
}
