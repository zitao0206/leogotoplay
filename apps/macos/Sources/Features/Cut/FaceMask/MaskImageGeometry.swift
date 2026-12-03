import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

extension CIImage {
    func maskScaled(by scale: CGFloat) -> CIImage {
        guard scale != 1 else { return self }
        return transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(
                origin: .zero,
                size: extent.size.applying(CGAffineTransform(scaleX: scale, y: scale))
            ))
    }
}

extension CGRect {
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

extension CGAffineTransform {
    var maskIsQuarterTurn: Bool {
        let angle = atan2(b, a)
        let degrees = Int((angle * 180 / .pi).rounded())
        return abs(degrees) == 90 || abs(degrees) == 270
    }
}
