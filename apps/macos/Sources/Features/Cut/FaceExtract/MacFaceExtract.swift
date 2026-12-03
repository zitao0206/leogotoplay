import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import Vision

// MARK: - 数据

/// 提到的一张脸（对应 iOS 的 ExtractedFace，图片换成 NSImage）
struct MacExtractedFace: Identifiable {
    let id = UUID()
    let image: NSImage
    /// 在视频里第一次出现的时间（秒）
    let time: Double
    /// Vision 的画面质量分，用来在同一张脸的多帧里挑最好的
    let quality: Float
}

struct MacFaceExtractResult {
    let faces: [MacExtractedFace]
    let duration: Double
}

enum MacFaceExtractError: LocalizedError {
    case noVideoTrack
    case noFaceFound
    case readerFailed(String)
    case saveFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return T("这个文件里没有视频画面")
        case .noFaceFound: return T("整段视频没有检测到清晰的人脸")
        case .readerFailed(let reason): return T("读取视频失败：{1}", reason)
        case .saveFailed(let reason): return T("保存失败：{1}", reason)
        case .cancelled: return T("已取消")
        }
    }
}

enum MacFaceExtractPrefs {
    private static let intervalKey = "face.extract.interval"

    static var frameInterval: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: intervalKey)
            guard stored > 0 else { return 1 }
            return min(max(stored, 1), 10)
        }
        set {
            UserDefaults.standard.set(min(max(newValue, 1), 10), forKey: intervalKey)
        }
    }
}

// MARK: - 提取器（与 iOS 同一套算法，输出改成 NSImage、保存改成写文件夹）

enum MacFaceExtractor {

    static let frameIntervalRange: ClosedRange<Double> = 1...10
    static let defaultFrameInterval: Double = 1
    static let maxFaces = 80
    private static let minFacePixels: CGFloat = 48

    struct Estimate {
        let duration: Double
        let frames: Int
        let seconds: Double
        let interval: Double

        var summary: String {
            let intervalText = T("每 {1} 秒 1 帧", Int(interval))
            return duration > 0
                ? T("视频 {1} · {2} · {3} 帧", duration.timecode, intervalText, frames)
                : T("{1} · {2} 帧", intervalText, frames)
        }

        var durationLabel: String { MacFaceExtractor.estimateLabel(seconds) }
    }

    private static let fallbackSecondsPerFrame: Double = 0.06

    static func estimate(url: URL, frameInterval: Double = defaultFrameInterval) async -> Estimate {
        let interval = clamp(frameInterval, 1, 10)
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let frames = max(1, Int((duration / interval).rounded(.up)))
        let perFrame = (await probeSecondsPerFrame(url: url)) ?? fallbackSecondsPerFrame
        let seconds = clamp(1.0 + Double(frames) * perFrame * 1.25, 2, 900)
        return Estimate(duration: duration, frames: frames, seconds: seconds, interval: interval)
    }

    static func estimateLabel(_ seconds: Double) -> String {
        if seconds < 60 { return T("约 {1} 秒", Int(seconds.rounded(.up))) }
        let minutes = Int(seconds) / 60
        let rest = Int(seconds) % 60
        if rest == 0 { return T("约 {1} 分钟", minutes) }
        return T("约 {1} 分 {2} 秒", minutes, rest)
    }

    private static func probeSecondsPerFrame(url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let geometry = await videoGeometry(of: asset) else { return nil }
        let track = geometry.track
        let transform = geometry.transform
        let size = geometry.size
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)

