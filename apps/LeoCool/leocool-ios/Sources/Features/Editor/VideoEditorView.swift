import AVFoundation
import SwiftUI
import LeogotoCoolKit

/// 视频剪辑页：预览 + 播放条 + 工具条 + 分段时间轴 + 导出。
/// 支持两种入口：相册临时视频、视频库已导入视频。
struct VideoEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @StateObject private var viewModel: EditorViewModel

    @State private var toastMessage: String?
    /// V6.6.1：点导出先弹参数面板，参数在面板里现改，确认后才真正导出
    @State private var showExportSheet = false
    @State private var exportOptions = IOSExportOptions(
        title: "",
        destination: .album,
        resolution: .original
    )
    @State private var timelineZoom: Double = 1
    /// 时间轴一屏尺度（首次载入的总时长），缩放上下限按它算
    @State private var timelineBaseSpan: Double = 0
    @State private var timelineViewportWidth: CGFloat = 0
    @State private var showCoverSheet = false
    @State private var showCropSheet = false
    /// 时间轴最左边封面按钮上的图（设过才有）
    @State private var coverThumb: UIImage?
    @State private var hasCustomCover = false

    @State private var showSpeedPanel = false
    @State private var showVolumePanel = false
    /// V6.10：导出处理页左上返回 → 问一句要不要停
    @State private var showCancelExport = false
    @State private var volumeDraft: Double = 1
    @State private var speedDraft: Double = 1
    @Environment(\.scenePhase) private var scenePhase
    /// List 被关掉就没有视频库页，导出选项里也不再给「存入视频库」
    @AppStorage(TabPrefs.showListKey) private var showList = true

    init(source: EditorViewModel.Source) {
        _viewModel = StateObject(wrappedValue: EditorViewModel(source: source))
    }

    private enum Tool: String, Identifiable {
        // 顺序：分割 / 删除 / 旋转 / 裁剪 / 变速 / 音量
        case split, delete, rotate, crop, speed, volume

        var id: String { rawValue }

        var title: String {
            switch self {
            case .split: return L("分割")
            case .delete: return L("删除")
            case .rotate: return L("旋转")
            case .crop: return L("裁剪")
            case .speed: return L("变速")
            case .volume: return L("音量")
            }
        }

        var icon: String {
            switch self {
            case .split: return "scissors"
            case .delete: return "trash"
            case .rotate: return "rotate.right"
            case .crop: return "crop"
            case .speed: return "speedometer"
            case .volume: return "speaker.wave.2.fill"
            }
        }

        var isReady: Bool {
            switch self {
            case .split, .delete, .rotate, .crop, .speed, .volume: return true
            }
        }
    }

    private let tools: [Tool] = [
        .split, .delete, .rotate, .crop, .speed, .volume
    ]

    /// 时间轴缩放：每次按钮 2 倍；下限 = 整条只剩 1 帧，上限 = 每秒 30 帧
    private static let zoomStep: Double = 2
    private static let timelineTrackHeight: CGFloat = 69
    private static let maxFramesPerSecond: Double = 30
    /// 工具条高度（图标 28 + 间距 9 + 文字），比原来的 48 高一点，文字不再被裁
    private static let toolBarHeight: CGFloat = 54
    /// 底部操作区额外高度：预览让出 60pt 给时间轴 / 工具区
    private static let bottomActionExtraHeight: CGFloat = 60

    /// V6.9.7：剪辑页自己铺满全屏，安全区从窗口读。
    /// 之前依赖环境安全区，一旦被外层页面（播放入口）忽略掉整条顶栏就压到状态栏、
    /// 工具条文字掉出屏幕底边。这里取「几何安全区」和「窗口安全区」的较大值兜底。
    private func resolvedSafeInsets(_ proxy: GeometryProxy) -> EdgeInsets {
        var top = proxy.safeAreaInsets.top
        var bottom = proxy.safeAreaInsets.bottom
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
                top = max(top, window.safeAreaInsets.top)
                bottom = max(bottom, window.safeAreaInsets.bottom)
            }
            // 安全区读到 0 时退回状态栏真实高度，别把顶栏压到时间下面
            if let bar = scene.statusBarManager?.statusBarFrame.height, bar > 0 {
                top = max(top, min(bar, 60))
            }
        }
        // 状态栏始终显示，最差也要让开它的高度
        if top < 20 { top = 20 }
        return EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)
    }

    var body: some View {
        GeometryReader { geo in
            let insets = resolvedSafeInsets(geo)
            // 工具条离屏幕底边 / Home 指示条至少留一点缝，文字不再贴边
            let bottomGap = max(insets.bottom, 12) + 6
            // 预览按「扣掉安全区之后」的高度算，底栏变高也不会把时间轴挤没
            let stageHeight = max(240, geo.size.height - insets.top - insets.bottom)
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    header
                        .padding(.top, insets.top)
                    // 预览整体下移 30pt；V6.7.4 / V6.7.5 各让出 5pt 给上方区域
                    preview(areaHeight: stageHeight * 0.68 - 50 - Self.bottomActionExtraHeight,
                            areaWidth: geo.size.width)
                        .padding(.top, 30)
                    // V6.7.3：底部操作区拆成三段 —— 上：撤销 / 重做 / 缩放；中：刻度 + 时间轴 + 指针；下：工具条
                    transportRow
                    // V6.7.19：中段改炭黑 canvas；V6.8 底部三段统一纯黑，跟预览区一个底
                    ZStack(alignment: .top) { timeline }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .background(Color.black)
                }
                .padding(.bottom, Self.toolBarHeight + bottomGap)
                // V6.9.7：提示条挂在内容层上，不再被整页 ignoresSafeArea 顶到屏幕最底
                .toast($toastMessage)

                // 工具条贴安全区底边，Home 指示条不再压住文字
                toolBar
                    .padding(.bottom, bottomGap)

                // V6.10：导出中盖一整页处理中，跟「一键人脸打码」的处理页同款
                if viewModel.isExporting {
                    exportProcessingPage(topInset: insets.top)
                        .zIndex(10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .ignoresSafeArea()
        .background(Color.black)
        .contentShape(Rectangle())
        .onTapGesture {
            // 点时间轴选区以外的地方，选中框消失
            viewModel.clearSelection()
        }
        .task {
            await viewModel.load()
            // V6.15（对齐 Mac）：源片被删 / 导入的视频没有可播放画面 / 时间轴上一段都没有时，
            // 先把自定义封面清掉，再刷时间轴最左边那一格，别挂着一张对不上号的图。
            viewModel.dropCoverIfSourceGone()
            refreshCoverThumb()
        }
        // V4.0：离开剪辑页把现场存成草稿，下次从「最近编辑」点回来可以还原
        // 音频文件只能播放，不能进剪辑页；老草稿 / 异常路由落到这里时直接退回
        .onChange(of: viewModel.isAudioSource) { isAudio in
            guard isAudio else { return }
            viewModel.pause()
            dismiss()
        }
        .onDisappear { viewModel.saveDraft() }
        .onChange(of: scenePhase) { phase in
            if phase != .active { viewModel.saveDraft() }
        }
        .onChange(of: timelineViewportWidth) { _ in
            setTimelineZoom(timelineZoom)
        }
        .onChange(of: timelineBaseSpan) { _ in
            setTimelineZoom(timelineZoom)
        }
        #if DEBUG
        .task { await runDebugHooks() }
        #endif
        .sheet(isPresented: $showExportSheet) {
            IOSExportConfigSheet(
                model: viewModel,
                options: $exportOptions,
                allowsLibrary: showList,
                onCancel: { showExportSheet = false },
                onSubmit: { options in
                    showExportSheet = false
                    Task { await runExport(options) }
                }
            )
            // 只剩视频参数后内容变短，别再整屏铺开留一大片空白；内容更高时可上拉到全屏
            .presentationDetents([.fraction(0.82), .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showCropSheet) {
            IOSVideoCropSheet(
                model: viewModel,
                existingCrop: viewModel.cropRect,
                onCancel: { showCropSheet = false },
                onDone: { rect in
                    viewModel.applyCrop(rect)
                    showCropSheet = false
                    toastMessage = viewModel.hasPreviewCrop ? L("已按裁剪画面更新预览") : L("已恢复完整画面")
                }
            )
        }
        .fullScreenCover(isPresented: $showCoverSheet) {
            IOSCoverSheet(
                model: viewModel,
                onCancel: { showCoverSheet = false },
                onSaved: {
                    refreshCoverThumb()
                    showCoverSheet = false
                    toastMessage = L("封面已更新")
                },
                onDeleted: {
                    refreshCoverThumb()
                }
            )
        }
        .sheet(isPresented: $showSpeedPanel) { speedPanel }
        .sheet(isPresented: $showVolumePanel) { volumePanel }
        .alert(L("提示"), isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button(L("知道了"), role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        // V6.10：导出处理页的「取消导出」确认
        .alert(L("取消导出？"), isPresented: $showCancelExport) {
            Button(L("取消导出"), role: .destructive) { viewModel.cancelExport() }
            Button(L("继续"), role: .cancel) {}
        } message: {
            Text(L("这一次的导出进度会丢弃，原视频和已经导出的文件都不受影响。"))
        }
    }

    // MARK: - 顶栏（只有关闭、导出）

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                viewModel.pause()
                viewModel.saveDraft()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.12), in: Circle())
            }

            Spacer()

            // V3.2.1：顶栏只留关闭 + 导出，画面比例按钮去掉
            Button {
                viewModel.pause()
                exportOptions = viewModel.defaultExportOptions()
                showExportSheet = true
            } label: {
                Text(L("导出"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            .background(Theme.accentGradient, in: Capsule())
            .disabled(!viewModel.canExport)
            .opacity(viewModel.canExport ? 1 : 0.5)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// 纯音频项目的预览画面：没有视频轨，与其留一块纯黑让人以为坏了，不如给个音符占位
    private var audioCanvas: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(.white.opacity(0.08))
                    .frame(width: 104, height: 104)
                Image(systemName: "music.note")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            Text(viewModel.source.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            Text(L("音频 · {1}", viewModel.duration.timecode))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 20)
        .allowsHitTesting(false)
    }

    // MARK: - 预览

    private func preview(areaHeight: CGFloat, areaWidth: CGFloat) -> some View {
        ZStack {
            if viewModel.isAudioSource {
                audioCanvas
            } else {
                let turns = viewModel.previewRotation % 4
                if viewModel.hasPreviewCrop {
                    CroppedVideoPreview(
                        player: viewModel.player,
                        videoSize: viewModel.previewVideoSize,
                        rotationTurns: turns,
                        crop: viewModel.cropRect
                    )
                } else {
                    VideoLayerView(
                        player: viewModel.player,
                        videoGravity: .resizeAspect,
                        rotationTurns: turns,
                        videoSize: viewModel.previewVideoSize,
                        backgroundColor: .black,
                        preferHeightFill: false
                    )
                }
            }

            if viewModel.isLoading {
                MediaPreparationIndicator(viewModel.mediaPreparation).tint(.white)
            } else if !viewModel.isPlaying {
                Image(systemName: "play.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(.black.opacity(0.4), in: Circle())
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !viewModel.isLoading, !viewModel.isExporting else { return }
            // 点时间轴选区以外的地方，选中框消失
            viewModel.clearSelection()
            viewModel.togglePlay()
        }
        .frame(width: areaWidth, height: areaHeight)
        .clipped()
    }

    /// V6.10：导出中不再弹小卡片，改成整页「处理中」——布局照「一键人脸打码」的处理页：
    /// 左上返回（点它问一句要不要停）、中间光球 + 进度标题 + 一行说明。
    private func exportProcessingPage(topInset: CGFloat) -> some View {
        ZStack {
            Color(red: 0.052, green: 0.052, blue: 0.058)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 0) {
                HStack {
                    Button {
                        guard !viewModel.isCancellingExport else { return }
                        showCancelExport = true
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white.opacity(viewModel.isCancellingExport ? 0.35 : 0.9))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isCancellingExport)
                    Spacer()
                }
                .padding(.leading, 6)
                .padding(.top, 4)

                Spacer(minLength: 0)

                VStack(spacing: 30) {
                    ProcessingOrb()

                    VStack(spacing: 12) {
                        if let progress = viewModel.mediaPreparation {
                            MediaPreparationIndicator(progress)
                        }
                        Text(viewModel.isCancellingExport
                             ? L("正在取消…")
                             : viewModel.mediaPreparation != nil ? L("准备中…") : L("正在导出 {1}%", Int(viewModel.exportProgress * 100)))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                        ProcessingHint(
                            phase: viewModel.isCancellingExport
                                ? L("正在停下当前这一帧，稍等")
                                : L("正在把剪辑好的画面写成片子"),
                            showsKeepAwake: !viewModel.isCancellingExport
                        )
                    }
                }
                .offset(y: -36)

                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, topInset)
        }
        .transition(.opacity)
    }

    // MARK: - 播放条（时间 / 撤销重做）

    private var transportRow: some View {
        // V6.7.8：四个按钮间距再拉开 5pt（4 → 9）
        HStack(spacing: 9) {
            Text(viewModel.outputTime.timecode)
                .foregroundStyle(.white)
            Text("/")
                .foregroundStyle(.white.opacity(0.35))
            Text(viewModel.outputDuration.timecode)
                .foregroundStyle(.white.opacity(0.55))

            Spacer()

            historyButton(icon: "arrow.uturn.backward", enabled: viewModel.canUndo) {
                viewModel.undo()
            }
            historyButton(icon: "arrow.uturn.forward", enabled: viewModel.canRedo) {
                viewModel.redo()
            }

            // V6.6.4：撤销 / 重置右边加时间轴缩小、放大（参考 Mac 端）
            Button {
                setTimelineZoom(timelineZoom / Self.zoomStep)
            } label: {
                zoomBadge(icon: "minus.magnifyingglass", enabled: canZoomOut)
            }
            .buttonStyle(.plain)
            .disabled(!canZoomOut)
            .padding(.leading, 11)

            Button {
                setTimelineZoom(timelineZoom * Self.zoomStep)
            } label: {
                zoomBadge(icon: "plus.magnifyingglass", enabled: canZoomIn)
            }
            .buttonStyle(.plain)
            .disabled(!canZoomIn)
        }
        .font(.caption.monospacedDigit())
        .padding(.horizontal, 16)
        // V6.7.4 加高 5pt、V6.7.5 再 +5pt；V6.8 底色跟预览区统一成纯黑
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(Color.black)
    }

    private var effectiveTimelineSpan: Double {
        timelineBaseSpan > 0.1 ? timelineBaseSpan : max(viewModel.outputDuration, 0.01)
    }

    /// 1 帧铺满整条轨道
    private var minTimelineZoom: Double {
        guard timelineViewportWidth > 2 else { return 0.001 }
        return Double(Self.timelineTrackHeight) / Double(timelineViewportWidth)
    }

    /// 每格正好 1/30s
    private var maxTimelineZoom: Double {
        guard timelineViewportWidth > 2 else { return 1 }
        return Double(Self.timelineTrackHeight) * Self.maxFramesPerSecond
            * effectiveTimelineSpan / Double(timelineViewportWidth)
    }

    private var canZoomOut: Bool { timelineZoom > minTimelineZoom + 0.001 }
    private var canZoomIn: Bool { timelineZoom < maxTimelineZoom - 0.001 }

    private func setTimelineZoom(_ value: Double) {
        // 时长 / 宽度还没就绪时先存原值，等 onChange(baseSpan) 再做上下限夹取，
        // 否则 maxZoom 会按 0.01s 的临时时长算，把默认 1 倍直接夹成最小倍。
        guard timelineViewportWidth > 2,
              timelineBaseSpan > 0.1 || viewModel.outputDuration > 0.1 else {
            timelineZoom = value
            return
        }
        timelineZoom = min(max(value, minTimelineZoom), max(minTimelineZoom, maxTimelineZoom))
    }

    private func zoomBadge(icon: String, enabled: Bool) -> some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.25))
            .frame(width: 34, height: 34)
            .background(.white.opacity(enabled ? 0.12 : 0.05), in: Circle())
    }

    private func historyButton(icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.25))
                .frame(width: 34, height: 34)
                .background(.white.opacity(enabled ? 0.12 : 0.05), in: Circle())
        }
        .disabled(!enabled)
    }

    // MARK: - 工具条（横向滚动）

    private var toolBar: some View {
        // V6.6.4：六个键要在一屏里排开，改成等分宽度、不再横向滚动
        HStack(spacing: 0) {
            ForEach(tools) { tool in
                toolButton(tool)
            }
        }
        .padding(.horizontal, 6)
        // V6.6.4 加高 20pt、V6.6.5 再加高 20pt（预览区域相应再少 20pt）
        .frame(maxWidth: .infinity)
        // V6.7.4 下移 60pt；V6.7.5 再上移 10pt；V6.9.7 高度放到 54，文字不再被底边裁掉
        .frame(height: Self.toolBarHeight, alignment: .top)
        // V6.8：工具条底色也是纯黑，只留一条 0.5pt 分隔线区分区域
        .background(Color.black)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.inkStroke)
                .frame(height: 0.5)
        }
    }

    private func toolButton(_ tool: Tool) -> some View {
        let enabled = isToolEnabled(tool)
        return Button {
            tap(tool)
        } label: {
            VStack(spacing: 9) {
                Image(systemName: tool.icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.4))
                    .frame(height: 28)
                Text(tool.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(enabled ? Color.white.opacity(0.85) : Color.white.opacity(0.35))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// V6.7.18：只剩一段时删除键置灰，避免把时间轴删空
    private func isToolEnabled(_ tool: Tool) -> Bool {
        guard tool.isReady, !viewModel.clips.isEmpty else { return false }
        if tool == .delete { return viewModel.canDeleteClip }
        return true
    }

    private func tap(_ tool: Tool) {
        guard tool.isReady else {
            toastMessage = L("{1} · 开发中", tool.title)
            return
        }
        // V6.7.15：分割不依赖选中态，也不为了分割去补选中：
        // 没选中就切完也不选，有选中就只把框挪到右段。
        if tool == .split {
            guard !viewModel.clips.isEmpty else {
                toastMessage = L("时间轴上还没有视频")
                return
            }
            viewModel.split()
            return
        }
        // V6.7.17：删除不依赖选中框；没有选中时按播放头位置删，交界 / 边缘也能删
        if tool == .delete {
            guard !viewModel.clips.isEmpty else {
                toastMessage = L("时间轴上还没有视频")
                return
            }
            guard viewModel.canDeleteClip else {
                toastMessage = L("时间轴至少要保留一个片段")
                return
            }
            viewModel.deleteSelectedClip()
            return
        }
        // 裁剪作用在整条时间轴的播放画面，不要求选中某一段
        if tool == .crop {
            guard !viewModel.clips.isEmpty else {
                toastMessage = L("时间轴上还没有视频")
                return
            }
            viewModel.pause()
            showCropSheet = true
            return
        }
        // 变速 / 音量仍需要一段被选中
        guard let clip = viewModel.ensureSelectedClip() else {
            toastMessage = L("时间轴上还没有视频")
            return
        }
        switch tool {
        case .split:
            viewModel.split()
        case .delete:
            viewModel.deleteSelectedClip()
        case .rotate:
            viewModel.rotateSelectedClip()
        case .crop:
            viewModel.pause()
            showCropSheet = true
        case .speed:
            speedDraft = clip.speed
            showSpeedPanel = true
        case .volume:
            volumeDraft = clip.volume
            showVolumePanel = true
        }
    }

    /// 重新读一遍封面（设完 / 删完都要刷时间轴上那一格）
    private func refreshCoverThumb() {
        hasCustomCover = viewModel.hasCustomCover
        coverThumb = viewModel.coverBadgeImage()
    }

    // MARK: - 时间轴

    private var timeline: some View {
        VStack(spacing: 6) {
            EditTimelineView(
                frameAt: { viewModel.frame(atOutputTime: $0) },
                onRequestFrames: { times, step in
                    viewModel.requestFrames(atOutputTimes: times, step: step)
                },
                frameRevision: viewModel.frameRevision,
                outputDuration: viewModel.outputDuration,
                baseSpan: $timelineBaseSpan,
                clips: viewModel.clips,
                selectedClipID: viewModel.selectedClipID,
                playhead: viewModel.outputTime,
                isPlaying: viewModel.isPlaying,
                zoom: timelineZoom,
                onScrub: { time in
                    // 拖 / 点时间轴时先停下播放，避免边播边 seek 画面来回跳
                    viewModel.pauseForScrub()
                    viewModel.seek(outputTime: time)
                },
                onSelect: { id in
                    // V6.7.8：nil = 点在时间轴外 / 绿区空白，收起选中框
                    if let id {
                        viewModel.selectClip(id)
                    } else {
                        viewModel.clearSelection()
                    }
                },
                onViewportWidth: { timelineViewportWidth = $0 },
                isAudio: viewModel.isAudioSource,
                coverImage: coverThumb,
                hasCustomCover: hasCustomCover,
                onOpenCover: {
                    viewModel.pause()
                    showCoverSheet = true
                },
                onRemoveCover: {
                    viewModel.clearCover()
                    refreshCoverThumb()
                    toastMessage = L("已移除封面，回到首帧")
                },
                onInteract: {
                    // 手指一落到时间轴上就停播：滑动 / 拖指针都不该和播放抢播放头，
                    // 之前边播边拖会出现「时间轴自己往前跑、拖不动」和画面回跳。
                    viewModel.pauseForScrub()
                }
            )
            .padding(.horizontal, 12)
        }
    }

    // MARK: - 变速 / 音量面板

    private var speedPanel: some View {
        EditorValuePanel(
            title: L("变速"),
            valueText: EditorViewModel.speedLabel(speedDraft),
            minLabel: "0.25x",
            maxLabel: "5x",
            resetTitle: L("恢复原速"),
            value: $speedDraft,
            range: 0.25...5.0,
            step: 0.05,
            resetValue: 1.0,
            onCommit: { viewModel.setSpeed($0) },
            onReset: { viewModel.setSpeed($0) },
            onClose: { showSpeedPanel = false }
        )
        .presentationDetents([.height(213)])
        .presentationDragIndicator(.hidden)
    }

    private var volumePanel: some View {
        EditorValuePanel(
            title: L("音量"),
            valueText: String(format: "%.1f×", volumeDraft),
            minLabel: "0",
            maxLabel: "10×",
            resetTitle: L("恢复音量"),
            value: $volumeDraft,
            range: 0...10.0,
            step: 0.05,
            resetValue: 1.0,
            onCommit: { viewModel.setVolume($0) },
            onReset: { viewModel.setVolume($0) },
            onClose: { showVolumePanel = false }
        )
        .presentationDetents([.height(213)])
        .presentationDragIndicator(.hidden)
        .onAppear { volumeDraft = viewModel.selectedClip?.volume ?? 1 }
    }

    // MARK: - 导出动作

    #if DEBUG
    /// 截图钩子每次进程只触发一次。
    /// 否则带上 `-openExportSheet YES` 起的进程里，每进一次剪辑页都会自动弹导出面板，
    /// 看着像「导入视频后自己弹出了导出页」的 bug。
    @MainActor
    private enum EditorDebugHookOnce {
        private static var fired: Set<String> = []
        static func consume(_ key: String) -> Bool {
            guard !fired.contains(key) else { return false }
            fired.insert(key)
            return true
        }
    }

    /// 截图 / 回归钩子：`-openExportSheet YES` 直接弹导出参数面板；
    /// `-autoExport YES` 用面板默认参数跑一次导出，把成片信息写进 Documents/export-report.txt。
    private func runDebugHooks() async {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "openExportSheet"),
           EditorDebugHookOnce.consume("openExportSheet") {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            // 等源片参数读完再取默认档，否则分辨率会落在兜底档上
            var waited = 0
            while viewModel.sourceInfo == nil && waited < 40 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                waited += 1
            }
            exportOptions = viewModel.defaultExportOptions()
            showExportSheet = true
        }
        // 封面页截图钩子：`-openCoverSheet YES` 直接弹封面设置页（同样只触发一次）
        if defaults.bool(forKey: "openCoverSheet"),
           EditorDebugHookOnce.consume("openCoverSheet") {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            viewModel.pause()
            showCoverSheet = true
        }
        // 裁剪页截图钩子：`-openCropSheet YES` 直接弹裁剪页
        if defaults.bool(forKey: "openCropSheet"),
           EditorDebugHookOnce.consume("openCropSheet") {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            viewModel.pause()
            showCropSheet = true
        }
        // 截图钩子：`-timelineZoom 3` 直接把时间轴铺到指定倍数（宽度 / 时长出来后自动夹进上下限）
        if defaults.object(forKey: "timelineZoom") != nil {
            timelineZoom = max(defaults.double(forKey: "timelineZoom"), 0.001)
        }
        // V6.6.6 回归钩子：`-seekTest YES` 把播放头放到中间；`-editTest split|delete` 再走一次分割 / 删除
        if defaults.bool(forKey: "seekTest") || defaults.string(forKey: "editTest") != nil {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            viewModel.pause()
            viewModel.seek(outputTime: viewModel.outputDuration / 2)
            try? await Task.sleep(nanoseconds: 700_000_000)
            if let action = defaults.string(forKey: "editTest") {
                if action != "splitnoselect" {
                    _ = viewModel.ensureSelectedClip()
                }
                if action == "split" {
                    viewModel.split()
                } else if action == "splitnoselect" {
                    viewModel.clearSelection()
                    viewModel.split()
                } else if action == "splitdelete" {
                    viewModel.split()
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    _ = viewModel.ensureSelectedClip()
                    viewModel.deleteSelectedClip()
                } else if action == "splitdeleteRight" || action == "splitdeleteLeft" {
                    viewModel.split()
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if let head = viewModel.clips.first, let tail = viewModel.clips.last {
                        viewModel.selectedClipID = action == "splitdeleteRight" ? tail.id : head.id
                    }
                    viewModel.deleteSelectedClip()
                } else {
                    viewModel.deleteSelectedClip()
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                var report = "action=\(action) current=\(String(format: "%.2f", viewModel.currentTime)) output=\(String(format: "%.2f", viewModel.outputDuration)) playheadOut=\(String(format: "%.2f", viewModel.outputTime))\n"
                for (i, clip) in viewModel.clips.enumerated() {
                    report += "  clip\(i) start=\(String(format: "%.2f", clip.start)) end=\(String(format: "%.2f", clip.end)) out=\(String(format: "%.2f", clip.outputDuration))\n"
                }
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? report.write(to: docs.appendingPathComponent("edit-report.txt"), atomically: true, encoding: .utf8)
            }
        }
        guard defaults.bool(forKey: "autoExport") else { return }
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        var waited = 0
        while viewModel.sourceInfo == nil && waited < 40 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            waited += 1
        }
        exportOptions = viewModel.defaultExportOptions()
        // 回归钩子：`-exportPreset p480+hevc+mov` 直接改这几项，验证参数真的落到成片上
        for part in (defaults.string(forKey: "exportPreset") ?? "").split(separator: "+") {
            switch part {
            case "p1080": exportOptions.resolution = .p1080
            case "p720": exportOptions.resolution = .p720
            case "p480": exportOptions.resolution = .p480
            case "original": exportOptions.resolution = .original
            case "hevc": exportOptions.codec = .hevc
            case "h264": exportOptions.codec = .h264
            case "mov": exportOptions.format = .mov
            case "mp4": exportOptions.format = .mp4
            default: break
            }
        }
        var report = "sheet-default-name=\(exportOptions.fileName)\n"
        report += "source=\(viewModel.sourceConfigSummary)\n"
        report += "resolution=\(viewModel.resolutionTitle(exportOptions.resolution)) codec=\(exportOptions.codec.title) format=\(exportOptions.format.title)\n"
        guard let videoURL = await viewModel.export(options: exportOptions) else {
            report += "export=FAIL error=\(viewModel.errorMessage ?? "-")\n"
            writeDebugReport(report)
            return
        }
        report += "video=\(videoURL.lastPathComponent)\n"
        let url = videoURL
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let videoTrack = (try? await asset.loadTracks(withMediaType: .video))?.first
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio))?.count ?? 0
        var sizeText = "-"
        var transformText = "-"
        var codecText = "-"
        if let videoTrack {
            if let size = try? await videoTrack.load(.naturalSize) {
                sizeText = "\(Int(size.width))x\(Int(size.height))"
            }
            if let transform = try? await videoTrack.load(.preferredTransform) {
                transformText = String(format: "[%.0f %.0f %.0f %.0f %.0f %.0f]",
                                       transform.a, transform.b, transform.c, transform.d,
                                       transform.tx, transform.ty)
            }
            if let formats = try? await videoTrack.load(.formatDescriptions) {
                let fourCC = formats.map { description -> String in
                    let sub = CMFormatDescriptionGetMediaSubType(description)
                    return String(format: "%c%c%c%c",
                                  (sub >> 24) & 0xFF, (sub >> 16) & 0xFF, (sub >> 8) & 0xFF, sub & 0xFF)
                }
                if !fourCC.isEmpty { codecText = fourCC.joined(separator: ",") }
            }
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attrs?[.size] as? Int) ?? 0
        report += "export=OK duration=\(String(format: "%.2f", duration)) size=\(sizeText) audio=\(audioTracks) transform=\(transformText) bytes=\(bytes) codec=\(codecText) file=\(url.lastPathComponent)\n"
        writeDebugReport(report)
    }

    private func writeDebugReport(_ report: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? report.write(to: docs.appendingPathComponent("export-report.txt"), atomically: true, encoding: .utf8)
        print("[export-report] \(report)")
    }
    #endif

    /// 面板确认后才走这里：按参数导出，再按落点存到相册或视频库
    private func runExport(_ options: IOSExportOptions) async {
        viewModel.pause()
        guard let videoURL = await viewModel.export(options: options) else {
            // 没有错误文案 = 用户点了「取消导出」，轻提示一下，别当失败处理
            if viewModel.errorMessage == nil { toastMessage = L("已取消导出") }
            return
        }
        var saved: [String] = []
        switch options.destination {
        case .album:
            do {
                try await VideoExporter.saveToAlbum(videoURL)
                saved.append(L("已保存到相册"))
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        case .library:
            do {
                try await library.importExport(fileURL: videoURL, title: options.fileName)
                saved.append(L("已存入视频库"))
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
        try? FileManager.default.removeItem(at: videoURL)
        if !saved.isEmpty {
            toastMessage = saved.joined(separator: "，")
        }
    }
}

/// 变速 / 音量共用的自定义面板：细轨道 + 白圈滑块 + 底部标题与确认。
/// 与系统 Slider 的区别是轨道两端留白可控、1× 刻度和重置都在同一套视觉里。
private struct EditorValuePanel: View {
    let title: String
    let valueText: String
    let minLabel: String
    let maxLabel: String
    let resetTitle: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let resetValue: Double
    let onCommit: (Double) -> Void
    let onReset: (Double) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.top, 14)
                .padding(.bottom, 10)

            HStack(spacing: 14) {
                Text(minLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize()

                EditorValueSlider(
                    value: $value,
                    range: range,
                    step: step,
                    accessibilityTitle: title,
                    accessibilityValue: valueText,
                    onCommit: onCommit
                )

                Text(maxLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize()
            }
            .padding(.horizontal, 24)

            Text(valueText)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.accent)
                .padding(.bottom, 3)

            // 面板铺满 sheet，别在上下留出系统蒙层；多余高度只放在这里
            Spacer(minLength: 0)

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)

            HStack {
                Button {
                    value = resetValue
                    onReset(resetValue)
                } label: {
                    Text(resetTitle)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.accent)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    onCommit(value)
                    onClose()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("完成")))
            }
            .padding(.horizontal, 20)
            .frame(height: 64)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas.ignoresSafeArea(edges: .bottom))
    }
}

