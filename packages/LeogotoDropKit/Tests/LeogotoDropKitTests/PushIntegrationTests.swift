import XCTest
@testable import LeogotoDropKit

@MainActor
final class PushIntegrationTests: XCTestCase {
    private var root: URL!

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

        responder.stop()
        let stillReachable = await client.sendPresence(to: "IOS-TEST")
        XCTAssertFalse(stillReachable)
    }
}
