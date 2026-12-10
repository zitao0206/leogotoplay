import XCTest
@testable import LeogotoPlayCore

final class TextTemplateTests: XCTestCase {
    func testFillReplacesAllSupportedArguments() {
        XCTAssertEqual(TextTemplate.fill("{1} 个视频 · {2}", [3, "1.2 MB"]), "3 个视频 · 1.2 MB")
        XCTAssertEqual(TextTemplate.fill("{2}/{1}", ["A", "B"]), "B/A")
    }

    func testFillKeepsUnknownOrOutOfRangePlaceholders() {
        XCTAssertEqual(TextTemplate.fill("{0} {3} {x}", ["A"]), "{0} {3} {x}")
        XCTAssertEqual(TextTemplate.fill("plain", []), "plain")
    }

    func testEnglishSingularization() {
        XCTAssertEqual(TextTemplate.singularizeEnglish("1 videos"), "1 video")
        XCTAssertEqual(TextTemplate.singularizeEnglish("1 folders · 2 videos"), "1 folder · 2 videos")
        XCTAssertEqual(TextTemplate.singularizeEnglish("21 videos"), "21 videos")
    }
}

final class LanguageModelTests: XCTestCase {
    func testAllLanguagesHaveUniqueStableIDs() {
        XCTAssertEqual(AppLanguage.allCases.map(\.rawValue), ["en", "zh", "de", "fr", "es"])
        XCTAssertEqual(Set(AppLanguage.allCases.map(\.id)).count, AppLanguage.allCases.count)
        XCTAssertEqual(AppLanguage.selectionOrder, [.en, .de, .fr, .es, .zh])
    }

    func testNativeDisplayNamesAreNotTranslated() {
        XCTAssertEqual(AppLanguage.en.displayName, "English")
        XCTAssertEqual(AppLanguage.zh.displayName, "中文")
        XCTAssertEqual(AppLanguage.de.displayName, "Deutsch")
        XCTAssertEqual(AppLanguage.fr.displayName, "Français")
        XCTAssertEqual(AppLanguage.es.displayName, "Español")
    }
}

final class ModelAndDateTests: XCTestCase {
    func testVideoDisplayNameUsesPhysicalExtension() {
        let item = VideoItem(title: "旅行", fileName: "abc.MP4")
        XCTAssertEqual(item.displayNameWithExtension, "旅行.MP4")
        let noExtension = VideoItem(title: "无扩展名", fileName: "abc")
        XCTAssertEqual(noExtension.displayNameWithExtension, "无扩展名")
    }

    func testLibrarySnapshotRoundTrips() throws {
        let folder = VideoFolder(name: "根目录文件夹")
        let item = VideoItem(title: "示例", fileName: "sample.mp4", folderID: folder.id, duration: 3.5)
        let data = try JSONEncoder().encode(LibrarySnapshot(folders: [folder], videos: [item]))
        let decoded = try JSONDecoder().decode(LibrarySnapshot.self, from: data)
        XCTAssertEqual(decoded.folders, [folder])
        XCTAssertEqual(decoded.videos, [item])
    }

    func testDateTextUsesStablePOSIXFormat() {
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 29
        components.timeZone = TimeZone(secondsFromGMT: 0)
        let date = Calendar(identifier: .gregorian).date(from: components)!
        XCTAssertEqual(DateText.ymd(date), "2026-11-29")
    }
}

@MainActor
final class LibraryStoreTests: XCTestCase {
    private func makeStore() -> (LibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlayCoreTests-\(UUID().uuidString)", isDirectory: true)
        let files = VideoFileStore(root: root)
        return (LibraryStore(loadFromDisk: false, files: files), root)
    }

    func testCreateFolderRejectsBlankAndCreatesNestedFolder() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertNil(store.createFolder(named: "   "))
        XCTAssertEqual(store.lastErrorMessage, "文件夹名称不能为空")

