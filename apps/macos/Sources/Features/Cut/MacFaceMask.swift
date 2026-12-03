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

            autoreleasepool {
                let base = uprightImage(pixelBuffer: pixelBuffer, transform: transform, size: orientedSize)

                if frameIndex % stride == 0 {
                    let small = base.maskScaled(by: detScale)
                    let observations = detector.detect(image: small)
                    tracker.update(observations: observations, frame: frameIndex, maxAge: stride * 2 + 4)
                }

                let rects = tracker.rects(at: frameIndex, viewSize: orientedSize, maxAge: stride * 2 + 4)
                if !rects.isEmpty { framesWithFaces += 1 }

                let masked = applyMasks(to: base, rects: rects, size: orientedSize, style: style, context: context)

                if let pool = adaptor.pixelBufferPool {
                    var target: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target)
                    if let target {
                        context.render(
                            masked,
                            to: target,
                            bounds: CGRect(origin: .zero, size: orientedSize),
                            colorSpace: CGColorSpaceCreateDeviceRGB()
                        )
                        while !videoInput.isReadyForMoreMediaData {
                            usleep(2000)
                        }
                        adaptor.append(target, withPresentationTime: presentation)
                    }
                }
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

final class MaskFaceDetector {
    private enum Backend {
        case visionGPU
        case coreImage
        case dead
    }

    private var backend: Backend = .visionGPU
    private let request: VNDetectFaceRectanglesRequest = {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        return request
    }()

    private let sequenceHandler = VNSequenceRequestHandler()

    private lazy var ciDetector = CIDetector(
        ofType: CIDetectorTypeFace,
        context: nil,
        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
    )

    /// 返回 (稳定 id, 归一化框)，框以左下角为原点，与 Vision 一致。
    func detect(image: CIImage) -> [(UUID?, CGRect)] {
        while true {
            switch backend {
            case .visionGPU:
                if let faces = run(on: image) { return faces }
                backend = .coreImage
            case .coreImage:
                return detectWithCoreImage(image)
            case .dead:
                return []
            }
        }
    }

    private func run(on image: CIImage) -> [(UUID?, CGRect)]? {
        do {
            try sequenceHandler.perform([request], on: image, orientation: .up)
            let faces = request.results ?? []
            return faces.map { ($0.uuid, $0.boundingBox) }
        } catch {
            return nil
        }
    }

    private func detectWithCoreImage(_ image: CIImage) -> [(UUID?, CGRect)] {
        let extent = image.extent
        guard extent.width > 1, extent.height > 1, let ciDetector else {
            backend = .dead
            return []
        }
        let features = ciDetector.features(in: image)
        return features.compactMap { feature in
            let box = feature.bounds
            guard box.width > 6, box.height > 6 else { return nil }
            let local = CGRect(
                x: box.minX - extent.minX,
                y: box.minY - extent.minY,
                width: box.width,
                height: box.height
            )
            return (nil, CGRect(
                x: local.minX / extent.width,
                y: local.minY / extent.height,
                width: local.width / extent.width,
                height: local.height / extent.height
            ))
        }
    }
}

// MARK: - 轨迹

private struct MaskTrackedFace {
    var rect: CGRect
    var lastFrame: Int
}

private struct MaskFaceTracker {
    private var tracks: [UUID: MaskTrackedFace] = [:]
    private(set) var totalFaces = 0

    mutating func update(observations: [(UUID?, CGRect)], frame: Int, maxAge: Int) {
        var claimed = Set<UUID>()

        for (uuid, rect) in observations {
            if let uuid, tracks[uuid] != nil, !claimed.contains(uuid) {
                claimed.insert(uuid)
                tracks[uuid] = MaskTrackedFace(
                    rect: blend(tracks[uuid]!.rect, rect, keep: 0.7),
                    lastFrame: frame
                )
                continue
            }
            if let match = nearest(to: rect, excluding: claimed) {
                claimed.insert(match)
                tracks[match] = MaskTrackedFace(
                    rect: blend(tracks[match]!.rect, rect, keep: 0.7),
                    lastFrame: frame
                )
            } else {
                let id = UUID()
                tracks[id] = MaskTrackedFace(rect: rect, lastFrame: frame)
                totalFaces += 1
                claimed.insert(id)
            }
        }

        tracks = tracks.filter { claimed.contains($0.key) || frame - $0.value.lastFrame < maxAge }
    }

