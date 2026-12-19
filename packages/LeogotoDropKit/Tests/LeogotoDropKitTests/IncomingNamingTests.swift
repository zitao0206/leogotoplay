import XCTest
@testable import LeogotoDropKit

@MainActor
final class IncomingNamingTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoDropNaming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    func testSandboxDownloadsLinkPreservesIncomingPathsAfterRestart() async throws {
        let downloads = root.appendingPathComponent("Downloads")
        let link = root.appendingPathComponent("ContainerWithLongerPathToDownloads")
        let fm = FileManager.default
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: downloads)
        let paths = DropPaths(shareRoot: root.appendingPathComponent("Share"),
                              acceptRoot: link.appendingPathComponent("LeoDrop"))
        let phone = DropDevice(id: "phone-test", name: "iPhone 16 Plus", kind: .phone,
                               rootPath: "Documents", isLocal: false, isOnline: true, lastSeenAt: Date())
        let writer = DropLibrary(paths: paths)
        writer.updateRemoteDevice(phone)
        for name in ["a.mov", "a.pdf"] {
            _ = try writer.acceptIncomingFile(Data([1]), relativePath: name, byteCount: 1, senderID: phone.id)
        }
        let reader = DropLibrary(paths: paths)
        reader.updateRemoteDevice(phone)
        await reader.scanIncoming()
        XCTAssertEqual(Set(reader.incomingFiles(from: phone.id).map(\.relativePath)),
                       ["iPhone 16 Plus/a.mov", "iPhone 16 Plus/a.pdf"])
    }

    func testDuplicateIncomingNamesGetNumberedSuffix() throws {
        let paths = DropPaths(
            shareRoot: root.appendingPathComponent("Share", isDirectory: true),
            acceptRoot: root.appendingPathComponent("Accept", isDirectory: true)
        )
        let library = DropLibrary(paths: paths)

        let first = try library.acceptIncomingFile(
            Data("one".utf8),
            relativePath: "WEERRT.mp4",
            byteCount: 3,
            senderID: "DEVICE-1"
        )
        let second = try library.acceptIncomingFile(
            Data("one".utf8),
            relativePath: "WEERRT.mp4",
            byteCount: 3,
            senderID: "DEVICE-1"
        )
        let third = try library.acceptIncomingFile(
            Data("different".utf8),
            relativePath: "WEERRT.mp4",
            byteCount: 9,
            senderID: "DEVICE-1"
        )

        // 未启动目录监听时，接收列表也必须立即包含三次投递。
        let inbox = library.incomingFiles(from: "DEVICE-1")
        XCTAssertEqual(inbox.count, 3)
        XCTAssertEqual(Set(inbox.map(\.relativePath)), Set([first, second, third]))
        XCTAssertTrue(library.incomingFiles(from: "OTHER").isEmpty)
        XCTAssertTrue(first.hasSuffix("/WEERRT.mp4"), first)
        XCTAssertTrue(second.hasSuffix("/WEERRT（1）.mp4"), second)
        XCTAssertTrue(third.hasSuffix("/WEERRT（2）.mp4"), third)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.acceptURL(forRelativePath: third).path
        ))
    }

    func testImportDuplicateNamesGetNumberedSuffix() async throws {
        let paths = DropPaths(
            shareRoot: root.appendingPathComponent("Share", isDirectory: true),
            acceptRoot: root.appendingPathComponent("Accept", isDirectory: true)
        )
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("src.mp4")
        try Data("x".utf8).write(to: source)

        let library = DropLibrary(paths: paths)
        let first = await library.importFiles([source])
        let second = await library.importFiles([source])

        XCTAssertEqual(first.first, "src.mp4")
        XCTAssertEqual(second.first, "src（1）.mp4")
    }
}
