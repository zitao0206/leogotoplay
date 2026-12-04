import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// iOS 封面设置页（V6.15，对齐 Mac V6.13）：
/// 上面是当前这一帧的操作台（预览 + 裁剪 / 撤销 / 重做），
/// 下面是帧条：默认每隔 5 秒一张，点哪张就是哪一帧，最左边「+」可导入本地图片。
struct IOSCoverSheet: View {
    @ObservedObject var model: EditorViewModel
    /// 取消（不改封面）
    let onCancel: () -> Void
    /// 已保存，通知外面刷新时间轴上的封面位
    let onSaved: () -> Void
    /// 在页面里删掉了已有封面，通知外面把时间轴封面位退回空状态
    var onDeleted: () -> Void = {}

    @StateObject private var session = IOSCoverSession()
    @State private var pickItem: PhotosPickerItem?
    @State private var showPicker = false
    /// 进页面时这条视频有没有已保存的封面：有才在封面右上角挂删除角标
    @State private var hadCover = false

    private let thumbSide: CGFloat = 56
    private let previewRadius: CGFloat = 12

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                preview
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                toolbar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                strip
                    .padding(.top, 12)
                footer
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            hadCover = model.hasCustomCover
            await session.start(editor: model)
            // 调试参数 `-coverCrop YES`：直接进裁剪态，方便截图 / 联调（和 Mac 端同名参数）
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "coverCrop"), session.image != nil {
                session.beginCrop()
            }
            // 调试参数 `-coverPick 5`：直接点第 5 格（从 0 数），验证选帧
            if UserDefaults.standard.object(forKey: "coverPick") != nil {
                let index = UserDefaults.standard.integer(forKey: "coverPick")
                if session.thumbs.indices.contains(index) {
                    await session.select(session.thumbs[index], editor: model)
                }
            }
            // 调试参数 `-coverCropCommit YES`：裁一个窄框并直接提交，验证裁剪真的作用到封面
            if UserDefaults.standard.bool(forKey: "coverCropCommit") {
                session.beginCrop()
                session.cropRect = CGRect(x: 0.25, y: 0.05, width: 0.4, height: 0.9)
                session.commitCrop()
            }
            // 调试参数 `-coverDelete YES`：验证「删除封面」角标
            if UserDefaults.standard.bool(forKey: "coverDelete") {
                deleteCover()
            }
            // 调试参数 `-coverAutoSave YES`：直接按下「设为封面」，用来验证落盘 / 时间轴封面位
            if UserDefaults.standard.bool(forKey: "coverAutoSave") {
                session.save(editor: model)
                onSaved()
            }
            #endif
        }
        .photosPicker(isPresented: $showPicker, selection: $pickItem, matching: .images)
        .onChange(of: pickItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    session.importImage(image)
                } else {
                    session.errorText = L("这张图片打不开，换一张试试")
                }
                pickItem = nil
            }
        }
        .alert(L("提示"), isPresented: Binding(
            get: { session.errorText != nil },
            set: { if !$0 { session.errorText = nil } }
        )) {
            Button(L("知道了"), role: .cancel) { session.errorText = nil }
        } message: {
            Text(session.errorText ?? "")
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        ZStack {
            Text(L("封面"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            HStack {
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - 预览（操作台）

    private var preview: some View {
        GeometryReader { geo in
            let frame = displayFrame(in: geo.size)
            ZStack {
                // 底板只跟着画面本身走：竖屏 / 横屏画面之外不再留一大块浅灰空带
                RoundedRectangle(cornerRadius: previewRadius, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)

                if let image = session.image {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .clipShape(RoundedRectangle(cornerRadius: previewRadius, style: .continuous))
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
                                    .tint(.white.opacity(0.7))
                                    .padding(8)
                            }
                        }
                        // 已有封面时，封面右上角挂一个删除角标
                        .overlay(alignment: .topTrailing) {
                            if hadCover {
                                Button(role: .destructive) {
                                    deleteCover()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.black.opacity(0.75))
                                        .frame(width: 22, height: 22)
                                        .background(Color.white.opacity(0.92), in: Circle())
                                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                }
                                .buttonStyle(.plain)
                                .padding(6)
                                .accessibilityLabel(L("删除封面"))
                            }
                        }
                        .position(x: frame.midX, y: frame.midY)

                    if session.isCropping {
                        IOSCoverCropView(rect: $session.cropRect, imageFrame: frame)
                    }
                } else {
                    ProgressView()
                        .tint(.white.opacity(0.7))
                }
            }
        }
        // 预览区吃掉中间剩余高度，画面在其中居中：横屏 / 竖屏素材都不会把下面的帧条挤走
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
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                toolButton("arrow.uturn.backward", title: L("撤销"), enabled: session.canUndo) {
                    session.undo()
                }
                toolButton("arrow.uturn.forward", title: L("重做"), enabled: session.canRedo) {
                    session.redo()
                }
                toolButton("crop", title: L("裁剪"), enabled: session.image != nil, highlighted: session.isCropping) {
                    session.beginCrop()
                }
                Spacer(minLength: 0)
            }

            // 裁剪态单独一行：iPhone 宽屏放不下「提示 + 取消裁剪 + 完成裁剪」
            if session.isCropping {
                HStack(spacing: 8) {
                    Text(L("拖动裁剪框选择要保留的画面"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Button {
                        session.cancelCrop()
                    } label: {
                        Text(L("取消裁剪"))
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        session.commitCrop()
                    } label: {
                        Text(L("完成裁剪"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func toolButton(
        _ icon: String,
        title: String,
        enabled: Bool,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(enabled ? (highlighted ? 1 : 0.86) : 0.25))
                .frame(width: 34, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(highlighted ? Color.white.opacity(0.16) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
    }

    // MARK: - 帧条

    private var strip: some View {
        // 「+」和帧条分开：帧条横向滚动时导入入口固定在左边不跟着跑
        HStack(alignment: .top, spacing: 8) {
            importTile
                .padding(.leading, 16)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(session.thumbs) { thumb in
                            frameCell(thumb)
                                .id(thumb.id)
                        }
                    }
                    .padding(.trailing, 16)
                }
            // 选中的那一格滚到中间，长视频（几十格）也不会把选中帧停在屏幕边缘
            .onChange(of: session.selectedTime) { time in
                guard !session.isImportedImage,
                      let nearest = session.thumbs.min(by: {
                          abs($0.time - time) < abs($1.time - time)
                      })
                else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(nearest.id, anchor: .center)
                    }
                }
            }
        }
        .frame(height: thumbSide + 16)
    }

    private var importTile: some View {
        VStack(spacing: 4) {
            Button {
                showPicker = true
            } label: {
                ZStack {
                    if session.isImportedImage, let image = session.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: thumbSide, height: thumbSide)
                            .clipped()
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: thumbSide, height: thumbSide)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            session.isImportedImage ? Color.white.opacity(0.55) : Color.white.opacity(0.10),
                            lineWidth: 1
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            // iOS 没有 hover，把「可导入本地图片」直接写成格子下面的小字
            Text(session.isImportedImage ? L("已导入图片") : L("可导入本地图片"))
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func frameCell(_ thumb: IOSCoverSession.Thumb) -> some View {
        let isSelected = !session.isImportedImage && abs(thumb.time - session.selectedTime) < 0.02
        return Button {
            Task { await session.select(thumb, editor: model) }
        } label: {
            ZStack {
                Color.white.opacity(0.05)
                if let image = thumb.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: thumbSide, height: thumbSide)
            .clipped()
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 2)
            )
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(thumb.time.timecode)
    }

    // MARK: - 删除封面

    /// 删掉已保存的封面：清掉落盘文件、收起角标，并通知外面刷新时间轴封面位
    private func deleteCover() {
        model.clearCover()
        hadCover = false
        onDeleted()
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: 10) {
            if session.isImportedImage {
                Text(L("当前使用导入的图片"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer(minLength: 0)
            Button {
                onCancel()
            } label: {
                Text(L("取消"))
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                if session.save(editor: model) { onSaved() }
            } label: {
                Text(L("设为封面"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 9)
                    .background(Theme.accentGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(session.image == nil || session.isLoadingImage)
            .opacity(session.image == nil || session.isLoadingImage ? 0.5 : 1)
        }
    }
}
