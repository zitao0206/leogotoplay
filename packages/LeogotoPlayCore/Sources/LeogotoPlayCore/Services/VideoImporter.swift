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

    /// 清理临时导入文件。
    public static func cleanTemporaryFile(at url: URL) {
        guard url.path.hasPrefix(FileManager.default.temporaryDirectory.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
