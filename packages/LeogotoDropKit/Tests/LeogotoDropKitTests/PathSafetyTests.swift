import XCTest
@testable import LeogotoDropKit

@MainActor
final class PathSafetyTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoDropPathSafety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    func testRejectsParentTraversal() {
        XCTAssertTrue(DropPaths.isSafeRelativePath("a/b.txt"))
        XCTAssertFalse(DropPaths.isSafeRelativePath("../escape.txt"))
        XCTAssertFalse(DropPaths.isSafeRelativePath("a/../../b.txt"))
        XCTAssertFalse(DropPaths.isSafeRelativePath("./a.txt"))
        XCTAssertFalse(DropPaths.isSafeRelativePath("/etc/passwd"))
        XCTAssertFalse(DropPaths.isSafeRelativePath("~/x"))
        XCTAssertFalse(DropPaths.isSafeRelativePath(""))
    }

    func testURLCannotEscapeRoot() {
        let paths = DropPaths(shareRoot: root.appendingPathComponent("Share"),
                             acceptRoot: root.appendingPathComponent("Accept"))
        let escaped = paths.url(forRelativePath: "../outside.txt").standardizedFileURL.path
        let base = paths.root.standardizedFileURL.path
        XCTAssertTrue(escaped == base || escaped.hasPrefix(base + "/"), "拼出来的路径跑出了共享根：\(escaped)")

        let acceptEscaped = paths.acceptURL(forRelativePath: "../../outside.txt").standardizedFileURL.path
        let acceptBase = paths.acceptRoot.standardizedFileURL.path
        XCTAssertTrue(acceptEscaped == acceptBase || acceptEscaped.hasPrefix(acceptBase + "/"))
    }

    func testDeviceFolderNameNeverDots() {
        XCTAssertEqual(DropPaths.deviceFolderName(from: ".."), "未知设备")
        XCTAssertEqual(DropPaths.deviceFolderName(from: "."), "未知设备")
        XCTAssertEqual(DropPaths.deviceFolderName(from: "  "), "未知设备")
        XCTAssertEqual(DropPaths.deviceFolderName(from: "a/b:c"), "a-b-c")
    }

    func testAcceptIncomingRejectsUnsafePath() throws {
        let paths = DropPaths(shareRoot: root.appendingPathComponent("Share"),
                             acceptRoot: root.appendingPathComponent("Accept"))
        let library = DropLibrary(paths: paths)
        XCTAssertThrowsError(
            try library.acceptIncomingFile(Data([1, 2, 3]), relativePath: "../evil.txt", byteCount: 3, senderID: "phone")
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("evil.txt").path))
    }

    func testImmediateRetentionWaitsForPendingTargets() {
        let now = Date()
        XCTAssertTrue(DropShareCleanup.shouldRemove(sentAt: now, policy: .immediate, now: now))
        XCTAssertFalse(
            DropShareCleanup.shouldRemove(
                sentAt: now, policy: .immediate, now: now, hasPendingDelivery: true
            )
        )
        XCTAssertFalse(DropShareCleanup.shouldRemove(sentAt: nil, policy: .immediate, now: now))
    }

    func testMacOnlySupportsManifest() {
        let mac = DropDevice(id: "m", name: "Mac", kind: .mac, rootPath: "~/LeoDrop")
        let phone = DropDevice(id: "p", name: "iPhone", kind: .phone, rootPath: "/LeoDrop")
        let pad = DropDevice(id: "i", name: "iPad", kind: .pad, rootPath: "/LeoDrop")
        XCTAssertTrue(mac.supportsManifest)
        XCTAssertFalse(phone.supportsManifest)
        XCTAssertFalse(pad.supportsManifest)
    }
}
