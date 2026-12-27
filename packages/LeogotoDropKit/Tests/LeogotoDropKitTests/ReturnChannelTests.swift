import Foundation
import XCTest
@testable import LeogotoDropKit

@MainActor
final class ReturnChannelTests: XCTestCase {
    func testMacOutboxWithPhoneListenerDisabled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DropPaths(shareRoot: root.appendingPathComponent("share"),
                              acceptRoot: root.appendingPathComponent("in"))
        let library = DropLibrary(paths: paths)
        await library.start()
        let mac = library.localDevice.id
        let id = UUID().uuidString
        library.pair(DropDevice(id: id, name: "Phone", kind: .phone, rootPath: "/",
                                isLocal: false, isOnline: true, lastSeenAt: Date()))
        let store = DropMessageStore(paths: paths, deviceID: mac, deviceName: "Mac")
        let engine = DropSyncEngine(library: library, messages: store)
        engine.startListener(preferFixedPort: false)
        defer { engine.stop() }
        for _ in 0..<100 where engine.listeningPort == nil {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        let port = try XCTUnwrap(engine.listeningPort)
        let phone = DropPresenceResponder(deviceID: id, deviceName: "Phone", rootPath: "/")
        phone.acceptRoot = root.appendingPathComponent("inbox")
        phone.acceptsSender = { $0 == mac }
        var received: [String] = []
        var files: [URL] = []
        phone.onMessage = { received.append($0.text) }
        phone.onFileReceived = { files.append($0) }
        let client = DropPushClient(localDeviceID: id, localDeviceName: "Phone")
        client.enableNearbyApproval(using: phone)
        client.addManualPeer(id: mac, name: "Mac", host: "127.0.0.1", port: port)
        // Intentionally never start the phone listener. Only the phone can dial.
        XCTAssertNil(phone.listeningPort)
        func beat() async {
            let online = await client.sendPresence(to: mac, expectedDeviceID: mac)
            XCTAssertTrue(online)
        }
        await beat()
        await beat()
        let attempt = DropSendAttempt(id: UUID().uuidString, deviceID: id)
        let result = await DropSendAttempt.$current.withValue(attempt) {
            await engine.sendText("private test content", to: id)
        }
        XCTAssertNil(result)
        XCTAssertEqual(received, ["private test content"])
        let source = root.appendingPathComponent("private-file.bin")
        let size = ProcessInfo.processInfo.environment["LEODROP_LARGE_TEST"] == "1" ? 411_658_445 : 2_100_007
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let writer = try FileHandle(forWritingTo: source)
        for offset in stride(from: 0, to: size, by: 1 << 20) {
            try writer.write(contentsOf: Data(repeating: UInt8(truncatingIfNeeded: offset >> 20),
                                              count: min(size - offset, 1 << 20)))
        }
        try writer.close()
        let heartbeat = Task {
            try await Task.sleep(nanoseconds: 200_000_000)
            await beat()
        }
        let file = DropSendAttempt(id: UUID().uuidString, deviceID: id)
        let failure = await DropSendAttempt.$current.withValue(file) {
            await engine.sendFile(at: source, to: id) { _ in }
        }
        try await heartbeat.value
        XCTAssertNil(failure)
        XCTAssertEqual(files.count, 1)
        let copy = try XCTUnwrap(files.first)
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: source.path, andPath: copy.path))
        // Reconnecting to receive a file also triggers the phone's message pull.
        // The acknowledged text must not return, even without a local copy.
        let replay = try await client.pullMessages(from: mac)
        XCTAssertTrue(replay.isEmpty)
        let fresh = try XCTUnwrap(store.send("private test content", pendingDeviceIDs: [id]))
        let newMessages = try await client.pullMessages(from: mac)
        XCTAssertEqual(newMessages.map(\.id), [fresh.id])
        store.markDelivered(fresh.id, to: id)
        let nextPull = try await client.pullMessages(from: mac)
        XCTAssertTrue(nextPull.isEmpty)
        // A phone that revoked pairing after the heartbeat must not receive the queued text.
        await beat()
        phone.acceptsSender = { _ in false }
        let revoked = DropSendAttempt(id: UUID().uuidString, deviceID: id)
        let refusal = await DropSendAttempt.$current.withValue(revoked) {
            await engine.sendText("after revocation", to: id)
        }
        XCTAssertNotNil(refusal)
        XCTAssertEqual(received, ["private test content"])
        let log = DropTransferLog.snapshot()
        XCTAssertTrue(log.contains("rx " + file.traceID.uuidString.prefix(8) + " ack"))
        XCTAssertFalse(log.contains("private test content"))
        XCTAssertFalse(log.contains("private-file.bin"))
        XCTAssertFalse(log.contains(id))
    }
}
