import AVFoundation
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

public enum VideoImportError: LocalizedError {
    case unsupported
    case missingFile

    public var errorDescription: String? {
        switch self {
        case .unsupported: return "无法读取该视频，请换一个文件试试"
        case .missingFile: return "视频文件不存在"
        }
    }
}

/// PhotosPicker 传输模型：把系统相册的视频拷贝到临时目录。
public struct MovieTransferable: Transferable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("import-\(UUID().uuidString).\(ext)")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return MovieTransferable(url: copy)
        }
    }
}

public enum VideoImporter {

    /// 相册选中项 -> 临时文件 URL
    public static func prepare(from pickerItem: PhotosPickerItem) async throws -> URL {
        guard let movie = try await pickerItem.loadTransferable(type: MovieTransferable.self) else {
            throw VideoImportError.unsupported
        }
        guard FileManager.default.fileExists(atPath: movie.url.path) else {
            throw VideoImportError.missingFile
        }
        return movie.url
    }

    /// 「文件」App / Finder 选中项 -> 临时文件 URL
    public static func prepare(from fileURL: URL) throws -> URL {
        let didStartScope = fileURL.startAccessingSecurityScopedResource()
        defer { if didStartScope { fileURL.stopAccessingSecurityScopedResource() } }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw VideoImportError.missingFile
        }
        let ext = fileURL.pathExtension.isEmpty ? "mp4" : fileURL.pathExtension
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-\(UUID().uuidString).\(ext)")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: fileURL, to: copy)
        return copy
    }

    /// 读取时长（秒）。
    public static func duration(of url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration) else { return 0 }
        let seconds = time.seconds
        return seconds.isFinite ? seconds : 0
    }

    /// 把相册 / 文件选择器给的短生命周期文件移入 App 自己的导入暂存目录。
    /// 选择器关闭或系统清理 tmp 时原文件可能立刻消失，确认页和导入过程必须读自己的副本。
    public static func stageForImport(from sourceURL: URL) throws -> URL {
        let ext = sourceURL.pathExtension.isEmpty ? "mp4" : sourceURL.pathExtension
        let directory = stagingDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent("staged-\(UUID().uuidString).\(ext)")
        try? FileManager.default.removeItem(at: staged)
        // 相册导出的临时文件和暂存目录在同一个 App 容器里，直接 move 即可，
        // 避免为了“先暂存”把整份视频再复制一遍（大视频会多等好几秒）。
        do {
            try FileManager.default.moveItem(at: sourceURL, to: staged)
        } catch {
            try FileManager.default.copyItem(at: sourceURL, to: staged)
        }
        return staged
    }

    public static var stagingDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent("LeoCool", isDirectory: true)
            .appendingPathComponent("ImportStaging", isDirectory: true)
    }

    /// 启动时清掉上一次异常退出遗留的暂存视频，避免未确认的导入长期占空间。
    public static func purgeStagingDirectory() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: stagingDirectory,
            includingPropertiesForKeys: nil
        ) else { return }
        for file in files {
            try? fm.removeItem(at: file)
        }
    }

    /// 清理临时导入文件（含 App 自己的导入暂存目录）。
    public static func cleanTemporaryFile(at url: URL) {
        let path = url.standardizedFileURL.path
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let staging = stagingDirectory.standardizedFileURL.path
        guard path.hasPrefix(tmp + "/") || path.hasPrefix(staging + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
