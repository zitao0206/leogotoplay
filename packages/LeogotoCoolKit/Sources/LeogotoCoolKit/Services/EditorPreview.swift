import AVFoundation
import CoreImage

/// Only the preview requests decoded frames. Export uses a completed compatible asset.
public enum EditorPreview {
    public static func make(track: AVCompositionTrack, segments: [CompositionSegment],
                            readers: [URL: StreamingVideo], size: CGSize, fps: Double) -> AVVideoComposition? {
        guard !readers.isEmpty, size.width > 0, size.height > 0 else { return nil }
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = PreviewCompositor.self
        let scale = min(1, 1280 / max(size.width, size.height))
        composition.renderSize = CGSize(width: max(2, (size.width * scale / 2).rounded() * 2),
                                        height: max(2, (size.height * scale / 2).rounded() * 2))
        composition.frameDuration = CMTime(value: 1, timescale: Int32(min(30, max(1, fps.rounded()))))
        var instructions: [PreviewInstruction] = []
        for part in track.segments {
            let mapping = part.timeMapping
            let reader = part.sourceURL.flatMap { readers[$0.standardizedFileURL] }
            let center = mapping.target.start + CMTimeMultiplyByFloat64(mapping.target.duration, multiplier: 0.5)
            let geometry = segments.first { $0.timeRange.containsTime(center) }
            instructions.append(PreviewInstruction(mapping, geometry, reader, part.isEmpty ? nil : track.trackID))
        }
        guard instructions.contains(where: { $0.reader != nil }) else { return nil }
        composition.instructions = instructions
        return composition
    }
}

private final class PreviewInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let mapping: CMTimeMapping
    let geometry: CompositionSegment?
    let reader: StreamingVideo?
    let trackID: CMPersistentTrackID?
    var timeRange: CMTimeRange { mapping.target }
    let enablePostProcessing = false
    let containsTweening = true
    var requiredSourceTrackIDs: [NSValue]? {
        if reader == nil, let trackID { return [NSNumber(value: trackID)] }
        return []
    }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    init(_ mapping: CMTimeMapping, _ geometry: CompositionSegment?, _ reader: StreamingVideo?, _ id: CMPersistentTrackID?) {
        self.mapping = mapping
        self.geometry = geometry
        self.reader = reader
        self.trackID = id
    }
}

private final class PreviewCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var tail: Task<Void, Never>?
    private var generation = 0
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func cancelAllPendingVideoCompositionRequests() {
        lock.lock()
        generation &+= 1
        lock.unlock()
    }

    private func obsolete(_ token: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return token != generation
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        lock.lock()
        defer { lock.unlock() }
        let previous = tail, token = generation
        tail = Task(priority: .userInitiated) {
            await previous?.value
            do {
                guard !obsolete(token) else { throw CancellationError() }
                guard let instruction = request.videoCompositionInstruction as? PreviewInstruction,
                      let buffer = request.renderContext.newPixelBuffer() else { throw AVError(.decodeFailed) }
                let size = request.renderContext.size
                let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
                var image: CIImage?
                if let reader = instruction.reader {
                    let m = instruction.mapping
                    let time = CMTimeMapTimeFromRangeToRange(request.compositionTime, fromRange: m.target, toRange: m.source)
                    while image == nil {
                        guard !obsolete(token) else { throw CancellationError() }
                        if let frame = try await reader.previewFrame(at: max(0, time.seconds)) {
                            image = CIImage(cgImage: frame)
                        }
                    }
                } else if let id = instruction.trackID, let frame = request.sourceFrame(byTrackID: id) {
                    image = CIImage(cvPixelBuffer: frame)
                }
                var output = black
                if let image, let g = instruction.geometry {
                    let fit = VideoGeometry.fitTransform(naturalSize: g.naturalSize, preferred: g.effectiveTransform,
                                                         renderSize: size, cropRect: g.cropRect)
                    let transform = CGAffineTransform(a: g.naturalSize.width / image.extent.width, b: 0, c: 0,
                        d: -g.naturalSize.height / image.extent.height, tx: 0, ty: g.naturalSize.height)
                        .concatenating(fit)
                        .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
                    output = image.transformed(by: transform).composited(over: black)
                }
                guard !obsolete(token) else { throw CancellationError() }
                context.render(output, to: buffer)
                request.finish(withComposedVideoFrame: buffer)
            } catch is CancellationError { request.finishCancelledRequest() }
            catch { request.finish(with: error) }
        }
    }
}

/// One per incompatible material. The filmstrip must not seek the playback decoder.
@MainActor
public final class EditorMedia {
    public let reader: StreamingVideo
    public let thumbnails: StreamingVideo
    public let source: URL
    public private(set) var proxy: AVURLAsset?
    public private(set) var proxyAudio: AVAssetTrack?
    public private(set) var proxyAudioRange = CMTimeRange.zero
    public private(set) var proxyVideoRange = CMTimeRange.zero
    public private(set) var proxyTrack: AVAssetTrack?
    public private(set) var failure: Error?
    public private(set) var progress: Progress?
    private var job: Task<Void, Never>?

    init(source: URL, reader: StreamingVideo, thumbnails: StreamingVideo) {
        self.source = source
        self.reader = reader
        self.thumbnails = thumbnails
        job = Task(priority: .utility) { [weak self] in
            do {
                let url = try await CompatibleMedia.shared.resolve(source, priority: .utility) { [weak self] in
                    self?.progress = $0
                }
                let asset = AVURLAsset(url: url)
                guard url != source, let track = try await asset.loadTracks(withMediaType: .video).first else {
                    throw AVError(.decodeFailed)
                }
                // Publish the proxy only after both tracks and their timing are ready.
                let audio = try await asset.loadTracks(withMediaType: .audio).first
                let audioRange = try await audio?.load(.timeRange)
                let videoRange = try await track.load(.timeRange)
                self?.proxyAudio = audio
                self?.proxyAudioRange = audioRange ?? .zero
                self?.proxyVideoRange = videoRange
                self?.proxyTrack = track
                self?.proxy = asset
            } catch { self?.failure = error }
        }
    }

    deinit { job?.cancel() }

    public func waitForProxy(cancelled: () -> Bool, update: (Double) -> Void) async throws {
        while proxy == nil {
            try Task.checkCancellation()
            if cancelled() { throw CancellationError() }
            if let failure { throw failure }
            update(progress?.fractionCompleted ?? 0)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

extension StreamingVideo {
    public func thumbnail(at seconds: Double) throws -> CGImage {
        while true {
            try Task.checkCancellation()
            guard let frame = try previewFrame(at: seconds) else { continue }
            let ratio = 200 / max(size.width, size.height)
            let width = max(1, Int(size.width * ratio)), height = max(1, Int(size.height * ratio))
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw AVError(.decodeFailed) }
            ctx.translateBy(x: CGFloat(width)/2, y: CGFloat(height)/2)
            ctx.rotate(by: -angle)
            let swap = abs(sin(angle)) > 0.5
            let w = CGFloat(swap ? height : width), h = CGFloat(swap ? width : height)
            ctx.draw(frame, in: CGRect(x: -w/2, y: -h/2, width: w, height: h))
            guard let result = ctx.makeImage() else { throw AVError(.decodeFailed) }
            return result
        }
    }
}