    func rects(at frame: Int, viewSize: CGSize, maxAge: Int) -> [CGRect] {
        var result: [CGRect] = []
        for tracked in tracks.values {
            guard frame - tracked.lastFrame < maxAge else { continue }
            let normalized = tracked.rect
            let pixel = CGRect(
                x: normalized.minX * viewSize.width,
                y: normalized.minY * viewSize.height,
                width: normalized.width * viewSize.width,
                height: normalized.height * viewSize.height
            )
            let rect = pixel.maskExpanded(by: 0.28).maskClamped(in: CGRect(origin: .zero, size: viewSize))
            guard !rect.isEmpty else { continue }
            if result.contains(where: { $0.maskOverlapRatio(with: rect) > 0.6 }) { continue }
            result.append(rect)
        }
        return result
    }

    private func nearest(to rect: CGRect, excluding claimed: Set<UUID>) -> UUID? {
        var best: (UUID, CGFloat)?
        for (id, tracked) in tracks where !claimed.contains(id) {
            let limit = max(tracked.rect.width, tracked.rect.height) * 0.6
            let dx = tracked.rect.midX - rect.midX
            let dy = tracked.rect.midY - rect.midY
            let distance = sqrt(dx * dx + dy * dy)
            guard distance < limit else { continue }
            if best == nil || distance < best!.1 { best = (id, distance) }
        }
        return best?.0
    }

    private func blend(_ old: CGRect, _ new: CGRect, keep: CGFloat) -> CGRect {
        let rest = 1 - keep
        return CGRect(
            x: old.minX * keep + new.minX * rest,
            y: old.minY * keep + new.minY * rest,
            width: old.width * keep + new.width * rest,
            height: old.height * keep + new.height * rest
        )
    }
}

// MARK: - 小工具

private extension CIImage {
    func maskScaled(by scale: CGFloat) -> CIImage {
        guard scale != 1 else { return self }
        return transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(
                origin: .zero,
                size: extent.size.applying(CGAffineTransform(scaleX: scale, y: scale))
            ))
    }
}

private extension CGRect {
    var maskArea: CGFloat { width * height }

    func maskOverlapRatio(with other: CGRect) -> CGFloat {
        guard intersects(other) else { return 0 }
        let shared = intersection(other)
        return shared.width * shared.height / max(maskArea, 1)
    }

    func maskExpanded(by ratio: CGFloat) -> CGRect {
        insetBy(dx: -size.width * ratio, dy: -size.height * ratio)
    }

    func maskClamped(in bounds: CGRect) -> CGRect {
        let rect = intersection(bounds)
        return rect.isNull || rect.isEmpty ? .zero : rect
    }
}

private extension CGAffineTransform {
    var maskIsQuarterTurn: Bool {
        let angle = atan2(b, a)
        let degrees = Int((angle * 180 / .pi).rounded())
        return abs(degrees) == 90 || abs(degrees) == 270
    }
}

// MARK: - 独立窗口

@MainActor
final class MacFaceMaskWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacFaceMaskWindowManager()

    private var window: NSWindow?

    func open(library: LibraryStore) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = T("一键人脸打码")
        window.subtitle = "LeoCool"
        window.minSize = NSSize(width: 860, height: 640)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        window.center()
        window.delegate = self

        let testPath = UserDefaults.standard.string(forKey: "faceMaskTestURL")
        let root = MacFaceMaskView(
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