private struct EditorValueSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let accessibilityTitle: String
    let accessibilityValue: String
    let onCommit: (Double) -> Void

    private let thumbSize: CGFloat = 26
    private let sliderHeight: CGFloat = 58
    private let trackY: CGFloat = 38

    var body: some View {
        GeometryReader { geo in
            let usable = max(geo.size.width - thumbSize, 1)
            let progress = normalized(value)
            let thumbX = thumbSize / 2 + usable * progress
            let unityX = thumbSize / 2 + usable * normalized(1.0)

            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: usable, height: 2)
                    .position(x: thumbSize / 2 + usable / 2, y: trackY)

                if progress > 0 {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(usable * progress, 2), height: 2)
                        .position(x: thumbSize / 2 + usable * progress / 2, y: trackY)
                }

                if range.contains(1.0) {
                    Text("1×")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.42))
                        .position(x: unityX, y: 8)
                    Rectangle()
                        .fill(Theme.accent.opacity(0.55))
                        .frame(width: 1, height: 9)
                        .position(x: unityX, y: trackY)
                }

                Circle()
                    .fill(Theme.canvas)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    .frame(width: thumbSize, height: thumbSize)
                    .position(x: thumbX, y: trackY)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        setValue(at: gesture.location.x, width: geo.size.width)
                    }
                    .onEnded { gesture in
                        setValue(at: gesture.location.x, width: geo.size.width)
                        onCommit(value)
                    }
            )
        }
        .frame(height: sliderHeight)
        .accessibilityElement()
        .accessibilityLabel(Text(accessibilityTitle))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? step : -step
            value = min(max(value + delta, range.lowerBound), range.upperBound)
            onCommit(value)
        }
    }

    private func normalized(_ value: Double) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
    }

    private func setValue(at x: CGFloat, width: CGFloat) {
        let usable = max(width - thumbSize, 1)
        let progress = CGFloat(min(max((x - thumbSize / 2) / usable, 0), 1))
        let raw = range.lowerBound + Double(progress) * (range.upperBound - range.lowerBound)
        let stepped = (raw / step).rounded() * step
        value = min(max(stepped, range.lowerBound), range.upperBound)
    }
}

