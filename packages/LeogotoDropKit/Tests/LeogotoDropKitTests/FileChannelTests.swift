import XCTest
import Network
@testable import LeogotoDropKit

final class FileChannelTests: XCTestCase {
    @MainActor
    func testRepeatedSmartUploadsToPhoneResponder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = DropPresenceResponder(deviceID: UUID().uuidString, deviceName: "Test",
                                          rootPath: "/", preferredPort: 0)
        let sender = UUID().uuidString
        phone.acceptRoot = root
        phone.acceptsSender = { $0 == sender }
        phone.start()
        defer { phone.stop() }
        for _ in 0..<100 where phone.listeningPort == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let port = try XCTUnwrap(phone.listeningPort.flatMap { NWEndpoint.Port(rawValue: $0) })
        let routes: [NWEndpoint] = [.hostPort(host: "127.0.0.1", port: port)]
        let hello = FrameChannel(routes: routes)
        try await hello.start()
        defer { hello.close() }
        try await hello.sendJSON(SyncRequest(method: "hello"))
        let identity = try await hello.receiveJSON(SyncResponse.self)
        let target = try XCTUnwrap(identity.deviceID)
        for n in 0..<10 {
            let channel = try await FrameChannel.openFileChannel(routes: routes, sender: sender, target: target, mode: .smart)
            defer { channel.close() }
            let bytes = Data(repeating: UInt8(n), count: n.isMultiple(of: 2) ? 17 : 2_100_001)
            let name = "file-\(n).bin"
            try await channel.sendJSON(SyncRequest(method: "pushFile", path: name, byteCount: Int64(bytes.count),
                                                   deviceID: sender, deviceName: "Mac"))
            try await channel.sendFileBytes(bytes)
            let ack = try await channel.receiveJSON(SyncResponse.self)
            XCTAssertTrue(ack.ok)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Mac/" + name)), bytes)
        }
    }
}
