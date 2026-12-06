import AVFoundation
import Foundation
import XCTest
@testable import LeogotoPlayCore

/// 「文档即库」：`Documents` 就是库根，App 里的建文件夹 / 改 / 移 / 删必须真实落在文件系统上。
@MainActor
final class DocumentLibraryTests: XCTestCase {
    var docs: URL!
    var files: VideoFileStore!
    var store: LibraryStore!

    override func setUpWithError() throws {
        docs = FileManager.default.temporaryDirectory
            .appendingPathComponent("doclib-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        files = VideoFileStore(root: docs.appendingPathComponent("LeoCool"), layout: .documentMirror)
        store = LibraryStore(loadFromDisk: false, files: files)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: docs)
    }

    private func exists(_ rel: String) -> Bool {
        FileManager.default.fileExists(atPath: files.libraryFileURL(relativePath: rel).path)
    }

    private func entries(_ rel: String) -> [String] {
        let url: URL = rel.isEmpty ? docs! : files.libraryFileURL(relativePath: rel)
        return ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    /// 造一段 0.3 秒的纯色视频，避免测试依赖外部素材。
    private func makeVideo(at url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64,
            ]
        )
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), 0x80, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        XCTAssertTrue(adaptor.append(buffer, withPresentationTime: .zero))
        input.markAsFinished()
        let done = expectation(description: "writer")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testCrudMirrorsFileSystem() async throws {
        // 1. 新建文件夹 → 真实目录
        let folder = try XCTUnwrap(store.createFolder(named: "旅行"))
        XCTAssertTrue(exists("旅行"))
        XCTAssertNil(folder.parentID)

        // 2. 导入视频进文件夹 → 真实文件
        let source = docs.appendingPathComponent("import-src.mp4")
        try makeVideo(at: source)
        let item = try await store.importVideo(
            fromTempURL: source,
            source: .files,
            folderID: folder.id,
            suggestedTitle: "海边"
        )
        XCTAssertEqual(item.relativePath, "旅行/海边.mp4")
        XCTAssertTrue(exists("旅行/海边.mp4"))
        XCTAssertEqual(store.videos.count, 1)

        // 3. 改名 → 文件跟着改名，id 不变
        store.renameVideo(item.id, to: "山间")
        XCTAssertTrue(exists("旅行/山间.mp4"))
        XCTAssertFalse(exists("旅行/海边.mp4"))
        XCTAssertEqual(store.videos.first?.id, item.id)

        // 3b. 改成同一个名字不该产生「山间 2.mp4」
        store.renameVideo(item.id, to: "山间")
        XCTAssertEqual(entries("旅行"), ["山间.mp4"])

        // 4. 移动到根目录
        store.moveVideo(item.id, to: nil)
        XCTAssertTrue(exists("山间.mp4"))
        XCTAssertEqual(store.videos.first?.folderID, nil)
        XCTAssertEqual(store.videos.first?.id, item.id)

        // 5. 嵌套文件夹
        let nested = try XCTUnwrap(store.ensureFolder(path: ["素材", "2026"]))
        XCTAssertTrue(exists("素材/2026"))
        XCTAssertEqual(store.folder(with: nested)?.parentID, store.folders.first { $0.name == "素材" }?.id)

        // 6. 删文件夹（保留视频）→ 视频回到根目录、目录消失、id 还在
        store.moveVideo(item.id, to: folder.id)
        XCTAssertTrue(exists("旅行/山间.mp4"))
        store.deleteFolder(folder.id, deleteVideos: false)
        XCTAssertFalse(exists("旅行"))
        XCTAssertTrue(exists("山间.mp4"))
        XCTAssertEqual(store.videos.first?.id, item.id)

        // 7. 删视频 → 文件消失
        store.deleteVideo(item.id)
        XCTAssertFalse(exists("山间.mp4"))
        XCTAssertTrue(store.videos.isEmpty)
    }

    func testReconcilePicksUpFilesDroppedIntoDocuments() async throws {
        // 外部（爱思助手 / 文件 App）直接往 Documents 里放目录和视频
        let folderURL = docs.appendingPathComponent("外部投放/子目录")
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try makeVideo(at: docs.appendingPathComponent("外部投放/子目录/嵌套.mp4"))
        try makeVideo(at: docs.appendingPathComponent("根目录片段.mp4"))

        let added = await store.importExternalVideos(root: docs)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(store.videos.count, 2)
        XCTAssertTrue(store.folders.contains { $0.name == "外部投放" })
        XCTAssertTrue(store.folders.contains { $0.name == "子目录" })
        let nestedID = store.folders.first { $0.name == "子目录" }?.id
        XCTAssertEqual(store.videos.first { $0.fileName == "嵌套.mp4" }?.folderID, nestedID)
    }

    /// V6.50：重启 App 后 id 必须稳定。文档库每次启动都从磁盘重建列表，
    /// 早期实现拿内存里的空列表当「上一条记录」，于是每个文件都拿到新 UUID，
    /// 按 id 存的播放位置 / 封面 / 收藏在重启后全部对不上。
    func testRestartKeepsVideoAndFolderIDs() async throws {
        let folder = try XCTUnwrap(store.createFolder(named: "旅行"))
        // 源文件放在库外，避免被当作「外部投放的视频」一并收编
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("restart-src-\(UUID().uuidString).mp4")
        try makeVideo(at: source)
        let item = try await store.importVideo(
            fromTempURL: source,
            source: .files,
            folderID: folder.id,
            suggestedTitle: "海边"
        )

        // 模拟冷启动：同一个磁盘目录，换一个全新的 store（内存为空）
        let reopened = LibraryStore(loadFromDisk: true, files: files)

        XCTAssertEqual(reopened.videos.count, 1)
        XCTAssertEqual(reopened.videos.first?.id, item.id)
        XCTAssertEqual(reopened.folders.first(where: { $0.name == "旅行" })?.id, folder.id)
        XCTAssertEqual(reopened.videos.first?.folderID, folder.id)
        XCTAssertEqual(reopened.videos.first?.relativePath, "旅行/海边.mp4")
    }

    func testFlatMediaIsMigratedIntoDocuments() throws {
        // 老布局：Media 平铺 + library.json 索引
        let media = files.mediaDirectory
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let legacyName = UUID().uuidString + ".mp4"
        try makeVideo(at: media.appendingPathComponent(legacyName))
        let folder = VideoFolder(name: "我的素材")
        let legacy = VideoItem(
            title: "外部导入",
            fileName: legacyName,
            folderID: folder.id,
            duration: 0,
            fileSize: 1,
            source: .files
        )
        let data = try JSONEncoder().encode(LibrarySnapshot(folders: [folder], videos: [legacy]))
        try data.write(to: files.libraryFileURL)

        let migrated = LibraryStore(loadFromDisk: true, files: files)
        XCTAssertEqual(migrated.videos.count, 1)
        XCTAssertEqual(migrated.videos.first?.relativePath, "我的素材/外部导入.mp4")
        XCTAssertEqual(migrated.videos.first?.id, legacy.id)
        XCTAssertTrue(exists("我的素材/外部导入.mp4"))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: media.path)) ?? [], [])
    }
}
