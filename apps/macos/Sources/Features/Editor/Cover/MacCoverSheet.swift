import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// 封面设置页（V6.13）：上面是当前这一帧的操作台（预览 + 裁剪 / 撤销 / 重置），
/// 下面是帧条：整条时间轴等分铺满，本身就是进度条（点 / 拖到哪儿取哪一帧），最左边「+」可导入本地图片。
struct MacCoverSheet: View {
    @ObservedObject var model: MacEditorModel
    let onCancel: () -> Void

    @StateObject var session = MacCoverSession()
    @State var isHoveringAdd = false
    @State var isImporting = false

    private let thumbSide: CGFloat = 54
    /// 「+」导入格子是正方形：和帧条一样高，宽度取同值
    private var tileSide: CGFloat { thumbSide }
    private let previewRadius: CGFloat = 8

    var body: some View {
        VStack(spacing: 0) {
            preview
                .padding(.horizontal, 24)
                .padding(.top, 22)

            toolbar
                .padding(.horizontal, 24)
                .padding(.top, 12)

            strip
                .padding(.horizontal, 24)
                .padding(.top, 10)

            footer
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 20)
        }
        .frame(width: 1020, height: 720)
        .background(MacTheme.surface)
        .task {
            await session.start(editor: model, restoreTime: model.coverTime)
            // 调试参数 `-coverCrop YES`：直接进裁剪态，方便截图 / 联调
            if UserDefaults.standard.bool(forKey: "coverCrop"), session.image != nil {
                session.beginCrop()
            }
        }
        .alert(T("提示"), isPresented: Binding(
            get: { session.errorText != nil },
            set: { if !$0 { session.errorText = nil } }
        )) {
            Button(T("好")) { session.errorText = nil }
        } message: {
            Text(session.errorText ?? "")
        }
    }

    // MARK: - 预览（操作台）

    private var preview: some View {
        GeometryReader { geo in
            let frame = displayFrame(in: geo.size)
            ZStack {
                RoundedRectangle(cornerRadius: previewRadius, style: .continuous)
                    .fill(Color.black)
                if let image = session.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    if session.isCropping {
                        MacCoverCropView(rect: $session.cropRect, imageFrame: frame)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.7))
                }
            }
            .overlay(alignment: .topLeading) {
                if !session.isImportedImage {
                    Text(session.selectedTime.timecode)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if session.isLoadingImage {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.7))
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: previewRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 图片按比例塞进预览区，裁剪框跟着这块矩形走
    private func displayFrame(in area: CGSize) -> CGRect {
        guard let image = session.image, image.size.width > 1, image.size.height > 1,
              area.width > 1, area.height > 1
        else { return CGRect(origin: .zero, size: area) }
        let scale = min(area.width / image.size.width, area.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(
            x: (area.width - size.width) / 2,
            y: (area.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - 操作台按钮

    private var toolbar: some View {
        HStack(spacing: 8) {
            toolButton("arrow.uturn.backward", title: T("撤销"), enabled: session.canUndo) {
                session.undo()
            }
            toolButton("arrow.uturn.forward", title: T("重做"), enabled: session.canRedo) {
                session.redo()
            }
            toolButton("crop", title: T("裁剪"), enabled: session.image != nil, highlighted: session.isCropping) {
                session.beginCrop()
            }
            toolButton("arrow.counterclockwise", title: T("重置"), enabled: session.image != nil && session.canReset) {
                session.reset()
            }

            if session.isCropping {
                Text(T("拖动裁剪框选择要保留的画面"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.leading, 4)
            }

            Spacer(minLength: 0)

            if session.isCropping {
                Button {
                    session.cancelCrop()
                } label: {
                    Text(T("取消裁剪"))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    session.commitCrop()
                } label: {
                    Text(T("完成裁剪"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(MacTheme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 34)
    }

    private func toolButton(_ icon: String, title: String, enabled: Bool,
                            highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(enabled ? (highlighted ? 1 : 0.86) : 0.25))
                .frame(width: 34, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(highlighted ? Color.white.opacity(0.16) : Color.white.opacity(0.001))
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
    }

    // MARK: - 帧条（= 进度条）

    private var strip: some View {
        // 不用 HStack 分宽度：导入格子固定占最左边 tileSide，帧条从它右边 8pt 开始铺满。
        // （HStack 里让 GeometryReader 参与分宽时，格子最右侧会有几条像素收不到点击）
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                filmstrip(width: max(geo.size.width - tileSide - 8, 40))
                    .padding(.leading, tileSide + 8)
            }
            importButton
        }
        .frame(height: thumbSide)
    }

    /// 整条时间轴等分铺满：帧直接填满、无缝隙；整条就是进度条，点 / 拖到哪儿取哪一帧
    private func filmstrip(width: CGFloat) -> some View {
        let count = max(4, Int((width / MacCoverSession.cellWidth).rounded()))
        let cellWidth = width / CGFloat(count)
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(session.thumbs) { thumb in
                    frameCell(thumb, width: cellWidth)
                }
            }

            if !session.isImportedImage {
                selectionMarker(width: width)
            }

            // 透明层接手势：一次拖动里连续换算时间，松手才去解完整帧
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrub(toX: value.location.x, width: width, commit: false)
                        }
                        .onEnded { value in
                            scrub(toX: value.location.x, width: width, commit: true)
                        }
                )
        }
        .frame(width: width, height: thumbSide)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .task(id: count) {
            await session.prepareStrip(cellCount: count, editor: model)
        }
        .help(T("点击或拖动选帧"))
    }

    private func frameCell(_ thumb: MacCoverSession.Thumb, width: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.05))
            if let image = thumb.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: width, height: thumbSide)
        .clipped()
    }

    /// 当前选中的那一秒：竖线（参考图里进度条上的那根）
    private func selectionMarker(width: CGFloat) -> some View {
        let ratio = session.duration > 0
            ? min(max(0, session.selectedTime / session.duration), 1)
            : 0
        let x = min(max(0, ratio * width - 1), max(0, width - 2))
        return Rectangle()
            .fill(Color.white)
            .frame(width: 2, height: thumbSide)
            .shadow(color: .black.opacity(0.55), radius: 2)
            .offset(x: x)
            .allowsHitTesting(false)
    }

    private func scrub(toX x: CGFloat, width: CGFloat, commit: Bool) {
        guard width > 1, session.duration > 0 else { return }
        let ratio = min(max(0, x / width), 1)
        let time = Double(ratio) * session.duration
        Task { await session.scrub(to: time, commit: commit, editor: model) }
    }

    private var importButton: some View {
        // 一整块可点区域 + 位置判定：右上角那块算「删除封面」，其余算「导入 / 更换」。
        // 不再叠两个 Button —— Button 套 Button、或 Button 被 offset 出父边界，在这套层级里都收不到点击。
        ZStack(alignment: .topTrailing) {
            if session.isImportedImage, let image = session.image {
                // 选过本地图就直接把它铺在这个格子上（和帧条一样大），一眼能看出当前封面用的是哪张
                // 先定尺再裁：缩略图 overfill 的尺寸不会撑大这一格，也不会盖到上面那排工具按钮
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: tileSide, height: tileSide)
                    .clipped()
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(isHoveringAdd ? 0.95 : 0.7))
            }
            // ✕ 画在格子里面（不出边界）：整块格子是一个可点区域，按位置区分「换封面 / 删封面」
            if session.isImportedImage {
                removeGlyph
            }
        }
        .frame(width: tileSide, height: tileSide)
        .clipped()
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(isHoveringAdd ? 0.12 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    session.isImportedImage ? Color.white.opacity(0.55) : Color.white.opacity(0.10),
                    lineWidth: 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHoveringAdd = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onEnded { value in
                    guard !isImporting else { return }
                    if isRemoveHit(value.location) {
                        removeImportedCover()
                    } else {
                        importLocalImage()
                    }
                }
        )
        .overlay(alignment: .top) {
            // 鼠标一进来就提示（系统 .help 要等一秒，参考图里是即时气泡）
            if isHoveringAdd {
                Text(session.isImportedImage ? T("点击更换封面") : T("可导入本地图片"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .fixedSize()
                    .offset(y: -30)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 格子右上角的 ✕ 只是画上去的，点击由 importButton 按位置判定接管
    private var removeGlyph: some View {
        Image(systemName: "xmark")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 15, height: 15)
            .background(Circle().fill(Color.black.opacity(0.78)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
    }

    /// 落在右上角 ✕ 的可点范围里就当成「删除封面」
    private func isRemoveHit(_ point: CGPoint) -> Bool {
        session.isImportedImage && point.x >= tileSide - 24 && point.y <= 24
    }
    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: 10) {
            if session.isImportedImage {
                Text(T("当前使用导入的图片"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer(minLength: 0)
            Button(action: onCancel) {
                Text(T("取消"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                if session.save(editor: model) { onCancel() }
            } label: {
                Text(T("设为封面"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 8)
                    .background(MacTheme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(session.image == nil || session.isLoadingImage)
            .opacity(session.image == nil || session.isLoadingImage ? 0.5 : 1)
        }
    }

    // MARK: - 导入

    /// 删掉导入的封面：项目回到「没设过封面」，页面同时切回从画面取帧
    private func removeImportedCover() {
        model.clearCover()
        Task { await session.revertToFrame(editor: model) }
    }

    private func importLocalImage() {
        isImporting = true
        let panel = NSOpenPanel()
        panel.title = T("选择封面图片")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        let response = panel.runModal()
        isImporting = false
        guard response == .OK, let url = panel.url else { return }
        session.importImage(url: url)
    }
}
