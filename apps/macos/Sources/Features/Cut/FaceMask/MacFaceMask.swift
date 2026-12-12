import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

// MARK: - 打码方式

enum MacFaceMaskStyle: String, CaseIterable, Identifiable {
    case pixelate
    case blur
    case solid
    case blurNoise

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pixelate: return T("马赛克")
        case .blur: return T("高斯模糊")
        case .solid: return T("纯色 / 黑块")
        case .blurNoise: return T("模糊 + 轻噪点")
        }
    }

    var detail: String {
        switch self {
        case .pixelate:
            return T("块大小跟着脸宽走（约脸宽 1/12），大脸不会糊成一片，小脸也不会等于没打。")
        case .blur:
            return T("半径同样跟脸宽走，观感更像新闻里的处理方式。")
        case .solid:
            return T("最保险，但不好看，适合正式场合。")
        case .blurNoise:
            return T("模糊再叠一层轻噪点，抗「人脸还原」工具的效果稍好一点。")
        }
    }

    var symbol: String {
        switch self {
        case .pixelate: return "square.grid.3x3.fill"
        case .blur: return "drop.halffull"
        case .solid: return "rectangle.fill"
        case .blurNoise: return "circle.dotted"
        }
    }
}

enum MacFaceMaskPrefs {
    static let styleKey = "face.mask.style"
}

struct MacFaceMaskResult {
    let url: URL
    let duration: Double
    let faceCount: Int
    let framesWithFaces: Int
    let style: MacFaceMaskStyle
    let sourceTitle: String
}

enum MacFaceMaskError: LocalizedError {
    case noVideoTrack
    case noFaceFound
    case readerFailed(String)
    case writerFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return T("这个文件里没有视频画面")
        case .noFaceFound: return T("整段视频没有检测到人脸")
        case .readerFailed(let reason): return T("读取视频失败：{1}", reason)
        case .writerFailed(let reason): return T("写出视频失败：{1}", reason)
        case .cancelled: return T("已取消")
        }
    }
}

// MARK: - 逐帧检测 + 重编码

enum MacFaceMasker {

    /// 等写入口腾出空位：可取消、可感知 writer 失败。
    /// 老写法 `while !isReadyForMoreMediaData { usleep(2000) }` 在 writer 失败后会永久自旋，
    /// 取消也进不来，整个打码流程就吊死在那条线程上。
    static func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            if Task.isCancelled { throw MacFaceMaskError.cancelled }
            switch writer.status {
            case .writing, .unknown:
                break
            default:
                throw MacFaceMaskError.writerFailed(writer.error?.localizedDescription ?? T("写入未完成"))
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    static func estimate(duration: Double, style: MacFaceMaskStyle) -> Double {
        // macOS 端实测比 iOS 快约 3 倍（Apple 芯片上 20 秒片子约 5 秒跑完），估时按 0.30 每秒给
        let base = 1.0 + duration * 0.30
        return style == .blurNoise ? base + duration * 0.05 : base
    }

    static func estimateLabel(_ seconds: Double) -> String {
        if seconds < 60 { return T("约 {1} 秒", Int(seconds.rounded(.up))) }
        let minutes = Int(seconds) / 60
        let rest = Int(seconds) % 60
        if rest == 0 { return T("约 {1} 分钟", minutes) }
        return T("约 {1} 分 {2} 秒", minutes, rest)
    }

    static func run(
        url: URL,
        style: MacFaceMaskStyle,
        onProgress: @escaping (Double) -> Void
    ) async throws -> MacFaceMaskResult {
        let asset = AVURLAsset(url: url)
        guard let videoTrack = (try? await asset.loadTracks(withMediaType: .video))?.first else {
            throw MacFaceMaskError.noVideoTrack
        }

        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let transform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
        let orientedSize = transform.maskIsQuarterTurn
            ? CGSize(width: naturalSize.height, height: naturalSize.width)
            : naturalSize
        let nominalFPS = max((try? await videoTrack.load(.nominalFrameRate)) ?? 0, 1)
        let totalFrames = max(Int((duration * Double(nominalFPS)).rounded()), 1)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw MacFaceMaskError.readerFailed(T("无法读取视频轨道"))
        }
        reader.add(videoOutput)

        let audioTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-face-mask-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let width = Int(orientedSize.width.rounded())
        let height = Int(orientedSize.height.rounded())
        let bitrate = max(Int(Double(width * height) * Double(nominalFPS) * 0.10), 2_000_000)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        guard writer.canAdd(videoInput) else {
            throw MacFaceMaskError.writerFailed(T("无法写入视频轨道"))
        }
        writer.add(videoInput)

        guard writer.startWriting(), reader.startReading() else {
            throw MacFaceMaskError.writerFailed(
                writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? T("无法开始")
            )
        }
        writer.startSession(atSourceTime: .zero)

        let context = CIContext(options: [.cacheIntermediates: false])
        let detScale = min(1, 720 / max(orientedSize.width, orientedSize.height))
        var tracker = MaskFaceTracker()
        var frameIndex = 0
        var framesWithFaces = 0
        let detector = MaskFaceDetector()
        let stride = 2

        while let sample = videoOutput.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw MacFaceMaskError.cancelled
            }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let presentation = CMSampleBufferGetPresentationTimeStamp(sample)

