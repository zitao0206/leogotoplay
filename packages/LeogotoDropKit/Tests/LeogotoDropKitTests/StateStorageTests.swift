import XCTest
@testable import LeogotoDropKit

/// 状态文件挪出 `Share` 之后的位置、老文件迁移，以及接收目录整理不再按文件名乱认设备。
@MainActor
final class StateStorageTests: XCTestCase {
    private var root: URL!
    private var fm: FileManager { .default }

    override func setUp() async throws {
        root = fm.temporaryDirectory
            .appendingPathComponent("LeogotoDropState-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? fm.removeItem(at: root) }
        root = nil
    }

    private func makePaths() -> DropPaths {
        DropPaths(
            shareRoot: root.appendingPathComponent("Share", isDirectory: true),
            acceptRoot: root.appendingPathComponent("Accept", isDirectory: true)
        )
    }

    func testOfflineDeviceRemovalSurvivesRestartAndRestoresOnDelivery() throws {
        let paths = makePaths()
        let device = DropDevice(id: "offline-test", name: "Offline phone", kind: .phone,
                                rootPath: "Documents", isLocal: false, isOnline: false, lastSeenAt: Date())
        let library = DropLibrary(paths: paths)
        library.updateRemoteDevice(device)
        let path = try library.acceptIncomingFile(Data([1]), relativePath: "a.txt", byteCount: 1, senderID: device.id)
        try library.removeIncomingFolder(for: device.id, deleteFiles: false)
        XCTAssertFalse(library.visibleTransferDevices.contains { $0.id == device.id })
        XCTAssertTrue(fm.fileExists(atPath: paths.acceptURL(forRelativePath: path).path))
        let restored = DropLibrary(paths: paths)
        restored.updateRemoteDevice(device)
        XCTAssertFalse(restored.visibleTransferDevices.contains { $0.id == device.id })
        restored.restoreIncomingFolder(for: device.id)
        XCTAssertTrue(restored.visibleTransferDevices.contains { $0.id == device.id })
        try restored.removeIncomingFolder(for: device.id, deleteFiles: true)
        XCTAssertFalse(fm.fileExists(atPath: paths.acceptURL(forRelativePath: path).path))
        XCTAssertFalse(restored.visibleTransferDevices.contains { $0.id == device.id })
        _ = try restored.acceptIncomingFile(Data([2]), relativePath: "b.txt", byteCount: 1, senderID: device.id)
        XCTAssertTrue(restored.visibleTransferDevices.contains { $0.id == device.id })
    }

    func testStateFilesLiveOutsideShareRoot() throws {
        let paths = makePaths()
        let library = DropLibrary(paths: paths)
        _ = try library.acceptIncomingFile(
            Data("x".utf8), relativePath: "a.txt", byteCount: 1, senderID: "DEV-1"
        )

        XCTAssertTrue(fm.fileExists(atPath: paths.stateFile.path))
        XCTAssertFalse(fm.fileExists(atPath: paths.root.appendingPathComponent(".drop-state.json").path))

        let store = DropMessageStore(paths: paths, deviceID: "DEV-1", deviceName: "Mac")
        store.send("hello")
        XCTAssertTrue(fm.fileExists(atPath: paths.messagesFile.path))
        XCTAssertFalse(fm.fileExists(atPath: paths.root.appendingPathComponent(".messages.json").path))
    }

    func testLegacyStateFileMigratesIntoStateFolder() throws {
        let paths = makePaths()
        try fm.createDirectory(at: paths.root, withIntermediateDirectories: true)
        var legacy = DropState.makeFresh()
        legacy.deviceName = "迁移来的"
        legacy.receivedFrom = ["老键/旧文件.txt": "DEV-OLD"]
        let data = try JSONEncoder.drop.encode(legacy)
        try data.write(to: paths.legacyStateFile)

        let library = DropLibrary(paths: paths)

        XCTAssertEqual(library.state.deviceName, "迁移来的")
        XCTAssertTrue(fm.fileExists(atPath: paths.stateFile.path))
        XCTAssertFalse(fm.fileExists(atPath: paths.legacyStateFile.path))
    }

    /// 两台设备各有一个 `photo.jpg`，老状态里只留了文件名键。整理时不能凭文件名
    /// 把另一台的文件搬进第一台的目录。
    func testReconcileKeepsSameNamedFilesOnTheirOwnDevices() throws {
        let paths = makePaths()
        var state = DropState.makeFresh()
        state.receivedFrom = ["photo.jpg": "DEV-A"]
        try fm.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        try JSONEncoder.drop.encode(state).write(to: paths.stateFile)

        let library = DropLibrary(paths: paths)
        library.updateRemoteDevice(
            DropDevice(id: "DEV-A", name: "Mac A", kind: .mac, rootPath: "~/A", isLocal: false, isOnline: true)
        )
        library.updateRemoteDevice(
            DropDevice(id: "DEV-B", name: "Mac B", kind: .mac, rootPath: "~/B", isLocal: false, isOnline: true)
        )

        for folder in ["Mac A", "Mac B"] {
            let dir = paths.acceptRoot.appendingPathComponent(folder, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(folder.utf8).write(to: dir.appendingPathComponent("photo.jpg"))
            try FileManager.default.setAttributes(
                [.modificationDate: Date()], ofItemAtPath: dir.appendingPathComponent("photo.jpg").path
            )
        }

        library.reconcileIncomingLayout()

        XCTAssertTrue(fm.fileExists(atPath: paths.acceptRoot.appendingPathComponent("Mac A/photo.jpg").path))
        XCTAssertTrue(fm.fileExists(atPath: paths.acceptRoot.appendingPathComponent("Mac B/photo.jpg").path))
        XCTAssertEqual(library.state.receivedFrom["Mac A/photo.jpg"], "DEV-A")
        XCTAssertEqual(library.state.receivedFrom["Mac B/photo.jpg"], "DEV-B")
    }

    /// 同名的两份文件大小一样但内容不同，必须算冲突；内容一样才是重复投递。
    func testSameSizeDifferentContentCountsAsConflict() throws {
        let paths = makePaths()
        let library = DropLibrary(paths: paths)

        _ = try library.acceptIncomingFile(
            Data("abcd".utf8), relativePath: "x.txt", byteCount: 4, senderID: "DEV-1"
        )
        _ = try library.acceptIncomingFile(
            Data("wxyz".utf8), relativePath: "x.txt", byteCount: 4, senderID: "DEV-1"
        )
        XCTAssertEqual(library.state.conflicts.count, 1)
    }

    func testSameSizeSameContentIsSilentDuplicate() throws {
        let paths = makePaths()
        let library = DropLibrary(paths: paths)

        _ = try library.acceptIncomingFile(
            Data("abcd".utf8), relativePath: "x.txt", byteCount: 4, senderID: "DEV-1"
        )
        _ = try library.acceptIncomingFile(
            Data("abcd".utf8), relativePath: "x.txt", byteCount: 4, senderID: "DEV-1"
        )
        XCTAssertTrue(library.state.conflicts.isEmpty)
    }
}
