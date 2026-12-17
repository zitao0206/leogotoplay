import XCTest
@testable import LeogotoPoolKit

@MainActor
final class PushIntegrationTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPoolPush-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    func testIosClientPushesFileToReceiver() async throws {
        let paths = PoolPaths(
            shareRoot: root.appendingPathComponent("Share", isDirectory: true),
            acceptRoot: root.appendingPathComponent("Accept", isDirectory: true)
        )
        let library = PoolLibrary(paths: paths)
        await library.start()
        library.pair(
            PoolDevice(
                id: "IOS-TEST",
                name: "iPhone 测试机",
                kind: .phone,
                rootPath: "Documents/LeoPool",
                isLocal: false,
                isOnline: true,
                lastSeenAt: Date()
            )
        )

        let messages = PoolMessageStore(
            paths: paths,
            deviceID: "MAC-TEST",
            deviceName: "Mac 测试机"
        )
        let engine = PoolSyncEngine(library: library, messages: messages)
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

        let client = PoolPushClient(localDeviceID: "IOS-TEST", localDeviceName: "iPhone 测试机")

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
}