/// 裁剪后的编辑页预览：只展示裁剪框里的画面，等比放进预览区。
/// 不依赖 AVPlayer 的逐段 videoComposition（部分角度会黑屏），
/// 而是把完整画面按裁剪框尺寸裁窗，再整体缩放。
private struct CroppedVideoPreview: View {
    let player: AVPlayer
    let videoSize: CGSize
    let rotationTurns: Int
    let crop: CGRect

    var body: some View {
        GeometryReader { geo in
            let turns = rotationTurns % 4
            let swapped = turns % 2 == 1
            let displayW = max(1, swapped ? videoSize.height : videoSize.width)
            let displayH = max(1, swapped ? videoSize.width : videoSize.height)
            let fit = min(geo.size.width / displayW, geo.size.height / displayH)
            let baseW = displayW * fit
            let baseH = displayH * fit
            let crop = EditorViewModel.sanitizedCrop(self.crop)
            let windowW = max(1, baseW * crop.width)
            let windowH = max(1, baseH * crop.height)
            let scale = min(geo.size.width / windowW, geo.size.height / windowH)

            ZStack {
                ZStack(alignment: .topLeading) {
                    VideoLayerView(
                        player: player,
                        videoGravity: .resizeAspect,
                        rotationTurns: turns,
                        videoSize: videoSize,
                        backgroundColor: .black,
                        preferHeightFill: false
                    )
                    .frame(width: baseW, height: baseH)
                    .offset(x: -crop.minX * baseW, y: -crop.minY * baseH)
                }
                .frame(width: windowW, height: windowH, alignment: .topLeading)
                .clipped()
                .scaleEffect(scale, anchor: .center)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .clipped()
    }
}
