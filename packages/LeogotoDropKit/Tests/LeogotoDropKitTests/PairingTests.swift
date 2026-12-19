import XCTest
@testable import LeogotoDropKit

@MainActor
final class PairingTests: XCTestCase {
    func testRePairByCodeAndApproval() async throws {
        XCTAssertEqual(DropSyncEngine.pairingCodeLifetime, 86400)
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let paths = DropPaths(shareRoot: root.appendingPathComponent("Share"), acceptRoot: root.appendingPathComponent("Accept"))
        let defaults = UserDefaults.standard
        let keys = ["leodrop.paired.devices.v1", "leodrop.paired.snapshots.v1",
                    "leodrop.pairing.code.v1", "leodrop.pairing.code.issuedAt.v1"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
            DropLibrary.saveAlias(nil, for: id)
            DropFileAccess.record(id, revoked: false)
            try? FileManager.default.removeItem(at: root)
        }
        let library = DropLibrary(paths: paths)
        let messages = DropMessageStore(paths: paths, deviceID: library.localDevice.id, deviceName: "Mac")
        let engine = DropSyncEngine(library: library, messages: messages)
        let phone = DropPresenceResponder(deviceID: id, deviceName: "Phone", rootPath: root.path, preferredPort: 0)
        var accepted = [String]()
        phone.onPairAccepted = { accepted.append($0.deviceID) }
        phone.start()
        defer { phone.stop() }
        for _ in 0..<100 where phone.listeningPort == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        let port = try XCTUnwrap(phone.listeningPort)
        let peer = DropDevice(id: id, name: "Phone", kind: .phone, rootPath: root.path, isLocal: false,
                              isOnline: true, lastSeenAt: Date(), lastKnownHost: "127.0.0.1", lastKnownPort: port)
        library.pair(peer)
        library.renameDevice(id: id, to: "My phone")
        phone.showPairingCode()
        let code = phone.pairingCode
        XCTAssertEqual(code.count, 6)
        _ = try await engine.requestPairNearby(id: id, code: code)
        XCTAssertEqual(accepted, [library.localDevice.id])
        XCTAssertTrue(phone.pairingCode.isEmpty)
        engine.unpair(id: id)
        XCTAssertFalse(library.isPaired(id))
        library.updateRemoteDevice(peer)
        do {
            _ = try await engine.requestPairNearby(id: id, code: code)
            XCTFail("Used code accepted")
        } catch { XCTAssertFalse(library.isPaired(id)) }
        for allow in [false, true] {
            let request = Task { try await engine.requestPairNearby(id: id) }
            for _ in 0..<100 where phone.pendingPairRequest == nil { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertNotNil(phone.pendingPairRequest)
            phone.resolvePairRequest(accept: allow)
            do {
                _ = try await request.value
                XCTAssertTrue(allow)
            } catch { if allow { throw error } }
            XCTAssertEqual(library.isPaired(id), allow)
        }
        XCTAssertEqual(accepted.count, 2)
        XCTAssertEqual(library.remoteDevices.filter { $0.id == id }.map(\.displayName), ["My phone"])
        XCTAssertTrue(library.remoteDevices.first { $0.id == id }?.lastKnownHost?.hasPrefix("127.0.0.1") == true)

        // Reverse the roles. The Mac has revoked the phone but the phone remembers the Mac.
        engine.unpair(id: id)
        defaults.set("123456", forKey: keys[2])
        defaults.set(Date().addingTimeInterval(-86401), forKey: keys[3])
        engine.start()
        defer { engine.stop() }
        let expiry = try XCTUnwrap(engine.pairingCodeExpiresAt)
        XCTAssertEqual(expiry.timeIntervalSinceNow, 86400, accuracy: 5)
        for _ in 0..<100 where engine.listeningPort == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        let macID = library.localDevice.id
        let client = DropPushClient(localDeviceID: id, localDeviceName: "Phone")
        client.localListenPort = port
        client.addManualPeer(id: macID, name: "Mac", host: "127.0.0.1", port: try XCTUnwrap(engine.listeningPort))
        let result = try await client.pair(peerID: macID, code: engine.pairingCode)
        XCTAssertEqual(result.deviceID, macID)
        XCTAssertTrue(library.isPaired(id))
        engine.unpair(id: id)
        let pending = Task { try await client.requestPair(peerID: macID) }
        for _ in 0..<100 where engine.pendingPairRequest == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(engine.pendingPairRequest?.deviceID, id)
        engine.resolvePendingPairRequest(accept: true)
        _ = try await pending.value
        XCTAssertTrue(library.isPaired(id))
        XCTAssertEqual(library.remoteDevices.first { $0.id == id }?.displayName, "My phone")
    }
}
