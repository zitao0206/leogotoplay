import XCTest
@testable import LeogotoDropKit

@MainActor
final class MessageReadStateTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoDropRead-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Share", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Accept", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    func testRepeatedAcknowledgementRecordsOneDeliveryWithoutPendingSync() async {
        let store = makeStore()
        let note = DropMessage(text: "Hello", senderDeviceID: "mac", senderName: "Mac", isMine: true)
        store.recordDelivery(note, to: "phone")
        store.recordDelivery(note, to: "phone")
        XCTAssertEqual(store.messages.filter { $0.id == note.id }.count, 1)
        XCTAssertEqual(store.messages.first { $0.id == note.id }?.deliveredCount, 1)
        XCTAssertTrue(store.messagesPending(for: "phone").isEmpty)
    }

    private func makeStore() -> DropMessageStore {
        let paths = DropPaths(
            shareRoot: root.appendingPathComponent("Share", isDirectory: true),
            acceptRoot: root.appendingPathComponent("Accept", isDirectory: true)
        )
        return DropMessageStore(paths: paths, deviceID: "MAC-TEST", deviceName: "Mac 测试机")
    }

    func testIncomingMessageStartsUnreadAndMarkAllReadPersists() throws {
        let store = makeStore()
        store.receive(
            id: UUID(),
            text: "未读消息",
            from: "IOS-TEST",
            deviceName: "iPhone 测试机",
            sentAt: Date()
        )

        XCTAssertEqual(store.incomingCount, 1)
        XCTAssertEqual(store.messages.last?.isRead, false)

        store.markAllRead()
        XCTAssertEqual(store.incomingCount, 0)
        XCTAssertEqual(store.messages.last?.isRead, true)

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.incomingCount, 0)
        XCTAssertEqual(reloaded.messages.last?.isRead, true)
    }

    func testOwnMessagesNeverCountAsUnread() throws {
        let store = makeStore()
        store.send("自己发的")
        XCTAssertEqual(store.incomingCount, 0)
        XCTAssertEqual(store.messages.last?.isRead, true)
    }

    func testUnreadAndMarkReadAreScopedPerDevice() throws {
        let store = makeStore()
        store.receive(
            id: UUID(),
            text: "来自 A",
            from: "IOS-A",
            deviceName: "iPhone A",
            sentAt: Date()
        )
        store.receive(
            id: UUID(),
            text: "来自 B",
            from: "IOS-B",
            deviceName: "iPhone B",
            sentAt: Date()
        )

        XCTAssertEqual(store.unreadCount(from: "IOS-A"), 1)
        XCTAssertEqual(store.unreadCount(from: "IOS-B"), 1)
        XCTAssertEqual(store.incomingCount, 2)

        store.markRead(from: "IOS-A")

        XCTAssertEqual(store.unreadCount(from: "IOS-A"), 0)
        XCTAssertEqual(store.unreadCount(from: "IOS-B"), 1)
        XCTAssertEqual(store.incomingCount, 1)

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.unreadCount(from: "IOS-A"), 0)
        XCTAssertEqual(reloaded.unreadCount(from: "IOS-B"), 1)
    }
}