        let parent = try XCTUnwrap(store.createFolder(named: "旅行"))
        XCTAssertEqual(store.rootFolders.map(\.id), [parent.id])
        let child = try XCTUnwrap(store.createFolder(named: "日本", parentID: parent.id))
        XCTAssertEqual(store.subfolders(in: parent.id).map(\.id), [child.id])
        XCTAssertEqual(store.folderPath(for: child.id), "旅行 / 日本")
        XCTAssertEqual(store.totalVideoCount(in: parent.id), 0)
    }

    func testMoveFolderRejectsCycles() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B", parentID: a.id))
        store.moveFolder(a.id, to: b.id)
        XCTAssertEqual(store.lastErrorMessage, "不能把文件夹移动到它自己或它的子文件夹里")
        XCTAssertNil(store.folder(with: a.id)?.parentID)

        store.moveFolder(b.id, to: nil)
        XCTAssertNil(store.folder(with: b.id)?.parentID)
        XCTAssertEqual(Set(store.rootFolders.map(\.id)), Set([a.id, b.id]))
    }

    func testDeleteFolderRemovesWholeSubtree() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let a = try XCTUnwrap(store.createFolder(named: "A"))
        let b = try XCTUnwrap(store.createFolder(named: "B", parentID: a.id))
        let c = try XCTUnwrap(store.createFolder(named: "C", parentID: b.id))
        XCTAssertEqual(Set(store.descendantFolderIDs(of: a.id)), Set([b.id, c.id]))
        store.deleteFolder(a.id, deleteVideos: false)
        XCTAssertTrue(store.folders.isEmpty)
    }

    func testDuplicateVideoCopiesFileAndThumbnailIntoFolder() async throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = try XCTUnwrap(store.createFolder(named: "目标"))
        let fileName = store.files.makeFileName(fileExtension: "mp4")
        let sourceURL = store.files.videoURL(for: fileName)
        try Data("source-video".utf8).write(to: sourceURL)
        let thumbnailName = "\(UUID().uuidString).jpg"
        try Data("thumb".utf8).write(to: store.files.thumbnailURL(named: thumbnailName))
        let original = VideoItem(
            title: "原视频", fileName: fileName, duration: 2.5,
            fileSize: 12, source: .files, thumbnailName: thumbnailName
        )
        store.videos = [original]

        let copy = try await store.duplicateVideo(original.id, to: folder.id)

        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertNotEqual(copy.fileName, original.fileName)
        XCTAssertEqual(copy.folderID, folder.id)
        XCTAssertEqual(copy.title, original.title)
        XCTAssertEqual(copy.duration, original.duration)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.files.videoURL(for: copy.fileName).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.files.thumbnailURL(named: try XCTUnwrap(copy.thumbnailName)).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.files.thumbnailURL(named: thumbnailName).path
        ))
        XCTAssertEqual(store.videos.map(\.id), [copy.id, original.id])
    }

    func testPersistenceRoundTripThroughInjectedStore() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlayCoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = VideoFileStore(root: root)
        let store = LibraryStore(loadFromDisk: false, files: files)
        let folder = try XCTUnwrap(store.createFolder(named: "持久化"))
        try await Task.sleep(nanoseconds: 300_000_000)

        let reloaded = LibraryStore(files: files)
        XCTAssertEqual(reloaded.folder(with: folder.id)?.name, "持久化")
    }
}

@MainActor
final class LibraryQueryTests: XCTestCase {
    private func seededStore() throws -> (LibraryStore, VideoFileStore, URL, [VideoFolder], [VideoItem]) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlayCoreTests-\(UUID().uuidString)", isDirectory: true)
        let files = VideoFileStore(root: root)
        let parent = VideoFolder(name: "旅行")
        let child = VideoFolder(name: "日本", parentID: parent.id)
        let first = VideoItem(
            title: "Tokyo Walk", fileName: "a.mp4", folderID: child.id,
            duration: 2.5, fileSize: 100,
            createdAt: Date(timeIntervalSince1970: 100), modifiedAt: Date(timeIntervalSince1970: 100)
        )
        let second = VideoItem(
            title: "北京", fileName: "b.mp4",
            duration: 7.5, fileSize: 300,
            createdAt: Date(timeIntervalSince1970: 200), modifiedAt: Date(timeIntervalSince1970: 300)
        )
        for name in ["a.mp4", "b.mp4"] {
            FileManager.default.createFile(atPath: files.videoURL(for: name).path, contents: Data([0]))
        }
        let snapshot = LibrarySnapshot(folders: [parent, child], videos: [first, second])
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: files.libraryFileURL)
        return (LibraryStore(files: files), files, root, [parent, child], [first, second])
    }

    func testQueriesSearchTotalsAndFolderDeleteKeepsVideos() throws {
        let (store, _, root, folders, videos) = try seededStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let (parent, child) = (folders[0], folders[1])
        let (first, second) = (videos[0], videos[1])

        XCTAssertEqual(store.videos(in: child.id).map(\.id), [first.id])
        XCTAssertEqual(store.uncategorizedVideos.map(\.id), [second.id])
        XCTAssertEqual(store.searchVideos(keyword: "tokyo").map(\.id), [first.id])
        XCTAssertEqual(store.searchVideos(keyword: "北京").map(\.id), [second.id])
        XCTAssertEqual(store.searchVideos(keyword: "  ").count, 2)
        XCTAssertEqual(store.totalSize, 400)
        XCTAssertEqual(store.totalDuration, 10)
        XCTAssertEqual(store.totalVideoCount(in: parent.id), 1)
        XCTAssertEqual(store.folderPath(for: child.id), "旅行 / 日本")

        store.deleteFolder(parent.id, deleteVideos: false)
        XCTAssertTrue(store.folders.isEmpty)
        XCTAssertEqual(store.videos.count, 2)
        XCTAssertNil(store.video(with: first.id)?.folderID)
    }
}
