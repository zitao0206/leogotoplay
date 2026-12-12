import AppKit
import AVFoundation
import LeogotoPlayCore
import SwiftUI

// MARK: - 数据

enum MacVideoSplitPrefs {
    static let partsKey = "split.parts"
}

/// 分割出来的一段
struct MacSplitPart: Identifiable {
    let id = UUID()
    /// 第几段，从 1 开始
    let index: Int
    var start: Double
    var end: Double
    var url: URL?
    var fileSize: Int64 = 0

    var duration: Double { max(0, end - start) }
    var timeLabel: String { "\(splitStamp(start)) – \(splitStamp(end))" }
}

/// 带一位小数的时间码：00:03.3，半个字的差别在这类分段上比整秒更有用
func splitStamp(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00.0" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = seconds - Double(h * 3600 + m * 60)
    if h > 0 {
        return String(format: "%d:%02d:%04.1f", h, m, s)
    }
    return String(format: "%02d:%04.1f", m, s)
}

enum MacVideoSplitError: LocalizedError {
    case tooShort
    case noVideoTrack
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .tooShort: return T("视频太短，分出来每段不到 1 秒了")
        case .noVideoTrack: return T("这个视频没有可分割的画面轨道")
        case .exportFailed(let reason): return T("分割失败：{1}", reason)
        }
    }
}

struct MacSplitResult {
    var parts: [MacSplitPart]
    var tempDir: URL
    /// 原片名，导出时当文件名前缀
    var baseName: String

    var totalDuration: Double { parts.reduce(0) { $0 + $1.duration } }
}

// MARK: - 分割器

enum MacVideoSplitter {

    static let minParts = 2
    static let maxParts = 20
    /// 每段最短 1 秒，短于这个就没法分了
    static let minPartDuration = 1.0

    static func canSplit(duration: Double, parts: Int) -> Bool {
        parts >= minParts && parts <= maxParts && duration / Double(parts) >= minPartDuration
    }

    /// 按累计边界均分，最后一段吃掉取整余量，保证首尾对得上原片
    static func plan(duration: Double, parts: Int) -> [MacSplitPart] {
        guard parts > 0, duration > 0 else { return [] }
        var result: [MacSplitPart] = []
        for index in 0..<parts {
            let start = duration * Double(index) / Double(parts)
            let end = index == parts - 1 ? duration : duration * Double(index + 1) / Double(parts)
            result.append(MacSplitPart(index: index + 1, start: start, end: end))
        }
        return result
    }

    /// 帧精确切割：按原片码率重编码，段数与时长严格均分，几段加起来≈原片体积
    static func run(
        url: URL,
        parts: Int,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> MacSplitResult {
        let asset = AVURLAsset(url: url)
        let source = try await MacSplitEncoder.load(asset)
        let duration = source.duration
        guard canSplit(duration: duration, parts: parts) else {
            throw MacVideoSplitError.tooShort
        }

        let baseName = url.deletingPathExtension().lastPathComponent
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-split-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        var planned = plan(duration: duration, parts: parts)

        for index in planned.indices {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: tempDir)
                throw CancellationError()
            }
            let part = planned[index]
            let output = tempDir.appendingPathComponent("\(baseName)-\(part.index).mp4")
            let base = Double(index) / Double(parts)
            onProgress(base, T("正在切第 {1} / {2} 段", part.index, parts))

            let range = CMTimeRange(
                start: CMTime(seconds: part.start, preferredTimescale: 600),
                duration: CMTime(seconds: part.end - part.start, preferredTimescale: 600)
            )
            do {
                try await MacSplitEncoder.encode(
                    asset: asset,
                    source: source,
                    range: range,
                    to: output
                ) { fraction in
                    // 段内进度折算到整条进度条上
                    onProgress(
                        min(1, base + (1.0 / Double(parts)) * fraction),
                        T("正在切第 {1} / {2} 段", part.index, parts)
                    )
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: tempDir)
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: tempDir)
                throw MacVideoSplitError.exportFailed(error.localizedDescription)
            }

