import Combine
import Foundation
@_exported import LeoCore

/// LeoPool 的本地素材池。
///
/// 记录和文件都放在应用自己的 Application Support 目录：
/// - `pool.json` 保存索引；
/// - `Media/` 保存导入后的文件副本。
/// 原文件被移动或删除不会影响池内素材。
@MainActor
public final class PoolStore: ObservableObject {
    public struct Paths: Sendable {
        public let root: URL
        public let mediaDirectory: URL
        public let indexFile: URL

        public init(root: URL) {
            self.root = root
            self.mediaDirectory = root.appendingPathComponent("Media", isDirectory: true)
            self.indexFile = root.appendingPathComponent("pool.json", isDirectory: false)
        }
    }

    public enum StoreError: LocalizedError {
        case notAFile(String)
        case createDirectoryFailed(String)
        case copyFailed(String)
        case saveFailed(String)

        public var errorDescription: String? {
            switch self {
            case .notAFile(let name):
                return "“\(name)” is not a file."
            case .createDirectoryFailed(let detail):
                return "Could not create the pool directory: \(detail)"
            case .copyFailed(let detail):
                return "Could not copy the file into the pool: \(detail)"
            case .saveFailed(let detail):
                return "Could not save the pool index: \(detail)"
            }
        }
    }

    @Published public private(set) var items: [PoolItem] = []
    @Published public private(set) var lastErrorMessage: String?

    public let paths: Paths
    private let fileManager: FileManager

    public init(root: URL? = nil, loadFromDisk: Bool = true, fileManager: FileManager = .default) {
        self.paths = Paths(root: root ?? Self.defaultRoot)
        self.fileManager = fileManager
        if loadFromDisk {
            load()
        }
    }

    public static var defaultRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LeoPool", isDirectory: true)
    }

    public var totalByteCount: Int64 {
        items.reduce(0) { $0 + $1.byteCount }
    }

    public func url(for item: PoolItem) -> URL {
        paths.mediaDirectory.appendingPathComponent(item.fileName, isDirectory: false)
    }

    public func load() {
        do {
            try ensureDirectories()
            guard fileManager.fileExists(atPath: paths.indexFile.path) else {
                items = []
                return
            }
            let data = try Data(contentsOf: paths.indexFile)
            items = try JSONDecoder().decode([PoolItem].self, from: data)
            lastErrorMessage = nil
        } catch {
            items = []
            lastErrorMessage = error.localizedDescription
        }
    }

    /// 把外部文件复制进池子。支持一次导入多个；调用方负责处理抛出的错误。
    @discardableResult
    public func addFiles(_ urls: [URL]) throws -> [PoolItem] {
        try ensureDirectories()
        var added: [PoolItem] = []
        for url in urls where url.isFileURL {
            added.append(try importFile(at: url))
        }
        if !added.isEmpty {
            items.insert(contentsOf: added, at: 0)
            do {
                try save()
            } catch {
                items.removeFirst(added.count)
                throw error
            }
        }
        lastErrorMessage = nil
        return added
    }

    public func delete(_ item: PoolItem) {
        try? fileManager.removeItem(at: url(for: item))
        items.removeAll { $0.id == item.id }
        do {
            try save()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func delete(at offsets: IndexSet) {
        let targets = offsets.compactMap { index in
            items.indices.contains(index) ? items[index] : nil
        }
        for target in targets {
            try? fileManager.removeItem(at: url(for: target))
        }
        let remaining = items.enumerated()
            .filter { !offsets.contains($0.offset) }
            .map(\.element)
        items = remaining
        do {
            try save()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Private

    private func ensureDirectories() throws {
        do {
            try fileManager.createDirectory(
                at: paths.root,
                withIntermediateDirectories: true
            )
            try fileManager.createDirectory(
                at: paths.mediaDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            throw StoreError.createDirectoryFailed(error.localizedDescription)
        }
    }

    private func importFile(at source: URL) throws -> PoolItem {
        let scoped = source.startAccessingSecurityScopedResource()
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
        }

        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey])
        guard values.isRegularFile == true else {
            throw StoreError.notAFile(source.lastPathComponent)
        }

        let destination = uniqueDestination(for: source.lastPathComponent)
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw StoreError.copyFailed(error.localizedDescription)
        }

        let byteCount = Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
        return PoolItem(
            title: source.deletingPathExtension().lastPathComponent,
            fileName: destination.lastPathComponent,
            kind: PoolItem.Kind.from(fileExtension: source.pathExtension),
            byteCount: byteCount
        )
    }

    private func uniqueDestination(for fileName: String) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = paths.mediaDirectory.appendingPathComponent(fileName)
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let stem = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            candidate = paths.mediaDirectory.appendingPathComponent(stem)
            suffix += 1
        }
        return candidate
    }

    private func save() throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(items)
            try data.write(to: paths.indexFile, options: .atomic)
        } catch {
            throw StoreError.saveFailed(error.localizedDescription)
        }
    }
}
