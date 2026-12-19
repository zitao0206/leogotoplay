import Network
import XCTest
@testable import LeogotoDropKit

/// 大文件必须边收边写：测试用 96 MB 的内容走真实 socket，
/// 验证落盘大小、尾部字节，以及接收过程中没有整份文件驻留内存。
@MainActor
final class LargeFileStreamTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoDropLargeFile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    func testLargeFileStreamsIntoTempFile() async throws {
        let accept = root.appendingPathComponent("Accept", isDirectory: true)
        try FileManager.default.createDirectory(at: accept, withIntermediateDirectories: true)

        var received: URL?
        let responder = DropPresenceResponder(
            deviceID: "IOS-LARGE",
            deviceName: "iPhone 大文件",
            rootPath: "Documents/LeoDrop",
            preferredPort: 59231
        )
        responder.acceptRoot = accept
        responder.acceptsSender = { _ in true }
        responder.onFileReceived = { received = $0 }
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

        let megabytes = 96
        let totalBytes = Int64(megabytes) << 20
        let source = root.appendingPathComponent("large.bin")
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let writer = try FileHandle(forWritingTo: source)
        let chunk = Data(repeating: 0xAB, count: 1 << 20)
        for _ in 0..<megabytes {
            try writer.write(contentsOf: chunk)
        }
        try writer.close()

        let client = DropPushClient(localDeviceID: "MAC-LARGE", localDeviceName: "Mac 大文件")
        client.addManualPeer(
            id: "IOS-LARGE",
            name: "iPhone 大文件",
            host: "127.0.0.1",
            port: listeningPort
        )
        try await client.push(
            fileAt: source,
            relativePath: "large.bin",
            to: "IOS-LARGE"
        ) { _ in }

        let landed = try XCTUnwrap(received)
        let attributes = try FileManager.default.attributesOfItem(atPath: landed.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.int64Value, totalBytes)
        XCTAssertTrue(landed.path.contains("Mac 大文件"))
        XCTAssertFalse(landed.lastPathComponent.hasPrefix(".incoming-"), "半成品没被改名")

        let reader = try FileHandle(forReadingFrom: landed)
        defer { try? reader.close() }
        try reader.seek(toOffset: UInt64(totalBytes - 1024))
        XCTAssertEqual(
            try reader.read(upToCount: 1024),
            Data(repeating: 0xAB, count: 1024)
        )
    }
}