            let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
            planned[index].url = output
            planned[index].fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }

        onProgress(1.0, T("分割完成"))
        return MacSplitResult(parts: planned, tempDir: tempDir, baseName: baseName)
    }

    /// 分割产生的临时文件在关窗时一并清掉
    static func cleanUp(_ result: MacSplitResult?) {
        guard let result else { return }
        try? FileManager.default.removeItem(at: result.tempDir)
    }

    // MARK: 估时

    /// 重编码比透传慢：按每秒 0.45 秒估，另加每段 0.8 秒的封装开销
    static func estimate(duration: Double, parts: Int) -> TimeInterval {
        max(3, duration * 0.45 + Double(parts) * 0.8)
    }

    static func estimateLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return T("约 {1} 秒", total) }
        let m = total / 60
        let r = total % 60
        return r == 0 ? T("约 {1} 分钟", m) : T("约 {1} 分 {2} 秒", m, r)
    }
}

// MARK: - 独立窗口

@MainActor
final class MacVideoSplitWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacVideoSplitWindowManager()

    private var window: NSWindow?

    func open(library: LibraryStore) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        MacWindowTitles.set(window, key: "一键分割视频")
        window.subtitle = "LeoCool"
        window.minSize = NSSize(width: 840, height: 640)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        window.center()
        window.delegate = self

        let testPath = UserDefaults.standard.string(forKey: "videoSplitTestURL")
        let root = MacVideoSplitView(
            library: library,
            onClose: { [weak window] in window?.close() },
            debugURL: testPath.map { URL(fileURLWithPath: $0) }
        )
        .tint(MacTheme.accent)
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

// MARK: - 帧精确编码（见 run 的说明）

/// 帧精确分割：按原片码率重编码每段。
///
/// 为什么不用透传（passthrough）：透传只能在关键帧上切，为了凑够段数，每段都得从
/// 前一个关键帧开始，相邻段之间重复了同一批 GOP，6 段加起来比原片大 30% 是常态。
/// 想要「段数与时长严格均分」又要「总体积≈原片」，只能按原片码率重编码一次：
/// 视频按 estimatedDataRate 给平均码率，音频沿用原采样率与声道、按 128k 编码，
/// 于是 N 段的字节数之和基本等于原片字节数。
enum MacSplitEncoder {

    struct Source {
        let videoTrack: AVAssetTrack
        let audioTrack: AVAssetTrack?
        let transform: CGAffineTransform
        let naturalSize: CGSize
        let frameRate: Float
        let videoBitrate: Int
        let audioSampleRate: Double
        let audioChannels: Int
        let audioBitrate: Int
        let duration: Double
    }

    // MARK: - 读取源信息

    static func load(_ asset: AVURLAsset) async throws -> Source {
        guard let videoTrack = (try? await asset.loadTracks(withMediaType: .video))?.first else {
            throw MacVideoSplitError.noVideoTrack
        }
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let transform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080)
        let frameRate = max((try? await videoTrack.load(.nominalFrameRate)) ?? 30, 1)
        let dataRate = (try? await videoTrack.load(.estimatedDataRate)) ?? 0
        let audioTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first

        var sampleRate = 44_100.0
        var channels = 2
        var audioBitrate = 128_000
        if let audioTrack,
           let descriptions = try? await audioTrack.load(.formatDescriptions),
           let first = descriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee {
            if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
            if asbd.mChannelsPerFrame > 0 { channels = Int(asbd.mChannelsPerFrame) }
            // AAC 编码器对「低采样率 + 高码率」的组合是直接拒绝的（22050 Hz 单声道给 128k
            // 会报「无法编码媒体」），所以沿源音频码率再抬 20%，并夹在 32k–160k 之间。
            let sourceRate = (try? await audioTrack.load(.estimatedDataRate)) ?? 0
            let guess = sourceRate > 8_000
                ? Int(Double(sourceRate) * 1.2)
                : Int(sampleRate * Double(max(channels, 1)) * 1.1)
            audioBitrate = min(max(guess, 32_000), 160_000)
        }

