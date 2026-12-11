import AVFoundation
import Foundation
import Photos

/// 导出取消令牌：SwiftUI 里按钮触发的 Task 取消不一定传得到读写循环，
/// 所以除了 Task.isCancelled 之外再加一个显式标记，循环每帧都会看它。
public final class ExportCancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }

    public func cancel() {
        lock.lock(); flag = true; lock.unlock()
    }

    public func reset() {
        lock.lock(); flag = false; lock.unlock()
    }
}

public enum ExportError: LocalizedError {
    case unableToCompose
    case exportFailed(String)
    /// 音轨解不出来（源文件音频坏包）；调用方可降级成「只要画面」再导一次
    case audioDecodeFailed(String)
    /// 视频在时间轴某个位置解码失败，且自动跳过损坏区间的恢复也失败
    /// - canRetrySlow: 失败发生在 NV12 直读快路径上，换逐帧合成还有救；已经是逐帧合成时再试是白跑
    case videoDecodeFailed(position: Double, detail: String, canRetrySlow: Bool = false)
    case photoAccessDenied
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unableToCompose: return "该视频没有可用的视频轨道，无法导出"
        case .exportFailed(let reason): return "导出失败：\(reason)"
        case .audioDecodeFailed(let reason): return "音轨解码失败：\(reason)"
        case .videoDecodeFailed(let position, let detail, _):
            return "导出失败：视频在 \(String(format: "%.2f", position)) 秒处无法解码（\(detail)）"
        case .photoAccessDenied: return "没有相册写入权限，请在系统设置中允许访问"
        case .cancelled: return "已取消导出"
        }
    }
}

/// 导出过程中自动修复损坏画面的结果。
public struct ExportRecoveryInfo: Sendable {
    /// 一共跳过并重连了多少个损坏区间
    public let repairedRegions: Int
    /// 因损坏被跳过的总时长（秒）
    public let skippedSeconds: Double

    public init(repairedRegions: Int, skippedSeconds: Double) {
        self.repairedRegions = repairedRegions
        self.skippedSeconds = skippedSeconds
    }
}

/// 剪辑导出：按裁剪区间重组轨道（可静音），导出 mp4 / 写入系统相册。
/// AVFoundation + Photos 在 iOS 与 macOS 上通用。
public enum VideoExporter {

