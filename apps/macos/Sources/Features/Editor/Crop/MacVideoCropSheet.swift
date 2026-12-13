import AppKit
import SwiftUI

/// 画面裁剪比例。`nil` = 自由拖拽。
enum MacVideoCropAspect: Equatable {
    case free
    case ratio(CGFloat, String)

    static let presets: [MacVideoCropAspect] = [
        .free,
        .ratio(1, "1:1"),
        .ratio(4.0 / 5.0, "4:5"),
        .ratio(4.0 / 3.0, "4:3"),
        .ratio(9.0 / 16.0, "9:16"),
        .ratio(16.0 / 9.0, "16:9"),
        .ratio(3.0 / 4.0, "3:4"),
        .ratio(2.39, "2.39:1")
    ]

    var title: String {
        switch self {
        case .free: return T("自由")
        case .ratio(_, let label): return label
        }
    }

    var value: CGFloat? {
        switch self {
        case .free: return nil
        case .ratio(let value, _): return value
        }
    }
}

/// macOS 画面裁剪页：当前帧做底，白色裁剪框可整体拖动、把手缩放，支持常用比例。
struct MacVideoCropSheet: View {
    @ObservedObject var model: MacEditorModel
    let existingCrop: CGRect
    let onCancel: () -> Void
    let onDone: (CGRect) -> Void

    @State private var image: NSImage?
    @State private var rect: CGRect
    @State private var aspect: MacVideoCropAspect = .free
    @State private var isLoading = true