        // 源片没给码率（少见）时按 8 Mbps 兜底，至少不会把 4K 片压成糊。
        // 给了码率就再抬 15% 的余量：重编码一次总会有损失，留点余量能把
        // 「几段加起来比原片小一截」拉回到和原片基本持平。
        let bitrate = dataRate > 100_000 ? Int(dataRate * 1.15) : 8_000_000

        return Source(
            videoTrack: videoTrack,
            audioTrack: audioTrack,
            transform: transform,
            naturalSize: naturalSize,
            frameRate: frameRate,
            videoBitrate: bitrate,
            audioSampleRate: sampleRate,
            audioChannels: min(max(channels, 1), 2),
            audioBitrate: audioBitrate,
            duration: duration
        )
    }

    // MARK: - 编码一段

    static func encode(
        asset: AVURLAsset,
        source: Source,
        range: CMTimeRange,
        to url: URL,
        onProgress: @escaping (Double) -> Void
    ) async throws {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range

        let videoOutput = AVAssetReaderTrackOutput(
            track: source.videoTrack,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw MacVideoSplitError.exportFailed(T("无法读取视频轨道"))
        }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack = source.audioTrack {
            let output = AVAssetReaderTrackOutput(
                track: audioTrack,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                    AVSampleRateKey: source.audioSampleRate,
                    AVNumberOfChannelsKey: source.audioChannels
                ]
            )
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let width = Int(source.naturalSize.width.rounded())
        let height = Int(source.naturalSize.height.rounded())
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: source.videoBitrate,
            AVVideoExpectedSourceFrameRateKey: Int(source.frameRate),
            AVVideoMaxKeyFrameIntervalKey: max(Int(source.frameRate * 2), 2)
        ]
        // H.264 才给 profile，HEVC 交给系统默认，给了反而可能不被接受
        compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = source.transform
        guard writer.canAdd(videoInput) else {
            throw MacVideoSplitError.exportFailed(T("这台机器不支持这种画面尺寸"))
        }
        writer.add(videoInput)

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: source.audioSampleRate,
                AVNumberOfChannelsKey: source.audioChannels,
                AVEncoderBitRateKey: source.audioBitrate
            ]
            let input: AVAssetWriterInput
            if writer.canApply(outputSettings: settings, forMediaType: .audio) {
                input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            } else {
                // 系统不认这组码率就交给它自己挑，宁可音质略有出入也不能整段失败
                input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: source.audioSampleRate,
                    AVNumberOfChannelsKey: source.audioChannels
                ])
            }
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard writer.startWriting() else {
            throw MacVideoSplitError.exportFailed(
                writer.error?.localizedDescription ?? T("导出没有完成")
            )
        }
        writer.startSession(atSourceTime: .zero)

        // 不 startReading 就 copyNextSampleBuffer 会直接抛 ObjC 异常（不是 Swift error），
        // 外面 catch 不住，整条进程会 abort。
        guard reader.startReading() else {
            writer.cancelWriting()
            throw MacVideoSplitError.exportFailed(
                reader.error?.localizedDescription ?? T("无法读取视频轨道")
            )
        }

        do {
            try await writeInterleaved(
                reader: reader,
                videoOutput: videoOutput,
                videoInput: videoInput,
                adaptor: adaptor,
                audioOutput: audioOutput,
                audioInput: audioInput,
                writer: writer,
                start: range.start,
                duration: range.duration.seconds,
                onProgress: onProgress
            )
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        await writer.finishWriting()
        if writer.status != .completed || !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
            throw MacVideoSplitError.exportFailed(
                writer.error?.localizedDescription ?? T("导出没有完成")
            )
        }
    }

    // MARK: - 逐轨写入

    /// 视频与音频必须按时间戳交错写入：AVAssetWriter 对多条轨道有交错缓冲上限，
    /// 先把视频帧全写完再补音频，视频口会被堵在 isReadyForMoreMediaData==false 上，
    /// 进度条就会永远停在几个百分点（带音轨的片子必现，纯视频片子看不出来）。
    private static func writeInterleaved(
        reader: AVAssetReader,
        videoOutput: AVAssetReaderTrackOutput,
        videoInput: AVAssetWriterInput,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        audioOutput: AVAssetReaderTrackOutput?,
        audioInput: AVAssetWriterInput?,
        writer: AVAssetWriter,
        start: CMTime,
        duration: Double,
        onProgress: @escaping (Double) -> Void
    ) async throws {
        func nextVideo() -> CMSampleBuffer? { videoOutput.copyNextSampleBuffer() }
        func nextAudio() -> CMSampleBuffer? { audioOutput?.copyNextSampleBuffer() }

        var pendingVideo = nextVideo()
        var pendingAudio = audioInput == nil ? nil : nextAudio()

        while pendingVideo != nil || pendingAudio != nil {
            try checkCancellation(reader: reader, writer: writer)

            let videoTime = pendingVideo.map { CMSampleBufferGetPresentationTimeStamp($0) }
            let audioTime = pendingAudio.map { CMSampleBufferGetPresentationTimeStamp($0) }
            let takeVideo: Bool
            switch (videoTime, audioTime) {
            case let (v?, a?): takeVideo = CMTimeCompare(v, a) <= 0
            case (.some, nil): takeVideo = true
            default: takeVideo = false
            }

            if takeVideo, let sample = pendingVideo {
                if let pixelBuffer = CMSampleBufferGetImageBuffer(sample) {
                    let rebased = CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(sample), start)
                    try await waitUntilReady(videoInput, writer: writer)
                    adaptor.append(pixelBuffer, withPresentationTime: rebased)
                    if duration > 0 {
                        onProgress(min(0.98, max(0, rebased.seconds / duration)))
                    }
                }
                pendingVideo = nextVideo()
            } else if let sample = pendingAudio, let audioInput {
                if let shiftedSample = shifted(sample, by: start) {
                    try await waitUntilReady(audioInput, writer: writer)
                    audioInput.append(shiftedSample)
                }
                pendingAudio = nextAudio()
            } else {
                // 兜底：音频口已经被判为不可用，只可能剩视频队列
                pendingAudio = nil
            }
        }

        videoInput.markAsFinished()
        audioInput?.markAsFinished()
    }

    // MARK: - 工具

    private static func checkCancellation(reader: AVAssetReader, writer: AVAssetWriter) throws {
        guard !Task.isCancelled else {
            reader.cancelReading()
            writer.cancelWriting()
            throw CancellationError()
        }
    }

    /// 等写入口腾空位：可取消，且 writer 一旦失败立刻抛出（否则会永久卡住）
    private static func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            if Task.isCancelled {
                writer.cancelWriting()
                throw CancellationError()
            }
            switch writer.status {
            case .writing, .unknown:
                break
            default:
                throw MacVideoSplitError.exportFailed(
                    writer.error?.localizedDescription ?? T("导出没有完成")
                )
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// 把时间戳整体前移，让每段都从 0 开始
    private static func shifted(_ buffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count = 0
        CMSampleBufferGetSampleTimingInfoArray(
            buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count
        )
        guard count > 0 else { return nil }
        var infos = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        let status = CMSampleBufferGetSampleTimingInfoArray(
            buffer, entryCount: count, arrayToFill: &infos, entriesNeededOut: &count
        )
        guard status == noErr else { return nil }
        for index in 0..<count {
            if infos[index].presentationTimeStamp.isValid {
                infos[index].presentationTimeStamp = CMTimeSubtract(
                    infos[index].presentationTimeStamp, offset
                )
            }
            if infos[index].decodeTimeStamp.isValid {
                infos[index].decodeTimeStamp = CMTimeSubtract(
                    infos[index].decodeTimeStamp, offset
                )
            }
        }
        var out: CMSampleBuffer?
        let created = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: buffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &infos,
            sampleBufferOut: &out
        )
        return created == noErr ? out : nil
    }
}