    public enum Quality: String, CaseIterable, Identifiable {
        case highest
        case p1080
        case p720

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .highest: return "最高质量"
            case .p1080: return "1080p"
            case .p720: return "720p"
            }
        }

        public var preset: String {
            switch self {
            case .highest: return AVAssetExportPresetHighestQuality
            case .p1080: return AVAssetExportPreset1920x1080
            case .p720: return AVAssetExportPreset1280x720
            }
        }
    }

    /// 按裁剪区间导出到临时目录，返回 mp4 文件 URL。
    public static func export(
        videoURL: URL,
        trimRange: ClosedRange<Double>,
        isMuted: Bool,
        quality: Quality,
        progressHandler: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        let composition = AVMutableComposition()

        let start = CMTime(seconds: max(0, trimRange.lowerBound), preferredTimescale: 600)
        let end = CMTime(seconds: max(trimRange.lowerBound + 0.1, trimRange.upperBound), preferredTimescale: 600)
        let range = CMTimeRange(start: start, end: end)

        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first,
              let compositionVideo = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw ExportError.unableToCompose
        }

        try compositionVideo.insertTimeRange(range, of: videoTrack, at: .zero)
        let transform = try await videoTrack.load(.preferredTransform)
        compositionVideo.preferredTransform = transform

        if !isMuted,
           let audioTrack = try await asset.loadTracks(withMediaType: .audio).first,
           let compositionAudio = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            // 音轨常常比视频轨短一点（甚至起点有偏移），直接插整段会抛错；
            // 以前用 try? 吞掉，结果就是导出一个完全没有声音的片子。这里只插真正覆盖到的部分。
            let audioTimeRange = (try? await audioTrack.load(.timeRange)) ?? range
            let audioStart = max(range.start, audioTimeRange.start)
            let audioEnd = min(range.end, audioTimeRange.end)
            if audioEnd > audioStart {
                try compositionAudio.insertTimeRange(
                    CMTimeRange(start: audioStart, end: audioEnd),
                    of: audioTrack,
                    at: audioStart - range.start
                )
            }
        }

        return try await export(composition: composition, quality: quality, progressHandler: progressHandler)
    }

    /// 一段要导出的素材：源文件里的 [start, end] 区间 + 倍速 + 音量。
    public struct Clip: Sendable {
        public let start: Double
        public let end: Double
        public let speed: Double
        public let volume: Float

        public init(start: Double, end: Double, speed: Double = 1, volume: Float = 1) {
            self.start = start
            self.end = end
            self.speed = speed
            self.volume = volume
        }

        var range: CMTimeRange {
            CMTimeRange(
                start: CMTime(seconds: max(0, start), preferredTimescale: 600),
                end: CMTime(seconds: max(start + 0.01, end), preferredTimescale: 600)
            )
        }
    }

    /// 按分段导出（支持逐段倍速 / 音量）。
    ///
    /// 之所以要分两遍：`AVAssetExportSession` 对「同一条 composition 里既有原速段又有变速段」
    /// 会直接报 AVFoundationErrorDomain -11800（底层 -16364），而把整条 composition 整体缩放
    /// 又是正常的。所以只要存在变速段，就先按「组」逐段导出（每组内部倍速一致、整组统一缩放），
    /// 最后再用 passthrough 把这些中间文件无损拼起来。
    public static func export(
        sourceURL: URL,
        clips: [Clip],
        quality: Quality,
        progressHandler: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        guard !clips.isEmpty else { throw ExportError.exportFailed("没有可导出的片段") }
        let needsRetime = clips.contains { abs($0.speed - 1) > 0.001 }
        guard needsRetime else {
            return try await exportSinglePass(
                sourceURL: sourceURL,
                clips: clips,
                quality: quality,
                progressHandler: progressHandler
            )
        }

        // 相邻且倍速相同的段合成一组，减少中间文件
        var groups: [[Clip]] = []
        for clip in clips {
            if var last = groups.last, let lastSpeed = last.first?.speed, abs(lastSpeed - clip.speed) < 0.001 {
                last.append(clip)
                groups[groups.count - 1] = last
            } else {
                groups.append([clip])
            }
        }

        var intermediates: [URL] = []
        defer { intermediates.forEach { try? FileManager.default.removeItem(at: $0) } }

        for (index, group) in groups.enumerated() {
            let base = Double(index) / Double(groups.count + 1)
            let share = 1.0 / Double(groups.count + 1)
            let url = try await exportGroup(
                sourceURL: sourceURL,
                clips: group,
                quality: quality,
                progressHandler: { value in
                    progressHandler?(base + value * share)
                }
            )
            intermediates.append(url)
        }

        let merged = try await merge(
            urls: intermediates,
            progressHandler: { value in
                let base = Double(groups.count) / Double(groups.count + 1)
                progressHandler?(base + value / Double(groups.count + 1))
            }
        )
        return merged
    }

    // MARK: - 分段导出的内部实现

    private static func exportSinglePass(
        sourceURL: URL,
        clips: [Clip],
        quality: Quality,
        progressHandler: (@MainActor (Double) -> Void)?
    ) async throws -> URL {
        let composition = try await buildComposition(sourceURL: sourceURL, clips: clips)
        return try await export(
            composition: composition.composition,
            audioMix: composition.audioMix,
            quality: quality,
            progressHandler: progressHandler
        )
    }

    /// 导出一组倍速相同的段：整组一起缩放，避开上面说的 -11800。
    private static func exportGroup(
        sourceURL: URL,
        clips: [Clip],
        quality: Quality,
        progressHandler: (@MainActor (Double) -> Void)?
    ) async throws -> URL {
        let built = try await buildComposition(sourceURL: sourceURL, clips: clips, scaleWholeRange: true)
        return try await export(
            composition: built.composition,
            audioMix: built.audioMix,
            quality: quality,
            progressHandler: progressHandler
        )
    }

    /// 把若干中间文件按顺序无损拼成一条（passthrough，不重新编码）。
    private static func merge(
        urls: [URL],
        progressHandler: (@MainActor (Double) -> Void)?
    ) async throws -> URL {
        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ExportError.unableToCompose
        }
        let compAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )
        var cursor = CMTime.zero

        for url in urls {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)
            if let videoTrack = try await asset.loadTracks(withMediaType: .video).first {
                try compVideo.insertTimeRange(range, of: videoTrack, at: cursor)
                if let transform = try? await videoTrack.load(.preferredTransform) {
                    compVideo.preferredTransform = transform
                }
            }
            if let audioTrack = try await asset.loadTracks(withMediaType: .audio).first, let compAudio {
                try? compAudio.insertTimeRange(range, of: audioTrack, at: cursor)
            }
            cursor = cursor + duration
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportError.exportFailed("当前设备不支持合并导出")
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-export-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outputURL)
        session.outputURL = outputURL
        let types = session.supportedFileTypes
        session.outputFileType = types.contains(.mp4) ? .mp4 : (types.first ?? .mov)

        let progressTask = Task { @MainActor in
            while !Task.isCancelled {
                progressHandler?(Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        progressTask.cancel()

        switch session.status {
        case .completed:
            return outputURL
        default:
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.exportFailed(session.error?.localizedDescription ?? "合并失败")
        }
    }

    /// 组一条 composition：多段插入 + 分段音量，可选整条缩放（倍速）。
    private static func buildComposition(
        sourceURL: URL,
        clips: [Clip],
        scaleWholeRange: Bool = false
    ) async throws -> (composition: AVMutableComposition, audioMix: AVAudioMix?) {
        let asset = AVURLAsset(url: sourceURL)
        let composition = AVMutableComposition()
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first,
              let compVideo = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw ExportError.unableToCompose
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let compAudio = audioTrack == nil ? nil : composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        let mediaEnd = max(0, try await asset.load(.duration).seconds)
        var audioStart: Double = 0
        var audioEnd = mediaEnd
        if let audioTrack, let audioRange = try? await audioTrack.load(.timeRange) {
            audioStart = max(0, audioRange.start.seconds)
            audioEnd = audioRange.end.seconds
        }
        let transform = try? await videoTrack.load(.preferredTransform)

        let parameters = compAudio.map { AVMutableAudioMixInputParameters(track: $0) }
        var cursor = CMTime.zero

        for clip in clips {
            let start = max(0, min(clip.start, mediaEnd))
            let end = min(clip.end, mediaEnd)
            guard end - start > 0.01 else { continue }
            let range = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                end: CMTime(seconds: end, preferredTimescale: 600)
            )
            try compVideo.insertTimeRange(range, of: videoTrack, at: cursor)
            if let transform {
                compVideo.preferredTransform = transform
            }
            if let audioTrack, let compAudio {
                let aStart = max(start, audioStart)
                let aEnd = min(end, audioEnd)
                if aEnd - aStart > 0.01 {
                    let offset = CMTime(seconds: aStart - start, preferredTimescale: 600)
                    let audioRange = CMTimeRange(
                        start: CMTime(seconds: aStart, preferredTimescale: 600),
                        end: CMTime(seconds: aEnd, preferredTimescale: 600)
                    )
                    try? compAudio.insertTimeRange(audioRange, of: audioTrack, at: cursor + offset)
                }
            }
            parameters?.setVolume(clip.volume, at: cursor)
            cursor = cursor + range.duration
        }

        if scaleWholeRange,
           let speed = clips.first?.speed,
           abs(speed - 1) > 0.001,
           cursor.seconds > 0 {
            composition.scaleTimeRange(
                CMTimeRange(start: .zero, duration: cursor),
                toDuration: CMTime(seconds: cursor.seconds / speed, preferredTimescale: 6000)
            )
        }

        let mix: AVAudioMix?
        if let parameters {
            let audioMix = AVMutableAudioMix()
            audioMix.inputParameters = [parameters]
            mix = audioMix
        } else {
            mix = nil
        }
        return (composition, mix)
    }

    /// 直接导出调用方拼好的 composition，不带音量混音（时间轴多素材导出用这个）。
    /// V2.9.0：`fileType` 让导出面板可以选 MP4 / MOV 容器，默认仍是 MP4。
    public static func export(
        composition: AVMutableComposition,
        quality: Quality,
        fileType: AVFileType = .mp4,
        progressHandler: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        try await export(
            composition: composition,
            audioMix: nil,
            quality: quality,
            fileType: fileType,
            progressHandler: progressHandler
        )
    }

    /// 直接导出调用方拼好的 composition（多段 / 变速 / 分段音量），供编辑器复用。
    public static func export(
        composition: AVMutableComposition,
        audioMix: AVAudioMix?,
        quality: Quality,
        fileType: AVFileType = .mp4,
        progressHandler: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        guard let session = AVAssetExportSession(asset: composition, presetName: quality.preset) else {
            throw ExportError.exportFailed("当前设备不支持该导出预设")
        }
        session.audioMix = audioMix

        guard session.supportedFileTypes.contains(fileType) else {
            throw ExportError.exportFailed("当前预设不支持该封装格式")
        }
        let ext = fileType == .mov ? "mov" : "mp4"
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-export-\(UUID().uuidString).\(ext)")
        try? FileManager.default.removeItem(at: outputURL)

        session.outputURL = outputURL
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true

        let progressTask = Task { @MainActor in
            while !Task.isCancelled {
                progressHandler?(Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
        progressTask.cancel()
        await progressHandler?(1)

        switch session.status {
        case .completed:
            return outputURL
        case .cancelled:
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.cancelled
        default:
            try? FileManager.default.removeItem(at: outputURL)
            let underlying = session.error as NSError?
            let detail = underlying.map { "\($0.domain) \($0.code) · \($0.localizedDescription)" }
                ?? "未知错误"
            throw ExportError.exportFailed(detail)
        }
    }

    /// 写入系统相册（只需要「添加」权限）。
    public static func saveToAlbum(_ videoURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ExportError.photoAccessDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = Date()
            request.addResource(with: .video, fileURL: videoURL, options: nil)
        }
    }

    // MARK: - 按目标码率导出（V2.9.1）

    /// 分段音量混音的传参壳：`AVAudioMix` 不是 Sendable，直接跨 actor 传会报警告，
    /// 这里用 `@unchecked Sendable` 声明「构造后只读」，调用方负责不再改它。
    public struct ExportAudioMix: @unchecked Sendable {
        public let value: AVAudioMix?

        public init(_ value: AVAudioMix?) {
            self.value = value
        }
    }

    /// 目标画面 + 码率 + 编码，由调用方按源视频算好。
    public struct ExportPlan: Sendable {
        public var width: Int
        public var height: Int
        public var frameRate: Double
        public var bitrate: Int
        /// "h264" / "hevc"
        public var codec: String
        /// 目标音频码率（没有音轨时忽略）
        public var audioBitrate: Int

        public init(width: Int, height: Int, frameRate: Double, bitrate: Int,
                    codec: String = "h264", audioBitrate: Int = 128_000) {
            self.width = width
            self.height = height
            self.frameRate = frameRate
            self.bitrate = bitrate
            self.codec = codec
            self.audioBitrate = audioBitrate
        }
    }

    /// 原始画质：不重编码，直接换封装，体积和源基本一致（最快）
    /// - Note: `AVAssetExportSession` 不看 `Task.isCancelled`，取消必须显式调
    ///   `cancelExport()`，所以这里同样接一个取消令牌，轮询到取消就停。
    public static func exportPassthrough(
        composition: AVMutableComposition,
        fileType: AVFileType = .mp4,
        cancelToken: ExportCancelToken? = nil,
        progressHandler: (@MainActor (Double) -> Void)? = nil,
        artwork: Data? = nil
    ) async throws -> URL {
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(fileType) else {
            throw ExportError.exportFailed("当前素材不支持原样导出")
        }
        let ext = fileType == .mov ? "mov" : "mp4"
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-export-\(UUID().uuidString).\(ext)")
        try? FileManager.default.removeItem(at: outputURL)
        session.outputURL = outputURL
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true
        // 封面：换封装的同时把海报图写进容器（Finder / 播放器 / 分享出去的预览都认这张）
        if let artwork {
            session.metadata = Self.artworkMetadata(artwork)
        }

        let cancelled: () -> Bool = {
            if Task.isCancelled { return true }
            return cancelToken?.isCancelled ?? false
        }

        let progressTask = Task { @MainActor in
            while !cancelled() {
                progressHandler?(Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            // 任务被取消 / 令牌被置位：打断 session，否则它会一路导到 100%
            if cancelled() {
                session.cancelExport()
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        progressTask.cancel()
        // 取消时不要报 100%：进度条冲到满会让用户以为导出成功
        if !cancelled() {
            await progressHandler?(1)
        } else {
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.cancelled
        }

        switch session.status {
        case .completed:
            return outputURL
        case .cancelled:
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.cancelled
        default:
            try? FileManager.default.removeItem(at: outputURL)
            let underlying = session.error as NSError?
            let detail = underlying.map { "\($0.domain) \($0.code) · \($0.localizedDescription)" } ?? "未知错误"
            throw ExportError.exportFailed(detail)
        }
    }

    /// 把封面图按「等比缩放 + 黑底居中」渲染成目标尺寸的一帧画面。
    /// 输出用 NV12 视频范围（和源片一致）：直接给 BGRA 会被当成全范围 YUV，导出的封面明显发暗。
    static func renderCoverFrame(_ image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferCGImageCompatibilityKey as String: false,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: false
        ]
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  attributes as CFDictionary, &pixelBuffer) == kCVReturnSuccess,
              let buffer = pixelBuffer else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey,
                              kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey,
                              kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey,
                              kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)

        let canvas = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let source = CIImage(cgImage: image)
        let scale = min(canvas.width / source.extent.width, canvas.height / source.extent.height)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let placed = scaled.transformed(by: CGAffineTransform(
            translationX: (canvas.width - scaled.extent.width) / 2,
            y: (canvas.height - scaled.extent.height) / 2
        ))
        // 等比铺满后留黑边，不裁用户的封面
        let composed = placed.composited(over: CIImage(color: .black).cropped(to: canvas))
        let context = CIContext(options: [.workingColorSpace: CGColorSpaceCreateDeviceRGB()])
        context.render(composed, to: buffer, bounds: canvas, colorSpace: CGColorSpaceCreateDeviceRGB())
        return buffer
    }

    /// 用封面那一帧的像素、沿用原帧的时间戳造一个 sample buffer
    static func coverSampleBuffer(
        _ plane: (buffer: CVPixelBuffer, format: CMVideoFormatDescription),
        timingFrom source: CMSampleBuffer
    ) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(source),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(source),
            decodeTimeStamp: .invalid
        )
        var output: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: plane.buffer,
            formatDescription: plane.format,
            sampleTiming: &timing,
            sampleBufferOut: &output
        )
        return status == noErr ? output : nil
    }

    /// 封面海报的元数据项：走 iTunes 的 `covr`，Finder / 播放器 / 分享预览都认这一项。
    /// dataType 13 = JPEG（1 = PNG），要跟上实际写进去的编码。
    static func artworkMetadata(_ data: Data) -> [AVMetadataItem] {
        let item = AVMutableMetadataItem()
        item.keySpace = AVMetadataKeySpace.iTunes
        item.key = AVMetadataKey.iTunesMetadataKeyCoverArt as NSString
        item.value = data as NSData
        item.extraAttributes = [AVMetadataExtraAttributeKey(rawValue: "dataType"): 13]
        return [item]
    }

    /// 按 `ExportPlan` 用 AVAssetWriter 重编码：码率是我们自己定的，
    /// 不会像 `AVAssetExportPreset*` 那样无论源码率多低都按固定档位重新灌一遍。
    /// - Parameters:
    ///   - audioMix: 分段音量混音；`AVAssetReader` 不认 `AVAssetExportSession` 那套，
    ///     必须换成 `AVAssetReaderAudioMixOutput` 才会真的按段调音量
    ///   - useTrackTransform: 竖屏视频的像素是横着存的，靠 `preferredTransform` 转 90° 显示。
    ///     writer 路径默认按原始像素直出，竖屏成片就会躺倒，这里开了才按轨道变换摆正。
    public static func exportWithPlan(
        composition: AVMutableComposition,
        plan: ExportPlan,
        fileType: AVFileType = .mp4,
        audioMix: ExportAudioMix? = nil,
        useTrackTransform: Bool = false,
        includeAudio: Bool = true,
        optimizeForSpeed: Bool = false,
        cancelToken: ExportCancelToken? = nil,
        progressHandler: (@MainActor (Double) -> Void)? = nil,
        recoveryHandler: (@MainActor (ExportRecoveryInfo) -> Void)? = nil,
        artwork: Data? = nil,
        coverFrame: CGImage? = nil,
        coverFrameSeconds: Double = 0.5,
        segments: [CompositionSegment]? = nil
    ) async throws -> URL {
        guard let videoTrack = composition.tracks(withMediaType: .video).first else {
            throw ExportError.unableToCompose
        }
        let ext = fileType == .mov ? "mov" : "mp4"
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-export-\(UUID().uuidString).\(ext)")
        try? FileManager.default.removeItem(at: outputURL)

        let cancelled: () -> Bool = {
            if Task.isCancelled { return true }
            return cancelToken?.isCancelled ?? false
        }

        let compositionDuration = try await composition.load(.duration)
        let naturalSize = try await videoTrack.load(.naturalSize)
        let sourceFrameRate = (try? await videoTrack.load(.nominalFrameRate)).map(Double.init) ?? 0

        // 视频、音频各用一个 reader：以前共用一个，音频坏包让 reader 整体 failed，
        // 视频轨跟着停，最后静默导出一段短文件。分开后音频挂了不影响画面。
        //
        // 视频轨不再只建一个 reader 读到底：读到坏帧时把损坏区间丢掉、从后面重新
        // 开 reader 接着写，能救回大部分「只坏了几帧」的源片。
        let sourceW = Int(abs(naturalSize.width).rounded())
        let sourceH = Int(abs(naturalSize.height).rounded())
        let identityTransform = videoTrack.preferredTransform.isIdentity
        // 逐段适配（多段尺寸 / 方向不一致）必须走 video composition，不能直读
        let perSegmentSegments = (segments?.isEmpty == false) ? segments : nil
        let canReadTrackDirectly = optimizeForSpeed
            && perSegmentSegments == nil
            && (!useTrackTransform || identityTransform)
            && sourceW == plan.width
            && sourceH == plan.height
            && (sourceFrameRate < 1 || plan.frameRate >= sourceFrameRate - 0.5)

        let videoComposition: AVMutableVideoComposition? = {
            guard !canReadTrackDirectly else { return nil }
            let renderSize = CGSize(width: plan.width, height: plan.height)
            // V2.10.0：多段素材尺寸 / 方向不一致时，每段各自等比自适应（不拉伸、留黑边）
            if let perSegmentSegments {
                return VideoGeometry.makeVideoComposition(
                    segments: perSegmentSegments,
                    track: videoTrack,
                    renderSize: renderSize,
                    frameRate: plan.frameRate
                )
            }
            // 用 video composition 把输出帧率钉在 frameDuration 上：低于源帧率时自动丢帧、帧时序精确
            let composition = AVMutableVideoComposition()
            composition.renderSize = renderSize
            composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(plan.frameRate.rounded()))))
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: compositionDuration)
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            if useTrackTransform {
                // 先按轨道自带的旋转 / 镜像把画面摆正，再等比缩到目标尺寸
                let sourceTransform = videoTrack.preferredTransform
                let box = CGRect(origin: .zero, size: naturalSize).applying(sourceTransform)
                let scaleX = CGFloat(plan.width) / max(1, abs(box.width))
                let scaleY = CGFloat(plan.height) / max(1, abs(box.height))
                let transform = sourceTransform
                    .concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
                    .concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
                layerInstruction.setTransform(transform, at: .zero)
            } else {
                // 即使不处理旋转也必须缩放到目标尺寸：identity 在 renderSize 变小时会把画面裁掉
                let scaleX = CGFloat(plan.width) / max(1, naturalSize.width)
                let scaleY = CGFloat(plan.height) / max(1, naturalSize.height)
                layerInstruction.setTransform(CGAffineTransform(scaleX: scaleX, y: scaleY), at: .zero)
            }
            instruction.layerInstructions = [layerInstruction]
            composition.instructions = [instruction]
            return composition
        }()

        func makeVideoOutput() -> AVAssetReaderOutput {
            if canReadTrackDirectly {
                let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ])
                trackOutput.alwaysCopiesSampleData = false
                return trackOutput
            }
            let compositionOutput = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: optimizeForSpeed
                        ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                        : kCVPixelFormatType_32BGRA
                ]
            )
            compositionOutput.videoComposition = videoComposition
            compositionOutput.alwaysCopiesSampleData = false
            return compositionOutput
        }

        /// 从指定时间开始建一个 reader；损坏恢复时就是靠它从断点后面重新读。
        func makeVideoReader(startingAt start: CMTime) throws -> (AVAssetReader, AVAssetReaderOutput) {
            let clamped = CMTimeMaximum(.zero, CMTimeMinimum(start, compositionDuration))
            let reader = try AVAssetReader(asset: composition)
            reader.timeRange = CMTimeRange(start: clamped,
                                           duration: CMTimeSubtract(compositionDuration, clamped))
            let output = makeVideoOutput()
            guard reader.canAdd(output) else { throw ExportError.exportFailed("无法读取时间轴视频轨") }
            reader.add(output)
            return (reader, output)
        }

        let audioTrack = includeAudio ? composition.tracks(withMediaType: .audio).first : nil
        // 压缩直通必须带 sourceFormatHint，否则 AVAssetWriter 不接受 nil outputSettings 的音频输入
        // （canAdd 返回 false，音轨会被静默丢掉，成片就完全没有声音）。
        var audioFormatHint: CMFormatDescription?
        var audioFormatCount = 0
        if let audioTrack {
            let formats = (try? await audioTrack.load(.formatDescriptions)) ?? []
            audioFormatHint = formats.first
            audioFormatCount = formats.count
        }
        // 混合时间轴可能把 MP3/M4A 和视频自带音轨塞进同一条合成音轨：这条轨的若干段格式并不一致，
        // 再拿它当 sourceFormatHint 直通，AVAssetWriter 会认为 hint 不可用而拒收音频输入
        // （用户看到的就是「音频编码器无法初始化」）。格式不一致时改用 AAC 重编码。
        let hasMixedAudioFormats = audioFormatCount > 1
        // 关键：MP3 音轨不能原样塞进 MP4 容器，AVAssetWriter 会直接拒绝这条音频输入
        // （表现出来就是「音频编码器无法初始化」+ 整片退化成无声）。
        // 只有源音轨本身就是 AAC 时才能直通，其余（MP3 / WAV / FLAC…）一律解成 PCM 重编码。
        let hintSubtype = audioFormatHint.map { CMFormatDescriptionGetMediaSubType($0) }
        let isPassthroughCodec = hintSubtype == kAudioFormatMPEG4AAC
        // 没有分段音量时音轨走「压缩直通」：不解码、不重编码，坏包原样带过去，
        // 播放器怎么处理源文件，成片就怎么表现；有分段音量才必须解成 PCM 再混。
        let audioPassthrough = audioMix?.value == nil
            && audioFormatHint != nil
            && isPassthroughCodec
            && !hasMixedAudioFormats
        var audioReadSession: AVAssetReader?
        var audioOutput: AVAssetReaderOutput?
        var audioWriterSettings: [String: Any]?
        if let audioTrack {
            let reader = try AVAssetReader(asset: composition)
            let output: AVAssetReaderOutput
            if audioPassthrough {
                let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                trackOutput.alwaysCopiesSampleData = false
                output = trackOutput
            } else {
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsNonInterleaved: false,
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 2
                ]
                if let mix = audioMix?.value {
                    let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: [audioTrack], audioSettings: settings)
                    mixOutput.audioMix = mix
                    mixOutput.alwaysCopiesSampleData = false
                    output = mixOutput
                } else {
                    let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
                    trackOutput.alwaysCopiesSampleData = false
                    output = trackOutput
                }
                audioWriterSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: plan.audioBitrate
                ]
            }
            if reader.canAdd(output) {
                reader.add(output)
                audioReadSession = reader
                audioOutput = output
            }
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        // 封面海报：写进 moov/udta 的 artwork，导出文件在 Finder、播放器里直接显示这张图
        if let artwork {
            writer.metadata = Self.artworkMetadata(artwork)
        }
        // moov 前置：微信 / 平台上传、边下边播都要求索引在前面，否则缩略图和元数据要等整个文件读完
        writer.shouldOptimizeForNetworkUse = true
        let codecType: AVVideoCodecType = plan.codec == "hevc" ? .hevc : .h264
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: plan.bitrate,
            AVVideoMaxKeyFrameIntervalKey: max(1, Int(plan.frameRate.rounded() * 2)),
            AVVideoExpectedSourceFrameRateKey: Int(max(1, plan.frameRate.rounded()))
        ]
        if codecType == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: plan.width,
            AVVideoHeightKey: plan.height,
            AVVideoCompressionPropertiesKey: compression
        ])
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw ExportError.exportFailed("无法创建视频编码器") }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            // 直通时 outputSettings 给 nil：writer 按输入 buffer 自带的格式写，不再解一遍
            // 只有压缩直通时 hint 才是真·源格式；解成 PCM 再编码必须传 nil，
            // 否则 writer 拿 AAC 的 hint 去校验 PCM buffer，收尾必失败（-11822 Invalid source media）。
            // 直通被拒时不要直接判死：逐级退回 AAC 重编码，最后还有单声道，
            // 总比整片退化成无声好（混剪 MP3 + 视频音轨时最容易踩这一脚）。
            var accepted: AVAssetWriterInput?
            if audioPassthrough {
                // 直通时 reader 交出来的是压缩包，writer 只能按 hint 原样收；
                // 这里没有第二条路，收不下就走上层的「无声 + 明确提示」
                let passthrough = AVAssetWriterInput(mediaType: .audio,
                                                     outputSettings: nil,
                                                     sourceFormatHint: audioFormatHint)
                passthrough.expectsMediaDataInRealTime = false
                if writer.canAdd(passthrough) {
                    writer.add(passthrough)
                    accepted = passthrough
                }
            } else {
                // 重编码按「hint 的采样率/声道 → 44.1 双声道 → 44.1 单声道」逐级退，
                // 总比整片退化成无声好（混剪 MP3 + 视频音轨时最容易踩这一脚）
                let hintASBD = audioFormatHint.flatMap {
                    CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee
                }
                let hintRate = Double(hintASBD?.mSampleRate ?? 44_100)
                let rate = (abs(hintRate - 48_000) < 100) ? 48_000.0 : 44_100.0
                let channels = max(1, min(2, Int(hintASBD?.mChannelsPerFrame ?? 2)))
                let candidates: [[String: Any]] = [
                    audioWriterSettings ?? [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: rate,
                        AVNumberOfChannelsKey: channels,
                        AVEncoderBitRateKey: plan.audioBitrate
                    ],
                    [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: rate,
                        AVNumberOfChannelsKey: channels,
                        AVEncoderBitRateKey: plan.audioBitrate
                    ],
                    [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: 44_100,
                        AVNumberOfChannelsKey: 2
                    ],
                    [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: 44_100,
                        AVNumberOfChannelsKey: 1
                    ]
                ]
                for settings in candidates {
                    let candidate = AVAssetWriterInput(mediaType: .audio,
                                                       outputSettings: settings,
                                                       sourceFormatHint: nil)
                    candidate.expectsMediaDataInRealTime = false
                    if writer.canAdd(candidate) {
                        writer.add(candidate)
                        accepted = candidate
                        break
                    }
                }
            }
            // 不允许静默丢音轨：所有档位都加不进去才报错，让上层降级成「无声 + 明确提示」
            guard let input = accepted else {
                try? FileManager.default.removeItem(at: outputURL)
                throw ExportError.audioDecodeFailed("音频编码器无法初始化")
            }
            audioInput = input
        }

        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        audioReadSession?.startReading()

        let totalSeconds = max(0.001, compositionDuration.seconds)
        let frameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(plan.frameRate.rounded()))))
        // 封面首帧：把封面画成一帧画面塞到片头 0.5 秒。
        // 只写元数据的话，QuickTime / 手机相册 / 微信 / 平台只认画面第一帧，封面等于白设。
        let coverPlane: (buffer: CVPixelBuffer, format: CMVideoFormatDescription)? = {
            guard let coverFrame,
                  let buffer = Self.renderCoverFrame(coverFrame, width: plan.width, height: plan.height)
            else { return nil }
            var format: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: buffer,
                formatDescriptionOut: &format
            )
            guard status == noErr, let format else { return nil }
            return (buffer, format)
        }()
        // 源帧率低于输出帧率时，相邻两帧本来就隔得更远，不能当成丢包补
        let expectedStep = max(frameInterval.seconds,
                               sourceFrameRate >= 1 ? 1.0 / sourceFrameRate : frameInterval.seconds)
        let dropFrames = sourceFrameRate >= 1 && plan.frameRate < sourceFrameRate - 0.5
        // 给并发任务用的不可变引用
        let audioReader = audioOutput
        let audioWriter = audioInput

        /// 单个损坏区间最多连续重试几次；连续失败说明不是「坏几帧」，而是整段解不了
        let maxEmptyRetries = 5
        /// 整片最多自动修补多少个区间，防止坏文件把导出拖成无限循环
        let maxRepairedRegions = 20

        var recoveryInfo: ExportRecoveryInfo?
        do {
            try await withThrowingTaskGroup(of: ExportRecoveryInfo?.self) { group in
            group.addTask {
                var lastAppendedPTS = CMTime.invalid
                /// 保留最后一帧，坏帧位置用它顶替，保证时间轴不断档
                var lastAppendedBuffer: CMSampleBuffer?
                var nextStart = CMTime.zero
                var damageStart = CMTime.invalid
                var emptyAttempts = 0
                var repairedRegions = 0
                var patchedFrames = 0
                var skippedSeconds: Double = 0
                var lastReported = -1.0
                // 单次损坏最多补 2 秒；超过这个量就不是零星坏帧，不再用静止帧硬填
                let maxPatchedFrames = max(1, Int(ceil(2.0 / max(0.001, frameInterval.seconds))))

                /// 复制一帧并换上新时间戳：像素数据复用，只改 PTS / 时长
                func retimedCopy(_ buffer: CMSampleBuffer, at pts: CMTime) -> CMSampleBuffer? {
                    var timing = CMSampleTimingInfo(duration: frameInterval,
                                                    presentationTimeStamp: pts,
                                                    decodeTimeStamp: .invalid)
                    var copy: CMSampleBuffer?
                    let status = CMSampleBufferCreateCopyWithNewTiming(
                        allocator: kCFAllocatorDefault,
                        sampleBuffer: buffer,
                        sampleTimingEntryCount: 1,
                        sampleTimingArray: &timing,
                        sampleBufferOut: &copy
                    )
                    return status == noErr ? copy : nil
                }

                func appendWithBackpressure(_ buffer: CMSampleBuffer) async throws {
                    while !videoInput.isReadyForMoreMediaData {
                        if writer.status != .writing || cancelled() {
                            throw ExportError.cancelled
                        }
                        try? await Task.sleep(nanoseconds: 2_000_000)
                    }
                    // writer 在「刚判断完可写」到「真正 append」之间也可能因为磁盘满 / 编码器
                    // 内部错误转成 failed，此时 append 会抛 ObjC 异常直接崩 App，必须先复核状态
                    guard writer.status == .writing else {
                        throw ExportError.exportFailed(
                            writer.error?.localizedDescription ?? "编码器已中断"
                        )
                    }
                    videoInput.append(buffer)
                }

                func reportProgress(_ pts: CMTime) async {
                    // 每帧都回调主线程会让 SwiftUI 每帧重绘一次，长片导出被拖慢；
                    // 进度按 1% 粒度上报，几十次足矣。
                    let value = min(0.98, max(0, pts.seconds / totalSeconds))
                    if value - lastReported >= 0.01 {
                        lastReported = value
                        await progressHandler?(value)
                    }
                }

                while true {
                    if cancelled() { throw ExportError.cancelled }
                    let (reader, output) = try makeVideoReader(startingAt: nextStart)
                    reader.startReading()
                    var appendedThisPass = 0

                    while let buffer = output.copyNextSampleBuffer() {
                        // 取消要立刻生效：长片读一帧就要拷贝一次，别等整段读完才发现用户点了取消
                        if cancelled() {
                            reader.cancelReading()
                            throw ExportError.cancelled
                        }
                        let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
                        // 断点续读后严格保持时间递增
                        if lastAppendedPTS.isValid, CMTimeCompare(pts, lastAppendedPTS) <= 0 {
                            continue
                        }

                        // 解码器遇到坏帧大多是「静默丢包」：reader 不进 failed，只是 PTS 直接跳过一格。
                        // 所以除了等 reader 报错，还要主动在时间网格上找空洞，用上一帧补齐，
                        // 否则成片会在损坏处抖一下、时长也可能塌掉。
                        if !dropFrames, !damageStart.isValid, lastAppendedPTS.isValid {
                            let hole = CMTimeGetSeconds(CMTimeSubtract(pts, lastAppendedPTS)) - expectedStep
                            if hole > expectedStep * 0.6 {
                                let missing = Int((hole / frameInterval.seconds).rounded())
                                if missing > 0, missing <= maxPatchedFrames {
                                    let template = lastAppendedBuffer ?? buffer
                                    var time = lastAppendedPTS
                                    var filled = 0
                                    for _ in 0..<missing {
                                        time = CMTimeAdd(time, frameInterval)
                                        guard let copy = retimedCopy(template, at: time) else { break }
                                        try await appendWithBackpressure(copy)
                                        lastAppendedPTS = time
                                        filled += 1
                                    }
                                    if filled > 0 {
                                        patchedFrames += filled
                                        repairedRegions += 1
                                    }
                                } else if missing > maxPatchedFrames {
                                    // 洞太大就不是零星坏帧了，硬填会变成几秒静止画面
                                    skippedSeconds += hole
                                }
                            }
                        }

                        // 解码器恢复后，用相邻帧把损坏期间缺的帧位补齐：
                        // 时间戳仍按原网格走，总时长和音轨保持对齐。
                        if damageStart.isValid {
                            let gap = CMTimeGetSeconds(CMTimeSubtract(pts, damageStart))
                            let missing = max(0, Int(((gap + 1e-6) / max(0.001, frameInterval.seconds)).rounded(.down)))
                            if missing > 0, missing <= maxPatchedFrames {
                                // 有上一帧就用上一帧顶替；片头损坏则用读到的下一帧回填
                                let template = lastAppendedBuffer ?? buffer
                                for index in 0..<missing {
                                    let time = CMTimeAdd(damageStart,
                                                         CMTimeMultiply(frameInterval, multiplier: Int32(index)))
                                    if let copy = retimedCopy(template, at: time) {
                                        try await appendWithBackpressure(copy)
                                        lastAppendedPTS = time
                                        patchedFrames += 1
                                    }
                                }
                            }
                            damageStart = .invalid
                        }

                        // 片头这段：用封面顶掉原画面（时长 / 音轨都不动，只是开头这 0.5 秒换成封面）
                        if let coverPlane, pts.seconds < coverFrameSeconds,
                           let coverBuffer = Self.coverSampleBuffer(coverPlane, timingFrom: buffer) {
                            try await appendWithBackpressure(coverBuffer)
                            lastAppendedPTS = pts
                            lastAppendedBuffer = coverBuffer
                            appendedThisPass += 1
                            await reportProgress(pts)
                            continue
                        }

                        // 目标帧率低于源帧率时按时间网格抽帧（不插帧，只丢帧）
                        if dropFrames,
                           lastAppendedPTS.isValid,
                           CMTimeGetSeconds(CMTimeSubtract(pts, lastAppendedPTS)) < frameInterval.seconds * 0.9 {
                            continue
                        }

                        try await appendWithBackpressure(buffer)
                        lastAppendedPTS = pts
                        lastAppendedBuffer = buffer
                        appendedThisPass += 1
                        await reportProgress(pts)
                    }

                    guard reader.status == .failed else { break }

                    let detail = reader.error.map {
                        "\(($0 as NSError).domain) \(($0 as NSError).code) · \($0.localizedDescription)"
                    } ?? "未知错误"

                    // 快路径（NV12 直读）遇到解码错误时不要就地冻结或跳段：同一位置逐帧合成
                    // 往往能正常解码，直接上抛让上层降级重导，避免把好画面填成静止帧。
                    if canReadTrackDirectly {
                        let at = lastAppendedPTS.isValid
                            ? CMTimeAdd(lastAppendedPTS, frameInterval)
                            : nextStart
                        throw ExportError.videoDecodeFailed(position: CMTimeGetSeconds(at),
                                                            detail: detail,
                                                            canRetrySlow: true)
                    }
                    let anchor = lastAppendedPTS.isValid
                        ? CMTimeAdd(lastAppendedPTS, frameInterval)
                        : nextStart
                    let failedAt = CMTimeCompare(anchor, nextStart) < 0 ? nextStart : anchor
                    if !damageStart.isValid || appendedThisPass > 0 {
                        damageStart = failedAt
                    }

                    // 已经到尾帧：丢掉最后这一小段就结束，没必要报错
                    let remaining = CMTimeSubtract(compositionDuration, failedAt)
                    if CMTimeCompare(remaining, CMTimeMultiply(frameInterval, multiplier: 2)) <= 0 {
                        repairedRegions += 1
                        skippedSeconds += max(0, CMTimeGetSeconds(remaining))
                        break
                    }

                    if appendedThisPass == 0 {
                        emptyAttempts += 1
                    } else {
                        emptyAttempts = 0
                    }
                    if emptyAttempts >= maxEmptyRetries || repairedRegions >= maxRepairedRegions {
                        throw ExportError.videoDecodeFailed(
                            position: CMTimeGetSeconds(damageStart.isValid ? damageStart : failedAt),
                            detail: detail
                        )
                    }

                    // 有正常帧时只跳过坏掉的那一帧，下一轮读到新帧后用它/上一帧补齐；
                    // 从断点开头就解不出来才逐步拉大跳过区间。
                    // 0.5s → 1s → 2s → 4s 逐步拉大：坏 GOP 通常是 2 秒左右一结
                    let skipSeconds = appendedThisPass == 0
                        ? min(4.0, 0.5 * pow(2.0, Double(emptyAttempts - 1)))
                        : frameInterval.seconds
                    let resumeAt = CMTimeAdd(failedAt, CMTime(seconds: skipSeconds, preferredTimescale: 600))
                    if CMTimeCompare(resumeAt, compositionDuration) >= 0 { break }
                    nextStart = resumeAt
                    skippedSeconds += skipSeconds
                    repairedRegions += 1
                }

                videoInput.markAsFinished()
                guard repairedRegions > 0 || patchedFrames > 0 else { return nil }
                return ExportRecoveryInfo(repairedRegions: repairedRegions, skippedSeconds: skippedSeconds)
            }

            group.addTask {
                guard let audioReader else { return nil }
                while let buffer = audioReader.copyNextSampleBuffer() {
                    if cancelled() { break }
                    guard let audioWriter else { break }
                    while !audioWriter.isReadyForMoreMediaData {
                        if writer.status != .writing || cancelled() { return nil }
                        if audioReadSession?.status == .failed { return nil }
                        try? await Task.sleep(nanoseconds: 2_000_000)
                    }
                    // 同视频轨：failed 的 writer 上 append 会抛 ObjC 异常，这里静默丢掉音轨
                    guard writer.status == .writing else { return nil }
                    audioWriter.append(buffer)
                }
                audioWriter?.markAsFinished()
                return nil
            }

                for try await info in group {
                    if let info { recoveryInfo = info }
                }
            }
        } catch {
            // 视频恢复失败或其他中断：收尾掉写了一半的文件，别把残留留在临时目录
            writer.cancelWriting()
            audioReadSession?.cancelReading()
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }

        audioReadSession?.cancelReading()
        if let recoveryInfo {
            await recoveryHandler?(recoveryInfo)
        }

        // 音频读失败必须显式报错：以前只管 writer.status，reader 挂了也「成功」收尾，
        // 结果就是 30 分钟导成 5 分钟。视频轨的失败已经在读取循环里处理/抛出。
        if let session = audioReadSession, session.status == .failed, audioWriter != nil {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            let detail = session.error.map { "\(($0 as NSError).domain) \(($0 as NSError).code) · \($0.localizedDescription)" } ?? "未知错误"
            throw ExportError.audioDecodeFailed(detail)
        }

        // 收尾前再确认一次：用户在最后几帧点了取消，别把成片写出来
        if cancelled() {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.cancelled
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        if cancelled(), writer.status != .cancelled {
            writer.cancelWriting()
        }
        if cancelled() {
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.cancelled
        }
        await progressHandler?(1)

        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            let detail = writer.error.map { "\(($0 as NSError).domain) \(($0 as NSError).code) · \($0.localizedDescription)" } ?? "未知错误"
            throw ExportError.exportFailed(detail)
        }
        return outputURL
    }

    /// 只导音轨：按用户选的码率 / 采样率把整条时间轴重编码成 AAC，写进 m4a。
    /// 不用 `AVAssetExportPresetAppleM4A`：那个预设的码率写死，用户在面板里选 192/256 都不生效。
    public static func exportAudioOnly(
        composition: AVMutableComposition,
        bitrate: Int,
        sampleRate: Int,
        audioMix: AVAudioMix? = nil,
        cancelToken: ExportCancelToken? = nil,
        progressHandler: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        let audioTracks = composition.tracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw ExportError.exportFailed("时间轴里没有可导出的音轨")
        }
        let duration = composition.duration.seconds
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-export-\(UUID().uuidString).m4a")
        try? FileManager.default.removeItem(at: outputURL)

        let cancelled: () -> Bool = {
            if Task.isCancelled { return true }
            return cancelToken?.isCancelled ?? false
        }

        let reader = try AVAssetReader(asset: composition)
        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2
        ]
        // 音量 / 淡入淡出都在 audioMix 里，只读单轨时它不会生效，所以统一走 mix output
        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcmSettings)
        output.audioMix = audioMix
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error.map { ExportError.audioDecodeFailed($0.localizedDescription) }
                ?? ExportError.exportFailed("音频读取失败")
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: bitrate
        ])
        writerInput.expectsMediaDataInRealTime = false
        writer.add(writerInput)
        guard writer.startWriting() else {
            throw writer.error.map { ExportError.exportFailed($0.localizedDescription) }
                ?? ExportError.exportFailed("音频写入失败")
        }
        writer.startSession(atSourceTime: .zero)

        while let buffer = output.copyNextSampleBuffer() {
            if cancelled() {
                reader.cancelReading()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw ExportError.cancelled
            }
            while !writerInput.isReadyForMoreMediaData {
                if cancelled() {
                    reader.cancelReading()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    throw ExportError.cancelled
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            writerInput.append(buffer)
            let seconds = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            if duration > 0 {
                await progressHandler?(min(0.99, max(0, seconds / duration)))
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw reader.error.map { ExportError.audioDecodeFailed($0.localizedDescription) }
                ?? ExportError.exportFailed("音频读取失败")
        }
        writerInput.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        if cancelled() {
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.cancelled
        }
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            throw writer.error.map { ExportError.exportFailed($0.localizedDescription) }
                ?? ExportError.exportFailed("音频导出失败")
        }
        await progressHandler?(1)
        return outputURL
    }

    /// 把导出结果另存到用户选择的目录（macOS 用 NSSavePanel 后调用）。
    public static func moveExport(_ sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: sourceURL, to: destinationURL)
    }
}
