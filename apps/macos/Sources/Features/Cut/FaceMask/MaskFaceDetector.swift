import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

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

struct MaskTrackedFace {
    var rect: CGRect
    var lastFrame: Int
}

struct MaskFaceTracker {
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
