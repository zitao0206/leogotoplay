import SwiftUI

/// iOS 封面裁剪框（V6.14，对齐 Mac V6.13）：压在预览图上的一层，可整体拖动、八个把手拉伸，
/// 框外压暗 + 三分线。
struct IOSCoverCropView: View {
    /// 裁剪框（归一化，原点在图片左上）
    @Binding var rect: CGRect
    /// 图片在容器里的实际显示区域
    let imageFrame: CGRect
    /// 开始拖（记撤销点）
    var onDragStart: () -> Void = {}
    /// 松手（框变了就压一条撤销）
    var onDragEnd: () -> Void = {}

    @State private var dragStart: CGRect?

    enum CropHandle: CaseIterable {
        case topLeading, top, topTrailing, leading, trailing, bottomLeading, bottom, bottomTrailing

        var isCorner: Bool {
            switch self {
            case .topLeading, .topTrailing, .bottomLeading, .bottomTrailing: return true
            default: return false
            }
        }
    }

    private let minSize: CGFloat = 0.05
    /// 手指比鼠标粗，把手放大到 18pt
    private let handleSize: CGFloat = 18

    private var cropFrame: CGRect {
        CGRect(
            x: imageFrame.minX + rect.minX * imageFrame.width,
            y: imageFrame.minY + rect.minY * imageFrame.height,
            width: rect.width * imageFrame.width,
            height: rect.height * imageFrame.height
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            dimmer
            cropBody
            handles
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(true)
    }

    /// 框外压暗（even-odd 一次画完，中间不留缝）
    private var dimmer: some View {
        Path { path in
            path.addRect(imageFrame)
            path.addRect(cropFrame)
        }
        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
    }

    private var cropBody: some View {
        ZStack {
            Path { path in
                let f = cropFrame
                for ratio in [1.0 / 3, 2.0 / 3] {
                    path.move(to: CGPoint(x: f.minX + f.width * ratio, y: f.minY))
                    path.addLine(to: CGPoint(x: f.minX + f.width * ratio, y: f.maxY))
                    path.move(to: CGPoint(x: f.minX, y: f.minY + f.height * ratio))
                    path.addLine(to: CGPoint(x: f.maxX, y: f.minY + f.height * ratio))
                }
            }
            .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            .allowsHitTesting(false)

            Path { path in
                path.addRect(cropFrame)
            }
            .stroke(Color.white.opacity(0.95), lineWidth: 1.2)
            .allowsHitTesting(false)

            // 框内拖动 = 整体移动
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .frame(width: cropFrame.width, height: cropFrame.height)
                .contentShape(Rectangle())
                .position(x: cropFrame.midX, y: cropFrame.midY)
                .gesture(moveGesture)
        }
    }

    private var handles: some View {
        ForEach(Array(CropHandle.allCases.enumerated()), id: \.offset) { _, handle in
            Circle()
                .fill(Color.white.opacity(0.92))
                .frame(width: handleSize, height: handleSize)
                .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.5))
                .contentShape(Circle().inset(by: -8))
                .position(handlePosition(handle))
                .gesture(resizeGesture(handle))
        }
    }

    private func handlePosition(_ handle: CropHandle) -> CGPoint {
        let f = cropFrame
        switch handle {
        case .topLeading: return CGPoint(x: f.minX, y: f.minY)
        case .top: return CGPoint(x: f.midX, y: f.minY)
        case .topTrailing: return CGPoint(x: f.maxX, y: f.minY)
        case .leading: return CGPoint(x: f.minX, y: f.midY)
        case .trailing: return CGPoint(x: f.maxX, y: f.midY)
        case .bottomLeading: return CGPoint(x: f.minX, y: f.maxY)
        case .bottom: return CGPoint(x: f.midX, y: f.maxY)
        case .bottomTrailing: return CGPoint(x: f.maxX, y: f.maxY)
        }
    }

    // MARK: - 手势

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect; onDragStart() }
                let dx = value.translation.width / max(imageFrame.width, 1)
                let dy = value.translation.height / max(imageFrame.height, 1)
                var moved = start.offsetBy(dx: dx, dy: dy)
                moved.origin.x = min(max(0, moved.origin.x), 1 - moved.width)
                moved.origin.y = min(max(0, moved.origin.y), 1 - moved.height)
                rect = moved
            }
            .onEnded { _ in
                dragStart = nil
                onDragEnd()
            }
    }

    private func resizeGesture(_ handle: CropHandle) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect; onDragStart() }
                let dx = value.translation.width / max(imageFrame.width, 1)
                let dy = value.translation.height / max(imageFrame.height, 1)
                rect = Self.resized(start, handle: handle, dx: dx, dy: dy, minSize: minSize)
            }
            .onEnded { _ in
                dragStart = nil
                onDragEnd()
            }
    }

    static func resized(_ start: CGRect, handle: CropHandle, dx: CGFloat, dy: CGFloat, minSize: CGFloat) -> CGRect {
        var minX = start.minX
        var minY = start.minY
        var maxX = start.maxX
        var maxY = start.maxY

        switch handle {
        case .topLeading: minX += dx; minY += dy
        case .top: minY += dy
        case .topTrailing: maxX += dx; minY += dy
        case .leading: minX += dx
        case .trailing: maxX += dx
        case .bottomLeading: minX += dx; maxY += dy
        case .bottom: maxY += dy
        case .bottomTrailing: maxX += dx; maxY += dy
        }

        minX = min(max(0, minX), maxX - minSize)
        minY = min(max(0, minY), maxY - minSize)
        maxX = max(min(1, maxX), minX + minSize)
        maxY = max(min(1, maxY), minY + minSize)

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
