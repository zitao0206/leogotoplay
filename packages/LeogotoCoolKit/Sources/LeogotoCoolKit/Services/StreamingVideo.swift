import AVFoundation
import CoolFFmpeg
import SwiftUI

/// A single serial decoder follows the audio clock. Never queue a backlog of seek requests.
public actor StreamingVideo {
    private let reader: OpaquePointer
    private let scopedURL: URL?
    public nonisolated let size: CGSize
    nonisolated let angle: Double

    init?(_ url: URL, size: CGSize, transform: CGAffineTransform) {
        let scoped = url.startAccessingSecurityScopedResource()
        guard let handle = cool_open(url.path) else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        reader = handle
        scopedURL = scoped ? url : nil
        let rotated = size.applying(transform)
        self.size = CGSize(width: abs(rotated.width), height: abs(rotated.height))
        angle = atan2(transform.b, transform.a)
    }

    deinit {
        cool_close(reader)
        scopedURL?.stopAccessingSecurityScopedResource()
    }

    private var lastPreview: CGImage?

    func previewFrame(at seconds: Double) throws -> CGImage? {
        switch try pull(seconds) {
        case .pending: return nil
        case .image(let frame): lastPreview = frame
        case .unchanged:
            guard lastPreview != nil else { throw AVError(.decodeFailed) }
        }
        return lastPreview
    }

    enum Pull {
        case image(CGImage), pending, unchanged
    }

    func pull(_ seconds: Double) throws -> Pull {
        var bytes: UnsafeMutablePointer<UInt8>?
        var width: Int32 = 0, height: Int32 = 0, stride: Int32 = 0
        let status = cool_frame(reader, seconds, &bytes, &width, &height, &stride)
        if status == 0 { return .unchanged }
        if status == 2 { return .pending }
        guard status == 1, let bytes,
              let provider = CGDataProvider(data: Data(bytes: bytes, count: Int(stride) * Int(height)) as CFData),
              let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8,
                  bitsPerPixel: 32, bytesPerRow: Int(stride), space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw AVError(.decodeFailed) }
        return .image(image)
    }
}

public struct StreamingSurface: View {
    let video: StreamingVideo
    let player: AVPlayer
    let fill: Bool
    let failure: (Error) -> Void
    @Binding var preview: Double?
    @State private var frame: CGImage?

    public init(_ video: StreamingVideo, player: AVPlayer, fill: Bool, preview: Binding<Double?> = .constant(nil),
                failure: @escaping (Error) -> Void) {
        self.video = video
        self.player = player
        self.fill = fill
        self._preview = preview
        self.failure = failure
    }

    public var body: some View {
        GeometryReader { geo in
            if let frame {
                let swap = abs(sin(video.angle)) > 0.5
                Image(decorative: frame, scale: 1)
                    .resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                    .frame(width: swap ? geo.size.height : geo.size.width, height: swap ? geo.size.width : geo.size.height)
                    .rotationEffect(.radians(video.angle))
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
        .clipped()
        .task(id: ObjectIdentifier(video)) { @MainActor in
            frame = nil
            do {
                while !Task.isCancelled {
                    let time = preview ?? player.currentTime().seconds
                    if time.isFinite {
                        let result = try await video.pull(max(0, time))
                        try Task.checkCancellation()
                        switch result {
                        case .image(let image):
                            if let target = preview, abs(target - time) > 0.1 { continue }
                            frame = image
                        case .pending: continue
                        case .unchanged: break
                        }
                    }
                    try await Task.sleep(nanoseconds: player.rate == 0 && preview == nil ? 40_000_000 : 8_000_000)
                }
            } catch {
                if !Task.isCancelled { player.pause(); failure(error) }
            }
        }
    }
}
