import XCTest
@testable import LeogotoDropKit

@MainActor
final class MacDiscoveryTests: XCTestCase {
    func testProximityIdentityAndRouteWithoutIPAddress() async {
        let id = UUID().uuidString
        let info = ["id": id, "name": "Nearby iPhone", "kind": "phone"]
        XCTAssertNil(DropNearbyDiscovery.peer(info, excluding: id))
        XCTAssertNil(DropNearbyDiscovery.peer(["id": "invalid"], excluding: "mac"))
        let phone = DropNearbyDiscovery.peer(info, excluding: "mac")
        XCTAssertEqual(phone?.id, id)
        XCTAssertNil(phone?.host)
        guard case let .service(name, type, _, scope) = DropNearbyDiscovery.route(id) else {
            return XCTFail("Expected service discovery without a LAN address")
        }
        XCTAssertEqual(name, DropBonjourName.make(deviceID: id))
        XCTAssertEqual(type, DropPresenceResponder.serviceType)
        XCTAssertNil(scope)
        XCTAssertTrue(DropNetwork.tcp().includePeerToPeer)
    }

    func testNearbyAdvertiserWithoutSubnetScan() async throws {
        let mac = DropNearbyDiscovery()
        let phone = DropNearbyDiscovery()
        let phoneID = UUID().uuidString
        var discovered: DropPeerInfo?
        defer { mac.stop(); phone.stop() }
        mac.start(id: UUID().uuidString, name: "Mac", kind: "mac") { discovered = $0[phoneID] }
        phone.start(id: phoneID, name: "Nearby iPhone", kind: "phone") { _ in }
        for _ in 0..<100 where discovered == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(discovered?.name, "Nearby iPhone")
        XCTAssertNil(discovered?.host)
    }

    func testNearbyApprovalWithoutTCPListener() async throws {
        let mac = DropNearbyDiscovery()
        let phone = DropNearbyDiscovery()
        defer { mac.stop(); phone.stop() }
        let macID = UUID().uuidString
        let phoneID = UUID().uuidString
        let responder = DropPresenceResponder(deviceID: phoneID, deviceName: "Phone", rootPath: "/test")
        phone.responder = responder
        var accepted: String?
        responder.onPairAccepted = { accepted = $0.deviceID }
        var discovered = false
        mac.start(id: macID, name: "Mac", kind: "mac") { discovered = $0[phoneID] != nil }
        phone.start(id: phoneID, name: "Phone", kind: "phone") { _ in }
        for _ in 0..<100 where !discovered { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(discovered)
        let invitation = Task { try await mac.requestApproval(id: phoneID) }
        for _ in 0..<100 where responder.pendingPairRequest == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertNil(accepted)
        XCTAssertEqual(responder.pendingPairRequest?.deviceID, macID)
        responder.resolvePairRequest(accept: true)
        let peer = try await invitation.value
        XCTAssertEqual(peer?.id, phoneID)
        for _ in 0..<50 where accepted == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(accepted, macID)
    }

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

    func testPhoneCanAnnounceWithoutAdvertisingBonjour() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DropPaths(shareRoot: root.appendingPathComponent("Share"), acceptRoot: root.appendingPathComponent("Accept"))
        let library = DropLibrary(paths: paths)
        let macID = library.localDevice.id
        let engine = DropSyncEngine(library: library, messages: DropMessageStore(paths: paths, deviceID: macID, deviceName: "Mac"))
        engine.start()
        defer { engine.stop() }
        for _ in 0..<100 where engine.listeningPort == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        let id = UUID().uuidString
        let client = DropPushClient(localDeviceID: id, localDeviceName: "Nearby iPhone")
        client.localListenPort = 59123
        client.addManualPeer(id: macID, name: "Mac", host: "127.0.0.1", port: try XCTUnwrap(engine.listeningPort))
        client.announceToNearbyMacs(excluding: [])
        for _ in 0..<100 where !engine.nearbyDevices.contains(where: { $0.id == id }) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let peer = try XCTUnwrap(engine.nearbyDevices.first { $0.id == id })
        XCTAssertEqual(peer.name, "Nearby iPhone")
        XCTAssertEqual(peer.lastKnownPort, 59123)
        XCTAssertFalse(library.isPaired(id))
        engine.expireAnnouncements(now: Date().addingTimeInterval(25))
        XCTAssertFalse(engine.nearbyDevices.contains { $0.id == id })
    }
}
