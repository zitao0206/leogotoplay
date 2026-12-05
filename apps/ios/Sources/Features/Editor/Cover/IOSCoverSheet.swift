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
    /// 帧条当前的水平位移（0 = 第一格正好停在中间指针下）
    @State private var stripOffset: CGFloat = 0
    /// 拖拽起点位移，手指抬起前一直以它为基准算 translation
    @State private var stripDragOrigin: CGFloat?
    /// 中间指针下面那一格的序号
    @State private var centerIndex = 0
    @State private var isStripDragging = false
    /// 帧条可视宽度（= 屏幕宽），指针按它算居中位置
    @State private var stripWidth: CGFloat = 0
    /// 帧条自己在换帧：这时的 selectedTime 变化不要再触发「把格子摆回中间」，否则会把两端的对齐顶开
    @State private var suppressAutoAlign = false
    /// 拖帧条时防抖用：快速划过好几格只解最后停下的那帧
    @State private var pendingSelect: Task<Void, Never>?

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
                    // 操作台 + 帧条 + 底部按钮整体上提 60px（3x）≈ 20pt
                    .padding(.bottom, 30)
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
        // 帧条铺好后 / 外部换了选中时间：把对应格子摆到指针下面
        .onChange(of: session.thumbs.count) { _ in
            alignStripToSelection(animated: false)
        }
        // 剪辑页剪过之后再进来：取样点变了但格数可能一样，也要把当前这一格摆回指针下
        .onChange(of: session.thumbs.map(\.time)) { _ in
            alignStripToSelection(animated: false)
        }
        .onChange(of: session.selectedTime) { _ in
            guard !isStripDragging, !suppressAutoAlign else { return }
            alignStripToSelection()
        }
        .photosPicker(isPresented: $showPicker, selection: $pickItem, matching: .images)
        .onChange(of: pickItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    // 「+」块固定在左边，导入完它自己就显示这张图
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
                Spacer(minLength: 0)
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
                .accessibilityLabel(L("关闭"))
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

    // MARK: - 帧条（整条连续，指针钉在屏幕正中）

    private var strip: some View {
        coverStrip
            .frame(height: thumbSide + 18)
    }

    /// 视频帧格宽：连续排列，格与格之间不留缝
    private var cellWidth: CGFloat { thumbSide }

    /// 「+」导入块：比帧格小 20%，和帧带之间留 2pt
    private var plusSide: CGFloat { thumbSide * 0.8 }
    private let plusGap: CGFloat = 2

    private var coverStrip: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(session.thumbs.enumerated()), id: \.element.id) { index, thumb in
                        frameCell(thumb)
                            .position(x: frameCenterX(index) + stripOffset, y: thumbSide / 2)
                            .onTapGesture { center(onSlot: index) }
                    }
                }
                .frame(width: width, height: thumbSide, alignment: .topLeading)
                .clipped()
                // V6.10：帧带整体裁圆角 —— 左边紧跟「+」块的那一端、右边贴屏那一端都是圆角
                .mask {
                    HStack(spacing: 0) {
                        Color.clear
                            .frame(width: plusSide + plusGap)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.white)
                    }
                }

                // 「+」导入块钉在最左边，不跟帧条一起滚：
                // 整块左侧轨道用不透明底色铺满帧条高度，帧从下面滑过时上下缝也漏不出来
                ZStack(alignment: .topLeading) {
                    Color.black
                    importCell
                        .position(x: plusSide / 2, y: thumbSide / 2)
                }
                .frame(width: plusSide + plusGap, height: thumbSide + 18, alignment: .topLeading)
                .onTapGesture { tapImportTile() }

                // 指针固定在屏幕正中：帧条从它下面滑过去
                stripPointer
                    .position(x: width / 2, y: thumbSide / 2)
            }
            .frame(width: width, height: thumbSide + 18, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(stripDrag)
            .onAppear {
                stripWidth = width
                alignStripToSelection(animated: false)
            }
            .onChange(of: width) { value in
                stripWidth = value
                center(onSlot: centerIndex, animated: false)
            }
        }
    }

    /// 屏幕正中的固定指针（上小三角 + 竖线）
    private var stripPointer: some View {
        ZStack(alignment: .top) {
            Capsule()
                .fill(Theme.accent)
                .frame(width: 3, height: thumbSide)
            // 小三角露在格子上沿，像剪辑软件的播放头
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 8))
                .foregroundStyle(Theme.accent)
                .offset(y: -8)
        }
        .frame(width: 3, height: thumbSide)
        .allowsHitTesting(false)
    }

    private var stripDrag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let base = stripDragOrigin ?? stripOffset
                stripDragOrigin = base
                isStripDragging = true
                let next = clampOffset(base + value.translation.width)
                stripOffset = next
                let slot = slot(forOffset: next)
                if slot != centerIndex {
                    centerIndex = slot
                    selectCenteredCell()
                }
            }
            .onEnded { value in
                let base = stripDragOrigin ?? stripOffset
                stripDragOrigin = nil
                isStripDragging = false
                let landing = clampOffset(base + value.translation.width)
                let slot = slot(forOffset: landing)
                if slot != centerIndex {
                    centerIndex = slot
                }
                commit(offset: restOffset(for: landing))
            }
    }

    // MARK: - 帧条位移计算

    /// 帧带总宽（帧条自身坐标系，从第一帧左边算起）
    private var bandEnd: CGFloat {
        CGFloat(session.thumbs.count) * cellWidth
    }

    /// 第 index 帧在帧条坐标系里的中心 x
    private func frameCenterX(_ index: Int) -> CGFloat {
        CGFloat(index) * cellWidth + cellWidth / 2
    }

    /// 第 index 帧摆到屏幕正中时的位移
    private func offset(forSlot slot: Int) -> CGFloat {
        stripWidth / 2 - frameCenterX(slot)
    }

    /// 左端极限：第一帧左边压在指针上
    private var leftLimit: CGFloat { stripWidth / 2 }

    /// 右端极限：末帧右边压在指针上
    private var rightLimit: CGFloat { stripWidth / 2 - bandEnd }

    private func clampOffset(_ value: CGFloat) -> CGFloat {
        guard !session.thumbs.isEmpty, stripWidth > 0 else { return 0 }
        // 可以一直拖到帧带的两个边正好压在指针上，也到此为止
        return min(leftLimit, max(rightLimit, value))
    }

    /// 指针下面是哪一格：离指针中心最近的帧
    private func slot(forOffset offset: CGFloat) -> Int {
        let count = session.thumbs.count
        guard count > 0, stripWidth > 0 else { return 0 }
        let pointerX = stripWidth / 2 - offset
        var bestSlot = 0
        var bestDistance = abs(pointerX - frameCenterX(0))
        for index in 1..<count {
            let distance = abs(pointerX - frameCenterX(index))
            if distance < bestDistance {
                bestDistance = distance
                bestSlot = index
            }
        }
        return bestSlot
    }

    /// 松手时落在哪里：靠近两端就贴在端上（帧带边与指针对齐），否则吸附到最近的格心
    private func restOffset(for offset: CGFloat) -> CGFloat {
        let edgeSlack = cellWidth * 0.6
        if abs(offset - leftLimit) <= edgeSlack { return leftLimit }
        if abs(offset - rightLimit) <= edgeSlack { return rightLimit }
        return clampOffset(self.offset(forSlot: slot(forOffset: offset)))
    }

    /// 把某一帧摆到指针下面
    private func center(onSlot slot: Int, animated: Bool = true) {
        guard session.thumbs.indices.contains(slot), stripWidth > 0 else { return }
        centerIndex = slot
        commit(offset: clampOffset(offset(forSlot: slot)), animated: animated)
    }

    private func commit(offset target: CGFloat, animated: Bool = true) {
        if animated {
            withAnimation(.easeOut(duration: 0.18)) { stripOffset = target }
        } else {
            stripOffset = target
        }
        selectCenteredCell()
    }

    /// 指针下面那一格换成台上那张图（拖动中做 120ms 防抖，快速划过不逐帧解码）
    private func selectCenteredCell() {
        guard session.thumbs.indices.contains(centerIndex) else { return }
        let index = centerIndex
        let thumb = session.thumbs[index]
        guard session.isImportedImage || abs(thumb.time - session.selectedTime) > 0.01 else { return }
        pendingSelect?.cancel()
        pendingSelect = Task {
            if isStripDragging {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard !Task.isCancelled, centerIndex == index else { return }
            suppressAutoAlign = true
            await session.select(thumb, editor: model)
            suppressAutoAlign = false
        }
    }

    /// 外部换了选中时间（进页面时带的封面时间点等）就把对应格子摆正
    private func alignStripToSelection(animated: Bool = true) {
        guard !session.thumbs.isEmpty else { return }
        // 用的是导入图：「+」块固定在左边，帧条位置不用动
        if session.isImportedImage { return }
        let nearest = session.thumbs.enumerated().min { lhs, rhs in
            abs(lhs.element.time - session.selectedTime) < abs(rhs.element.time - session.selectedTime)
        }
        guard let nearest else { return }
        center(onSlot: nearest.offset, animated: animated)
    }

    /// 点左边的「+」：手上还有一张导入图、当前选的又是视频帧时，先把它恢复回来；否则开相册换图
    private func tapImportTile() {
        if session.importedImage != nil, !session.isImportedImage {
            suppressAutoAlign = true
            session.selectImported()
            suppressAutoAlign = false
            return
        }
        showPicker = true
    }

    /// 「+」块：导入本地图片（跟着整条一起滚，选过导入图后这里留着那张图的缩略）
    private var importCell: some View {
        ZStack {
            if let imported = session.importedImage {
                Image(uiImage: imported)
                    .resizable()
                    .scaledToFill()
            } else {
                // 实心底色：帧从下面滑过也透不出来
                Color(white: 0.13)
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(width: plusSide, height: plusSide)
        // V6.10：「+」块跟前后的帧一起走圆角，不再是硬边方块
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        // V6.16：跟编辑页时间轴封面按钮同款 —— 项目已有封面时，这块右上角也挂一个删除角标，
        // 点它直接删掉当前封面（对齐 Mac 端 coverBadge 的叉）。
        // 用 highPriorityGesture 而不是普通 Button：整块压在帧条的 onTapGesture 上，
        // 普通 Button 的点击可能冒泡触发「打开相册」，highPriority 保证叉只做删除。
        .overlay(alignment: .topTrailing) {
            if hadCover {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 14, height: 14)
                    .background(Color.black.opacity(0.75), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 0.5))
                    .contentShape(Circle())
                    .highPriorityGesture(TapGesture().onEnded { deleteCover() })
                    .offset(x: 5, y: -5)
                    .accessibilityLabel(L("删除封面"))
                    .accessibilityAddTraits(.isButton)
            }
        }
        .accessibilityLabel(L("可导入本地图片"))
    }

    private func frameCell(_ thumb: IOSCoverSession.Thumb) -> some View {
        ZStack {
            // 缩略图还没出来时也留一块看得见的底：帧带不会看起来断掉
            Color.white.opacity(0.1)
            if let image = thumb.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: cellWidth, height: thumbSide)
        .clipped()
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