    init(model: MacEditorModel, existingCrop: CGRect,
         onCancel: @escaping () -> Void, onDone: @escaping (CGRect) -> Void) {
        self.model = model
        self.existingCrop = existingCrop
        self.onCancel = onCancel
        self.onDone = onDone
        _rect = State(initialValue: existingCrop)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            preview
                .padding(.horizontal, 22)
                .padding(.top, 6)
                .padding(.bottom, 12)
            ratioBar
            Text(T("拖动裁剪框选择要保留的画面"))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.top, 10)
                .padding(.bottom, 18)
        }
        .frame(width: 960, height: 760)
        .background(MacTheme.surface)
        .task {
            image = await model.currentCropFrame()
            isLoading = false
            rect = MacEditorModel.sanitizedCrop(rect)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(T("取消"), action: onCancel)
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))

            Spacer(minLength: 0)

            Text(T("裁剪"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)

            Spacer(minLength: 0)

            Button(T("重置")) {
                rect = MacEditorModel.fullCropRect
                aspect = .free
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.75))
            .disabled(isLoading)

            Button(T("完成")) {
                onDone(MacEditorModel.sanitizedCrop(rect))
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(MacTheme.accentGradient, in: Capsule())
            .contentShape(Capsule())
            .disabled(isLoading || image == nil)
            .opacity(isLoading || image == nil ? 0.45 : 1)
        }
        .padding(.horizontal, 24)
        .frame(height: 58)
    }

    private var preview: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black)
                if let image {
                    let frame = Self.fitRect(imageSize: image.size, in: geo.size)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    MacVideoCropOverlay(
                        rect: $rect,
                        imageFrame: frame,
                        imageAspect: image.size.width / max(image.size.height, 1),
                        aspect: aspect.value
                    )
                } else if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.7))
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 32))
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var ratioBar: some View {
        HStack(spacing: 8) {
            ForEach(Array(MacVideoCropAspect.presets.enumerated()), id: \.offset) { _, item in
                Button {
                    aspect = item
                    guard let image else { return }
                    if let ratio = item.value {
                        rect = Self.centeredRect(ratio: ratio, imageSize: image.size, margin: 0.08)
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(aspect == item ? .white : .white.opacity(0.62))
                        .padding(.horizontal, 13)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(aspect == item ? Color.white.opacity(0.20) : Color.white.opacity(0.07))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
    }

    /// 图片按比例塞进预览区，裁剪框跟着这块矩形走
    static func fitRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (container.width - size.width) / 2,
                      y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// 选比例后：在画面里取该比例的最大居中框，四周留一点边。
    static func centeredRect(ratio: CGFloat, imageSize: CGSize, margin: CGFloat) -> CGRect {
        let available: CGFloat = 1 - margin * 2
        // 归一化宽高比：像素比 = (w * imageW) / (h * imageH)
        let normalizedRatio = ratio * imageSize.height / max(imageSize.width, 1)
        var width = available
        var height = width / normalizedRatio
        if height > available {
            height = available
            width = height * normalizedRatio
        }
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }
}

/// 压在画面上的裁剪层：框外压暗 + 三分线 + 把手。锁比例时只留四角。
private struct MacVideoCropOverlay: View {
    @Binding var rect: CGRect
    let imageFrame: CGRect
    /// 像素宽高比，锁比例换算时要用
    let imageAspect: CGFloat
    let aspect: CGFloat?

    @State private var dragStart: CGRect?

    private let minSize: CGFloat = 0.05
    private let handleSize: CGFloat = 12

    private var cropFrame: CGRect {
        CGRect(x: imageFrame.minX + rect.minX * imageFrame.width,
               y: imageFrame.minY + rect.minY * imageFrame.height,
               width: rect.width * imageFrame.width,
               height: rect.height * imageFrame.height)
    }

    private enum Handle: CaseIterable {
        case topLeading, top, topTrailing, leading, trailing, bottomLeading, bottom, bottomTrailing

        var isCorner: Bool {
            switch self {
            case .topLeading, .topTrailing, .bottomLeading, .bottomTrailing: return true
            default: return false
            }
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            dimmer
            gridAndBorder
            moveArea
            handles
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var dimmer: some View {
        Path { path in
            path.addRect(imageFrame)
            path.addRect(cropFrame)
        }
        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
    }

    private var gridAndBorder: some View {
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

            Path { path in path.addRect(cropFrame) }
                .stroke(Color.white.opacity(0.95), lineWidth: 1.2)
                .allowsHitTesting(false)
        }
    }

    private var moveArea: some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .frame(width: cropFrame.width, height: cropFrame.height)
            .contentShape(Rectangle())
            .position(x: cropFrame.midX, y: cropFrame.midY)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = dragStart ?? rect
                        if dragStart == nil { dragStart = rect }
                        let dx = value.translation.width / max(imageFrame.width, 1)
                        let dy = value.translation.height / max(imageFrame.height, 1)
                        var moved = start.offsetBy(dx: dx, dy: dy)
                        moved.origin.x = min(max(0, moved.origin.x), 1 - moved.width)
                        moved.origin.y = min(max(0, moved.origin.y), 1 - moved.height)
                        rect = moved
                    }
                    .onEnded { _ in dragStart = nil }
            )
    }

    private var handles: some View {
        ForEach(Array(Handle.allCases.enumerated()), id: \.offset) { _, handle in
            if aspect == nil || handle.isCorner {
                Circle()
                    .fill(Color.white)
                    .frame(width: handleSize, height: handleSize)
                    .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.5))
                    .position(handlePosition(handle))
                    .gesture(resizeGesture(handle))
            }
        }
    }

    private func handlePosition(_ handle: Handle) -> CGPoint {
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

    private func resizeGesture(_ handle: Handle) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect }
                let dx = value.translation.width / max(imageFrame.width, 1)
                let dy = value.translation.height / max(imageFrame.height, 1)
                if let ratio = aspect {
                    rect = Self.resizedLocked(start, handle: handle, dx: dx, dy: dy,
                                              imageAspect: imageAspect, ratio: ratio,
                                              minSize: minSize)
                } else {
                    rect = Self.resized(start, handle: handle, dx: dx, dy: dy, minSize: minSize)
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    private static func resized(_ start: CGRect, handle: Handle, dx: CGFloat, dy: CGFloat, minSize: CGFloat) -> CGRect {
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

    /// 锁比例缩放：对角固定，只改四角；宽高按归一化比例一起算，贴边时反向夹取。
    private static func resizedLocked(_ start: CGRect, handle: Handle, dx: CGFloat, dy: CGFloat,
                              imageAspect: CGFloat, ratio: CGFloat, minSize: CGFloat) -> CGRect {
        guard handle.isCorner else { return start }
        let normalizedRatio = ratio * imageAspect
        let anchorX: CGFloat = handle == .topLeading || handle == .bottomLeading ? start.maxX : start.minX
        let anchorY: CGFloat = handle == .topLeading || handle == .topTrailing ? start.maxY : start.minY
        let movingX = (handle == .topLeading || handle == .bottomLeading) ? start.minX + dx : start.maxX + dx
        let movingY = (handle == .topLeading || handle == .topTrailing) ? start.minY + dy : start.maxY + dy

        var width = abs(movingX - anchorX)
        let heightFromY = abs(movingY - anchorY)
        width = max(width, heightFromY * normalizedRatio)
        width = max(minSize, min(width, 1))
        var height = width / normalizedRatio
        // 超出画布时先把高度压回可用范围，再反算宽度，保证比例不变。
        let maxHeight = (handle == .topLeading || handle == .topTrailing) ? anchorY : 1 - anchorY
        if height > maxHeight {
            height = maxHeight
            width = height * normalizedRatio
        }
        width = max(minSize, min(width, 1))
        height = max(minSize / max(normalizedRatio, 0.0001), height)

        let x = (handle == .topLeading || handle == .bottomLeading) ? anchorX - width : anchorX
        let y = (handle == .topLeading || handle == .topTrailing) ? anchorY - height : anchorY
        return CGRect(x: max(0, x), y: max(0, y), width: width, height: height)
    }
}