            let rendered: CVPixelBuffer? = autoreleasepool {
                let base = uprightImage(pixelBuffer: pixelBuffer, transform: transform, size: orientedSize)

                if frameIndex % stride == 0 {
                    let small = base.maskScaled(by: detScale)
                    let observations = detector.detect(image: small)
                    tracker.update(observations: observations, frame: frameIndex, maxAge: stride * 2 + 4)
                }

                let rects = tracker.rects(at: frameIndex, viewSize: orientedSize, maxAge: stride * 2 + 4)
                if !rects.isEmpty { framesWithFaces += 1 }

                let masked = applyMasks(to: base, rects: rects, size: orientedSize, style: style, context: context)

                guard let pool = adaptor.pixelBufferPool else { return nil }
                var target: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target)
                guard let target else { return nil }
                context.render(
                    masked,
                    to: target,
                    bounds: CGRect(origin: .zero, size: orientedSize),
                    colorSpace: CGColorSpaceCreateDeviceRGB()
                )
                return target
            }

            if let rendered {
                // 等待写入口就绪时必须可取消、且 writer 一旦失败要立刻抛出，
                // 否则 writer 失败后 isReadyForMoreMediaData 恒为 false，这里会永久卡住。
                try await Self.waitUntilReady(videoInput, writer: writer)
                adaptor.append(rendered, withPresentationTime: presentation)
            }

            frameIndex += 1
            if frameIndex % 5 == 0 {
                let value = min(1, Double(frameIndex) / Double(max(totalFrames, 1)))
                onProgress(min(value, 0.95))
            }
        }

        onProgress(0.96)
        videoInput.markAsFinished()

        await writer.finishWriting()
        onProgress(1)

        if writer.status != .completed {
            try? FileManager.default.removeItem(at: outputURL)
            throw MacFaceMaskError.writerFailed(writer.error?.localizedDescription ?? T("写入未完成"))
        }
        if tracker.totalFaces == 0 {
            try? FileManager.default.removeItem(at: outputURL)
            throw MacFaceMaskError.noFaceFound
        }

        // 音频单独封一层：AVAssetWriter 的音频透传输入在 mp4 上 canAdd 会返回 false
        var finalURL = outputURL
        if audioTrack != nil {
            finalURL = try await muxAudio(from: asset, video: outputURL)
            try? FileManager.default.removeItem(at: outputURL)
        }

        return MacFaceMaskResult(
            url: finalURL,
            duration: duration,
            faceCount: tracker.totalFaces,
            framesWithFaces: framesWithFaces,
            style: style,
            sourceTitle: url.deletingPathExtension().lastPathComponent
        )
    }

    /// 把无声视频和原音轨用 passthrough 封到一起（不重编码）。
    static func muxAudio(from asset: AVURLAsset, video: URL) async throws -> URL {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        guard let sourceVideo = (try? await videoAsset.loadTracks(withMediaType: .video))?.first,
              let compVideo = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw MacFaceMaskError.writerFailed(T("无法封装视频轨"))
        }
        let videoDuration = (try? await videoAsset.load(.duration)) ?? .zero
        let videoRange = (try? await sourceVideo.load(.timeRange))
            ?? CMTimeRange(start: .zero, duration: videoDuration)
        try compVideo.insertTimeRange(videoRange, of: sourceVideo, at: .zero)
        if let transform = try? await sourceVideo.load(.preferredTransform) {
            compVideo.preferredTransform = transform
        }

        if let audioTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first,
           let compAudio = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
           ),
           let audioRange = try? await audioTrack.load(.timeRange) {
            let audioLength = CMTimeMinimum(audioRange.duration, videoRange.duration)
            if audioLength > .zero {
                try? compAudio.insertTimeRange(
                    CMTimeRange(start: audioRange.start, duration: audioLength),
                    of: audioTrack,
                    at: .zero
                )
            }
        }

        guard let session = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw MacFaceMaskError.writerFailed(T("无法创建封装会话"))
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-face-mask-mux-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: url)
        session.outputURL = url
        let types = session.supportedFileTypes
        session.outputFileType = types.contains(.mp4) ? .mp4 : (types.first ?? .mov)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw MacFaceMaskError.writerFailed(session.error?.localizedDescription ?? T("音频封装失败"))
        }
        return url
    }

    // MARK: 画面

    static func uprightImage(
        pixelBuffer: CVPixelBuffer,
        transform: CGAffineTransform,
        size: CGSize
    ) -> CIImage {
        var image = CIImage(cvPixelBuffer: pixelBuffer)
        if !transform.isIdentity {
            image = image.transformed(by: transform)
            let extent = image.extent
            if extent.origin != .zero {
                image = image.transformed(
                    by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
                )
            }
        }
        return image.cropped(to: CGRect(origin: .zero, size: size))
    }

    static func applyMasks(
        to base: CIImage,
        rects: [CGRect],
        size: CGSize,
        style: MacFaceMaskStyle,
        context: CIContext
    ) -> CIImage {
        guard !rects.isEmpty else { return base }
        var result = base
        for rect in rects {
            let patch: CIImage
            switch style {
            case .pixelate:
                let scale = max(8, rect.width / 12)
                patch = base.clampedToExtent()
                    .applyingFilter("CIPixellate", parameters: [
                        kCIInputScaleKey: scale,
                        kCIInputCenterKey: CIVector(x: rect.midX, y: rect.midY)
                    ])
                    .cropped(to: rect)
            case .blur:
                patch = base.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [
                        kCIInputRadiusKey: max(12, rect.width * 0.09)
                    ])
                    .cropped(to: rect)
            case .solid:
                patch = CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.06)).cropped(to: rect)
            case .blurNoise:
                let blurred = base.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [
                        kCIInputRadiusKey: max(10, rect.width * 0.075)
                    ])
                    .cropped(to: rect)
                let noise = CIFilter(name: "CIRandomGenerator")?.outputImage ?? CIImage.empty()
                let tinted = noise
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 0.35, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 0.35, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 0.35, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.35)
                    ])
                    .cropped(to: rect)
                patch = tinted.composited(over: blurred)
            }
            result = patch.composited(over: result)
        }
        return result.cropped(to: CGRect(origin: .zero, size: size))
    }
}

// MARK: - 检测