        let start = clamp(duration / 2, 0, max(duration - 0.3, 0))
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        )
        guard reader.startReading() else { return nil }
        defer { reader.cancelReading() }

        let detector = Detector()
        let scale = min(1, 720 / max(size.width, size.height))
        var timings: [Double] = []

        while timings.count < 3, let sample = output.copyNextSampleBuffer() {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let image = orientedImage(pixelBuffer, transform: transform, size: size)
            let detectionImage = scale < 1
                ? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : image
            let began = CACurrentMediaTime()
            _ = detector.detect(in: detectionImage)
            timings.append(CACurrentMediaTime() - began)
        }

        guard let last = timings.last, last > 0 else { return nil }
        let settled = timings.dropFirst()
        let perFrame = settled.isEmpty
            ? last / 2
            : settled.reduce(0, +) / Double(settled.count)
        return clamp(perFrame, 0.005, 2)
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }

    private struct VideoGeometry {
        let track: AVAssetTrack
        let transform: CGAffineTransform
        let size: CGSize
    }

    private static func videoGeometry(of asset: AVURLAsset) async -> VideoGeometry? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
        guard naturalSize.width > 1, naturalSize.height > 1 else { return nil }
        let size = transform.isQuarterTurn
            ? CGSize(width: naturalSize.height, height: naturalSize.width)
            : naturalSize
        guard size.width > 1, size.height > 1 else { return nil }
        return VideoGeometry(track: track, transform: transform, size: size)
    }

    static func run(
        url: URL,
        frameInterval: Double = defaultFrameInterval,
        onProgress: @escaping (Double) -> Void
    ) async throws -> MacFaceExtractResult {
        let asset = AVURLAsset(url: url)
        guard let geometry = await videoGeometry(of: asset) else {
            throw MacFaceExtractError.noVideoTrack
        }
        let videoTrack = geometry.track
        let transform = geometry.transform
        let orientedSize = geometry.size
        let duration = (try? await asset.load(.duration).seconds) ?? 0

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw MacFaceExtractError.readerFailed(T("无法读取视频轨道"))
        }
        reader.add(output)
        guard reader.startReading() else {
            throw MacFaceExtractError.readerFailed(reader.error?.localizedDescription ?? T("无法开始读取"))
        }

        let interval = clamp(frameInterval, 1, 10)
        let trackWindow = max(1.6, interval * 1.5)
        let context = CIContext(options: [.cacheIntermediates: false])
        let detector = Detector()
        let detScale = min(1, 720 / max(orientedSize.width, orientedSize.height))

        var faces: [MacExtractedFace] = []
        var tracks: [Track] = []
        var lastSample: Double = -1

        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw MacFaceExtractError.cancelled
            }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if lastSample >= 0, pts - lastSample < interval - 0.001 { continue }
            lastSample = pts

            autoreleasepool {
                let image = orientedImage(pixelBuffer, transform: transform, size: orientedSize)
                let detectionImage = detScale < 1
                    ? image.transformed(by: CGAffineTransform(scaleX: detScale, y: detScale))
                    : image

                for (norm, quality) in detector.detect(in: detectionImage) {
                    let faceRect = CGRect(
                        x: norm.minX * orientedSize.width,
                        y: norm.minY * orientedSize.height,
                        width: norm.width * orientedSize.width,
                        height: norm.height * orientedSize.height
                    )
                    guard min(faceRect.width, faceRect.height) >= minFacePixels else { continue }
                    let crop = cropRect(around: faceRect, in: orientedSize)
                    guard let cgImage = context.createCGImage(image.cropped(to: crop), from: crop) else { continue }
                    let faceImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))

                    if let index = tracks.firstIndex(where: {
                        $0.lastTime > pts - trackWindow
                            && (overlap($0.rect, crop) > 0.35 || isSameSpot($0.rect, crop))
                    }) {
                        tracks[index].rect = crop
                        tracks[index].lastTime = pts
                        let faceIndex = tracks[index].faceIndex
                        if quality > faces[faceIndex].quality + 0.06 {
                            faces[faceIndex] = MacExtractedFace(
                                image: faceImage,
                                time: faces[faceIndex].time,
                                quality: quality
                            )
                        }
                    } else {
                        faces.append(MacExtractedFace(image: faceImage, time: pts, quality: quality))
                        tracks.append(Track(rect: crop, lastTime: pts, faceIndex: faces.count - 1))
                    }
                }
            }

            onProgress(min(max(pts / max(duration, 0.01), 0), 0.99))
        }

        if reader.status == .failed {
            throw MacFaceExtractError.readerFailed(reader.error?.localizedDescription ?? T("读取中断"))
        }
        guard !faces.isEmpty else { throw MacFaceExtractError.noFaceFound }

        let sorted = faces.sorted { $0.time < $1.time }
        let limited = sorted.count > maxFaces
            ? sorted.sorted { $0.quality > $1.quality }.prefix(maxFaces).sorted { $0.time < $1.time }
            : sorted
        onProgress(1)
        return MacFaceExtractResult(faces: Array(limited), duration: duration)
    }

    /// 把每张脸按 JPG 写进指定目录，返回写入张数。macOS 没有相册可写，改成本地导出。
    static func write(faces: [MacExtractedFace], to directory: URL) throws -> Int {
        var written = 0
        for (index, face) in faces.enumerated() {
            guard let tiff = face.image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else { continue }
            let name = String(format: "face_%02d_%@.jpg", index + 1, face.time.timecode.replacingOccurrences(of: ":", with: "-"))
            do {
                try data.write(to: directory.appendingPathComponent(name))
                written += 1
            } catch {
                throw MacFaceExtractError.saveFailed(error.localizedDescription)
            }
        }
        guard written > 0 else { throw MacFaceExtractError.saveFailed(T("没有可保存的图片")) }
        return written
    }

    // MARK: - 内部

    private struct Track {
        var rect: CGRect
        var lastTime: Double
        var faceIndex: Int
    }

    private static func orientedImage(
        _ pixelBuffer: CVPixelBuffer,
        transform: CGAffineTransform,
        size: CGSize
    ) -> CIImage {
        var image = CIImage(cvPixelBuffer: pixelBuffer)
        if !transform.isIdentity {
            image = image.transformed(by: transform)
            let extent = image.extent
            if extent.origin != .zero {
                image = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            }
        }
        return image.cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func cropRect(around face: CGRect, in size: CGSize) -> CGRect {
        let height = min(size.height, max(face.height * 2, 120))
        let width = min(size.width, height * 0.75)
        let centerY = face.midY + face.height * 0.15
        var rect = CGRect(x: face.midX - width / 2, y: centerY - height / 2, width: width, height: height)
        if rect.minX < 0 { rect.origin.x = 0 }
        if rect.minY < 0 { rect.origin.y = 0 }
        if rect.maxX > size.width { rect.origin.x = size.width - rect.width }
        if rect.maxY > size.height { rect.origin.y = size.height - rect.height }
        return rect
    }

    /// 人物小幅移动时 IoU 会掉下来，用中心距离 + 尺寸比例兜底，避免同一张脸被拆成好几条。
    private static func isSameSpot(_ a: CGRect, _ b: CGRect) -> Bool {
        let dx = abs(a.midX - b.midX) / max(a.width, b.width)
        let dy = abs(a.midY - b.midY) / max(a.height, b.height)
        let ratio = a.height / max(b.height, 1)
        return dx < 0.32 && dy < 0.32 && ratio > 0.65 && ratio < 1.55
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let union = a.width * a.height + b.width * b.height - inter.width * inter.height
        guard union > 0 else { return 0 }
        return inter.width * inter.height / union
    }

    // MARK: - 人脸检测（Vision 优先，失败逐级降级到 Core Image）

    final class Detector {
        enum Backend {
            case qualityGPU, qualityCPU, rectGPU, rectCPU, coreImage, dead
        }

        var backend: Backend = .qualityGPU
        private let handler = VNSequenceRequestHandler()

        private let qualityGPU: VNDetectFaceCaptureQualityRequest = {
            let request = VNDetectFaceCaptureQualityRequest()
            request.revision = VNDetectFaceCaptureQualityRequestRevision1
            return request
        }()

        private let qualityCPU: VNDetectFaceCaptureQualityRequest = {
            let request = VNDetectFaceCaptureQualityRequest()
            request.revision = VNDetectFaceCaptureQualityRequestRevision1
            return request
        }()

        private let rectGPU: VNDetectFaceRectanglesRequest = {
            let request = VNDetectFaceRectanglesRequest()
            request.revision = VNDetectFaceRectanglesRequestRevision3
            return request
        }()

        private let rectCPU: VNDetectFaceRectanglesRequest = {
            let request = VNDetectFaceRectanglesRequest()
            request.revision = VNDetectFaceRectanglesRequestRevision3
            return request
        }()

        private lazy var ciDetector = CIDetector(
            ofType: CIDetectorTypeFace,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )

        func detect(in image: CIImage) -> [(CGRect, Float)] {
            while true {
                switch backend {
                case .qualityGPU:
                    if let faces = run(qualityGPU, on: image) { return faces }
                    backend = .qualityCPU
                case .qualityCPU:
                    if let faces = run(qualityCPU, on: image) { return faces }
                    backend = .rectGPU
                case .rectGPU:
                    if let faces = run(rectGPU, on: image) { return faces }
                    backend = .rectCPU
                case .rectCPU:
                    if let faces = run(rectCPU, on: image) { return faces }
                    backend = .coreImage
                case .coreImage:
                    return detectWithCoreImage(image)
                case .dead:
                    return []
                }
            }
        }

        private func run(_ request: VNRequest, on image: CIImage) -> [(CGRect, Float)]? {
            do {
                try handler.perform([request], on: image, orientation: .up)
                guard let observations = request.results as? [VNFaceObservation] else { return [] }
                return observations.map { ($0.boundingBox, $0.faceCaptureQuality ?? 0.5) }
            } catch {
                return nil
            }
        }

        private func detectWithCoreImage(_ image: CIImage) -> [(CGRect, Float)] {
            let extent = image.extent
            guard extent.width > 1, extent.height > 1, let ciDetector else {
                backend = .dead
                return []
            }
            let features = ciDetector.features(in: image)
            guard !features.isEmpty else { return [] }
            return features.compactMap { feature in
                let box = feature.bounds
                guard box.width > 8, box.height > 8 else { return nil }
                let norm = CGRect(
                    x: (box.minX - extent.minX) / extent.width,
                    y: (box.minY - extent.minY) / extent.height,
                    width: box.width / extent.width,
                    height: box.height / extent.height
                )
                return (norm, Float(0.5))
            }
        }
    }
}

private extension CGAffineTransform {
    var isQuarterTurn: Bool {
        let angle = atan2(b, a)
        let degrees = Int((angle * 180 / .pi).rounded())
        return abs(degrees) == 90 || abs(degrees) == 270
    }
}
