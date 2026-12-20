import AVFoundation
import CryptoKit
import CoolFFmpeg

/// Keep bookmarks and drafts tied to the original. Only AVFoundation consumers use the proxy.
public actor CompatibleMedia {
    public static let shared = CompatibleMedia()
    private struct Job {
        let work: Task<URL, Error>
        let progress: Progress
        var readers = Set<UUID>()
    }

    private var preparing: [String: Job] = [:]
    private var native = Set<String>()

    // Clean once before this process can have any active proxy readers.
    private static let cacheDirectory: URL? = {
        let fm = FileManager.default
        guard let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("CompatibleMedia-v1", isDirectory: true)
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let expiry = Date().addingTimeInterval(-7 * 86400)
        for file in files where file.pathExtension == "mp4" {
            let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if file.lastPathComponent.hasSuffix(".partial.mp4") || (date ?? .distantFuture) < expiry {
                try? fm.removeItem(at: file)
            }
        }
        return folder
    }()

    public func resolve(_ source: URL, onProgress: @MainActor @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        guard source.isFileURL, ["mov", "mp4", "m4v"].contains(source.pathExtension.lowercased()) else { return source }
        let key = try Self.signature(source)
        if native.contains(key) { return source }
        if preparing[key] == nil {
            let progress = Progress(totalUnitCount: 1000)
            let work = Task.detached(priority: .userInitiated) {
                let scope = source.startAccessingSecurityScopedResource()
                defer { if scope { source.stopAccessingSecurityScopedResource() } }
                return try await Self.prepare(source, key: key, progress: progress)
            }
            preparing[key] = Job(work: work, progress: progress)
        }
        let reader = UUID()
        preparing[key]?.readers.insert(reader)
        guard let job = preparing[key] else { throw CancellationError() }
        defer { release(reader, key: key) }
        let url = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            await onProgress(job.progress)
            return try await job.work.value
        } onCancel: {
            Task { await self.release(reader, key: key) }
        }
        try Task.checkCancellation()
        if url == source { native.insert(key) }
        return url
    }

    private func release(_ reader: UUID, key: String) {
        guard preparing[key]?.readers.remove(reader) != nil else { return }
        if preparing[key]?.readers.isEmpty == true {
            preparing.removeValue(forKey: key)?.progress.cancel()
        }
    }

    private static func signature(_ source: URL) throws -> String {
        let info = try source.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let identity = "\(source.standardizedFileURL.path)|\(info.fileSize ?? 0)|\(info.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func decodes(_ asset: AVURLAsset, seconds: Double) async throws -> Bool {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 160, height: 160)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 5)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        for fraction in [0.5, 0.1, 0.9] {
            do {
                _ = try await generator.image(at: CMTime(seconds: seconds * fraction, preferredTimescale: 600))
            } catch {
                let failure = error as NSError
                guard failure.domain == AVFoundationErrorDomain,
                      [AVError.Code.decodeFailed.rawValue, AVError.Code.decoderNotFound.rawValue].contains(failure.code)
                else { throw error }
                return false
            }
        }
        return true
    }

    private static func prepare(_ source: URL, key: String, progress: Progress) async throws -> URL {
        let fm = FileManager.default
        guard let directory = cacheDirectory else { return source }
        let output = directory.appendingPathComponent(key + ".mp4")
        if fm.fileExists(atPath: output.path) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: output.path)
            return output
        }
        let asset = AVURLAsset(url: source)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first,
              [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC].contains(CMFormatDescriptionGetMediaSubType(format))
        else { return source }
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { return source }
        // A missing frame in a timeline gap or a transient generator error
        // must not block playback of otherwise valid native media.
        guard (try? await decodes(asset, seconds: seconds)) == false else { return source }
        if progress.isCancelled { throw CancellationError() }

        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let scratch = directory.appendingPathComponent(UUID().uuidString + ".partial.mp4")
        defer { try? fm.removeItem(at: scratch) }
        let result = cool_convert(source.path, scratch.path, { context, fraction in
            guard let context else { return 1 }
            let progress = Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue()
            let completed = Int64(max(0, min(0.999, fraction)) * 1000)
            if completed > progress.completedUnitCount { progress.completedUnitCount = completed }
            return progress.isCancelled ? 1 : 0
        }, Unmanaged.passUnretained(progress).toOpaque())
        if progress.isCancelled { throw CancellationError() }
        guard result == 0 else { throw NSError(domain: "LeoCool.FFmpeg", code: Int(result)) }
        let proxy = AVURLAsset(url: scratch)
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio)
        let proxyAudio = try await proxy.loadTracks(withMediaType: .audio)
        guard sourceAudio.isEmpty || !proxyAudio.isEmpty else { throw VideoImportError.unsupported }
        let actual = try await proxy.load(.duration).seconds
        guard abs(actual - seconds) < 1, try await proxy.load(.isComposable),
              try await decodes(proxy, seconds: actual),
              try signature(source) == key else { throw VideoImportError.unsupported }
        if progress.isCancelled { throw CancellationError() }
        try fm.moveItem(at: scratch, to: output)
        progress.completedUnitCount = 1000
        return output
    }
}

#if canImport(SwiftUI)
import SwiftUI

public struct MediaPreparationIndicator: View {
    private let progress: Progress?
    public init(_ progress: Progress?) { self.progress = progress }

    public var body: some View {
        if let progress {
            ProgressView(progress)
                .progressViewStyle(.linear)
                .frame(width: 150)
        } else {
            ProgressView()
        }
    }
}
#endif
