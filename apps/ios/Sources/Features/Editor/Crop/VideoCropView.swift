import SwiftUI

// MARK: - 归一化矩形

extension CGRect {
    /// 不裁剪：整块画面
    static let fullUnit = CGRect(x: 0, y: 0, width: 1, height: 1)

    var isFullUnitRect: Bool {
        abs(minX) < 0.0005 && abs(minY) < 0.0005
            && abs(width - 1) < 0.0005 && abs(height - 1) < 0.0005
    }
}

/// 裁剪比例。`nil` = 自由拖拽。
enum VideoCropAspect: Equatable {
    case free
    case ratio(CGFloat, String)

    static let presets: [VideoCropAspect] = [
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
        case .free: return L("自由")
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

// MARK: - 裁剪页

/// iOS 画面裁剪页：当前帧做底，白色裁剪框可拖动 / 八个把手缩放，支持常用比例。
struct IOSVideoCropSheet: View {
    let model: EditorViewModel
    var existingCrop: CGRect
    var onCancel: () -> Void
    var onDone: (CGRect) -> Void

    @State private var image: UIImage?
    @State private var rect: CGRect
    @State private var aspect: VideoCropAspect = .free
    @State private var dragStart: CGRect?
    @State private var isLoading = true

    init(model: EditorViewModel, existingCrop: CGRect,
         onCancel: @escaping () -> Void, onDone: @escaping (CGRect) -> Void) {
        self.model = model
        self.existingCrop = existingCrop
        self.onCancel = onCancel
        self.onDone = onDone
        _rect = State(initialValue: existingCrop)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ratioBar
                Text(L("拖动裁剪框选择要保留的画面"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.top, 10)
                    .padding(.bottom, 18)
            }
        }
        .task {
            image = await model.currentCropFrame()
            isLoading = false
            rect = EditorViewModel.sanitizedCrop(rect)
        }
    }

    private var topBar: some View {
        HStack {
            Button(L("取消"), action: onCancel)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 64, height: 44, alignment: .leading)

            Spacer()
            Text(L("裁剪"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()

            Button(L("完成")) {
                onDone(EditorViewModel.sanitizedCrop(rect))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color(red: 1, green: 0.58, blue: 0.12))
            .frame(width: 64, height: 44, alignment: .trailing)
            .disabled(isLoading)
            .opacity(isLoading ? 0.4 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private var previewArea: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    let frame = Self.fitRect(imageSize: image.size, in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    VideoCropOverlay(
                        rect: $rect,
                        imageFrame: frame,
                        imageAspect: image.size.width / max(image.size.height, 1),
                        aspect: aspect.value,
                        dragStart: $dragStart
                    )
                } else if isLoading {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var ratioBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(VideoCropAspect.presets.enumerated()), id: \.offset) { _, item in
                    Button {
                        aspect = item
                        guard let image else { return }
                        if let ratio = item.value {
                            rect = Self.centeredRect(ratio: ratio,
                                                     imageSize: image.size,
                                                     margin: 0.08)
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(aspect == item ? .white : .white.opacity(0.6))
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(aspect == item ? Color.white.opacity(0.2) : Color.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 34)
        .padding(.top, 14)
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

// MARK: - 裁剪框

/// 压在画面上的裁剪层：框外压暗 + 三分线 + 八把手；锁比例时只留四角。
private struct VideoCropOverlay: View {
    @Binding var rect: CGRect
    let imageFrame: CGRect
    /// 像素宽高比，锁比例换算时要用
    let imageAspect: CGFloat
    let aspect: CGFloat?
    @Binding var dragStart: CGRect?

    private let minSize: CGFloat = 0.05
    private let handleSize: CGFloat = 20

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
                for r in [1.0 / 3, 2.0 / 3] {
                    path.move(to: CGPoint(x: f.minX + f.width * r, y: f.minY))
                    path.addLine(to: CGPoint(x: f.minX + f.width * r, y: f.maxY))
                    path.move(to: CGPoint(x: f.minX, y: f.minY + f.height * r))
                    path.addLine(to: CGPoint(x: f.maxX, y: f.minY + f.height * r))
                }
            }
            .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

            Path { path in path.addRect(cropFrame) }
                .stroke(Color.white.opacity(0.95), lineWidth: 1.2)
        }
        .allowsHitTesting(false)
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
                    .fill(Color.white.opacity(0.92))
                    .frame(width: handleSize, height: handleSize)
                    .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.5))
                    .contentShape(Circle().inset(by: -10))
                    .position(position(handle))
                    .gesture(resizeGesture(handle))
            }
        }
    }

    private func position(_ handle: Handle) -> CGPoint {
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
                if let aspect {
                    rect = Self.resizedLocked(start, handle: handle, dx: dx, dy: dy,
                                              normalizedRatio: aspect * imageAspect,
                                              minSize: minSize)
                } else {
                    rect = Self.resizedFree(start, handle: handle, dx: dx, dy: dy, minSize: minSize)
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    /// 自由裁剪：八个方向各自拉伸
    private static func resizedFree(_ start: CGRect, handle: Handle, dx: CGFloat, dy: CGFloat,
                            minSize: CGFloat) -> CGRect {
        var minX = start.minX, minY = start.minY
        var maxX = start.maxX, maxY = start.maxY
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

    /// 锁比例：拖角时以对角为锚点，宽高按固定比例同步缩放
    private static func resizedLocked(_ start: CGRect, handle: Handle, dx: CGFloat, dy: CGFloat,
                              normalizedRatio: CGFloat, minSize: CGFloat) -> CGRect {
        guard normalizedRatio > 0 else { return start }
        var width = start.width
        var height = start.height
        let isLeft = handle == .topLeading || handle == .bottomLeading
        let isTop = handle == .topLeading || handle == .topTrailing

        // 拖动方向决定变化量：左侧往左拖是变宽，右侧往右拖是变宽
        let deltaW = isLeft ? -dx : dx
        let deltaH = isTop ? -dy : dy
        // 以变化更大的方向主导，避免手指轻微抖动导致框乱跳
        if abs(deltaW) >= abs(deltaH * normalizedRatio) {
            width += deltaW
            height = width / normalizedRatio
        } else {
            height += deltaH
            width = height * normalizedRatio
        }

        let maxWidth = isLeft ? start.maxX : 1 - start.minX
        let maxHeight = isTop ? start.maxY : 1 - start.minY
        let fit = min(maxWidth / max(1, width), maxHeight / max(1, height), 1)
        width = max(minSize, width * fit)
        height = max(minSize, height * fit)
        if width / normalizedRatio < minSize {
            height = width / normalizedRatio
        }

        let x = isLeft ? start.maxX - width : start.minX
        let y = isTop ? start.maxY - height : start.minY
        return CGRect(x: max(0, min(x, 1 - width)),
                      y: max(0, min(y, 1 - height)),
                      width: min(width, 1), height: min(height, 1))
    }
}
