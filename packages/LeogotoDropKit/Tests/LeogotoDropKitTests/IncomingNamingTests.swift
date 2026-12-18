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
