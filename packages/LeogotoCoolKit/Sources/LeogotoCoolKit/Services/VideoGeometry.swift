import AVFoundation
import CoreGraphics
import Foundation

/// 时间轴里的一段素材在合成轨上的摆放参数（V2.10.0）
///
/// 以前多段素材都塞进同一条 composition track，只沿用「第一段」的 `preferredTransform`：
/// 第一段竖屏、第二段横屏时，第二段会被硬拉进第一段的画布（变形）；
/// 反过来第一段横屏、第二段竖屏时，第二段会躺倒 + 挤扁。
/// 现在每段各自记一份「原始像素尺寸 + 摆正变换」，合成时按段分别等比缩放居中。
public struct CompositionSegment: Equatable {
    /// 这一段在 composition 里占据的时间范围
    public var timeRange: CMTimeRange
    /// 源视频轨的原始像素尺寸（未摆正）
    public var naturalSize: CGSize
    /// 源视频轨的 preferredTransform（竖屏素材靠它转 90°）
    public var preferredTransform: CGAffineTransform
    /// 用户额外加的顺时针旋转圈数（0…3），和 preferredTransform 叠加
    public var rotationTurns: Int
    /// 画面裁剪框：归一化到「摆正 + 用户旋转之后」的显示区域，原点左上。
    /// `.full` 表示不裁剪。所有段共用同一个项目级裁剪框。
    public var cropRect: CGRect

    public init(timeRange: CMTimeRange, naturalSize: CGSize,
                preferredTransform: CGAffineTransform, rotationTurns: Int = 0,
                cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
        self.timeRange = timeRange
        self.naturalSize = naturalSize
        self.preferredTransform = preferredTransform
        self.rotationTurns = ((rotationTurns % 4) + 4) % 4
        self.cropRect = cropRect.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    public var hasCrop: Bool {
        cropRect.minX > 0.0005 || cropRect.minY > 0.0005
            || cropRect.width < 0.9995 || cropRect.height < 0.9995
    }

    /// 摆正 + 用户旋转之后真正要用的 transform
    public var effectiveTransform: CGAffineTransform {
        guard rotationTurns != 0 else { return preferredTransform }
        let angle = CGFloat(rotationTurns) * .pi / 2
        return preferredTransform.concatenating(CGAffineTransform(rotationAngle: angle))
    }

    /// 摆正（含用户旋转）后的显示尺寸（宽高已按 transform 换过来）
    public var displaySize: CGSize {
        let rect = VideoGeometry.displayRect(naturalSize: naturalSize, preferred: effectiveTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }
}

public enum VideoGeometry {
    /// 原始像素矩形按 preferredTransform 摆正后落在的矩形（原点可能不在 0,0）
    public static func displayRect(naturalSize: CGSize, preferred: CGAffineTransform) -> CGRect {
        let natural = CGRect(origin: .zero, size: CGSize(width: max(1, naturalSize.width),
                                                         height: max(1, naturalSize.height)))
        return natural.applying(preferred).standardized
    }

    /// 把一段素材「等比自适应」摆进 renderSize：保持宽高比、居中、四周留黑边（不拉伸、不裁切）。
    /// `cropRect` 是显示区域内的归一化裁剪框；裁剪后只把框内画面按等比摆进 renderSize。
    public static func fitTransform(naturalSize: CGSize,
                                    preferred: CGAffineTransform,
                                    renderSize: CGSize,
                                    cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> CGAffineTransform {
        // 用未标准化的变换框：90°/180° 旋转后原点会是负值，裁剪坐标必须跟它对齐
        let box = CGRect(origin: .zero, size: naturalSize).applying(preferred)
        let crop = cropRect.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let boxW = abs(box.width)
        let boxH = abs(box.height)
        let cropBox = CGRect(
            x: box.minX + crop.minX * boxW,
            y: box.minY + crop.minY * boxH,
            width: max(1, crop.width * boxW),
            height: max(1, crop.height * boxH)
        )
        let scale = min(renderSize.width / cropBox.width, renderSize.height / cropBox.height)
        // 平移已经在下面单独做了一次（-cropBox.minX）；这里只负责居中，不能重复减
        let tx = (renderSize.width - cropBox.width * scale) / 2
        let ty = (renderSize.height - cropBox.height * scale) / 2
        // 先摆正 → 裁掉框外 → 等比缩放 → 平移到画布中央
        return preferred
            .concatenating(CGAffineTransform(translationX: -cropBox.minX, y: -cropBox.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))
    }

    /// 按段生成 videoComposition：每段一条 instruction，各自等比自适应摆进 renderSize，
    /// 空白处填黑。段与段之间尺寸 / 方向不一致时，成片和预览都不会再被拉伸。
    public static func makeVideoComposition(segments: [CompositionSegment],
                                            track: AVAssetTrack,
                                            renderSize: CGSize,
                                            frameRate: Double) -> AVMutableVideoComposition {
        let composition = AVMutableVideoComposition()
        composition.renderSize = CGSize(width: max(2, renderSize.width.rounded()),
                                        height: max(2, renderSize.height.rounded()))
        composition.frameDuration = CMTime(value: 1,
                                           timescale: CMTimeScale(max(1, Int(max(1, frameRate).rounded()))))
        composition.instructions = segments.map { segment in
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = segment.timeRange
            instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layer.setTransform(
                fitTransform(naturalSize: segment.naturalSize,
                             preferred: segment.effectiveTransform,
                             renderSize: composition.renderSize,
                             cropRect: segment.cropRect),
                at: .zero
            )
            instruction.layerInstructions = [layer]
            return instruction
        }
        return composition
    }

    /// 这些段是否真的需要逐段重排（尺寸或方向不一致才需要）
    public static func needsPerSegmentFit(_ segments: [CompositionSegment]) -> Bool {
        guard let first = segments.first else { return false }
        // 用户手动旋转时哪怕只有一段，也必须走 videoComposition 才转得动
        if segments.contains(where: { $0.rotationTurns != 0 }) { return true }
        // 裁剪同样必须逐段重排，不能直读轨道
        if segments.contains(where: { $0.hasCrop }) { return true }
        let firstSize = first.displaySize
        return segments.contains { segment in
            let size = segment.displaySize
            if abs(size.width - firstSize.width) > 1 || abs(size.height - firstSize.height) > 1 { return true }
            if segment.rotationTurns != first.rotationTurns { return true }
            if !isSameRect(segment.cropRect, first.cropRect) { return true }
            return !isSameTransform(segment.effectiveTransform, first.effectiveTransform)
        }
    }

    public static func isSameRect(_ a: CGRect, _ b: CGRect) -> Bool {
        let eps: CGFloat = 0.0005
        return abs(a.minX - b.minX) < eps && abs(a.minY - b.minY) < eps
            && abs(a.width - b.width) < eps && abs(a.height - b.height) < eps
    }

    public static func isSameTransform(_ a: CGAffineTransform, _ b: CGAffineTransform) -> Bool {
        let eps: CGFloat = 0.001
        return abs(a.a - b.a) < eps && abs(a.b - b.b) < eps
            && abs(a.c - b.c) < eps && abs(a.d - b.d) < eps
            && abs(a.tx - b.tx) < eps && abs(a.ty - b.ty) < eps
    }
}
