import XCTest
@testable import LeogotoDropKit

@MainActor
final class MacDiscoveryTests: XCTestCase {
    func testBonjourDiscoveryAfterRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DropPaths(shareRoot: root.appendingPathComponent("Share"), acceptRoot: root.appendingPathComponent("Accept"))
        let library = DropLibrary(paths: paths)
        let messages = DropMessageStore(paths: paths, deviceID: library.localDevice.id, deviceName: "Mac")
        let engine = DropSyncEngine(library: library, messages: messages)
        // A random port and non-UUID service name require Bonjour TXT discovery.
        let id = "probe-" + UUID().uuidString
        let phone = DropPresenceResponder(deviceID: id, deviceName: "Nearby phone", rootPath: "/test", preferredPort: 0)
        phone.start()
        engine.start()
        defer { engine.stop(); phone.stop() }
        engine.rescanSubnet()
        for _ in 0..<100 {
            if let peer = engine.nearbyDevices.first(where: { $0.id == id }) {
                XCTAssertEqual(peer.name, "Nearby phone")
                XCTAssertEqual(peer.kind, .phone)
                XCTAssertFalse(library.isPaired(id))
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail(engine.discoveryError ?? "No Bonjour result")
    }
}
