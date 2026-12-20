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

    public func resolve(_ source: URL, priority: TaskPriority = .userInitiated, onProgress: @MainActor @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        guard source.isFileURL, ["mov", "mp4", "m4v"].contains(source.pathExtension.lowercased()) else { return source }
        let key = try Self.signature(source)
        if native.contains(key) { return source }
        if preparing[key] == nil {
            let progress = Progress(totalUnitCount: 1000)
            let work = Task.detached(priority: priority) {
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

    private static func incompatibleAsset(_ source: URL) async throws -> AVURLAsset? {
        let asset = AVURLAsset(url: source)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first,
              [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC].contains(CMFormatDescriptionGetMediaSubType(format))
        else { return nil }
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { return nil }
        // A missing frame in a timeline gap or a transient generator error
        // must not block playback of otherwise valid native media.
        guard (try? await decodes(asset, seconds: seconds)) == false else { return nil }
        return asset
    }

    public func editing(_ source: URL) async throws -> (AVURLAsset, EditorMedia?) {
        let original = AVURLAsset(url: source)
        guard source.isFileURL, ["mp4", "mov", "m4v"].contains(source.pathExtension.lowercased()) else {
            return (original, nil)
        }
        let key = try Self.signature(source)
        if let proxy = Self.cacheDirectory?.appendingPathComponent(key + ".mp4"),
           FileManager.default.fileExists(atPath: proxy.path) {
            return (AVURLAsset(url: proxy), nil)
        }
        guard !native.contains(key), let asset = try await Self.incompatibleAsset(source),
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            native.insert(key)
            return (original, nil)
        }
        try Task.checkCancellation()
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        guard let reader = StreamingVideo(source, size: size, transform: transform),
              let strip = StreamingVideo(source, size: size, transform: transform) else {
            throw AVError(.decodeFailed)
        }
        return (asset, await EditorMedia(source: source, reader: reader, thumbnails: strip))
    }

    /// Keep the original audio timeline for AVPlayer controls. Decode only the
    /// video frames needed for display. Silent clips retain the proxy path.
    public func playback(_ source: URL, onProgress: @MainActor @Sendable (Progress) -> Void) async throws -> (AVAsset, StreamingVideo?) {
        guard source.isFileURL, ["mp4", "mov", "m4v"].contains(source.pathExtension.lowercased()) else {
            return (AVURLAsset(url: source), nil)
        }
        let key = try Self.signature(source)
        if let proxy = Self.cacheDirectory?.appendingPathComponent(key + ".mp4"),
           FileManager.default.fileExists(atPath: proxy.path) {
            return (AVURLAsset(url: proxy), nil)
        }
        guard !native.contains(key), let asset = try await Self.incompatibleAsset(source) else {
            native.insert(key)
            return (AVURLAsset(url: source), nil)
        }
        try Task.checkCancellation()
        let clock = AVMutableComposition()
        if let audio = try await asset.loadTracks(withMediaType: .audio).first,
           let video = try await asset.loadTracks(withMediaType: .video).first,
           let track = clock.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration).intersection(try await audio.load(.timeRange))
            if !range.isEmpty, (try? track.insertTimeRange(range, of: audio, at: range.start)) != nil,
               let reader = StreamingVideo(source, size: try await video.load(.naturalSize),
                                           transform: try await video.load(.preferredTransform)) {
                if clock.duration < duration {
                    clock.insertEmptyTimeRange(CMTimeRange(start: clock.duration, end: duration))
                }
                return (clock, reader)
            }
        }
        return (AVURLAsset(url: try await resolve(source, onProgress: onProgress)), nil)
    }

    private static func prepare(_ source: URL, key: String, progress: Progress) async throws -> URL {
        let fm = FileManager.default
        guard let directory = cacheDirectory else { return source }
        let output = directory.appendingPathComponent(key + ".mp4")
        if fm.fileExists(atPath: output.path) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: output.path)
            return output
        }
        guard let asset = try await incompatibleAsset(source) else { return source }
        let seconds = try await asset.load(.duration).seconds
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
