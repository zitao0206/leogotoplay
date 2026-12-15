import XCTest
@testable import LeogotoPoolKit

@MainActor
final class PoolStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPoolKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }

    private func makeSourceFile(name: String, extension ext: String, contents: String) throws -> URL {
        let url = root.appendingPathComponent("\(name).\(ext)")
        try Data(contents.utf8).write(to: url)
        return url
    }

    func testImportCopiesFileAndInfersKind() throws {
        let store = PoolStore(root: root, loadFromDisk: false)
        let audio = try makeSourceFile(name: "voice", extension: "mp3", contents: "0123456789")
        let added = try store.addFiles([audio])

        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added[0].kind, .audio)
        XCTAssertEqual(added[0].title, "voice")
        XCTAssertEqual(added[0].byteCount, 10)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: added[0]).path))
        XCTAssertEqual(store.items.first?.id, added[0].id)
    }

    func testDuplicateNamesDoNotOverwriteEachOther() throws {
        let store = PoolStore(root: root, loadFromDisk: false)
        let first = try makeSourceFile(name: "clip", extension: "mp4", contents: "a")
        let second = try makeSourceFile(name: "clip", extension: "mp4", contents: "b")
        let added = try store.addFiles([second, first])

        XCTAssertEqual(Set(added.map(\.fileName)).count, 2)
        XCTAssertEqual(store.items.count, 2)
    }

    func testDeleteRemovesFileAndPersistsIndex() throws {
        let store = PoolStore(root: root, loadFromDisk: false)
        let image = try makeSourceFile(name: "cover", extension: "png", contents: "image")
        let item = try XCTUnwrap(try store.addFiles([image]).first)
        let fileURL = store.url(for: item)

        store.delete(item)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))

        let reloaded = PoolStore(root: root)
        XCTAssertTrue(reloaded.items.isEmpty)
    }

    func testReloadRestoresIndex() throws {
        let store = PoolStore(root: root, loadFromDisk: false)
        let document = try makeSourceFile(name: "notes", extension: "md", contents: "# title")
        _ = try store.addFiles([document])

        let reloaded = PoolStore(root: root)
        XCTAssertEqual(reloaded.items.count, 1)
        XCTAssertEqual(reloaded.items.first?.kind, .document)
        XCTAssertEqual(reloaded.items.first?.byteCount, 7)
    }

    func testKindDetection() {
        XCTAssertEqual(PoolItem.Kind.from(fileExtension: "MOV"), .video)
        XCTAssertEqual(PoolItem.Kind.from(fileExtension: "m4a"), .audio)
        XCTAssertEqual(PoolItem.Kind.from(fileExtension: "heic"), .image)
        XCTAssertEqual(PoolItem.Kind.from(fileExtension: "pdf"), .document)
        XCTAssertEqual(PoolItem.Kind.from(fileExtension: "zip"), .other)
    }
}
